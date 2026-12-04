test_that("assessHeReadiness separates datasource setting scope from event-level completeness", {
  # Only 1 of 4 patients (25%) is hospitalized, yet that 1 inpatient stay is 100% complete!
  # Under event-level checks, inpatient coding & LOS checks MUST be Ready (100%), NOT Limited (25%)!
  ukCdm <- list(
    person = tibble::tibble(
      person_id = 1:4,
      gender_concept_id = c(8532L, 8532L, 8507L, 8532L),
      year_of_birth = c(1952L, 1948L, 1960L, 1955L)
    ),
    observation_period = tibble::tibble(
      person_id = 1:4,
      observation_period_start_date = as.Date(c("2010-01-01", "2010-01-01", "2010-01-01", "2020-05-01")),
      observation_period_end_date = as.Date(c("2025-12-31", "2025-12-31", "2025-12-31", "2020-01-01"))
    ),
    visit_occurrence = tibble::tibble(
      visit_occurrence_id = c(101L, 102L, 103L, 104L),
      person_id = c(1L, 2L, 3L, 4L),
      visit_concept_id = c(9201L, 581477L, 581477L, 9203L),
      visit_start_date = as.Date(c("2024-03-01", "2024-03-05", "2024-03-06", "2024-03-07")),
      visit_end_date = as.Date(c("2024-03-05", "2024-03-05", "2024-03-06", "2024-03-07")),
      provider_id = c(NA_integer_, NA_integer_, NA_integer_, NA_integer_),
      discharged_to_concept_id = c(8536L, NA_integer_, NA_integer_, NA_integer_)
    ),
    visit_detail = tibble::tibble(
      visit_detail_id = 1:8,
      visit_occurrence_id = c(101L, 101L, 102L, 102L, 102L, 103L, 103L, 104L),
      person_id = c(1L, 1L, 2L, 2L, 2L, 3L, 3L, 4L),
      visit_detail_concept_id = c(9201L, 9201L, 581477L, 581477L, 581477L, 581477L, 581477L, 9203L),
      visit_detail_start_date = as.Date("2024-03-01"),
      visit_detail_end_date = as.Date("2024-03-02"),
      provider_id = c(1L, 2L, 3L, 4L, 5L, 6L, 7L, 1L)
    ),
    provider = tibble::tibble(
      provider_id = 1:7,
      specialty_concept_id = c(38004465L, 38004465L, 38004446L, 38004446L, 38004446L, 38004446L, 38004446L),
      specialty_source_value = c("110_T&O", "110_Spinal", "GP_Partner", "GP_Salaried", "Practice_Nurse", "Pharmacist", "HCA")
    ),
    condition_occurrence = tibble::tibble(
      condition_occurrence_id = 1:2,
      person_id = c(1L, 1L),
      visit_occurrence_id = c(101L, 101L),
      condition_concept_id = c(1001L, 1002L),
      condition_source_concept_id = c(1001L, 1002L),
      condition_status_concept_id = c(32902L, 32908L),
      condition_type_concept_id = c(32817L, 32817L),
      condition_start_date = as.Date("2024-03-01")
    ),
    procedure_occurrence = tibble::tibble(
      procedure_occurrence_id = 1L,
      person_id = 1L,
      visit_occurrence_id = c(101L),
      procedure_concept_id = 2001L,
      procedure_source_concept_id = 2001L,
      procedure_date = as.Date("2024-03-01")
    ),
    concept = tibble::tibble(
      concept_id = c(1001L, 1002L, 2001L),
      vocabulary_id = c("ICD10", "ICD10", "OPCS4"),
      concept_code = c("M16.1", "I10", "W37.1")
    )
  )
  attr(ukCdm, "cdm_name") <- "cprd_hes_mock"

  res <- assessHeReadiness(ukCdm)
  expect_s3_class(res, "omopheor_readiness")
  expect_true(isHeReady(res))
  expect_equal(res$overall_status, "Ready")

  # Datasource scope records 25% inpatient prevalence descriptively without Red/Yellow grading
  inpScope <- res$setting_scope[res$setting_scope$care_setting == "Inpatient Hospitalisation", ]
  expect_equal(inpScope$scope_status, "Captured")
  expect_equal(inpScope$cohort_prevalence_pct, 25.0)

  # Meanwhile event-level inpatient checks evaluate the 1 recorded stay -> 100% Ready!
  losChk <- res$checks[res$checks$check_id == "inpatient_los_plausible", ]
  structChk <- res$checks[res$checks$check_id == "inpatient_structured_dx", ]
  expect_equal(losChk$coverage, 1.0)
  expect_equal(losChk$status, "Ready")
  expect_equal(structChk$coverage, 1.0)
  expect_equal(structChk$status, "Ready")

  rp <- routingPlan(res)
  expect_equal(rp$jurisdiction, "uk_nhs")
  expect_equal(rp$encounter_grain, "visit_detail")
  expect_equal(rp$inpatient_episodes, "visit_detail")
  expect_equal(rp$provider_path, "visit_detail")
  expect_equal(rp$specialty_mode, "omop_source")
  expect_equal(rp$grouper_system, "hrg4plus")
  expect_equal(rp$principal_strategy, "status")
  expect_equal(rp$cost_strategy, "opendrg_tariff")
  expect_equal(rp$bad_observation_periods, 1L)

  sr <- summariseHeReadiness(res)
  expect_s3_class(sr, "summarised_result")

  tblChecks <- tableHeReadiness(res, type = "tibble", section = "checks")
  tblScope <- tableHeReadiness(res, type = "tibble", section = "scope")
  expect_equal(nrow(tblChecks), 9L)
  expect_equal(nrow(tblScope), 6L)

  p <- plotHeReadiness(res)
  expect_s3_class(p, "ggplot")
})

test_that("assessHeReadiness flags unmapped visit_concept_id=0, unclosed LOS, NLP-only stays, and Not Applicable outpatient-only cohorts", {
  # Outpatient-only cohort (0 inpatient stays) -> inpatient checks are 'Not Applicable', NOT 'Limited'
  outOnlyCdm <- list(
    person = tibble::tibble(person_id = 1:2, gender_concept_id = 8507L, year_of_birth = 1970L),
    visit_occurrence = tibble::tibble(
      visit_occurrence_id = c(1L, 2L),
      person_id = c(1L, 2L),
      visit_concept_id = c(9202L, 0L), # 50% unmapped visit_concept_id = 0!
      visit_start_date = as.Date(c("2024-01-10", "2024-01-15")),
      visit_end_date = as.Date(c("2024-01-10", "2024-01-15"))
    )
  )
  resOut <- assessHeReadiness(outOnlyCdm)
  expect_equal(resOut$routing_plan$unmapped_visit_share, 0.5)
  mapChk <- resOut$checks[resOut$checks$check_id == "visit_concept_mapped", ]
  expect_equal(mapChk$coverage, 0.5)
  expect_equal(mapChk$status, "Review")

  inpChk <- resOut$checks[resOut$checks$check_id == "inpatient_los_plausible", ]
  expect_true(is.na(inpChk$coverage))
  expect_equal(inpChk$status, "Not Applicable")

  # Hospital CDM with unclosed 500-day stay and NLP-only (32858) diagnosis
  nlpHospCdm <- list(
    person = tibble::tibble(person_id = 1L, gender_concept_id = 8507L, year_of_birth = 1965L),
    visit_occurrence = tibble::tibble(
      visit_occurrence_id = 10L,
      person_id = 1L,
      visit_concept_id = 9201L,
      visit_start_date = as.Date("2022-01-01"),
      visit_end_date = as.Date("2023-06-01") # > 500 days unclosed stay!
    ),
    condition_occurrence = tibble::tibble(
      condition_occurrence_id = 1L,
      person_id = 1L,
      visit_occurrence_id = 10L,
      condition_concept_id = 443396L,
      condition_type_concept_id = 32858L, # NLP-only!
      condition_start_date = as.Date("2022-01-01")
    )
  )
  resNlp <- assessHeReadiness(nlpHospCdm)
  expect_equal(resNlp$routing_plan$outlier_los_stays, 1L)
  expect_equal(resNlp$routing_plan$nlp_only_inpatient_stays, 1L)
  expect_equal(resNlp$checks$coverage[resNlp$checks$check_id == "inpatient_dx_linked"], 1.0)
  expect_equal(resNlp$checks$coverage[resNlp$checks$check_id == "inpatient_structured_dx"], 0.0)
})

test_that("assessHeReadiness detects Spanish APR-GRD native casemix and blocked CDMs", {
  esAprCdm <- list(
    person = tibble::tibble(person_id = 1:2, gender_concept_id = 8507L, year_of_birth = 1965L),
    visit_occurrence = tibble::tibble(
      visit_occurrence_id = c(10L, 11L),
      person_id = c(1L, 2L),
      visit_concept_id = c(9201L, 9201L),
      visit_start_date = as.Date(c("2024-01-10", "2024-02-15")),
      visit_end_date = as.Date(c("2024-01-14", "2024-02-20"))
    ),
    cost = tibble::tibble(
      cost_id = 1:2,
      cost_event_id = c(10L, 11L),
      cost_domain_id = c("Visit", "Visit"),
      total_paid = c(0, 0),
      drg_source_value = c("APR-GRD:194-2", "APR-GRD:301-1")
    )
  )

  resApr <- assessHeReadiness(esAprCdm)
  expect_true(isHeReady(resApr))
  expect_equal(resApr$routing_plan$jurisdiction, "es_sns")
  expect_equal(resApr$routing_plan$cost_strategy, "native_drg_tariff")
  expect_equal(resApr$routing_plan$detected_drg_vocab, "APR-GRD")

  blockedCdm <- list(person = tibble::tibble(person_id = 1L))
  resBlocked <- assessHeReadiness(blockedCdm)
  expect_false(isHeReady(resBlocked))
  expect_equal(resBlocked$overall_status, "Blocked")
})
