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
    estimate_value = sprintf("%.1f", 100 * checks$coverage),
    additional_name = rep("detail", n),
    additional_level = as.character(checks$detail)
  )

  settingsDf <- tibble::tibble(
    result_id = 1L,
    result_type = "summarise_he_readiness",
    package_name = "CohortReadiness",
    package_version = as.character(utils::packageVersion("CohortReadiness")),
    jurisdiction = as.character(readiness$routing_plan$jurisdiction),
    cost_strategy = as.character(readiness$routing_plan$cost_strategy),
    grouper_system = as.character(readiness$routing_plan$grouper_system)
  )

  omopgenerics::newSummarisedResult(sr, settings = settingsDf)
}

#' @rdname summariseHeReadiness
#' @export
summarise_he_readiness <- summariseHeReadiness

#' Format HE Readiness Checks as a Publication or Dashboard Table
#'
#' @param readiness An `omopheor_readiness` object from [assessHeReadiness()].
#' @param type Output format: `"gt"` (default if `gt` is installed) or `"tibble"`.
#'
#' @return A `gt_tbl` or `tibble` summarizing readiness coverage, traffic-light status,
#'   and routing implications.
#' @export
tableHeReadiness <- function(readiness, type = c("gt", "tibble")) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object.")
  }
  type <- match.arg(type)

  tbl <- readiness$checks |>
    dplyr::transmute(
      Domain = .data$domain,
      Check = .data$check_label,
      `Why It Matters` = .data$why_it_matters,
      Coverage = sprintf("%.1f%%", 100 * .data$coverage),
      Status = .data$status,
      Diagnostic = .data$detail
    )

  if (type == "tibble" || !requireNamespace("gt", quietly = TRUE)) {
    return(tbl)
  }

  gt::gt(tbl, groupname_col = "Domain") |>
    gt::tab_header(
      title = sprintf("Health Economic Readiness: %s", readiness$cdm_name),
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

#' Plot Health Economic Readiness Traffic-Light Profile
#'
#' @param readiness An `omopheor_readiness` object from [assessHeReadiness()].
#'
#' @return A `ggplot2::ggplot` object displaying coverage and status across HE checks.
#' @export
plotHeReadiness <- function(readiness) {
  if (!inherits(readiness, "omopheor_readiness")) {
    cli::cli_abort("Argument 'readiness' must be an 'omopheor_readiness' object.")
  }

  df <- readiness$checks |>
    dplyr::mutate(
      pct = 100 * .data$coverage,
      check_ordered = factor(.data$check_label, levels = rev(.data$check_label))
    )

  statusColors <- c(
    "Ready" = "#16a34a",
    "Review" = "#d97706",
    "Limited" = "#dc2626"
  )

  ggplot2::ggplot(
    df,
    ggplot2::aes(x = .data$pct, y = .data$check_ordered, fill = .data$status)
  ) +
    ggplot2::geom_col(width = 0.65) +
    ggplot2::scale_fill_manual(values = statusColors, drop = FALSE) +
    ggplot2::scale_x_continuous(limits = c(0, 100)) +
    ggplot2::labs(
      title = sprintf("HE Readiness Profile: %s (%s)", readiness$cdm_name, readiness$overall_status),
      subtitle = sprintf(
        "Recommended Strategy: %s | Grain: %s | Specialty: %s",
        readiness$routing_plan$cost_strategy,
        readiness$routing_plan$encounter_grain,
        readiness$routing_plan$specialty_mode
      ),
      x = "Coverage (%)",
      y = NULL,
      fill = "Status"
    ) +
    ggplot2::theme_minimal()
}

#' @rdname plotHeReadiness
#' @export
plot_he_readiness <- plotHeReadiness
