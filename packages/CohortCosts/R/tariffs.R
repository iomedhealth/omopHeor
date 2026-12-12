# Internal cache environment for bundled reference tariffs
.tariffCache <- new.env(parent = emptyenv())

loadReferenceTariffBundle <- function() {
  if (!exists("bundle", envir = .tariffCache, inherits = FALSE)) {
    rdsPath <- system.file("extdata", "tariffs", "reference_tariffs.rds", package = "CohortCosts")
    if (!nzchar(rdsPath) || !file.exists(rdsPath)) {
      cli::cli_abort("Bundled reference tariff file 'reference_tariffs.rds' not found in CohortCosts.")
    }
    assign("bundle", readRDS(rdsPath), envir = .tariffCache)
  }
  get("bundle", envir = .tariffCache, inherits = FALSE)
}

#' Inflate or Deflate Healthcare Costs Across Price Years
#'
#' @param amount Numeric vector of monetary values.
#' @param fromYear Integer scalar or vector specifying the source price year(s).
#' @param toYear Integer scalar specifying the target price year. Default: `2026L`.
#' @param jurisdiction Jurisdiction price index series to apply: `"es_sns"`
#'   (INE ECOICOP 06 Sanidad), `"uk_nhs"` (NHSCII), or `"us_cms"` (BLS Medical CPI).
#'
#' @return Numeric vector of inflation-adjusted monetary amounts.
#' @examples
#' inflateCosts(100, fromYear = 2020, toYear = 2026, jurisdiction = "es_sns")
#' @export
inflateCosts <- function(
  amount,
  fromYear,
  toYear = 2026L,
  jurisdiction = c("es_sns", "uk_nhs", "us_cms")
) {
  jurisdiction <- match.arg(jurisdiction)
  bundle <- loadReferenceTariffBundle()
  idxTbl <- bundle$inflation |>
    dplyr::filter(.data$jurisdiction == .env$jurisdiction) |>
    dplyr::arrange(.data$year)

  minYr <- min(idxTbl$year)
  maxYr <- max(idxTbl$year)
  clampYr <- function(y) pmin(maxYr, pmax(minYr, as.integer(y)))

  fromClamped <- clampYr(fromYear)
  toClamped <- clampYr(toYear)[1]

  idxMap <- stats::setNames(idxTbl$index_value, as.character(idxTbl$year))
  fromIdx <- unname(idxMap[as.character(fromClamped)])
  toIdx <- unname(idxMap[as.character(toClamped)])

  as.numeric(amount) * (toIdx / fromIdx)
}

#' @rdname inflateCosts
#' @export
inflate_costs <- inflateCosts

#' Retrieve Bundled Multi-Country Reference Healthcare Tariffs
#'
#' @description
#' Returns bundled reference unit-cost schedules for Spain (`"es_sns"`, EUR:
#' official SNS/CCAA `APR-GRD`, calibrated `MS-DRG` v44.0, and care-setting tariffs),
#' the United Kingdom (`"uk_nhs"`, GBP: NHS England National Cost Collection
#' `HRG4+` schedule, outpatient TFC, A&E, and PSSRU primary care unit costs),
#' or the United States (`"us_cms"`, USD: CMS Medicare IPPS `MS-DRG` v44.0 and
#' OPPS/MPFS setting benchmarks), adjusted to `priceYear`.
#'
#' @param jurisdiction Target healthcare system: `"es_sns"`, `"uk_nhs"`, or `"us_cms"`.
#' @param table Which reference table to return: `"casemix"` (DRG/APR-GRD/HRG schedule),
#'   `"settings"` (Primary Care, Outpatient, Emergency, ICU, Procedure unit costs),
#'   or `"inflation"` (healthcare price index series). Default: `"casemix"`.
#' @param priceYear Integer scalar target price year (2015--2026). Default: `2026L`.
#'
#' @return A `tibble` containing the requested reference tariff schedule.
#' @examples
#' head(getReferenceTariffs("uk_nhs", table = "settings"))
#' @export
getReferenceTariffs <- function(
  jurisdiction = c("es_sns", "uk_nhs", "us_cms"),
  table = c("casemix", "settings", "inflation"),
  priceYear = 2026L
) {
  jurisdiction <- match.arg(jurisdiction)
  table <- match.arg(table)
  bundle <- loadReferenceTariffBundle()

  if (table == "inflation") {
    return(bundle$inflation |> dplyr::filter(.data$jurisdiction == .env$jurisdiction))
  }

  baseYr <- as.integer(bundle$price_year)
  targetYr <- as.integer(priceYear)[1]

  if (table == "casemix") {
    out <- bundle$casemix[[jurisdiction]]
    if (targetYr != baseYr) {
      out$unit_cost <- round(inflateCosts(out$unit_cost, fromYear = baseYr, toYear = targetYr, jurisdiction = jurisdiction), 2)
    }
    out$price_year <- targetYr
    out$currency <- bundle$base_rates[[jurisdiction]]$currency
    return(out)
  }

  out <- bundle$settings[[jurisdiction]]
  if (targetYr != baseYr) {
    out$unit_cost <- round(inflateCosts(out$unit_cost, fromYear = baseYr, toYear = targetYr, jurisdiction = jurisdiction), 2)
    out$price_year <- targetYr
  }
  out
}

#' @rdname getReferenceTariffs
#' @export
get_reference_tariffs <- getReferenceTariffs

#' Normalize Diagnosis Related Group (DRG / APR-GRD) and HRG Codes
#'
#' @param code Character or integer vector of raw casemix codes.
#' @param system Target system: `"auto"`, `"APR-GRD"`, `"MS-DRG"`, or `"HRG4+"`.
#'
#' @return Character vector of canonical codes (`"APR-GRD:XXX-S"`, `"MS-DRG:XXX"`,
#'   or `"HRG:XXXXX"`), with `NA_character_` for missing/empty inputs.
#' @examples
#' normalizeCasemixCode(c("GRD 20-2", "251", "HN12F"))
#' @export
normalizeCasemixCode <- function(
  code,
  system = c("auto", "APR-GRD", "MS-DRG", "HRG4+")
) {
  system <- match.arg(system)
  raw <- trimws(toupper(as.character(code)))
  raw[is.na(raw) | raw == "" | raw == "NA"] <- NA_character_

  vapply(raw, function(val) {
    if (is.na(val)) return(NA_character_)

    # Explicit prefixed forms
    if (grepl("^APR-GRD:", val)) {
      body <- sub("^APR-GRD:", "", val)
      parts <- strsplit(body, "[-.]")[[1]]
      if (length(parts) >= 2L && grepl("^\\d+$", parts[1])) {
        return(sprintf("APR-GRD:%03d-%d", as.integer(parts[1]), as.integer(parts[2])))
      }
      return(paste0("APR-GRD:", body))
    }
    if (grepl("^MS-?DRG:", val)) {
      num <- suppressWarnings(as.integer(sub("^MS-?DRG:", "", val)))
      if (!is.na(num)) return(sprintf("MS-DRG:%03d", num))
    }
    if (grepl("^HRG:", val)) {
      return(paste0("HRG:", sub("^HRG:", "", val)))
    }

    if (system == "HRG4+" || (system == "auto" && grepl("^[A-Z]{2}\\d{2}[A-Z]$", val))) {
      return(paste0("HRG:", val))
    }

    # APR-GRD patterns: "GRD 020-2", "20-2", "020.2", "1 G 1"
    aprMatch <- regmatches(val, regexec("^(?:APR[- ]?GRD\\s*|GRD\\s*)?(\\d{1,3})\\s*(?:[-.]|\\s+G\\s+)\\s*([1-4])$", val))[[1]]
    if (length(aprMatch) == 3L && (system %in% c("auto", "APR-GRD"))) {
      return(sprintf("APR-GRD:%03d-%d", as.integer(aprMatch[2]), as.integer(aprMatch[3])))
    }

    if (system == "APR-GRD" && grepl("^\\d{1,3}$", val)) {
      return(sprintf("APR-GRD:%03d-1", as.integer(val)))
    }

    # Numeric MS-DRG
    if (grepl("^(?:DRG\\s*)?\\d{1,3}$", val)) {
      num <- as.integer(sub("^DRG\\s*", "", val))
      return(sprintf("MS-DRG:%03d", num))
    }

    val
  }, character(1), USE.NAMES = FALSE)
}

#' @rdname normalizeCasemixCode
#' @export
normalize_casemix_code <- normalizeCasemixCode
