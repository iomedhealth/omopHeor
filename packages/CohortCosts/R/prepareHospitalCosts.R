classifyProviderRole <- function(specialtyConceptId, specialtySourceValue, specialtyMode = "omop_standard") {
  n <- max(length(specialtyConceptId), length(specialtySourceValue))
  if (n == 0L) return(character())

  cid <- as.integer(specialtyConceptId)
  src <- toupper(trimws(as.character(specialtySourceValue)))

  roleFromSource <- function(s) {
    if (is.na(s) || s == "") return(NA_character_)
    if (grepl("(^|[^A-Z])GP($|[^A-Z])|GENERAL PRACT|MEDICINA FAMILIAR|FAMILIA|ATENCION PRIMARIA", s)) return("gp")
    if (grepl("NURSE|ENFERMER|MIDWIFE|MATRONA|(^|[^A-Z])HCA($|[^A-Z])|HEALTHCARE ASSIST", s)) return("nurse")
    if (grepl("PHARM|FARMAC|PHYSIO|FISIOTER|THERAP|DIET|PODIAT", s)) return("pharmacist_ahp")
    if (grepl("SURG|CIRUG|ORTHO|TRAUMA|110|100|101|107|130|140|160|170|UROLOG|OPHTHAL", s)) return("surgical")
    "specialist"
  }

  roleFromConcept <- function(cVal) {
    if (is.na(cVal) || cVal == 0L) return(NA_character_)
    if (cVal %in% c(38004446L, 38004475L)) return("gp")
    if (cVal %in% c(38004514L, 32581L, 45756805L)) return("nurse")
    if (cVal %in% c(38003693L, 38003690L)) return("pharmacist_ahp")
    if (cVal %in% c(38004447L, 38004465L, 38004474L, 38004496L, 38004497L, 38004463L)) return("surgical")
    "specialist"
  }

  out <- character(n)
  for (i in seq_len(n)) {
    rSrc <- roleFromSource(src[i])
    rCid <- roleFromConcept(cid[i])
    out[i] <- if (specialtyMode == "omop_source") {
      dplyr::coalesce(rSrc, rCid, "default")
    } else {
      dplyr::coalesce(rCid, rSrc, "default")
    }
  }
  out
}

currencyConceptForJurisdiction <- function(jurisdiction) {
  switch(
    jurisdiction,
    uk_nhs = 44818598L, # GBP
    es_sns = 44818596L, # EUR
    us_cms = 44818668L, # USD
    44818596L
  )
}

#' Materialize Missing DRGs/HRGs and Reference Tariffs into an OMOP CDM
#'
#' @description
#' Implements the automated hospital costing fallback cascade:
#' 1. Verifies HE readiness (`readiness` gate; aborts if `"Blocked"`).
#' 2. Uses native `cdm$cost` if financial columns (`total_paid`) are populated.
#' 3. Uses pre-existing `APR-GRD` / `MS-DRG` / `HRG` codes in `cdm$cost` matched
#'    to bundled reference tariffs when financial columns are missing/zero.
#' 4. Computes `MS-DRG` or `HRG4+` dynamically via `opendrg` when casemix codes
#'    are absent, and prices inpatient, outpatient (first vs follow-up),
#'    primary care (`visit_detail` deduplicated when appropriate), emergency,
#'    and unbundled ambulatory procedure encounters using bundled reference tariffs.
#'
#' @param cdm A `cdm_reference` (or named list of OMOP tables).
#' @param readiness Optional `omopheor_readiness` object from `HealthEconomicReadiness::assessHeReadiness()`.
#' @param cohort Optional cohort table name or `cohort_table` to scope computation.
#' @param jurisdiction Target healthcare system: `"auto"`, `"es_sns"`, `"uk_nhs"`, or `"us_cms"`.
#' @param priceYear Integer target price year (2015--2026). Default: `2026L`.
#' @param costSource Cost resolution strategy: `"auto"`, `"cdm"`, `"drg_tariff"`,
#'   `"opendrg_tariff"`, or `"unit_tariff"`. Default: `"auto"`.
#' @param specialtyMode Specialty resolution strategy: `"auto"`, `"omop_standard"`,
#'   or `"omop_source"`. Default: `"auto"`.
#' @param ungroupedPolicy Handling of inpatient stays that fail DRG/HRG grouping
#'   (`UZ01Z` / `return_code != 0`): `"exclude_from_cost"` (validation-paper
#'   rule), `"impute_specialty_los"` (per-diem fallback), or `"zero"`.
#'   Default: `"exclude_from_cost"`.
#' @param customTariffs Optional data frame with `code_std` and `unit_cost`
#'   (and optional `admission_class`) overriding bundled casemix tariffs.
#' @param name Table name in `cdm` for materialized costs. Default: `"cost"`.
#' @param overwrite Logical; if `TRUE`, replaces an existing `cdm[[name]]` even
#'   if populated when `costSource != "cdm"`. Default: `TRUE`.
#'
#' @return Updated `cdm` with `cdm[[name]]` populated and `"cost_provenance"`
#'   metadata attached (retrievable via [costProvenance()]).
#' @export
prepareHospitalCosts <- function(
  cdm,
  readiness = NULL,
  cohort = NULL,
  jurisdiction = c("auto", "es_sns", "uk_nhs", "us_cms"),
  priceYear = 2026L,
  costSource = c("auto", "cdm", "drg_tariff", "opendrg_tariff", "unit_tariff"),
  specialtyMode = c("auto", "omop_standard", "omop_source"),
  ungroupedPolicy = c("exclude_from_cost", "impute_specialty_los", "zero"),
  customTariffs = NULL,
  name = "cost",
  overwrite = TRUE
) {
  jurisdiction <- match.arg(jurisdiction)
  costSource <- match.arg(costSource)
  specialtyMode <- match.arg(specialtyMode)
  ungroupedPolicy <- match.arg(ungroupedPolicy)

  if (!is.null(readiness) && inherits(readiness, "omopheor_readiness")) {
    if (!isTRUE(readiness$heor_viable) || identical(readiness$overall_status, "Blocked")) {
      reason <- readiness$routing_plan$block_reason
      if (is.null(reason)) reason <- "CDM failed minimum HE readiness checks."
      cli::cli_abort(c(
        "Hospital CDM failed the Health Economic Readiness gate (status = 'Blocked').",
        "x" = reason
      ))
    }
  }

  rp <- inferQuickRouting(cdm = cdm, jurisdiction = jurisdiction, readiness = readiness)
  if (!isTRUE(rp$heor_viable)) {
    cli::cli_abort("Hospital CDM has no visit records or subjects to support HEOR costing.")
  }

  juris <- rp$jurisdiction
  specMode <- if (specialtyMode != "auto") specialtyMode else rp$specialty_mode
  encGrain <- rp$encounter_grain
  resolvedStrategy <- if (costSource == "auto") {
    switch(
      rp$cost_strategy,
      native_cost = "cdm",
      native_drg_tariff = "drg_tariff",
      opendrg_tariff = if (hasOpendrg()) "opendrg_tariff" else "unit_tariff",
      "unit_tariff"
    )
  } else {
    costSource
  }

  # Gate 1: Native CDM cost table already populated with financials
  if (resolvedStrategy == "cdm" && "cost" %in% names(cdm)) {
    cExisting <- cdm$cost |> dplyr::collect()
    provNative <- list(
      strategy = "cdm_native",
      jurisdiction = juris,
      price_year = as.integer(priceYear),
      specialty_mode = specMode,
      encounter_grain = encGrain,
      ungrouped_policy = ungroupedPolicy,
      n_cost_records = nrow(cExisting),
      n_inpatient_grouped = NA_integer_,
      n_inpatient_ungrouped = 0L,
      excluded_inpatient_visit_ids = integer(),
      excluded_inpatient_subjects = integer()
    )
    attr(cdm, "cost_provenance") <- provNative
    return(cdm)
  }

  casemixSchedule <- getReferenceTariffs(jurisdiction = juris, table = "casemix", priceYear = priceYear)
  if (!is.null(customTariffs)) {
    if (!all(c("code_std", "unit_cost") %in% colnames(customTariffs))) {
      cli::cli_abort("Argument 'customTariffs' must contain columns 'code_std' and 'unit_cost'.")
    }
    custNorm <- customTariffs |>
      dplyr::mutate(
        code_std = normalizeCasemixCode(.data$code_std),
        admission_class = if ("admission_class" %in% colnames(customTariffs)) as.character(.data$admission_class) else "ALL",
        unit_cost = as.numeric(.data$unit_cost)
      ) |>
      dplyr::select("code_std", "admission_class", "unit_cost")
    casemixSchedule <- dplyr::bind_rows(
      custNorm,
      casemixSchedule |>
        dplyr::anti_join(custNorm, by = c("code_std", "admission_class"))
    )
  }

  settingSchedule <- getReferenceTariffs(jurisdiction = juris, table = "settings", priceYear = priceYear)
  getSettingUnitCost <- function(dom, role) {
    hit <- settingSchedule$unit_cost[settingSchedule$domain == dom & settingSchedule$role_or_tier == role]
    if (length(hit) > 0L) return(hit[1])
    defHit <- settingSchedule$unit_cost[settingSchedule$domain == dom & settingSchedule$role_or_tier == "default"]
    if (length(defHit) > 0L) return(defHit[1])
    settingSchedule$unit_cost[settingSchedule$domain == dom][1]
  }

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
      dplyr::any_of(c("visit_end_date", "provider_id"))
    )
  if (!is.null(subIdVec)) {
    voQuery <- voQuery |> dplyr::filter(.data$person_id %in% !!subIdVec)
  }
  voDf <- voQuery |> dplyr::collect()

  provDf <- if ("provider" %in% names(cdm)) {
    pTmp <- cdm$provider |>
      dplyr::select("provider_id", dplyr::any_of(c("specialty_concept_id", "specialty_source_value"))) |>
      dplyr::collect()
    if (!"specialty_concept_id" %in% colnames(pTmp)) pTmp$specialty_concept_id <- NA_integer_
    if (!"specialty_source_value" %in% colnames(pTmp)) pTmp$specialty_source_value <- NA_character_
    pTmp
  } else {
    tibble::tibble(provider_id = integer(), specialty_concept_id = integer(), specialty_source_value = character())
  }

  costStreams <- list()
  inpatientConcepts <- c(9201L, 262L, 8717L, 581379L)
  icuConcepts <- c(32037L)

  # --- A. Inpatient Casemix or Per-Diem Costing ---
  inpVisits <- voDf |> dplyr::filter(.data$visit_concept_id %in% inpatientConcepts)
  excludedVisitIds <- integer()
  excludedSubjectIds <- integer()
  nGrouped <- 0L
  nUngrouped <- 0L
  costedInpatientVisitIds <- integer()

  if (nrow(inpVisits) > 0L) {
    if (resolvedStrategy %in% c("drg_tariff", "opendrg_tariff")) {
      cmDf <- resolveCasemix(
        cdm = cdm,
        cohort = cohort,
        jurisdiction = juris,
        readiness = readiness
      )

      exactLookup <- casemixSchedule |>
        dplyr::select("code_std", "admission_class", tariff_exact = "unit_cost") |>
        dplyr::distinct(.data$code_std, .data$admission_class, .keep_all = TRUE)
      allLookup <- casemixSchedule |>
        dplyr::filter(.data$admission_class == "ALL") |>
        dplyr::select("code_std", tariff_all = "unit_cost") |>
        dplyr::distinct(.data$code_std, .keep_all = TRUE)
      unbLookup <- casemixSchedule |>
        dplyr::filter(.data$admission_class == "UNBUNDLED") |>
        dplyr::select("casemix_code", "unit_cost")
      unbMap <- stats::setNames(unbLookup$unit_cost, unbLookup$casemix_code)

      cmJoined <- cmDf |>
        dplyr::left_join(exactLookup, by = c("code_std", "admission_class")) |>
        dplyr::left_join(allLookup, by = "code_std") |>
        dplyr::mutate(core_cost = dplyr::coalesce(.data$tariff_exact, .data$tariff_all))

      # Add UK unbundled HRG tariffs when present
      unbAdd <- vapply(cmJoined$unbundled_codes, function(ub) {
        if (is.na(ub) || !nzchar(trimws(ub))) return(0.0)
        codes <- trimws(unlist(strsplit(ub, "[,;|[:space:]]+")))
        codes <- codes[nzchar(codes)]
        vals <- unname(unbMap[codes])
        sum(vals[!is.na(vals)], na.rm = TRUE)
      }, numeric(1), USE.NAMES = FALSE)

      cmJoined$matched_cost <- cmJoined$core_cost + unbAdd
      cmJoined$valid_costed <- !is.na(cmJoined$is_valid_group) & cmJoined$is_valid_group & !is.na(cmJoined$matched_cost)
      validCosted <- cmJoined$valid_costed
      nGrouped <- sum(validCosted)
      nUngrouped <- sum(!validCosted)

      wardPerDiem <- getSettingUnitCost("Inpatient", "per_diem_ward")

      if (ungroupedPolicy == "exclude_from_cost") {
        excludedVisitIds <- as.integer(cmJoined$visit_occurrence_id[!validCosted])
        subjValidCounts <- cmJoined |>
          dplyr::group_by(.data$person_id) |>
          dplyr::summarise(n_valid = sum(.data$valid_costed, na.rm = TRUE), .groups = "drop")
        excludedSubjectIds <- as.integer(subjValidCounts$person_id[subjValidCounts$n_valid == 0L])

        keptInp <- cmJoined[validCosted, , drop = FALSE]
        if (nrow(keptInp) > 0L) {
          costedInpatientVisitIds <- as.integer(keptInp$visit_occurrence_id)
          costStreams <- c(costStreams, list(tibble::tibble(
            cost_event_id = as.integer(keptInp$visit_occurrence_id),
            cost_domain_id = "Visit",
            total_paid = round(as.numeric(keptInp$matched_cost), 2),
            drg_source_value = as.character(keptInp$code_std),
            provenance_tier = as.character(keptInp$casemix_source)
          )))
        }
      } else {
        fallbackVal <- if (ungroupedPolicy == "impute_specialty_los") {
          pmax(1L, cmJoined$los) * wardPerDiem
        } else {
          rep(0.0, nrow(cmJoined))
        }
        finalInpCost <- ifelse(validCosted, cmJoined$matched_cost, fallbackVal)
        tierLabel <- ifelse(validCosted, cmJoined$casemix_source, paste0("ungrouped_", ungroupedPolicy))
        costedInpatientVisitIds <- as.integer(cmJoined$visit_occurrence_id)
        costStreams <- c(costStreams, list(tibble::tibble(
          cost_event_id = as.integer(cmJoined$visit_occurrence_id),
          cost_domain_id = "Visit",
          total_paid = round(as.numeric(finalInpCost), 2),
          drg_source_value = as.character(cmJoined$code_std),
          provenance_tier = tierLabel
        )))
      }
    } else {
      # Per-diem unit tariff fallback
      wardPerDiem <- getSettingUnitCost("Inpatient", "per_diem_ward")
      losVec <- pmax(1L, as.integer(dplyr::coalesce(as.Date(inpVisits$visit_end_date), as.Date(inpVisits$visit_start_date)) - as.Date(inpVisits$visit_start_date)))
      costedInpatientVisitIds <- as.integer(inpVisits$visit_occurrence_id)
      costStreams <- c(costStreams, list(tibble::tibble(
        cost_event_id = as.integer(inpVisits$visit_occurrence_id),
        cost_domain_id = "Visit",
        total_paid = round(losVec * wardPerDiem, 2),
        drg_source_value = NA_character_,
        provenance_tier = "unit_tariff_per_diem"
      )))
    }
  }

  # --- B. Dedicated ICU Visit Occurrences (32037) ---
  icuVisits <- voDf |> dplyr::filter(.data$visit_concept_id %in% icuConcepts)
  if (nrow(icuVisits) > 0L) {
    icuRate <- getSettingUnitCost("ICU", "icu_per_diem")
    icuLos <- pmax(1L, as.integer(dplyr::coalesce(as.Date(icuVisits$visit_end_date), as.Date(icuVisits$visit_start_date)) - as.Date(icuVisits$visit_start_date)))
    costStreams <- c(costStreams, list(tibble::tibble(
      cost_event_id = as.integer(icuVisits$visit_occurrence_id),
      cost_domain_id = "Visit",
      total_paid = round(icuLos * icuRate, 2),
      drg_source_value = NA_character_,
      provenance_tier = "unit_tariff_icu"
    )))
  }

  # --- C. Primary Care (581477) & Outpatient (9202) Encounters (Grain- & First/Followup-Aware) ---
  ambConcepts <- c(581477L, 9202L)
  ambVo <- voDf |> dplyr::filter(.data$visit_concept_id %in% ambConcepts)

  if (nrow(ambVo) > 0L) {
    useVdAmb <- identical(encGrain, "visit_detail") && "visit_detail" %in% names(cdm)
    vdAmb <- tibble::tibble()
    if (useVdAmb) {
      vdQuery <- cdm$visit_detail |>
        dplyr::select(
          "visit_detail_id",
          "person_id",
          dplyr::any_of(c("visit_occurrence_id", "visit_detail_concept_id", "visit_detail_start_date", "provider_id"))
        )
      if (!is.null(subIdVec)) {
        vdQuery <- vdQuery |> dplyr::filter(.data$person_id %in% !!subIdVec)
      }
      vdRaw <- vdQuery |> dplyr::collect()
      if ("visit_occurrence_id" %in% colnames(vdRaw)) {
        vdAmb <- vdRaw |>
          dplyr::filter(.data$visit_occurrence_id %in% ambVo$visit_occurrence_id)
      }
    }

    if (nrow(vdAmb) > 0L) {
      if (!"provider_id" %in% colnames(vdAmb)) vdAmb$provider_id <- NA_integer_
      if (!"visit_detail_start_date" %in% colnames(vdAmb)) {
        vdAmb <- vdAmb |>
          dplyr::left_join(ambVo |> dplyr::select("visit_occurrence_id", visit_detail_start_date = "visit_start_date"), by = "visit_occurrence_id")
      }
      if (!"visit_detail_concept_id" %in% colnames(vdAmb)) {
        vdAmb <- vdAmb |>
          dplyr::left_join(ambVo |> dplyr::select("visit_occurrence_id", visit_detail_concept_id = "visit_concept_id"), by = "visit_occurrence_id")
      }

      vdSpec <- vdAmb |>
        dplyr::left_join(provDf, by = "provider_id") |>
        dplyr::mutate(
          role = classifyProviderRole(.data$specialty_concept_id, .data$specialty_source_value, specMode),
          spec_key = ifelse(
            specMode == "omop_source" & !is.na(.data$specialty_source_value) & nzchar(trimws(.data$specialty_source_value)),
            trimws(as.character(.data$specialty_source_value)),
            as.character(dplyr::coalesce(.data$specialty_concept_id, 0L))
          ),
          enc_date = as.Date(.data$visit_detail_start_date)
        ) |>
        # Validation-paper deduplication rule: 1 encounter per (person_id, calendar day, specialty)
        dplyr::distinct(.data$person_id, .data$enc_date, .data$spec_key, .keep_all = TRUE) |>
        dplyr::arrange(.data$person_id, .data$spec_key, .data$enc_date) |>
        dplyr::group_by(.data$person_id, .data$spec_key) |>
        dplyr::mutate(is_first = dplyr::row_number() == 1L) |>
        dplyr::ungroup()

      vdCosts <- vapply(seq_len(nrow(vdSpec)), function(i) {
        vc <- vdSpec$visit_detail_concept_id[i]
        rl <- vdSpec$role[i]
        if (!is.na(vc) && vc == 581477L) {
          pcRole <- if (rl %in% c("gp", "nurse", "pharmacist_ahp")) rl else "default"
          return(getSettingUnitCost("Primary Care", pcRole))
        }
        if (rl == "gp") return(getSettingUnitCost("Primary Care", "gp"))
        if (rl == "nurse") return(getSettingUnitCost("Primary Care", "nurse"))
        if (vdSpec$is_first[i]) {
          return(getSettingUnitCost("Outpatient", if (rl == "surgical") "surgical_first" else "specialist_first"))
        }
        getSettingUnitCost("Outpatient", "specialist_followup")
      }, numeric(1))

      vdSpec$enc_cost <- vdCosts
      voAgg <- vdSpec |>
        dplyr::group_by(.data$visit_occurrence_id) |>
        dplyr::summarise(total_paid = round(sum(.data$enc_cost, na.rm = TRUE), 2), .groups = "drop")

      costStreams <- c(costStreams, list(tibble::tibble(
        cost_event_id = as.integer(voAgg$visit_occurrence_id),
        cost_domain_id = "Visit",
        total_paid = voAgg$total_paid,
        drg_source_value = NA_character_,
        provenance_tier = paste0("unit_tariff_visit_detail_", specMode)
      )))

      # Any ambVo without VD child rows still gets VO-level costing
      remAmbVo <- ambVo |> dplyr::filter(!.data$visit_occurrence_id %in% voAgg$visit_occurrence_id)
    } else {
      remAmbVo <- ambVo
    }

    if (nrow(remAmbVo) > 0L) {
      if (!"provider_id" %in% colnames(remAmbVo)) remAmbVo$provider_id <- NA_integer_
      voSpec <- remAmbVo |>
        dplyr::left_join(provDf, by = "provider_id") |>
        dplyr::mutate(
          role = classifyProviderRole(.data$specialty_concept_id, .data$specialty_source_value, specMode),
          spec_key = ifelse(
            specMode == "omop_source" & !is.na(.data$specialty_source_value) & nzchar(trimws(.data$specialty_source_value)),
            trimws(as.character(.data$specialty_source_value)),
            as.character(dplyr::coalesce(.data$specialty_concept_id, 0L))
          ),
          enc_date = as.Date(.data$visit_start_date)
        ) |>
        dplyr::arrange(.data$person_id, .data$spec_key, .data$enc_date, .data$visit_occurrence_id) |>
        dplyr::group_by(.data$person_id, .data$spec_key) |>
        dplyr::mutate(is_first = dplyr::row_number() == 1L) |>
        dplyr::ungroup()

      voCostVec <- vapply(seq_len(nrow(voSpec)), function(i) {
        vc <- voSpec$visit_concept_id[i]
        rl <- voSpec$role[i]
        if (!is.na(vc) && vc == 581477L) {
          pcRole <- if (rl %in% c("gp", "nurse", "pharmacist_ahp")) rl else "default"
          return(getSettingUnitCost("Primary Care", pcRole))
        }
        if (rl == "gp") return(getSettingUnitCost("Primary Care", "gp"))
        if (rl == "nurse") return(getSettingUnitCost("Primary Care", "nurse"))
        if (voSpec$is_first[i]) {
          return(getSettingUnitCost("Outpatient", if (rl == "surgical") "surgical_first" else "specialist_first"))
        }
        getSettingUnitCost("Outpatient", "specialist_followup")
      }, numeric(1))

      costStreams <- c(costStreams, list(tibble::tibble(
        cost_event_id = as.integer(voSpec$visit_occurrence_id),
        cost_domain_id = "Visit",
        total_paid = round(voCostVec, 2),
        drg_source_value = NA_character_,
        provenance_tier = paste0("unit_tariff_visit_", specMode)
      )))
    }
  }

  # --- D. Emergency Department Visits (9203, 581478) ---
  emVisits <- voDf |> dplyr::filter(.data$visit_concept_id %in% c(9203L, 581478L))
  if (nrow(emVisits) > 0L) {
    emRate <- getSettingUnitCost("Emergency", "ae_weighted_mean")
    costStreams <- c(costStreams, list(tibble::tibble(
      cost_event_id = as.integer(emVisits$visit_occurrence_id),
      cost_domain_id = "Visit",
      total_paid = rep(round(emRate, 2), nrow(emVisits)),
      drg_source_value = NA_character_,
      provenance_tier = "unit_tariff_emergency"
    )))
  }

  # --- E. Unbundled Ambulatory Procedures (excluding inpatient stays already bundled in DRG/HRG) ---
  if ("procedure_occurrence" %in% names(cdm)) {
    pQuery <- cdm$procedure_occurrence |>
      dplyr::select("procedure_occurrence_id", "person_id", dplyr::any_of("visit_occurrence_id"))
    if (!is.null(subIdVec)) {
      pQuery <- pQuery |> dplyr::filter(.data$person_id %in% !!subIdVec)
    }
    pDf <- pQuery |> dplyr::collect()
    if ("visit_occurrence_id" %in% colnames(pDf)) {
      pDf <- pDf |> dplyr::filter(is.na(.data$visit_occurrence_id) | !.data$visit_occurrence_id %in% costedInpatientVisitIds)
    }
    if (nrow(pDf) > 0L) {
      procRate <- getSettingUnitCost("Procedure", "ambulatory_procedure")
      costStreams <- c(costStreams, list(tibble::tibble(
        cost_event_id = as.integer(pDf$procedure_occurrence_id),
        cost_domain_id = "Procedure",
        total_paid = rep(round(procRate, 2), nrow(pDf)),
        drg_source_value = NA_character_,
        provenance_tier = "unit_tariff_procedure"
      )))
    }
  }

  currConcept <- currencyConceptForJurisdiction(juris)
  materializedCost <- if (length(costStreams) > 0L) {
    dplyr::bind_rows(costStreams) |>
      dplyr::mutate(
        cost_id = dplyr::row_number(),
        cost_type_concept_id = 32814L,
        currency_concept_id = currConcept,
        total_charge = .data$total_paid,
        total_cost = .data$total_paid,
        amount_allowed = .data$total_paid,
        paid_by_payer = .data$total_paid,
        paid_by_patient = 0.0,
        drg_concept_id = 0L
      ) |>
      dplyr::select(
        "cost_id", "cost_event_id", "cost_domain_id", "cost_type_concept_id",
        "currency_concept_id", "total_charge", "total_cost", "total_paid",
        "paid_by_payer", "paid_by_patient", "amount_allowed",
        "drg_concept_id", "drg_source_value", "provenance_tier"
      )
  } else {
    tibble::tibble(
      cost_id = integer(), cost_event_id = integer(), cost_domain_id = character(),
      cost_type_concept_id = integer(), currency_concept_id = integer(),
      total_charge = numeric(), total_cost = numeric(), total_paid = numeric(),
      paid_by_payer = numeric(), paid_by_patient = numeric(), amount_allowed = numeric(),
      drg_concept_id = integer(), drg_source_value = character(), provenance_tier = character()
    )
  }

  tierSummary <- if (nrow(materializedCost) > 0L) {
    materializedCost |>
      dplyr::group_by(.data$cost_domain_id, .data$provenance_tier) |>
      dplyr::summarise(
        n_records = dplyr::n(),
        mean_cost = round(mean(.data$total_paid, na.rm = TRUE), 2),
        total_cost = round(sum(.data$total_paid, na.rm = TRUE), 2),
        .groups = "drop"
      )
  } else {
    tibble::tibble()
  }

  if (inherits(cdm, "cdm_reference")) {
    cdm <- omopgenerics::insertTable(cdm = cdm, name = name, table = materializedCost, overwrite = overwrite)
  } else {
    cdm[[name]] <- materializedCost
  }

  provMeta <- list(
    strategy = resolvedStrategy,
    jurisdiction = juris,
    currency = switch(juris, uk_nhs = "GBP", es_sns = "EUR", us_cms = "USD", "EUR"),
    price_year = as.integer(priceYear),
    specialty_mode = specMode,
    encounter_grain = encGrain,
    ungrouped_policy = ungroupedPolicy,
    cost_table_name = name,
    n_cost_records = nrow(materializedCost),
    n_inpatient_grouped = nGrouped,
    n_inpatient_ungrouped = nUngrouped,
    excluded_inpatient_visit_ids = excludedVisitIds,
    excluded_inpatient_subjects = excludedSubjectIds,
    tier_summary = tierSummary
  )
  attr(cdm, "cost_provenance") <- provMeta
  cdm
}

#' @rdname prepareHospitalCosts
#' @export
prepare_hospital_costs <- prepareHospitalCosts

#' Inspect Cost Materialization Provenance on a CDM or Study Object
#'
#' @param x A `cdm_reference`, cohort table, or `omopheor_study` object.
#'
#' @return A named list describing how costs were sourced, grouped, and tariffed,
#'   or `NULL` if no provenance metadata is attached.
#' @export
costProvenance <- function(x) {
  if (!is.null(attr(x, "cost_provenance"))) {
    return(attr(x, "cost_provenance"))
  }
  if (inherits(x, "cdm_table") || inherits(x, "cohort_table") || inherits(x, "tbl_lazy")) {
    cdm <- tryCatch(omopgenerics::cdmReference(x), error = function(e) NULL)
    if (!is.null(cdm) && !is.null(attr(cdm, "cost_provenance"))) {
      return(attr(cdm, "cost_provenance"))
    }
    return(NULL)
  }
  if (is.list(x) && "cost_provenance" %in% names(x)) {
    return(x[["cost_provenance"]])
  }
  NULL
}

#' @rdname costProvenance
#' @export
cost_provenance <- costProvenance
