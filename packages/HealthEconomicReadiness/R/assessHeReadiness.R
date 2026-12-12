#' Assess Health Economic Data Readiness of an OMOP CDM
#'
#' @description
#' Evaluates whether an OMOP Common Data Model (CDM) database can support Health
#' Economics and Outcomes Research (HEOR) by cleanly separating two concepts:
#' 1. **Datasource Setting Scope (`setting_scope`)**: Which care settings exist
#'    in the CDM (`Captured` vs. `Not Captured`) alongside descriptive patient
#'    utilization prevalence (never penalized as missing data, since zero
#'    utilization is a valid clinical state).
#' 2. **Conditional Event-Level Completeness (`checks`)**: Graded `"Ready"`,
#'    `"Review"`, `"Limited"`, or `"Not Applicable"` strictly using **recorded
#'    events** as denominators (e.g., mapped `visit_concept_id != 0` among
#'    visits, plausible closed LOS `<= maxPlausibleLos` among inpatient stays,
#'    structured EHR vs. NLP `32858` coding among stays, provider/specialty
#'    completeness among encounters, and native cost/DRG coverage among visits).
#'
#' @param cdm A `cdm_reference`, a `cohort_table` (whose parent `cdm_reference`
#'   is resolved automatically), or a named list of OMOP tables.
#' @param cohort Optional cohort table name in `cdm` or `cohort_table` object to
#'   scope readiness checks to a target study population. Default: `NULL`.
#' @param studyRange Optional Date vector of length 2 (`c(startDate, endDate)`)
#'   restricting visits evaluated. Default: `NULL`.
#' @param jurisdiction Optional target jurisdiction hint: `"auto"`, `"uk_nhs"`,
#'   `"es_sns"`, or `"us_cms"`. Default: `"auto"`.
#' @param maxPlausibleLos Integer maximum acute inpatient length of stay (days)
#'   before an episode is flagged as potentially unclosed/outlier. Default: `90L`.
#' @param minCoverageReady Numeric proportion in `(0, 1]` above which an
#'   event-level completeness check is classified as `"Ready"`. Default: `0.80`.
#' @param minCoverageReview Numeric proportion in `(0, 1]` above which an
#'   event-level completeness check is classified as `"Review"`. Default: `0.50`.
#'
#' @return An S3 object of class `c("omopheor_readiness", "hermes_readiness", "list")`
#'   containing `overall_status`, `heor_viable`, `setting_scope`, `checks`,
#'   `hospital_overview`, `visit_structure`, `specialty_summary`,
#'   `specialty_matrix`, `cost_summary`, and `routing_plan`.
#' @examples
#' cdm <- list(
#'   person = tibble::tibble(person_id = 1:2, gender_concept_id = 8507L, year_of_birth = 1965L),
#'   visit_occurrence = tibble::tibble(
#'     visit_occurrence_id = 1:2, person_id = 1:2, visit_concept_id = c(9201L, 9202L),
#'     visit_start_date = as.Date(c("2024-01-10", "2024-02-01")),
#'     visit_end_date = as.Date(c("2024-01-14", "2024-02-01"))
#'   )
#' )
#' res <- assessHeReadiness(cdm)
#' isHeReady(res)
#' routingPlan(res)$cost_strategy
#' @export
assessHeReadiness <- function(
  cdm,
  cohort = NULL,
  studyRange = NULL,
  jurisdiction = c("auto", "uk_nhs", "es_sns", "us_cms"),
  maxPlausibleLos = 90L,
  minCoverageReady = 0.80,
  minCoverageReview = 0.50
) {
  jurisdiction <- match.arg(jurisdiction)
  maxPlausibleLos <- as.integer(maxPlausibleLos)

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
      denominator_unit = "tables",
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
      vocabulary_fallback = FALSE,
      snomed_bridge = FALSE,
      principal_strategy = "status",
      cost_strategy = "none"
    )
    out <- list(
      cdm_name = cdmLabel,
      overall_status = "Blocked",
      heor_viable = FALSE,
      setting_scope = tibble::tibble(),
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

  pQuery <- cdm$person |>
    dplyr::select("person_id", dplyr::any_of(c("gender_concept_id", "year_of_birth")))
  if (!is.null(scopedPersonIds)) {
    pQuery <- pQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
  }
  personDf <- pQuery |> dplyr::collect()
  nPersons <- nrow(personDf)

  # Probe 1: Observation period validity (record/person structural check)
  nBadObs <- 0L
  obsCoverage <- NA_real_
  if ("observation_period" %in% tblNames && nPersons > 0L) {
    obsQuery <- cdm$observation_period |>
      dplyr::select(
        "person_id",
        "observation_period_start_date",
        "observation_period_end_date"
      )
    if (!is.null(scopedPersonIds)) {
      obsQuery <- obsQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
    }
    obsDf <- obsQuery |> dplyr::collect()
    if (nrow(obsDf) > 0L) {
      badMask <- !is.na(obsDf$observation_period_start_date) &
        !is.na(obsDf$observation_period_end_date) &
        as.Date(obsDf$observation_period_end_date) < as.Date(obsDf$observation_period_start_date)
      nBadObs <- sum(badMask, na.rm = TRUE)
      obsCoverage <- mean(!badMask)
    } else {
      obsCoverage <- 0.0
    }
  } else if (nPersons > 0L) {
    obsCoverage <- 1.0
  }

  # Probe 2: Visit structure, concept mapping & encounter grain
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

  # Event-level check: % of recorded visit_occurrence rows mapped to standard concept (!= 0 & !NA)
  nMappedVo <- if (nVo > 0L) sum(!is.na(voDf$visit_concept_id) & voDf$visit_concept_id != 0L) else 0L
  nUnmappedVo <- nVo - nMappedVo
  mappedVisitCov <- if (nVo > 0L) nMappedVo / nVo else NA_real_

  inpatientConcepts <- c(9201L, 262L, 8717L, 581379L, 32037L)
  outpatientConcepts <- c(9202L)
  primaryCareConcepts <- c(581477L)
  emergencyConcepts <- c(9203L, 581478L)

  nInpVo <- sum(voDf$visit_concept_id %in% inpatientConcepts, na.rm = TRUE)
  nOutVo <- sum(voDf$visit_concept_id %in% outpatientConcepts, na.rm = TRUE)
  nPcVo <- sum(voDf$visit_concept_id %in% primaryCareConcepts, na.rm = TRUE)
  nEmVo <- sum(voDf$visit_concept_id %in% emergencyConcepts, na.rm = TRUE)

  personsInp <- length(unique(voDf$person_id[voDf$visit_concept_id %in% inpatientConcepts]))
  personsOut <- length(unique(voDf$person_id[voDf$visit_concept_id %in% outpatientConcepts]))
  personsPc <- length(unique(voDf$person_id[voDf$visit_concept_id %in% primaryCareConcepts]))
  personsEm <- length(unique(voDf$person_id[voDf$visit_concept_id %in% c(emergencyConcepts, 262L)]))

  # Pharmacy & Mortality setting presence (descriptive scope, not penalized)
  nDrugRows <- 0L
  personsDrug <- 0L
  if ("drug_exposure" %in% tblNames) {
    dQuery <- cdm$drug_exposure |> dplyr::select("person_id")
    if (!is.null(scopedPersonIds)) dQuery <- dQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
    nDrugRows <- as.integer(dQuery |> dplyr::tally() |> dplyr::pull())
    personsDrug <- as.integer(dQuery |> dplyr::distinct() |> dplyr::tally() |> dplyr::pull())
  }
  nDeathRows <- 0L
  if ("death" %in% tblNames) {
    dtQuery <- cdm$death |> dplyr::select("person_id")
    if (!is.null(scopedPersonIds)) dtQuery <- dtQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
    nDeathRows <- as.integer(dtQuery |> dplyr::tally() |> dplyr::pull())
  }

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
  nPcVd <- 0L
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
      nPcVd <- sum(vdDf$visit_detail_concept_id %in% primaryCareConcepts, na.rm = TRUE)
      inpMultiVd <- nInpVd > nInpVo && nInpVo > 0L
    }
  }

  vdPrimary <- !is.na(vdVoRatio) && vdVoRatio > 1.5
  useVdProviderPath <- vdExists && nVdWithProvider > voWithProvider
  encounterGrain <- if (vdPrimary) "visit_detail" else "visit_occurrence"
  inpatientEpisodes <- if (inpMultiVd) "visit_detail" else "spell"
  providerPath <- if (useVdProviderPath) "visit_detail" else "visit_occurrence"

  # Layer A: Datasource Setting Scope & Descriptive Patient Footprint (never graded Red/Amber!)
  pcEventsTotal <- max(nPcVo, nPcVd)
  settingScopeTbl <- tibble::tibble(
    care_setting = c(
      "Inpatient Hospitalisation",
      "Outpatient Specialist",
      "Emergency Department",
      "Primary Care (GP)",
      "Pharmacotherapy (Drugs)",
      "All-Cause Mortality"
    ),
    captured_in_cdm = c(
      nInpVo > 0L,
      nOutVo > 0L,
      (nEmVo > 0L || any(voDf$visit_concept_id == 262L, na.rm = TRUE)),
      pcEventsTotal > 0L,
      nDrugRows > 0L,
      nDeathRows > 0L
    ),
    scope_status = ifelse(
      c(
        nInpVo > 0L,
        nOutVo > 0L,
        (nEmVo > 0L || any(voDf$visit_concept_id == 262L, na.rm = TRUE)),
        pcEventsTotal > 0L,
        nDrugRows > 0L,
        nDeathRows > 0L
      ),
      "Captured",
      "Not Captured"
    ),
    n_events = c(nInpVo, nOutVo, nEmVo, pcEventsTotal, nDrugRows, nDeathRows),
    subjects_with_event = c(personsInp, personsOut, personsEm, personsPc, personsDrug, nDeathRows),
    cohort_prevalence_pct = round(100 * c(
      personsInp, personsOut, personsEm, personsPc, personsDrug, nDeathRows
    ) / max(nPersons, 1L), 1)
  )

  visitStructureTbl <- tibble::tibble(
    metric = c(
      "Total encounter records",
      "Mapped visit_concept_id (!= 0)",
      "Records with provider_id linked",
      "VD : VO ratio",
      "Share of VOs with >1 VD row"
    ),
    visit_occurrence = c(
      as.character(nVo),
      sprintf("%d (%.1f%%)", nMappedVo, 100 * nMappedVo / max(nVo, 1L)),
      sprintf("%d (%.1f%%)", voWithProvider, 100 * voWithProvider / max(nVo, 1L)),
      "-",
      "-"
    ),
    visit_detail = c(
      if (vdExists) as.character(nVd) else "0 (absent)",
      if (vdExists && nVd > 0L && "visit_detail_concept_id" %in% colnames(vdDf)) {
        nMapVd <- sum(!is.na(vdDf$visit_detail_concept_id) & vdDf$visit_detail_concept_id != 0L)
        sprintf("%d (%.1f%%)", nMapVd, 100 * nMapVd / nVd)
      } else {
        "N/A"
      },
      if (vdExists && nVd > 0L) sprintf("%d (%.1f%%)", nVdWithProvider, 100 * nVdWithProvider / max(nVd, 1L)) else "N/A",
      if (!is.na(vdVoRatio)) sprintf("%.2fx", vdVoRatio) else "N/A",
      if (!is.na(pctMultiVd)) sprintf("%.1f%%", 100 * pctMultiVd) else "N/A"
    )
  )

  # Probe 3: Provider specialty completeness & granularity (denominator = recorded encounters)
  denomGrainRecords <- if (useVdProviderPath) nVd else nVo
  providerLinkedCov <- if (denomGrainRecords > 0L) {
    (if (useVdProviderPath) nVdWithProvider else voWithProvider) / denomGrainRecords
  } else {
    NA_real_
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

  usableSpecialtyCov <- if (denomGrainRecords > 0L) max(pctConceptUsable, pctSourcePopulated) else NA_real_
  specialtyMode <- if ((granRatio >= 3.0 && pctSourcePopulated >= minCoverageReview) ||
    (pctConceptUsable < minCoverageReview && pctSourcePopulated >= minCoverageReady)) {
    "omop_source"
  } else {
    "omop_standard"
  }

  # Probe 4: Event-level Hospital Casemix Readiness (denominator = recorded inpatient stays!)
  inpStays <- voDf |> dplyr::filter(.data$visit_concept_id %in% inpatientConcepts)
  nInpStays <- nrow(inpStays)

  losPlausibleCov <- NA_real_
  nOutlierLos <- 0L
  maxObservedLos <- 0L
  admitCov <- NA_real_
  dischargeCov <- NA_real_
  dxLinkedCov <- NA_real_
  structuredDxCov <- NA_real_
  nNlpOnlyStays <- 0L
  primaryDxCov <- NA_real_
  secondaryDxCov <- NA_real_
  inpProcCov <- NA_real_
  dxVocabCounts <- c()
  prVocabCounts <- c()

  if (nInpStays > 0L) {
    # Check 4a: Inpatient date & LOS plausibility (closed & within [0, maxPlausibleLos])
    hasEndCol <- "visit_end_date" %in% colnames(inpStays)
    if (hasEndCol) {
      sDates <- as.Date(inpStays$visit_start_date)
      eDates <- as.Date(inpStays$visit_end_date)
      losVals <- as.integer(eDates - sDates)
      plausibleMask <- !is.na(eDates) & !is.na(losVals) & losVals >= 0L & losVals <= maxPlausibleLos
      losPlausibleCov <- mean(plausibleMask)
      nOutlierLos <- sum(!plausibleMask)
      if (any(!is.na(losVals))) maxObservedLos <- max(losVals, na.rm = TRUE)
    } else {
      losPlausibleCov <- 0.0
      nOutlierLos <- nInpStays
    }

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
      deathIds <- cdm$death |> dplyr::select("person_id") |> dplyr::collect()
      hasDisch <- hasDisch | (inpStays$person_id %in% deathIds$person_id)
    }
    dischargeCov <- mean(hasDisch)

    # Check diagnoses among inpatient stays
    dxLinkedCov <- 0.0
    structuredDxCov <- 0.0
    primaryDxCov <- 0.0
    secondaryDxCov <- 0.0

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
            inpStays |> dplyr::select("visit_occurrence_id", "person_id", "visit_start_date", dplyr::any_of("visit_end_date")),
            by = "person_id",
            relationship = "many-to-many"
          ) |>
          dplyr::filter(
            as.Date(.data$condition_start_date) >= as.Date(.data$visit_start_date) &
              as.Date(.data$condition_start_date) <= as.Date(dplyr::coalesce(.data$visit_end_date, .data$visit_start_date))
          )
      }

      if (nrow(inpCond) > 0L) {
        staysAnyDx <- unique(inpCond$visit_occurrence_id)
        dxLinkedCov <- length(intersect(inpStays$visit_occurrence_id, staysAnyDx)) / nInpStays

        if ("condition_type_concept_id" %in% colnames(inpCond)) {
          staysStructDx <- unique(inpCond$visit_occurrence_id[
            is.na(inpCond$condition_type_concept_id) | inpCond$condition_type_concept_id != 32858L
          ])
          structuredDxCov <- length(intersect(inpStays$visit_occurrence_id, staysStructDx)) / nInpStays
          nNlpOnlyStays <- length(setdiff(staysAnyDx, staysStructDx))
        } else {
          structuredDxCov <- dxLinkedCov
        }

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
    inpProcCov <- 0.0
    if ("procedure_occurrence" %in% tblNames) {
      procQuery <- cdm$procedure_occurrence |>
        dplyr::select(
          "person_id",
          dplyr::any_of(c(
            "visit_occurrence_id",
            "procedure_concept_id",
            "procedure_source_concept_id",
            "procedure_type_concept_id",
            "procedure_date"
          ))
        )
      if (!is.null(scopedPersonIds)) {
        procQuery <- procQuery |> dplyr::filter(.data$person_id %in% !!scopedPersonIds)
      }
      procDf <- procQuery |> dplyr::collect()

      inpProc <- if ("visit_occurrence_id" %in% colnames(procDf) && any(!is.na(procDf$visit_occurrence_id))) {
        procDf |> dplyr::filter(.data$visit_occurrence_id %in% inpStays$visit_occurrence_id)
      } else {
        procDf |>
          dplyr::inner_join(
            inpStays |> dplyr::select("visit_occurrence_id", "person_id", "visit_start_date", dplyr::any_of("visit_end_date")),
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

  # Probe 5: Event-level Cost & Native DRG Readiness (denominator = recorded visits / stays)
  hasCostTbl <- "cost" %in% tblNames
  costVisitCov <- 0.0
  paidCostCov <- if (nVo > 0L) 0.0 else NA_real_
  nativeDrgCov <- if (nInpStays > 0L) 0.0 else NA_real_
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

  principalStrategy <- if (!is.na(primaryDxCov) && primaryDxCov >= minCoverageReview) {
    "status"
  } else if (cohortHasCodelist) {
    "cohort_codelist"
  } else {
    "first"
  }

  costStrategy <- if (!is.na(paidCostCov) && paidCostCov >= minCoverageReview) {
    "native_cost"
  } else if (!is.na(nativeDrgCov) && nativeDrgCov >= minCoverageReview) {
    "native_drg_tariff"
  } else if (grouperSystem %in% c("msdrg", "hrg4plus") && nInpStays > 0L) {
    "opendrg_tariff"
  } else {
    "unit_tariff"
  }

  classifyEventCheck <- function(cov) {
    if (is.na(cov)) return("Not Applicable")
    if (cov >= minCoverageReady) "Ready" else if (cov >= minCoverageReview) "Review" else "Limited"
  }

  nativeCostOrDrgCov <- if (nVo > 0L) {
    max(
      if (is.na(paidCostCov)) 0.0 else paidCostCov,
      if (is.na(nativeDrgCov)) 0.0 else nativeDrgCov
    )
  } else {
    NA_real_
  }

  # Layer B: Strictly Conditional Event-Level Completeness & Validity Checks!
  checksTbl <- tibble::tibble(
    check_id = c(
      "observation_period_validity",
      "visit_concept_mapped",
      "provider_linked",
      "provider_specialty",
      "inpatient_los_plausible",
      "inpatient_dx_linked",
      "inpatient_structured_dx",
      "inpatient_primary_dx",
      "native_cost_or_drg"
    ),
    domain = c(
      "Core Structure",
      "Visits & Encounters",
      "Provider Specialty",
      "Provider Specialty",
      "Hospital Data",
      "Hospital Data",
      "Hospital Data",
      "Hospital Data",
      "Cost Readiness"
    ),
    check_label = c(
      "Valid observation periods",
      "Mapped visit concepts (!= 0)",
      "Provider linked to encounter",
      "Usable provider specialty",
      sprintf("Plausible inpatient LOS (0-%dd)", maxPlausibleLos),
      "Inpatient stays with >=1 diagnosis",
      "Structured EHR inpatient diagnoses",
      "Primary diagnosis flag populated",
      "Native cost or DRG populated"
    ),
    denominator_unit = c(
      "observation_periods",
      "visits",
      "encounters",
      "encounters",
      "inpatient_stays",
      "inpatient_stays",
      "inpatient_stays",
      "inpatient_stays",
      "visits_or_stays"
    ),
    why_it_matters = c(
      "Prevents negative time-at-risk from inverted start/end dates",
      "Unmapped visits (concept_id = 0) undercount setting-specific HCRU",
      "Required for provider- and role-stratified encounter costing",
      "Enables specialty-specific unit tariffs (OMOP-standard or -source)",
      "Unclosed multi-year hospital episodes distort per-diem LOS costing",
      "Casemix groupers (MS-DRG / HRG4+) require stay-linked diagnoses",
      "Standard billing groupers exclude free-text NLP (32858) mentions",
      "Identifies true principal diagnosis without fallback heuristics",
      "Direct COST / DRG availability (otherwise fallback tariffs used)"
    ),
    coverage = round(c(
      obsCoverage,
      mappedVisitCov,
      providerLinkedCov,
      usableSpecialtyCov,
      losPlausibleCov,
      dxLinkedCov,
      structuredDxCov,
      primaryDxCov,
      nativeCostOrDrgCov
    ), 4),
    status = c(
      classifyEventCheck(obsCoverage),
      classifyEventCheck(mappedVisitCov),
      classifyEventCheck(providerLinkedCov),
      classifyEventCheck(usableSpecialtyCov),
      classifyEventCheck(losPlausibleCov),
      classifyEventCheck(dxLinkedCov),
      classifyEventCheck(structuredDxCov),
      classifyEventCheck(primaryDxCov),
      classifyEventCheck(nativeCostOrDrgCov)
    ),
    detail = c(
      sprintf("%d inverted date rows", nBadObs),
      sprintf("%d / %d visits mapped (%d concept_id=0)", nMappedVo, nVo, nUnmappedVo),
      sprintf("Grain: %s | Path: %s", encounterGrain, providerPath),
      sprintf("Mode: %s (granularity: %.2fx)", specialtyMode, granRatio),
      if (nInpStays > 0L) sprintf("%d / %d stays >%dd or unclosed (max LOS: %dd)", nOutlierLos, nInpStays, maxPlausibleLos, maxObservedLos) else "0 inpatient stays in scope",
      if (nInpStays > 0L) sprintf("%d inpatient stays evaluated", nInpStays) else "0 inpatient stays in scope",
      if (nInpStays > 0L) sprintf("%d NLP-only (32858) stays excluded by billing groupers", nNlpOnlyStays) else "0 inpatient stays in scope",
      if (nInpStays > 0L) sprintf("Fallback principal strategy: %s", principalStrategy) else "0 inpatient stays in scope",
      sprintf("Active route: %s (native DRG: %.1f%%)", costStrategy, 100 * ifelse(is.na(nativeDrgCov), 0, nativeDrgCov))
    )
  )

  hospitalOverview <- tibble::tibble(
    check = c(
      sprintf("Plausible closed LOS (0-%dd)", maxPlausibleLos),
      "Admission method / source",
      "Discharge method / mortality",
      "Any diagnosis linked to stay",
      "Structured EHR diagnosis (!= 32858)",
      "Primary condition status (32902)",
      "Secondary conditions (>=2 dx)",
      "Inpatient procedures linked",
      "Native DRG / HRG codes"
    ),
    coverage = round(c(
      losPlausibleCov,
      admitCov,
      dischargeCov,
      dxLinkedCov,
      structuredDxCov,
      primaryDxCov,
      secondaryDxCov,
      inpProcCov,
      nativeDrgCov
    ), 4),
    status = c(
      classifyEventCheck(losPlausibleCov),
      classifyEventCheck(admitCov),
      classifyEventCheck(dischargeCov),
      classifyEventCheck(dxLinkedCov),
      classifyEventCheck(structuredDxCov),
      classifyEventCheck(primaryDxCov),
      classifyEventCheck(secondaryDxCov),
      classifyEventCheck(inpProcCov),
      classifyEventCheck(nativeDrgCov)
    )
  )

  heorViable <- nPersons > 0L && nVo > 0L && nMappedVo > 0L
  overallStatus <- if (!heorViable) {
    "Blocked"
  } else if (!is.na(mappedVisitCov) && mappedVisitCov >= minCoverageReady &&
    (!is.na(paidCostCov) && paidCostCov >= minCoverageReady ||
      (!is.na(nativeDrgCov) && nativeDrgCov >= minCoverageReady) ||
      (grouperSystem != "none" && !is.na(structuredDxCov) && structuredDxCov >= minCoverageReady))) {
    "Ready"
  } else {
    "Review"
  }

  capturedSettings <- settingScopeTbl$care_setting[settingScopeTbl$captured_in_cdm]

  routing <- list(
    heor_viable = heorViable,
    overall_status = overallStatus,
    block_reason = if (heorViable) NULL else "No subjects or mapped healthcare visit records found in CDM.",
    captured_settings = capturedSettings,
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
    unmapped_visit_share = if (nVo > 0L) round(nUnmappedVo / nVo, 4) else 0.0,
    outlier_los_stays = nOutlierLos,
    nlp_only_inpatient_stays = nNlpOnlyStays,
    bad_observation_periods = nBadObs
  )

  out <- list(
    cdm_name = cdmLabel,
    n_persons = nPersons,
    n_visits = nVo,
    n_inpatient_stays = nInpStays,
    overall_status = overallStatus,
    heor_viable = heorViable,
    setting_scope = settingScopeTbl,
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
      paid_cost_coverage = if (is.na(paidCostCov)) 0.0 else paidCostCov,
      native_drg_coverage = if (is.na(nativeDrgCov)) 0.0 else nativeDrgCov,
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
  if (!is.null(x$setting_scope) && nrow(x$setting_scope) > 0L) {
    captured <- x$setting_scope$care_setting[x$setting_scope$captured_in_cdm]
    absent <- x$setting_scope$care_setting[!x$setting_scope$captured_in_cdm]
    cat(sprintf(
      "Datasource Scope -> Captured: %s%s\n",
      if (length(captured) > 0L) paste(captured, collapse = ", ") else "none",
      if (length(absent) > 0L) sprintf(" | Absent: %s", paste(absent, collapse = ", ")) else ""
    ))
  }
  cat("Event-Level Completeness & Validity Checks:\n")
  if (nrow(x$checks) > 0L) {
    for (i in seq_len(nrow(x$checks))) {
      r <- x$checks[i, ]
      covStr <- if (is.na(r$coverage)) "  N/A " else sprintf("%5.1f%%", 100 * r$coverage)
      cat(sprintf(
        "  [%-14s] %-34s %s  (%s)\n",
        r$status, r$check_label, covStr, r$detail
      ))
    }
  }
  invisible(x)
}
