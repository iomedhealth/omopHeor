test_that("Bundled reference tariffs cover es_sns, uk_nhs, and us_cms with inflation", {
  esCm <- getReferenceTariffs("es_sns", "casemix")
  ukCm <- getReferenceTariffs("uk_nhs", "casemix")
  usCm <- getReferenceTariffs("us_cms", "casemix")

  expect_true(any(esCm$casemix_system == "APR-GRD"))
  expect_true(any(esCm$casemix_system == "MS-DRG"))
  expect_true(all(ukCm$casemix_system == "HRG4+"))
  expect_true(all(usCm$casemix_system == "MS-DRG"))

  # Monotonic severity escalation check: MS-DRG 250 (with MCC) > 251 (without MCC)
  c250 <- usCm$unit_cost[usCm$code_std == "MS-DRG:250"]
  c251 <- usCm$unit_cost[usCm$code_std == "MS-DRG:251"]
  expect_gt(c250, c251)

  # Monotonic HRG split escalation: HN12A > HN12F
  cHn12a <- ukCm$unit_cost[ukCm$code_std == "HRG:HN12A" & ukCm$admission_class == "EL"]
  cHn12f <- ukCm$unit_cost[ukCm$code_std == "HRG:HN12F" & ukCm$admission_class == "EL"]
  expect_gt(cHn12a, cHn12f)

  # Inflation check (2020 -> 2026 > 1.0)
  expect_gt(inflateCosts(100, fromYear = 2020, toYear = 2026, jurisdiction = "es_sns"), 100)
  expect_gt(inflateCosts(100, fromYear = 2020, toYear = 2026, jurisdiction = "uk_nhs"), 100)
  expect_gt(inflateCosts(100, fromYear = 2020, toYear = 2026, jurisdiction = "us_cms"), 100)

  # Code normalization
  expect_equal(normalizeCasemixCode(c("GRD 20-2", "251", "HN12F")), c("APR-GRD:020-2", "MS-DRG:251", "HRG:HN12F"))
})

test_that("prepareHospitalCosts resolves native APR-GRD codes when financials are zero", {
  con <- DBI::dbConnect(duckdb::duckdb(), ":memory:")
  withr::defer(DBI::dbDisconnect(con, shutdown = TRUE))

  DBI::dbWriteTable(con, "person", tibble::tibble(
    person_id = 1L, gender_concept_id = 8507L, year_of_birth = 1960L,
    race_concept_id = 0L, ethnicity_concept_id = 0L
  ))
  DBI::dbWriteTable(con, "observation_period", tibble::tibble(
    observation_period_id = 1L, person_id = 1L,
    observation_period_start_date = as.Date("2020-01-01"),
    observation_period_end_date = as.Date("2025-12-31"),
    period_type_concept_id = 0L
  ))
  DBI::dbWriteTable(con, "visit_occurrence", tibble::tibble(
    visit_occurrence_id = c(10L, 11L),
    person_id = c(1L, 1L),
    visit_concept_id = c(9201L, 9203L),
    visit_start_date = as.Date(c("2024-03-10", "2024-04-01")),
    visit_end_date = as.Date(c("2024-03-15", "2024-04-01")),
    visit_type_concept_id = 44818517L
  ))
  DBI::dbWriteTable(con, "cost", tibble::tibble(
    cost_id = 1L, cost_event_id = 10L, cost_domain_id = "Visit",
    cost_type_concept_id = 32814L, total_paid = 0.0,
    drg_source_value = "GRD 194-2"
  ))

  cdm <- CDMConnector::cdmFromCon(con, cdmSchema = "main", writeSchema = "main")
  target <- tibble::tibble(
    cohort_definition_id = 1L, subject_id = 1L,
    cohort_start_date = as.Date("2024-01-01"), cohort_end_date = as.Date("2024-12-31")
  )
  cdm <- omopgenerics::insertTable(cdm, name = "target_cohort", table = target)
  cdm$target_cohort <- omopgenerics::newCohortTable(cdm$target_cohort, .softValidation = TRUE)

  enriched <- cdm$target_cohort |>
    addCosts(window = list(followup = c(0, 365)), fallback = TRUE, jurisdiction = "es_sns") |>
    dplyr::collect()

  expect_gt(enriched$cost_inpatient_followup[1], 1000)
  expect_gt(enriched$cost_outpatient_followup[1], 100) # ED visit 11L
  prov <- costProvenance(cdm$cost)
  expect_true(is.null(prov) || is.list(prov))
})

test_that("prepareHospitalCosts computes dynamic MS-DRG and UK HRG4+ via opendrg when cost table is absent", {
  skip_if_not(length(find.package("opendrg", quiet = TRUE)) > 0L)

  # 1. Spanish / US hospital with ICD-10-CM + ICD-10-PCS and NO cost table -> MS-DRG 251
  conEs <- DBI::dbConnect(duckdb::duckdb(), ":memory:")
  withr::defer(DBI::dbDisconnect(conEs, shutdown = TRUE))

  DBI::dbWriteTable(conEs, "person", tibble::tibble(
    person_id = 1L, gender_concept_id = 8507L,
    year_of_birth = 1957L, month_of_birth = 3L, day_of_birth = 15L,
    race_concept_id = 0L, ethnicity_concept_id = 0L
  ))
  DBI::dbWriteTable(conEs, "observation_period", tibble::tibble(
    observation_period_id = 1L, person_id = 1L,
    observation_period_start_date = as.Date("2020-01-01"),
    observation_period_end_date = as.Date("2025-12-31"),
    period_type_concept_id = 0L
  ))
  DBI::dbWriteTable(conEs, "visit_occurrence", tibble::tibble(
    visit_occurrence_id = 101L, person_id = 1L, visit_concept_id = 9201L,
    visit_start_date = as.Date("2024-05-02"), visit_end_date = as.Date("2024-05-06"),
    visit_type_concept_id = 44818517L,
    discharged_to_concept_id = 8536L, discharged_to_source_value = "1"
  ))
  DBI::dbWriteTable(conEs, "condition_occurrence", tibble::tibble(
    condition_occurrence_id = 1:3, person_id = 1L, visit_occurrence_id = 101L,
    condition_concept_id = c(312327L, 201826L, 197320L),
    condition_source_concept_id = c(1001L, 1002L, 1003L),
    condition_status_concept_id = c(32902L, 32908L, 32908L),
    condition_type_concept_id = 32817L,
    condition_start_date = as.Date("2024-05-02")
  ))
  DBI::dbWriteTable(conEs, "procedure_occurrence", tibble::tibble(
    procedure_occurrence_id = 1L, person_id = 1L, visit_occurrence_id = 101L,
    procedure_concept_id = 2001L, procedure_source_concept_id = 0L,
    procedure_date = as.Date("2024-05-02"), procedure_type_concept_id = 38000275L
  ))
  DBI::dbWriteTable(conEs, "concept", tibble::tibble(
    concept_id = c(1001L, 1002L, 1003L, 2001L),
    concept_name = c("NSTEMI", "T2DM", "AKI", "PCI"),
    domain_id = c("Condition", "Condition", "Condition", "Procedure"),
    vocabulary_id = c("ICD10CM", "ICD10CM", "ICD10CM", "ICD10PCS"),
    concept_class_id = rep("Code", 4),
    standard_concept = c(NA, NA, NA, "S"),
    concept_code = c("I21.4", "E11.9", "N17.9", "02703ZZ"),
    valid_start_date = as.Date("1970-01-01"),
    valid_end_date = as.Date("2099-12-31"),
    invalid_reason = NA_character_
  ))

  cdmEs <- CDMConnector::cdmFromCon(conEs, cdmSchema = "main", writeSchema = "main")
  cdmEs <- prepareHospitalCosts(cdmEs, jurisdiction = "es_sns")
  cDfEs <- cdmEs$cost |> dplyr::collect()
  expect_equal(nrow(cDfEs), 1L) # Procedure 1L is inside inpatient stay 101L -> NOT double-counted!
  expect_equal(cDfEs$drg_source_value[1], "MS-DRG:251")
  expect_gt(cDfEs$total_paid[1], 10000)

  # 2. UK CPRD-HES hospital (ICD10 + OPCS4, visit_detail primary care deduplication, ungrouped exclusion)
  ukList <- list(
    person = tibble::tibble(
      person_id = c(1L, 2L),
      gender_concept_id = c(8532L, 8532L),
      year_of_birth = c(1952L, 1950L),
      month_of_birth = c(6L, 6L),
      day_of_birth = c(1L, 1L)
    ),
    provider = tibble::tibble(
      provider_id = c(1L, 2L, 3L),
      specialty_concept_id = c(38004465L, 38004446L, 38004446L),
      specialty_source_value = c("110", "GP_Partner", "Practice_Nurse")
    ),
    visit_occurrence = tibble::tibble(
      visit_occurrence_id = c(201L, 202L, 203L),
      person_id = c(1L, 1L, 2L),
      visit_concept_id = c(9201L, 581477L, 9201L),
      visit_start_date = as.Date(c("2024-04-10", "2024-04-20", "2024-04-12")),
      visit_end_date = as.Date(c("2024-04-14", "2024-04-20", "2024-04-15")),
      provider_id = c(1L, 2L, 1L),
      discharged_to_concept_id = c(8536L, NA_integer_, 8536L)
    ),
    visit_detail = tibble::tibble(
      visit_detail_id = 1:5,
      visit_occurrence_id = c(201L, 202L, 202L, 202L, 203L),
      person_id = c(1L, 1L, 1L, 1L, 2L),
      visit_detail_concept_id = c(9201L, 581477L, 581477L, 581477L, 9201L),
      visit_detail_start_date = as.Date(c("2024-04-10", "2024-04-20", "2024-04-20", "2024-04-20", "2024-04-12")),
      visit_detail_end_date = as.Date(c("2024-04-14", "2024-04-20", "2024-04-20", "2024-04-20", "2024-04-15")),
      provider_id = c(1L, 2L, 2L, 3L, 1L) # Two duplicate GP_Partner rows on same day + 1 Practice_Nurse row!
    ),
    condition_occurrence = tibble::tibble(
      condition_occurrence_id = 1:2,
      person_id = c(1L, 1L), # Person 2 has NO diagnosis -> fails HRG grouping (UZ01Z)!
      visit_occurrence_id = c(201L, 201L),
      condition_concept_id = c(101L, 102L),
      condition_source_concept_id = c(101L, 102L),
      condition_status_concept_id = c(32902L, 32908L),
      condition_type_concept_id = 32817L,
      condition_start_date = as.Date("2024-04-10")
    ),
    procedure_occurrence = tibble::tibble(
      procedure_occurrence_id = c(1L, 2L),
      person_id = c(1L, 1L),
      visit_occurrence_id = c(201L, 201L),
      procedure_concept_id = c(301L, 302L),
      procedure_source_concept_id = c(301L, 302L),
      procedure_date = as.Date("2024-04-10")
    ),
    concept = tibble::tibble(
      concept_id = c(101L, 102L, 301L, 302L),
      vocabulary_id = c("ICD10", "ICD10", "OPCS4", "OPCS4"),
      concept_code = c("M16.1", "I10", "W37.1", "Z84.3")
    )
  )

  ukPrepared <- prepareHospitalCosts(
    ukList,
    jurisdiction = "uk_nhs",
    specialtyMode = "omop_source",
    ungroupedPolicy = "exclude_from_cost"
  )
  provUk <- costProvenance(ukPrepared)
  expect_equal(provUk$jurisdiction, "uk_nhs")
  expect_equal(provUk$n_inpatient_grouped, 1L)
  expect_equal(provUk$n_inpatient_ungrouped, 1L)
  expect_equal(provUk$excluded_inpatient_subjects, 2L)

  ukCosts <- ukPrepared$cost
  inpRow <- ukCosts[ukCosts$cost_event_id == 201L, ]
  expect_equal(inpRow$drg_source_value, "HRG:HN12F")
  expect_gt(inpRow$total_paid, 3000)

  # Primary care VO 202L had 2 duplicate GP_Partner VD rows + 1 Practice_Nurse VD row -> 52 + 21 = 73 GBP!
  pcRow <- ukCosts[ukCosts$cost_event_id == 202L, ]
  expect_equal(pcRow$total_paid, 73)
})
