# Create a Synthetic Hospital OMOP CDM Across International Casemix Archetypes

Generates an in-memory DuckDB OMOP CDM representing real-world hospital
data archetypes for testing and demonstrating HE readiness
([`assessHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/assessHeReadiness.html)),
casemix grouping
([`resolveCasemix()`](https://rdrr.io/pkg/CohortCosts/man/resolveCasemix.html)),
tariff fallback
([`prepareHospitalCosts()`](https://rdrr.io/pkg/CohortCosts/man/prepareHospitalCosts.html)),
and end-to-end HEOR
([`runHospitalHeor()`](https://rdrr.io/pkg/CohortEconomics/man/runHospitalHeor.html)).

## Usage

``` r
mockHospitalCdm(
  archetype = c("es_cie10", "uk_hes", "es_aprgrd", "us_claims", "unready")
)

mock_hospital_cdm(
  archetype = c("es_cie10", "uk_hes", "es_aprgrd", "us_claims", "unready")
)
```

## Arguments

- archetype:

  Hospital data archetype:

  - `"es_cie10"`: Spanish hospital with `ICD10CM` / `ICD10PCS`
    (CIE-10-ES) coding, no `cost` table, and no pre-computed DRGs.

  - `"uk_hes"`: UK CPRD-HES linked hospital with `ICD10` + `OPCS4`
    coding, `visit_detail` primary care grain, and no `cost` table.

  - `"es_aprgrd"`: Spanish hospital with `APR-GRD` codes in `cost` and
    zero financials.

  - `"us_claims"`: US hospital with populated direct medical `cost`
    financials.

  - `"unready"`: Incomplete CDM lacking `visit_occurrence` (fails HE
    readiness gate).

## Value

A `cdm_reference` object (or minimal list when `archetype = "unready"`).
