crs <- "EPSG:3005"

line <- function(x0, y0, x1, y1) sf::st_linestring(rbind(c(x0, y0), c(x1, y1)))

## Roads, each 1000 m long, at y = 0, 500, 1000, 1500 and 2000.
test_roads <- function() {
  sf::st_sf(
    TRANSPORT_LINE_TYPE_CODE = c("RES", "RES", "RES", "RES", "LOC"),
    TRANSPORT_LINE_TENURE_TYPE_CODE = c("ftaRP", "nonStatus", "ftaRP", "ftaFSR", NA),
    CAPTURE_DATE = as.POSIXct(
      c("2021-06-01", "1985-06-01", "2021-06-01", "1990-06-01", NA),
      tz = "UTC"
    ),
    geometry = sf::st_sfc(
      line(0, 0, 1000, 0),
      line(0, 500, 1000, 500),
      line(0, 1000, 1000, 1000),
      line(0, 1500, 1000, 1500),
      line(0, 2000, 1000, 2000),
      crs = crs
    )
  )
}

test_ften <- function() {
  sf::st_sf(
    AWARD_DATE = as.Date(c("2008-03-01", "2012-01-01", "2001-05-01", NA, "1999-01-01")),
    geometry = sf::st_sfc(
      line(0, 10, 1000, 10), ## road 1, 10 m off: matched along its whole length
      line(0, 5, 1000, 5), ## road 1 again, later award: the earliest wins
      line(0, 1010, 400, 1010), ## road 3, 40% of its length: below `min_share`
      line(0, 1510, 1000, 1510), ## road 4, no award date: ignored
      line(0, 2030, 1000, 2030), ## road 5, 30 m off: beyond `tolerance`
      crs = crs
    )
  )
}

test_that("date_roads() takes the earliest award along a matched road", {
  dated <- date_roads(test_roads(), test_ften())

  expect_identical(dated$award_year, c(2008L, NA, NA, NA, NA))
  expect_equal(dated$award_share, c(1, 0, 0.4, 0, 0))
  expect_identical(dated$capture_year, c(2021L, 1985L, 2021L, 1990L, NA))
})

test_that("date_roads() samples short roads and multi-part roads", {
  roads <- sf::st_sf(
    CAPTURE_DATE = as.POSIXct(c("2020-01-01", "2020-01-01"), tz = "UTC"),
    geometry = sf::st_sfc(
      line(0, 0, 45, 0), ## shorter than `spacing`: still one sample point
      sf::st_multilinestring(list(
        rbind(c(0, 500), c(1000, 500)),
        rbind(c(0, 600), c(1000, 600))
      )),
      crs = crs
    )
  )
  ften <- sf::st_sf(
    AWARD_DATE = as.Date(c("2015-01-01", "2010-01-01")),
    geometry = sf::st_sfc(line(-5, 1, 50, 1), line(0, 505, 1000, 505), crs = crs)
  )

  dated <- date_roads(roads, ften)

  ## the multi-part road: one part matched, so half its sample points
  expect_identical(dated$award_year, c(2015L, 2010L))
  expect_equal(dated$award_share, c(1, 0.5))
})

test_that("a dated road is dropped only when both award and capture follow the epoch", {
  award <- c(2010L, 2010L, 2010L, 2000L, NA, 2010L)
  capture <- c(2021L, 2004L, 2005L, 2021L, 2021L, NA)
  expect_identical(
    road_present_at(award, capture, 2005L),
    c(FALSE, TRUE, TRUE, TRUE, TRUE, FALSE)
  )
})

test_that("roads_at_epoch() keeps the whole network once every date has passed", {
  dated <- date_roads(test_roads(), test_ften())

  expect_identical(nrow(roads_at_epoch(dated, 2025L)), nrow(dated))
  ## road 1: award 2008, captured 2021
  expect_identical(nrow(roads_at_epoch(dated, 2007L)), nrow(dated) - 1L)
  expect_identical(nrow(roads_at_epoch(dated, 2008L)), nrow(dated))
})

test_that("roads_by_epoch() reports present length against the study area", {
  dated <- date_roads(test_roads(), test_ften())
  ## the study area covers x in [0, 500] and every road: half of each road's length
  study_area <- sf::st_sf(
    geometry = sf::st_sfc(
      sf::st_polygon(list(rbind(c(0, -50), c(500, -50), c(500, 2100), c(0, 2100), c(0, -50)))),
      crs = crs
    )
  )

  out <- roads_by_epoch(dated, c(2005L, 2010L), study_area)
  total <- function(e) {
    rows <- if (is.na(e)) is.na(out$epoch) else out$epoch %in% e
    c(km = sum(out$km[rows]), dated = sum(out$km_dated[rows]), present = sum(out$km_present[rows]))
  }

  expect_equal(total(NA), c(km = 2.5, dated = 0.5, present = 2.5))
  expect_equal(total(2005L), c(km = 2.5, dated = 0.5, present = 2.0))
  expect_equal(total(2010L), c(km = 2.5, dated = 0.5, present = 2.5))
})

test_that("the capture year is the UTC year, whatever the session time zone", {
  withr::local_timezone("America/Vancouver")
  roads <- test_roads()
  ## as read from the layer: midnight UTC, no time zone attribute
  roads$CAPTURE_DATE <- as.POSIXct(rep("2006-01-01", 5), tz = "UTC")
  attr(roads$CAPTURE_DATE, "tzone") <- ""

  dated <- date_roads(roads, test_ften())

  expect_identical(dated$capture_year, rep(2006L, 5))
  ## road 1: award 2008, captured 2006 -- not present at 2005
  expect_false(road_present_at(dated$award_year[1], dated$capture_year[1], 2005L))
  expect_identical(capture_year(as.Date("2006-01-01")), 2006L)
  expect_identical(capture_year("2006-01-01"), 2006L)
})

test_that("the matched share is a share of length, not of sample points", {
  ## a 600 m main line, unmatched, and thirteen 30 m spurs, matched: under 6% of the length
  spurs <- lapply(seq_len(13), function(i) rbind(c(i * 40, 1000), c(i * 40, 1030)))
  roads <- sf::st_sf(
    CAPTURE_DATE = as.POSIXct("2020-01-01", tz = "UTC"),
    geometry = sf::st_sfc(
      sf::st_multilinestring(c(list(rbind(c(0, 0), c(600, 0))), spurs)),
      crs = crs
    )
  )
  ften <- sf::st_sf(
    AWARD_DATE = as.Date("2010-01-01"),
    geometry = sf::st_sfc(line(0, 1015, 600, 1015), crs = crs)
  )

  dated <- date_roads(roads, ften)

  expect_equal(dated$award_share, 390 / 990)
  expect_identical(dated$award_year, NA_integer_)
})

test_that("date_roads() keeps rows aligned through empty and mixed geometries", {
  roads <- sf::st_sf(
    CAPTURE_DATE = as.POSIXct(rep("2020-01-01", 3), tz = "UTC"),
    geometry = sf::st_sfc(
      sf::st_linestring(),
      sf::st_geometrycollection(list(
        line(0, 0, 1000, 0),
        sf::st_point(c(1000, 0))
      )),
      line(0, 500, 1000, 500),
      crs = crs
    )
  )
  ften <- sf::st_sf(
    AWARD_DATE = as.Date("2010-01-01"),
    geometry = sf::st_sfc(line(0, 5, 1000, 5), crs = crs)
  )

  dated <- date_roads(roads, ften)

  expect_identical(dated$award_year, c(NA, 2010L, NA))
  expect_equal(dated$award_share, c(0, 1, 0))
})

test_that("a junction alone does not date a short road", {
  ## a 30 m spur ending on a section: its one sample point is inside the 20 m buffer
  roads <- sf::st_sf(
    CAPTURE_DATE = as.POSIXct(c("2010-01-01", "2010-01-01"), tz = "UTC"),
    geometry = sf::st_sfc(line(0, 0, 0, 30), line(100, 0, 100, 100), crs = crs)
  )
  ften <- sf::st_sf(
    AWARD_DATE = as.Date("2008-01-01"),
    geometry = sf::st_sfc(line(-50, 30, 50, 30), crs = crs)
  )
  ften2 <- sf::st_sf(
    AWARD_DATE = as.Date("2008-01-01"),
    geometry = sf::st_sfc(line(-50, 30, 50, 30), line(105, 0, 105, 100), crs = crs)
  )

  expect_identical(date_roads(roads, ften)$award_year, c(NA_integer_, NA_integer_))
  ## the 100 m road matched along its length is dated
  expect_identical(date_roads(roads, ften2)$award_year, c(NA_integer_, 2008L))
})

test_that("date_roads() returns every road undated when none has a line part", {
  roads <- sf::st_sf(
    CAPTURE_DATE = as.POSIXct(c("2020-01-01", "2021-01-01"), tz = "UTC"),
    geometry = sf::st_sfc(
      sf::st_geometrycollection(list(sf::st_point(c(0, 0)))),
      sf::st_point(c(10, 10)),
      crs = crs
    )
  )

  expect_warning(dated <- date_roads(roads, test_ften()), "no geometries")

  expect_identical(dated$award_year, c(NA_integer_, NA_integer_))
  expect_identical(dated$capture_year, c(2020L, 2021L))
})

test_that("check_same_roads() stops when the two downloads differ", {
  roads <- test_roads()
  expect_identical(check_same_roads(roads, roads), roads)
  expect_error(check_same_roads(roads[-1, ], roads), "not the same network")
  changed <- roads
  changed$TRANSPORT_LINE_TENURE_TYPE_CODE[2] <- "ftaRP"
  expect_error(check_same_roads(changed, roads), "not the same network")
  ## same count, codes and total length; one road 1 m longer, another 1 m shorter
  moved <- roads
  sf::st_geometry(moved)[1:2] <- sf::st_sfc(line(0, 0, 1001, 0), line(0, 500, 999, 500))
  expect_error(check_same_roads(moved, roads), "not the same network")
})

test_that("date_roads() stops when no FTEN section has an award date", {
  ften <- test_ften()
  ften$AWARD_DATE <- as.Date(NA)
  expect_error(date_roads(test_roads(), ften), "AWARD_DATE")
  expect_error(date_roads(test_roads(), ften[0, ]), "AWARD_DATE")
})

test_that("roads_in_surface() keeps exactly the roads create_roads_railways() keeps", {
  types <- c("RES", "RES", "RES", "LOC", "HWY", "PRP", "X", "RR", NA, "UNK")
  tenures <- c("ftaFSR", "ftaRP", NA, NA, "moti", "ftaRP", NA, NA, NA, NA)
  roads <- sf::st_sf(
    id = seq_along(types),
    TRANSPORT_LINE_TYPE_CODE = types,
    TRANSPORT_LINE_TENURE_TYPE_CODE = tenures,
    geometry = sf::st_sfc(
      lapply(seq_along(types), function(i) line(0, i * 1000, 500, i * 1000)),
      crs = crs
    )
  )
  railways <- sf::st_sf(
    TRACK_NAME = "test",
    geometry = sf::st_sfc(line(0, -1000, 500, -1000), crs = crs)
  )

  kept <- create_roads_railways(roads, railways)

  expect_setequal(stats::na.omit(kept$id), roads$id[roads_in_surface(roads)])
  ## resource roads with no tenure code (id 3) are on the surfaces, as low-use resource roads
  expect_identical(roads$id[roads_in_surface(roads)], c(1L, 2L, 3L, 4L, 5L, 10L))
  expect_identical(kept$Resistance[kept$id %in% 3L], 500)
  expect_identical(kept$SourceWt[kept$id %in% 3L], 0.5)
})
