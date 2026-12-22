# Multi-district target factories -------------------------------------------------------------

## The pipeline runs once per Natural Resource District, as a pair of `targets` projects: a `prep`
## project ending at the resistance and source-weight rasters, and an `omniscape` project that
## consumes them. `_targets.yaml` names the projects; `TAR_PROJECT` selects one.
##
## The factories exist so there is exactly one definition of each target across all districts.
## Everything that varies by district lives in `R/districts.R` and reaches the targets through the
## `district` target below -- nothing is parameterised by editing a project script, because a
## project script is what drifts.
##
## Why the split (see docs/cariboo-extension-plan.md B2'.1): separate stores firewall by *process*
## rather than by declared capacity, and they contain invalidation -- an unrelated edit upstream
## cannot mark an hours-long Omniscape run stale.

#' District-aware project paths
#'
#' The per-district equivalent of `get_path()`. `Data/raw` is **shared** across districts;
#' `Data/processed` and `Outputs` are per-district and independent.
#'
#' `get_path()` is deliberately not modified to take a district: `targets` hashes function bodies,
#' and every existing target depends on `get_path()`, so changing it would invalidate the entire
#' stored Quesnel pipeline.
#'
#' @param type one of "download", "inputs", "rasters", "omniscape", "outputs", "project",
#'   "figures", "logs", "benchmarks"
#' @param district district key or spec, as [district_spec()]
#'
#' @returns character path, created if it does not exist
#'
#' @export
district_path <- function(type, district) {
  spec <- if (is.list(district)) district else district_spec(district)
  project_dir <- workflowtools::project_path()
  key <- spec$key

  switch(
    type,
    ## shared across districts -- raw provincial layers are district-independent
    download = file.path(project_dir, "Data", "raw") |> fs::dir_create(),
    project = fs::path(project_dir),
    ## per-district
    inputs = file.path(project_dir, "Data", "processed", key) |> fs::dir_create(),
    rasters = file.path(project_dir, "Data", "processed", "rasters", key) |> fs::dir_create(),
    omniscape = file.path(project_dir, "Omniscape", key) |> fs::dir_create(),
    outputs = file.path(project_dir, "Outputs", key) |> fs::dir_create(),
    figures = file.path(project_dir, "Outputs", key, "figures") |> fs::dir_create(),
    ## Run logs and benchmark tables are kept apart from results. They accumulate one file per run
    ## and would otherwise bury the handful of outputs that matter in a directory listing.
    logs = file.path(project_dir, "Outputs", key, "logs") |> fs::dir_create(),
    benchmarks = file.path(project_dir, "Outputs", key, "benchmarks") |> fs::dir_create()
  )
}

#' Targets for one district's data-preparation project
#'
#' @returns list of targets
#'
#' @export
## Route a writer's `dst` into the district's own directory.
##
## The writers in `R/data_prep.R` and `R/rasters.R` resolve their own destination as
## `file.path(get_path(<type>), dst)`, and the raster ones append the resolution to `dst` BEFORE
## prepending that directory. A relative subpath therefore survives both steps and lands
## per-district, without editing any writer -- `targets` hashes function bodies, so editing one
## would invalidate the legacy Quesnel store (100.2 GB, 280.1 h).
##
## Returns the relative subpath, having created the directory the writer will then write into;
## `save_gpkg()` and `terra::writeRaster()` do not create missing parents.
district_dst <- function(district, dst, type = c("inputs", "rasters")) {
  type <- match.arg(type)
  district_path(type, district) ## side effect: creates the directory
  file.path(district$key, dst)
}

## The reading half of `district_dst()`: a layer the prep project has already published, by path.
##
## The prep project writes every one of these with `save_gpkg()` (the `*_gpkg` targets), so the
## omniscape project imports the published file rather than recomputing the layer or keeping a
## second copy of it. That is the same seam `resistance_composite` and `quantiles_*` already cross,
## and `district_dst()` names the same file on the writing side.
##
## Errors when the file is absent instead of handing `targets` a path that does not exist: a
## `format = "file"` target on a missing path fails with a message that names neither the district
## nor the layer, a long way from the fact that dataprep has not been built.
## `dir` defaults to the real location and exists so tests can point it at a temporary one; the
## suite must run in a clone with no `Data/`, which is what CI has.
district_input_layer <- function(district, file, type = c("inputs", "rasters"), dir = NULL) {
  type <- match.arg(type)
  spec <- if (is.list(district)) district else district_spec(district)
  path <- file.path(dir %||% district_path(type, spec), file)

  if (!file.exists(path)) {
    stop(
      "no ",
      file,
      " for district '",
      spec$key,
      "' -- build the dataprep project for it first",
      call. = FALSE
    )
  }

  path
}

## District-aware variants of the writers that hardcode their own filename, and so offer no `dst`
## to route with `district_dst()`. They are added here, rather than edited in place in
## `R/data_prep.R` / `R/patch_stats.R`, so those files keep a zero diff: `targets` hashes function
## bodies, and the legacy Quesnel store depends on the originals.

## The source layer is province-wide, so it is fetched once by `prefetch_shared_inputs()` and
## handed in here rather than downloaded inline. Downloading inline is what made `Data/raw` unsafe
## to share between concurrently running districts; see `R/prefetch.R`.
get_landcover_raster_district <- function(studyArea, district, lcc_tif) {
  dst <- file.path(district_path("rasters", district), paste0(district$key, "_LCC.tif"))

  if (!file.exists(lcc_tif)) {
    stop("landcover source raster not found: ", lcc_tif, call. = FALSE)
  }

  landcover <- terra::rast(lcc_tif)
  studyAreaLCC <- sf::st_transform(studyArea, crs = terra::crs(landcover))

  terra::crop(landcover, studyAreaLCC, mask = TRUE) |>
    terra::writeRaster(dst, datatype = "INT1U", overwrite = TRUE)

  return(dst)
}

## As with the landcover raster: the geodatabase is province-wide, fetched and extracted once by
## `prefetch_shared_inputs()`, and handed in. The original in `R/data_prep.R` downloads and
## extracts inline, and is left untouched -- `targets` hashes function bodies, so editing it would
## invalidate the legacy Quesnel store.
get_human_disturbance_district <- function(studyArea, rasterToMatch, cef_zip) {
  cef_gdb <- file.path(
    dirname(cef_zip),
    "BC_CEF_Human_Disturbance_2023",
    "BC_CEF_Human_Disturbance_2023.gdb"
  )

  if (!file.exists(cef_gdb)) {
    stop("CEF human disturbance geodatabase not found: ", cef_gdb, call. = FALSE)
  }

  studyArea_bbox <- create_bbox(studyArea)

  sf::st_read(
    dsn = cef_gdb,
    layer = "BC_CEF_Human_Disturb_BTM_2023",
    wkt_filter = sf::st_as_text(sf::st_as_sfc(studyArea_bbox))
  ) |>
    sf::st_cast("MULTIPOLYGON", warn = FALSE) |>
    sf::st_make_valid() |>
    sf::st_set_agr("constant") |>
    sf::st_crop(studyArea) |>
    dplyr::select(CEF_DISTURB_GROUP, CEF_DISTURB_SUB_GROUP, CEF_HUMAN_DISTURB_FLAG) |>
    sf::st_transform(terra::crs(rasterToMatch))
}

save_patch_stats_district <- function(stats_df, district) {
  dst <- file.path(district_path("outputs", district), "seral_patch_stats.csv")

  utils::write.csv(x = stats_df, file = dst, row.names = FALSE)

  return(dst)
}

plot_hist_dists_district <- function(dists, type, district) {
  dst <- file.path(
    district_path("figures", district),
    glue::glue("histogram_patch_distances_{type}.png")
  )

  gg <- ggplot2::ggplot(data.frame(dists), ggplot2::aes(x = dists)) +
    ggplot2::geom_histogram(fill = "lightgrey") +
    ggplot2::geom_vline(
      xintercept = c(stats::median(dists), mean(dists)),
      colour = c("blue", "darkred"),
      linetype = 2,
      linewidth = 1.5
    ) +
    ggplot2::annotate(
      "text",
      x = c(stats::median(dists), mean(dists)),
      y = Inf,
      label = c("median", "mean"),
      colour = c("blue", "darkred"),
      angle = 90,
      vjust = 1.5,
      hjust = 1.5
    ) +
    ggplot2::xlab("Interpatch distance") +
    ggplot2::ylab("Frequency") +
    ggplot2::ggtitle(glue::glue("Frequency distribution of {type} interpatch distances")) +
    ggplot2::theme_minimal()

  ggplot2::ggsave(filename = dst, plot = gg, width = 8, height = 6)

  return(dst)
}

#' Interior forest for one tile
#'
#' The untiled `patches_create_interior_forest()` differences every patch against the erase mask,
#' which `patches_create_erase_mask()` leaves as a SINGLE dissolved multipolygon spanning the whole
#' district -- 1.88 Mha on 100 Mile House. Cost is superlinear in mask complexity, so every one of
#' 40,301 erases pays for district-wide geometry.
#'
#' Cropping BOTH sides to a tile shrinks the mask each erase sees to tile size. Measured on 100 Mile
#' House against the stored untiled target: 11,157 s -> 201.8 s sequential (55.3x), with the slowest
#' of 56 tiles at 17.0 s, which is what bounds the wall time once this branches. Output is identical
#' -- 9,969 features either way, area to 7.2e-13 relative.
#'
#' Cropping the mask is safe because the patches are cropped to the same tile: mask geometry outside
#' the tile cannot reach a patch clipped to it.
#'
#' Deliberately does NOT dissolve. Patches cut at a tile seam have to rejoin, and that only happens
#' if the dissolve sees both halves -- so it belongs in `patches_interior_forest_combine()`, after
#' the branches are combined.
#'
#' @returns `SpatVector`, geometry only
patches_create_interior_forest_tile <- function(patches, erase_mask, age_class, tile) {
  age_class <- match.arg(age_class, c("Old", "Mature"))

  aoi <- tidyterra::as_spatvector(tile)
  p <- terra::crop(tidyterra::as_spatvector(patches), aoi)

  ## an empty crop drops every column too, so return before anything reads attributes
  if (nrow(p) == 0L) {
    return(spatialutils::drop_values(p))
  }

  m <- terra::crop(tidyterra::as_spatvector(erase_mask), aoi)

  if (nrow(m) == 0L) {
    return(spatialutils::drop_values(p))
  }

  ## `erase_polygons()` rather than `terra::erase()` -- see the spatial conventions in CLAUDE.md.
  ## Verified identical to the stored target across all 40,301 patches of 100 Mile House.
  spatialutils::erase_polygons(p, m) |>
    spatialutils::repair_geoms() |>
    spatialutils::drop_values()
}

#' Combine the interior-forest tiles and dissolve once
#'
#' The dissolve happens here, not per tile, so patches split at a tile seam are rejoined. Reusing
#' `study_area_tiles` -- the grid the seral layer was built on -- is what makes that exact: that
#' layer already carries vertices lying bit-exactly on these seam coordinates, so re-cutting
#' intersects at existing vertices and the halves abut without a gap.
#'
#' @returns `SpatVector`
patches_interior_forest_combine <- function(tiles, age_class) {
  age_class <- match.arg(age_class, c("Old", "Mature"))

  flag <- switch(age_class, Old = "old_interior", Mature = "matold_interior")

  v <- combine_spatvectors(tiles)
  v[[flag]] <- flag

  dissolve_by(v, flag)
}

#' Where a district's reproducibility receipt goes
#'
#' `workflowtools::reproducibility_receipt()` resolves `writeTo` RELATIVE to the project directory
#' and prepends it, so an absolute path comes back doubled -- `<proj>/<proj>/Outputs/...` -- and
#' fails with "cannot open the connection", which says nothing about the cause. Returns the relative
#' path, having created the directory it names.
#'
#' @returns character, relative to the project root
district_receipt_path <- function(district) {
  district_path("outputs", district) ## side effect: creates the directory

  file.path("Outputs", district$key, "INFO.md")
}

#' District-aware `plot_bec_ndt()`
#'
#' The original writes `Quesnel_TSA_NDT-BEC.png` into the shared `Outputs/figures/`, so every
#' district would overwrite the previous one's figure -- which is exactly what happened before this
#' existed. Added rather than edited: `plot_bec_ndt()` is called by `_targets.R`, and `targets`
#' hashes function bodies.
#'
#' @returns character path to the written png
plot_bec_ndt_district <- function(BECNDT, studyArea, district) {
  dst <- file.path(district_path("figures", district), "NDT-BEC.png")

  gg_bec_ndt <- ggplot2::ggplot(BECNDT) +
    ggplot2::geom_sf(ggplot2::aes(fill = NDT_BEC)) +
    ggplot2::geom_sf(data = studyArea, color = "black", fill = NA) +
    ggplot2::theme_bw() +
    ggspatial::annotation_north_arrow(
      location = "bl",
      which_north = "true",
      pad_x = ggplot2::unit(0.25, "in"),
      pad_y = ggplot2::unit(0.25, "in"),
      style = ggspatial::north_arrow_fancy_orienteering
    ) +
    ggplot2::xlab("Longitude") +
    ggplot2::ylab("Latitude") +
    ggplot2::ggtitle(district$label)

  ggplot2::ggsave(dst, gg_bec_ndt, width = 16, height = 12)

  return(dst)
}

#' The seral-to-composite chain, shared by the current condition and every historical epoch
#'
#' Everything from the combined seral layer to the resistance and source-weight composites. The
#' current condition builds it as it always has; each epoch builds it again inside `tar_map()`, from
#' an epoch seral layer (plan §D, task D4).
#'
#' Output file names are the only thing that differs. For the current condition they are filled in as
#' the same string literals the commands have always had, so the command text -- which is what
#' `targets` hashes -- is unchanged and nothing is invalidated. For an epoch they are a `paste0()`
#' over the `epoch` symbol, which `tar_map()` substitutes, so an epoch can never write over the
#' current condition's files.
#'
#' The lost-age bound variants of an epoch (issue #14) build it once more, naming files by the
#' `variant` symbol (`1995_q10`) instead, so they never write over the epoch they bound.
#'
#' @param epoch logical; `TRUE` when called inside the epoch `tar_map()`
#' @param suffix symbol `tar_map()` substitutes into file names when `epoch` is `TRUE`: `epoch`, or
#'   `variant` for a bound variant. The default leaves the epoch commands' text unchanged.
#'
#' @returns list of targets
seral_chain_targets <- function(epoch = FALSE, suffix = quote(epoch)) {
  chain_file <- function(stem, ext) {
    if (isTRUE(epoch)) call("paste0", stem, "_", suffix, ext) else paste0(stem, ext)
  }

  ## `bquote()` fills in `.(chain_file(...))` here, where `chain_file` is in scope, before `tar_target()`
  ## sees the command: its own `!!` would be evaluated in the global environment.
  eval(bquote(list(
    tar_terra_vect(
      name = forest_disturbance_seral,
      command = combine_spatvectors(forest_disturbance_seral_tiles),
      deployment = "main" ## see VRI_BECNDT above
    ),
    tar_target(
      name = forest_disturbance_seral_png,
      command = plot_forest_disturbance_seral(
        forest_disturbance_seral,
        study_area,
        .(chain_file("study_area_for_dist_seral", ".png")),
        outdir = district_path("figures", district)
      ),
      format = "file"
    ),
    tar_target(
      name = forest_disturbance_seral_gpkg,
      command = save_gpkg(
        forest_disturbance_seral,
        district_dst(district, .(chain_file("forest_disturbance_seral", ".gpkg")))
      ),
      format = "file"
    ),

    ## Patch construction (README appendix, arcpy steps 1-6) ---------------------------------------
    tar_terra_vect(
      name = patches_input_data,
      command = patches_get_input_data(forest_disturbance_seral)
    ),

    tar_terra_vect(
      name = patches_mature_old,
      command = patches_create_old_mature(patches_input_data, c("Mature", "Old"))
    ),
    tar_terra_vect(
      name = patches_old,
      command = patches_create_old_mature(patches_input_data, "Old")
    ),

    ## Edge-influence buffers, one per neighbouring seral stage
    ## (Early <20 yr -> 200 m, Early >=20 yr -> 101 m, Mid -> 52 m, Mature -> 25 m).
    tar_terra_vect(
      name = patches_buffer_200,
      command = patches_create_buffers_to_delete(patches_input_data, buffer_size = 200)
    ),
    tar_terra_vect(
      name = patches_buffer_100,
      command = patches_create_buffers_to_delete(patches_input_data, buffer_size = 100)
    ),
    tar_terra_vect(
      name = patches_buffer_50,
      command = patches_create_buffers_to_delete(patches_input_data, buffer_size = 50)
    ),
    tar_terra_vect(
      name = patches_buffer_25,
      command = patches_create_buffers_to_delete(patches_input_data, buffer_size = 25)
    ),

    ## The four sequential erases collapse to one erase against the union of the buffers that apply.
    ## The 25 m (Mature) buffer applies only to the old-only target -- see
    ## `patches_create_erase_mask()`.
    tar_terra_vect(
      name = patches_erase_mask_old,
      command = patches_create_erase_mask(
        patches_buffer_200,
        patches_buffer_100,
        patches_buffer_50,
        patches_buffer_25,
        "Old"
      )
    ),
    tar_terra_vect(
      name = patches_erase_mask_mature_old,
      command = patches_create_erase_mask(
        patches_buffer_200,
        patches_buffer_100,
        patches_buffer_50,
        patches_buffer_25,
        "Mature"
      )
    ),

    ## Tiled: the mask is one district-wide multipolygon, so an untiled erase pays for its full
    ## complexity on every patch. 55.3x on 100 Mile House, identical output. See
    ## `patches_create_interior_forest_tile()`.
    tar_terra_vect(
      name = patches_interior_forest_old_tiles,
      command = patches_create_interior_forest_tile(
        patches_old,
        patches_erase_mask_old,
        "Old",
        study_area_tiles
      ),
      ## NOTE: no `iteration =` -- see `VRI_BECNDT_tiles` above
      pattern = map(study_area_tiles)
    ),
    tar_terra_vect(
      name = patches_interior_forest_old,
      command = patches_interior_forest_combine(patches_interior_forest_old_tiles, "Old"),
      deployment = "main" ## the dissolve needs every branch at once
    ),
    tar_terra_vect(
      name = patches_interior_forest_mature_old_tiles,
      command = patches_create_interior_forest_tile(
        patches_mature_old,
        patches_erase_mask_mature_old,
        "Mature",
        study_area_tiles
      ),
      pattern = map(study_area_tiles)
    ),
    tar_terra_vect(
      name = patches_interior_forest_mature_old,
      command = patches_interior_forest_combine(
        patches_interior_forest_mature_old_tiles,
        "Mature"
      ),
      deployment = "main"
    ),

    tar_terra_vect(
      name = patches_patch_size,
      command = patches_create_patch_size_data(patches_input_data)
    ),
    ## The tiled resultant reads its base layer through GDAL rather than out of the store: a worker
    ## then materialises only the polygons inside its own tile, instead of deserialising all 255,879
    ## of them to keep a few thousand.
    tar_target(
      name = patches_patch_size_gpkg,
      command = save_gpkg(
        patches_patch_size,
        district_dst(district, .(chain_file("patches_patch_size", ".gpkg")))
      ),
      format = "file"
    ),

    ## arcpy step 6a: Union of the seral layer with both interior-forest layers. Every polygon keeps
    ## its own seral stage and gains `old_interior` / `matold_interior` flags -- interior forest is an
    ## attribute, not a relabelling.
    ## Tiled: this ran 5h 51m 58s in a single process on 2026-08-31, and the overlay is embarrassingly
    ## parallel over space.
    ##
    ## The tiles are `study_area_tiles` -- the *same* grid the seral layer was built on, which matters
    ## for more than consistency. That layer already carries vertices lying bit-exactly on these seam
    ## coordinates, so re-cutting here intersects at existing vertices, GEOS invents no new ones, and
    ## the halves of a split polygon abut exactly. A different or finer grid would cut at fresh
    ## coordinates and forfeit that.
    ##
    ## Cropping splits polygons at the seams, so the resultant has a few percent more features than
    ## the untiled build. Area, footprint and every attribute combination are unchanged, and
    ## `calc_matold()` dissolves and explodes before the interpatch distances are measured, which puts
    ## split patches back together -- verified on real geometry across a seam: identical feature count
    ## after `calc_matold()`, and identical nearest-neighbour quantiles.
    tar_terra_vect(
      name = patches_union_final_tiles,
      command = patches_union_into_final_resultant(
        patches_patch_size_gpkg,
        patches_interior_forest_old,
        patches_interior_forest_mature_old,
        study_area_tiles
      ),
      ## NOTE: no `iteration =` -- see `VRI_BECNDT_tiles` above
      pattern = map(study_area_tiles)
    ),
    tar_terra_vect(
      name = patches_union_final,
      command = combine_spatvectors(patches_union_final_tiles),
      deployment = "main"
    ),

    tar_terra_vect(
      name = forest_patches_final,
      command = define_forest_seral_patch_conn_vals(patches_union_final)
    ),
    tar_target(
      name = forest_patches_final_gpkg,
      command = save_gpkg(
        forest_patches_final,
        district_dst(district, .(chain_file("forest_patches_final", ".gpkg")))
      ),
      format = "file"
    ),
    tar_target(
      name = forest_patches_final_png,
      command = plot_forest_disturbance_seral(
        forest_patches_final,
        study_area,
        .(chain_file("study_area_for_dist_seral_patches", ".png")),
        outdir = district_path("figures", district)
      ),
      format = "file"
    ),

    tar_target(
      name = resistance_forest,
      command = create_resistance_raster(
        polys = forest_patches_final,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, .(chain_file("resistance_forest", ".tif")), type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_forest,
      command = create_sourcewt_raster(
        polys = forest_patches_final,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, .(chain_file("sourcewt_forest", ".tif")), type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    # composite rasters
    tar_target(
      name = resistance_composite,
      command = create_composite_resistance_raster(
        forest = resistance_forest,
        roads = resistance_roads_railways,
        streams = resistance_streams,
        rivers = resistance_rivers,
        lakes = resistance_lakes,
        wetlands = resistance_wetlands,
        dst = district_dst(
          district,
          .(chain_file("resistance_composite", ".tif")),
          type = "rasters"
        )
      ),
      format = "file",
      pattern = map(
        forest = resistance_forest,
        roads = resistance_roads_railways,
        streams = resistance_streams,
        rivers = resistance_rivers,
        lakes = resistance_lakes,
        wetlands = resistance_wetlands
      ),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_composite,
      command = create_composite_sourcewt_raster(
        forest = sourcewt_forest,
        roads = sourcewt_roads_railways,
        streams = sourcewt_streams,
        rivers = sourcewt_rivers,
        lakes = sourcewt_lakes,
        wetlands = sourcewt_wetlands,
        dst = district_dst(district, .(chain_file("sourcewt_composite", ".tif")), type = "rasters")
      ),
      format = "file",
      pattern = map(
        forest = sourcewt_forest,
        roads = sourcewt_roads_railways,
        streams = sourcewt_streams,
        rivers = sourcewt_rivers,
        lakes = sourcewt_lakes,
        wetlands = sourcewt_wetlands
      ),
      iteration = "list"
    )
  )))
}


dataprep_targets <- function() {
  ## resolved when the project script is sourced, so it can shape the GRAPH (which targets
  ## exist), not just values -- the `district` target below carries the same spec to commands
  spec <- active_district()

  list(
    ## The single source of district truth: read from the active project name, so a project cannot
    ## be run against the wrong district's data.
    tar_target(district, active_district(), deployment = "main"),

    ## studyArea
    tar_target(
      name = NRD_shapefile,
      command = file.path(
        get_path("download"),
        "BCGW_02001F02_1764364089473_6756",
        "ADM_NR_DISTRICTS_SP",
        "ADM_NR_DST_polygon.shp"
      ),
      format = "file"
    ),
    tar_target(
      name = study_area,
      command = get_NRD_boundary(NRD_shapefile, district$district_name, buffer = FALSE)
    ),
    tar_target(
      name = study_area_gpkg,
      command = save_gpkg(study_area, district_dst(district, "studyarea.gpkg")),
      format = "file"
    ),
    tar_target(
      name = study_area_buffered,
      command = get_NRD_boundary(NRD_shapefile, district$district_name, buffer = TRUE)
    ),
    tar_target(
      name = study_area_buffered_gpkg,
      command = save_gpkg(study_area_buffered, district_dst(district, "studyarea_buffered.gpkg")),
      format = "file"
    ),
    tar_target(
      name = study_area_buffered_LCC,
      command = sf::st_transform(study_area_buffered, crs = terra::crs(LCC))
    ),

    ## Province-wide inputs, fetched once ------------------------------------------------------
    ##
    ## `Data/raw` holds the layers that are identical for every district, and on this setup it is
    ## one NFS export shared by every host -- which is exactly what lets the three districts run
    ## concurrently, and exactly where those runs would otherwise collide. Fetching them here, in
    ## one target that everything reading them depends on, is what makes a bare `tar_make()` safe
    ## to start on three machines at once. See `R/prefetch.R`.
    tar_target(
      name = shared_inputs,
      command = prefetch_shared_inputs(district_path("download", district)),
      format = "file",
      ## One fetcher per pipeline. The lock makes several safe; it does not make them useful, and a
      ## crew worker parked on a 2 GB download is a worker not doing spatial work.
      deployment = "main"
    ),

    ## LCC used as rasterToMatch
    tar_target(
      name = LCC_tif,
      command = get_landcover_raster_district(
        study_area_buffered,
        district,
        shared_input_path(shared_inputs, "landcover")
      ),
      format = "file"
    ),
    tar_target(
      name = agg_fact_lcc,
      ## The two flags are read HERE, where the pipeline is defined, and `!!` bakes their values
      ## into the command text -- so they are part of this target's identity rather than a runtime
      ## read `targets` cannot see. Setting a flag invalidates the target; so does unsetting it.
      ##
      ## An always-cue was the obvious alternative and is wrong twice over. It only invalidates in
      ## one direction -- the stale value survives unsetting the flag -- and because an always-cue
      ## target is by definition always outdated, `tar_outdated()` reported this target and its
      ## entire downstream raster chain, 22 targets, as outdated even on a fully built store. That
      ## is the number the rebuild drivers print to decide whether a district is finished.
      ##
      ## Reading them at definition time also settles the `crew.ssh` question: workers do not
      ## inherit this session's environment, and now they never need to.
      command = district_agg_factors(
        district,
        !!Sys.getenv("BC_CONN_AGG_FACTORS", ""),
        !!resolution_study_enabled()
      ),
      deployment = "main"
    ),
    tar_terra_rast(
      name = LCC,
      command = terra::rast(LCC_tif)
    ),
    tar_terra_rast(
      name = LCC_agg,
      command = terra::aggregate(LCC, fact = agg_fact_lcc),
      pattern = map(agg_fact_lcc)
    ),

    ## planning boundaries
    tar_target(
      name = LU,
      command = get_landscape_units(study_area_buffered, LCC)
    ),
    tar_target(
      name = LU_gpkg,
      command = save_gpkg(LU, district_dst(district, "landscape_units.gpkg")),
      format = "file"
    ),

    ## ecological features
    tar_target(
      name = BEC,
      command = get_bec(study_area_buffered, LCC)
    ),
    tar_target(
      name = BEC_gpkg,
      command = save_gpkg(BEC, district_dst(district, "BEC.gpkg")),
      format = "file"
    ),
    tar_target(
      name = BECNDT,
      command = create_bec_ndt(BEC)
    ),
    tar_target(
      name = BECNDT_gpkg,
      command = save_gpkg(BECNDT, district_dst(district, "BECNDT.gpkg")),
      format = "file"
    ),
    tar_target(
      name = BECNDT_png,
      command = plot_bec_ndt_district(BECNDT, study_area, district),
      format = "file"
    ),

    tar_target(
      name = leading_group_cariboo,
      command = get_leading_group_cariboo(study_area_buffered, LCC)
    ),
    tar_target(
      name = leading_group_cariboo_gpkg,
      command = save_gpkg(
        leading_group_cariboo,
        district_dst(district, "leading_group_cariboo.gpkg")
      ),
      format = "file"
    ),

    tar_target(
      name = VRI,
      command = get_vri(study_area_buffered, LCC)
    ),
    tar_target(
      name = VRI_gpkg,
      command = save_gpkg(VRI, district_dst(district, "VRI.gpkg")),
      format = "file"
    ),
    ## The VRI x NDT-BEC overlay is tiled for the same reason the seral overlay is: measured at
    ## ~0.005 s per VRI polygon, and superlinear at full scale -- a single untiled call ran for 50
    ## minutes without finishing, against ~28 minutes of CPU when split across the study area.
    ## Tiles come from the same grid as the seral step, so their seams line up.
    tar_terra_vect(
      name = VRI_BECNDT_tiles,
      command = create_vri_becndt(VRI, BECNDT, leading_group_cariboo, study_area_tiles),
      ## NOTE: no `iteration =` -- `tar_terra_vect()` has no such argument, and swallows it via `...`
      ## only to fail at store time with "unused argument". Its branches already read back as a list.
      pattern = map(study_area_tiles)
    ),
    ## `deployment = "main"`: these two targets only concatenate the branches above, but they failed
    ## on a crew worker with "Error storing output: C stack usage 13972132161860 is too close to the
    ## limit" -- a nonsense figure. R's C stack detection is unreliable in the worker (`Cstack_info()`
    ## reports a normal 8 MB stack in a plain session), and writing several hundred thousand polygons
    ## recurses deeply enough to trip it. The identical combine and write succeed on main in ~5 s.
    ## Running here also avoids shipping the combined layer back from a worker.
    tar_terra_vect(
      name = VRI_BECNDT,
      command = combine_spatvectors(VRI_BECNDT_tiles),
      deployment = "main"
    ),
    tar_target(
      name = VRI_BECNDT_gpkg,
      command = save_gpkg(VRI_BECNDT, district_dst(district, "VRI_BECNDT.gpkg")),
      format = "file"
    ),

    tar_target(
      name = forest_disturbance,
      command = get_forest_disturbance(study_area_buffered, LCC)
    ),
    ## CEF dates beetle events by survey year, a median 6-8 years after attack; they are moved back
    ## to the first year the aerial overview survey mapped beetle there (issue #2, see
    ## `R/beetle_survey.R`). Done as the layer is saved, so the current condition and every epoch
    ## read the same record.
    tar_target(
      name = beetle_survey_gdb,
      command = fetch_beetle_survey(district_path("download", district)),
      format = "file",
      deployment = "main" ## a download, like `shared_inputs`
    ),
    tar_target(
      name = beetle_survey,
      command = get_beetle_survey(beetle_survey_gdb, study_area_buffered, LCC)
    ),
    tar_target(
      name = forest_disturbance_gpkg,
      command = save_gpkg(
        backdate_beetle_events(forest_disturbance, beetle_survey),
        district_dst(district, "forest_disturbance.gpkg")
      ),
      format = "file"
    ),
    ## Downstream of VRI, never upstream: anything new in VRI's own command would re-download it.
    ## The targets that pair the two layers name it in their commands, so they wait for it, and a
    ## mismatch stops them (`priority` cannot order it: deprecated since targets 1.10.1.9013).
    tar_target(
      name = vri_vintage_check,
      command = check_vri_vintage(VRI_gpkg, forest_disturbance_gpkg, study_area)
    ),
    ## Stand-replacing fire and insect mortality CEF does not record, from CanLaD and CanLaBS
    ## (see `R/landsat_resets.R`). The national rasters come in with the other shared inputs; the
    ## polygons are built per district on the rasters' own grid.
    tar_target(
      name = landsat_disturbance_rasters,
      command = landsat_disturbance_files(shared_inputs),
      format = "file"
    ),
    tar_target(
      name = landsat_resets_gpkg,
      command = write_landsat_resets(
        landsat_disturbance_rasters,
        study_area_buffered,
        LCC,
        district_dst(district, "landsat_resets.gpkg")
      ),
      format = "file"
    ),
    ## Seral stage assignment is an overlay, and overlays are embarrassingly parallel over space:
    ## tile the study area and let the crew workers do it. Each branch reads only the features
    ## overlapping its tile straight from the GeoPackages, so no worker ever holds the 4 M-polygon
    ## forest disturbance layer.
    tar_target(
      name = study_area_tiles,
      command = make_study_area_tiles(study_area_buffered_LCC, n = n_tiles),
      iteration = "group"
    ),
    tar_target(
      name = sifa_max,
      command = max_stand_age(forest_disturbance_gpkg)
    ),
    tar_terra_vect(
      name = forest_disturbance_seral_tiles,
      command = {
        vri_vintage_check ## gate: wait for, and stop on, a VRI/CEF vintage mismatch
        create_forest_disturbance_seral(
          forest_disturbance_gpkg,
          VRI_BECNDT_gpkg,
          study_area_tiles,
          sifa_max,
          landsat_resets_gpkg
        )
      },
      pattern = map(study_area_tiles) ## no `iteration =`; see VRI_BECNDT_tiles above
    ),
    seral_chain_targets(),

    ## Historical epochs (plan §D): off unless `BC_CONN_EPOCHS` asks for them
    historical_epoch_targets(historical_epochs()),

    ## biodiversity features
    tar_target(
      name = MDWR_snapshot,
      command = mdwr_snapshot_path(district),
      format = "file"
    ),
    tar_target(
      name = MDWR,
      command = read_mdwr_snapshot(MDWR_snapshot)
    ),
    tar_target(
      name = MDWR_gpkg,
      command = save_gpkg(MDWR, district_dst(district, "MDWR.gpkg")),
      format = "file"
    ),
    tar_target(
      name = moose_wetlands,
      command = get_moose_wetlands(study_area_buffered, LCC)
    ),
    tar_target(
      name = moose_wetlands_gpkg,
      command = save_gpkg(moose_wetlands, district_dst(district, "moose_wetlands.gpkg")),
      format = "file"
    ),
    tar_target(
      name = OGMA,
      command = get_ogma(study_area_buffered, LCC)
    ),
    tar_target(
      name = OGMA_gpkg,
      command = save_gpkg(OGMA, district_dst(district, "OGMA_current.gpkg")),
      format = "file"
    ),
    tar_target(
      name = parks,
      command = get_parks(study_area_buffered, LCC)
    ),
    tar_target(
      name = parks_gpkg,
      command = save_gpkg(parks, district_dst(district, "parks.gpkg")),
      format = "file"
    ),
    tar_target(
      name = wetlands,
      command = get_wetlands(study_area_buffered, LCC)
    ),
    tar_target(
      name = wetlands_gpkg,
      command = save_gpkg(wetlands, district_dst(district, "wetlands.gpkg")),
      format = "file"
    ),
    tar_target(
      name = WHA,
      command = get_wha(study_area_buffered, LCC)
    ),
    tar_target(
      name = WHA_gpkg,
      command = save_gpkg(WHA, district_dst(district, "WHA.gpkg")),
      format = "file"
    ),
    tar_target(
      name = WUI,
      command = get_wui(study_area_buffered, LCC)
    ),
    tar_target(
      name = WUI_gpkg,
      command = save_gpkg(WUI, district_dst(district, "WUI.gpkg")),
      format = "file"
    ),
    tar_target(
      name = secondary,
      command = create_secondary(WHA, MDWR, moose_wetlands)
    ),
    tar_target(
      name = secondary_gpkg,
      command = save_gpkg(secondary, district_dst(district, "secondary.gpkg")),
      format = "file"
    ),

    ## water features
    tar_target(
      name = lakes,
      command = get_lakes(study_area_buffered, LCC)
    ),
    tar_target(
      name = lakes_gpkg,
      command = save_gpkg(lakes, district_dst(district, "lakes.gpkg")),
      format = "file"
    ),
    tar_target(
      name = rivers,
      command = get_rivers(study_area_buffered, LCC)
    ),
    tar_target(
      name = rivers_gpkg,
      command = save_gpkg(rivers, district_dst(district, "rivers.gpkg")),
      format = "file"
    ),
    tar_target(
      name = streams,
      command = get_streams(study_area_buffered, LCC)
    ),
    tar_target(
      name = streams_gpkg,
      command = save_gpkg(streams, district_dst(district, "stream_order.gpkg")),
      format = "file"
    ),

    ## anthropogenic disturbance features
    tar_target(
      name = railways,
      command = get_railways(study_area_buffered, LCC)
    ),
    tar_target(
      name = railways_gpkg,
      command = save_gpkg(railways, district_dst(district, "railways.gpkg")),
      format = "file"
    ),
    tar_target(
      name = roads,
      command = get_roads(study_area_buffered_LCC, LCC), ## NOTE: different studyArea CRS needed
    ),
    tar_target(
      name = roads_gpkg,
      command = save_gpkg(roads, district_dst(district, "roads.gpkg")),
      format = "file"
    ),
    tar_target(
      name = roads_railways,
      command = create_roads_railways(roads, railways)
    ),
    tar_target(
      name = roads_railways_gpkg,
      command = save_gpkg(roads_railways, district_dst(district, "roads_railways.gpkg")),
      format = "file"
    ),
    ## Roads dated by tenure award (task D3, issue #16), in every district whether or not it builds
    ## epochs: `roads_by_epoch.csv` covers every date for the methods report, and Quesnel has no
    ## historical series. Only the per-epoch road rasters (`historical_epoch_targets()`) need
    ## `BC_CONN_EPOCHS`. Downloaded again rather than taken from `roads`, whose download drops the
    ## capture date: widening that one would rebuild the current condition.
    tar_target(
      name = ften_road_sections,
      command = get_ften_road_sections(study_area_buffered_LCC, LCC)
    ),
    tar_target(
      name = roads_with_capture,
      command = get_roads_with_capture(study_area_buffered_LCC, LCC)
    ),
    tar_target(
      name = roads_dated,
      command = date_roads(check_same_roads(roads_with_capture, roads), ften_road_sections),
      ## A changed roads layer stops this branch and what reads it, not the rest of the run: Quesnel
      ## builds this without building epochs.
      error = "continue"
    ),
    tar_target(
      name = roads_dated_gpkg,
      command = save_gpkg(roads_dated, district_dst(district, "roads_dated.gpkg")),
      format = "file"
    ),
    tar_target(
      name = roads_by_epoch_csv,
      command = write_roads_by_epoch(
        roads_by_epoch(roads_dated, historical_epochs("all"), study_area),
        file.path(district_path("outputs", district), "roads_by_epoch.csv")
      ),
      format = "file"
    ),
    tar_target(
      name = human_disturbance,
      command = get_human_disturbance_district(
        study_area_buffered,
        LCC,
        shared_input_path(shared_inputs, "cef_human_disturbance")
      )
    ),
    tar_target(
      name = human_disturbance_gpkg,
      command = save_gpkg(human_disturbance, district_dst(district, "human_disturbance.gpkg")),
      format = "file"
    ),

    ## patch statistics / summaries
    ##
    ## Computed on the dissolved seral layer (arcpy step 5a), where a "patch" is a contiguous area of
    ## one seral stage -- not on the final resultant, whose polygons are overlay fragments.
    tar_target(
      name = patch_summary,
      command = calc_patch_stats(patches_patch_size)
    ),
    tar_target(
      name = patch_summary_csv,
      command = save_patch_stats_district(patch_summary, district),
      format = "file"
    ),

    ## Interpatch distances ------------------------------------------------------------------------
    ##
    ## No district measures these by default. Everything downstream reads two numbers out of them
    ## -- the 25% all-pairs quantile and the 100% nearest-neighbour one -- and those are pinned
    ## across districts (see `reference_distances()`), so the whole chain is replaced by the
    ## constants it would have produced.
    ##
    ## This is the expensive half of the pipeline: 97.8 h over 2.33 billion pairs on Quesnel, and
    ## pair count grows with the square of patch count. The seam is unchanged either way -- the two
    ## CSVs are written the same, so the Omniscape project cannot tell the difference.
    if (district_interpatch_distances(spec)) {
      list(
        ## interpatch assesments ------------------------------------------------------------------------
        tar_terra_vect(
          name = patches_matold,
          command = calc_matold(forest_patches_final)
        ),

        ## Chunks are index ranges, not pre-split copies of the layer: every branch needs the whole layer
        ## to find neighbours anyway, and shipping a list of 255 pre-split chunks alongside it is what
        ## drove the ~350 GB of resident memory this step used to need.
        tar_target(
          name = forest_patches_chunks_nn_dists,
          command = make_chunks(terra::nrow(patches_matold), n_chunks = n_chunks_nn),
          iteration = "group"
        ),
        tar_target(
          name = nn_interpatch_distances_chunks,
          command = calc_nn_dists(
            patches_matold,
            forest_patches_chunks_nn_dists,
            n_chunks = n_chunks_nn
          ),
          pattern = map(forest_patches_chunks_nn_dists),
          iteration = "list"
        ),
        tar_target(
          name = nn_interpatch_distances_combined,
          command = calc_nn_dists_combine(nn_interpatch_distances_chunks)
        ),
        tar_target(
          name = quantiles_nn_dists,
          command = quantile(nn_interpatch_distances_combined, seq(0, 1, 0.01))
        ),
        tar_target(
          name = nn_interpatch_distances_png,
          command = plot_hist_dists_district(nn_interpatch_distances_combined, "nn", district),
          format = "file"
        ),

        ## all pairwise distances: one branch per chunk pair, written straight to a parquet dataset
        tar_target(
          name = all_interpatch_distances_grid,
          command = calc_all_dists_grid(n_chunks_all),
          iteration = "group",
          deployment = "main" ## trivial to compute
        ),
        tar_target(
          name = all_interpatch_distances_parquet,
          command = calc_all_dists(
            patches_matold,
            all_interpatch_distances_grid,
            n_chunks = n_chunks_all,
            ds_dir = file.path(district_path("inputs", district), "all-distances")
          ),
          pattern = map(all_interpatch_distances_grid),
          format = "file"
        ),
        tar_target(
          name = quantiles_all_dists,
          command = calc_all_dists_quantiles(all_interpatch_distances_parquet)
        )
      )
    } else {
      list(
        tar_target(name = quantiles_nn_dists, command = reference_distances()$nn_dists),
        tar_target(name = quantiles_all_dists, command = reference_distances()$all_dists)
      )
    },

    ## create resistance and sourcewt rasters

    tar_target(
      name = resistance_roads_railways,
      command = create_resistance_raster(
        polys = roads_railways,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "resistance_roads.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_roads_railways,
      command = create_sourcewt_raster(
        polys = roads_railways,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "sourcewt_roads_railways.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    ## Parks, OGMA and the secondary features (WHA, MDWR, moose wetlands) set no resistance or source
    ## strength: they are used only as reporting units in the zonal summaries, so no rasters are
    ## built from them.

    tar_target(
      name = resistance_lakes,
      command = create_resistance_raster(
        polys = lakes,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "resistance_lakes.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_lakes,
      command = create_sourcewt_raster(
        polys = lakes,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "sourcewt_lakes.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    tar_target(
      name = resistance_rivers,
      command = create_resistance_raster(
        polys = rivers,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "resistance_rivers.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_rivers,
      command = create_sourcewt_raster(
        polys = rivers,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "sourcewt_rivers.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    tar_target(
      name = resistance_streams,
      command = create_resistance_raster(
        polys = streams,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "resistance_streams.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_streams,
      command = create_sourcewt_raster(
        polys = streams,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "sourcewt_streams.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    tar_target(
      name = resistance_wetlands,
      command = create_resistance_raster(
        polys = wetlands,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "resistance_wetlands.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),
    tar_target(
      name = sourcewt_wetlands,
      command = create_sourcewt_raster(
        polys = wetlands,
        rasterToMatch = LCC_agg,
        dst = district_dst(district, "sourcewt_wetlands.tif", type = "rasters")
      ),
      format = "file",
      pattern = map(LCC_agg),
      iteration = "list"
    ),

    ## Seam to the omniscape project ------------------------------------------------------------
    ##
    ## Written as files so the omniscape project gets hash-based invalidation on them, rather than
    ## reading across stores. The resistance/source-weight rasters are already `format = "file"`.
    tar_target(
      name = quantiles_nn_dists_csv,
      command = save_csv(
        quantiles_nn_dists,
        file.path(district_path("inputs", district), "quantiles_nn_dists.csv")
      ),
      format = "file"
    ),
    tar_target(
      name = quantiles_all_dists_csv,
      command = save_csv(
        quantiles_all_dists,
        file.path(district_path("inputs", district), "quantiles_all_dists.csv")
      ),
      format = "file"
    )
  )
}

#' Targets for the historical epochs (plan §D, task D4)
#'
#' One overlay of the disturbance history with VRI-NDT-BEC, shared by every epoch, and a donor table
#' of ages at disturbance built from it tile by tile. Then, per epoch, an epoch seral layer and the
#' whole of [seral_chain_targets()] again, under `tar_map()`: target names gain the epoch as a
#' suffix (`resistance_composite_2005`) and so do the files they write.
#'
#' Roads are filtered per epoch (task D3, issue #16) from `roads_dated`, which every district builds:
#' roads dated by a later tenure award, and captured after the epoch, are dropped; undated roads are
#' kept, so road-driven change is a lower bound. See `R/roads_epochs.R`. Railways and every
#' non-forest layer are shared with the current condition.
#'
#' A bounded epoch (issue #14) is built twice more, with every lost stand at the donor 10th and then
#' 90th percentile instead of a draw, under a second `tar_map()` named by `variant` (`1995_q10`). A
#' table per bounded epoch compares those variants with the drawn epoch and the current condition.
#'
#' @param epochs integer years, from [historical_epochs()]; none builds no targets
#' @param bounds the variants to build, from [lost_age_bounds()]
#'
#' @returns list of targets
historical_epoch_targets <- function(epochs, bounds = lost_age_bounds(epochs = epochs)) {
  if (length(epochs) == 0L) {
    return(list())
  }

  ## `bquote()` fills in `.(breaks)` from this frame; see `seral_chain_targets()`
  breaks <- c(epochs, cef_forest_disturbance()$data_year)
  eval(bquote(list(
    tar_terra_vect(
      name = forest_disturbance_history_tiles,
      command = {
        vri_vintage_check ## gate; see the target
        create_forest_disturbance_history(
          forest_disturbance_gpkg,
          VRI_BECNDT_gpkg,
          study_area_tiles,
          landsat_resets_gpkg
        )
      },
      pattern = map(study_area_tiles) ## no `iteration =`; see VRI_BECNDT_tiles
    ),
    ## per tile, row-bound by `targets`: no session ever holds every tile's geometry at once
    tar_target(
      name = lost_age_donors,
      command = donor_ages(terra::as.data.frame(forest_disturbance_history_tiles)),
      pattern = map(forest_disturbance_history_tiles)
    ),

    ## What happened between epochs (task D8): every recorded disturbance placed in its interval, by
    ## landscape unit and BEC zone, with major events flagged -- the context each epoch-to-epoch
    ## change is read against. The breaks are the epochs plus the CEF data year.
    tar_target(
      name = interval_disturbance_tiles,
      command = interval_disturbance_tile(
        forest_disturbance_history_tiles,
        .(breaks),
        LU_gpkg,
        study_area_gpkg,
        study_area_tiles
      ),
      pattern = map(forest_disturbance_history_tiles, study_area_tiles)
    ),
    tar_target(
      name = interval_disturbance_csv,
      command = write_interval_disturbance(
        interval_disturbance_tiles,
        file.path(district_path("outputs", district), "interval_disturbance.csv")
      ),
      format = "file"
    ),

    tarchetypes::tar_map(
      values = list(epoch = epochs),
      names = "epoch",
      tar_terra_vect(
        name = forest_disturbance_seral_tiles,
        command = create_forest_disturbance_seral_epoch(
          forest_disturbance_history_tiles,
          epoch,
          lost_age_donors,
          sifa_max,
          study_area_tiles
        ),
        pattern = map(forest_disturbance_history_tiles, study_area_tiles)
      ),
      seral_chain_targets(epoch = TRUE),

      ## The epoch's road network. Same names as the current condition's targets, so `tar_map()`
      ## points the epoch composites in `seral_chain_targets()` at these instead.
      tar_target(
        name = roads_railways,
        command = create_roads_railways(roads_at_epoch(roads_dated, epoch), railways)
      ),
      tar_target(
        name = resistance_roads_railways,
        command = create_resistance_raster(
          polys = roads_railways,
          rasterToMatch = LCC_agg,
          dst = district_dst(district, paste0("resistance_roads_", epoch, ".tif"), type = "rasters")
        ),
        format = "file",
        pattern = map(LCC_agg),
        iteration = "list"
      ),
      tar_target(
        name = sourcewt_roads_railways,
        command = create_sourcewt_raster(
          polys = roads_railways,
          rasterToMatch = LCC_agg,
          dst = district_dst(
            district,
            paste0("sourcewt_roads_railways_", epoch, ".tif"),
            type = "rasters"
          )
        ),
        format = "file",
        pattern = map(LCC_agg),
        iteration = "list"
      )
    ),

    lost_age_bound_targets(bounds)
  )))
}

#' Targets for the lost-age bound variants of the historical epochs (issue #14)
#'
#' Each variant rebuilds its epoch's seral layer with every lost stand at one donor quantile, then
#' the whole of [seral_chain_targets()], named by `variant` so nothing is shared with or written over
#' the drawn epoch. Then one table per bounded epoch, comparing the current condition, the drawn
#' epoch and its variants ([lost_age_bound_landscape()]).
#'
#' @param bounds the variants to build, from [lost_age_bounds()]; none builds no targets
#'
#' @returns list of targets
lost_age_bound_targets <- function(bounds) {
  if (nrow(bounds) == 0L) {
    return(list())
  }

  summaries <- lapply(unique(bounds$epoch), function(e) {
    versions <- lost_age_bound_versions(bounds, e)
    paths <- function(stem) {
      as.call(c(quote(c), lapply(versions, function(s) as.name(paste0(stem, s)))))
    }
    targets::tar_target_raw(
      name = paste0("lost_age_bound_landscape_", e),
      command = bquote(write_lost_age_bounds(
        lost_age_bound_landscape(
          .(paths("forest_disturbance_seral_gpkg")),
          .(paths("forest_patches_final_gpkg"))
        ),
        file.path(
          district_path("outputs", district),
          .(paste0("lost_age_bounds_", e, "_landscape.csv"))
        )
      )),
      format = "file"
    )
  })

  list(
    tarchetypes::tar_map(
      ## The variant's composites read its epoch's road rasters (issue #16): `tar_map()` substitutes
      ## these symbols for the current condition's names in every command and pattern.
      values = list(
        epoch = bounds$epoch,
        variant = bounds$variant,
        lost_prob = bounds$lost_prob,
        resistance_roads_railways = rlang::syms(paste0("resistance_roads_railways_", bounds$epoch)),
        sourcewt_roads_railways = rlang::syms(paste0("sourcewt_roads_railways_", bounds$epoch))
      ),
      names = "variant",
      tar_terra_vect(
        name = forest_disturbance_seral_tiles,
        command = create_forest_disturbance_seral_epoch(
          forest_disturbance_history_tiles,
          epoch,
          lost_age_donors,
          sifa_max,
          study_area_tiles,
          lost_method = "quantile",
          lost_prob = lost_prob
        ),
        pattern = map(forest_disturbance_history_tiles, study_area_tiles)
      ),
      seral_chain_targets(epoch = TRUE, suffix = quote(variant))
    ),
    summaries
  )
}

#' One district's Omniscape runs and what is read off them, shared by the current condition and every
#' historical epoch
#'
#' From the composite rasters the prep project publishes, through the configurations and runs, to
#' the connectivity categories and zonal summaries. Each epoch builds it again inside `tar_map()`
#' (plan §D, task D4); see [seral_chain_targets()] for why the parts that differ -- composite file
#' names, run name and map label -- are filled in with `bquote()`: the current condition's command
#' text is unchanged, so nothing is invalidated.
#'
#' The epoch run name carries the epoch, and the category rasters, maps and zonal tables are all
#' named from the run directory, so no epoch writes over the current condition. The district
#' benchmark table is one fixed file and stays current-condition only; every run still writes its
#' own `omniscape_metrics.csv`.
#'
#' A lost-age bound variant (issue #14) names everything by `variant` (`1995_q10`) instead.
#'
#' @param epoch logical; `TRUE` when called inside the epoch `tar_map()`
#' @param suffix symbol `tar_map()` substitutes into file and run names when `epoch` is `TRUE`; see
#'   [seral_chain_targets()]
#'
#' @returns list of targets
omniscape_run_targets <- function(epoch = FALSE, suffix = quote(epoch)) {
  if (isTRUE(epoch)) {
    composite_file <- function(stem) {
      bquote(paste0(.(stem), .(suffix), "_", 30 * agg_fact_lcc, ".tif"))
    }
    run_name <- bquote(paste(OMNISCAPE_VINTAGE, district$key, .(suffix), sep = "_"))
    map_label <- bquote(paste(district$label, .(suffix)))
  } else {
    composite_file <- function(stem) bquote(paste0(.(stem), 30 * agg_fact_lcc, ".tif"))
    run_name <- quote(paste(OMNISCAPE_VINTAGE, district$key, sep = "_"))
    map_label <- quote(district$label)
  }

  eval(bquote(list(
    tar_target(
      name = resistance_composite,
      command = file.path(
        district_path("rasters", district),
        .(composite_file("resistance_composite_"))
      ),
      format = "file",
      pattern = map(agg_fact_lcc)
    ),

    tar_target(
      name = sourcewt_composite,
      command = file.path(
        district_path("rasters", district),
        .(composite_file("sourcewt_composite_"))
      ),
      format = "file",
      pattern = map(agg_fact_lcc)
    ),

    ## Omniscape --------------------------------------------------------------------------------
    ##
    ## Runs are now launched from R (see `run_omniscape()` / `julia_env()`), so the whole analysis is
    ## one `tar_make()`. They are still expensive -- hours to days each -- so which configurations
    ## actually run is controlled by `omniscape_runs` below rather than by launching everything.
    tar_target(
      name = omniscape_config_alldist,
      command = write_omniscape_config(
        res = resistance_composite,
        srcwt = sourcewt_composite,
        patch_distances = quantiles_all_dists,
        q = 25, ## ~45 km
        ## District-qualified, because the run name is what separates one district's *configuration*
        ## from another's: the config directory under `Omniscape/` is named from it and is not
        ## district-aware. The radii are pinned across districts (see `reference_distances()`), so
        ## without this every district produces the IDENTICAL run name -- `2026-08-26_p90_r477_bs49`
        ## -- and silently overwrites the previous district's config.
        run_name = .(run_name),
        ## Run output goes under the district's own `Outputs/<key>/`, beside its category rasters
        ## and figures, rather than into the repository-level `Outputs/` the function defaults to.
        outputs_dir = district_path("outputs", district),
        config_dir = district_path("omniscape", district),
        ## untiled by default; `BC_CONN_OMNISCAPE_BENCH="2x3"` also writes tiled variants for
        ## benchmarking. See write_omniscape_config() on why tile overlap limits their usefulness.
        ntiles = omniscape_tiles()
      ),
      format = "file",
      pattern = map(resistance_composite, sourcewt_composite),
      iteration = "list"
    ),

    tar_target(
      name = omniscape_config_nndist,
      command = write_omniscape_config(
        res = resistance_composite,
        srcwt = sourcewt_composite,
        patch_distances = quantiles_nn_dists,
        q = 100, ## could reasonably use e.g., 90, 95, 99, 100
        ## District-qualified, because the run name is what separates one district's *configuration*
        ## from another's: the config directory under `Omniscape/` is named from it and is not
        ## district-aware. The radii are pinned across districts (see `reference_distances()`), so
        ## without this every district produces the IDENTICAL run name -- `2026-08-26_p90_r477_bs49`
        ## -- and silently overwrites the previous district's config.
        run_name = .(run_name),
        ## Run output goes under the district's own `Outputs/<key>/`, beside its category rasters
        ## and figures, rather than into the repository-level `Outputs/` the function defaults to.
        outputs_dir = district_path("outputs", district),
        config_dir = district_path("omniscape", district),
        ntiles = omniscape_tiles()
      ),
      format = "file",
      pattern = map(resistance_composite, sourcewt_composite),
      iteration = "list"
    ),

    ## Which launch scripts to actually run, and with how many Julia threads.
    ##
    ## `BC_CONN_OMNISCAPE` selects the configurations: "none" (default -- write configs only),
    ## "nn", "alldist", or "all". Leaving it unset means a full `tar_make()` prepares every input and
    ## stops short of committing the machine to a multi-day Omniscape run.
    tar_target(
      name = omniscape_scripts_to_run,
      command = select_omniscape_runs(
        omniscape_config_nndist,
        omniscape_config_alldist,
        which = Sys.getenv("BC_CONN_OMNISCAPE", "none")
      ),
      deployment = "main",
      cue = tar_cue(mode = "always") ## the env var is not a target dependency
    ),

    ## One branch per Omniscape configuration, so a failed run does not discard the others and a
    ## completed one is not repeated -- the previous single target wrapped every run in one command,
    ## so any failure threw away days of finished work.
    ##
    ## `deployment = "main"` keeps the branches *sequential*: each run takes 32 Julia threads and
    ## 100-650 GB, so two at once only thrash. Branching buys granularity here, not parallelism.
    ## Bounded concurrency across hosts is the separate `omniscape` targets project driven by
    ## `crew.ssh` (see docs/cariboo-extension-plan.md B2'.1), deliberately *not* a controller group.
    ##
    ## Defined conditionally because `targets` fails with "cannot branch over empty target", and the
    ## default `BC_CONN_OMNISCAPE=none` selects no runs -- the usual `tar_make()` path.
    if (omniscape_any_selected()) {
      tar_target(
        name = omniscape_run,
        command = run_omniscape(
          omniscape_scripts_to_run,
          julia_threads = omniscape_thread_setting(),
          ## dependency only: without it a composite rebuilt with new values at the same path
          ## leaves every run looking current (see `run_omniscape()`)
          inputs = c(resistance_composite, sourcewt_composite)
        ),
        format = "file",
        pattern = map(omniscape_scripts_to_run),
        deployment = "main"
      )
    } else {
      tar_target(
        name = omniscape_run,
        command = character(0),
        format = "file",
        deployment = "main"
      )
    },

    tar_target(
      name = connectivity_categories,
      command = connectivity_category_rasters(
        omniscape_run,
        study_area = study_area_boundary,
        dest_dir = district_path("outputs", district)
      ),
      format = "file"
    ),

    tar_target(
      name = connectivity_category_pngs,
      command = connectivity_category_maps(
        omniscape_run,
        study_area = study_area_boundary,
        dest_dir = district_path("figures", district),
        label = .(map_label)
      ),
      format = "file"
    ),

    ## Clipped to `study_area_boundary`, the UNBUFFERED district. The layers above were derived
    ## against the buffered one so the moving window has room; summarising over that margin would
    ## report land outside the district.
    tar_target(
      name = omniscape_summary,
      command = zonal_summaries(
        omniscape_run,
        study_area_boundary,
        LCC_tif,
        LU_gpkg,
        BEC_gpkg,
        moose_wetlands_gpkg,
        MDWR_gpkg,
        OGMA_gpkg,
        parks_gpkg,
        wetlands_gpkg,
        WHA_gpkg
      ),
      format = "file"
    )
  )))
}

#' Omniscape targets for the historical epochs (plan §D, task D4)
#'
#' [omniscape_run_targets()] once per epoch. `BC_CONN_OMNISCAPE` decides whether any run launches,
#' for the epochs exactly as for the current condition.
#'
#' A bounded epoch's lost-age variants (issue #14) are run too, named by `variant`, and one table per
#' bounded epoch compares their current and connectivity categories with the drawn epoch's.
#'
#' @param epochs integer years, from [historical_epochs()]; none builds no targets
#' @param bounds the variants to run, from [lost_age_bounds()]
#'
#' @returns list of targets
historical_omniscape_targets <- function(epochs, bounds = lost_age_bounds(epochs = epochs)) {
  if (length(epochs) == 0L) {
    return(list())
  }

  epoch_runs <- tarchetypes::tar_map(
    values = list(epoch = epochs),
    names = "epoch",
    omniscape_run_targets(epoch = TRUE)
  )
  if (nrow(bounds) == 0L) {
    return(epoch_runs)
  }

  summaries <- lapply(unique(bounds$epoch), function(e) {
    versions <- lost_age_bound_versions(bounds, e)
    by_version <- function(stem) {
      as.call(c(quote(list), lapply(versions, function(s) as.name(paste0(stem, s)))))
    }
    run_names <- as.call(c(
      quote(c),
      lapply(versions, function(s) {
        if (nzchar(s)) {
          bquote(paste(OMNISCAPE_VINTAGE, district$key, .(sub("^_", "", s)), sep = "_"))
        } else {
          quote(paste(OMNISCAPE_VINTAGE, district$key, sep = "_"))
        }
      })
    ))
    targets::tar_target_raw(
      name = paste0("lost_age_bound_current_", e),
      command = bquote(write_lost_age_bounds(
        lost_age_bound_current(
          .(by_version("omniscape_run")),
          .(by_version("connectivity_categories")),
          .(run_names)
        ),
        file.path(
          district_path("outputs", district),
          .(paste0("lost_age_bounds_", e, "_current.csv"))
        )
      )),
      format = "file"
    )
  })

  list(
    epoch_runs,
    tarchetypes::tar_map(
      values = list(variant = bounds$variant),
      names = "variant",
      omniscape_run_targets(epoch = TRUE, suffix = quote(variant))
    ),
    summaries
  )
}


#' Targets for one district's Omniscape project
#'
#' Consumes the prep project's outputs as `format = "file"` inputs, so this project's expensive
#' targets are invalidated only by their actual inputs changing.
#'
#' @returns list of targets
#'
#' @export
omniscape_targets <- function() {
  list(
    tar_target(district, active_district(), deployment = "main"),

    ## Inputs from the prep project, by path. `district_agg_factors()` decides how many
    ## resolutions exist, so a 90 m-only district simply has fewer branches here -- which is the
    ## whole of the 30 m conditional.
    ## Branches over `agg_fact_lcc`, not a stem returning several paths. The configuration targets
    ## below map over these, and `targets` refuses to branch over a `format = "file"` stem:
    ## "Patterns must only branch over explicitly declared targets... if you branch over a target
    ## with format = 'file', then that target must also be a pattern."
    ##
    ## The dataprep factory produces these the same way, one branch per aggregation factor, so the
    ## two sides of the seam agree on how many there are: two for the reference district (30 m and
    ## 90 m), one for the rest.
    tar_target(
      name = agg_fact_lcc,
      ## The two flags are read HERE, where the pipeline is defined, and `!!` bakes their values
      ## into the command text -- so they are part of this target's identity rather than a runtime
      ## read `targets` cannot see. Setting a flag invalidates the target; so does unsetting it.
      ##
      ## An always-cue was the obvious alternative and is wrong twice over. It only invalidates in
      ## one direction -- the stale value survives unsetting the flag -- and because an always-cue
      ## target is by definition always outdated, `tar_outdated()` reported this target and its
      ## entire downstream raster chain, 22 targets, as outdated even on a fully built store. That
      ## is the number the rebuild drivers print to decide whether a district is finished.
      ##
      ## Reading them at definition time also settles the `crew.ssh` question: workers do not
      ## inherit this session's environment, and now they never need to.
      command = district_agg_factors(
        district,
        !!Sys.getenv("BC_CONN_AGG_FACTORS", ""),
        !!resolution_study_enabled()
      ),
      deployment = "main"
    ),
    omniscape_run_targets(),

    ## Historical epochs (plan §D): off unless `BC_CONN_EPOCHS` asks for them
    historical_omniscape_targets(historical_epochs()),
    tar_target(
      name = quantiles_nn_dists,
      command = read_csv_file(
        file.path(district_path("inputs", district), "quantiles_nn_dists.csv")
      )
    ),
    tar_target(
      name = quantiles_all_dists,
      command = read_csv_file(
        file.path(district_path("inputs", district), "quantiles_all_dists.csv")
      )
    ),

    ## Measured resource use for every run made.
    ##
    ## The destination is passed rather than left to the function's default, which resolves through
    ## `get_path()` and is district-blind: every district's omniscape project would write the same
    ## repo-level `Outputs/omniscape_benchmarks.csv` and race for it on shared storage, whichever
    ## finished last winning. That is the failure the note about the README below describes, and
    ## it applied here too.
    tar_target(
      name = omniscape_benchmarks_csv,
      command = omniscape_benchmark_table(
        omniscape_run,
        dest_dir = district_path("benchmarks", district)
      ),
      format = "file"
    ),

    ## Connectivity categories, and maps of them for presentations.
    ##
    ## The categorical map is what the results are read and presented from: each location sorted by
    ## how much movement it carries against how much it could. Producing it here means every
    ## district gets the same categories, from the same cut-offs, on the same palette, rather than
    ## each being reclassified by hand downstream.
    ##
    ## Clipped to the UNBUFFERED boundary. Omniscape's moving window needs a buffer, so the run
    ## rasters reach well past the district; that margin is not a result, and counting it changes
    ## the category shares substantially.
    ##
    ## Deliberately NOT branched over `omniscape_run`. With `BC_CONN_OMNISCAPE` unset -- the usual
    ## `tar_make()` -- no runs exist, and `targets` fails with "cannot branch over empty target";
    ## the functions take the whole vector and return `character(0)` when it is empty.
    tar_target(
      name = study_area_boundary,
      command = district_study_area(district),
      format = "file"
    ),

    ## Layers for the zonal summaries, imported from the prep project BY PATH -- the same seam as
    ## `resistance_composite` and `quantiles_*` above. Dataprep already publishes every one of these
    ## with `save_gpkg()`, so nothing is recomputed here and no second copy is kept; these targets
    ## name the published files and track their contents.
    ##
    ## They exist because `omniscape_summary` referenced `LCC`, `LU`, `BEC` and the rest as bare
    ## symbols. Those are targets of the PREP project and have never existed in this one, so the
    ## target could only ever have failed. Nothing caught it for the same reason the connectivity
    ## categories went unnoticed: `zonal_summaries()` returns early when no runs exist, and R's lazy
    ## evaluation means the arguments are never forced, so with `BC_CONN_OMNISCAPE` unset -- the
    ## usual `tar_make()` -- the target reported as built without ever reading a layer.
    tar_target(
      name = LCC_tif,
      command = district_input_layer(district, paste0(district$key, "_LCC.tif"), "rasters"),
      format = "file"
    ),
    tar_target(
      name = LU_gpkg,
      command = district_input_layer(district, "landscape_units.gpkg"),
      format = "file"
    ),
    tar_target(
      name = BEC_gpkg,
      command = district_input_layer(district, "BEC.gpkg"),
      format = "file"
    ),
    tar_target(
      name = moose_wetlands_gpkg,
      command = district_input_layer(district, "moose_wetlands.gpkg"),
      format = "file"
    ),
    tar_target(
      name = MDWR_gpkg,
      command = district_input_layer(district, "MDWR.gpkg"),
      format = "file"
    ),
    tar_target(
      name = OGMA_gpkg,
      command = district_input_layer(district, "OGMA_current.gpkg"),
      format = "file"
    ),
    tar_target(
      name = parks_gpkg,
      command = district_input_layer(district, "parks.gpkg"),
      format = "file"
    ),
    tar_target(
      name = wetlands_gpkg,
      command = district_input_layer(district, "wetlands.gpkg"),
      format = "file"
    ),
    tar_target(
      name = WHA_gpkg,
      command = district_input_layer(district, "WHA.gpkg"),
      format = "file"
    ),

    ## No README target here, deliberately. `README.qmd` is a REPOSITORY-level document, not a
    ## per-district output: three districts rendering it would race on one path on shared storage,
    ## and whichever finished last would win. It was copied in from `_targets.R` when this factory
    ## was written. The only `tar_quarto()` for it is in the retired `main`, which does not run, so
    ## nothing renders it automatically: `quarto render README.qmd` by hand.

    ## The receipt IS per-district -- it records the environment a district's runs were produced in,
    ## which differs by machine and by when the district was built. Same reasoning as the README
    ## applies to the path: writing every district's receipt to one repo-root `INFO.md` would have
    ## them overwrite each other.
    tar_target(
      name = reproducibility_receipt,
      command = write_reproducibility_receipt(district_receipt_path(district)),
      format = "file"
    )
    ## TODO: add julia and omniscape info?
  )
}

## Small IO helpers for the prep -> omniscape seam. Kept here rather than in `R/data_prep.R` so
## that adding them cannot alter any hash the stored Quesnel pipeline depends on.

#' @export
save_csv <- function(x, dst) {
  ## Write the NAMES as a column. `write.csv(row.names = FALSE)` discards them, and the names are
  ## the payload here: `write_omniscape_config()` selects its radius with
  ## `patch_distances[[paste0(q, "%")]]`, so a nameless vector makes the radius unreachable.
  utils::write.csv(
    data.frame(quantile = names(x), value = as.numeric(x)),
    dst,
    row.names = FALSE
  )

  dst
}

#' @export
read_csv_file <- function(path) {
  ## `check.names = FALSE` keeps "25%" and "100%" intact; make.names() would mangle them to "X25."
  df <- utils::read.csv(path, check.names = FALSE)

  stats::setNames(df$value, df$quantile)
}
