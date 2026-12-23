## Disturbance sizes and the Omniscape radii they set (issue #29, decided 2026-12-04).
##
## The moving-window radii are tied to the size of the disturbances that fragment old forest --
## harvest, fire and insect mortality -- rather than to a quantile of patch distances. Size is the
## maximum (Feret) length of each stand-replacing event: polygons of one agent in one year that
## touch, even at a corner, are one event, and its length is the longest straight line across it.

## Agents as they are grouped in the size figure.
disturbance_agent_groups <- function() {
  c(CUT = "Harvest", BRN = "Fire", IBM = "Insects", INS = "Insects")
}

## Longest straight-line distance across each geometry of `v`, in map units: the largest distance
## between two vertices of its convex hull.
feret_length <- function(v) {
  if (nrow(v) == 0L) {
    return(numeric(0))
  }
  v$feret_uid <- seq_len(nrow(v))
  h <- terra::hull(v, type = "convex", by = "feret_uid")
  g <- terra::geom(h)
  xy <- split(as.data.frame(g[, c("x", "y")]), g[, "geom"])
  len <- vapply(
    xy[as.character(seq_len(nrow(h)))],
    function(p) if (nrow(p) < 2L) 0 else max(stats::dist(as.matrix(p))),
    numeric(1)
  )
  ## one hull per group; put each back on the row it came from
  out <- numeric(nrow(v))
  out[h$feret_uid] <- len
  out
}

## Group the parts of `d` that touch, even at a single point, into one multipart geometry each.
## Parts of a dissolve only meet at points, since parts sharing an edge are merged by it; joining
## them matches the 8-connected sieve that made the Landsat polygons (`landsat_reset_polygons()`),
## where pixels touching at a corner are one clump.
join_corner_contacts <- function(d) {
  if (nrow(d) < 2L) {
    return(d)
  }
  nb <- sf::st_intersects(sf::st_as_sf(d))
  d$part <- igraph::components(igraph::graph_from_adj_list(nb, mode = "all"))$membership
  if (!anyDuplicated(d$part)) {
    return(d[, "part"])
  }
  terra::aggregate(d[, "part"], by = "part", dissolve = FALSE)
}

## One row per event: each agent and year in `hist` dissolved and split into connected pieces,
## pieces touching at a corner counting as connected. `v` holds the polygons, `hist` their
## comma-separated event tokens (see `parse_disturbance_history()`), and `keep` filters the parsed
## events.
disturbance_event_lengths <- function(v, hist, source, keep = function(ev) rep(TRUE, nrow(ev))) {
  ev <- parse_disturbance_history(hist)
  ev <- ev[!is.na(ev$year), , drop = FALSE]
  ev <- ev[keep(ev), , drop = FALSE]

  out <- lapply(split(ev, paste(ev$agent, ev$year)), function(e) {
    p <- v[unique(e$id)]
    p$grp <- 1L
    d <- terra::aggregate(terra::buffer(p, 0), by = "grp", dissolve = TRUE) |>
      terra::disagg() |>
      join_corner_contacts()
    inside <- terra::crds(terra::centroids(d, inside = TRUE))
    data.frame(
      source = source,
      agent = e$agent[1],
      year = e$year[1],
      area_ha = terra::expanse(d, transform = FALSE) / 1e4,
      feret_m = feret_length(d),
      x = inside[, "x"],
      y = inside[, "y"]
    )
  })
  out <- do.call(rbind, out)
  if (is.null(out)) {
    out <- data.frame(
      source = character(0),
      agent = character(0),
      year = integer(0),
      area_ha = numeric(0),
      feret_m = numeric(0),
      x = numeric(0),
      y = numeric(0)
    )
  }
  rownames(out) <- NULL
  out
}

#' Lengths of stand-replacing disturbance events in a district
#'
#' Events come from the CEF layer, as saved by the pipeline (beetle events back-dated), restricted
#' to the agent and severity combinations CEF counts as stand-replacing, and from the Landsat fire
#' and insect resets. An event is kept if a point inside it falls in the district's unbuffered
#' boundary: the layers reach into the buffer, so an event near a shared boundary would otherwise
#' be counted in both districts, and this way it is counted once. The layers reach only 15 km
#' past the boundary, so an event longer than that can be cut short at the buffer's edge, and two
#' districts' copies of it cut differently can then put its inside point in both or in neither.
#' That touches only the longest fires and insect outbreaks, far above the 95th percentiles.
#'
#' The Landsat events are all of them, including those `apply_landsat_resets()` later drops as
#' duplicates of a CEF event. That matters for the fire and insect panels of the figure, not for the
#' radius, which harvest sets and harvest comes from CEF alone.
#'
#' @param cef_gpkg,resets_gpkg paths to the district's `forest_disturbance.gpkg` and
#'   `landsat_resets.gpkg`.
#' @param study_area the district's unbuffered boundary, any CRS.
#' @param reset_rule CEF's stand-replacing agent and severity combinations.
#'
#' @returns data frame, one row per event: `source`, `agent`, `year`, `area_ha` (planar),
#'   `feret_m`, and `x`, `y`, a point inside the event in the layers' CRS.
disturbance_lengths <- function(cef_gpkg, resets_gpkg, study_area, reset_rule = cef_reset_rule()) {
  is_reset <- function(ev) {
    ev$agent %in% reset_rule | paste(ev$agent, ev$severity, sep = "_") %in% reset_rule
  }

  cef <- terra::vect(cef_gpkg)[, "DSTRB_HIST"]
  out <- disturbance_event_lengths(cef, cef$DSTRB_HIST, "CEF", keep = is_reset)
  crs <- terra::crs(cef)
  rm(cef)

  ls <- terra::vect(resets_gpkg)[, "RESET_HIST"]
  out <- rbind(out, disturbance_event_lengths(ls, ls$RESET_HIST, "Landsat"))
  rm(ls)

  sa <- terra::project(terra::vect(study_area), crs)
  pts <- terra::vect(out[, c("x", "y")], geom = c("x", "y"), crs = crs)
  out[terra::is.related(pts, sa, "intersects"), , drop = FALSE]
}

## Write [disturbance_lengths()] output, creating the directory.
save_disturbance_lengths <- function(x, dst) {
  fs::dir_create(dirname(dst))
  utils::write.csv(x, dst, row.names = FALSE)
  dst
}

#' The local Omniscape radius a set of disturbance lengths gives
#'
#' The largest, over source and agent, of the `prob` quantile of event length, counting events of at
#' least `min_ha`. Not the single largest event: one fire reaches 67 km, longer than the regional
#' window. On the three districts the largest 95th percentile is harvest's.
#'
#' @param x data frame from [disturbance_lengths()], one district or several.
#' @param prob quantile.
#' @param min_ha smallest event counted; smaller ones are mostly overlay slivers and single Landsat
#'   pixels.
#'
#' @returns length in metres, named by the source and agent that set it
local_radius_from_lengths <- function(x, prob = 0.95, min_ha = 1) {
  x <- x[x$area_ha >= min_ha, , drop = FALSE]
  if (nrow(x) == 0L) {
    stop("no disturbance events of at least ", min_ha, " ha", call. = FALSE)
  }
  q <- vapply(
    split(x$feret_m, paste(x$source, x$agent)),
    function(z) stats::quantile(z, prob, names = FALSE),
    numeric(1)
  )
  q[which.max(q)]
}

#' The Omniscape moving-window radii
#'
#' Three radii, evenly spaced on a log scale (issue #29):
#'
#' - **regional**, 50 km, matching previously published studies;
#' - **local**, the largest 95th percentile of stand-replacing disturbance length among the
#'   agents, from [local_radius_from_lengths()] over all three districts' events of 1 ha or more;
#' - **middle**, the geometric mean of the two.
#'
#' The local value is pinned here rather than derived in each district's pipeline: it is measured
#' over all three districts together, and one radius serves every district and epoch so their runs
#' stay comparable. If disturbance data or the length method change, rerun
#' [local_radius_from_lengths()] on the districts' `disturbance_lengths.csv` files and update it.
#'
#' Measured 2026-12-23 on the 2025 CEF release, flattened as the pipeline does, and the Landsat
#' resets: CEF harvest, 2,126 m, with each event counted once in the district holding it. Harvest
#' measured before flattening gives the same value. Beetle events were not back-dated in that
#' measurement; the beetle 95th percentile was 2,020 m.
#'
#' | radius   | metres | px @90 m | px @30 m |
#' | -------- | ------ | -------- | -------- |
#' | regional | 50,000 | 556      | 1667     |
#' | middle   | 10,310 | 115      | 344      |
#' | local    |  2,126 | 24       | 71       |
#'
#' @param local_m local radius in metres.
#' @param regional_m regional radius in metres.
#'
#' @returns named numeric vector in metres: `local`, `middle`, `regional`
omniscape_radii <- function(local_m = 2126, regional_m = 50000) {
  c(local = local_m, middle = sqrt(local_m * regional_m), regional = regional_m)
}

#' Histograms of disturbance length, one panel each for insects, fire and harvest
#'
#' @param x data frame from [disturbance_lengths()].
#' @param dst output PNG path.
#' @param min_ha smallest event shown, as for [local_radius_from_lengths()].
#' @param radii radii in metres to mark, from [omniscape_radii()].
#' @param label title prefix, e.g. the district name.
#'
#' @returns `dst`
plot_disturbance_lengths <- function(
  x,
  dst,
  min_ha = 1,
  radii = omniscape_radii(),
  label = NULL
) {
  x <- x[x$area_ha >= min_ha, , drop = FALSE]
  x$group <- factor(
    disturbance_agent_groups()[x$agent],
    levels = c("Insects", "Fire", "Harvest")
  )
  x <- x[!is.na(x$group), , drop = FALSE]
  marks <- data.frame(radius = names(radii), km = unname(radii) / 1000)

  gg <- ggplot2::ggplot(x, ggplot2::aes(x = feret_m / 1000, fill = source)) +
    ggplot2::geom_histogram(bins = 50, position = "identity", alpha = 0.6) +
    ggplot2::geom_vline(
      data = marks,
      ggplot2::aes(xintercept = km),
      linetype = 2,
      colour = "grey30"
    ) +
    ggplot2::facet_wrap(~group, ncol = 1, scales = "free_y") +
    ggplot2::scale_x_log10() +
    ggplot2::labs(
      x = "Maximum length of disturbance event (km, log scale)",
      y = "Events",
      fill = "Source",
      title = paste(c(label, "Stand-replacing disturbance length"), collapse = ": "),
      caption = paste0(
        "Events of at least ",
        min_ha,
        " ha. Dashed lines: Omniscape radii (",
        paste(format(round(marks$km, 1), nsmall = 1), collapse = ", "),
        " km)."
      )
    ) +
    ggplot2::theme_minimal()

  fs::dir_create(dirname(dst))
  ggplot2::ggsave(filename = dst, plot = gg, width = 8, height = 8)
  dst
}
