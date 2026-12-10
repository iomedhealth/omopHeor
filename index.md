# omopHeor HEOR & HCRU on OMOP

[![R-CMD-check](https://github.com/iomedhealth/omopHeor/actions/workflows/R-CMD-check.yaml/badge.svg)](https://github.com/iomedhealth/omopHeor/actions/workflows/R-CMD-check.yaml)
[![pkgdown](https://github.com/iomedhealth/omopHeor/actions/workflows/pkgdown.yaml/badge.svg)](https://iomedhealth.github.io/omopHeor/)
[![Version](https://img.shields.io/badge/version-0.8.0-blue.svg)](https://github.com/iomedhealth/omopHeor/releases)
[![License:
MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

**omopHeor** is an R-based analytical ecosystem developed by
[IOMED](https://www.iomed.health/) and the [Health Economics and
Outcomes Research (HEOR) Team at NDORMS, University of
Oxford](https://github.com/HEOR-NDORMS) for Real-World Evidence (RWE)
and Health Economics and Outcomes Research (HEOR). It streamlines the
end-to-end process of Health Economic Data Readiness, Healthcare
Resource Utilization (HCRU) analysis, casemix & direct medical costing,
and Cost-Effectiveness Analysis (CEA) directly on observational
healthcare data structured in the **OMOP Common Data Model (CDM)**.

## Key Features

- **OMOP CDM Native**: Connects directly to OMOP CDM databases via
  `CDMConnector` and `omopgenerics`.
- **Modular Monorepo Architecture**: Decouples HE feasibility
  diagnostics (`HealthEconomicReadiness`), lightweight HCRU extraction
  (`CohortUtilisation`), direct & casemix costing (`CohortCosts`), and
  HEOR modeling (`CohortEconomics`) under a unified metapackage
  (`omopHeor`).
- **Automated Hospital Readiness & Casemix Fallback**: Probes encounter
  grain (`visit_occurrence` vs `visit_detail`), specialty granularity
  (`OMOP-standard` vs `OMOP-source`), computes missing **MS-DRG** /
  **HRG4+** groups via
  [`opendrg`](https://github.com/iomedhealth/opendrg), and falls back to
  bundled **Spain (`es_sns`)**, **UK (`uk_nhs`)**, and **US (`us_cms`)**
  reference tariffs when `COST` is absent.
- **3-Layer Care Utilization Suite**: Episode constructors, in-database
  column enrichers, and standardized GT / Flextable reporting.
- **Direct Medical Cost Extraction**: Polymorphic OMOP `COST` table
  linkage across visits, drugs, and procedures with automated zero-fill
  or casemix-tariff fallback.
- **End-to-End Decision Science**: Propensity score adjustment
  (`Cyclops`), Markov state-transition models, and CEA visualizations
  (`BCEA`).
- **Instant Prototyping**: Includes
  [`mockOmopHeor()`](https://iomedhealth.github.io/omopHeor/reference/mockOmopHeor.md)
  and
  [`mockHospitalCdm()`](https://iomedhealth.github.io/omopHeor/reference/mockHospitalCdm.md)
  providing in-memory synthetic DuckDB OMOP CDM databases.

## Getting Started

### Prerequisites

- R (\>= 4.1.0)
- `pak` package manager (`install.packages("pak")`)

### Installation

``` r

# Install the complete omopHeor metapackage (recommended)
pak::pkg_install("iomedhealth/omopHeor")

# Or install individual standalone domain packages
pak::pkg_install("iomedhealth/omopHeor/packages/HealthEconomicReadiness")
pak::pkg_install("iomedhealth/omopHeor/packages/CohortUtilisation")
pak::pkg_install("iomedhealth/omopHeor/packages/CohortCosts")
pak::pkg_install("iomedhealth/omopHeor/packages/CohortEconomics")

# Optional: install opendrg for dynamic MS-DRG / NHS HRG4+ casemix grouping
pak::pkg_install("iomedhealth/opendrg")
```

### Quick Start 1: In-Database Cohort Utilization & Cost Enrichment

Enrich study cohorts in-database across configurable temporal windows
(e.g., baseline `[-365, -1]`, follow-up `[0, 365]`, or full follow-up
`[0, Inf]`) and produce publication tables:

``` r

library(omopHeor)
library(dplyr)

# 0. Connect to CDM (built-in synthetic mock database)
cdm <- mockOmopHeor()

# 1. Enrich cohort with visits, prescriptions, and direct costs in-database
cdm$study_enriched <- cdm$target_cohort |>
  addVisits(
    window = list(baseline = c(-365, -1), followup = c(0, 365)),
    settings = c("inpatient", "outpatient", "emergency"),
    stratifySpecialty = TRUE,
    readmissions = TRUE
  ) |>
  addPrescriptions(
    window = list(followup = c(0, 365)),
    daysSupply = TRUE,
    pdc = TRUE
  ) |>
  addCosts(
    window = list(followup = c(0, 365)),
    costField = "total_paid",
    name = "study_enriched"
  )

# 2. Summarise utilization and costs into standardised results
util_summary <- summariseUtilization(cdm$study_enriched)
cost_summary <- summariseCosts(cdm$study_enriched)

# 3. Format publication tables (GT, Flextable, or Tibble)
tableUtilization(util_summary)
tableCosts(cost_summary)
```

### Quick Start 2: 6-Stage HEOR Causal & Decision-Analytic Simulation

Run the complete causal inference, Markov state-transition modeling, and
economic simulation pipeline:

``` r

library(omopHeor)

# 0. Setup Connection
cdm <- mockOmopHeor()

# 1-6. Run the End-to-End Pipeline
study <- init(
  cdm = cdm,
  target_cohort = "target_cohort",
  comparator_cohort = "comparator_cohort",
  outcome_cohort = "outcome_cohort"
) |>
  summarise_baseline() |>
  extract_hcru() |>
  fit_ps() |>
  adjust_ps() |>
  compile_trajectories() |>
  simulate_economics(time_horizon = 10, n_samples = 100) |>
  run_cea()

# Decision-Analytic Visualizations & Summary
plot_ceac(study)
plot_plane(study)
table_summary(study)
```

### Quick Start 3: Adaptive Hospital HEOR (Readiness + Dynamic DRG/HRG + Tariff Fallback)

Run HEOR on any hospital OMOP CDM even when `cdm$cost` and pre-computed
DRGs are missing:

``` r

library(omopHeor)

# UK CPRD-HES or Spanish CIE-10-ES hospital CDM without a COST table
cdm_hosp <- mockHospitalCdm("uk_hes")

# 1. Diagnose HE readiness (grain, specialty granularity, grouper & cost route)
readiness <- assessHeReadiness(cdm_hosp)
tableHeReadiness(readiness)

# 2. Check readiness -> compute HRG4+/MS-DRG via opendrg -> apply reference tariffs -> run CEA
cea <- runHospitalHeor(cdm_hosp, timeHorizon = 10, nSamples = 500)
cea$cost_provenance$tier_summary
table_summary(cea)
```

### Outputs

![Cost-Effectiveness
Plane](reference/figures/ceplane.png)![Cost-Effectiveness Acceptability
Curve](reference/figures/ceac.png)

## Documentation & Guides

For in-depth architecture, tutorials, and technical specifications,
explore the documentation articles:

- **[The omopHeor Ecosystem & Modular
  Architecture](https://iomedhealth.github.io/omopHeor/articles/omopheor-ecosystem.html)**:
  Comprehensive breakdown of `CohortUtilisation`, `CohortCosts`,
  `CohortEconomics`, technology stack, and package design.
- **[Introduction to HEOR for OMOP
  Users](https://iomedhealth.github.io/omopHeor/articles/intro-to-heor.html)**:
  Conceptual guide translating OMOP CDM vocabulary to Health Economics
  (ICER, QALY, Markov health states).
- **[Cohort Utilization & Cost
  Enrichment](https://iomedhealth.github.io/omopHeor/articles/cohort-utilization.html)**:
  Step-by-step hands-on tutorial for the 3-layer in-database cohort
  enrichers.
- **[HCRU & Direct Cost Extraction
  Logic](https://iomedhealth.github.io/omopHeor/articles/hcru_logic.html)**:
  Deep dive into OMOP `COST` polymorphic linkage, schema checks, and
  zero-fill fallback rules.

## Authors

- **Gabriel Maeztu** — IOMED Medical Solutions S.L., Barcelona, Spain
  (`gabriel.maeztu@iomed.health`)
- **Gianluca Fabiano** — [Health Economics and Outcomes Research
  (HEOR)](https://github.com/HEOR-NDORMS), Nuffield Department of
  Orthopaedics, Rheumatology and Musculoskeletal Sciences (NDORMS),
  University of Oxford, Oxford, UK (`gianluca.fabiano@ndorms.ox.ac.uk`)
- **Rafael Pinedo-Villanueva** — [Health Economics and Outcomes Research
  (HEOR)](https://github.com/HEOR-NDORMS), Nuffield Department of
  Orthopaedics, Rheumatology and Musculoskeletal Sciences (NDORMS),
  University of Oxford, Oxford, UK (`rafael.pinedo@ndorms.ox.ac.uk`)
- **Oxford HEOR Team** — [Health Economics and Outcomes Research
  (HEOR-NDORMS)](https://github.com/HEOR-NDORMS), Nuffield Department of
  Orthopaedics, Rheumatology and Musculoskeletal Sciences (NDORMS),
  University of Oxford, Oxford, UK

## Contributing

We welcome contributions! Please review
[`.github/CONTRIBUTING.md`](https://iomedhealth.github.io/omopHeor/CONTRIBUTING.md)
and [`AGENTS.md`](https://iomedhealth.github.io/omopHeor/AGENTS.md) for
coding standards, styling conventions, and test procedures.

## License

This project is licensed under the MIT License - see the
[LICENSE](https://iomedhealth.github.io/omopHeor/LICENSE) file for
details.

Copyright © 2026 [IOMED Medical Solutions
S.L.](https://www.iomed.health/)
