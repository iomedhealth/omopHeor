#!/usr/bin/env Rscript
# ==============================================================================
# OMOP-Native End-to-End Demo: 726_HORION (Herpes Zoster in Oncology Patients)
# Pure DARWIN EU / omopHeor Pipeline (Zero dplyr / SQL / collect() wrangling)
# ==============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(duckdb)
  library(CDMConnector)
  library(CohortConstructor)
  library(omopgenerics)
  library(omopHeor)
})

srcDb <- "/Users/gabriel.maeztu/data_orders/726_HORION/data/raw/delivery3.2/omop_1951_1784651029.duckdb"
if (!file.exists(srcDb)) {
  stop("726_HORION delivery3.2 database not found at: ", srcDb)
}

# Copy-on-write clone in temp workspace so source database remains 100% untouched
tmpDir <- "/private/var/folders/ts/6w8z31dn05n1bb9wlc020djc0000gp/T/opencode"
if (!dir.exists(tmpDir)) tmpDir <- tempdir()
cloneDb <- file.path(tmpDir, sprintf("horion_726_native_%d.duckdb", Sys.getpid()))
on.exit(unlink(c(cloneDb, paste0(cloneDb, ".wal")), force = TRUE), add = TRUE)
if (system2("cp", c("-c", shQuote(srcDb), shQuote(cloneDb)), stdout = FALSE, stderr = FALSE) != 0L) {
  file.copy(srcDb, cloneDb, overwrite = TRUE)
}

con <- DBI::dbConnect(duckdb::duckdb(), dbdir = cloneDb)
on.exit(DBI::dbDisconnect(con, shutdown = TRUE), add = TRUE)

# 1. Connect to OMOP CDM & existing HORION cohorts
cdm <- cdmFromCon(
  con = con,
  cdmSchema = "cdm",
  writeSchema = "study_operations",
  cohortTables = c("onc_hz", "onc_hz_free", "hz_complications_cohort", "death_cohort"),
  cdmName = "horion_726",
  .softValidation = TRUE
)

# 2. Build study arms & composite severe outcome natively in-database via CohortConstructor + omopgenerics
set.seed(726)
cdm$onc_hz_free_sample <- sampleCohorts(
  cohort = cdm$onc_hz_free,
  n = 1216L,
  name = "onc_hz_free_sample"
)

cdm <- bind(
  cdm$onc_hz,
  cdm$onc_hz_free_sample,
  name = "study_arms"
)

cdm <- bind(
  cdm$hz_complications_cohort,
  cdm$death_cohort,
  name = "severe_outcome_raw"
)
cdm$severe_outcome <- cdm$severe_outcome_raw |>
  unionCohorts(cohortName = "severe_hz_or_death", name = "severe_outcome") |>
  requireIsFirstEntry(name = "severe_outcome")

cat("=== [1] OMOP Cohort Counts ===\n")
print(cohortCount(cdm$study_arms))
print(settings(cdm$study_arms))

# 3. Gate 0: Assess HE Readiness directly on the OMOP cohort_table
cat("\n=== [2] Health Economic Readiness Assessment ===\n")
readiness <- assessHeReadiness(cdm$study_arms, jurisdiction = "es_sns")
print(readiness)

# 4. In-Database HCRU + Dynamic opendrg MS-DRG & Reference Tariff Enrichment
cat("\n=== [3] In-Database HCRU & Casemix Cost Enrichment ===\n")
cdm$study_enriched <- cdm$study_arms |>
  addVisits(
    window = list(followup = c(0, 365)),
    specialties = list(
      oncology = 38004507L,
      dermatology = 38004452L,
      neurology = 38004458L,
      anesthesiology = 38004450L,
      ophthalmology = 38004463L
    )
  ) |>
  addCosts(
    window = list(followup = c(0, 365)),
    fallback = TRUE,
    jurisdiction = "es_sns",
    readiness = readiness,
    ungroupedPolicy = "impute_specialty_los",
    name = "study_enriched"
  )

utilSummary <- summariseUtilization(cdm$study_enriched)
costSummary <- summariseCosts(cdm$study_enriched)

cat("\n--- Standardised Utilization Table (visOmopResults) ---\n")
print(tableUtilization(utilSummary, type = "tibble"))

cat("\n--- Standardised Direct Cost Table (visOmopResults, EUR 2026) ---\n")
print(tableCosts(costSummary, type = "tibble"))

# 5. End-to-End 6-Stage Hospital HEOR & Cost-Effectiveness Analysis
cat("\n=== [4] End-to-End 6-Stage Hospital HEOR & CEA ===\n")
cea <- runHospitalHeor(
  cdm = cdm,
  targetCohort = "onc_hz_free_sample",
  comparatorCohort = "onc_hz",
  outcomeCohort = "severe_outcome",
  jurisdiction = "es_sns",
  ungroupedPolicy = "impute_specialty_los",
  timeHorizon = 5,
  nSamples = 200
)

cat("\n--- Cost Materialization Provenance ---\n")
print(costProvenance(cea)$tier_summary)

cat("\n--- Matched Health-State Cost Distributions (EUR 2026) ---\n")
print(cea$state_costs)

cat("\n--- Stage 6 BCEA Decision Analysis Summary ---\n")
print(table_summary(cea))
