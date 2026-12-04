## The back-cast and Landsat-reset cases are worked by hand for a 2024 data year. Pin it, so the
## closed-form answers do not move with the CEF release the pipeline reads.
##
## The functions take their `data_year` default from `cef_forest_disturbance()` in the global
## environment (where `targets::tar_source()` puts them), so that is where the binding is replaced.
## `testthat::local_mocked_bindings()` cannot do it: it needs a package loaded with pkgload.
local_data_year <- function(year = 2024L, env = parent.frame()) {
  real <- get("cef_forest_disturbance", envir = globalenv())
  assign(
    "cef_forest_disturbance",
    function() utils::modifyList(real(), list(data_year = year)),
    envir = globalenv()
  )
  withr::defer(assign("cef_forest_disturbance", real, envir = globalenv()), envir = env)
}
