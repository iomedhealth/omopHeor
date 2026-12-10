# Adaptive Hospital HEOR: Readiness, Casemix Grouping & Reference Tariffs

## Adaptive Hospital HEOR on Federated OMOP CDMs

Real-world hospital databases mapped to the **OMOP Common Data Model
(CDM)** across Europe and the United Kingdom rarely populate the
financial `COST` table or pre-computed Diagnosis Related Groups (DRGs).

By combining **`HealthEconomicReadiness`**, **`opendrg`**,
**`CohortCosts`**, and **`CohortEconomics`** under **`omopHeor`**, you
can point the pipeline at any hospital `cdm_reference` and
automatically:

1.  **Check Health Economic Readiness
    ([`assessHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/assessHeReadiness.html))**:
    Probe encounter grain (`visit_occurrence` vs `visit_detail`),
    provider specialty completeness and granularity (`OMOP-standard` vs
    `OMOP-source`), diagnosis/procedure vocabularies
    (`ICD10CM`/`ICD10PCS` vs `ICD10`/`OPCS4`), and native cost/DRG
    coverage.
2.  **Resolve Casemix Groups
    ([`resolveCasemix()`](https://rdrr.io/pkg/CohortCosts/man/resolveCasemix.html))**:
    Reuse native `APR-GRD` / `MS-DRG` / `HRG` codes when available, or
    compute **CMS MS-DRGs** (US & Spain CIE-10-ES) and **NHS England
    HRG4+** spells dynamically via `opendrg`.
3.  **Impute Multi-Country Reference Tariffs
    ([`prepareHospitalCosts()`](https://rdrr.io/pkg/CohortCosts/man/prepareHospitalCosts.html))**:
    Price inpatient stays, deduplicated primary care consultations,
    first/follow-up specialist attendances, and emergency visits using
    bundled schedules (`es_sns` EUR, `uk_nhs` GBP, `us_cms` USD).
4.  **Execute 6-Stage Cost-Effectiveness Analysis
    ([`runHospitalHeor()`](https://rdrr.io/pkg/CohortEconomics/man/runHospitalHeor.html))**:
    Run propensity score matching, Markov trajectory compilation,
    Probabilistic Sensitivity Analysis (PSA), and Bayesian CEA (`BCEA`).

------------------------------------------------------------------------

### 1. Assessing Hospital HE Readiness

``` r

library(omopHeor)
library(dplyr)

# Synthetic Spanish hospital with APR-GRD casemix codes but 0 EUR in total_paid
cdm_apr <- mockHospitalCdm("es_aprgrd")

readiness <- assessHeReadiness(cdm_apr)
readiness
#> <omopHeor HE Readiness> CDM: hospital_es_aprgrd | Status: Ready | Viable: TRUE
#> Routing -> Jurisdiction: es_sns | Grain: visit_occurrence | Specialty: omop_standard | Grouper: none (first) | Cost: native_drg_tariff
#> Datasource Scope -> Captured: Inpatient Hospitalisation, Emergency Department, Primary Care (GP) | Absent: Outpatient Specialist, Pharmacotherapy (Drugs), All-Cause Mortality
#> Event-Level Completeness & Validity Checks:
#>   [Ready         ] Valid observation periods          100.0%  (0 inverted date rows)
#>   [Ready         ] Mapped visit concepts (!= 0)       100.0%  (6 / 6 visits mapped (0 concept_id=0))
#>   [Ready         ] Provider linked to encounter       100.0%  (Grain: visit_occurrence | Path: visit_occurrence)
#>   [Ready         ] Usable provider specialty          100.0%  (Mode: omop_standard (granularity: 1.33x))
#>   [Ready         ] Plausible inpatient LOS (0-90d)    100.0%  (0 / 3 stays >90d or unclosed (max LOS: 6d))
#>   [Ready         ] Inpatient stays with >=1 diagnosis 100.0%  (3 inpatient stays evaluated)
#>   [Ready         ] Structured EHR inpatient diagnoses 100.0%  (0 NLP-only (32858) stays excluded by billing groupers)
#>   [Limited       ] Primary diagnosis flag populated     0.0%  (Fallback principal strategy: first)
#>   [Ready         ] Native cost or DRG populated       100.0%  (Active route: native_drg_tariff (native DRG: 100.0%))

# Render readiness summary as a tibble
tableHeReadiness(readiness, type = "tibble")
#> # A tibble: 9 × 6
#>   Domain              Check               Denominator Coverage Status Diagnostic
#>   <chr>               <chr>               <chr>       <chr>    <chr>  <chr>     
#> 1 Core Structure      Valid observation … observatio… 100.0%   Ready  0 inverte…
#> 2 Visits & Encounters Mapped visit conce… visits      100.0%   Ready  6 / 6 vis…
#> 3 Provider Specialty  Provider linked to… encounters  100.0%   Ready  Grain: vi…
#> 4 Provider Specialty  Usable provider sp… encounters  100.0%   Ready  Mode: omo…
#> 5 Hospital Data       Plausible inpatien… inpatient_… 100.0%   Ready  0 / 3 sta…
#> 6 Hospital Data       Inpatient stays wi… inpatient_… 100.0%   Ready  3 inpatie…
#> 7 Hospital Data       Structured EHR inp… inpatient_… 100.0%   Ready  0 NLP-onl…
#> 8 Hospital Data       Primary diagnosis … inpatient_… 0.0%     Limit… Fallback …
#> 9 Cost Readiness      Native cost or DRG… visits_or_… 100.0%   Ready  Active ro…
```

When a database lacks core clinical encounter tables, the readiness gate
blocks execution before invalid economic estimates can be produced:

``` r

cdm_bad <- mockHospitalCdm("unready")
bad_check <- assessHeReadiness(cdm_bad)
isHeReady(bad_check)
#> [1] FALSE
```

------------------------------------------------------------------------

### 2. Bundled Multi-Country Reference Tariffs (`es_sns`, `uk_nhs`, `us_cms`)

`CohortCosts` ships compact, inflation-indexed casemix and care-setting
schedules for Spain (`es_sns`, EUR), the UK (`uk_nhs`, GBP), and the US
(`us_cms`, USD):

``` r

# Inspect Spanish SNS / CCAA APR-GRD & MS-DRG tariffs (constant 2026 EUR)
getReferenceTariffs("es_sns", table = "casemix") |> head(5)
#> # A tibble: 5 × 10
#>   casemix_system casemix_code code_std     admission_class unit_cost description
#>   <chr>          <chr>        <chr>        <chr>               <dbl> <chr>      
#> 1 APR-GRD        001-1        APR-GRD:001… ALL                37621. TRASPLANTE…
#> 2 APR-GRD        001-2        APR-GRD:001… ALL                42785. TRASPLANTE…
#> 3 APR-GRD        001-3        APR-GRD:001… ALL                57968. TRASPLANTE…
#> 4 APR-GRD        001-4        APR-GRD:001… ALL                93370. TRASPLANTE…
#> 5 APR-GRD        002-1        APR-GRD:002… ALL                51984. TRASPLANTE…
#> # ℹ 4 more variables: relative_weight <dbl>, gmlos <dbl>, price_year <int>,
#> #   currency <chr>

# Inspect UK NHS National Cost Collection & PSSRU setting unit costs (2026 GBP)
getReferenceTariffs("uk_nhs", table = "settings")
#> # A tibble: 12 × 6
#>    domain       role_or_tier         unit_cost currency price_year source       
#>    <chr>        <chr>                    <dbl> <chr>         <int> <chr>        
#>  1 Primary Care gp                          52 GBP            2026 PSSRU Unit C…
#>  2 Primary Care nurse                       21 GBP            2026 PSSRU Unit C…
#>  3 Primary Care pharmacist_ahp              26 GBP            2026 PSSRU Unit C…
#>  4 Primary Care default                     38 GBP            2026 PSSRU Unit C…
#>  5 Outpatient   specialist_first           235 GBP            2026 NHS National…
#>  6 Outpatient   specialist_followup        148 GBP            2026 NHS National…
#>  7 Outpatient   surgical_first             252 GBP            2026 NHS National…
#>  8 Outpatient   default                    178 GBP            2026 NHS National…
#>  9 Emergency    ae_weighted_mean           297 GBP            2026 NHS National…
#> 10 Inpatient    per_diem_ward              585 GBP            2026 NHS Excess B…
#> 11 ICU          icu_per_diem              1980 GBP            2026 NHS Adult Cr…
#> 12 Procedure    ambulatory_procedure       310 GBP            2026 NHS Outpatie…
```

------------------------------------------------------------------------

### 3. End-to-End Hospital HEOR Execution

[`runHospitalHeor()`](https://rdrr.io/pkg/CohortEconomics/man/runHospitalHeor.html)
chains the readiness check, casemix & tariff materialization, propensity
score matching, Markov trajectory simulation, and CEA into one call:

``` r

cea_apr <- runHospitalHeor(
  cdm = cdm_apr,
  nSamples = 50,
  timeHorizon = 5,
  caliper = 0.5
)

# Inspect how hospital costs were resolved and priced
cea_apr$cost_provenance$tier_summary
#> # A tibble: 3 × 5
#>   cost_domain_id provenance_tier                 n_records mean_cost total_cost
#>   <chr>          <chr>                               <int>     <dbl>      <dbl>
#> 1 Visit          cdm_drg                                 3    6657.      19971.
#> 2 Visit          unit_tariff_emergency                   1     238         238 
#> 3 Visit          unit_tariff_visit_omop_standard         2      58.4       117.

# Summarise Incremental Cost-Effectiveness results
table_summary(cea_apr)
#> 
#> Cost-effectiveness analysis summary 
#> 
#> Reference intervention:  intervention 1
#> Comparator intervention: intervention 2
#> 
#> intervention 2 dominates for all k in [0 - 50000] 
#> 
#> 
#> Analysis for willingness to pay parameter k = 25000
#> 
#>                Expected net benefit
#> intervention 1              -110896
#> intervention 2              -110893
#> 
#>                                      EIB CEAC   ICER
#> intervention 1 vs intervention 2 -2.9588 0.02 878669
#> 
#> Optimal intervention (max expected net benefit) for k = 25000: intervention 2
#>                      
#> EVPI 0.00000000003143
```

When `opendrg` is installed (`pak::pkg_install("iomedhealth/opendrg")`),
hospitals with **no `COST` table and no DRGs** (such as Spanish
CIE-10-ES hospitals or UK CPRD-HES linked datasets) are grouped
dynamically in memory via `omop_msdrg()` or `omop_hrg()`:

``` r

if (length(find.package("opendrg", quiet = TRUE)) > 0L) {
  # UK CPRD-HES archetype: ICD-10 + OPCS-4, visit_detail primary care grain, no cost table
  cdm_uk <- mockHospitalCdm("uk_hes")
  cea_uk <- runHospitalHeor(cdm_uk, nSamples = 50, timeHorizon = 5, caliper = 0.5)
  print(cea_uk$readiness$routing_plan[c("jurisdiction", "encounter_grain", "grouper_system", "cost_strategy")])
  print(cea_uk$cost_provenance$tier_summary)
}
#> $jurisdiction
#> [1] "uk_nhs"
#> 
#> $encounter_grain
#> [1] "visit_detail"
#> 
#> $grouper_system
#> [1] "hrg4plus"
#> 
#> $cost_strategy
#> [1] "opendrg_tariff"
#> 
#> # A tibble: 3 × 5
#>   cost_domain_id provenance_tier                  n_records mean_cost total_cost
#>   <chr>          <chr>                                <int>     <dbl>      <dbl>
#> 1 Visit          opendrg_hrg4plus_2025-26-lp              3     7114.     21342.
#> 2 Visit          unit_tariff_emergency                    1      297        297 
#> 3 Visit          unit_tariff_visit_detail_omop_s…         2      104        208
```
