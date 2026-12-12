#' Convert an HE Readiness Object to a Standardised `summarised_result`
#'
#' @param readiness An `omopheor_readiness` object from [assessHeReadiness()].
#'
#' @return An `omopgenerics::summarised_result` object.
#' @export
summariseHeReadiness <- function(readiness) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object.")
  }

  checks <- readiness$checks
  if (nrow(checks) == 0L) {
    return(omopgenerics::emptySummarisedResult())
  }

  n <- nrow(checks)
  sr <- tibble::tibble(
    result_id = rep(1L, n),
    cdm_name = rep(as.character(readiness$cdm_name), n),
    group_name = rep("overall", n),
    group_level = rep(as.character(readiness$overall_status), n),
    strata_name = rep("domain", n),
    strata_level = as.character(checks$domain),
    variable_name = as.character(checks$check_label),
    variable_level = as.character(checks$status),
    estimate_name = rep("percentage", n),
    estimate_type = rep("percentage", n),
    estimate_value = ifelse(is.na(checks$coverage), NA_character_, sprintf("%.1f", 100 * checks$coverage)),
    additional_name = rep("detail", n),
    additional_level = as.character(checks$detail)
  )

  settingsDf <- tibble::tibble(
    result_id = 1L,
    result_type = "summarise_he_readiness",
    package_name = "HealthEconomicReadiness",
    package_version = as.character(utils::packageVersion("HealthEconomicReadiness")),
    jurisdiction = as.character(readiness$routing_plan$jurisdiction),
    cost_strategy = as.character(readiness$routing_plan$cost_strategy),
    grouper_system = as.character(readiness$routing_plan$grouper_system)
  )

  omopgenerics::newSummarisedResult(sr, settings = settingsDf)
}

#' @rdname summariseHeReadiness
#' @export
summarise_he_readiness <- summariseHeReadiness

#' Format HE Readiness Checks or Datasource Setting Scope as a Table
#'
#' @param readiness An `omopheor_readiness` object from [assessHeReadiness()].
#' @param type Output format: `"gt"` (default if `gt` is installed) or `"tibble"`.
#' @param section Which readiness layer to format: `"checks"` (default: graded
#'   conditional event-level completeness checks) or `"scope"` (datasource care
#'   setting capture and descriptive patient utilization footprint).
#'
#' @return A `gt_tbl` or `tibble` summarizing readiness diagnostics.
#' @examples
#' cdm <- list(
#'   person = tibble::tibble(person_id = 1L, gender_concept_id = 8507L, year_of_birth = 1970L),
#'   visit_occurrence = tibble::tibble(
#'     visit_occurrence_id = 1L, person_id = 1L, visit_concept_id = 9202L,
#'     visit_start_date = as.Date("2024-03-01"), visit_end_date = as.Date("2024-03-01")
#'   )
#' )
#' r <- assessHeReadiness(cdm)
#' tableHeReadiness(r, type = "tibble")
#' @export
tableHeReadiness <- function(
  readiness,
  type = c("gt", "tibble"),
  section = c("checks", "scope")
) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object.")
  }
  type <- match.arg(type)
  section <- match.arg(section)

  if (section == "scope") {
    scopeTbl <- readiness$setting_scope |>
      dplyr::transmute(
        `Care Setting` = .data$care_setting,
        `Datasource Capture` = .data$scope_status,
        `Recorded Events` = format(.data$n_events, big.mark = ","),
        `Subjects With >=1 Event` = sprintf(
          "%s (%.1f%%)",
          format(.data$subjects_with_event, big.mark = ","),
          .data$cohort_prevalence_pct
        )
      )
    if (type == "tibble" || !requireNamespace("gt", quietly = TRUE)) {
      return(scopeTbl)
    }
    return(
      gt::gt(scopeTbl) |>
        gt::tab_header(
          title = sprintf("Datasource Care-Setting Scope: %s", readiness$cdm_name),
          subtitle = "Descriptive setting capture & cohort utilization footprint (not penalized as missingness)"
        )
    )
  }

  tbl <- readiness$checks |>
    dplyr::transmute(
      Domain = .data$domain,
      Check = .data$check_label,
      Denominator = .data$denominator_unit,
      Coverage = ifelse(is.na(.data$coverage), "N/A", sprintf("%.1f%%", 100 * .data$coverage)),
      Status = .data$status,
      Diagnostic = .data$detail
    )

  if (type == "tibble" || !requireNamespace("gt", quietly = TRUE)) {
    return(tbl)
  }

  gt::gt(tbl, groupname_col = "Domain") |>
    gt::tab_header(
      title = sprintf("Event-Level HE Readiness Checks: %s", readiness$cdm_name),
      subtitle = sprintf(
        "Overall Status: %s | Cost Route: %s | Grouper: %s (%s)",
        readiness$overall_status,
        readiness$routing_plan$cost_strategy,
        readiness$routing_plan$grouper_system,
        readiness$routing_plan$jurisdiction
      )
    )
}

#' @rdname tableHeReadiness
#' @export
table_he_readiness <- tableHeReadiness

#' Plot Event-Level Health Economic Readiness Traffic-Light Profile
#'
#' @param readiness An `omopheor_readiness` object from [assessHeReadiness()].
#'
#' @return A `ggplot2::ggplot` object displaying event-level completeness and
#'   status across HE readiness checks.
#' @export
plotHeReadiness <- function(readiness) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object.")
  }

  df <- readiness$checks |>
    dplyr::mutate(
      pct = ifelse(is.na(.data$coverage), 0.0, 100 * .data$coverage),
      check_ordered = factor(.data$check_label, levels = rev(.data$check_label))
    )

  statusColors <- c(
    "Ready" = "#16a34a",
    "Review" = "#d97706",
    "Limited" = "#dc2626",
    "Not Applicable" = "#94a3b8"
  )

  ggplot2::ggplot(
    df,
    ggplot2::aes(x = .data$pct, y = .data$check_ordered, fill = .data$status)
  ) +
    ggplot2::geom_col(width = 0.65) +
    ggplot2::scale_fill_manual(values = statusColors, drop = FALSE) +
    ggplot2::scale_x_continuous(limits = c(0, 100)) +
    ggplot2::labs(
      title = sprintf("Event-Level HE Readiness: %s (%s)", readiness$cdm_name, readiness$overall_status),
      subtitle = sprintf(
        "Route: %s | Grain: %s | Specialty: %s",
        readiness$routing_plan$cost_strategy,
        readiness$routing_plan$encounter_grain,
        readiness$routing_plan$specialty_mode
      ),
      x = "Conditional Event Completeness (%)",
      y = NULL,
      fill = "Status"
    ) +
    ggplot2::theme_minimal()
}

#' @rdname plotHeReadiness
#' @export
plot_he_readiness <- plotHeReadiness
