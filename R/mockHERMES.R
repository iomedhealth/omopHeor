#' Create a Mock OMOP CDM Reference for Testing and Demonstrations
#'
#' @param numberIndividuals Number of synthetic individuals to create. Default: 10.
#'
#' @return A `cdm_reference` object connected to an in-memory DuckDB database.
#' @export
#' @rdname mockOmopHeor
#' @aliases mockHERMES
#'
#' @examples
#' \donttest{
#' library(omopHeor)
#' cdm <- mockOmopHeor()
#' }
mockOmopHeor <- function(numberIndividuals = 10) {
  # ponytail: self-contained mock duckdb CDM reference for vignettes and examples
  con <- DBI::dbConnect(duckdb::duckdb(), ":memory:")

  person <- tibble::tibble(
    person_id = seq_len(numberIndividuals),
    gender_concept_id = rep(c(8507L, 8532L), length.out = numberIndividuals),
    year_of_birth = rep(1980L, numberIndividuals),
    month_of_birth = rep(1L, numberIndividuals),
    day_of_birth = rep(1L, numberIndividuals),
    race_concept_id = rep(0L, numberIndividuals),
    ethnicity_concept_id = rep(0L, numberIndividuals)
  )

  observation_period <- tibble::tibble(
    observation_period_id = seq_len(numberIndividuals),
    person_id = seq_len(numberIndividuals),
    observation_period_start_date = rep(as.Date("2000-01-01"), numberIndividuals),
    observation_period_end_date = rep(as.Date("2025-12-31"), numberIndividuals),
    period_type_concept_id = rep(0L, numberIndividuals)
  )

  provider <- tibble::tibble(
    provider_id = c(1L, 2L),
    specialty_concept_id = c(38004446L, 38004477L) # 38004446 = General Practice, 38004477 = Specialist
  )

  visit_occurrence <- tibble::tibble(
    visit_occurrence_id = c(1L, 2L, 3L, 4L, 5L, 6L, 7L, 8L),
    person_id = c(1L, 1L, 1L, 1L, 1L, 1L, 1L, 2L),
    visit_concept_id = c(
      9201L, # 1: Inpatient (followup)
      9201L, # 2: Inpatient readmission within 30d (followup)
      32037L, # 3: ICU (followup)
      9203L, # 4: Emergency (baseline)
      9202L, # 5: Outpatient GP (followup)
      9202L, # 6: Outpatient Specialist (followup)
      42898160L, # 7: SNF / Post-acute (followup)
      9201L # 8: Inpatient for person 2 (followup)
    ),
    visit_start_date = as.Date(c(
      "2010-02-01", "2010-02-20", "2010-02-02", "2009-10-01",
      "2010-03-01", "2010-04-01", "2010-05-01", "2010-03-10"
    )),
    visit_end_date = as.Date(c(
      "2010-02-05", "2010-02-23", "2010-02-04", "2009-10-01",
      "2010-03-01", "2010-04-01", "2010-05-10", "2010-03-15"
    )),
    visit_type_concept_id = rep(44818517L, 8),
    provider_id = c(1L, 1L, 1L, 1L, 1L, 2L, 1L, 1L)
  )

  drug_exposure <- tibble::tibble(
    drug_exposure_id = c(1L, 2L, 3L, 4L),
    person_id = c(1L, 1L, 2L, 1L),
    drug_concept_id = c(1124300L, 1118084L, 1124300L, 19078461L),
    drug_exposure_start_date = as.Date(c("2010-01-15", "2009-08-01", "2010-02-01", "2010-03-01")),
    drug_exposure_end_date = as.Date(c("2010-02-14", "2009-08-31", "2010-03-02", "2010-03-01")),
    drug_type_concept_id = rep(38000177L, 4),
    route_concept_id = c(4132161L, 4132161L, 4132161L, 4171047L), # 4171047 = Intravenous
    days_supply = c(30L, 30L, 30L, 1L),
    quantity = c(30, 30, 30, 1)
  )

  procedure_occurrence <- tibble::tibble(
    procedure_occurrence_id = c(1L, 2L),
    person_id = c(1L, 1L),
    procedure_concept_id = c(4163872L, 4163872L),
    procedure_date = as.Date(c("2010-02-01", "2009-11-15")),
    procedure_type_concept_id = rep(38000275L, 2)
  )

  measurement <- tibble::tibble(
    measurement_id = c(1L, 2L),
    person_id = c(1L, 1L),
    measurement_concept_id = c(3004410L, 3004410L),
    measurement_date = as.Date(c("2010-02-02", "2009-12-01")),
    measurement_type_concept_id = rep(44818702L, 2)
  )

  cost <- tibble::tibble(
    cost_id = c(1L, 2L, 3L, 4L, 5L, 6L, 7L),
    cost_event_id = c(1L, 2L, 3L, 1L, 1L, 1L, 1L),
    cost_domain_id = c("Condition", "Condition", "Condition", "Visit", "Drug", "Procedure", "Measurement"),
    cost_type_concept_id = rep(32814L, 7),
    total_paid = c(500.0, 550.0, 100.0, 2000.0, 80.0, 300.0, 50.0),
    total_charge = c(600.0, 650.0, 150.0, 3000.0, 100.0, 400.0, 70.0),
    amount_allowed = c(500.0, 550.0, 100.0, 2000.0, 80.0, 300.0, 50.0),
    paid_by_payer = c(400.0, 450.0, 80.0, 1800.0, 60.0, 250.0, 40.0),
    paid_by_patient = c(100.0, 100.0, 20.0, 200.0, 20.0, 50.0, 10.0)
  )

  condition_occurrence <- tibble::tibble(
    condition_occurrence_id = c(1L, 2L, 3L),
    person_id = c(1L, 1L, 1L),
    condition_concept_id = c(4285898L, 4266809L, 192671L),
    condition_start_date = as.Date(c("2010-01-01", "2010-06-01", "2010-12-01")),
    condition_end_date = as.Date(c("2010-01-10", "2010-06-10", "2010-12-10")),
    condition_type_concept_id = rep(0L, 3)
  )

  DBI::dbWriteTable(con, "person", person)
  DBI::dbWriteTable(con, "observation_period", observation_period)
  DBI::dbWriteTable(con, "provider", provider)
  DBI::dbWriteTable(con, "visit_occurrence", visit_occurrence)
  DBI::dbWriteTable(con, "drug_exposure", drug_exposure)
  DBI::dbWriteTable(con, "procedure_occurrence", procedure_occurrence)
  DBI::dbWriteTable(con, "measurement", measurement)
  DBI::dbWriteTable(con, "condition_occurrence", condition_occurrence)
  DBI::dbWriteTable(con, "cost", cost)

  cdm <- CDMConnector::cdmFromCon(con, cdmSchema = "main", writeSchema = "main")

  target <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = c(1L, 2L),
    cohort_start_date = as.Date(c("2010-01-01", "2010-01-01")),
    cohort_end_date = as.Date(c("2010-12-31", "2010-12-31"))
  )
  comparator <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = 3L,
    cohort_start_date = as.Date("2010-01-01"),
    cohort_end_date = as.Date("2010-12-31")
  )
  outcome <- tibble::tibble(
    cohort_definition_id = 1L,
    subject_id = 1L,
    cohort_start_date = as.Date("2010-06-01"),
    cohort_end_date = as.Date("2010-06-01")
  )

  cdm <- omopgenerics::insertTable(cdm, name = "target_cohort", table = target)
  cdm$target_cohort <- omopgenerics::newCohortTable(cdm$target_cohort, .softValidation = TRUE)
  cdm <- omopgenerics::insertTable(cdm, name = "comparator_cohort", table = comparator)
  cdm$comparator_cohort <- omopgenerics::newCohortTable(cdm$comparator_cohort, .softValidation = TRUE)
  cdm <- omopgenerics::insertTable(cdm, name = "outcome_cohort", table = outcome)
  cdm$outcome_cohort <- omopgenerics::newCohortTable(cdm$outcome_cohort, .softValidation = TRUE)

  cdm
}

#' @rdname mockOmopHeor
#' @export
mockHERMES <- function(numberIndividuals = 10) {
  mockOmopHeor(numberIndividuals = numberIndividuals)
}

#' Create a Synthetic Hospital OMOP CDM Across International Casemix Archetypes
#'
#' @description
#' Generates an in-memory DuckDB OMOP CDM representing real-world hospital data
#' archetypes for testing and demonstrating HE readiness (`assessHeReadiness()`),
#' casemix grouping (`resolveCasemix()`), tariff fallback (`prepareHospitalCosts()`),
#' and end-to-end HEOR (`runHospitalHeor()`).
#'
#' @param archetype Hospital data archetype:
#'   * `"es_cie10"`: Spanish hospital with `ICD10CM` / `ICD10PCS` (CIE-10-ES) coding,
#'     no `cost` table, and no pre-computed DRGs.
#'   * `"uk_hes"`: UK CPRD-HES linked hospital with `ICD10` + `OPCS4` coding,
#'     `visit_detail` primary care grain, and no `cost` table.
#'   * `"es_aprgrd"`: Spanish hospital with `APR-GRD` codes in `cost` and zero financials.
#'   * `"us_claims"`: US hospital with populated direct medical `cost` financials.
#'   * `"unready"`: Incomplete CDM lacking `visit_occurrence` (fails HE readiness gate).
#'
#' @return A `cdm_reference` object (or minimal list when `archetype = "unready"`).
#' @export
mockHospitalCdm <- function(
  archetype = c("es_cie10", "uk_hes", "es_aprgrd", "us_claims", "unready")
) {
  archetype <- match.arg(archetype)
  if (archetype == "unready") {
    out <- list(person = tibble::tibble(person_id = 1L, gender_concept_id = 8507L, year_of_birth = 1970L))
    attr(out, "cdm_name") <- "hospital_unready"
    return(out)
  }

  con <- DBI::dbConnect(duckdb::duckdb(), ":memory:")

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
    provider_id = c(1L, 2L, 3L, 4L),
    specialty_concept_id = c(38004451L, 38004465L, 38004446L, 38004446L),
    specialty_source_value = c("320_Cardiology", "110_Ortho", "GP_Partner", "Practice_Nurse")
  )
  visit_occurrence <- tibble::tibble(
    visit_occurrence_id = c(101L, 102L, 103L, 104L, 105L, 106L),
    person_id = c(1L, 2L, 3L, 4L, 5L, 6L),
    visit_concept_id = c(9201L, 9201L, 581477L, 9201L, 9203L, 581477L),
    visit_start_date = as.Date(c("2024-02-10", "2024-06-15", "2024-03-01", "2024-02-18", "2024-07-02", "2024-04-01")),
    visit_end_date = as.Date(c("2024-02-15", "2024-06-21", "2024-03-01", "2024-02-23", "2024-07-02", "2024-04-01")),
    visit_type_concept_id = rep(44818517L, 6),
    provider_id = c(1L, 2L, 3L, 1L, 1L, 4L),
    discharged_to_concept_id = c(8536L, 8536L, NA_integer_, 8536L, NA_integer_, NA_integer_)
  )

  DBI::dbWriteTable(con, "person", person)
  DBI::dbWriteTable(con, "observation_period", observation_period)
  DBI::dbWriteTable(con, "provider", provider)
  DBI::dbWriteTable(con, "visit_occurrence", visit_occurrence)

  if (archetype %in% c("es_cie10", "us_claims")) {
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
    if (archetype == "us_claims") {
      DBI::dbWriteTable(con, "cost", tibble::tibble(
        cost_id = 1:6,
        cost_event_id = c(101L, 102L, 103L, 104L, 105L, 106L),
        cost_domain_id = rep("Visit", 6),
        cost_type_concept_id = rep(32814L, 6),
        total_paid = c(18400, 9200, 140, 19100, 680, 95),
        total_charge = c(24000, 12000, 200, 25000, 900, 140)
      ))
    }
  } else if (archetype == "uk_hes") {
    DBI::dbWriteTable(con, "visit_detail", tibble::tibble(
      visit_detail_id = 1:10,
      visit_occurrence_id = c(101L, 102L, 103L, 103L, 103L, 104L, 105L, 106L, 106L, 106L),
      person_id = c(1L, 2L, 3L, 3L, 3L, 4L, 5L, 6L, 6L, 6L),
      visit_detail_concept_id = c(9201L, 9201L, 581477L, 581477L, 581477L, 9201L, 9203L, 581477L, 581477L, 581477L),
      visit_detail_start_date = as.Date(c(
        "2024-02-10", "2024-06-15", "2024-03-01", "2024-03-01", "2024-03-05",
        "2024-02-18", "2024-07-02", "2024-04-01", "2024-04-01", "2024-04-08"
      )),
      visit_detail_end_date = as.Date(c(
        "2024-02-15", "2024-06-21", "2024-03-01", "2024-03-01", "2024-03-05",
        "2024-02-23", "2024-07-02", "2024-04-01", "2024-04-01", "2024-04-08"
      )),
      visit_detail_type_concept_id = rep(44818517L, 10),
      provider_id = c(2L, 2L, 3L, 3L, 4L, 2L, 1L, 4L, 4L, 3L)
    ))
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
      cost_domain_id = rep("Visit", 3),
      cost_type_concept_id = rep(32814L, 3),
      total_paid = c(0.0, 0.0, 0.0),
      total_charge = c(0.0, 0.0, 0.0),
      drg_source_value = c("APR-GRD:194-2", "APR-GRD:194-3", "APR-GRD:301-2")
    ))
  }

  cdm <- CDMConnector::cdmFromCon(
    con,
    cdmSchema = "main",
    writeSchema = "main",
    cdmName = paste0("hospital_", archetype)
  )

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

#' @rdname mockHospitalCdm
#' @export
mock_hospital_cdm <- mockHospitalCdm
