## CEF beetle events back-dated to the first aerial overview survey year (issue #2). Data year 2025
## throughout, passed explicitly, so a reset in year y leaves a stand 2025 - y years old.

beetle_fixture <- function() {
  tibble::tribble(
    ~case                        , ~DSTRB_HIST                     , ~MRSRD_Y , ~MRSRD_A , ~SIFA , ~survey ,
    "beetle is the latest reset" , "2012_IBM_V_VRI"                ,     2012 , "IBM"    ,    13 ,    2005 ,
    "VRI already younger"        , "2012_IBM_V_VRI"                ,     2012 , "IBM"    ,     8 ,    2005 ,
    "cut after the beetle"       , "2011_IBM_V_VRI,2007_CUT_N_VRI" ,     2007 , "CUT"    ,    18 ,    2004 ,
    "cut now later than beetle"  , "2011_IBM_V_VRI,2008_CUT_N_VRI" ,     2011 , "IBM"    ,    14 ,    2004 ,
    "CEF year already earlier"   , "2002_IBM_V_VRI"                ,     2002 , "IBM"    ,    23 ,    2004 ,
    "no survey match"            , "2012_IBM_V_VRI"                ,     2012 , "IBM"    ,    13 , NA      ,
    "undated, not a reset"       , "NA_IBM_V_VRI"                  , NA       , NA       ,   140 ,    2006 ,
    "two severities"             , "2013_IBM_V_VRI,2009_IBM_L_VRI" ,     2013 , "IBM"    ,    12 ,    2006 ,
    "no beetle"                  , "2010_CUT_N_VRI"                ,     2010 , "CUT"    ,    15 ,    2004
  )
}

test_that("each case back-dates to its closed-form history, MRSRD and age", {
  x <- beetle_fixture()
  out <- backdate_beetle(x, x$survey, data_year = 2025L)

  expect_equal(
    out$DSTRB_HIST,
    c(
      "2005_IBM_V_VRI",
      "2005_IBM_V_VRI",
      "2004_IBM_V_VRI,2007_CUT_N_VRI",
      "2004_IBM_V_VRI,2008_CUT_N_VRI",
      "2002_IBM_V_VRI", ## never moved later
      "2012_IBM_V_VRI",
      "NA_IBM_V_VRI", ## an undated event stays undated
      "2006_IBM_V_VRI,2006_IBM_L_VRI",
      "2010_CUT_N_VRI"
    )
  )
  expect_equal(out$MRSRD_Y, c(2005, 2005, 2007, 2008, 2002, 2012, NA, 2006, 2010))
  expect_equal(out$MRSRD_A, c("IBM", "IBM", "CUT", "CUT", "IBM", "IBM", NA, "IBM", "CUT"))
  ## CEF's own SIFA rule: years since the latest reset, unless VRI has the stand younger
  expect_equal(out$SIFA, c(20, 8, 18, 17, 23, 13, 140, 19, 15))
  expect_equal(out$IBM_SURVEY_Y, as.integer(x$survey))
})

test_that("tokens the parser does not recognise survive the rewrite", {
  x <- data.frame(
    DSTRB_HIST = "2011_IBM_V_VRI,odd token",
    MRSRD_Y = 2011,
    MRSRD_A = "IBM",
    SIFA = 14
  )
  expect_warning(
    out <- backdate_beetle(x, 2004L, data_year = 2025L),
    "not of the form"
  )
  expect_equal(out$DSTRB_HIST, "2004_IBM_V_VRI,odd token")
})

test_that("the survey year comes from polygons overlapping in an area, earliest first", {
  sq <- function(x0, y0, w = 10) {
    sf::st_polygon(list(cbind(x0 + c(0, w, w, 0, 0), y0 + c(0, 0, w, w, 0))))
  }
  crs <- sf::st_crs(3005)
  fd <- sf::st_sf(
    DSTRB_HIST = c("2012_IBM_V_VRI", "2012_IBM_V_VRI", "2012_IBM_V_VRI", "2010_CUT_N_VRI"),
    geometry = sf::st_sfc(sq(0, 0), sq(100, 0), sq(200, 0), sq(300, 0), crs = crs)
  )
  survey <- sf::st_sf(
    CAPTURE_YEAR = c(2006L, 2004L, 2003L, 2001L, 2002L),
    geometry = sf::st_sfc(
      sq(5, 5), ## overlaps stand 1
      sq(-5, -5), ## overlaps stand 1, earlier
      sq(110, 0), ## shares only an edge with stand 2
      sq(205, 5, 1), ## inside stand 3
      sq(300, 0), ## covers stand 4, which has no beetle event
      crs = crs
    )
  )
  expect_equal(first_survey_year(fd, survey), c(2004L, NA, 2001L, NA))
})

test_that("a back-dated beetle event lets the Landsat merge drop the same kill", {
  ## the motivating case: Landsat sees the kill in 2005, CEF records it at the 2012 survey. Before
  ## back-dating, CEF's event is outside the duplicate window and both are kept.
  x <- data.frame(
    DSTRB_HIST = "2012_IBM_V_VRI",
    MRSRD_Y = 2012,
    MRSRD_A = "IBM",
    SIFA = 13,
    RESET_HIST = "2005_INS_H_LS"
  )
  before <- apply_landsat_resets(x, data_year = 2025L)
  expect_equal(before$DSTRB_HIST, "2012_IBM_V_VRI,2005_INS_H_LS")

  after <- apply_landsat_resets(backdate_beetle(x, 2004L, data_year = 2025L), data_year = 2025L)
  expect_equal(after$DSTRB_HIST, "2004_IBM_V_VRI")
  expect_equal(after$MRSRD_Y, 2004)
  expect_equal(after$SIFA, 21)
})

test_that("an undated beetle event stays undated, so it cannot suppress a Landsat kill", {
  ## CEF does not count an undated event as a reset (MRSRD_Y is NA, SIFA from VRI). Dating it would
  ## make the Landsat merge and the back-cast read it as one, while MRSRD and SIFA still say not.
  x <- data.frame(
    DSTRB_HIST = "NA_IBM_V_VRI",
    MRSRD_Y = NA_real_,
    MRSRD_A = NA_character_,
    SIFA = 140,
    RESET_HIST = "2007_INS_H_LS"
  )
  dated <- backdate_beetle(x, 2006L, data_year = 2025L)
  expect_equal(dated$DSTRB_HIST, "NA_IBM_V_VRI")
  expect_identical(latest_reset(dated$DSTRB_HIST, 2010L, cef_reset_rule()), NA_integer_)

  out <- apply_landsat_resets(dated, data_year = 2025L)
  expect_equal(out$MRSRD_Y, 2007)
  expect_equal(out$SIFA, 18)
})

test_that("MRSRD moves only with a dated beetle event at that year", {
  ## a row whose MRSRD names beetle but whose only beetle token is undated: nothing in the history
  ## moves, so MRSRD and SIFA must not either
  x <- data.frame(DSTRB_HIST = "NA_IBM_V_VRI", MRSRD_Y = 2012, MRSRD_A = "IBM", SIFA = 13)
  out <- backdate_beetle(x, 2005L, data_year = 2025L)
  expect_equal(out$DSTRB_HIST, "NA_IBM_V_VRI")
  expect_equal(out$MRSRD_Y, 2012)
  expect_equal(out$SIFA, 13)
})
