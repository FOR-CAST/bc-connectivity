## Roads by epoch (issue #16).
##
## The Cariboo consolidated roads layer records today's network and has no construction date. The
## best available date is the award date of a forest tenure road permit or Forest Service road
## section (FTEN) lying on the same alignment, which covers roughly a third of road length. So:
##
## - a road is dated by the earliest FTEN award along it, when at least half its length lies within
##   `tolerance` of an awarded section (the roads must be the network the current condition used;
##   see `check_same_roads()`);
## - a dated road is dropped from an epoch only if both its award and its capture are after the
##   epoch -- a road digitised by the epoch existed by then, whatever the award says (the award
##   postdates the capture on 14-22% of matched length);
## - every undated road is kept in every epoch.
##
## Road-driven change in the series is therefore a lower bound, coming mostly from road permits.

## FTEN road sections, for their award dates; <https://catalogue.data.gov.bc.ca/dataset/forest-tenure-road-section-lines>
##
## Fetched over the whole rectangle the roads are cropped to (see `get_roads_with_capture()`), plus
## a margin wider than the matching tolerance, so that roads in the rectangle's corners outside the
## buffered study area can be dated too.
get_ften_road_sections <- function(studyAreaLCC, rasterToMatch, margin = 100) {
  aoi <- sf::st_bbox(studyAreaLCC) |>
    sf::st_as_sfc() |>
    sf::st_buffer(margin) |>
    sf::st_transform(3005) |>
    sf::st_bbox() |>
    sf::st_as_sfc()
  get_bcdata(
    id = "243c94a1-f275-41dc-bc37-91d8a2b26e10", ## WHSE_FOREST_TENURE.FTEN_ROAD_SECTION_LINES_SVW
    select_cols = c("AWARD_DATE", "LIFE_CYCLE_STATUS_CODE"),
    studyArea = sf::st_sf(geometry = aoi),
    rasterToMatch = rasterToMatch
  )
}

## The same download as `get_roads()`, keeping `CAPTURE_DATE`. A separate function so that
## `get_roads()`, and with it the current condition, is not invalidated.
get_roads_with_capture <- function(studyAreaLCC, rasterToMatch) {
  with_retries(function() bcdata::bcdc_get_data("ef431656-44d2-4a16-9e0e-a14d934bb281")) |>
    dplyr::select(TRANSPORT_LINE_TYPE_CODE, TRANSPORT_LINE_TENURE_TYPE_CODE, CAPTURE_DATE) |>
    sf::st_set_agr("constant") |>
    sf::st_transform(terra::crs(rasterToMatch)) |>
    sf::st_crop(studyAreaLCC) |>
    drop_download_stamp()
}

## Stop if the roads downloaded for the epochs are not the network the current condition was built
## from: the provincial layer can change between the two downloads, and any difference would show up
## as road change between the current condition and every epoch. Compares feature count, codes,
## and each feature's length to the centimetre (finer would trip on differences between GEOS/PROJ
## builds), so it misses only an edit that keeps all three.
check_same_roads <- function(roads_with_capture, roads) {
  summary <- function(x) {
    list(
      n = nrow(x),
      types = table(x$TRANSPORT_LINE_TYPE_CODE, x$TRANSPORT_LINE_TENURE_TYPE_CODE, useNA = "ifany"),
      lengths = sort(round(as.numeric(sf::st_length(x)), 2))
    )
  }
  a <- summary(roads_with_capture)
  b <- summary(roads)
  if (a$n != b$n || !identical(a$types, b$types) || !identical(a$lengths, b$lengths)) {
    stop(
      sprintf(
        "`roads` (%d features, %.1f km) and `roads_with_capture` (%d, %.1f km) are not the same network: the roads layer changed between their downloads. Rebuild the older of the two (`targets::tar_invalidate()`); rebuilding `roads` changes the current condition.",
        b$n,
        sum(b$lengths) / 1000,
        a$n,
        sum(a$lengths) / 1000
      ),
      call. = FALSE
    )
  }
  roads_with_capture
}

## The year of a capture date. `CAPTURE_DATE` is midnight UTC with no time zone attribute, so
## `format()` alone would print it in the session's time zone and put 1 January in the year before.
capture_year <- function(x) {
  x <- if (inherits(x, "POSIXt")) format(x, "%Y", tz = "UTC") else format(as.Date(x), "%Y")
  as.integer(x)
}

#' Date roads by the award of the tenured road sections they follow
#'
#' Each road is sampled at regular points about `spacing` apart (at least one per line part); each
#' point takes the earliest award date among FTEN sections within `tolerance`, and stands for its
#' share of the road's length.
#'
#' @param roads `sf` lines with `CAPTURE_DATE`
#' @param ften `sf` lines with `AWARD_DATE`, in the same CRS
#' @param tolerance,spacing metres
#' @param min_share minimum share of a road's length that must match for the road to be dated
#' @param min_matched minimum matched length, metres, for the road to be dated; at twice `tolerance`,
#'   a section that only meets the road at a junction cannot date it on its own
#'
#' @returns `roads` with `award_year`, `award_share` (share of length matched) and
#'   `capture_year`; `award_year` is `NA` for undated roads
date_roads <- function(
  roads,
  ften,
  tolerance = 20,
  spacing = 50,
  min_share = 0.5,
  min_matched = 2 * tolerance
) {
  stopifnot(sf::st_crs(roads) == sf::st_crs(ften))

  ## a renamed column or an empty download would otherwise leave every road undated, and every
  ## epoch identical to the current network, without an error
  if (!"AWARD_DATE" %in% names(ften) || all(is.na(ften$AWARD_DATE))) {
    stop("No FTEN road section has an `AWARD_DATE`; check the download.", call. = FALSE)
  }
  ften <- ften[!is.na(ften$AWARD_DATE), ]
  award <- as.integer(format(as.Date(ften$AWARD_DATE), "%Y"))

  ## One row per single linestring, remembering the road it came from. A crop can leave points or
  ## collections where a road touches the edge, and an empty line crashes `st_line_sample()`, so
  ## only non-empty line parts go on.
  parts <- sf::st_sf(road_id = seq_len(nrow(roads)), geometry = sf::st_geometry(roads)) |>
    sf::st_set_agr("constant") |>
    sf::st_zm()
  parts <- parts[!sf::st_is_empty(parts), ]
  if (any(sf::st_geometry_type(parts) == "GEOMETRYCOLLECTION")) {
    parts <- sf::st_collection_extract(parts, "LINESTRING")
  }
  parts <- parts[sf::st_geometry_type(parts) %in% c("LINESTRING", "MULTILINESTRING"), ] |>
    sf::st_cast("MULTILINESTRING") |>
    sf::st_cast("LINESTRING")
  parts <- parts[!sf::st_is_empty(parts), ]
  roads$capture_year <- capture_year(roads$CAPTURE_DATE)
  if (nrow(parts) == 0L) {
    roads$award_share <- rep(0, nrow(roads))
    roads$award_year <- rep(NA_integer_, nrow(roads))
    return(roads)
  }
  len <- as.numeric(sf::st_length(parts))
  n <- pmax(1L, round(len / spacing))

  ## each point carries its road and its share of the part's length
  pts <- sf::st_sf(
    road_id = parts$road_id,
    w = len / n,
    geometry = sf::st_line_sample(sf::st_geometry(parts), n = n)
  ) |>
    sf::st_set_agr("constant") |>
    sf::st_cast("POINT")

  ## Intersecting the buffered sections uses GEOS's spatial index; `st_is_within_distance()` on
  ## projected data compares every pair (280 s against 4.5 s for 17,000 points), and the buffer's
  ## arc approximation moves the 20 m edge by centimetres.
  hits <- sf::st_intersects(sf::st_geometry(pts), sf::st_buffer(sf::st_geometry(ften), tolerance))
  pt_award <- vapply(
    hits,
    function(i) if (length(i)) min(award[i]) else NA_integer_,
    integer(1)
  )

  road <- factor(pts$road_id, levels = seq_len(nrow(roads)))
  matched <- tapply(pts$w * !is.na(pt_award), road, sum)
  total <- tapply(pts$w, road, sum)
  share <- as.numeric(matched / total)
  share[!is.finite(share)] <- 0 ## no line parts, or only zero-length ones
  earliest <- suppressWarnings(tapply(pt_award, road, min, na.rm = TRUE))
  earliest[!is.finite(earliest)] <- NA

  roads$award_share <- share
  dated <- share >= min_share & as.numeric(matched) > min_matched
  dated[is.na(dated)] <- FALSE
  roads$award_year <- ifelse(dated, as.integer(earliest), NA_integer_)
  roads
}

## Whether a road is present at `epoch`: undated roads always are; dated ones unless both the award
## and the capture are after it.
road_present_at <- function(award_year, capture_year, epoch) {
  after_award <- !is.na(award_year) & award_year > epoch
  after_capture <- is.na(capture_year) | capture_year > epoch
  !(after_award & after_capture)
}

roads_at_epoch <- function(roads_dated, epoch) {
  roads_dated[road_present_at(roads_dated$award_year, roads_dated$capture_year, epoch), ]
}

## Which roads `create_roads_railways()` puts on the resistance and source surfaces: resource roads
## with a tenure code, and the types in its lookup. Its filters drop everything else, including
## resource roads with no tenure code (`!= "ftaFSR"` is `NA` for them). Kept in step with it by a
## test.
roads_in_surface <- function(roads) {
  type <- roads$TRANSPORT_LINE_TYPE_CODE
  tenure <- roads$TRANSPORT_LINE_TENURE_TYPE_CODE
  surface_types <- c("HWY", "AC", "LOC", "REC", "DRV", "TRL", "TRS", "OTH", "UNK")
  (type %in% "RES" & !is.na(tenure)) | type %in% surface_types
}

#' Road length present at each epoch, by type and tenure
#'
#' Within the unbuffered study area, and only the roads that reach the resistance and source
#' surfaces ([roads_in_surface()]). Lengths are planar, in the project CRS, so about 1% below
#' ground length at these latitudes.
#'
#' @returns data frame: `epoch`, `TRANSPORT_LINE_TYPE_CODE`, `TRANSPORT_LINE_TENURE_TYPE_CODE`,
#'   `award_year`, `km`, `km_dated`, `km_present`; `epoch` is `NA` for the current network, and
#'   `award_year` is `NA` for undated roads
roads_by_epoch <- function(roads_dated, epochs, studyArea) {
  roads <- roads_dated[roads_in_surface(roads_dated), ] |>
    sf::st_set_agr("constant") |>
    sf::st_intersection(sf::st_geometry(sf::st_transform(studyArea, sf::st_crs(roads_dated))))
  roads$km <- as.numeric(sf::st_length(roads)) / 1000
  df <- sf::st_drop_geometry(roads)

  one <- function(epoch) {
    present <- if (is.na(epoch)) {
      rep(TRUE, nrow(df))
    } else {
      road_present_at(df$award_year, df$capture_year, epoch)
    }
    df |>
      dplyr::mutate(present = present, dated = !is.na(award_year)) |>
      dplyr::summarise(
        km_dated = sum(km[dated]),
        km_present = sum(km[present]),
        km = sum(km), ## last: it replaces `km` for anything after it
        .by = c(TRANSPORT_LINE_TYPE_CODE, TRANSPORT_LINE_TENURE_TYPE_CODE, award_year)
      ) |>
      dplyr::relocate(km, .before = km_dated) |>
      dplyr::mutate(epoch = epoch, .before = 1)
  }
  dplyr::bind_rows(lapply(c(NA_integer_, epochs), one))
}

write_roads_by_epoch <- function(x, dst) {
  dir.create(dirname(dst), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(x, dst, row.names = FALSE)
  dst
}
