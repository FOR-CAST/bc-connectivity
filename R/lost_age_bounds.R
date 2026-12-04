## Bounds on the imputed pre-disturbance ages (issue #14).
##
## Every lost stand at a historical epoch gets an age drawn from donors (`impute_lost_age()`). To say
## how much of any change the draw could account for, a bounded epoch is built twice more, with every
## lost stand at the donor 10th and then 90th percentile instead of a draw. The two variants run the
## whole seral chain and Omniscape beside the production epoch, under their own names
## (`forest_patches_final_1995_q10.gpkg`), and the functions below compare them.

## Which epochs to bound, from `BC_CONN_LOST_AGE_BOUNDS`: unset or empty bounds none, `"all"` bounds
## every built epoch, and a comma-separated list bounds those. A bounded epoch must also be built
## (`BC_CONN_EPOCHS`), because its variants share that epoch's disturbance history and donor table.
##
## Returns one row per variant: the epoch, the variant label used in target and file names, and the
## donor quantile its lost stands are set to.
lost_age_bounds <- function(
  flag = Sys.getenv("BC_CONN_LOST_AGE_BOUNDS", ""),
  epochs = historical_epochs(),
  probs = c(q10 = 0.1, q90 = 0.9)
) {
  none <- data.frame(epoch = integer(0), variant = character(0), lost_prob = numeric(0))
  flag <- tolower(trimws(flag))
  if (!nzchar(flag)) {
    return(none)
  }

  bounded <- if (flag == "all") {
    epochs
  } else {
    suppressWarnings(as.integer(trimws(strsplit(flag, ",", fixed = TRUE)[[1]])))
  }
  if (anyNA(bounded)) {
    stop("BC_CONN_LOST_AGE_BOUNDS must be \"all\" or a list of years, e.g. \"1995\"", call. = FALSE)
  }
  missing <- setdiff(bounded, epochs)
  if (length(missing)) {
    stop(
      sprintf(
        "BC_CONN_LOST_AGE_BOUNDS names %s, which BC_CONN_EPOCHS does not build",
        paste(missing, collapse = ", ")
      ),
      call. = FALSE
    )
  }

  bounded <- sort(unique(bounded))
  if (!length(bounded)) {
    return(none)
  }
  out <- expand.grid(q = names(probs), epoch = bounded, stringsAsFactors = FALSE)
  data.frame(
    epoch = as.integer(out$epoch),
    variant = paste(out$epoch, out$q, sep = "_"),
    lost_prob = unname(probs[out$q])
  )
}

## The versions a bounded epoch's comparison covers, as the suffix each one's target names carry:
## the current condition (none), the drawn epoch (`_1995`) and its variants (`_1995_q10`). Named by
## version, which is what the comparison tables report.
lost_age_bound_versions <- function(bounds, epoch) {
  v <- bounds$variant[bounds$epoch == epoch]
  c(
    current = "",
    drawn = paste0("_", epoch),
    stats::setNames(paste0("_", v), sub("^[0-9]+_", "", v))
  )
}

## Write a comparison table to `path`, for a `format = "file"` target.
write_lost_age_bounds <- function(x, path) {
  fs::dir_create(dirname(path))
  utils::write.csv(x, path, row.names = FALSE)
  path
}

## Landscape measures for each version of a bounded epoch: area by seral stage from the seral layer,
## and old and mature-plus-old interior forest from the final patches. `seral_gpkgs` and
## `patches_gpkgs` are named by version (e.g. `current`, `drawn`, `q10`, `q90`) and must share names.
## Areas are planar hectares. Returns a long table: `version`, `measure`, `ha`.
lost_age_bound_landscape <- function(seral_gpkgs, patches_gpkgs) {
  stopifnot(
    !is.null(names(seral_gpkgs)),
    setequal(names(seral_gpkgs), names(patches_gpkgs))
  )

  rows <- lapply(names(seral_gpkgs), function(k) {
    s <- terra::vect(seral_gpkgs[[k]])
    s_ha <- spatialutils::expanse_planar(s) / 1e4
    seral <- tapply(s_ha, factor(s$Seral, levels = c("Early", "Mid", "Mature", "Old")), sum)
    seral[is.na(seral)] <- 0
    rm(s)

    p <- terra::vect(patches_gpkgs[[k]])
    p_ha <- spatialutils::expanse_planar(p) / 1e4
    data.frame(
      version = k,
      measure = c(
        paste(names(seral), "seral"),
        "Old interior forest",
        "Mature and old interior forest"
      ),
      ha = c(
        unname(seral),
        sum(p_ha[!is.na(p$old_interior)]),
        sum(p_ha[!is.na(p$matold_interior)])
      )
    )
  })
  do.call(rbind, rows)
}

## Omniscape measures for each version of a bounded epoch, per configuration: mean cumulative current,
## and the share of cells in the same connectivity category as `reference` (the drawn version).
##
## `run_dirs` and `category_tifs` are lists named by version, each holding what `omniscape_run` and
## `connectivity_categories` return for that version; `run_names` gives each version's run name, so a
## configuration is what follows it in the run directory's name (`p90_r29_bs3`). Configurations a
## version has not run are left out. Returns `version`, `config`, `mean_current`, `same_category`.
lost_age_bound_current <- function(run_dirs, category_tifs, run_names, reference = "drawn") {
  stopifnot(
    !is.null(names(run_dirs)),
    setequal(names(run_dirs), names(category_tifs)),
    setequal(names(run_dirs), names(run_names)),
    reference %in% names(run_dirs)
  )

  config_of <- function(paths, run_name) {
    b <- sub("_categories[.]tif$", "", basename(paths))
    prefix <- paste0(run_name, "_")
    ifelse(startsWith(b, prefix), substring(b, nchar(prefix) + 1L), NA_character_)
  }
  runs <- lapply(names(run_dirs), function(k) {
    d <- omniscape_run_dirs(run_dirs[[k]])
    tifs <- unlist(category_tifs[[k]], use.names = FALSE)
    data.frame(
      version = rep(k, length(d)),
      config = config_of(d, run_names[[k]]),
      run_dir = d,
      categories = tifs[match(config_of(d, run_names[[k]]), config_of(tifs, run_names[[k]]))]
    )
  })
  runs <- do.call(rbind, runs)
  empty <- data.frame(
    version = character(0),
    config = character(0),
    mean_current = numeric(0),
    same_category = numeric(0)
  )
  if (!nrow(runs)) {
    return(empty)
  }

  ref <- runs[runs$version == reference, , drop = FALSE]
  rows <- lapply(seq_len(nrow(runs)), function(i) {
    r <- runs[i, ]
    cur <- terra::values(terra::rast(file.path(r$run_dir, "cum_currmap.tif")), mat = FALSE)
    same <- NA_real_
    j <- match(r$config, ref$config)
    if (!is.na(j) && !is.na(r$categories) && !is.na(ref$categories[j])) {
      a <- terra::values(terra::rast(r$categories), mat = FALSE)
      b <- terra::values(terra::rast(ref$categories[j]), mat = FALSE)
      ok <- !is.na(a) & !is.na(b)
      same <- mean(a[ok] == b[ok])
    }
    data.frame(
      version = r$version,
      config = r$config,
      mean_current = mean(cur[is.finite(cur)]),
      same_category = same
    )
  })
  do.call(rbind, rows)
}
