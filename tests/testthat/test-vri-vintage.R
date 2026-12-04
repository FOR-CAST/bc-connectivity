## The VRI and the CEF layer must be the same inventory vintage. Four 500 m squares with known ages:
## a VRI one release newer reads one year older on every stand, which is the case to catch.

vintage_fixture <- function(dir, vri_offset) {
  squares <- sf::st_sfc(
    sq(250, -250, -250),
    sq(250, 250, -250),
    sq(250, -250, 250),
    sq(250, 250, 250),
    crs = CRS_FIXTURE
  )
  ages <- c(15, 60, 120, 240)
  cef <- sf::st_sf(PROJ_AGE_1 = ages, geometry = squares)
  ## the stored VRI carries the age as text, as bcdata returns it
  vri <- sf::st_sf(PROJ_AGE_1 = as.character(ages + vri_offset), geometry = squares)
  paths <- file.path(dir, c("vri.gpkg", "cef.gpkg"))
  sf::st_write(vri, paths[1], quiet = TRUE)
  sf::st_write(cef, paths[2], quiet = TRUE)
  list(
    vri = paths[1],
    cef = paths[2],
    study_area = sf::st_sf(geometry = sf::st_sfc(sq(500), crs = CRS_FIXTURE))
  )
}

test_that("a VRI of the CEF layer's vintage passes", {
  fx <- vintage_fixture(withr::local_tempdir(), vri_offset = 0)
  expect_true(check_vri_vintage(fx$vri, fx$cef, fx$study_area, n = 100))
})

test_that("a VRI one release newer stops the build and says by how much", {
  fx <- vintage_fixture(withr::local_tempdir(), vri_offset = 1)
  expect_error(
    check_vri_vintage(fx$vri, fx$cef, fx$study_area, n = 100),
    "agrees at 0% .* most common difference \\(VRI - CEF\\) is 1 years"
  )
})
