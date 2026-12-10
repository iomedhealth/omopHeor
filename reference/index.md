# Package index

## Gate 0: Health Economic Readiness

Feasibility probes, encounter grain detection, and automated HEOR
routing.

- [`assessHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/assessHeReadiness.html)
  [`assess_he_readiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/assessHeReadiness.html)
  : Assess Health Economic Data Readiness of an OMOP CDM (from
  HealthEconomicReadiness)

- [`isHeReady()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/isHeReady.html)
  [`is_he_ready()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/isHeReady.html)
  : Check Whether an OMOP CDM Passes the HEOR Readiness Gate (from
  HealthEconomicReadiness)

- [`routingPlan()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/routingPlan.html)
  [`routing_plan()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/routingPlan.html)
  : Extract Automated HEOR Routing Plan from a Readiness Assessment
  (from HealthEconomicReadiness)

- [`summariseHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/summariseHeReadiness.html)
  [`summarise_he_readiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/summariseHeReadiness.html)
  :

  Convert an HE Readiness Object to a Standardised `summarised_result`
  (from HealthEconomicReadiness)

- [`tableHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/tableHeReadiness.html)
  [`table_he_readiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/tableHeReadiness.html)
  : Format HE Readiness Checks or Datasource Setting Scope as a Table
  (from HealthEconomicReadiness)

- [`plotHeReadiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/plotHeReadiness.html)
  [`plot_he_readiness()`](https://rdrr.io/pkg/HealthEconomicReadiness/man/plotHeReadiness.html)
  : Plot Event-Level Health Economic Readiness Traffic-Light Profile
  (from HealthEconomicReadiness)

## Stage 1: Cohort Generation

Functions for defining, initializing, and building care episodes.

- [`init()`](https://rdrr.io/pkg/CohortEconomics/man/init.html) :
  Initialize an omopHeor study (Stage 1: Cohort Generation) (from
  CohortEconomics)
- [`runHospitalHeor()`](https://rdrr.io/pkg/CohortEconomics/man/runHospitalHeor.html)
  [`run_hospital_heor()`](https://rdrr.io/pkg/CohortEconomics/man/runHospitalHeor.html)
  : Run End-to-End Hospital HEOR Pipeline with Match-First Scoping,
  Readiness, DRG Grouping, and Tariff Fallback (from CohortEconomics)
- [`compute_hospitalization_cohorts()`](https://rdrr.io/pkg/CohortUtilisation/man/compute_hospitalization_cohorts.html)
  [`computeHospitalizationCohorts()`](https://rdrr.io/pkg/CohortUtilisation/man/compute_hospitalization_cohorts.html)
  : Generate Hospitalization and Readmission Cohorts (Stage 1 & 2) (from
  CohortUtilisation)
- [`computeInfusionCohorts()`](https://rdrr.io/pkg/CohortUtilisation/man/computeInfusionCohorts.html)
  : Create Infusion Administration Episode Cohorts (from
  CohortUtilisation)
- [`computeVisitCohorts()`](https://rdrr.io/pkg/CohortUtilisation/man/computeVisitCohorts.html)
  [`compute_visit_cohorts()`](https://rdrr.io/pkg/CohortUtilisation/man/computeVisitCohorts.html)
  : Generate Multi-Setting and Specialty Visit Cohorts (from
  CohortUtilisation)

## Stage 2: Casemix Grouping & Reference Tariffs

Dynamic DRG/HRG resolution via opendrg and multi-country reference
tariff schedules.

- [`resolveCasemix()`](https://rdrr.io/pkg/CohortCosts/man/resolveCasemix.html)
  [`resolve_casemix()`](https://rdrr.io/pkg/CohortCosts/man/resolveCasemix.html)
  :

  Resolve Inpatient Casemix Groups (Native DRG/HRG or Dynamic `opendrg`)
  (from CohortCosts)

- [`prepareHospitalCosts()`](https://rdrr.io/pkg/CohortCosts/man/prepareHospitalCosts.html)
  [`prepare_hospital_costs()`](https://rdrr.io/pkg/CohortCosts/man/prepareHospitalCosts.html)
  : Materialize Missing DRGs/HRGs and Reference Tariffs into an OMOP CDM
  (from CohortCosts)

- [`costProvenance()`](https://rdrr.io/pkg/CohortCosts/man/costProvenance.html)
  [`cost_provenance()`](https://rdrr.io/pkg/CohortCosts/man/costProvenance.html)
  : Inspect Cost Materialization Provenance on a CDM or Study Object
  (from CohortCosts)

- [`getReferenceTariffs()`](https://rdrr.io/pkg/CohortCosts/man/getReferenceTariffs.html)
  [`get_reference_tariffs()`](https://rdrr.io/pkg/CohortCosts/man/getReferenceTariffs.html)
  : Retrieve Bundled Multi-Country Reference Healthcare Tariffs (from
  CohortCosts)

- [`inflateCosts()`](https://rdrr.io/pkg/CohortCosts/man/inflateCosts.html)
  [`inflate_costs()`](https://rdrr.io/pkg/CohortCosts/man/inflateCosts.html)
  : Inflate or Deflate Healthcare Costs Across Price Years (from
  CohortCosts)

- [`normalizeCasemixCode()`](https://rdrr.io/pkg/CohortCosts/man/normalizeCasemixCode.html)
  [`normalize_casemix_code()`](https://rdrr.io/pkg/CohortCosts/man/normalizeCasemixCode.html)
  : Normalize Diagnosis Related Group (DRG / APR-GRD) and HRG Codes
  (from CohortCosts)

## Stage 2: Cohort Utilization & Cost Enrichers

In-database cohort enrichment verbs following PatientProfiles patterns.

- [`addInpatients()`](https://rdrr.io/pkg/CohortUtilisation/man/addInpatients.html)
  [`addHospitalizations()`](https://rdrr.io/pkg/CohortUtilisation/man/addInpatients.html)
  [`addInpatient()`](https://rdrr.io/pkg/CohortUtilisation/man/addInpatients.html)
  [`addIcuStays()`](https://rdrr.io/pkg/CohortUtilisation/man/addInpatients.html)
  : Add Inpatient and ICU Hospitalization Metrics to a Cohort (from
  CohortUtilisation)
- [`addEmergencyCare()`](https://rdrr.io/pkg/CohortUtilisation/man/addEmergencyCare.html)
  [`addEmergency()`](https://rdrr.io/pkg/CohortUtilisation/man/addEmergencyCare.html)
  [`addEmergencyVisits()`](https://rdrr.io/pkg/CohortUtilisation/man/addEmergencyCare.html)
  : Add Emergency Care Utilization Metrics to a Cohort (from
  CohortUtilisation)
- [`addOutpatientVisits()`](https://rdrr.io/pkg/CohortUtilisation/man/addOutpatientVisits.html)
  : Add Outpatient and Emergency Visits to a Cohort (from
  CohortUtilisation)
- [`addVisits()`](https://rdrr.io/pkg/CohortUtilisation/man/addVisits.html)
  : Add Multi-Setting Visit Utilization Metrics to a Cohort (from
  CohortUtilisation)
- [`addPrescriptions()`](https://rdrr.io/pkg/CohortUtilisation/man/addPrescriptions.html)
  : Add Prescription and Medication Metrics to a Cohort (from
  CohortUtilisation)
- [`addProcedures()`](https://rdrr.io/pkg/CohortUtilisation/man/addProcedures.html)
  : Add Diagnostic Measurements and Procedure Occurrences to a Cohort
  (from CohortUtilisation)
- [`addCosts()`](https://rdrr.io/pkg/CohortCosts/man/addCosts.html) :
  Add Direct Medical Costs to a Cohort (from CohortCosts)

## Stage 2: Summarisation & Reporting

Standardised result summaries and publication-ready table & plot
formatters.

- [`summariseUtilization()`](https://rdrr.io/pkg/CohortUtilisation/man/summariseUtilization.html)
  : Summarise Healthcare Resource Utilization for a Cohort (from
  CohortUtilisation)
- [`summariseCosts()`](https://rdrr.io/pkg/CohortCosts/man/summariseCosts.html)
  : Summarise Direct Medical Costs for a Cohort (from CohortCosts)
- [`tableUtilization()`](https://rdrr.io/pkg/CohortUtilisation/man/tableUtilization.html)
  : Format Summarised Utilization as a Table (from CohortUtilisation)
- [`tableCosts()`](https://rdrr.io/pkg/CohortCosts/man/tableCosts.html)
  : Format Summarised Direct Costs as a Table (from CohortCosts)
- [`plotUtilization()`](https://rdrr.io/pkg/CohortUtilisation/man/plotUtilization.html)
  : Plot Summarised Healthcare Resource Utilization (from
  CohortUtilisation)
- [`plotCosts()`](https://rdrr.io/pkg/CohortCosts/man/plotCosts.html) :
  Plot Summarised Direct Medical Costs (from CohortCosts)
- [`summarise_baseline()`](https://rdrr.io/pkg/CohortEconomics/man/summarise_baseline.html)
  : Summarise baseline demographics and comorbidities (Stage 2:
  Baseline) (from CohortEconomics)
- [`extract_hcru()`](https://rdrr.io/pkg/CohortEconomics/man/extract_hcru.html)
  [`extractHcru()`](https://rdrr.io/pkg/CohortEconomics/man/extract_hcru.html)
  : Extract Healthcare Resource Utilization (HCRU) from OMOP CDM (Stage
  2: HCRU) (from CohortEconomics)

## Stage 3: Propensity Score

Causal adjustment and matching.

- [`fit_ps()`](https://rdrr.io/pkg/CohortEconomics/man/fit_ps.html) :
  Fit Propensity Score Model (Stage 3: Causal Adjustment) (from
  CohortEconomics)
- [`adjust_ps()`](https://rdrr.io/pkg/CohortEconomics/man/adjust_ps.html)
  : Adjust Propensity Scores (Stage 3: Causal Adjustment) (from
  CohortEconomics)
- [`assess_balance()`](https://rdrr.io/pkg/CohortEconomics/man/assess_balance.html)
  : Assess Covariate Balance (Stage 3: Causal Adjustment) (from
  CohortEconomics)

## Stage 4: Trajectories

State-cost extraction and transitions.

- [`compile_trajectories()`](https://rdrr.io/pkg/CohortEconomics/man/compile_trajectories.html)
  : Compile State Trajectories and Costs (Stage 4: Trajectory
  Compilation) (from CohortEconomics)

## Stage 5 & 6: Simulation & CEA

Economic simulation and decision analysis.

- [`simulate_economics()`](https://rdrr.io/pkg/CohortEconomics/man/simulate_economics.html)
  : Simulate Economic Outcomes (Stage 5: Economic Simulation) (from
  CohortEconomics)
- [`run_cea()`](https://rdrr.io/pkg/CohortEconomics/man/run_cea.html) :
  Run Cost-Effectiveness Analysis (Stage 6: Decision Analysis) (from
  CohortEconomics)
- [`plot_ceac()`](https://rdrr.io/pkg/CohortEconomics/man/plot_ceac.html)
  : Plot Cost-Effectiveness Acceptability Curve (CEAC) (from
  CohortEconomics)
- [`plot_plane()`](https://rdrr.io/pkg/CohortEconomics/man/plot_plane.html)
  : Plot Cost-Effectiveness Plane (from CohortEconomics)
- [`table_summary()`](https://rdrr.io/pkg/CohortEconomics/man/table_summary.html)
  : Summary Table (from CohortEconomics)

## Mock Data & Re-Exports

Helpers for creating synthetic in-memory OMOP CDM test references and
umbrella re-exports.

- [`mockOmopHeor()`](https://iomedhealth.github.io/omopHeor/reference/mockOmopHeor.md)
  [`mockHERMES()`](https://iomedhealth.github.io/omopHeor/reference/mockOmopHeor.md)
  : Create a Mock OMOP CDM Reference for Testing and Demonstrations
- [`mockHospitalCdm()`](https://iomedhealth.github.io/omopHeor/reference/mockHospitalCdm.md)
  [`mock_hospital_cdm()`](https://iomedhealth.github.io/omopHeor/reference/mockHospitalCdm.md)
  : Create a Synthetic Hospital OMOP CDM Across International Casemix
  Archetypes
- [`reexports`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`assessHeReadiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`assess_he_readiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`isHeReady`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`is_he_ready`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`routingPlan`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`routing_plan`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`summariseHeReadiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`summarise_he_readiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`tableHeReadiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`table_he_readiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plotHeReadiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plot_he_readiness`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addInpatients`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addHospitalizations`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addInpatient`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addIcuStays`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addEmergencyCare`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addEmergency`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addEmergencyVisits`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addOutpatientVisits`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addVisits`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addPrescriptions`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addProcedures`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`computeHospitalizationCohorts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`compute_hospitalization_cohorts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`computeInfusionCohorts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`computeVisitCohorts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`compute_visit_cohorts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`summariseUtilization`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`tableUtilization`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plotUtilization`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`addCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`summariseCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`tableCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plotCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`resolveCasemix`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`resolve_casemix`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`prepareHospitalCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`prepare_hospital_costs`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`costProvenance`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`cost_provenance`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`getReferenceTariffs`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`get_reference_tariffs`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`inflateCosts`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`inflate_costs`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`normalizeCasemixCode`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`normalize_casemix_code`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`init`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`summarise_baseline`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`extract_hcru`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`extractHcru`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`runHospitalHeor`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`run_hospital_heor`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`fit_ps`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`adjust_ps`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`assess_balance`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`compile_trajectories`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`simulate_economics`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`run_cea`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plot_ceac`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`plot_plane`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  [`table_summary`](https://iomedhealth.github.io/omopHeor/reference/reexports.md)
  : Objects exported from other packages
