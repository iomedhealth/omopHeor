test_that("omopHeor metapackage re-exports functions from all 4 sub-packages", {
  library(omopHeor)
  # HealthEconomicReadiness
  expect_true(exists("assessHeReadiness", mode = "function"))
  expect_true(exists("isHeReady", mode = "function"))
  expect_true(exists("tableHeReadiness", mode = "function"))
  expect_true(exists("plotHeReadiness", mode = "function"))

  # CohortUtilisation
  expect_true(exists("addInpatients", mode = "function"))
  expect_true(exists("addEmergencyCare", mode = "function"))
  expect_true(exists("addOutpatientVisits", mode = "function"))
  expect_true(exists("addVisits", mode = "function"))
  expect_true(exists("addPrescriptions", mode = "function"))
  expect_true(exists("addProcedures", mode = "function"))
  expect_true(exists("summariseUtilization", mode = "function"))

  # CohortCosts
  expect_true(exists("addCosts", mode = "function"))
  expect_true(exists("summariseCosts", mode = "function"))
  expect_true(exists("tableCosts", mode = "function"))
  expect_true(exists("resolveCasemix", mode = "function"))
  expect_true(exists("prepareHospitalCosts", mode = "function"))
  expect_true(exists("getReferenceTariffs", mode = "function"))

  # CohortEconomics
  expect_true(exists("init", mode = "function"))
  expect_true(exists("fit_ps", mode = "function"))
  expect_true(exists("compile_trajectories", mode = "function"))
  expect_true(exists("simulate_economics", mode = "function"))
  expect_true(exists("run_cea", mode = "function"))
  expect_true(exists("runHospitalHeor", mode = "function"))
  expect_true(exists("mockOmopHeor", mode = "function"))
  expect_true(exists("mockHospitalCdm", mode = "function"))
  expect_true(exists("mockHERMES", mode = "function"))
})

test_that("omopHeor end-to-end multi-domain workflow executes cleanly", {
  library(omopHeor)
  cdm <- mockOmopHeor()

  # Full pipeline using re-exported functions
  cohortEnriched <- cdm$target_cohort |>
    addVisits(window = list(baseline = c(-365, -1), followup = c(0, 365))) |>
    addCosts(window = list(followup = c(0, 365)))

  expect_true(inherits(cohortEnriched, "cohort_table"))
  cols <- colnames(cohortEnriched |> dplyr::collect())
  expect_true("inpatient_admissions_followup" %in% cols)
  expect_true("cost_total_followup" %in% cols)
})

test_that("omopHeor adaptive hospital HEOR pipeline works from umbrella metapackage", {
  library(omopHeor)
  cdmApr <- mockHospitalCdm("es_aprgrd")
  r <- assessHeReadiness(cdmApr)
  expect_true(isHeReady(r))

  cea <- runHospitalHeor(cdmApr, nSamples = 20, timeHorizon = 3, caliper = 0.5)
  expect_s3_class(cea, "omopheor_cea")
  expect_equal(cea$cost_provenance$jurisdiction, "es_sns")
})
