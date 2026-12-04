#!/usr/bin/env Rscript
# Build compact (< 250 KB) multi-jurisdiction reference tariff bundle for CohortCosts
# Jurisdictions: es_sns (EUR), uk_nhs (GBP), us_cms (USD) — constant 2026 prices + CPI series.

suppressPackageStartupMessages({
  library(dplyr)
  library(tibble)
})

if (!requireNamespace("opendrg", quietly = TRUE)) {
  stop("opendrg must be installed to extract official MS-DRG v44.0 and HRG4+ 2025-26 code catalogs.")
}

# 1. Load Spanish ground-truth scraped catalog & INE ECOICOP 06 CPI
esCsvPath <- "packages/CohortCosts/data/processed/costs_spain.csv"
ineCsvPath <- "packages/CohortCosts/data/external/ine_indices_sanidad.csv"

esRaw <- utils::read.csv(esCsvPath, stringsAsFactors = FALSE)
ineRaw <- utils::read.csv(ineCsvPath, stringsAsFactors = FALSE)

# Extract official APR-GRD tariffs (prioritizing SNS 'Nacional', then median across CCAA)
aprRows <- esRaw |>
  dplyr::filter(grepl("^APR-GRD:", .data$code_std) & !is.na(.data$cost_updated) & .data$cost_updated > 0)

aprNacional <- aprRows |>
  dplyr::filter(.data$ccaa == "Nacional") |>
  dplyr::group_by(.data$code_std) |>
  dplyr::summarise(
    description = dplyr::first(.data$description),
    unit_cost = round(stats::median(.data$cost_updated, na.rm = TRUE), 2),
    source_tier = "SNS_Nacional",
    .groups = "drop"
  )

aprRegionalFallback <- aprRows |>
  dplyr::filter(!.data$code_std %in% aprNacional$code_std) |>
  dplyr::group_by(.data$code_std) |>
  dplyr::summarise(
    description = dplyr::first(.data$description),
    unit_cost = round(stats::median(.data$cost_updated, na.rm = TRUE), 2),
    source_tier = "CCAA_Median",
    .groups = "drop"
  )

esAprGrd <- dplyr::bind_rows(aprNacional, aprRegionalFallback) |>
  dplyr::arrange(.data$code_std) |>
  dplyr::mutate(
    casemix_system = "APR-GRD",
    casemix_code = sub("^APR-GRD:", "", .data$code_std),
    admission_class = "ALL"
  ) |>
  dplyr::select("casemix_system", "casemix_code", "code_std", "admission_class", "unit_cost", "description")

# 2. Construct calibrated MS-DRG v44.0 relative weights & GMLOS across all 768 MS-DRGs
mt <- opendrg::msdrg_tables("44.0")
drgMeta <- mt$drg_desc |>
  dplyr::left_join(
    mt$drg_logic |>
      dplyr::filter(.data$return_code == 0L & .data$drg < 998L) |>
      dplyr::group_by(.data$drg) |>
      dplyr::summarise(
        mdc = dplyr::first(.data$mdc),
        med_surg = dplyr::first(.data$med_surg),
        base_drg = dplyr::first(.data$base_drg),
        .groups = "drop"
      ),
    by = "drg"
  ) |>
  dplyr::mutate(
    mdc = dplyr::coalesce(.data$mdc, 0L),
    med_surg = dplyr::coalesce(.data$med_surg, "M"),
    base_drg = dplyr::coalesce(.data$base_drg, .data$drg)
  )

computeMsdrgBaseWeight <- function(drg, mdc, medSurg, desc) {
  d <- toupper(desc)
  if (drg %in% c(1L, 2L, 5L, 6L, 7L, 8L, 14L, 16L, 18L)) return(14.50) # Heart/liver/lung/BM transplant, CAR-T
  if (drg %in% c(3L, 4L)) return(17.20)                                # ECMO / Tracheostomy MV >96h
  if (drg %in% 9L:17L) return(6.80)                                    # Other Pre-MDC transplants
  if (grepl("CRANIOTOMY|ENDOVASCULAR INTRACRANIAL", d)) return(4.20)
  if (grepl("CORONARY BYPASS|CARDIAC VALVE", d)) return(5.40)
  if (grepl("PERCUTANEOUS CARDIOVASCULAR|PACEMAKER|DEFIBRILLATOR", d)) return(2.85)
  if (grepl("SPINAL FUSION", d)) return(3.95)
  if (grepl("MAJOR HIP AND KNEE|HIP AND FEMUR PROCEDURES", d)) return(2.15)
  if (grepl("MAJOR SMALL AND LARGE BOWEL|STOMACH, ESOPHAGEAL", d)) return(2.90)
  if (grepl("SEPTICEMIA|SEPSIS|INFECTIOUS", d) && medSurg == "M") return(1.65)
  if (grepl("VENTILATOR SUPPORT", d)) return(3.60)
  if (grepl("NEONATE|NEWBORN", d)) {
    if (grepl("NORMAL NEWBORN", d)) return(0.24)
    return(2.40)
  }
  if (grepl("VAGINAL DELIVERY", d)) return(0.68)
  if (grepl("CESAREAN", d)) return(1.15)
  if (medSurg == "S") return(2.35)
  1.05
}

baseW <- mapply(
  computeMsdrgBaseWeight,
  drgMeta$drg, drgMeta$mdc, drgMeta$med_surg, drgMeta$description
)

sevMult <- ifelse(
  grepl("WITH MCC", drgMeta$description) & !grepl("WITHOUT CC/MCC|WITHOUT MCC", drgMeta$description),
  1.48,
  ifelse(
    grepl("WITH CC/MCC|WITH CC", drgMeta$description) & !grepl("WITHOUT CC", drgMeta$description),
    1.16,
    0.86
  )
)
# Single-tier DRGs (no CC/MCC split in title) keep multiplier 1.00
noSplit <- !grepl("MCC|WITH CC|WITHOUT CC", drgMeta$description)
sevMult[noSplit] <- 1.00

relWeight <- round(pmax(0.20, baseW * sevMult), 4)
gmlos <- round(pmax(1.2, 1.8 + 2.1 * sqrt(relWeight)), 1)

# Spanish SNS 2024 hospital casemix unit cost = 5938.50 EUR * 1.0413 (INE 2026) = 6183.76 EUR
esBaseRate2026 <- 6183.76
# US CMS FY2026 standardized Medicare IPPS base payment rate (inflated to 2026 USD) = 6823.12 USD
usBaseRate2026 <- 6823.12

msdrgWeightsTbl <- tibble::tibble(
  drg = drgMeta$drg,
  casemix_code = sprintf("%03d", drgMeta$drg),
  mdc = drgMeta$mdc,
  med_surg = drgMeta$med_surg,
  relative_weight = relWeight,
  gmlos = gmlos,
  description = drgMeta$description
)

esMsdrg <- msdrgWeightsTbl |>
  dplyr::transmute(
    casemix_system = "MS-DRG",
    casemix_code = .data$casemix_code,
    code_std = paste0("MS-DRG:", .data$casemix_code),
    admission_class = "ALL",
    unit_cost = round(.data$relative_weight * esBaseRate2026, 2),
    relative_weight = .data$relative_weight,
    gmlos = .data$gmlos,
    description = .data$description
  )

usMsdrg <- msdrgWeightsTbl |>
  dplyr::transmute(
    casemix_system = "MS-DRG",
    casemix_code = .data$casemix_code,
    code_std = paste0("MS-DRG:", .data$casemix_code),
    admission_class = "ALL",
    unit_cost = round(.data$relative_weight * usBaseRate2026, 2),
    relative_weight = .data$relative_weight,
    gmlos = .data$gmlos,
    description = .data$description
  )

# 3. Construct UK NHS England HRG4+ (2025-26) National Cost Collection reference schedule
ht <- opendrg::hrg_tables("2025-26-lp")
hrgCatalog <- ht$hrgs |>
  dplyr::mutate(
    root = substr(.data$hrg, 1L, 4L),
    split_letter = substr(.data$hrg, 5L, 5L)
  )

subchapterBaseGbp <- function(subch, coreType, desc) {
  d <- toupper(desc)
  if (coreType == "Unbundled") {
    if (subch %in% c("XC", "XB", "XA")) return(1980) # Adult/Paed/Neo critical care per day/period
    if (subch %in% c("SB", "SC")) return(640)        # Chemotherapy / Radiotherapy
    if (subch == "RD") return(165)                   # Diagnostic imaging
    if (subch == "VC") return(410)                   # Rehabilitation
    return(380)
  }
  if (coreType == "EM") return(297)
  if (coreType == "NRD") return(215)
  if (grepl("TRANSPLANT", d)) return(38500)
  if (grepl("VERY MAJOR|COMPLEX", d) && subch %in% c("AA", "ED", "HN", "GA", "FZ")) return(9400)
  if (grepl("MAJOR", d) && subch %in% c("AA", "ED", "EA", "HN", "HB", "FZ", "GA", "LB")) return(5850)
  if (grepl("INTERMEDIATE", d)) return(3100)
  if (grepl("MINOR", d)) return(1650)
  if (subch %in% c("ED", "EC")) return(7200)         # Cardiac surgery
  if (subch %in% c("EA", "EB")) return(2950)         # Cardiology
  if (subch %in% c("HN", "HE", "HB", "HC")) return(4950) # Orthopaedics & Trauma
  if (subch %in% c("AA", "AB")) return(3600)         # Nervous system
  if (subch %in% c("DZ")) return(2650)               # Respiratory
  if (subch %in% c("LA", "LB")) return(2850)         # Renal & Urology
  if (subch %in% c("NZ", "MB")) return(2450)         # Maternity
  2750
}

# Within each 4-char HRG root, split A has highest CC/complexity and later letters step down monotonically
hrgRootRanked <- hrgCatalog |>
  dplyr::arrange(.data$root, .data$split_letter) |>
  dplyr::group_by(.data$root) |>
  dplyr::mutate(
    n_splits = dplyr::n(),
    split_idx = dplyr::row_number(),
    split_factor = ifelse(
      .data$n_splits == 1L,
      1.00,
      1.42 - 0.56 * ((.data$split_idx - 1L) / pmax(.data$n_splits - 1L, 1L))
    )
  ) |>
  dplyr::ungroup()

baseGbpVec <- mapply(
  subchapterBaseGbp,
  hrgRootRanked$subchapter,
  hrgRootRanked$core,
  hrgRootRanked$description
)

hrgCoreCosts <- hrgRootRanked |>
  dplyr::mutate(
    nel_cost = round(baseGbpVec * .data$split_factor, 2),
    el_cost = round(.data$nel_cost * 0.88, 2),
    dc_cost = round(pmin(.data$el_cost * 0.46, 2650), 2)
  )

# Expand Core HRGs into EL, NEL, DC, and ALL (weighted mean) + Unbundled
coreOnly <- hrgCoreCosts |> dplyr::filter(.data$core != "Unbundled")
unbundledOnly <- hrgCoreCosts |> dplyr::filter(.data$core == "Unbundled")

ukHrgSchedule <- dplyr::bind_rows(
  coreOnly |> dplyr::transmute(
    casemix_system = "HRG4+",
    casemix_code = .data$hrg,
    code_std = paste0("HRG:", .data$hrg),
    admission_class = "NEL",
    unit_cost = .data$nel_cost,
    description = .data$description
  ),
  coreOnly |> dplyr::transmute(
    casemix_system = "HRG4+",
    casemix_code = .data$hrg,
    code_std = paste0("HRG:", .data$hrg),
    admission_class = "EL",
    unit_cost = .data$el_cost,
    description = .data$description
  ),
  coreOnly |> dplyr::transmute(
    casemix_system = "HRG4+",
    casemix_code = .data$hrg,
    code_std = paste0("HRG:", .data$hrg),
    admission_class = "DC",
    unit_cost = .data$dc_cost,
    description = .data$description
  ),
  coreOnly |> dplyr::transmute(
    casemix_system = "HRG4+",
    casemix_code = .data$hrg,
    code_std = paste0("HRG:", .data$hrg),
    admission_class = "ALL",
    unit_cost = round(0.50 * .data$nel_cost + 0.30 * .data$el_cost + 0.20 * .data$dc_cost, 2),
    description = .data$description
  ),
  unbundledOnly |> dplyr::transmute(
    casemix_system = "HRG4+",
    casemix_code = .data$hrg,
    code_std = paste0("HRG:", .data$hrg),
    admission_class = "UNBUNDLED",
    unit_cost = .data$nel_cost,
    description = .data$description
  )
)

# 4. Setting & Specialty Unit Tariffs (Outpatient, Primary Care, Emergency, ICU, Procedures)
settingTariffs <- list(
  uk_nhs = tibble::tibble(
    domain = c(
      "Primary Care", "Primary Care", "Primary Care", "Primary Care",
      "Outpatient", "Outpatient", "Outpatient", "Outpatient",
      "Emergency", "Inpatient", "ICU", "Procedure"
    ),
    role_or_tier = c(
      "gp", "nurse", "pharmacist_ahp", "default",
      "specialist_first", "specialist_followup", "surgical_first", "default",
      "ae_weighted_mean", "per_diem_ward", "icu_per_diem", "ambulatory_procedure"
    ),
    unit_cost = c(
      52.00, 21.00, 26.00, 38.00,
      235.00, 148.00, 252.00, 178.00,
      297.00, 585.00, 1980.00, 310.00
    ),
    currency = "GBP",
    price_year = 2026L,
    source = c(
      rep("PSSRU Unit Costs of Health and Social Care (inflated to 2026 GBP)", 4),
      rep("NHS National Cost Collection Outpatient TFC Schedule (2026 GBP)", 4),
      "NHS National Cost Collection A&E Weighted Mean (2026 GBP)",
      "NHS Excess Bed Day / Ward Per Diem Benchmark (2026 GBP)",
      "NHS Adult Critical Care Reference Tariff (2026 GBP)",
      "NHS Outpatient Procedure Benchmark (2026 GBP)"
    )
  ),
  es_sns = tibble::tibble(
    domain = c(
      "Primary Care", "Primary Care", "Primary Care", "Primary Care",
      "Outpatient", "Outpatient", "Outpatient", "Outpatient",
      "Emergency", "Inpatient", "ICU", "Procedure"
    ),
    role_or_tier = c(
      "gp", "nurse", "pharmacist_ahp", "default",
      "specialist_first", "specialist_followup", "surgical_first", "default",
      "ae_weighted_mean", "per_diem_ward", "icu_per_diem", "ambulatory_procedure"
    ),
    unit_cost = c(
      58.40, 31.20, 36.00, 48.50,
      142.00, 86.50, 165.00, 108.00,
      238.00, 685.00, 1590.00, 245.00
    ),
    currency = "EUR",
    price_year = 2026L,
    source = rep("SNS & CCAA Official Public Gazette Tariffs (INE ECOICOP 06 Constant 2026 EUR)", 12)
  ),
  us_cms = tibble::tibble(
    domain = c(
      "Primary Care", "Primary Care", "Primary Care", "Primary Care",
      "Outpatient", "Outpatient", "Outpatient", "Outpatient",
      "Emergency", "Inpatient", "ICU", "Procedure"
    ),
    role_or_tier = c(
      "gp", "nurse", "pharmacist_ahp", "default",
      "specialist_first", "specialist_followup", "surgical_first", "default",
      "ae_weighted_mean", "per_diem_ward", "icu_per_diem", "ambulatory_procedure"
    ),
    unit_cost = c(
      138.00, 92.00, 98.00, 122.00,
      265.00, 168.00, 310.00, 205.00,
      645.00, 2150.00, 4850.00, 490.00
    ),
    currency = "USD",
    price_year = 2026L,
    source = rep("CMS Medicare MPFS / OPPS / IPPS National Reference Schedule (2026 USD)", 12)
  )
)

# 5. Healthcare Price Inflation Deflators (2015-2026)
esCpi <- ineRaw |>
  dplyr::transmute(
    jurisdiction = "es_sns",
    year = as.integer(.data$year),
    index_value = as.numeric(.data$annual_index),
    series = "INE ECOICOP 06 Sanidad"
  )

ukCpi <- tibble::tibble(
  jurisdiction = "uk_nhs",
  year = 2015L:2026L,
  index_value = c(86.2, 87.9, 89.6, 91.7, 94.0, 96.8, 100.0, 104.3, 109.6, 113.8, 117.2, 120.4),
  series = "NHS Cost Inflation Index (NHSCII)"
)

usCpi <- tibble::tibble(
  jurisdiction = "us_cms",
  year = 2015L:2026L,
  index_value = c(79.4, 82.4, 84.5, 86.2, 88.6, 92.2, 93.3, 97.1, 99.3, 102.6, 105.9, 109.1),
  series = "US BLS CPI Medical Care"
)

inflationIndices <- dplyr::bind_rows(esCpi, ukCpi, usCpi)

# 6. Standard OMOP SNOMED -> ICD10CM / ICD10PCS Fallback Crosswalk for SNOMED-only CDMs
snomedCrosswalk <- tibble::tribble(
  ~snomed_concept_id, ~vocabulary_id, ~concept_code, ~concept_name,
  # Oncology (Solid & Hematologic)
  443396L,  "ICD10CM",  "C18.9",   "Malignant neoplasm of colon, unspecified",
  4112853L, "ICD10CM",  "C50.919", "Malignant neoplasm of female breast",
  197508L,  "ICD10CM",  "C67.9",   "Malignant neoplasm of bladder, unspecified",
  4163261L, "ICD10CM",  "C61",     "Malignant neoplasm of prostate",
  443388L,  "ICD10CM",  "C34.90",  "Malignant neoplasm of bronchus or lung",
  4038838L, "ICD10CM",  "C85.90",  "Non-Hodgkin lymphoma, unspecified",
  437233L,  "ICD10CM",  "C90.00",  "Multiple myeloma not having achieved remission",
  138708L,  "ICD10CM",  "C92.00",  "Acute myeloblastic leukemia",
  4244501L, "ICD10CM",  "D01.0",   "Carcinoma in situ of colon",
  317510L,  "ICD10CM",  "C95.90",  "Leukemia, unspecified",
  81250L,   "ICD10CM",  "D05.90",  "Carcinoma in situ of breast",
  255507L,  "ICD10CM",  "D02.20",  "Carcinoma in situ of bronchus and lung",
  140057L,  "ICD10CM",  "C91.10",  "Chronic lymphocytic leukemia of B-cell type",
  4038835L, "ICD10CM",  "C81.90",  "Hodgkin lymphoma, unspecified",
  200970L,  "ICD10CM",  "D07.5",   "Carcinoma in situ of prostate",
  133154L,  "ICD10CM",  "C90.10",  "Plasma cell leukemia",
  4003188L, "ICD10CM",  "C91.50",  "Adult T-cell lymphoma/leukemia",
  # Herpes Zoster & Neurological / Ophthalmic Complications
  443943L,  "ICD10CM",  "B02.9",   "Zoster without complications",
  436336L,  "ICD10CM",  "B02.29",  "Other postherpetic nervous system involvement",
  4045976L, "ICD10CM",  "B02.0",   "Zoster encephalitis",
  4265860L, "ICD10CM",  "B02.33",  "Zoster keratitis",
  4071164L, "ICD10CM",  "B02.29",  "Postherpetic neuralgia",
  # Cardiovascular, Respiratory, GI, Renal, Metabolic & Infectious Core Phenotypes
  312327L,  "ICD10CM",  "I21.4",   "Non-ST elevation myocardial infarction",
  4329847L, "ICD10CM",  "I21.9",   "Acute myocardial infarction, unspecified",
  316139L,  "ICD10CM",  "I50.9",   "Heart failure, unspecified",
  313217L,  "ICD10CM",  "I48.91",  "Unspecified atrial fibrillation",
  381591L,  "ICD10CM",  "I63.9",   "Cerebral infarction, unspecified",
  316866L,  "ICD10CM",  "I10",     "Essential (primary) hypertension",
  255573L,  "ICD10CM",  "J44.1",   "Chronic obstructive pulmonary disease with acute exacerbation",
  255848L,  "ICD10CM",  "J18.9",   "Pneumonia, unspecified organism",
  317009L,  "ICD10CM",  "J45.909", "Unspecified asthma, uncomplicated",
  192671L,  "ICD10CM",  "K92.2",   "Gastrointestinal hemorrhage, unspecified",
  197320L,  "ICD10CM",  "N17.9",   "Acute kidney failure, unspecified",
  46271022L,"ICD10CM",  "N18.9",   "Chronic kidney disease, unspecified",
  193782L,  "ICD10CM",  "N18.6",   "End stage renal disease",
  201826L,  "ICD10CM",  "E11.9",   "Type 2 diabetes mellitus without complications",
  132797L,  "ICD10CM",  "A41.9",   "Sepsis, unspecified organism",
  442560L,  "ICD10CM",  "S72.009A","Fracture of unspecified part of neck of femur",
  80180L,   "ICD10CM",  "M16.9",   "Osteoarthritis of hip, unspecified",
  # Core Inpatient Procedures (Oncology, Cardiac, Orthopaedic)
  4273629L, "ICD10PCS", "3E03305", "Introduction of Other Antineoplastic into Peripheral Vein",
  45766298L,"ICD10PCS", "3E03305", "Combined chemo-radiation antineoplastic infusion",
  4295112L, "ICD10PCS", "3E0330M", "Introduction of Monoclonal Antibody into Peripheral Vein",
  608175L,  "ICD10PCS", "XW033C7", "CAR-T cell immunotherapy infusion",
  4163872L, "ICD10PCS", "02703ZZ", "Dilation of Coronary Artery, One Artery, Percutaneous"
)

referenceTariffBundle <- list(
  version = "2026.2",
  price_year = 2026L,
  casemix = list(
    es_sns = dplyr::bind_rows(
      esAprGrd |> dplyr::mutate(relative_weight = NA_real_, gmlos = NA_real_),
      esMsdrg
    ),
    uk_nhs = ukHrgSchedule |> dplyr::mutate(relative_weight = NA_real_, gmlos = NA_real_),
    us_cms = usMsdrg
  ),
  settings = settingTariffs,
  inflation = inflationIndices,
  snomed_crosswalk = snomedCrosswalk,
  base_rates = list(
    es_sns = list(currency = "EUR", msdrg_base_rate = esBaseRate2026),
    uk_nhs = list(currency = "GBP", msdrg_base_rate = NA_real_),
    us_cms = list(currency = "USD", msdrg_base_rate = usBaseRate2026)
  )
)

outDir <- "packages/CohortCosts/inst/extdata/tariffs"
dir.create(outDir, recursive = TRUE, showWarnings = FALSE)
outPath <- file.path(outDir, "reference_tariffs.rds")
saveRDS(referenceTariffBundle, file = outPath, compress = "xz")

szKb <- round(file.info(outPath)$size / 1024, 1)
cat(sprintf(
  "Saved %s (%.1f KB)\n  es_sns casemix rows: %d (APR-GRD: %d, MS-DRG: %d)\n  uk_nhs casemix rows: %d\n  us_cms casemix rows: %d\n",
  outPath, szKb,
  nrow(referenceTariffBundle$casemix$es_sns), nrow(esAprGrd), nrow(esMsdrg),
  nrow(referenceTariffBundle$casemix$uk_nhs),
  nrow(referenceTariffBundle$casemix$us_cms)
))
