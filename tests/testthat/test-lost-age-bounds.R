## Bounds on the imputed pre-disturbance ages (issue #14).

## Parsing BC_CONN_LOST_AGE_BOUNDS ----------------------------------------------------------------

test_that("unset bounds no epoch", {
  b <- lost_age_bounds("", epochs = c(1995L, 2010L))
  expect_equal(nrow(b), 0L)
  expect_named(b, c("epoch", "variant", "lost_prob"))
})

test_that("each bounded epoch gets a q10 and a q90 variant", {
  b <- lost_age_bounds(" 2010, 1995,2010 ", epochs = c(1995L, 2000L, 2010L))
  expect_equal(b$epoch, c(1995L, 1995L, 2010L, 2010L))
  expect_equal(b$variant, c("1995_q10", "1995_q90", "2010_q10", "2010_q90"))
  expect_equal(b$lost_prob, c(0.1, 0.9, 0.1, 0.9))
})

test_that("\"all\" bounds every built epoch", {
  expect_equal(
    lost_age_bounds("all", epochs = c(1995L, 2000L))$epoch,
    c(1995L, 1995L, 2000L, 2000L)
  )
  expect_equal(nrow(lost_age_bounds("all", epochs = integer(0))), 0L)
})

test_that("a bounded epoch that is not built is refused, naming both settings", {
  expect_error(lost_age_bounds("1995", epochs = 2010L), "BC_CONN_EPOCHS does not build")
  expect_error(lost_age_bounds("1995", epochs = integer(0)), "1995")
  expect_error(lost_age_bounds("soon", epochs = 1995L), "list of years")
})

## Quantile bounds in the imputation ------------------------------------------------------------

## Donors 10..100 years at disturbance, equal weight: the weighted q10 is 10 and q90 is 90.
test_that("a bound sets every lost stand to the donor quantile, less the years to replacement", {
  donors <- data.frame(
    NDT_BEC = "A",
    agent = "CUT",
    year = 2000,
    age = seq(10, 100, 10),
    weight = 1
  )
  x <- data.frame(
    NDT_BEC = "A",
    MRSRD_A = "CUT",
    SIFA = NA_real_,
    replaced_year = c(1997, 2005, 2100),
    age_source = "lost"
  )
  lo <- impute_lost_age(x, 1995, donors, method = "quantile", prob = 0.1, min_donors = 1)
  hi <- impute_lost_age(x, 1995, donors, method = "quantile", prob = 0.9, min_donors = 1)

  ## replaced 2, 10 and 105 years after the epoch; floored at 0
  expect_equal(lo$SIFA, c(8, 0, 0))
  expect_equal(hi$SIFA, c(88, 80, 0))
  expect_equal(unique(c(lo$age_source, hi$age_source)), "imputed")
})

## Landscape measures ------------------------------------------------------------------------

## Two squares: 100 ha Old (1 km side) and 25 ha Mid; one patch flagged both interior kinds.
test_that("landscape measures are planar hectares by stage and interior flag", {
  dir <- withr::local_tempdir()
  square <- function(x0, side) {
    sprintf(
      "POLYGON ((%1$f 0, %2$f 0, %2$f %3$f, %1$f %3$f, %1$f 0))",
      x0,
      x0 + side,
      side
    )
  }
  geoms <- terra::vect(c(square(0, 1000), square(5000, 500)), crs = "EPSG:3005")
  seral <- geoms
  seral$Seral <- c("Old", "Mid")
  patches <- geoms
  patches$old_interior <- c("yes", NA)
  patches$matold_interior <- c("yes", "yes")
  terra::writeVector(seral, file.path(dir, "s.gpkg"))
  terra::writeVector(patches, file.path(dir, "p.gpkg"))

  out <- lost_age_bound_landscape(
    c(drawn = file.path(dir, "s.gpkg")),
    c(drawn = file.path(dir, "p.gpkg"))
  )
  ha <- stats::setNames(out$ha, out$measure)
  expect_equal(unique(out$version), "drawn")
  expect_equal(
    unname(ha[c(
      "Early seral",
      "Mid seral",
      "Mature seral",
      "Old seral",
      "Old interior forest",
      "Mature and old interior forest"
    )]),
    c(0, 25, 0, 100, 100, 125)
  )
})

## Omniscape measures ------------------------------------------------------------------------

test_that("current and category agreement are compared per configuration against the drawn version", {
  dir <- withr::local_tempdir()
  r <- terra::rast(nrows = 2, ncols = 2, xmin = 0, xmax = 2, ymin = 0, ymax = 2, crs = "EPSG:3005")
  write_run <- function(run_name, config, current, categories) {
    d <- file.path(dir, paste(run_name, config, sep = "_"))
    dir.create(d)
    ## `run_omniscape()` returns the files, and `omniscape_run_dirs()` keys on this one
    terra::writeRaster(terra::setValues(r, current), file.path(d, "cum_currmap.tif"))
    terra::writeRaster(terra::setValues(r, current), file.path(d, "normalized_cum_currmap.tif"))
    f <- paste0(d, "_categories.tif")
    terra::writeRaster(terra::setValues(r, categories), f)
    list(run = file.path(d, c("cum_currmap.tif", "normalized_cum_currmap.tif")), cat = f)
  }
  a <- write_run("v_hm_1995", "p90_r29_bs3", c(1, 2, 3, NA), c(1, 2, 3, 4))
  b <- write_run("v_hm_1995_q10", "p90_r29_bs3", c(2, 4, 6, 8), c(1, 2, 4, NA))
  ## a configuration the reference has not run: no agreement to report
  w <- write_run("v_hm_1995_q10", "p90_r477_bs49", c(5, 5, 5, 5), c(1, 1, 1, 1))

  out <- lost_age_bound_current(
    run_dirs = list(drawn = a$run, q10 = c(b$run, w$run)),
    category_tifs = list(drawn = a$cat, q10 = c(b$cat, w$cat)),
    run_names = c(drawn = "v_hm_1995", q10 = "v_hm_1995_q10")
  )
  out <- out[order(out$version, out$config), ]
  expect_equal(out$config, c("p90_r29_bs3", "p90_r29_bs3", "p90_r477_bs49"))
  expect_equal(out$mean_current, c(2, 5, 5))
  ## drawn vs itself is 1; q10 agrees on 2 of the 3 cells where both have a category
  expect_equal(out$same_category, c(1, 2 / 3, NA))
})

test_that("no runs gives an empty table rather than an error", {
  out <- lost_age_bound_current(
    run_dirs = list(drawn = character(0), q10 = character(0)),
    category_tifs = list(drawn = character(0), q10 = character(0)),
    run_names = c(drawn = "a", q10 = "b")
  )
  expect_equal(nrow(out), 0L)
})

## Comparison wiring -------------------------------------------------------------------------

test_that("a bounded epoch is compared as current, drawn and its variants, by target suffix", {
  b <- lost_age_bounds("1995,2010", epochs = c(1995L, 2010L))
  expect_equal(
    lost_age_bound_versions(b, 2010L),
    c(current = "", drawn = "_2010", q10 = "_2010_q10", q90 = "_2010_q90")
  )
})

test_that("no bounds builds no targets", {
  expect_equal(lost_age_bound_targets(lost_age_bounds("", epochs = 1995L)), list())
})

test_that("bounds set without the epochs they bound are refused by the factories", {
  ## the default `bounds` is lazy; an early return on no epochs once skipped the check entirely
  withr::local_envvar(BC_CONN_LOST_AGE_BOUNDS = "1995")
  expect_error(historical_epoch_targets(integer(0)), "BC_CONN_EPOCHS does not build")
  expect_error(historical_omniscape_targets(integer(0)), "BC_CONN_EPOCHS does not build")
})
