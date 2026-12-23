test_that("T005 [US1] compile_trajectories generates dynamic matrices and cost summary", {
  matched_pop <- data.frame(
    subject_id = c(1, 2, 3),
    cohort_start_date = as.Date(c("2020-01-01", "2020-01-01", "2020-01-01")),
    treatment = c(1, 1, 0), # 1 for target, 0 for comparator
    outcome_date = as.Date(c(NA, "2020-01-15", "2020-02-15"))
  )

  costs_df <- data.frame(
    subject_id = c(1, 2, 3),
    health_state = c("State_Baseline", "State_Outcome", "State_Baseline"),
    total_paid = c(500, 100, 550)
  )

  ps_obj <- structure(
    list(
      matched_pop = matched_pop,
      hcru_obj = list(costs = costs_df)
    ),
    class = "hermes_ps"
  )

  traj_obj <- compile_trajectories(ps_obj)

  expect_s3_class(traj_obj, "hermes_trajectories")
  expect_true(!is.null(traj_obj$matrices))
  expect_true("target_transition" %in% names(traj_obj$matrices))
  expect_true("comparator_transition" %in% names(traj_obj$matrices))

  expect_true(is.data.frame(traj_obj$costs))
  expect_true(all(c("health_state", "n_patients", "mean_cost", "se_cost") %in% colnames(traj_obj$costs)))

  # Check stats
  baseline_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Baseline", ]
  expect_equal(baseline_costs$mean_cost, mean(c(500, 550)))

  outcome_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Outcome", ]
  expect_equal(outcome_costs$mean_cost, 100)
  expect_equal(outcome_costs$se_cost, 0) # Fallback to 0 if n <= 1
})

test_that("compile_trajectories includes zero-cost matched patients in state cost summary", {
  matched_pop <- data.frame(
    subject_id = c(1, 2, 3, 4),
    cohort_start_date = as.Date(rep("2020-01-01", 4)),
    treatment = c(1, 1, 0, 0),
    outcome_date = as.Date(c(NA, "2020-01-15", "2020-02-15", NA))
  )

  # Subject 1 has two baseline records summing to 500; Subject 4 has no cost records ($0);
  # Subject 99 is unmatched and must not enter the matched cohort cost summary.
  costs_df <- data.frame(
    subject_id = c(1, 1, 2, 3, 99),
    health_state = c("State_Baseline", "State_Baseline", "State_Outcome", "State_Baseline", "State_Baseline"),
    total_paid = c(200, 300, 100, 550, 9999)
  )

  ps_obj <- structure(
    list(
      matched_pop = matched_pop,
      hcru_obj = list(costs = costs_df)
    ),
    class = "hermes_ps"
  )

  traj_obj <- compile_trajectories(ps_obj)

  baseline_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Baseline", ]
  expect_equal(baseline_costs$n_patients, 3)
  expect_equal(baseline_costs$mean_cost, mean(c(500, 550, 0)))
  expect_equal(baseline_costs$se_cost, stats::sd(c(500, 550, 0)) / sqrt(3))

  outcome_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Outcome", ]
  expect_equal(outcome_costs$n_patients, 1)
  expect_equal(outcome_costs$mean_cost, 100)
  expect_equal(outcome_costs$se_cost, 0)

  # All matched patients with zero cost records (empty costs table)
  empty_costs_ps <- structure(
    list(
      matched_pop = matched_pop[1:2, ],
      hcru_obj = list(
        costs = data.frame(
          subject_id = integer(),
          health_state = character(),
          total_paid = numeric()
        )
      )
    ),
    class = "hermes_ps"
  )
  zero_traj <- compile_trajectories(empty_costs_ps)
  expect_equal(nrow(zero_traj$costs), 1)
  expect_equal(zero_traj$costs$health_state, "State_Baseline")
  expect_equal(zero_traj$costs$n_patients, 2)
  expect_equal(zero_traj$costs$mean_cost, 0)
  expect_equal(zero_traj$costs$se_cost, 0)
})

test_that("compile_trajectories coalesces NA health_state before patient aggregation", {
  matched_pop <- data.frame(
    subject_id = c(1, 2, 3, 4),
    cohort_start_date = as.Date(rep("2020-01-01", 4)),
    treatment = c(1, 1, 0, 0),
    outcome_date = as.Date(c(NA, "2020-01-15", "2020-02-15", NA))
  )

  # Subject 1 has both a State_Baseline record and an NA health_state record;
  # both must sum into one patient_total without double-counting subject 1.
  costs_df <- data.frame(
    subject_id = c(1, 1, 2, 3),
    health_state = c("State_Baseline", NA_character_, "State_Outcome", "State_Baseline"),
    total_paid = c(200, 300, 100, 550)
  )

  ps_obj <- structure(
    list(
      matched_pop = matched_pop,
      hcru_obj = list(costs = costs_df)
    ),
    class = "hermes_ps"
  )

  traj_obj <- compile_trajectories(ps_obj)

  baseline_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Baseline", ]
  expect_equal(nrow(baseline_costs), 1)
  expect_equal(baseline_costs$n_patients, 3)
  expect_equal(baseline_costs$mean_cost, mean(c(500, 550, 0)))
  expect_equal(baseline_costs$se_cost, stats::sd(c(500, 550, 0)) / sqrt(3))

  outcome_costs <- traj_obj$costs[traj_obj$costs$health_state == "State_Outcome", ]
  expect_equal(outcome_costs$n_patients, 1)
  expect_equal(outcome_costs$mean_cost, 100)
  expect_equal(outcome_costs$se_cost, 0)
})
