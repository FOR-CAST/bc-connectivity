## Catalogue downloads: the BEC release check, and removing bcdata's download-time stamp so an
## unchanged re-download hashes the same.

test_that("the BEC release number is read from the catalogue description", {
  notes <- paste(
    "The current and most detailed version of the approved corporate provincial digital",
    "Biogeoclimatic Ecosystem Classification (BEC) Zone/Subzone/Variant/Phase map",
    "(version 13.1, July 8 2026). Use this version when performing GIS analysis regardless of scale."
  )
  expect_identical(bec_catalogue_version(notes), "13.1")
  expect_identical(bec_catalogue_version("map (version 12, September 2, 2021)"), "12")
  expect_error(bec_catalogue_version("no release given"), "no version number")
})

test_that("get_bec() stops when the catalogue serves another release", {
  testthat::local_mocked_bindings(
    bcdc_get_record = function(...) list(notes = "map (version 14, January 1 2030)"),
    .package = "bcdata"
  )
  expect_error(get_bec(NULL, NULL, version = "13.1"), "serves BEC version 14.*against 13.1")
})

test_that("two downloads differing only in their time stamp are identical once it is dropped", {
  x <- sf::st_sf(a = 1:2, geometry = sf::st_sfc(sf::st_point(c(0, 0)), sf::st_point(c(1, 1))))
  a <- structure(x, time_downloaded = as.POSIXct("2026-10-30 21:09:47", tz = "UTC"))
  b <- structure(x, time_downloaded = as.POSIXct("2026-12-03 20:00:00", tz = "UTC"))
  expect_false(identical(a, b))
  expect_identical(drop_download_stamp(a), drop_download_stamp(b))
  ## what `targets` hashes is the serialised object
  expect_identical(
    serialize(drop_download_stamp(a), NULL),
    serialize(drop_download_stamp(b), NULL)
  )
})
