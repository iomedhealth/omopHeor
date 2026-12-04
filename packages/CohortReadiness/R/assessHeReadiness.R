#' Assess Health Economic Data Readiness of an OMOP CDM
#'
#' @description
#' Evaluates whether an OMOP Common Data Model (CDM) database has the structural,
#' clinical, specialty, casemix, and financial completeness required to support
#' Health Economics and Outcomes Research (HEOR). Produces traffic-light readiness
#' checks (`"Ready"`, `"Review"`, `"Limited"`) and an automated `routing_plan`
#' consumed by downstream casemix grouping (`opendrg`), tariff imputation
#' (`CohortCosts`), and CEA modeling (`CohortEconomics`).
#'
#' @param cdm A `cdm_reference`, a `cohort_table` (whose parent `cdm_reference`
#'   is resolved automatically), or a named list of OMOP tables.
#' @param cohort Optional cohort table name in `cdm` or `cohort_table` object to
#'   scope readiness checks to a target study population. Default: `NULL` (all subjects).
#' @param studyRange Optional Date vector of length 2 (`c(startDate, endDate)`)
#'   restricting visits evaluated. Default: `NULL`.
#' @param jurisdiction Optional target jurisdiction hint: `"auto"`, `"uk_nhs"`,
#'   `"es_sns"`, or `"us_cms"`. Default: `"auto"`.
#' @param minCoverageReady Numeric proportion in `(0, 1]` above which a check is
#'   classified as `"Ready"`. Default: `0.80`.
#' @param minCoverageReview Numeric proportion in `(0, 1]` above which a check is
#'   classified as `"Review"` (below is `"Limited"`). Default: `0.50`.
#'
#' @return An S3 object of class `c("omopheor_readiness", "hermes_readiness", "list")`
#'   containing `overall_status`, `heor_viable`, `checks`, `hospital_overview`,
#'   `visit_structure`, `specialty_summary`, `specialty_matrix`, `cost_summary`,
#'   and `routing_plan`.
#' @export
assessHeReadiness <- function(
  cdm,
  cohort = NULL,
  studyRange = NULL,
  jurisdiction = c("auto", "uk_nhs", "es_sns", "us_cms"),
  minCoverageReady = 0.80,
  minCoverageReview = 0.50
) {
  jurisdiction <- match.arg(jurisdiction)
  if (inherits(cdm, "cohort_table") || inherits(cdm, "cdm_table")) {
    if (is.null(cohort)) {
      cohort <- cdm
    }
    cdm <- omopgenerics::cdmReference(cdm)
  }
  if (!is.list(cdm)) {
    cli::cli_abort("Argument 'cdm' must be a 'cdm_reference', 'cohort_table', or named list of OMOP tables.")
  }

  cdmLabel <- tryCatch(CDMConnector::cdmName(cdm), error = function(e) NULL)
  if (is.null(cdmLabel) || !nzchar(cdmLabel)) {
    cdmLabel <- attr(cdm, "cdm_name")
    if (is.null(cdmLabel) || !nzchar(cdmLabel)) cdmLabel <- "omop_cdm"
  }

  tblNames <- names(cdm)
  hasPerson <- "person" %in% tblNames
  hasVisit <- "visit_occurrence" %in% tblNames

  if (!hasPerson || !hasVisit) {
    missingCore <- setdiff(c("person", "visit_occurrence"), tblNames)
    blockedChecks <- tibble::tibble(
      check_id = "core_tables",
      domain = "Core Structure",
      check_label = "Required OMOP tables present (person, visit_occurrence)",
      why_it_matters = "Required to identify subjects and healthcare encounters",
      coverage = 0.0,
      status = "Limited",
      detail = paste("Missing:", paste(missingCore, collapse = ", "))
    )
    routing <- list(
      heor_viable = FALSE,
      overall_status = "Blocked",
      block_reason = paste("Missing core OMOP tables:", paste(missingCore, collapse = ", ")),
      jurisdiction = if (jurisdiction == "auto") "es_sns" else jurisdiction,
      encounter_grain = "visit_occurrence",
      inpatient_episodes = "spell",
      provider_path = "visit_occurrence",
      specialty_mode = "omop_standard",
      grouper_system = "none",
      principal_strategy = "status",
      cost_strategy = "none"
    )
    out <- list(
      cdm_name = cdmLabel,
      overall_status = "Blocked",
      heor_viable = FALSE,
      checks = blockedChecks,
      hospital_overview = tibble::tibble(),
      visit_structure = tibble::tibble(),
      specialty_summary = list(),
      specialty_matrix = tibble::tibble(),
      cost_summary = list(),
      routing_plan = routing
    )
    attr(out, "routing_plan") <- routing
    class(out) <- c("omopheor_readiness", "hermes_readiness", "list")
    return(out)
  }

  # Scope subjects if cohort provided
  cohortHasCodelist <- FALSE
  scopedPersonIds <- NULL
  if (!is.null(cohort)) {
    cohortTbl <- if (is.character(cohort)) {
      if (!cohort %in% tblNames) {
        cli::cli_abort("Cohort table '{cohort}' not found in cdm.")
      }
      cdm[[cohort]]
    } else {
      cohort
    }
    cohortHasCodelist <- !is.null(attr(cohortTbl, "cohort_codelist"))
    cCols <- colnames(cohortTbl)
    pCol <- if ("subject_id" %in% cCols) "subject_id" else "person_id"
    scopedDf <- cohortTbl |>
      dplyr::select(person_id = dplyr::all_of(pCol)) |>
      dplyr::distinct() |>
      dplyr::collect()
    scopedPersonIds <- unique(as.integer(scopedDf$person_id))
  }

  personDf <- cdm$person |>
    dplyr::select("person_id", dplyr::any_of(c("gender_concept_id", "year_of_birth"))) |>
    dplyr::collect()
  if (!is.null(scopedPersonIds)) {
    personDf <- personDf |> dplyr::filter(.data$person_id %in% scopedPersonIds)
  }
  nPersons <- nrow(personDf)

  # Probe 1: Observation period integrity
  nBadObs <- 0L
  obsCoverage <- 0.0
  if ("observation_period" %in% tblNames && nPersons > 0L) {
    obsDf <- cdm$observation_period |>
      dplyr::select(
        "person_id",
        "observation_period_start_date",
        "observation_period_end_date"
      ) |>
      dplyr::collect()
    if (!is.null(scopedPersonIds)) {
      obsDf <- obsDf |> dplyr::filter(.data$person_id %in% scopedPersonIds)
    }
    badMask <- !is.na(obsDf$observation_period_start_date) &
      !is.na(obsDf$observation_period_end_date) &
      as.Date(obsDf$observation_period_end_date) < as.Date(obsDf$observation_period_start_date)
    nBadObs <- sum(badMask, na.rm = TRUE)
    validObsPersons <- unique(obsDf$person_id[!badMask])
    obsCoverage <- length(intersect(personDf$person_id, validObsPersons)) / max(nPersons, 1L)
  } else if (nPersons > 0L) {
    obsCoverage <- 1.0
  }

  # Probe 2: Visit structure & grain (visit_occurrence vs visit_detail)
  voQuery <- cdm$visit_occurrence |>
    dplyr::select(
      "visit_occurrence_id",
      "person_id",
      "visit_concept_id",
      "visit_start_date",
      dplyr::any_of(c(
        "visit_end_date",
        "provider_id",
        "care_site_id",
        "admitted_from_concept_id",
        "admitting_source_concept_id",
        "admitted_from_source_value",
        "admitting_source_value",
        "discharged_to_concept_id",
        "discharge_to_concept_id",
        "discharged_to_source_value",
        "discharge_to_source_value"
      ))
    )
  if (!is.null(scopedPersonIds)) {
    voQuery <- voQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
  }
  voDf <- voQuery |> dplyr::collect()
  if (!is.null(studyRange) && length(studyRange) == 2L) {
    sStart <- as.Date(studyRange[1])
    sEnd <- as.Date(studyRange[2])
    voDf <- voDf |>
      dplyr::filter(
        as.Date(.data$visit_start_date) >= sStart &
          as.Date(.data$visit_start_date) <= sEnd
      )
  }

  nVo <- nrow(voDf)
  personsWithVisit <- length(unique(voDf$person_id))
  visitAvailability <- if (nPersons > 0L) personsWithVisit / nPersons else 0.0

  inpatientConcepts <- c(9201L, 262L, 8717L, 581379L, 32037L)
  outpatientConcepts <- c(9202L)
  primaryCareConcepts <- c(581477L)
  emergencyConcepts <- c(9203L, 581478L)

  nInpVo <- sum(voDf$visit_concept_id %in% inpatientConcepts, na.rm = TRUE)
  nOutVo <- sum(voDf$visit_concept_id %in% outpatientConcepts, na.rm = TRUE)
  nPcVo <- sum(voDf$visit_concept_id %in% primaryCareConcepts, na.rm = TRUE)
  nEmVo <- sum(voDf$visit_concept_id %in% emergencyConcepts, na.rm = TRUE)

  personsInp <- length(unique(voDf$person_id[voDf$visit_concept_id %in% inpatientConcepts]))
  personsOut <- length(unique(voDf$person_id[voDf$visit_concept_id %in% c(outpatientConcepts, primaryCareConcepts)]))
  personsPc <- length(unique(voDf$person_id[voDf$visit_concept_id %in% primaryCareConcepts]))
  personsEm <- length(unique(voDf$person_id[voDf$visit_concept_id %in% c(emergencyConcepts, 262L)]))

  voWithProvider <- if ("provider_id" %in% colnames(voDf)) {
    sum(!is.na(voDf$provider_id) & voDf$provider_id != 0L)
  } else {
    0L
  }

  vdExists <- "visit_detail" %in% tblNames
  nVd <- 0L
  nVdWithProvider <- 0L
  vdVoRatio <- NA_real_
  pctMultiVd <- NA_real_
  nInpVd <- 0L
  inpMultiVd <- FALSE
  vdDf <- tibble::tibble()

  if (vdExists) {
    vdQuery <- cdm$visit_detail |>
      dplyr::select(
        "visit_detail_id",
        "person_id",
        dplyr::any_of(c(
          "visit_occurrence_id",
          "visit_detail_concept_id",
          "visit_detail_start_date",
          "visit_detail_end_date",
          "provider_id"
        ))
      )
    if (!is.null(scopedPersonIds)) {
      vdQuery <- vdQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
    }
    vdDf <- vdQuery |> dplyr::collect()
    nVd <- nrow(vdDf)
    if (nVo > 0L && nVd > 0L) {
      vdVoRatio <- round(nVd / nVo, 2)
      if ("visit_occurrence_id" %in% colnames(vdDf)) {
        vdCounts <- vdDf |>
          dplyr::filter(!is.na(.data$visit_occurrence_id)) |>
          dplyr::count(.data$visit_occurrence_id)
        if (nrow(vdCounts) > 0L) {
          pctMultiVd <- round(mean(vdCounts$n > 1L), 4)
        }
      }
    }
    if ("provider_id" %in% colnames(vdDf) && nVd > 0L) {
      nVdWithProvider <- sum(!is.na(vdDf$provider_id) & vdDf$provider_id != 0L)
    }
    if ("visit_detail_concept_id" %in% colnames(vdDf) && nVd > 0L) {
      nInpVd <- sum(vdDf$visit_detail_concept_id %in% inpatientConcepts, na.rm = TRUE)
      inpMultiVd <- nInpVd > nInpVo && nInpVo > 0L
    }
  }

  vdPrimary <- !is.na(vdVoRatio) && vdVoRatio > 1.5
  useVdProviderPath <- vdExists && nVdWithProvider > voWithProvider
  encounterGrain <- if (vdPrimary) "visit_detail" else "visit_occurrence"
  inpatientEpisodes <- if (inpMultiVd) "visit_detail" else "spell"
  providerPath <- if (useVdProviderPath) "visit_detail" else "visit_occurrence"

  visitStructureTbl <- tibble::tibble(
    metric = c(
      "Total encounter records",
      "Records with provider_id linked",
      "VD : VO ratio",
      "Share of VOs with >1 VD row"
    ),
    visit_occurrence = c(
      as.character(nVo),
      sprintf("%d (%.1f%%)", voWithProvider, 100 * voWithProvider / max(nVo, 1L)),
      "-",
      "-"
    ),
    visit_detail = c(
      if (vdExists) as.character(nVd) else "0 (absent)",
      if (vdExists && nVd > 0L) sprintf("%d (%.1f%%)", nVdWithProvider, 100 * nVdWithProvider / max(nVd, 1L)) else "N/A",
      if (!is.na(vdVoRatio)) sprintf("%.2fx", vdVoRatio) else "N/A",
      if (!is.na(pctMultiVd)) sprintf("%.1f%%", 100 * pctMultiVd) else "N/A"
    )
  )

  # Probe 3: Provider specialty completeness & granularity
  denomGrainRecords <- if (useVdProviderPath) nVd else nVo
  providerLinkedCov <- if (denomGrainRecords > 0L) {
    (if (useVdProviderPath) nVdWithProvider else voWithProvider) / denomGrainRecords
  } else {
    0.0
  }

  pctConceptUsable <- 0.0
  pctConceptZero <- 0.0
  pctConceptNa <- 1.0
  pctSourcePopulated <- 0.0
  nConceptCats <- 0L
  nSourceCats <- 0L
  granRatio <- 1.0
  specialtyMatrix <- tibble::tibble()

  if ("provider" %in% tblNames && denomGrainRecords > 0L) {
    provDf <- cdm$provider |>
      dplyr::select(
        "provider_id",
        dplyr::any_of(c("specialty_concept_id", "specialty_source_value"))
      ) |>
      dplyr::collect()
    if (!"specialty_concept_id" %in% colnames(provDf)) {
      provDf$specialty_concept_id <- NA_integer_
    }
    if (!"specialty_source_value" %in% colnames(provDf)) {
      provDf$specialty_source_value <- NA_character_
    }

    grainBase <- if (useVdProviderPath) {
      if (!"provider_id" %in% colnames(vdDf)) vdDf$provider_id <- NA_integer_
      vdDf |> dplyr::select("provider_id")
    } else {
      if (!"provider_id" %in% colnames(voDf)) voDf$provider_id <- NA_integer_
      voDf |> dplyr::select("provider_id")
    }

    joinedSpec <- grainBase |>
      dplyr::left_join(provDf, by = "provider_id")

    nTotSpec <- nrow(joinedSpec)
    usableConcept <- !is.na(joinedSpec$specialty_concept_id) & joinedSpec$specialty_concept_id != 0L
    zeroConcept <- !is.na(joinedSpec$specialty_concept_id) & joinedSpec$specialty_concept_id == 0L
    naConcept <- is.na(joinedSpec$specialty_concept_id)
    usableSource <- !is.na(joinedSpec$specialty_source_value) & trimws(as.character(joinedSpec$specialty_source_value)) != ""

    pctConceptUsable <- sum(usableConcept) / max(nTotSpec, 1L)
    pctConceptZero <- sum(zeroConcept) / max(nTotSpec, 1L)
    pctConceptNa <- sum(naConcept) / max(nTotSpec, 1L)
    pctSourcePopulated <- sum(usableSource) / max(nTotSpec, 1L)

    nConceptCats <- length(unique(joinedSpec$specialty_concept_id[usableConcept]))
    nSourceCats <- length(unique(trimws(as.character(joinedSpec$specialty_source_value[usableSource]))))
    if (nConceptCats > 0L && nSourceCats > 0L) {
      granRatio <- round(nSourceCats / nConceptCats, 2)
    }

    specialtyMatrix <- joinedSpec |>
      dplyr::mutate(
        specialty_source_value = ifelse(
          is.na(.data$specialty_source_value) | trimws(as.character(.data$specialty_source_value)) == "",
          "<missing>",
          trimws(as.character(.data$specialty_source_value))
        )
      ) |>
      dplyr::group_by(.data$specialty_source_value, .data$specialty_concept_id) |>
      dplyr::summarise(n_records = dplyr::n(), .groups = "drop") |>
      dplyr::arrange(dplyr::desc(.data$n_records))
  }

  usableSpecialtyCov <- max(pctConceptUsable, pctSourcePopulated)
  specialtyMode <- if ((granRatio >= 3.0 && pctSourcePopulated >= minCoverageReview) ||
    (pctConceptUsable < minCoverageReview && pctSourcePopulated >= minCoverageReady)) {
    "omop_source"
  } else {
    "omop_standard"
  }

  # Probe 4: Hospital casemix readiness
  inpStays <- voDf |> dplyr::filter(.data$visit_concept_id %in% inpatientConcepts)
  nInpStays <- nrow(inpStays)

  admitCov <- 0.0
  dischargeCov <- 0.0
  primaryDxCov <- 0.0
  secondaryDxCov <- 0.0
  inpProcCov <- 0.0
  dxVocabCounts <- c()
  prVocabCounts <- c()

  if (nInpStays > 0L) {
    admitCols <- intersect(
      c("admitted_from_concept_id", "admitting_source_concept_id", "admitted_from_source_value", "admitting_source_value"),
      colnames(inpStays)
    )
    if (length(admitCols) > 0L) {
      hasAdmit <- rep(FALSE, nInpStays)
      for (ac in admitCols) {
        vals <- inpStays[[ac]]
        hasAdmit <- hasAdmit | (!is.na(vals) & as.character(vals) != "" & as.character(vals) != "0")
      }
      # ER+Inpatient concept 262 inherently encodes emergency admission
      hasAdmit <- hasAdmit | (inpStays$visit_concept_id == 262L)
      admitCov <- mean(hasAdmit)
    } else {
      admitCov <- mean(inpStays$visit_concept_id == 262L)
    }

    dischCols <- intersect(
      c("discharged_to_concept_id", "discharge_to_concept_id", "discharged_to_source_value", "discharge_to_source_value"),
      colnames(inpStays)
    )
    hasDisch <- rep(FALSE, nInpStays)
    if (length(dischCols) > 0L) {
      for (dc in dischCols) {
        vals <- inpStays[[dc]]
        hasDisch <- hasDisch | (!is.na(vals) & as.character(vals) != "" & as.character(vals) != "0")
      }
    }
    if ("death" %in% tblNames) {
      deathIds <- cdm$death |>
        dplyr::select("person_id") |>
        dplyr::collect()
      hasDisch <- hasDisch | (inpStays$person_id %in% deathIds$person_id)
    }
    dischargeCov <- mean(hasDisch)

    # Check diagnoses linked to inpatient stays
    if ("condition_occurrence" %in% tblNames) {
      condQuery <- cdm$condition_occurrence |>
        dplyr::select(
          "person_id",
          dplyr::any_of(c(
            "visit_occurrence_id",
            "condition_concept_id",
            "condition_source_concept_id",
            "condition_status_concept_id",
            "condition_type_concept_id",
            "condition_start_date"
          ))
        )
      if (!is.null(scopedPersonIds)) {
        condQuery <- condQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
      }
      condDf <- condQuery |> dplyr::collect()

      inpCond <- if ("visit_occurrence_id" %in% colnames(condDf) && any(!is.na(condDf$visit_occurrence_id))) {
        condDf |> dplyr::filter(.data$visit_occurrence_id %in% inpStays$visit_occurrence_id)
      } else {
        condDf |>
          dplyr::inner_join(
            inpStays |> dplyr::select("visit_occurrence_id", "person_id", "visit_start_date", "visit_end_date"),
            by = "person_id",
            relationship = "many-to-many"
          ) |>
          dplyr::filter(
            as.Date(.data$condition_start_date) >= as.Date(.data$visit_start_date) &
              as.Date(.data$condition_start_date) <= as.Date(dplyr::coalesce(.data$visit_end_date, .data$visit_start_date))
          )
      }

      if (nrow(inpCond) > 0L) {
        primaryStatuses <- c(32901L, 32902L, 32903L)
        if ("condition_status_concept_id" %in% colnames(inpCond)) {
          staysWithPrimary <- unique(inpCond$visit_occurrence_id[inpCond$condition_status_concept_id %in% primaryStatuses])
          primaryDxCov <- length(intersect(inpStays$visit_occurrence_id, staysWithPrimary)) / nInpStays
        }
        dxPerStay <- inpCond |> dplyr::count(.data$visit_occurrence_id)
        staysWithSecondary <- sum(dxPerStay$n >= 2L)
        secondaryDxCov <- staysWithSecondary / nInpStays

        if ("concept" %in% tblNames) {
          cIds <- unique(stats::na.omit(c(
            if ("condition_source_concept_id" %in% colnames(inpCond)) inpCond$condition_source_concept_id else integer(),
            if ("condition_concept_id" %in% colnames(inpCond)) inpCond$condition_concept_id else integer()
          )))
          cIds <- cIds[cIds != 0L]
          if (length(cIds) > 0L) {
            cVocab <- cdm$concept |>
              dplyr::filter(.data$concept_id %in% cIds) |>
              dplyr::select("concept_id", "vocabulary_id") |>
              dplyr::collect()
            dxVocabCounts <- table(cVocab$vocabulary_id)
          }
        }
      }
    }

    # Check procedures linked to inpatient stays
    if ("procedure_occurrence" %in% tblNames) {
      procDf <- cdm$procedure_occurrence |>
        dplyr::select(
          "person_id",
          dplyr::any_of(c(
            "visit_occurrence_id",
            "procedure_concept_id",
            "procedure_source_concept_id",
            "procedure_date"
          ))
        ) |>
        dplyr::collect()
      if (!is.null(scopedPersonIds)) {
        procDf <- procDf |> dplyr::filter(.data$person_id %in% scopedPersonIds)
      }

      inpProc <- if ("visit_occurrence_id" %in% colnames(procDf) && any(!is.na(procDf$visit_occurrence_id))) {
        procDf |> dplyr::filter(.data$visit_occurrence_id %in% inpStays$visit_occurrence_id)
      } else {
        procDf |>
          dplyr::inner_join(
            inpStays |> dplyr::select("visit_occurrence_id", "person_id", "visit_start_date", "visit_end_date"),
            by = "person_id",
            relationship = "many-to-many"
          ) |>
          dplyr::filter(
            as.Date(.data$procedure_date) >= as.Date(.data$visit_start_date) &
              as.Date(.data$procedure_date) <= as.Date(dplyr::coalesce(.data$visit_end_date, .data$visit_start_date))
          )
      }

      if (nrow(inpProc) > 0L) {
        inpProcCov <- length(unique(inpProc$visit_occurrence_id)) / nInpStays
        if ("concept" %in% tblNames) {
          pIds <- unique(stats::na.omit(c(
            if ("procedure_source_concept_id" %in% colnames(inpProc)) inpProc$procedure_source_concept_id else integer(),
            if ("procedure_concept_id" %in% colnames(inpProc)) inpProc$procedure_concept_id else integer()
          )))
          pIds <- pIds[pIds != 0L]
          if (length(pIds) > 0L) {
            pVocab <- cdm$concept |>
              dplyr::filter(.data$concept_id %in% pIds) |>
              dplyr::select("concept_id", "vocabulary_id") |>
              dplyr::collect()
            prVocabCounts <- table(pVocab$vocabulary_id)
          }
        }
      }
    }
  }

  # Probe 5: Cost & Native DRG readiness
  hasCostTbl <- "cost" %in% tblNames
  costVisitCov <- 0.0
  paidCostCov <- 0.0
  nativeDrgCov <- 0.0
  detectedDrgVocab <- "none"
  nCostRows <- 0L

  if (hasCostTbl) {
    costDf <- cdm$cost |> dplyr::collect()
    nCostRows <- nrow(costDf)
    if (nCostRows > 0L && nVo > 0L) {
      visitCosts <- costDf |>
        dplyr::filter(.data$cost_domain_id == "Visit" & .data$cost_event_id %in% voDf$visit_occurrence_id)

      linkedVisitIds <- unique(visitCosts$cost_event_id)
      costVisitCov <- length(linkedVisitIds) / nVo

      paidVals <- rep(NA_real_, nrow(visitCosts))
      if ("total_paid" %in% colnames(visitCosts)) {
        paidVals <- as.numeric(visitCosts$total_paid)
      }
      if ("total_charge" %in% colnames(visitCosts)) {
        paidVals <- dplyr::coalesce(paidVals, as.numeric(visitCosts$total_charge))
      }
      paidVisitIds <- unique(visitCosts$cost_event_id[!is.na(paidVals) & paidVals > 0])
      paidCostCov <- length(paidVisitIds) / nVo

      # Also allow domain-level positive costs (Condition/Drug/Procedure) if Visit cost rows aren't sole source
      if (paidCostCov == 0.0 && "total_paid" %in% colnames(costDf)) {
        if (any(!is.na(costDf$total_paid) & as.numeric(costDf$total_paid) > 0)) {
          paidCostCov <- min(1.0, sum(!is.na(costDf$total_paid) & as.numeric(costDf$total_paid) > 0) / max(nVo, 1L))
        }
      }

      if (nInpStays > 0L) {
        inpCostRows <- visitCosts |> dplyr::filter(.data$cost_event_id %in% inpStays$visit_occurrence_id)
        hasDrgSrc <- "drg_source_value" %in% colnames(inpCostRows) &&
          any(!is.na(inpCostRows$drg_source_value) & trimws(as.character(inpCostRows$drg_source_value)) != "")
        hasDrgCid <- "drg_concept_id" %in% colnames(inpCostRows) &&
          any(!is.na(inpCostRows$drg_concept_id) & inpCostRows$drg_concept_id != 0L)

        if (hasDrgSrc || hasDrgCid) {
          drgMask <- rep(FALSE, nrow(inpCostRows))
          if ("drg_source_value" %in% colnames(inpCostRows)) {
            sv <- trimws(as.character(inpCostRows$drg_source_value))
            drgMask <- drgMask | (!is.na(sv) & sv != "")
            nonEmptySv <- sv[!is.na(sv) & sv != ""]
            if (any(grepl("APR|GRD|\\d+-\\d", nonEmptySv, ignore.case = TRUE))) {
              detectedDrgVocab <- "APR-GRD"
            } else if (any(grepl("^[A-Z]{2}\\d{2}[A-Z]$", nonEmptySv))) {
              detectedDrgVocab <- "HRG"
            } else {
              detectedDrgVocab <- "MS-DRG"
            }
          }
          if ("drg_concept_id" %in% colnames(inpCostRows)) {
            drgMask <- drgMask | (!is.na(inpCostRows$drg_concept_id) & inpCostRows$drg_concept_id != 0L)
            if (detectedDrgVocab == "none") detectedDrgVocab <- "OMOP-DRG"
          }
          nativeDrgCov <- length(unique(inpCostRows$cost_event_id[drgMask])) / nInpStays
        }
      }
    }
  }

  # Resolve grouper system & jurisdiction
  nIcd10uk <- if ("ICD10" %in% names(dxVocabCounts)) as.integer(dxVocabCounts[["ICD10"]]) else 0L
  nOpcs4 <- if ("OPCS4" %in% names(prVocabCounts)) as.integer(prVocabCounts[["OPCS4"]]) else 0L
  nIcd10cm <- sum(as.integer(dxVocabCounts[names(dxVocabCounts) %in% c("ICD10CM", "CIE10ES")]))
  nIcd10pcs <- sum(as.integer(prVocabCounts[names(prVocabCounts) %in% c("ICD10PCS", "CIE10ES")]))

  useVocabFallback <- FALSE
  useSnomedBridge <- FALSE
  if (nIcd10cm == 0L && nIcd10uk == 0L && "SNOMED" %in% names(dxVocabCounts)) {
    if ("concept_relationship" %in% tblNames && "concept" %in% tblNames) {
      nCr <- cdm$concept_relationship |>
        dplyr::filter(.data$relationship_id == "Maps to") |>
        utils::head(5L) |>
        dplyr::collect() |>
        nrow()
      if (nCr > 0L) {
        useVocabFallback <- TRUE
      }
    }
    if (!useVocabFallback && jurisdiction != "uk_nhs") {
      useSnomedBridge <- TRUE
    }
  }

  grouperSystem <- if (nIcd10uk > 0L) {
    "hrg4plus"
  } else if (nIcd10cm > 0L || useVocabFallback || useSnomedBridge) {
    "msdrg"
  } else {
    "none"
  }

  resolvedJurisdiction <- if (jurisdiction != "auto") {
    jurisdiction
  } else if (grouperSystem == "hrg4plus" || detectedDrgVocab == "HRG") {
    "uk_nhs"
  } else if (detectedDrgVocab == "APR-GRD" || "CIE10ES" %in% c(names(dxVocabCounts), names(prVocabCounts))) {
    "es_sns"
  } else if (grouperSystem == "msdrg") {
    "us_cms"
  } else {
    "es_sns"
  }

  principalStrategy <- if (primaryDxCov >= minCoverageReview) {
    "status"
  } else if (cohortHasCodelist) {
    "cohort_codelist"
  } else {
    "first"
  }

  costStrategy <- if (paidCostCov >= minCoverageReview) {
    "native_cost"
  } else if (nativeDrgCov >= minCoverageReview) {
    "native_drg_tariff"
  } else if (grouperSystem %in% c("msdrg", "hrg4plus") && nInpStays > 0L) {
    "opendrg_tariff"
  } else {
    "unit_tariff"
  }

  classifyStatus <- function(cov) {
    if (is.na(cov)) return("Limited")
    if (cov >= minCoverageReady) "Ready" else if (cov >= minCoverageReview) "Review" else "Limited"
  }

  inpPersonShare <- if (nPersons > 0L) personsInp / nPersons else 0.0
  outPersonShare <- if (nPersons > 0L) personsOut / nPersons else 0.0
  pcPersonShare <- if (nPersons > 0L) personsPc / nPersons else 0.0
  emPersonShare <- if (nPersons > 0L) personsEm / nPersons else 0.0

  checksTbl <- tibble::tibble(
    check_id = c(
      "visit_records",
      "observation_periods",
      "primary_care_visits",
      "outpatient_visits",
      "inpatient_visits",
      "emergency_visits",
      "provider_linked",
      "provider_specialty",
      "cost_available"
    ),
    domain = c(
      "Visits & Encounters",
      "Core Structure",
      "Visits & Encounters",
      "Visits & Encounters",
      "Hospital Data",
      "Visits & Encounters",
      "Provider Specialty",
      "Provider Specialty",
      "Cost Readiness"
    ),
    check_label = c(
      "Visit records available",
      "Valid observation periods",
      "Primary care visits present",
      "Outpatient visits present",
      "Inpatient visits present",
      "Emergency care visits present",
      "Provider linked to visit",
      "Usable provider specialty",
      "Cost information available"
    ),
    why_it_matters = c(
      "Required to capture healthcare resource use (HCRU)",
      "Required to define baseline and follow-up time at risk",
      "Needed for primary care resource use and PSSRU/consultation costing",
      "Required for outpatient HCRU and specialty tariff analyses",
      "Required for hospitalisation HCRU and DRG/HRG casemix costing",
      "Required for emergency department HCRU and tariff analyses",
      "Needed for provider- and specialty-stratified costing",
      "Enables specialty-specific unit costs (standard or source)",
      "Direct OMOP COST availability (otherwise fallback tariffs used)"
    ),
    coverage = round(c(
      visitAvailability,
      obsCoverage,
      pcPersonShare,
      outPersonShare,
      inpPersonShare,
      emPersonShare,
      providerLinkedCov,
      usableSpecialtyCov,
      paidCostCov
    ), 4),
    status = c(
      classifyStatus(visitAvailability),
      classifyStatus(obsCoverage),
      classifyStatus(pcPersonShare),
      classifyStatus(outPersonShare),
      classifyStatus(inpPersonShare),
      classifyStatus(emPersonShare),
      classifyStatus(providerLinkedCov),
      classifyStatus(usableSpecialtyCov),
      classifyStatus(paidCostCov)
    ),
    detail = c(
      sprintf("%d / %d subjects with >=1 visit (grain: %s)", personsWithVisit, nPersons, encounterGrain),
      sprintf("%d inverted date rows detected", nBadObs),
      sprintf("%d primary care VO rows", nPcVo),
      sprintf("%d outpatient VO rows", nOutVo),
      sprintf("%d inpatient stays across %d subjects", nInpStays, personsInp),
      sprintf("%d emergency VO rows", nEmVo),
      sprintf("Path: %s", providerPath),
      sprintf("Mode: %s (granularity ratio: %.2fx)", specialtyMode, granRatio),
      sprintf("Strategy: %s (native DRG cov: %.1f%%)", costStrategy, 100 * nativeDrgCov)
    )
  )

  hospitalOverview <- tibble::tibble(
    check = c(
      "Inpatient visits present",
      "Admission method / source",
      "Discharge method / mortality",
      "Primary condition status",
      "Secondary conditions (>=2 dx)",
      "Inpatient procedures",
      "Native DRG / HRG codes"
    ),
    coverage = round(c(
      inpPersonShare,
      admitCov,
      dischargeCov,
      primaryDxCov,
      secondaryDxCov,
      inpProcCov,
      nativeDrgCov
    ), 4),
    status = c(
      classifyStatus(inpPersonShare),
      classifyStatus(admitCov),
      classifyStatus(dischargeCov),
      classifyStatus(primaryDxCov),
      classifyStatus(secondaryDxCov),
      classifyStatus(inpProcCov),
      classifyStatus(nativeDrgCov)
    )
  )

  heorViable <- nPersons > 0L && nVo > 0L
  overallStatus <- if (!heorViable) {
    "Blocked"
  } else if (visitAvailability >= minCoverageReady &&
    (paidCostCov >= minCoverageReady || grouperSystem != "none" || nativeDrgCov >= minCoverageReady)) {
    "Ready"
  } else {
    "Review"
  }

  routing <- list(
    heor_viable = heorViable,
    overall_status = overallStatus,
    block_reason = if (heorViable) NULL else "No subjects or healthcare visit records found in CDM.",
    jurisdiction = resolvedJurisdiction,
    encounter_grain = encounterGrain,
    inpatient_episodes = inpatientEpisodes,
    provider_path = providerPath,
    specialty_mode = specialtyMode,
    granularity_ratio = granRatio,
    grouper_system = grouperSystem,
    vocabulary_fallback = useVocabFallback,
    snomed_bridge = useSnomedBridge,
    principal_strategy = principalStrategy,
    cost_strategy = costStrategy,
    detected_drg_vocab = detectedDrgVocab,
    bad_observation_periods = nBadObs
  )

  out <- list(
    cdm_name = cdmLabel,
    n_persons = nPersons,
    n_visits = nVo,
    n_inpatient_stays = nInpStays,
    overall_status = overallStatus,
    heor_viable = heorViable,
    checks = checksTbl,
    hospital_overview = hospitalOverview,
    visit_structure = visitStructureTbl,
    specialty_summary = list(
      pct_concept_usable = pctConceptUsable,
      pct_concept_zero = pctConceptZero,
      pct_concept_na = pctConceptNa,
      pct_source_populated = pctSourcePopulated,
      n_concept_categories = nConceptCats,
      n_source_categories = nSourceCats,
      granularity_ratio = granRatio,
      recommended_mode = specialtyMode
    ),
    specialty_matrix = specialtyMatrix,
    cost_summary = list(
      cost_table_present = hasCostTbl,
      n_cost_rows = nCostRows,
      visit_cost_coverage = costVisitCov,
      paid_cost_coverage = paidCostCov,
      native_drg_coverage = nativeDrgCov,
      detected_drg_vocabulary = detectedDrgVocab,
      recommended_strategy = costStrategy
    ),
    routing_plan = routing
  )
  attr(out, "routing_plan") <- routing
  class(out) <- c("omopheor_readiness", "hermes_readiness", "list")
  out
}

#' @rdname assessHeReadiness
#' @export
assess_he_readiness <- assessHeReadiness

#' Check Whether an OMOP CDM Passes the HEOR Readiness Gate
#'
#' @param readiness An `omopheor_readiness` object returned by [assessHeReadiness()].
#' @param allowReview Logical; if `TRUE` (default), both `"Ready"` and `"Review"`
#'   statuses pass the gate (using automated `opendrg` / reference tariff fallbacks).
#'   If `FALSE`, only `"Ready"` passes.
#'
#' @return Logical scalar (`TRUE` or `FALSE`).
#' @export
isHeReady <- function(readiness, allowReview = TRUE) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object from assessHeReadiness().")
  }
  if (!isTRUE(readiness$heor_viable)) {
    return(FALSE)
  }
  if (isTRUE(allowReview)) {
    readiness$overall_status %in% c("Ready", "Review")
  } else {
    identical(readiness$overall_status, "Ready")
  }
}

#' @rdname isHeReady
#' @export
is_he_ready <- isHeReady

#' Extract Automated HEOR Routing Plan from a Readiness Assessment
#'
#' @param readiness An `omopheor_readiness` object returned by [assessHeReadiness()].
#'
#' @return A named list describing the recommended jurisdiction, encounter grain,
#'   specialty mode, casemix grouper, principal diagnosis strategy, and cost strategy.
#' @export
routingPlan <- function(readiness) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object from assessHeReadiness().")
  }
  readiness$routing_plan
}

#' @rdname routingPlan
#' @export
routing_plan <- routingPlan

#' @export
print.omopheor_readiness <- function(x, ...) {
  cat(sprintf(
    "<omopHeor HE Readiness> CDM: %s | Status: %s | Viable: %s\n",
    x$cdm_name, x$overall_status, x$heor_viable
  ))
  rp <- x$routing_plan
  cat(sprintf(
    "Routing -> Jurisdiction: %s | Grain: %s | Specialty: %s | Grouper: %s (%s) | Cost: %s\n",
    rp$jurisdiction, rp$encounter_grain, rp$specialty_mode,
    rp$grouper_system, rp$principal_strategy, rp$cost_strategy
  ))
  if (nrow(x$checks) > 0L) {
    for (i in seq_len(nrow(x$checks))) {
      r <- x$checks[i, ]
      cat(sprintf(
        "  [%s] %-30s %5.1f%%  (%s)\n",
        r$status, r$check_label, 100 * r$coverage, r$detail
      ))
    }
  }
  invisible(x)
}
