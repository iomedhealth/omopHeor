# CohortUtilisation 0.8.0

* Added `computeVisitCohorts()` for multi-setting and specialty-stratified visit cohort generation with optional `studyCohortTable` follow-up pre-filtering.
* Added `grain = c("visit_occurrence", "visit_detail", "auto")` to `addOutpatientVisits()` and `addVisits()` with per-day specialty deduplication for `visit_detail` encounter databases.
* Harmonized default inpatient `visitConceptIds` (`9201`, `262`, `8717`, `581379`), configurable `gapDays` episode collapsing, and patient-level mean length of stay metrics.
* Added Gianluca Fabiano and Rafael Pinedo-Villanueva as package co-authors and updated maintainer email address to `gabriel.maeztu@iomed.health`.

# CohortUtilisation 0.6.1

* Initial CRAN release.
