crs_lcc <- "EPSG:3979"

square <- function(x0, y0, w, h = w) {
  sprintf(
    "POLYGON ((%1$f %2$f, %3$f %2$f, %3$f %4$f, %1$f %4$f, %1$f %2$f))",
    x0,
    y0,
    x0 + w,
    y0 + h
  )
}

test_that("Feret length is the longest line across a polygon", {
  v <- terra::vect(
    c(square(0, 0, 300, 400), "POLYGON ((0 0, 3 0, 0 4, 0 0))", square(1000, 0, 10)),
    crs = crs_lcc
  )
  expect_equal(feret_length(v), c(500, 5, sqrt(200)))
  expect_length(feret_length(v[integer(0)]), 0L)
})

test_that("touching polygons of one agent and year are one event; other years are not", {
  v <- terra::vect(
    c(square(0, 0, 100), square(100, 0, 100), square(0, 500, 100), square(500, 500, 100)),
    crs = crs_lcc
  )
  hist <- c(
    "2005_CUT_N_VRI",
    "2005_CUT_N_VRI",
    "2006_CUT_N_VRI,2004_BRN_L_VRI",
    "NA_IBM_V_VRI"
  )
  is_reset <- function(ev) {
    ev$agent %in% cef_reset_rule() | paste(ev$agent, ev$severity, sep = "_") %in% cef_reset_rule()
  }
  out <- disturbance_event_lengths(v, hist, "CEF", keep = is_reset)
  out <- out[order(out$year), ]

  ## low-severity fire is not stand-replacing, and an undated event cannot be placed in a year
  expect_equal(out$year, c(2005, 2006))
  expect_equal(out$area_ha, c(2, 1))
  expect_equal(out$feret_m, c(sqrt(200^2 + 100^2), sqrt(2 * 100^2)))
})

test_that("pixels touching at a corner are one event, and a gap separates two", {
  ## two 30 m Landsat cells meeting only at (30, 30), as an 8-connected clump keeps them
  v <- terra::vect(c(square(0, 0, 30), square(30, 30, 30)), crs = crs_lcc)
  out <- disturbance_event_lengths(v, rep("2010_BRN_R_LS", 2), "Landsat")
  expect_equal(nrow(out), 1L)
  expect_equal(out$feret_m, sqrt(60^2 + 60^2))
  expect_equal(out$area_ha, 0.18)

  ## two 100 m squares 1 m apart stay two events
  v <- terra::vect(c(square(0, 0, 100), square(101, 0, 100)), crs = crs_lcc)
  out <- disturbance_event_lengths(v, rep("2010_BRN_R_LS", 2), "Landsat")
  expect_equal(out$feret_m, rep(sqrt(2 * 100^2), 2))

  ## a corner chain of three joins transitively; a fourth cell apart does not
  v <- terra::vect(
    c(square(0, 0, 30), square(30, 30, 30), square(60, 60, 30), square(500, 0, 30)),
    crs = crs_lcc
  )
  out <- disturbance_event_lengths(v, rep("2010_INS_R_LS", 4), "Landsat")
  out <- out[order(out$area_ha), ]
  expect_equal(out$area_ha, c(0.09, 0.27))
  expect_equal(out$feret_m, c(sqrt(2 * 30^2), sqrt(2 * 90^2)))
})

test_that("an event is counted in the district holding a point inside it, and kept whole", {
  dir <- withr::local_tempdir()
  ## A: 200 m x 100 m, mostly inside the district; B: wholly outside it
  cef <- terra::vect(c(square(0, 0, 200, 100), square(1000, 0, 100)), crs = crs_lcc)
  cef$DSTRB_HIST <- c("2010_CUT_N_VRI", "2010_CUT_N_VRI")
  terra::writeVector(cef, file.path(dir, "cef.gpkg"))
  ls <- terra::vect(square(0, 300, 100), crs = crs_lcc)
  ls$RESET_HIST <- "2012_BRN_H_LS"
  terra::writeVector(ls, file.path(dir, "ls.gpkg"))
  study_area <- sf::st_as_sf(terra::vect(square(-50, -50, 210, 500), crs = crs_lcc))

  out <- disturbance_lengths(file.path(dir, "cef.gpkg"), file.path(dir, "ls.gpkg"), study_area)
  out <- out[order(out$source), ]

  expect_equal(out$source, c("CEF", "Landsat"))
  ## not clipped at the boundary at x = 160
  expect_equal(out$feret_m, c(sqrt(200^2 + 100^2), sqrt(2 * 100^2)))
})

test_that("the local radius is the largest per-agent quantile of events above the size floor", {
  x <- rbind(
    data.frame(source = "CEF", agent = "CUT", area_ha = 5, feret_m = 1:100),
    data.frame(source = "Landsat", agent = "INS", area_ha = 5, feret_m = 1:10),
    ## one long sliver, below the floor: it must not count
    data.frame(source = "CEF", agent = "BRN", area_ha = 0.5, feret_m = 1e6)
  )
  r <- local_radius_from_lengths(x, prob = 0.95, min_ha = 1)
  expect_equal(unname(r), stats::quantile(1:100, 0.95, names = FALSE))
  expect_named(r, "CEF CUT")
  expect_error(local_radius_from_lengths(x[x$area_ha < 1, ]), "no disturbance events")
})

test_that("the middle radius is the geometric mean, and the radii in pixels are as documented", {
  r <- omniscape_radii()
  expect_named(r, c("local", "middle", "regional"))
  expect_equal(log(r[["middle"]]) - log(r[["local"]]), log(r[["regional"]]) - log(r[["middle"]]))
  ## `write_omniscape_config()` rounds to the metre, then takes the ceiling in pixels
  expect_equal(unname(ceiling(round(r) / 90)), c(24, 115, 556))
  expect_equal(unname(ceiling(round(r) / 30)), c(71, 344, 1667))
})

test_that("BC_CONN_OMNISCAPE selects radii by name, and refuses the retired values", {
  expect_identical(omniscape_selected_radii("none"), character(0))
  expect_identical(omniscape_selected_radii("all"), c("local", "middle", "regional"))
  expect_identical(omniscape_selected_radii("regional, local"), c("local", "regional"))
  expect_identical(omniscape_selected_radii("Middle"), "middle")
  expect_false(omniscape_any_selected("none"))
  expect_true(omniscape_any_selected("local"))
  expect_error(omniscape_selected_radii("nn"), "retired")
  expect_error(omniscape_selected_radii("alldist"), "retired")
  expect_error(omniscape_selected_radii("big"), "unknown value")
})

test_that("the pinned local radius matches the districts' measured disturbance lengths", {
  ## the pin is the evidence's, not a comment's: rebuilt lengths that move it a pixel fail here
  files <- vapply(
    c("quesnel", "chilcotin", "hundred_mile"),
    function(k) file.path(district_path("outputs", district_spec(k)), "disturbance_lengths.csv"),
    character(1)
  )
  skip_if_not(all(file.exists(files)), "disturbance_lengths.csv not built for all three districts")
  x <- do.call(rbind, lapply(files, utils::read.csv))
  px <- function(m) unname(ceiling(round(m) / 90))
  expect_equal(px(local_radius_from_lengths(x)), px(omniscape_radii()[["local"]]))
})
