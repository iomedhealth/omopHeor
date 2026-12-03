#' Run End-to-End Hospital HEOR Pipeline with Automated Readiness, DRG Grouping, and Tariff Fallback
#'
#' @description
#' Executes the complete adaptive hospital HEOR pipeline on an OMOP CDM:
#' 1. **Readiness Gate**: Calls `CohortReadiness::assessHeReadiness()` to evaluate
#'    encounter grain (`visit_occurrence` vs `visit_detail`), provider specialty
#'    granularity (`OMOP-standard` vs `OMOP-source`), casemix coding, and cost coverage.
#' 2. **Viability Check**: Verifies `CohortReadiness::isHeReady()`; aborts cleanly
#'    (or returns the readiness diagnostic when `stopOnBlocked = FALSE`) if blocked.
#' 3. **Casemix & Tariff Materialization**: Calls `CohortCosts::prepareHospitalCosts()`
#'    to preserve native costs if present, map pre-existing DRGs/APR-GRDs/HRGs to
#'    tariffs, or dynamically compute `MS-DRG` / `HRG4+` via `opendrg` and apply
#'    bundled reference unit costs (`es_sns`, `uk_nhs`, or `us_cms`).
#' 4. **6-Stage HEOR Execution**: Runs `init()` -> `extract_hcru()` -> `fit_ps()` ->
#'    `adjust_ps()` -> `compile_trajectories()` -> `simulate_economics()` -> `run_cea()`.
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
#' @param includeBaseline Logical; whether to compute Stage 2 `summarise_baseline()`
#'   (requires `CohortCharacteristics` and `PatientProfiles`). Default: `FALSE`.
#' @param baselineWindow Numeric vector of length 2 for baseline window. Default: `c(-365, -1)`.
#' @param followupWindow Numeric vector of length 2 for follow-up window. Default: `c(0, 365)`.
#' @param caliper Propensity score matching caliper width. Default: `0.25`.
#' @param timeHorizon Economic simulation horizon in years. Default: `5`.
#' @param discountRate Annual discount rate for costs and QALYs. Default: `0.03`.
#' @param nSamples Number of Probabilistic Sensitivity Analysis (PSA) draws. Default: `100`.
#' @param customTariffs Optional custom casemix tariff table (`code_std`, `unit_cost`).
#'
#' @return An `omopheor_cea` (`hermes_cea`) S3 object enriched with `readiness`
#'   and `cost_provenance` metadata (or an `omopheor_readiness` object if blocked
#'   and `stopOnBlocked = FALSE`).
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
  timeHorizon = 5,
  discountRate = 0.03,
  nSamples = 100,
  customTariffs = NULL
) {
  jurisdiction <- match.arg(jurisdiction)
  ungroupedPolicy <- match.arg(ungroupedPolicy)

  # Build lightweight subject union filter for readiness & cost materialization scoping
  studySubjectScope <- NULL
  if (all(c(targetCohort, comparatorCohort) %in% names(cdm))) {
    tSubs <- cdm[[targetCohort]] |> dplyr::select("subject_id") |> dplyr::distinct() |> dplyr::collect()
    cSubs <- cdm[[comparatorCohort]] |> dplyr::select("subject_id") |> dplyr::distinct() |> dplyr::collect()
    studySubjectScope <- tibble::tibble(subject_id = unique(c(tSubs$subject_id, cSubs$subject_id)))
  }

  # Step 1: Assess hospital HE readiness
  readiness <- CohortReadiness::assessHeReadiness(
    cdm = cdm,
    cohort = studySubjectScope,
    jurisdiction = jurisdiction
  )

  # Step 2: Enforce readiness gate
  if (!CohortReadiness::isHeReady(readiness, allowReview = allowReview)) {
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
      "i" = "Inspect diagnostics with {.code CohortReadiness::assessHeReadiness(cdm)}."
    ))
  }

  # Step 3: Materialize DRGs/HRGs and fallback reference tariffs if native costs absent
  cdmPrepared <- CohortCosts::prepareHospitalCosts(
    cdm = cdm,
    readiness = readiness,
    cohort = studySubjectScope,
    jurisdiction = jurisdiction,
    priceYear = priceYear,
    ungroupedPolicy = ungroupedPolicy,
    customTariffs = customTariffs,
    name = "cost",
    overwrite = TRUE
  )
  prov <- CohortCosts::costProvenance(cdmPrepared)

  # Step 4: Execute the 6-stage HEOR pipeline
  study <- init(
    cdm = cdmPrepared,
    target_cohort = targetCohort,
    comparator_cohort = comparatorCohort,
    outcome_cohort = outcomeCohort,
    readiness = readiness
  )

  if (isTRUE(includeBaseline) &&
    requireNamespace("PatientProfiles", quietly = TRUE) &&
    requireNamespace("CohortCharacteristics", quietly = TRUE)) {
    study <- summarise_baseline(study)
  }

  hcruStudy <- extract_hcru(
    study = study,
    baseline_window = baselineWindow,
    followup_window = followupWindow
  )

  psStudy <- fit_ps(hcruStudy) |>
    adjust_ps(caliper = caliper)

  trajStudy <- compile_trajectories(psStudy)
  simStudy <- simulate_economics(
    traj_obj = trajStudy,
    time_horizon = timeHorizon,
    discount_rate = discountRate,
    n_samples = nSamples
  )
  ceaStudy <- run_cea(simStudy)

  ceaStudy$readiness <- readiness
  ceaStudy$cost_provenance <- prov
  ceaStudy$state_costs <- trajStudy$costs
  ceaStudy$patient_costs <- hcruStudy$costs
  ceaStudy
}

#' @rdname runHospitalHeor
#' @export
run_hospital_heor <- runHospitalHeor
