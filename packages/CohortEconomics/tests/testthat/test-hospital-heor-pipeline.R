buildSyntheticHospitalCdm <- function(archetype = c("es_cie10", "uk_hes", "es_aprgrd"), env = parent.frame()) {
  archetype <- match.arg(archetype)
  con <- DBI::dbConnect(duckdb::duckdb(), ":memory:")
  withr::defer(DBI::dbDisconnect(con, shutdown = TRUE), envir = env)

  # 6 patients: 1..3 in target_cohort, 4..6 in comparator_cohort (matched ages/sexes)
  person <- tibble::tibble(
    person_id = 1:6,
    gender_concept_id = c(8507L, 8532L, 8507L, 8507L, 8532L, 8507L),
    year_of_birth = c(1957L, 1952L, 1962L, 1958L, 1953L, 1961L),
    month_of_birth = rep(6L, 6),
    day_of_birth = rep(15L, 6),
    race_concept_id = rep(0L, 6),
    ethnicity_concept_id = rep(0L, 6)
  )
  observation_period <- tibble::tibble(
    observation_period_id = 1:6,
    person_id = 1:6,
    observation_period_start_date = rep(as.Date("2020-01-01"), 6),
    observation_period_end_date = rep(as.Date("2025-12-31"), 6),
    period_type_concept_id = rep(0L, 6)
  )
  provider <- tibble::tibble(
    provider_id = c(1L, 2L, 3L),
    specialty_concept_id = c(38004451L, 38004465L, 38004446L),
    specialty_source_value = c("320_Cardiology", "110_Ortho", "GP_Partner")
  )
  visit_occurrence <- tibble::tibble(
    visit_occurrence_id = c(101L, 102L, 103L, 104L, 105L, 106L),
    person_id = c(1L, 2L, 3L, 4L, 5L, 6L),
    visit_concept_id = c(9201L, 9201L, 581477L, 9201L, 9203L, 581477L),
    visit_start_date = as.Date(c("2024-02-10", "2024-06-15", "2024-03-01", "2024-02-18", "2024-07-02", "2024-04-01")),
    visit_end_date = as.Date(c("2024-02-15", "2024-06-21", "2024-03-01", "2024-02-23", "2024-07-02", "2024-04-01")),
    visit_type_concept_id = rep(44818517L, 6),
    provider_id = c(1L, 2L, 3L, 1L, 1L, 3L),
    discharged_to_concept_id = c(8536L, 8536L, NA_integer_, 8536L, NA_integer_, NA_integer_)
  )

  DBI::dbWriteTable(con, "person", person)
  DBI::dbWriteTable(con, "observation_period", observation_period)
  DBI::dbWriteTable(con, "provider", provider)
  DBI::dbWriteTable(con, "visit_occurrence", visit_occurrence)

  if (archetype == "es_cie10") {
    DBI::dbWriteTable(con, "condition_occurrence", tibble::tibble(
      condition_occurrence_id = 1:6,
      person_id = c(1L, 1L, 2L, 2L, 4L, 4L),
      visit_occurrence_id = c(101L, 101L, 102L, 102L, 104L, 104L),
      condition_concept_id = c(312327L, 197320L, 312327L, 201826L, 312327L, 197320L),
      condition_source_concept_id = c(1001L, 1002L, 1001L, 1003L, 1001L, 1002L),
      condition_status_concept_id = c(32902L, 32908L, 32902L, 32908L, 32902L, 32908L),
      condition_type_concept_id = rep(32817L, 6),
      condition_start_date = as.Date(c("2024-02-10", "2024-02-10", "2024-06-15", "2024-06-15", "2024-02-18", "2024-02-18"))
    ))
    DBI::dbWriteTable(con, "procedure_occurrence", tibble::tibble(
      procedure_occurrence_id = 1:2,
      person_id = c(1L, 4L),
      visit_occurrence_id = c(101L, 104L),
      procedure_concept_id = c(2001L, 2001L),
      procedure_source_concept_id = c(2001L, 2001L),
      procedure_date = as.Date(c("2024-02-11", "2024-02-19")),
      procedure_type_concept_id = rep(38000275L, 2)
    ))
    DBI::dbWriteTable(con, "concept", tibble::tibble(
      concept_id = c(1001L, 1002L, 1003L, 2001L),
      concept_name = c("NSTEMI", "AKI", "T2DM", "PCI"),
      domain_id = c("Condition", "Condition", "Condition", "Procedure"),
      vocabulary_id = c("ICD10CM", "ICD10CM", "ICD10CM", "ICD10PCS"),
      concept_class_id = rep("Code", 4),
      standard_concept = c(NA, NA, NA, "S"),
      concept_code = c("I21.4", "N17.9", "E11.9", "02703ZZ"),
      valid_start_date = as.Date("1970-01-01"),
      valid_end_date = as.Date("2099-12-31"),
      invalid_reason = NA_character_
    ))
  } else if (archetype == "uk_hes") {
    DBI::dbWriteTable(con, "condition_occurrence", tibble::tibble(
      condition_occurrence_id = 1:6,
      person_id = c(1L, 1L, 2L, 2L, 4L, 4L),
      visit_occurrence_id = c(101L, 101L, 102L, 102L, 104L, 104L),
      condition_concept_id = c(1001L, 1002L, 1001L, 1002L, 1001L, 1002L),
      condition_source_concept_id = c(1001L, 1002L, 1001L, 1002L, 1001L, 1002L),
      condition_status_concept_id = c(32902L, 32908L, 32902L, 32908L, 32902L, 32908L),
      condition_type_concept_id = rep(32817L, 6),
      condition_start_date = as.Date(c("2024-02-10", "2024-02-10", "2024-06-15", "2024-06-15", "2024-02-18", "2024-02-18"))
    ))
    DBI::dbWriteTable(con, "procedure_occurrence", tibble::tibble(
      procedure_occurrence_id = 1:3,
      person_id = c(1L, 2L, 4L),
      visit_occurrence_id = c(101L, 102L, 104L),
      procedure_concept_id = c(2001L, 2001L, 2001L),
      procedure_source_concept_id = c(2001L, 2001L, 2001L),
      procedure_date = as.Date(c("2024-02-11", "2024-06-16", "2024-02-19")),
      procedure_type_concept_id = rep(38000275L, 3)
    ))
    DBI::dbWriteTable(con, "concept", tibble::tibble(
      concept_id = c(1001L, 1002L, 2001L),
      concept_name = c("Hip OA", "Hypertension", "Total hip replacement"),
      domain_id = c("Condition", "Condition", "Procedure"),
      vocabulary_id = c("ICD10", "ICD10", "OPCS4"),
      concept_class_id = rep("Code", 3),
      standard_concept = rep(NA_character_, 3),
      concept_code = c("M16.1", "I10", "W37.1"),
      valid_start_date = as.Date("1970-01-01"),
      valid_end_date = as.Date("2099-12-31"),
      invalid_reason = NA_character_
    ))
  } else if (archetype == "es_aprgrd") {
    DBI::dbWriteTable(con, "condition_occurrence", tibble::tibble(
      condition_occurrence_id = 1:3,
      person_id = c(1L, 2L, 4L),
      visit_occurrence_id = c(101L, 102L, 104L),
      condition_concept_id = c(312327L, 312327L, 312327L),
      condition_start_date = as.Date(c("2024-02-10", "2024-06-15", "2024-02-18")),
      condition_type_concept_id = rep(32817L, 3)
    ))
    DBI::dbWriteTable(con, "cost", tibble::tibble(
      cost_id = 1:3,
      cost_event_id = c(101L, 102L, 104L),
      cost_domain_id = c("Visit", "Visit", "Visit"),
      cost_type_concept_id = rep(32814L, 3),
      total_paid = c(0.0, 0.0, 0.0),
      total_charge = c(0.0, 0.0, 0.0),
      drg_source_value = c("APR-GRD:194-2", "APR-GRD:194-3", "APR-GRD:301-2")
    ))
  }

  cdm <- CDMConnector::cdmFromCon(con, cdmSchema = "main", writeSchema = "main", cdmName = paste0("hospital_", archetype))

  target <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = 1:3,
    cohort_start_date = rep(as.Date("2024-01-01"), 3),
    cohort_end_date = rep(as.Date("2024-12-31"), 3)
  )
  comparator <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = 4:6,
    cohort_start_date = rep(as.Date("2024-01-01"), 3),
    cohort_end_date = rep(as.Date("2024-12-31"), 3)
  )
  outcome <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = c(2L, 5L),
    cohort_start_date = as.Date(c("2024-06-01", "2024-06-20")),
    cohort_end_date = as.Date(c("2024-06-01", "2024-06-20"))
  )

  cdm <- omopgenerics::insertTable(cdm, name = "target_cohort", table = target)
  cdm$target_cohort <- omopgenerics::newCohortTable(cdm$target_cohort, .softValidation = TRUE)
  cdm <- omopgenerics::insertTable(cdm, name = "comparator_cohort", table = comparator)
  cdm$comparator_cohort <- omopgenerics::newCohortTable(cdm$comparator_cohort, .softValidation = TRUE)
  cdm <- omopgenerics::insertTable(cdm, name = "outcome_cohort", table = outcome)
  cdm$outcome_cohort <- omopgenerics::newCohortTable(cdm$outcome_cohort, .softValidation = TRUE)
  cdm
}

test_that("runHospitalHeor executes full readiness -> DRG/HRG -> tariff -> CEA pipeline across UK and Spanish hospitals", {
  # 1. Spanish hospital with pre-computed APR-GRD codes and zero financials
  cdmApr <- buildSyntheticHospitalCdm("es_aprgrd")
  ceaApr <- runHospitalHeor(cdmApr, nSamples = 25, timeHorizon = 3, caliper = 0.5)
  expect_s3_class(ceaApr, "omopheor_cea")
  expect_equal(ceaApr$readiness$routing_plan$cost_strategy, "native_drg_tariff")
  expect_equal(ceaApr$cost_provenance$jurisdiction, "es_sns")
  expect_gt(nrow(ceaApr$state_costs), 0L)
  expect_gt(sum(ceaApr$patient_costs$total_paid), 5000)
  expect_true(!is.null(ceaApr$cea_results))

  skip_if_not(length(find.package("opendrg", quiet = TRUE)) > 0L)

  # 2. Spanish CIE-10-ES hospital with NO cost table and NO DRGs -> dynamic MS-DRG + SNS tariffs
  cdmEs <- buildSyntheticHospitalCdm("es_cie10")
  ceaEs <- runHospitalHeor(cdmEs, jurisdiction = "es_sns", nSamples = 25, timeHorizon = 3, caliper = 0.5)
  expect_s3_class(ceaEs, "omopheor_cea")
  expect_equal(ceaEs$readiness$routing_plan$grouper_system, "msdrg")
  expect_equal(ceaEs$cost_provenance$strategy, "opendrg_tariff")
  expect_equal(ceaEs$cost_provenance$currency, "EUR")
  expect_gt(sum(ceaEs$patient_costs$total_paid), 10000)

  # 3. UK NHS HES hospital with NO cost table and NO HRGs -> dynamic HRG4+ + NHS Cost Collection
  cdmUk <- buildSyntheticHospitalCdm("uk_hes")
  ceaUk <- runHospitalHeor(cdmUk, nSamples = 25, timeHorizon = 3, caliper = 0.5)
  expect_s3_class(ceaUk, "omopheor_cea")
  expect_equal(ceaUk$readiness$routing_plan$jurisdiction, "uk_nhs")
  expect_equal(ceaUk$readiness$routing_plan$grouper_system, "hrg4plus")
  expect_equal(ceaUk$cost_provenance$currency, "GBP")
  expect_gt(sum(ceaUk$patient_costs$total_paid), 5000)

  # 4. Blocked CDM stops cleanly (or returns readiness when stopOnBlocked = FALSE)
  badCdm <- list(person = tibble::tibble(person_id = 1L))
  expect_error(runHospitalHeor(badCdm), "Health Economic Readiness gate")
  diagOnly <- runHospitalHeor(badCdm, stopOnBlocked = FALSE)
  expect_s3_class(diagOnly, "omopheor_readiness")
  expect_false(HealthEconomicReadiness::isHeReady(diagOnly))
})
