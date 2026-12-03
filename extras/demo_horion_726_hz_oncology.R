#!/usr/bin/env Rscript
# ==============================================================================
# End-to-End Demo: GSK 726_HORION — Herpes Zoster (HZ) in Oncology Patients
# Adaptive Pipeline: HE Readiness -> Dynamic MS-DRG (opendrg) -> SNS Tariffs -> CEA
# ==============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(duckdb)
  library(dplyr)
  library(tibble)
  library(CDMConnector)
  library(omopgenerics)
  library(omopHeor)
})

srcDb <- "/Users/gabriel.maeztu/data_orders/726_HORION/data/raw/delivery3.2/omop_1951_1784651029.duckdb"
if (!file.exists(srcDb)) {
  stop("726_HORION delivery3.2 database not found at: ", srcDb)
}

# 1. Zero-footprint copy-on-write clone in temp dir (leaves 726_HORION 100% untouched)
tmpDir <- Sys.getenv("TMPDIR", tempdir())
if (dir.exists("/private/var/folders/ts/6w8z31dn05n1bb9wlc020djc0000gp/T/opencode")) {
  tmpDir <- "/private/var/folders/ts/6w8z31dn05n1bb9wlc020djc0000gp/T/opencode"
}
cloneDb <- file.path(tmpDir, sprintf("horion_726_demo_%d.duckdb", Sys.getpid()))
on.exit(unlink(c(cloneDb, paste0(cloneDb, ".wal")), force = TRUE), add = TRUE)

cat("=== [Step 0] Cloning 726_HORION DuckDB into isolated scratch workspace ===\n")
statusCp <- system2("cp", c("-c", shQuote(srcDb), shQuote(cloneDb)), stdout = FALSE, stderr = FALSE)
if (statusCp != 0L) {
  file.copy(srcDb, cloneDb, overwrite = TRUE)
}

con <- DBI::dbConnect(duckdb::duckdb(), dbdir = cloneDb)
on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)

cdm <- CDMConnector::cdmFromCon(
  con = con,
  cdmSchema = "cdm",
  writeSchema = "study_operations",
  cohortTables = c("onc_hz", "onc_hz_free", "hz_complications_cohort", "death_cohort"),
  cdmName = "HORION_726_Oncology_HZ",
  .softValidation = TRUE
)

cat("\n=== [Step 1] Cohort Counts in 726_HORION ===\n")
cat("ONC+HZ (Oncology patients developing Herpes Zoster):\n")
print(omopgenerics::cohortCount(cdm$onc_hz))
cat("ONC HZ-Free (Oncology patients without Herpes Zoster):\n")
print(omopgenerics::cohortCount(cdm$onc_hz_free))
cat("HZ Complications Cohort:\n")
print(omopgenerics::cohortCount(cdm$hz_complications_cohort))

# Construct a 1:4 pseudo-index matched comparator sample (ONC HZ-Free) anchored at
# the empirical time-from-cancer-to-HZ distribution (matching HORION SAP 9_1_pseudoevento.R)
set.seed(726)
hzDf <- cdm$onc_hz |> dplyr::collect()
cancerStartDf <- DBI::dbGetQuery(
  con,
  "SELECT subject_id, MIN(cohort_start_date) AS cancer_date FROM study_operations.overall_cohort GROUP BY subject_id"
)
hzWithLag <- hzDf |>
  dplyr::left_join(cancerStartDf, by = "subject_id") |>
  dplyr::mutate(
    lag_days = pmax(0L, as.integer(as.Date(.data$cohort_start_date) - as.Date(dplyr::coalesce(.data$cancer_date, .data$cohort_start_date))))
  )
empiricalLags <- hzWithLag$lag_days[!is.na(hzWithLag$lag_days)]

freePool <- cdm$onc_hz_free |>
  dplyr::collect() |>
  dplyr::mutate(
    sampled_lag = sample(empiricalLags, size = dplyr::n(), replace = TRUE),
    pseudo_hz_date = as.Date(.data$cohort_start_date) + .data$sampled_lag
  ) |>
  dplyr::filter(.data$pseudo_hz_date < as.Date(.data$cohort_end_date))

freeDf <- freePool |>
  dplyr::slice_sample(n = min(nrow(hzDf) * 4L, nrow(freePool))) |>
  dplyr::transmute(
    cohort_definition_id = 1L,
    subject_id = .data$subject_id,
    cohort_start_date = .data$pseudo_hz_date,
    cohort_end_date = as.Date(.data$cohort_end_date)
  )

compOutcomeDf <- dplyr::bind_rows(
  cdm$hz_complications_cohort |> dplyr::select("subject_id", "cohort_start_date", "cohort_end_date") |> dplyr::collect(),
  cdm$death_cohort |> dplyr::select("subject_id", "cohort_start_date", "cohort_end_date") |> dplyr::collect()
) |>
  dplyr::filter(.data$subject_id %in% c(hzDf$subject_id, freeDf$subject_id)) |>
  dplyr::arrange(.data$subject_id, .data$cohort_start_date) |>
  dplyr::group_by(.data$subject_id) |>
  dplyr::slice(1L) |>
  dplyr::ungroup() |>
  dplyr::mutate(
    cohort_definition_id = 1L,
    cohort_end_date = dplyr::coalesce(.data$cohort_end_date, .data$cohort_start_date)
  ) |>
  dplyr::select("cohort_definition_id", "subject_id", "cohort_start_date", "cohort_end_date")

cdm <- omopgenerics::insertTable(cdm, name = "demo_onc_hz", table = hzDf, overwrite = TRUE)
cdm$demo_onc_hz <- omopgenerics::newCohortTable(cdm$demo_onc_hz, .softValidation = TRUE)

cdm <- omopgenerics::insertTable(cdm, name = "demo_onc_hz_free", table = freeDf, overwrite = TRUE)
cdm$demo_onc_hz_free <- omopgenerics::newCohortTable(cdm$demo_onc_hz_free, .softValidation = TRUE)

cdm <- omopgenerics::insertTable(cdm, name = "demo_severe_outcome", table = compOutcomeDf, overwrite = TRUE)
cdm$demo_severe_outcome <- omopgenerics::newCohortTable(cdm$demo_severe_outcome, .softValidation = TRUE)

studyScope <- tibble::tibble(subject_id = unique(c(hzDf$subject_id, freeDf$subject_id)))

# ==============================================================================
# SCENARIO A: Raw Anonymized 726_HORION Delivery (SNOMED-only, 0 Cost rows)
# ==============================================================================
cat("\n==============================================================================\n")
cat(" SCENARIO A: Raw 726_HORION Delivery (As-Delivered Privacy-Stripped Schema)\n")
cat("==============================================================================\n")

readinessRaw <- assessHeReadiness(cdm, cohort = studyScope, jurisdiction = "es_sns")
print(readinessRaw)

cat("\n--- Enriching ONC+HZ vs ONC HZ-Free with HCRU & Unit-Tariff Fallback ---\n")
combinedArms <- dplyr::bind_rows(
  hzDf |> dplyr::mutate(cohort_definition_id = 1L),
  freeDf |> dplyr::mutate(cohort_definition_id = 2L)
)
cohortSetArms <- tibble::tibble(
  cohort_definition_id = c(1L, 2L),
  cohort_name = c("onc_hz", "onc_hz_free")
)
cdm <- omopgenerics::insertTable(cdm, name = "demo_both_arms", table = combinedArms, overwrite = TRUE)
cdm$demo_both_arms <- omopgenerics::newCohortTable(
  cdm$demo_both_arms,
  cohortSetRef = cohortSetArms,
  .softValidation = TRUE
)

enrichedUnit <- cdm$demo_both_arms |>
  addVisits(
    window = list(followup_1yr = c(0, 365)),
    specialties = list(
      oncology = 38004507L,
      dermatology = 38004452L,
      neurology = 38004458L,
      anesthesiology = 38004450L,
      ophthalmology = 38004463L
    ),
    grain = "visit_occurrence"
  ) |>
  addCosts(
    window = list(followup_1yr = c(0, 365)),
    fallback = TRUE,
    jurisdiction = "es_sns",
    readiness = readinessRaw
  ) |>
  dplyr::collect()

unitArmSummary <- enrichedUnit |>
  dplyr::mutate(arm = ifelse(.data$cohort_definition_id == 1L, "ONC+HZ (n=304)", "ONC HZ-Free (n=1216)")) |>
  dplyr::group_by(.data$arm) |>
  dplyr::summarise(
    n_patients = dplyr::n(),
    pct_hospitalized = round(100 * mean(.data$inpatient_admissions_followup_1yr > 0), 1),
    mean_admissions = round(mean(.data$inpatient_admissions_followup_1yr), 2),
    mean_los_days = round(mean(.data$inpatient_los_days_followup_1yr), 2),
    mean_ed_visits = round(mean(.data$emergency_visits_followup_1yr), 2),
    mean_oncology_visits = round(mean(.data$oncology_visits_followup_1yr), 2),
    mean_dermatology_visits = round(mean(.data$dermatology_visits_followup_1yr), 3),
    mean_neurology_visits = round(mean(.data$neurology_visits_followup_1yr), 3),
    mean_cost_1yr_eur = round(mean(.data$cost_total_followup_1yr, na.rm = TRUE), 2),
    .groups = "drop"
  )
cat("\n1-Year HCRU & Unit-Tariff Costs by Arm (EUR 2026):\n")
print(as.data.frame(unitArmSummary))

# ==============================================================================
# SCENARIO B: Vocabulary Crosswalk Restored -> Dynamic opendrg MS-DRG + Full CEA
# ==============================================================================
cat("\n==============================================================================\n")
cat(" SCENARIO B: SNOMED -> CIE-10-ES Crosswalk + Dynamic opendrg MS-DRG + Full CEA\n")
cat("==============================================================================\n")

# Clear Scenario A cost table so Gate 3 (opendrg_tariff) runs fresh!
DBI::dbExecute(con, "DELETE FROM cdm.cost")
if ("cost" %in% DBI::dbListTables(con)) {
  tryCatch(DBI::dbExecute(con, "DROP TABLE IF EXISTS study_operations.cost"), error = function(e) NULL)
}

# Attach standard OMOP SNOMED <-> ICD-10-CM / ICD-10-PCS crosswalk for HORION oncology & HZ concepts
snomedIcd10cmMap <- tibble::tribble(
  ~snomed_id, ~icd_id,   ~icd_code, ~icd_name,
  443396L,    900001L,   "C18.9",   "Malignant neoplasm of colon, unspecified",
  4112853L,   900002L,   "C50.919", "Malignant neoplasm of unspecified site of unspecified female breast",
  197508L,    900003L,   "C67.9",   "Malignant neoplasm of bladder, unspecified",
  4163261L,   900004L,   "C61",     "Malignant neoplasm of prostate",
  443388L,    900005L,   "C34.90",  "Malignant neoplasm of unspecified part of bronchus or lung",
  4038838L,   900006L,   "C85.90",  "Non-Hodgkin lymphoma, unspecified, unspecified site",
  437233L,    900007L,   "C90.00",  "Multiple myeloma not having achieved remission",
  138708L,    900008L,   "C92.00",  "Acute myeloblastic leukemia, not having achieved remission",
  4244501L,   900009L,   "D01.0",   "Carcinoma in situ of colon",
  317510L,    900010L,   "C95.90",  "Leukemia, unspecified not having achieved remission",
  81250L,     900011L,   "D05.90",  "Unspecified type of carcinoma in situ of unspecified breast",
  255507L,    900012L,   "D02.20",  "Carcinoma in situ of unspecified bronchus and lung",
  140057L,    900013L,   "C91.10",  "Chronic lymphocytic leukemia of B-cell type not having achieved remission",
  4038835L,   900014L,   "C81.90",  "Hodgkin lymphoma, unspecified, unspecified site",
  200970L,    900015L,   "D07.5",   "Carcinoma in situ of prostate",
  443943L,    900016L,   "B02.9",   "Zoster without complications",
  133154L,    900017L,   "C90.10",  "Plasma cell leukemia not having achieved remission",
  436336L,    900018L,   "B02.29",  "Other postherpetic nervous system involvement",
  4003188L,   900019L,   "C91.50",  "Adult T-cell lymphoma/leukemia (HTLV-1-associated)",
  4045976L,   900020L,   "B02.0",   "Zoster encephalitis",
  4265860L,   900021L,   "B02.33",  "Zoster keratitis",
  4071164L,   900022L,   "B02.29",  "Postherpetic neuralgia"
)

snomedPcsMap <- tibble::tribble(
  ~snomed_pr_id, ~pcs_id,  ~pcs_code, ~pcs_name,
  4273629L,      910001L,  "3E03305", "Introduction of Other Antineoplastic into Peripheral Vein, Percutaneous",
  45766298L,     910002L,  "3E03305", "Combined chemo-radiation antineoplastic infusion",
  4295112L,      910003L,  "3E0330M", "Introduction of Monoclonal Antibody into Peripheral Vein, Percutaneous",
  608175L,       910004L,  "XW033C7", "CAR-T cell immunotherapy infusion"
)

newConcepts <- dplyr::bind_rows(
  snomedIcd10cmMap |> dplyr::transmute(
    concept_id = .data$icd_id, concept_name = .data$icd_name,
    domain_id = "Condition", vocabulary_id = "ICD10CM",
    concept_class_id = "4-char billing code", standard_concept = NA_character_,
    concept_code = .data$icd_code,
    valid_start_date = as.Date("1970-01-01"), valid_end_date = as.Date("2099-12-31"),
    invalid_reason = NA_character_
  ),
  snomedPcsMap |> dplyr::transmute(
    concept_id = .data$pcs_id, concept_name = .data$pcs_name,
    domain_id = "Procedure", vocabulary_id = "ICD10PCS",
    concept_class_id = "ICD10PCS", standard_concept = "S",
    concept_code = .data$pcs_code,
    valid_start_date = as.Date("1970-01-01"), valid_end_date = as.Date("2099-12-31"),
    invalid_reason = NA_character_
  )
)

DBI::dbWriteTable(con, DBI::Id(schema = "cdm", table = "concept"), newConcepts, append = TRUE)

# Populate condition_source_concept_id & procedure_source_concept_id via SQL UPDATE in isolated clone
for (i in seq_len(nrow(snomedIcd10cmMap))) {
  DBI::dbExecute(con, sprintf(
    "UPDATE cdm.condition_occurrence SET condition_source_concept_id = %d WHERE condition_concept_id = %d",
    snomedIcd10cmMap$icd_id[i], snomedIcd10cmMap$snomed_id[i]
  ))
}
for (i in seq_len(nrow(snomedPcsMap))) {
  DBI::dbExecute(con, sprintf(
    "UPDATE cdm.procedure_occurrence SET procedure_source_concept_id = %d WHERE procedure_concept_id = %d",
    snomedPcsMap$pcs_id[i], snomedPcsMap$snomed_pr_id[i]
  ))
}

# Re-open CDM reference cleanly onto updated clone
cdmBridged <- CDMConnector::cdmFromCon(
  con = con,
  cdmSchema = "cdm",
  writeSchema = "study_operations",
  cohortTables = c("demo_onc_hz", "demo_onc_hz_free", "demo_severe_outcome", "demo_both_arms"),
  cdmName = "HORION_726_CIE10ES_Bridged",
  .softValidation = TRUE
)

readinessBridged <- assessHeReadiness(cdmBridged, cohort = studyScope, jurisdiction = "es_sns")
print(readinessBridged)

cat("\n--- Resolving Dynamic MS-DRGs via opendrg on 726_HORION Inpatient Stays ---\n")
cmStays <- resolveCasemix(
  cdm = cdmBridged,
  cohort = studyScope,
  jurisdiction = "es_sns",
  readiness = readinessBridged
)
cat(sprintf(
  "Total scoped inpatient stays: %d | Valid MS-DRG grouped: %d (%.1f%%)\n",
  nrow(cmStays), sum(cmStays$is_valid_group), 100 * mean(cmStays$is_valid_group)
))
cat("\nTop Assigned MS-DRGs in 726_HORION Study Population:\n")
topDrgs <- cmStays |>
  dplyr::filter(.data$is_valid_group) |>
  dplyr::left_join(
    getReferenceTariffs("es_sns", "casemix") |> dplyr::select("code_std", "unit_cost", "description"),
    by = "code_std"
  ) |>
  dplyr::count(.data$code_std, .data$severity, .data$unit_cost, .data$description, sort = TRUE) |>
  utils::head(10)
print(as.data.frame(topDrgs))

cat("\n--- Running Full 6-Stage Adaptive Hospital HEOR Pipeline (runHospitalHeor) ---\n")
# Compare ONC HZ-Free (prevented HZ = Target intervention) vs ONC+HZ (unprevented HZ = Comparator)
ceaHorion <- runHospitalHeor(
  cdm = cdmBridged,
  targetCohort = "demo_onc_hz_free",
  comparatorCohort = "demo_onc_hz",
  outcomeCohort = "demo_severe_outcome",
  jurisdiction = "es_sns",
  priceYear = 2026L,
  ungroupedPolicy = "impute_specialty_los",
  baselineWindow = c(-365, -1),
  followupWindow = c(0, 365),
  caliper = 0.25,
  timeHorizon = 5,
  nSamples = 200
)

cat("\n--- Cost Materialization Provenance (726_HORION) ---\n")
print(as.data.frame(ceaHorion$cost_provenance$tier_summary))

cat("\n--- Matched Health-State Cost Distributions (EUR 2026) ---\n")
print(ceaHorion$state_costs)

cat("\n--- Stage 6 Decision Analysis Summary (Preventing HZ in Oncology Patients) ---\n")
print(table_summary(ceaHorion))
