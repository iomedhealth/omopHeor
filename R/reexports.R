# Top-level re-exports from HealthEconomicReadiness, CohortUtilisation, CohortCosts, and CohortEconomics

# --- HealthEconomicReadiness ---
#' @importFrom HealthEconomicReadiness assessHeReadiness assess_he_readiness isHeReady is_he_ready routingPlan routing_plan
#' @export
HealthEconomicReadiness::assessHeReadiness
#' @export
HealthEconomicReadiness::assess_he_readiness
#' @export
HealthEconomicReadiness::isHeReady
#' @export
HealthEconomicReadiness::is_he_ready
#' @export
HealthEconomicReadiness::routingPlan
#' @export
HealthEconomicReadiness::routing_plan

#' @importFrom HealthEconomicReadiness summariseHeReadiness summarise_he_readiness tableHeReadiness table_he_readiness plotHeReadiness plot_he_readiness
#' @export
HealthEconomicReadiness::summariseHeReadiness
#' @export
HealthEconomicReadiness::summarise_he_readiness
#' @export
HealthEconomicReadiness::tableHeReadiness
#' @export
HealthEconomicReadiness::table_he_readiness
#' @export
HealthEconomicReadiness::plotHeReadiness
#' @export
HealthEconomicReadiness::plot_he_readiness


# --- CohortUtilisation ---
#' @importFrom CohortUtilisation addInpatients addHospitalizations addInpatient addIcuStays
#' @export
CohortUtilisation::addInpatients
#' @export
CohortUtilisation::addHospitalizations
#' @export
CohortUtilisation::addInpatient
#' @export
CohortUtilisation::addIcuStays

#' @importFrom CohortUtilisation addEmergencyCare addEmergency addEmergencyVisits
#' @export
CohortUtilisation::addEmergencyCare
#' @export
CohortUtilisation::addEmergency
#' @export
CohortUtilisation::addEmergencyVisits

#' @importFrom CohortUtilisation addOutpatientVisits addVisits addPrescriptions addProcedures
#' @export
CohortUtilisation::addOutpatientVisits
#' @export
CohortUtilisation::addVisits
#' @export
CohortUtilisation::addPrescriptions
#' @export
CohortUtilisation::addProcedures

#' @importFrom CohortUtilisation computeHospitalizationCohorts compute_hospitalization_cohorts computeInfusionCohorts computeVisitCohorts compute_visit_cohorts
#' @export
CohortUtilisation::computeHospitalizationCohorts
#' @export
CohortUtilisation::compute_hospitalization_cohorts
#' @export
CohortUtilisation::computeInfusionCohorts
#' @export
CohortUtilisation::computeVisitCohorts
#' @export
CohortUtilisation::compute_visit_cohorts

#' @importFrom CohortUtilisation summariseUtilization tableUtilization plotUtilization
#' @export
CohortUtilisation::summariseUtilization
#' @export
CohortUtilisation::tableUtilization
#' @export
CohortUtilisation::plotUtilization


# --- CohortCosts ---
#' @importFrom CohortCosts addCosts summariseCosts tableCosts plotCosts
#' @export
CohortCosts::addCosts
#' @export
CohortCosts::summariseCosts
#' @export
CohortCosts::tableCosts
#' @export
CohortCosts::plotCosts

#' @importFrom CohortCosts resolveCasemix resolve_casemix prepareHospitalCosts prepare_hospital_costs costProvenance cost_provenance
#' @export
CohortCosts::resolveCasemix
#' @export
CohortCosts::resolve_casemix
#' @export
CohortCosts::prepareHospitalCosts
#' @export
CohortCosts::prepare_hospital_costs
#' @export
CohortCosts::costProvenance
#' @export
CohortCosts::cost_provenance

#' @importFrom CohortCosts getReferenceTariffs get_reference_tariffs inflateCosts inflate_costs normalizeCasemixCode normalize_casemix_code
#' @export
CohortCosts::getReferenceTariffs
#' @export
CohortCosts::get_reference_tariffs
#' @export
CohortCosts::inflateCosts
#' @export
CohortCosts::inflate_costs
#' @export
CohortCosts::normalizeCasemixCode
#' @export
CohortCosts::normalize_casemix_code


# --- CohortEconomics ---
#' @importFrom CohortEconomics init summarise_baseline extract_hcru extractHcru runHospitalHeor run_hospital_heor
#' @export
CohortEconomics::init
#' @export
CohortEconomics::summarise_baseline
#' @export
CohortEconomics::extract_hcru
#' @export
CohortEconomics::extractHcru
#' @export
CohortEconomics::runHospitalHeor
#' @export
CohortEconomics::run_hospital_heor

#' @importFrom CohortEconomics fit_ps adjust_ps assess_balance
#' @export
CohortEconomics::fit_ps
#' @export
CohortEconomics::adjust_ps
#' @export
CohortEconomics::assess_balance

#' @importFrom CohortEconomics compile_trajectories simulate_economics run_cea
#' @export
CohortEconomics::compile_trajectories
#' @export
CohortEconomics::simulate_economics
#' @export
CohortEconomics::run_cea

#' @importFrom CohortEconomics plot_ceac plot_plane table_summary
#' @export
CohortEconomics::plot_ceac
#' @export
CohortEconomics::plot_plane
#' @export
CohortEconomics::table_summary
