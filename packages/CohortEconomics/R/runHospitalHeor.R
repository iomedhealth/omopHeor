#' Run End-to-End Hospital HEOR Pipeline with Match-First Scoping, Readiness, DRG Grouping, and Tariff Fallback
#'
#' @description
#' Executes the complete adaptive hospital HEOR pipeline on an OMOP CDM without
#' requiring random pre-sampling of large comparator cohorts:
#' 1. **Stage 1 & 3 (Match First across Full Cohorts)**: Initializes the study and
#'    runs propensity score matching (`fit_ps()` -> `adjust_ps(ratio, propagateIndexDate)`)
#'    across 100% of `targetCohort` and `comparatorCohort`, materializing an OMOP
#'    `cohort_table` (`matchedCohortName`) in `cdm`.
#' 2. **Gate 0 (HE Readiness on Matched Population)**: Calls
#'    `HealthEconomicReadiness::assessHeReadiness()` on the matched cohort; aborts cleanly
#'    (or returns the readiness diagnostic when `stopOnBlocked = FALSE`) if blocked.
#' 3. **Casemix & Tariff Materialization (Scoped to Matched Subjects)**: Calls
#'    `CohortCosts::prepareHospitalCosts()` strictly on the matched subjects — reusing
#'    native costs if present, mapping pre-existing DRGs/APR-GRDs/HRGs, or dynamically
#'    computing `MS-DRG` / `HRG4+` via `opendrg` and applying bundled reference tariffs.
#' 4. **Stage 2, 4, 5 & 6 Execution**: Extracts HCRU and state costs on the matched
#'    arms (`extract_hcru()`), compiles Markov transition matrices (`compile_trajectories()`),
#'    runs Probabilistic Sensitivity Analysis (`simulate_economics()`), and computes
#'    Bayesian CEA (`run_cea()`).
#'
#' @param cdm A `cdm_reference` object containing target, comparator, and outcome cohorts.
#' @param targetCohort Name of the target treatment cohort table in `cdm`. Default: `"target_cohort"`.
#' @param comparatorCohort Name of the comparator cohort table in `cdm`. Default: `"comparator_cohort"`.
#' @param outcomeCohort Name of the clinical outcome cohort table in `cdm`. Default: `"outcome_cohort"`.
#' @param jurisdiction Healthcare jurisdiction: `"auto"`, `"es_sns"`, `"uk_nhs"`, or `"us_cms"`.
#' @param priceYear Integer target price year (2015--2026). Default: `2026L`.
#' @param allowReview Logical; if `TRUE` (default), allows `"Review"` status CDMs
#'   to proceed via automated casemix/tariff fallbacks.
#' @param stopOnBlocked Logical; if `TRUE` (default), raises an informative error
#'   when a CDM fails the readiness gate; if `FALSE`, returns the `omopheor_readiness` object.
#' @param ungroupedPolicy Policy for inpatient stays failing DRG/HRG grouping:
#'   `"impute_specialty_los"`, `"exclude_from_cost"`, or `"zero"`.
#'   Default: `"impute_specialty_los"`.
#' @param includeBaseline Logical; whether to compute Stage 2 `summarise_baseline()`. Default: `FALSE`.
#' @param baselineWindow Numeric vector of length 2 for baseline window. Default: `c(-365, -1)`.
#' @param followupWindow Numeric vector of length 2 for follow-up window. Default: `c(0, 365)`.
#' @param caliper Propensity score matching caliper width. Default: `0.25`.
#' @param ratio Integer >= 1 specifying `1:ratio` PS matching from the larger pool
#'   to each subject in the smaller arm. Default: `1L`.
#' @param propagateIndexDate Logical; if `TRUE`, propagates each anchor subject's
#'   `cohort_start_date` onto matched partner(s) at risk. Default: `FALSE`.
#' @param matchedCohortName Name of the combined matched two-arm `cohort_table`
#'   materialized in `cdm` for downstream `addVisits()` / `addCosts()` reporting.
#'   Default: `"matched_study_arms"`.
#' @param timeHorizon Economic simulation horizon in years. Default: `5`.
#' @param discountRate Annual discount rate for costs and QALYs. Default: `0.03`.
#' @param nSamples Number of Probabilistic Sensitivity Analysis (PSA) draws. Default: `100`.
#' @param customTariffs Optional custom casemix tariff table (`code_std`, `unit_cost`).
#'
#' @return An `omopheor_cea` (`hermes_cea`) S3 object enriched with `cdm` (containing
#'   `cdm[[matchedCohortName]]`), `readiness`, `cost_provenance`, `state_costs`,
#'   and `patient_costs`.
#' @export
runHospitalHeor <- function(
  cdm,
  targetCohort = "target_cohort",
  comparatorCohort = "comparator_cohort",
  outcomeCohort = "outcome_cohort",
  jurisdiction = c("auto", "es_sns", "uk_nhs", "us_cms"),
  priceYear = 2026L,
  allowReview = TRUE,
  stopOnBlocked = TRUE,
  ungroupedPolicy = c("impute_specialty_los", "exclude_from_cost", "zero"),
  includeBaseline = FALSE,
  baselineWindow = c(-365, -1),
  followupWindow = c(0, 365),
  caliper = 0.25,
  ratio = 1L,
  propagateIndexDate = FALSE,
  matchedCohortName = "matched_study_arms",
  timeHorizon = 5,
  discountRate = 0.03,
  nSamples = 100,
  customTariffs = NULL
) {
  jurisdiction <- match.arg(jurisdiction)
  ungroupedPolicy <- match.arg(ungroupedPolicy)

  # Pre-flight structural readiness check if CDM is not even a valid cdm_reference / lacks core tables
  if (!is.list(cdm) || !all(c("person", "visit_occurrence") %in% names(cdm))) {
    readinessBlocked <- HealthEconomicReadiness::assessHeReadiness(cdm = cdm, jurisdiction = jurisdiction)
    if (!isTRUE(stopOnBlocked)) {
      return(readinessBlocked)
    }
    reason <- readinessBlocked$routing_plan$block_reason
    cli::cli_abort(c(
      "Hospital CDM did not pass the Health Economic Readiness gate.",
      "x" = if (!is.null(reason)) reason else "Missing required OMOP core tables.",
      "i" = "Inspect diagnostics with {.code HealthEconomicReadiness::assessHeReadiness(cdm)}."
    ))
  }

  # Step 1: Initialize on full cohorts & fit/match Propensity Scores FIRST (fast across 10k+ pools)
  baseStudy <- init(
    cdm = cdm,
    target_cohort = targetCohort,
    comparator_cohort = comparatorCohort,
    outcome_cohort = outcomeCohort
  )

  psStudy <- fit_ps(baseStudy) |>
    adjust_ps(
      caliper = caliper,
      ratio = ratio,
      propagateIndexDate = propagateIndexDate
    )

  matchedPop <- psStudy$matched_pop
  if (!is.data.frame(matchedPop) || nrow(matchedPop) == 0L) {
    cli::cli_abort("Propensity score matching produced 0 matched pairs; try relaxing 'caliper'.")
  }

  # Materialize matched Target, matched Comparator, and combined two-arm OMOP cohort_tables
  if (!"cohort_end_date" %in% colnames(matchedPop)) {
    matchedPop$cohort_end_date <- as.Date(matchedPop$cohort_start_date) + 365L
  } else {
    matchedPop$cohort_end_date <- dplyr::coalesce(
      as.Date(matchedPop$cohort_end_date),
      as.Date(matchedPop$cohort_start_date) + 365L
    )
  }

  tMatchedDf <- matchedPop[matchedPop$treatment == 1, , drop = FALSE] |>
    dplyr::transmute(
      cohort_definition_id = 1L,
      subject_id = as.integer(.data$subject_id),
      cohort_start_date = as.Date(.data$cohort_start_date),
      cohort_end_date = as.Date(.data$cohort_end_date)
    )
  cMatchedDf <- matchedPop[matchedPop$treatment == 0, , drop = FALSE] |>
    dplyr::transmute(
      cohort_definition_id = 1L,
      subject_id = as.integer(.data$subject_id),
      cohort_start_date = as.Date(.data$cohort_start_date),
      cohort_end_date = as.Date(.data$cohort_end_date)
    )
  bothMatchedDf <- dplyr::bind_rows(
    tMatchedDf |> dplyr::mutate(cohort_definition_id = 1L),
    cMatchedDf |> dplyr::mutate(cohort_definition_id = 2L)
  )
  bothSetRef <- tibble::tibble(
    cohort_definition_id = c(1L, 2L),
    cohort_name = c(as.character(targetCohort), as.character(comparatorCohort))
  )

  tMatchedName <- paste0(matchedCohortName, "_target")
  cMatchedName <- paste0(matchedCohortName, "_comparator")

  cdm <- omopgenerics::insertTable(cdm, name = tMatchedName, table = tMatchedDf, overwrite = TRUE)
  cdm[[tMatchedName]] <- omopgenerics::newCohortTable(cdm[[tMatchedName]], .softValidation = TRUE)

  cdm <- omopgenerics::insertTable(cdm, name = cMatchedName, table = cMatchedDf, overwrite = TRUE)
  cdm[[cMatchedName]] <- omopgenerics::newCohortTable(cdm[[cMatchedName]], .softValidation = TRUE)

  cdm <- omopgenerics::insertTable(cdm, name = matchedCohortName, table = bothMatchedDf, overwrite = TRUE)
  cdm[[matchedCohortName]] <- omopgenerics::newCohortTable(
    cdm[[matchedCohortName]],
    cohortSetRef = bothSetRef,
    .softValidation = TRUE
  )

  # Step 2: Gate 0 — Assess HE Readiness scoped strictly to the matched cohort
  readiness <- HealthEconomicReadiness::assessHeReadiness(
    cdm = cdm[[matchedCohortName]],
    jurisdiction = jurisdiction
  )

  if (!HealthEconomicReadiness::isHeReady(readiness, allowReview = allowReview)) {
    if (!isTRUE(stopOnBlocked)) {
      return(readiness)
    }
    reason <- readiness$routing_plan$block_reason
    if (is.null(reason)) {
      reason <- sprintf("Overall readiness status '%s' did not meet gate criteria.", readiness$overall_status)
    }
    cli::cli_abort(c(
      "Hospital CDM did not pass the Health Economic Readiness gate.",
      "x" = reason,
      "i" = "Inspect diagnostics with {.code HealthEconomicReadiness::assessHeReadiness(cdm)}."
    ))
  }

  # Step 3: Materialize DRGs/HRGs & reference tariffs ONLY on the matched subjects
  cdmPrepared <- CohortCosts::prepareHospitalCosts(
    cdm = cdm,
    readiness = readiness,
    cohort = cdm[[matchedCohortName]],
    jurisdiction = jurisdiction,
    priceYear = priceYear,
    ungroupedPolicy = ungroupedPolicy,
    customTariffs = customTariffs,
    name = "cost",
    overwrite = TRUE
  )
  prov <- CohortCosts::costProvenance(cdmPrepared)

  # Step 4: Extract HCRU & state-tagged costs on the matched cohorts, then simulate & run CEA
  matchedStudy <- init(
    cdm = cdmPrepared,
    target_cohort = tMatchedName,
    comparator_cohort = cMatchedName,
    outcome_cohort = outcomeCohort,
    readiness = readiness
  )

  if (isTRUE(includeBaseline) &&
    requireNamespace("PatientProfiles", quietly = TRUE) &&
    requireNamespace("CohortCharacteristics", quietly = TRUE)) {
    matchedStudy <- summarise_baseline(matchedStudy)
  }

  hcruStudy <- extract_hcru(
    study = matchedStudy,
    baseline_window = baselineWindow,
    followup_window = followupWindow
  )

  psStudy$hcru_obj <- hcruStudy
  trajStudy <- compile_trajectories(psStudy)
  simStudy <- simulate_economics(
    traj_obj = trajStudy,
    time_horizon = timeHorizon,
    discount_rate = discountRate,
    n_samples = nSamples
  )
  ceaStudy <- run_cea(simStudy)

  ceaStudy$cdm <- cdmPrepared
  ceaStudy$matched_cohort_name <- matchedCohortName
  ceaStudy$readiness <- readiness
  ceaStudy$cost_provenance <- prov
  ceaStudy$state_costs <- trajStudy$costs
  ceaStudy$patient_costs <- hcruStudy$costs
  ceaStudy
}

#' @rdname runHospitalHeor
#' @export
run_hospital_heor <- runHospitalHeor
