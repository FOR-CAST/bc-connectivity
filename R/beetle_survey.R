## Beetle events back-dated to the aerial overview survey (issue #2, decided 2026-12-03).
##
## CEF dates beetle (`IBM`) events by the year of the survey or photo interpretation that recorded
## them, not the year of attack (CEF Forest Disturbance 2024 documentation, Notes, p. 11), and every
## one carries source `VRI`. Against the provincial aerial overview survey (AOS) the lag is a median
## of 6-8 years and grows with the CEF year: the survey first mapped mountain pine beetle across
## these districts in 2003-2007, while CEF's years run 2003-2017. More than half the beetle area in
## each district is over five years late, so a beetle kill fell one or two epochs late, and the
## Landsat insect events -- dropped as duplicates only within two years of a CEF reset -- were kept
## beside the CEF events that record the same kill.
##
## Each dated CEF beetle event therefore takes the first year the survey mapped mountain pine beetle
## anywhere in its polygon (1995 on), or keeps its own year where that is earlier or the survey has
## no match (1-6% of the area). The rewrite is done once, on the whole CEF layer as it is saved, so
## the current condition and every epoch read the same record. The first survey year is when attack
## was first seen nearby; some stands will be dated a few years early. Undated events (`NA_IBM_`)
## stay undated: CEF does not count them as resets, and neither does anything downstream.

## The AOS release this pipeline is built against: the catalogue's full download of the Pest
## Infestation Polygons, 1959 on. The URL always serves the latest release, so a fetch stops if the
## file there is not the one pinned here. Update this deliberately, and state the effect on results
## when you do.
AOS_SURVEY <- list(
  url = paste0(
    "https://pub.data.gov.bc.ca/datasets/450b67bb-02d5-4526-8bc0-ac7924125a1e/",
    "pest_infestation_poly.zip"
  ),
  dir = file.path("AOS", "20260603"),
  zip = "pest_infestation_poly.zip",
  gdb = "pest_infestation_poly.gdb",
  layer = "pest_infestation_poly",
  last_modified = "Wed, 03 Jun 2026 19:59:13 GMT"
)

## The `Last-Modified` the server gives for `url`. A ranged GET, because the server answers HEAD
## with 404.
remote_last_modified <- function(url) {
  h <- curl::new_handle(range = "0-0", failonerror = TRUE)
  res <- curl::curl_fetch_memory(url, handle = h)
  hdr <- curl::parse_headers_list(res$headers)
  hdr[["last-modified"]] %||% NA_character_
}

#' Fetch and extract the pinned aerial overview survey
#'
#' Shared by every district, so it uses the same lock and atomic download as
#' [prefetch_shared_inputs()]; the geodatabase is extracted beside the zip and renamed into place.
#' Nothing is fetched when the geodatabase is already there.
#'
#' @param dest_dir directory for the shared downloads, i.e. `district_path("download", district)`.
#' @param release a list like [AOS_SURVEY].
#'
#' @returns path to the extracted geodatabase.
fetch_beetle_survey <- function(dest_dir, release = AOS_SURVEY) {
  dir <- file.path(dest_dir, release$dir)
  gdb <- file.path(dir, release$gdb)
  if (dir.exists(gdb)) {
    return(gdb)
  }

  fs::dir_create(dir)
  lock_dir <- file.path(dir, ".fetch.lock")
  shared_lock_acquire(lock_dir)
  on.exit(unlink(lock_dir, recursive = TRUE), add = TRUE)
  if (dir.exists(gdb)) {
    return(gdb)
  }

  zip <- file.path(dir, release$zip)
  if (!file.exists(zip)) {
    served <- remote_last_modified(release$url)
    if (!identical(served, release$last_modified)) {
      stop(
        "the BC Data Catalogue now serves the aerial overview survey dated ",
        served,
        ", but this pipeline is built against the release dated ",
        release$last_modified,
        ". Update `AOS_SURVEY` (R/beetle_survey.R) once the change has been reviewed.",
        call. = FALSE
      )
    }
    download_atomic(
      release$url,
      zip,
      validate = function(p) {
        !inherits(try(utils::unzip(p, list = TRUE), silent = TRUE), "try-error")
      }
    )
  }

  staging <- file.path(dir, paste0(".extract-", Sys.getpid()))
  on.exit(unlink(staging, recursive = TRUE), add = TRUE)
  fs::dir_create(staging)
  archive::archive_extract(zip, dir = staging)
  if (!file.rename(file.path(staging, release$gdb), gdb)) {
    stop("could not move the extracted aerial overview survey into place", call. = FALSE)
  }
  gdb
}

#' Mountain pine beetle as mapped by the aerial overview survey
#'
#' Every severity, from `since` to the CEF data year, over the study area's bounding box.
#'
#' @param gdb path from [fetch_beetle_survey()].
#' @param studyArea `sf` polygon(s) whose bounding box limits the read.
#' @param rasterToMatch raster whose CRS the result is projected to.
#' @param since first survey year kept; 1995, the first epoch.
#' @param data_year last survey year kept.
#' @param layer layer name in `gdb`.
#'
#' @returns `sf` polygons with `CAPTURE_YEAR`.
get_beetle_survey <- function(
  gdb,
  studyArea,
  rasterToMatch,
  since = 1995L,
  data_year = cef_forest_disturbance()$data_year,
  layer = AOS_SURVEY$layer
) {
  bbox <- sf::st_transform(sf::st_as_sfc(create_bbox(studyArea)), 3005)
  sql <- sprintf(
    paste(
      "SELECT CAPTURE_YEAR FROM %s",
      "WHERE PEST_SPECIES_CODE = 'IBM' AND CAPTURE_YEAR >= %d AND CAPTURE_YEAR <= %d"
    ),
    layer,
    as.integer(since),
    as.integer(data_year)
  )
  sf::st_read(gdb, query = sql, wkt_filter = sf::st_as_text(bbox), quiet = TRUE) |>
    sf::st_make_valid() |>
    spatialutils::keep_polygons() |>
    sf::st_transform(terra::crs(rasterToMatch))
}

## The first survey year whose polygon overlaps each row of `fd` in an area -- edges and points that
## merely touch do not count -- for rows with a beetle event; NA elsewhere and where none overlaps.
first_survey_year <- function(fd, survey) {
  out <- rep(NA_integer_, nrow(fd))
  ibm <- which(grepl("_IBM_", fd$DSTRB_HIST, fixed = TRUE))
  if (length(ibm) == 0L || nrow(survey) == 0L) {
    return(out)
  }

  survey <- sf::st_transform(survey, sf::st_crs(fd))
  hits <- sf::st_relate(fd[ibm, ], survey, pattern = "2********")
  yr <- as.integer(survey$CAPTURE_YEAR)
  out[ibm] <- vapply(
    hits,
    function(j) if (length(j)) min(yr[j]) else NA_integer_,
    integer(1)
  )
  out
}

#' Move CEF beetle events back to the first survey year
#'
#' Per row, every dated `IBM` event in `DSTRB_HIST` takes the earlier of its own year and
#' `survey_year`. An undated event is left undated: CEF does not count it as a reset, and a date
#' here would make the Landsat merge and the back-cast read it as one while `MRSRD_*` and `SIFA`
#' say not. Where CEF's most recent stand-replacing disturbance (`MRSRD_*`) is a dated beetle event
#' that moves, it moves with it -- unless another stand-replacing event in the history now falls
#' between the two years, which then becomes the most recent. `SIFA` follows `MRSRD_Y` wherever CEF
#' had set it from it (`SIFA == data_year - MRSRD_Y`); where VRI had the stand younger, it is kept.
#'
#' @param x data frame with `DSTRB_HIST`, `MRSRD_Y`, `MRSRD_A` and `SIFA`.
#' @param survey_year integer per row of `x`, from [first_survey_year()]; NA leaves a row alone.
#' @param data_year year the CEF release's ages are counted to.
#' @param reset_rule CEF's stand-replacing agent and severity combinations.
#'
#' @returns `x` with those columns rewritten and `IBM_SURVEY_Y` (= `survey_year`) added.
backdate_beetle <- function(
  x,
  survey_year,
  data_year = cef_forest_disturbance()$data_year,
  reset_rule = cef_reset_rule()
) {
  stopifnot(length(survey_year) == nrow(x))
  x$IBM_SURVEY_Y <- as.integer(survey_year)
  rows <- which(!is.na(survey_year) & grepl("_IBM_", x$DSTRB_HIST, fixed = TRUE))
  if (length(rows) == 0L) {
    return(x)
  }

  ## the history, token by token, so tokens the parser does not recognise survive untouched
  tokens <- strsplit(x$DSTRB_HIST[rows], ",", fixed = TRUE)
  id <- rep(seq_along(tokens), lengths(tokens))
  tok <- unlist(tokens, use.names = FALSE)
  m <- regmatches(tok, regexec("^\\s*([0-9]{4})_IBM_", tok))
  is_ibm <- lengths(m) == 2L
  yr <- suppressWarnings(as.integer(vapply(m[is_ibm], `[`, character(1), 2L)))
  s <- survey_year[rows][id[is_ibm]]
  ## rows whose `MRSRD_Y` is one of their dated beetle events, the only ones whose MRSRD may move
  dated_mrsrd <- seq_along(rows) %in% id[is_ibm][yr == x$MRSRD_Y[rows][id[is_ibm]]]
  new_yr <- pmin(yr, s)
  ## `sub()` takes one replacement, so the year is cut off and the new one pasted on
  tok[is_ibm] <- paste0(new_yr, sub("^\\s*[0-9]{4}", "", tok[is_ibm]))
  x$DSTRB_HIST[rows] <- vapply(split(tok, id), paste, character(1), collapse = ",")

  ## CEF's latest reset, where it is a beetle event that has moved
  old <- x$MRSRD_Y[rows]
  s <- survey_year[rows]
  moved <- which(x$MRSRD_A[rows] %in% "IBM" & dated_mrsrd & !is.na(old) & old > 0 & s < old)
  if (length(moved) == 0L) {
    return(x)
  }
  r <- rows[moved]

  ## another reset now later than the beetle event, but no later than CEF's reset was
  ev <- parse_disturbance_history(x$DSTRB_HIST[r])
  ev <- ev[
    ev$agent != "IBM" &
      !is.na(ev$year) &
      (ev$agent %in% reset_rule | paste(ev$agent, ev$severity, sep = "_") %in% reset_rule),
    ,
    drop = FALSE
  ]
  ev <- ev[ev$year > s[moved][ev$id] & ev$year <= old[moved][ev$id], , drop = FALSE]
  ev <- ev[order(ev$id, -ev$year), , drop = FALSE]
  ev <- ev[!duplicated(ev$id), , drop = FALSE]

  new_y <- s[moved]
  new_a <- rep("IBM", length(moved))
  new_y[ev$id] <- ev$year
  new_a[ev$id] <- ev$agent

  from_reset <- !is.na(x$SIFA[r]) & x$SIFA[r] == data_year - old[moved]
  x$SIFA[r[from_reset]] <- data_year - new_y[from_reset]
  x$MRSRD_Y[r] <- new_y
  x$MRSRD_A[r] <- new_a
  x
}

## `backdate_beetle()` on the CEF layer as read by `get_forest_disturbance()`.
backdate_beetle_events <- function(fd, survey) {
  x <- backdate_beetle(sf::st_drop_geometry(fd), first_survey_year(fd, survey))
  for (col in c("DSTRB_HIST", "MRSRD_Y", "MRSRD_A", "SIFA", "IBM_SURVEY_Y")) {
    fd[[col]] <- x[[col]]
  }
  fd
}
