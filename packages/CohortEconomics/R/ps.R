#' Fit Propensity Score Model (Stage 3: Causal Adjustment)
#'
#' @description
#' `fit_ps()` estimates the probability (propensity score) of a patient being
#' assigned to the target cohort versus the comparator cohort, based on their baseline
#' covariates (e.g., age, sex).
#'
#' Because observational data lacks randomization, direct comparison between treatments
#' is often biased by confounding variables. Propensity scores are used in HEOR to
#' emulate a randomized controlled trial by matching or weighting patients who have
#' similar baseline characteristics. This function currently uses regularized logistic
#' regression via the `Cyclops` package.
#'
#' @param hcru_obj An `omopheor_hcru` (`hermes_hcru`) object containing the cohort data.
#' @param ... Additional arguments passed to the underlying model fitting functions.
#'
#' @return An `omopheor_ps` (`hermes_ps`) object containing the propensity score model and covariate data.
#'
#' @export
#' @importFrom stats predict
fit_ps <- function(hcru_obj, ...) {
  # ==============================================================================
  # Propensity Score Model Fitting (Stage 3: Causal Adjustment)
  # ==============================================================================
  #
  #  Covariates & Target/Comparator Union:
  #    Target Cohort (T=1)     Comparator Cohort (T=0)
  #            |                         |
  #            v                         v
  #      PatientProfiles (Age, Sex, Baseline Covariates)
  #            |
  #            v
  #     Cyclops Regularized Logistic Regression:
  #       P(Treatment = 1 | Covariates) -> propensity_score
  # ==============================================================================

  cm_data <- hcru_obj$cm_data
  model_fit <- NULL

  if (is.null(cm_data) && !is.null(hcru_obj$cdm) && !is.null(hcru_obj$target_cohort) && !is.null(hcru_obj$comparator_cohort)) {
    # Step 1: Extract baseline demographics for Target cohort
    target <- hcru_obj$cdm[[hcru_obj$target_cohort]] |>
      dplyr::select("subject_id", "cohort_start_date", dplyr::any_of("cohort_end_date")) |>
      PatientProfiles::addAge() |>
      PatientProfiles::addSex() |>
      dplyr::mutate(treatment = 1) |>
      dplyr::collect()

    # Step 2: Extract baseline demographics for Comparator cohort
    comp <- hcru_obj$cdm[[hcru_obj$comparator_cohort]] |>
      dplyr::select("subject_id", "cohort_start_date", dplyr::any_of("cohort_end_date")) |>
      PatientProfiles::addAge() |>
      PatientProfiles::addSex() |>
      dplyr::mutate(treatment = 0) |>
      dplyr::collect()

    # Step 3: Union populations and encode categorical covariates
    cm_data <- dplyr::bind_rows(target, comp) |>
      dplyr::mutate(sex_num = ifelse(.data$sex == "Female", 1, 0))

    # Step 4: Attach first outcome occurrence date if outcome cohort exists
    if (!is.null(hcru_obj$outcome_cohort) && hcru_obj$outcome_cohort %in% names(hcru_obj$cdm)) {
      outcomes <- hcru_obj$cdm[[hcru_obj$outcome_cohort]] |>
        dplyr::select(subject_id = "subject_id", outcome_date = "cohort_start_date") |>
        dplyr::collect() |>
        dplyr::group_by(.data$subject_id) |>
        dplyr::slice_min(.data$outcome_date, with_ties = FALSE) |>
        dplyr::ungroup()

      cm_data <- cm_data |>
        dplyr::left_join(outcomes, by = "subject_id")
    }

    # Step 5: Fit regularized logistic regression via Cyclops and predict propensity scores
    if (nrow(cm_data) > 0) {
      cyclops_data <- Cyclops::createCyclopsData(
        treatment ~ age + sex_num,
        modelType = "lr",
        data = cm_data
      )

      model_fit <- Cyclops::fitCyclopsModel(cyclops_data)
      cm_data$propensity_score <- predict(model_fit)
    }
  } else if (!is.null(cm_data) && inherits(cm_data, "CohortMethodData")) {
    model_fit <- CohortMethod::createPs(
      cohortMethodData = cm_data,
      prior = Cyclops::createPrior("laplace", useCrossValidation = TRUE),
      control = Cyclops::createControl(cvType = "auto", fold = 10, cvRepetitions = 1)
    )
  }

  # Step 6: Construct and return hermes_ps S3 object
  new_omopheor_ps(
    list(
      cm_data = cm_data,
      model = model_fit,
      hcru_obj = hcru_obj
    )
  )
}

#' Adjust Propensity Scores (Stage 3: Causal Adjustment)
#'
#' @description
#' `adjust_ps()` applies a matching algorithm based on the propensity scores calculated
#' by `fit_ps()`.
#'
#' By default, it performs greedy nearest-neighbor caliper matching. This pairs patients
#' in the target cohort with similar patients in the comparator cohort, discarding
#' unmatched patients. The resulting matched population is less biased and suitable
#' for generating the transition probabilities and costs used in the economic simulation.
#'
#' @param ps_obj An `omopheor_ps` (`hermes_ps`) object returned by `fit_ps()`.
#' @param caliper A numeric value specifying the maximum allowed distance between matched
#' propensity scores. Default is 0.2.
#' @param ratio Integer >= 1 specifying `1:ratio` nearest-neighbor matching from the
#' larger arm to each subject in the smaller arm without replacement. Default is `1L`.
#' @param propagateIndexDate Logical; if `TRUE`, propagates each anchor subject's
#' `cohort_start_date` onto its matched partner(s) (requiring the propagated index
#' date to fall on or before `cohort_end_date`), supporting time-dependent incident
#' exposure designs (e.g. Herpes Zoster onset in oncology cohorts). Default is `FALSE`.
#' @param ... Additional arguments passed to the matching function.
#'
#' @return An `omopheor_ps` (`hermes_ps`) object updated with a `matched_pop` attribute containing the matched cohort.
#'
#' @export
adjust_ps <- function(ps_obj, caliper = 0.2, ratio = 1L, propagateIndexDate = FALSE, ...) {
  ratio <- max(1L, as.integer(ratio))
  matched <- data.frame()
  if (inherits(ps_obj$model, "cyclopsFit")) {
    # Step 1: Identify target and comparator pools
    t_idx <- which(ps_obj$cm_data$treatment == 1)
    c_idx <- which(ps_obj$cm_data$treatment == 0)

    if (length(t_idx) > 0 && length(c_idx) > 0) {
      # Anchor on the smaller arm so 1:ratio matching draws from the larger pool
      target_is_smaller <- length(t_idx) <= length(c_idx)
      anchor_idx <- if (target_is_smaller) t_idx else c_idx
      pool_idx <- if (target_is_smaller) c_idx else t_idx

      anchor_ps <- ps_obj$cm_data$propensity_score[anchor_idx]
      pool_ps <- ps_obj$cm_data$propensity_score[pool_idx]

      has_end <- "cohort_end_date" %in% colnames(ps_obj$cm_data)
      anchor_start <- as.Date(ps_obj$cm_data$cohort_start_date[anchor_idx])
      pool_start <- as.Date(ps_obj$cm_data$cohort_start_date[pool_idx])
      pool_end <- if (has_end) as.Date(ps_obj$cm_data$cohort_end_date[pool_idx]) else rep(as.Date(NA), length(pool_idx))

      available_pool <- rep(TRUE, length(pool_idx))
      kept_rows <- list()
      subclass_id <- 0L

      # Step 2: Perform 1:ratio greedy nearest-neighbor matching without replacement
      for (i in seq_along(anchor_idx)) {
        ps_a <- anchor_ps[i]
        diffs <- abs(pool_ps - ps_a)
        diffs[!available_pool] <- Inf

        if (isTRUE(propagateIndexDate) && has_end && !is.na(anchor_start[i])) {
          valid_at_risk <- (is.na(pool_end) | anchor_start[i] <= pool_end) &
            (is.na(pool_start) | anchor_start[i] >= pool_start)
          diffs[!valid_at_risk] <- Inf
        }

        elig <- which(diffs <= caliper & is.finite(diffs))
        if (length(elig) > 0L) {
          ord <- elig[order(diffs[elig])]
          chosen <- ord[seq_len(min(ratio, length(ord)))]
          available_pool[chosen] <- FALSE
          subclass_id <- subclass_id + 1L

          a_row <- ps_obj$cm_data[anchor_idx[i], , drop = FALSE]
          p_rows <- ps_obj$cm_data[pool_idx[chosen], , drop = FALSE]

          if (isTRUE(propagateIndexDate) && !is.na(anchor_start[i])) {
            p_rows$cohort_start_date <- anchor_start[i]
          }

          a_row$subclass <- subclass_id
          a_row$weights <- 1.0
          p_rows$subclass <- subclass_id
          p_rows$weights <- 1.0 / nrow(p_rows)

          kept_rows <- c(kept_rows, list(a_row, p_rows))
        }
      }

      if (length(kept_rows) > 0L) {
        all_matched <- dplyr::bind_rows(kept_rows)
        cols_to_keep <- intersect(
          c("subject_id", "treatment", "propensity_score", "cohort_start_date", "cohort_end_date", "outcome_date", "subclass", "weights"),
          colnames(all_matched)
        )
        matched <- as.data.frame(all_matched[, cols_to_keep, drop = FALSE])
      }
    }
  } else if (!is.null(ps_obj$model)) {
    matched <- CohortMethod::matchOnPs(ps_obj$model, caliper = caliper, caliperScale = "standardized logit", maxRatio = ratio)
  }

  ps_obj$matched_pop <- matched
  new_omopheor_ps(ps_obj)
}

#' Assess Covariate Balance (Stage 3: Causal Adjustment)
#'
#' @description
#' `assess_balance()` calculates the Standardized Mean Differences (SMD) for covariates
#' before and after propensity score matching.
#'
#' In HEOR, this is a critical diagnostic step. A well-specified propensity score model
#' should balance the baseline covariates between the treatment and comparator arms,
#' resulting in SMDs close to zero (typically < 0.1).
#'
#' @param ps_obj An `omopheor_ps` (`hermes_ps`) object returned by `adjust_ps()`.
#' @param ... Additional arguments.
#'
#' @return An `omopheor_ps` (`hermes_ps`) object updated with an `smd_summary` attribute.
#'
#' @export
assess_balance <- function(ps_obj, ...) {
  # ponytail: minimal balance wrapper
  smd <- data.frame()
  if (is.data.frame(ps_obj$matched_pop) && nrow(ps_obj$matched_pop) > 0 && !is.null(ps_obj$hcru_obj$cm_data)) {
    if (inherits(ps_obj$hcru_obj$cm_data, "CohortMethodData")) {
      smd <- CohortMethod::computeCovariateBalance(ps_obj$matched_pop, ps_obj$hcru_obj$cm_data)
    }
  }

  ps_obj$smd_summary <- smd
  new_omopheor_ps(ps_obj)
}
