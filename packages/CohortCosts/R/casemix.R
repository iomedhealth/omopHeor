# Dynamic runtime bridge to optional 'opendrg' casemix grouper package

hasOpendrg <- function() {
  pkgName <- "opendrg"
  length(find.package(pkgName, quiet = TRUE)) > 0L
}

callOpendrg <- function(fnName, ...) {
  pkgName <- "opendrg"
  if (!hasOpendrg()) {
    cli::cli_abort(c(
      "Package {.pkg opendrg} is required to dynamically compute MS-DRG / HRG4+ casemix groups when pre-computed DRGs are absent.",
      "i" = "Install it with {.code pak::pkg_install('iomedhealth/opendrg')}."
    ))
  }
  ns <- loadNamespace(pkgName)
  fn <- get(fnName, envir = ns, inherits = FALSE)
  fn(...)
}

inferQuickRouting <- function(cdm, jurisdiction = "auto", readiness = NULL) {
  if (!is.null(readiness) && !is.null(attr(readiness, "routing_plan"))) {
    rp <- attr(readiness, "routing_plan")
    if (jurisdiction != "auto") rp$jurisdiction <- jurisdiction
    return(rp)
  }
  if (!is.null(readiness) && is.list(readiness) && !is.null(readiness$routing_plan)) {
    rp <- readiness$routing_plan
    if (jurisdiction != "auto") rp$jurisdiction <- jurisdiction
    return(rp)
  }

  tblNames <- names(cdm)
  grouperSystem <- "none"
  detectedDrgVocab <- "none"
  nativeDrgCov <- 0.0
  paidCostCov <- 0.0
  primaryDxCov <- 0.0

  inpatientConcepts <- c(9201L, 262L, 8717L, 581379L, 32037L)
  voDf <- if ("visit_occurrence" %in% tblNames) {
    cdm$visit_occurrence |>
      dplyr::select("visit_occurrence_id", "person_id", "visit_concept_id", "visit_start_date", dplyr::any_of("visit_end_date")) |>
      dplyr::collect()
  } else {
    tibble::tibble(visit_occurrence_id = integer(), person_id = integer(), visit_concept_id = integer(), visit_start_date = as.Date(character()))
  }
  inpIds <- voDf$visit_occurrence_id[voDf$visit_concept_id %in% inpatientConcepts]

  if ("cost" %in% tblNames && nrow(voDf) > 0L) {
    cDf <- cdm$cost |> dplyr::collect()
    if (nrow(cDf) > 0L) {
      vCosts <- cDf |> dplyr::filter(.data$cost_domain_id == "Visit" & .data$cost_event_id %in% voDf$visit_occurrence_id)
      if ("total_paid" %in% colnames(vCosts) && any(!is.na(vCosts$total_paid) & as.numeric(vCosts$total_paid) > 0)) {
        paidCostCov <- length(unique(vCosts$cost_event_id[!is.na(vCosts$total_paid) & as.numeric(vCosts$total_paid) > 0])) / nrow(voDf)
      }
      if (length(inpIds) > 0L && "drg_source_value" %in% colnames(vCosts)) {
        inpC <- vCosts |> dplyr::filter(.data$cost_event_id %in% inpIds)
        sv <- trimws(as.character(inpC$drg_source_value))
        validSv <- sv[!is.na(sv) & sv != ""]
        if (length(validSv) > 0L) {
          nativeDrgCov <- length(unique(inpC$cost_event_id[!is.na(sv) & sv != ""])) / length(inpIds)
          if (any(grepl("APR|GRD|\\d+-\\d", validSv, ignore.case = TRUE))) {
            detectedDrgVocab <- "APR-GRD"
          } else if (any(grepl("^[A-Z]{2}\\d{2}[A-Z]$", validSv))) {
            detectedDrgVocab <- "HRG"
          } else {
            detectedDrgVocab <- "MS-DRG"
          }
        }
      }
    }
  }

  if ("condition_occurrence" %in% tblNames && length(inpIds) > 0L) {
    condDf <- cdm$condition_occurrence |>
      dplyr::select(dplyr::any_of(c("visit_occurrence_id", "condition_concept_id", "condition_source_concept_id", "condition_status_concept_id"))) |>
      dplyr::collect()
    if ("condition_status_concept_id" %in% colnames(condDf) && "visit_occurrence_id" %in% colnames(condDf)) {
      pIds <- unique(condDf$visit_occurrence_id[condDf$condition_status_concept_id %in% c(32901L, 32902L, 32903L)])
      primaryDxCov <- length(intersect(inpIds, pIds)) / length(inpIds)
    }
    if ("concept" %in% tblNames) {
      cIds <- unique(stats::na.omit(c(condDf$condition_source_concept_id, condDf$condition_concept_id)))
      cIds <- cIds[cIds != 0L]
      if (length(cIds) > 0L) {
        voc <- cdm$concept |>
          dplyr::filter(.data$concept_id %in% cIds) |>
          dplyr::select("vocabulary_id") |>
          dplyr::collect()
        if (any(voc$vocabulary_id %in% c("ICD10", "OPCS4")) && !any(voc$vocabulary_id == "ICD10CM")) {
          grouperSystem <- "hrg4plus"
        } else if (any(voc$vocabulary_id %in% c("ICD10CM", "ICD10PCS", "CIE10ES"))) {
          grouperSystem <- "msdrg"
        } else if (any(voc$vocabulary_id == "SNOMED") && jurisdiction != "uk_nhs") {
          grouperSystem <- "msdrg"
        }
      }
    }
  }

  resolvedJuris <- if (jurisdiction != "auto") {
    jurisdiction
  } else if (grouperSystem == "hrg4plus" || detectedDrgVocab == "HRG") {
    "uk_nhs"
  } else if (detectedDrgVocab == "APR-GRD") {
    "es_sns"
  } else if (grouperSystem == "msdrg") {
    "us_cms"
  } else {
    "es_sns"
  }

  vdPrimary <- FALSE
  if ("visit_detail" %in% tblNames && nrow(voDf) > 0L) {
    nVd <- cdm$visit_detail |> dplyr::tally() |> dplyr::pull()
    vdPrimary <- (as.numeric(nVd) / nrow(voDf)) > 1.5
  }

  list(
    heor_viable = nrow(voDf) > 0L,
    overall_status = if (nrow(voDf) > 0L) "Review" else "Blocked",
    jurisdiction = resolvedJuris,
    encounter_grain = if (vdPrimary) "visit_detail" else "visit_occurrence",
    inpatient_episodes = "spell",
    provider_path = if (vdPrimary) "visit_detail" else "visit_occurrence",
    specialty_mode = "omop_standard",
    grouper_system = if (grouperSystem == "none" && resolvedJuris == "uk_nhs") "hrg4plus" else if (grouperSystem == "none" && resolvedJuris %in% c("es_sns", "us_cms")) "msdrg" else grouperSystem,
    principal_strategy = if (primaryDxCov >= 0.50) "status" else "first",
    cost_strategy = if (paidCostCov >= 0.50) "native_cost" else if (nativeDrgCov >= 0.50) "native_drg_tariff" else if (grouperSystem != "none") "opendrg_tariff" else "unit_tariff",
    detected_drg_vocab = detectedDrgVocab
  )
}

#' Resolve Inpatient Casemix Groups (Native DRG/HRG or Dynamic `opendrg`)
#'
#' @description
#' Inspects inpatient stays in an OMOP `cdm` (optionally scoped to `cohort`).
#' If pre-computed DRG / APR-GRD / HRG codes already exist in `cdm$cost`, it
#' normalizes and returns them. Otherwise, it dynamically computes CMS `MS-DRG`
#' (for US and Spanish CIE-10-ES hospitals) or NHS England `HRG4+` (for UK
#' ICD-10 + OPCS-4 hospitals) using `opendrg`.
#'
#' @param cdm A `cdm_reference` or named list of OMOP tables.
#' @param cohort Optional cohort table name or `cohort_table` object.
#' @param jurisdiction Target healthcare system: `"auto"`, `"es_sns"`, `"uk_nhs"`, or `"us_cms"`.
#' @param grouperVersion Optional explicit `opendrg` version (e.g. `"44.0"` for
#'   MS-DRG or `"2025-26-lp"` for HRG4+). Default: `NULL` (uses latest bundled).
#' @param principal Principal diagnosis strategy passed to `opendrg`: `"auto"`,
#'   `"status"`, `"cohort_codelist"`, `"codelist"`, or `"first"`.
#' @param episodes Episode source for UK HRG4+: `"auto"`, `"visit_occurrence"`,
#'   or `"visit_detail"`.
#' @param readiness Optional `omopheor_readiness` object from `HealthEconomicReadiness::assessHeReadiness()`.
#'
#' @return A `tibble` with one row per inpatient `visit_occurrence_id` containing
#'   `visit_occurrence_id`, `person_id`, `casemix_system`, `casemix_code`,
#'   `code_std`, `admission_class`, `unbundled_codes`, `severity`, `med_surg`,
#'   `los`, `is_valid_group`, and `casemix_source`.
#' @export
resolveCasemix <- function(
  cdm,
  cohort = NULL,
  jurisdiction = c("auto", "es_sns", "uk_nhs", "us_cms"),
  grouperVersion = NULL,
  principal = "auto",
  episodes = "auto",
  readiness = NULL
) {
  jurisdiction <- match.arg(jurisdiction)
  if (inherits(cdm, "cohort_table") || inherits(cdm, "cdm_table")) {
    if (is.null(cohort)) {
      cohort <- cdm
    }
    cdm <- omopgenerics::cdmReference(cdm)
  }
  rp <- inferQuickRouting(cdm = cdm, jurisdiction = jurisdiction, readiness = readiness)
  juris <- rp$jurisdiction

  inpatientConcepts <- c(9201L, 262L, 8717L, 581379L)
  subIdVec <- NULL
  if (!is.null(cohort)) {
    cohortTbl <- if (is.character(cohort)) cdm[[cohort]] else cohort
    pCol <- if ("subject_id" %in% colnames(cohortTbl)) "subject_id" else "person_id"
    subIds <- cohortTbl |> dplyr::select(pid = dplyr::all_of(pCol)) |> dplyr::distinct() |> dplyr::collect()
    subIdVec <- as.integer(subIds$pid)
  }

  voQuery <- cdm$visit_occurrence |>
    dplyr::select(
      "visit_occurrence_id",
      "person_id",
      "visit_concept_id",
      "visit_start_date",
      dplyr::any_of(c("visit_end_date", "admitted_from_concept_id", "admitting_source_concept_id"))
    )
  if (!is.null(subIdVec)) {
    voQuery <- voQuery |> dplyr::filter(.data$person_id %in% !!subIdVec)
  }
  voDf <- voQuery |> dplyr::collect()

  inpVo <- voDf |>
    dplyr::filter(.data$visit_concept_id %in% inpatientConcepts) |>
    dplyr::mutate(
      end_dt = dplyr::coalesce(as.Date(.data$visit_end_date), as.Date(.data$visit_start_date)),
      los = pmax(0L, as.integer(as.Date(.data$end_dt) - as.Date(.data$visit_start_date))),
      is_emerg = (.data$visit_concept_id == 262L),
      admission_class = ifelse(.data$los == 0L, "DC", ifelse(.data$is_emerg, "NEL", "EL"))
    )

  if (nrow(inpVo) == 0L) {
    return(tibble::tibble(
      visit_occurrence_id = integer(),
      person_id = integer(),
      casemix_system = character(),
      casemix_code = character(),
      code_std = character(),
      admission_class = character(),
      unbundled_codes = character(),
      severity = character(),
      med_surg = character(),
      los = integer(),
      is_valid_group = logical(),
      casemix_source = character()
    ))
  }

  # Gate 2: Check for pre-computed DRG / APR-GRD / HRG codes in cdm$cost
  if ("cost" %in% names(cdm)) {
    cDf <- cdm$cost |> dplyr::collect()
    if (nrow(cDf) > 0L && "drg_source_value" %in% colnames(cDf)) {
      inpCost <- cDf |>
        dplyr::filter(.data$cost_domain_id == "Visit" & .data$cost_event_id %in% inpVo$visit_occurrence_id) |>
        dplyr::mutate(raw_drg = trimws(as.character(.data$drg_source_value))) |>
        dplyr::filter(!is.na(.data$raw_drg) & .data$raw_drg != "")
      if (nrow(inpCost) > 0L) {
        inpCostDedup <- inpCost |>
          dplyr::group_by(.data$cost_event_id) |>
          dplyr::slice(1L) |>
          dplyr::ungroup() |>
          dplyr::mutate(code_std = normalizeCasemixCode(.data$raw_drg))

        joinedNative <- inpVo |>
          dplyr::left_join(
            inpCostDedup |> dplyr::select(visit_occurrence_id = "cost_event_id", "code_std"),
            by = "visit_occurrence_id"
          )

        if (mean(!is.na(joinedNative$code_std)) >= 0.50) {
          sysVec <- ifelse(
            grepl("^APR-GRD:", joinedNative$code_std), "APR-GRD",
            ifelse(grepl("^HRG:", joinedNative$code_std), "HRG4+", "MS-DRG")
          )
          codeOnly <- sub("^(APR-GRD|MS-DRG|HRG):", "", joinedNative$code_std)
          validMask <- !is.na(joinedNative$code_std) &
            !joinedNative$code_std %in% c("MS-DRG:998", "MS-DRG:999", "HRG:UZ01Z")

          outNative <- tibble::tibble(
            visit_occurrence_id = as.integer(joinedNative$visit_occurrence_id),
            person_id = as.integer(joinedNative$person_id),
            casemix_system = sysVec,
            casemix_code = codeOnly,
            code_std = joinedNative$code_std,
            admission_class = joinedNative$admission_class,
            unbundled_codes = NA_character_,
            severity = ifelse(
              sysVec == "APR-GRD" & grepl("-\\d$", codeOnly),
              paste0("SOI_", sub("^.*-", "", codeOnly)),
              NA_character_
            ),
            med_surg = NA_character_,
            los = joinedNative$los,
            is_valid_group = validMask,
            casemix_source = "cdm_drg"
          )
          attr(outNative, "casemix_quality") <- list(source = "cdm_drg", grouped_pct = mean(validMask))
          return(outNative)
        }
      }
    }
  }

  # Gate 3: Dynamic casemix computation via opendrg
  resolvedPrincipal <- if (principal != "auto") principal else rp$principal_strategy
  resolvedEpisodes <- if (episodes != "auto") episodes else rp$inpatient_episodes
  if (identical(resolvedEpisodes, "visit_occurrence")) {
    resolvedEpisodes <- "spell"
  }
  useHrg <- juris == "uk_nhs" || identical(rp$grouper_system, "hrg4plus")

  if (useHrg) {
    ver <- if (!is.null(grouperVersion)) grouperVersion else "2025-26-lp"
    hrgPrincipal <- if (resolvedPrincipal == "cohort_codelist" && !inherits(cohort, "cohort_table")) "first" else resolvedPrincipal
    hrgRes <- callOpendrg(
      "omop_hrg",
      cdm = if (hrgPrincipal == "cohort_codelist") cohort else cdm,
      visit_concept_ids = inpatientConcepts,
      visit_ids = inpVo$visit_occurrence_id,
      episodes = resolvedEpisodes,
      principal = hrgPrincipal,
      tables = ver
    )
    spellsDf <- hrgRes$spells |>
      dplyr::mutate(visit_occurrence_id = as.integer(.data$visit_occurrence_id))

    merged <- inpVo |>
      dplyr::left_join(
        spellsDf |> dplyr::select(
          "visit_occurrence_id",
          "spell_hrg",
          dplyr::any_of(c("spell_los", "spell_unbundled_hrgs"))
        ),
        by = "visit_occurrence_id"
      )

    codeStd <- ifelse(
      !is.na(merged$spell_hrg) & nzchar(merged$spell_hrg),
      paste0("HRG:", merged$spell_hrg),
      NA_character_
    )
    validMask <- !is.na(merged$spell_hrg) & merged$spell_hrg != "UZ01Z" & nzchar(merged$spell_hrg)
    unbundledVec <- if ("spell_unbundled_hrgs" %in% colnames(merged)) {
      as.character(merged$spell_unbundled_hrgs)
    } else {
      rep(NA_character_, nrow(merged))
    }

    outHrg <- tibble::tibble(
      visit_occurrence_id = as.integer(merged$visit_occurrence_id),
      person_id = as.integer(merged$person_id),
      casemix_system = rep("HRG4+", nrow(merged)),
      casemix_code = as.character(merged$spell_hrg),
      code_std = codeStd,
      admission_class = merged$admission_class,
      unbundled_codes = unbundledVec,
      severity = substr(as.character(merged$spell_hrg), 5L, 5L),
      med_surg = NA_character_,
      los = merged$los,
      is_valid_group = validMask,
      casemix_source = paste0("opendrg_hrg4plus_", ver)
    )
    qual <- tryCatch(callOpendrg("omop_hrg_quality", hrgRes), error = function(e) NULL)
    attr(outHrg, "casemix_quality") <- qual
    return(outHrg)
  }

  ver <- if (!is.null(grouperVersion)) grouperVersion else "44.0"

  # Read-only in-memory SNOMED -> ICD10CM/PCS bridge when source ICD concepts were stripped
  cdmForMsdrg <- cdm
  casemixSourceTag <- paste0("opendrg_msdrg_", ver)
  inpVisitIds <- as.integer(inpVo$visit_occurrence_id)

  needSnomedBridge <- isTRUE(rp$snomed_bridge)
  if (!needSnomedBridge && "condition_occurrence" %in% names(cdm)) {
    chkCond <- cdm$condition_occurrence |>
      dplyr::filter(.data$visit_occurrence_id %in% !!inpVisitIds) |>
      dplyr::select(dplyr::any_of(c("condition_source_concept_id", "condition_concept_id"))) |>
      utils::head(50L) |>
      dplyr::collect()
    hasSrcCid <- "condition_source_concept_id" %in% colnames(chkCond) &&
      any(!is.na(chkCond$condition_source_concept_id) & chkCond$condition_source_concept_id != 0L)
    if (!hasSrcCid && nrow(chkCond) > 0L && !isTRUE(rp$vocabulary_fallback)) {
      needSnomedBridge <- TRUE
    }
  }

  if (needSnomedBridge) {
    bundle <- loadReferenceTariffBundle()
    xwalk <- bundle$snomed_crosswalk
    if (!is.null(xwalk) && nrow(xwalk) > 0L) {
      dxXwalk <- xwalk |>
        dplyr::filter(.data$vocabulary_id == "ICD10CM") |>
        dplyr::mutate(bridge_cid = 900000L + dplyr::row_number())
      prXwalk <- xwalk |>
        dplyr::filter(.data$vocabulary_id == "ICD10PCS") |>
        dplyr::mutate(bridge_cid = 910000L + dplyr::row_number())

      inpPersonIds <- unique(as.integer(inpVo$person_id))
      pLoc <- cdm$person |>
        dplyr::filter(.data$person_id %in% !!inpPersonIds) |>
        dplyr::collect()
      vLoc <- cdm$visit_occurrence |>
        dplyr::filter(.data$visit_occurrence_id %in% !!inpVisitIds) |>
        dplyr::collect()
      cLoc <- cdm$condition_occurrence |>
        dplyr::filter(.data$visit_occurrence_id %in% !!inpVisitIds) |>
        dplyr::collect() |>
        dplyr::left_join(
          dxXwalk |> dplyr::select("snomed_concept_id", "bridge_cid"),
          by = c("condition_concept_id" = "snomed_concept_id")
        ) |>
        dplyr::mutate(condition_source_concept_id = dplyr::coalesce(.data$bridge_cid, 0L)) |>
        dplyr::select(-"bridge_cid")

      prLoc <- if ("procedure_occurrence" %in% names(cdm)) {
        cdm$procedure_occurrence |>
          dplyr::filter(.data$visit_occurrence_id %in% !!inpVisitIds) |>
          dplyr::collect() |>
          dplyr::left_join(
            prXwalk |> dplyr::select("snomed_concept_id", "bridge_cid"),
            by = c("procedure_concept_id" = "snomed_concept_id")
          ) |>
          dplyr::mutate(procedure_source_concept_id = dplyr::coalesce(.data$bridge_cid, 0L)) |>
          dplyr::select(-"bridge_cid")
      } else {
        NULL
      }

      dLoc <- if ("death" %in% names(cdm)) {
        cdm$death |> dplyr::filter(.data$person_id %in% !!inpPersonIds) |> dplyr::collect()
      } else {
        NULL
      }

      conceptBridge <- dplyr::bind_rows(
        dxXwalk |> dplyr::transmute(
          concept_id = .data$bridge_cid,
          vocabulary_id = "ICD10CM",
          concept_code = .data$concept_code
        ),
        prXwalk |> dplyr::transmute(
          concept_id = .data$bridge_cid,
          vocabulary_id = "ICD10PCS",
          concept_code = .data$concept_code
        )
      )

      cdmForMsdrg <- list(
        person = pLoc,
        visit_occurrence = vLoc,
        condition_occurrence = cLoc,
        concept = conceptBridge
      )
      if (!is.null(prLoc)) cdmForMsdrg$procedure_occurrence <- prLoc
      if (!is.null(dLoc)) cdmForMsdrg$death <- dLoc
      casemixSourceTag <- paste0("opendrg_msdrg_", ver, "_snomed_bridge")
    }
  }

  msPrincipal <- if (resolvedPrincipal == "cohort_codelist" && (needSnomedBridge || !inherits(cohort, "cohort_table"))) {
    "first"
  } else {
    resolvedPrincipal
  }

  msRes <- callOpendrg(
    "omop_msdrg",
    cdm = if (msPrincipal == "cohort_codelist") cohort else cdmForMsdrg,
    visit_concept_ids = inpatientConcepts,
    visit_ids = inpVo$visit_occurrence_id,
    principal = msPrincipal,
    vocabulary_fallback = isTRUE(rp$vocabulary_fallback),
    tables = ver
  )
  msDf <- msRes |>
    dplyr::mutate(visit_occurrence_id = as.integer(.data$visit_occurrence_id)) |>
    dplyr::group_by(.data$visit_occurrence_id) |>
    dplyr::slice(1L) |>
    dplyr::ungroup()

  mergedMs <- inpVo |>
    dplyr::left_join(
      msDf |> dplyr::select(
        "visit_occurrence_id",
        "drg",
        dplyr::any_of(c("med_surg", "severity", "return_code"))
      ),
      by = "visit_occurrence_id"
    )

  drgInt <- suppressWarnings(as.integer(mergedMs$drg))
  rcInt <- if ("return_code" %in% colnames(mergedMs)) suppressWarnings(as.integer(mergedMs$return_code)) else rep(0L, nrow(mergedMs))
  validMask <- !is.na(drgInt) & !drgInt %in% c(998L, 999L) & (is.na(rcInt) | rcInt == 0L)
  codeChr <- ifelse(!is.na(drgInt), sprintf("%03d", drgInt), NA_character_)
  codeStd <- ifelse(!is.na(codeChr), paste0("MS-DRG:", codeChr), NA_character_)

  outMs <- tibble::tibble(
    visit_occurrence_id = as.integer(mergedMs$visit_occurrence_id),
    person_id = as.integer(mergedMs$person_id),
    casemix_system = rep("MS-DRG", nrow(mergedMs)),
    casemix_code = codeChr,
    code_std = codeStd,
    admission_class = mergedMs$admission_class,
    unbundled_codes = NA_character_,
    severity = if ("severity" %in% colnames(mergedMs)) as.character(mergedMs$severity) else NA_character_,
    med_surg = if ("med_surg" %in% colnames(mergedMs)) as.character(mergedMs$med_surg) else NA_character_,
    los = mergedMs$los,
    is_valid_group = validMask,
    casemix_source = casemixSourceTag
  )
  qual <- tryCatch(callOpendrg("omop_msdrg_quality", msRes), error = function(e) NULL)
  attr(outMs, "casemix_quality") <- qual
  outMs
}

#' @rdname resolveCasemix
#' @export
resolve_casemix <- resolveCasemix
