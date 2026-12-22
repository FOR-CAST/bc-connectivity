# Functional Ecological Networks for Landscape and Wildlife Objectives and Outcomes

Last updated: 2026-12-03

This repository contains code to produce a connectivity map for the
intactness of old forests to inform biodiversity management for the
Quesnel Natural Resource District (NRD). This connectivity case study is
part of Phase 3 of an Ecological Corridors project led by Travis
Heckford, to develop analytical tools for practitioners to implement
Connectivity, Corridors, and Functional Ecological Networks (C-C-FEN).

**Authors and contributors:**

- Alex Chubaty (<achubaty@for-cast.ca>);
- Travis Heckford (<Travis.Heckford@gov.bc.ca>);
- Ryan Jackalin (<Ryan.Jackalin@gov.bc.ca>);
- Cole Wiltse;

# Overview

Relevant feature layers were compiled to build a database of shapefiles
for circuit theory–based connectivity modelling (e.g., McRae *et al.*
2008; McRae *et al.* 2016) using
[Omniscape](https://github.com/Circuitscape/Omniscape.jl) (Landau *et
al.* 2021).

After originally following a human disturbance-based connectivity
modelling approach (McRae *et al.* 2016), the decision to switch to a
biodiversity emphasis for modelling was made to better distinguish the
ecological values of forest ages.

## Workflow

This project uses a [`targets`](https://docs.ropensci.org/targets/)
workflow.

The pipeline runs once per Natural Resource District, as a pair of
projects – a `dataprep` project ending at the Omniscape inputs, and an
`omniscape` project that consumes them. `_targets.yaml` names them;
`TAR_PROJECT` selects one.

``` bash
## Prepare one district's inputs:
TAR_PROJECT=_targets_dataprep_quesnel Rscript-4.5.3 -e 'targets::tar_make()'

## Then run Omniscape for it (opt-in; see BC_CONN_OMNISCAPE below):
TAR_PROJECT=_targets_omniscape_quesnel Rscript-4.5.3 -e 'targets::tar_make()'

## Visualize the target dependencies for a project:
TAR_PROJECT=_targets_dataprep_quesnel Rscript-4.5.3 -e 'targets::tar_visnetwork()'
```

Substitute `chilcotin` or `hundred_mile` for `quesnel` to run another
district. Each district’s inputs and results live under its own key –
`Data/processed/<district>/`, `Data/processed/rasters/<district>/`,
`Outputs/<district>/` – so districts never overwrite one another.

There is no default project: `TAR_PROJECT` is required. A bare
`targets::tar_make()` resolves to `_targets.R`, which is the retired
single-district Quesnel pipeline and refuses to run.

Long runs should be started detached, so they survive an SSH or IDE
disconnect from the compute node:

``` bash
scripts/run_pipeline.sh              # detached; reattach with `tmux attach -t bc-conn`
scripts/run_pipeline.sh --attach     # foreground instead
```

This wraps the whole pipeline rather than just the Omniscape runs.
`processx` kills its children when the R session exits, so detaching
only the Julia subprocess would not help: if the session dies, `targets`
loses the run regardless.

- If you use VS Code or Positron, the
  [`tarborist`](https://github.com/tylermorganwall/tarborist) extension
  shows the target graph and each target’s status in the editor, which
  is handy for a pipeline this size.

The spatial steps are dispatched to `crew` workers. Thread-pool settings
(`OMP_NUM_THREADS`) and `terra` options live in `.Rprofile` rather than
`_targets.R`, because workers start their own R sessions that load
`.Rprofile` but never source `_targets.R`.

Environment variables control how much of the machine the run takes:

| Variable | Default | Effect |
|----|----|----|
| `BC_CONN_AGG_FACTORS` | *(per district)* | set the resolutions directly, e.g. `1` for 30 m alone or `1 3` for both. Overrides `BC_CONN_RESOLUTION_STUDY`. |
| `BC_CONN_EPOCHS` | unset | historical epochs to build in the `dataprep` projects: `all` (1995 to 2020, every 5 years) or a list such as `1995,2005`. Each re-runs the patch chain from back-cast stand ages; 2025 is the current condition. Also writes `interval_disturbance.csv`, the disturbance between epochs by landscape unit and BEC zone. Each epoch's roads are today's minus those dated, by tenure road award, after it; every district writes the dates (`roads_dated.gpkg`) and the road length at each date (`roads_by_epoch.csv`), with or without epochs. |
| `BC_CONN_JULIA_THREADS` | *(per configuration)* | Julia threads per Omniscape run. Unset, each run is sized from its window: 8 threads for small windows (more threads make those *slower*), 16 for medium, 64 for large. Set it to force one value everywhere. |
| `BC_CONN_JULIA_THREADS_MAX` | `64` | ceiling on that per-configuration choice, and so on memory, which is linear in threads: 2.32 GB/thread at the 90 m regional radius. Set it on a shared host instead of forcing `BC_CONN_JULIA_THREADS`, which would also slow the small-window runs. |
| `BC_CONN_LOST_AGE_BOUNDS` | unset | historical epochs to bound for the filled (imputed) pre-disturbance ages: `all` or a list such as `1995`, each also in `BC_CONN_EPOCHS`. Each bounded epoch is built twice more, with every filled stand at the 10th and then the 90th percentile of its donor ages, through the patch chain and, in the `omniscape` projects, Omniscape. Writes `lost_age_bounds_<epoch>_landscape.csv` and `lost_age_bounds_<epoch>_current.csv`, comparing them with the drawn epoch and the current condition. Set it the same way for both projects of a district. |
| `BC_CONN_OMNISCAPE` | `none` | which Omniscape configurations to run: `none`, `nn`, `alldist`, or `all` |
| `BC_CONN_OMNISCAPE_BENCH` | unset | e.g. `2x3` to also write tiled configurations for benchmarking |
| `BC_CONN_OMNISCAPE_MEMMAX` | `50%` | memory cap for an Omniscape run, enforced with a systemd/cgroup scope; `none` disables it |
| `BC_CONN_RESOLUTION_STUDY` | unset | `1` rebuilds the 30 m series alongside 90 m, for the resolution-equivalence comparison. Only Quesnel has one. |
| `BC_CONN_WORKERS` | `min(availableCores() - 2, 64)` | number of `crew` workers |

By default the `dataprep` project prepares every Omniscape input, and
the `omniscape` project stops short of launching the runs themselves,
which take hours to days each.

### Debugging

See <https://books.ropensci.org/targets/debugging.html> for help.

``` r
## Run the workflow verbosely
tar_make(reporter = "verbose")

## Run in the current session, for use with browser()
tar_make(callr_function = NULL, use_crew = FALSE, as_job = FALSE)
```

### Tests

Patch construction is covered by a small standalone `testthat` suite
that checks the interior-forest areas against a synthetic concentric
case with closed-form answers:

``` r
targets::tar_source()
testthat::test_dir("tests/testthat")
```

![](workflow_summary.png)

### Directory structure

    .
    ├── _dependencies.R
    ├── _targets_dataprep.R
    ├── _targets_omniscape.R
    ├── _targets.R
    ├── _targets.yaml
    ├── .claude
    ├── .github
    ├── .gitignore
    ├── .Rprofile
    ├── .vscode
    ├── air.toml
    ├── bc-connectivity.Rproj
    ├── CITATION.cff
    ├── citations
    ├── CLAUDE.md
    ├── docker
    ├── INFO.md
    ├── LICENSE.md
    ├── Omniscape
    ├── R
    ├── README.md
    ├── README.qmd
    ├── renv
    ├── renv.lock
    ├── reports
    ├── scripts
    ├── tests
    ├── workflow_patches.png
    ├── workflow_seral.png
    ├── workflow_summary.png
    └── workflow.png

Directories created locally when the workflow runs – `Data/`,
`Outputs/`, `Teams/`, and `_targets/` – are not tracked in git and so
are not listed above. See [Data access](#data-access) for how to
populate `Data/`.

## Data sources

The `R` programming language and environment for statistical computing
(R Core Team 2025) was used for compiling spatial data, using the
[`bcdata`](https://github.com/bcgov/bcdata) (Teucher *et al.* 2021) and
[`bcmaps`](https://github.com/bcgov/bcmaps) (Teucher *et al.* 2024)
packages wherever possible; manual downloads were used as needed from
government repositories.

All vector data layers were projected to a common CRS and clipped to a
boundary of the Quesnel NRD using the `sf` package (Pebesma 2018;
Pebesma & Bivand 2023).

**Planning Area Boundaries:**

- Landscape Units of British Columbia
  [🔗](https://catalogue.data.gov.bc.ca/dataset/11277e35-d8be-47e4-bb1f-c38e393179c6%3E);

- Natural Resource District Boundaries
  [🔗](https://catalogue.data.gov.bc.ca/dataset/0bc73892-e41f-41d0-8d8e-828c16139337/resource/2d9d0a5c-bdf7-47e8-9038-103a93e6205a);

**Landcover:**

- Land Cover of Canada (2020)
  [🔗](https://open.canada.ca/data/en/dataset/ee1580ab-a23d-4f86-a09b-79763677eb47/resource/f1ba2faa-ff10-4526-815a-c57b99eef1bb);

**Environmental Features:**

- BC Cumulative Effects Framework Forest Disturbance (2024) – **not
  publicly distributed**; see [Data access](#data-access);

- Biogeoclimatic Ecosystem Classification (BEC)
  Zone/Subzone/Variant/Phase map (version 13.1, July 8, 2026)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/f358a53b-ffde-4830-a325-a5a03ff672c3);

- Leading Group for the Cariboo Region
  [🔗](https://catalogue.data.gov.bc.ca/dataset/leading-group-for-the-cariboo-region);

- Vegetation Resource Inventory (VRI) Forest Vegetation Composite Rank 1
  Layer (R1) (2025)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/2ebb35d8-c82f-4a17-9c96-612ac3532d55);

**Primary Biodiversity Features:**

- BC Parks, Ecological Reserves, and Protected Areas
  [🔗](https://catalogue.data.gov.bc.ca/dataset/1130248f-f1a3-4956-8b2e-38d29d3e4af7);

- Old Growth Management Areas (OGMAs)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/1b30f3bd-0ad0-4128-916b-66c6dd91dea4);

**Secondary Biodiversity Features:**

- High Value Moose Wetlands (HVMW) from Cariboo Chilcotin Land Use Plan
  [🔗](https://catalogue.data.gov.bc.ca/dataset/2c02040c-d7c5-4960-8d04-dea01d6d3e9f);

- Mule Deer Winter Range Habitat Management Zones - Cariboo Region
  [🔗](https://catalogue.data.gov.bc.ca/dataset/a60d7b6e-88b2-4105-95e2-aaf6cc3468cf)
  – **no longer publicly available**; see [Data access](#data-access);

- Freshwater Atlas Wetlands
  [🔗](https://catalogue.data.gov.bc.ca/dataset/93b413d8-1840-4770-9629-641d74bd1cc6);

- Wildlife Habitat Areas (WHAs)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/b19ff409-ef71-4476-924e-b3bcf26a0127);

**Water Features:**

- Freshwater Atlas Lakes
  [🔗](https://catalogue.data.gov.bc.ca/dataset/cb1e3aba-d3fe-4de1-a2d4-b8b6650fb1f6);

- Freshwater Atlas Rivers
  [🔗](https://catalogue.data.gov.bc.ca/dataset/f7dac054-efbf-402f-ab62-6fc4b32a619e);

- Freshwater Atlas Stream Network
  [🔗](https://catalogue.data.gov.bc.ca/dataset/92344413-8035-4c08-b996-65a9b3f62fca);

**Anthropogenic Disturbance Features:**

<!-- TODO: Human Disturbance currently not used -->

- BC Cumulative Effects Framework Human Disturbance (2023)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/bc-cumulative-effects-framework-human-disturbance-current);

- Cariboo Consolidated Roads
  [🔗](https://catalogue.data.gov.bc.ca/dataset/cariboo-consolidated-roads);

- Forest Tenure Road Section Lines (award dates, for roads in the
  historical epochs)
  [🔗](https://catalogue.data.gov.bc.ca/dataset/forest-tenure-road-section-lines);

- Railway Track Lines
  [🔗](https://catalogue.data.gov.bc.ca/dataset/4ff93cda-9f58-4055-a372-98c22d04a9f8);

## Data access

No input data are distributed with this repository. The `Data/`
directory is created locally when the workflow runs.

**Publicly available layers.** Everything listed above except the Forest
Disturbance and Mule Deer Winter Range layers downloads automatically as
part of the `targets` workflow, via the
[`bcdata`](https://github.com/bcgov/bcdata) and
[`bcmaps`](https://github.com/bcgov/bcmaps) packages or by direct
download from the BC Data Catalogue and Open Government Portal. No
account, API key, or credential is required.

The province-wide layers are identical for every district, so they are
fetched once into `Data/raw/` by the `shared_inputs` target rather than
by each step that reads them. That directory is shared, and on a setup
where it is on network storage it is shared between machines too, so the
fetch is written to be safe to run from several districts and several
hosts at the same time: one caller downloads while the rest wait, and
each file is only moved to its final name once it is complete. Running
the three districts concurrently therefore needs nothing set up
beforehand – a bare `tar_make()` on each is enough.

**Restricted layer.** The **BC Cumulative Effects Framework Forest
Disturbance** layer (`BC_CEF_Forest_Disturbance_2025.gdb`, received
2026-12-03) is a CEF Custom Product. It is not available through the `bcdata` package or
the BC Data Catalogue, and it is not redistributed here. The workflow
will stop with an error if it is missing.

To request access, contact the project data steward:

- **Travis Heckford**, Government of British Columbia –
  <Travis.Heckford@gov.bc.ca>

Please describe your intended use when requesting the data. Once
obtained, place the geodatabase in the workflow’s download directory so
that the following path resolves:

    Data/raw/BC_CEF_Forest_Disturbance_2025.gdb

The workflow will then proceed normally. Note that the Forest
Disturbance layer drives the Simple Inferred Forest Age (SIFA) and seral
stage calculations, so the connectivity results cannot be reproduced
without it.

**Withdrawn layer.** The **Mule Deer Winter Range Habitat Management
Zones - Cariboo Region** layer was downloaded from the BC Data Catalogue
until its record began returning HTTP 403 (first seen 2026-10-29). The
workflow now reads the copy each district downloaded before then
(Cariboo-Chilcotin on 2026-09-02, 100 Mile House on 2026-09-09, Quesnel
on 2026-09-16), already clipped to that district’s buffered study area,
from:

    Data/raw/MDWR/<district>.rds

The workflow will stop with an error if the file for a district is
missing; contact the data steward above for a copy.

## Data licence and attribution

The **code** in this repository and the **input data** it consumes are
licensed separately. See [Licence](#licence) for the code.

Most input layers are published by the Government of British Columbia
through the [BC Data Catalogue](https://catalogue.data.gov.bc.ca) under
the [Open Government Licence – British
Columbia](https://www2.gov.bc.ca/gov/content/data/open-data/open-government-licence-bc),
which requires attribution:

> Contains information licensed under the Open Government Licence –
> British Columbia.

The Land Cover of Canada (2020) layer is published by Natural Resources
Canada through the [Open Government Portal](https://open.canada.ca)
under the [Open Government Licence –
Canada](https://open.canada.ca/en/open-government-licence-canada), which
requires attribution:

> Contains information licensed under the Open Government Licence –
> Canada.

The BC Cumulative Effects Framework Forest Disturbance layer is **not**
an open-licensed product. Its terms of use are set by the data steward
at the time of release; check them before redistributing that layer or
any derived product from which it can be reconstructed.

Individual datasets may carry their own terms, currency, and accuracy
statements. Consult the linked catalogue record for each layer before
relying on it, and verify licensing before redistributing any derived
data products.

## Moving window size

An interpatch assessment for the study area was conducted in `R` to
inform the buffer size of data and the moving window radii required for
Omniscape.

Simple Inferred Forest Age (SIFA) from the Forest Disturbance layer was
joined with VRI (dominant species) and Natural Disturbance Type and BEC
Zone (NDT-BEC) layers to identify landscape patches following the Forest
Biodiversity Cumulative Effects Framework (§3.2.2, Provincial Forest
Biodiversity Technical Working Group 2020).

We calculate patch area and other statistics for all seral stages by
NDT-BEC.

We calculate edge-to-edge distances for all and nearest-neighbour old
seral stage patches, to inform the selection of moving window size for
subsequent connectivity analyses.

**All interpatch distances (quantiles)**

    # A tibble: 1 × 5
       `0%`  `25%`  `50%`   `75%`  `100%`
      <dbl>  <dbl>  <dbl>   <dbl>   <dbl>
    1     0 42857. 74574. 117060. 364519.

We selected the 25th percentile value of all interpatch distances as the
maximum search radius (42.9 km).

**Nearest neighbour interpatch distances (quantiles)**

              0%           1%           2%           3%           4%           5% 
    0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 
              6%           7%           8%           9%          10%          11% 
    0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 
             12%          13%          14%          15%          16%          17% 
    0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 
             18%          19%          20%          21%          22%          23% 
    0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 0.000000e+00 
             24%          25%          26%          27%          28%          29% 
    8.026429e-02 4.639222e-01 8.995795e-01 1.341497e+00 1.794448e+00 2.274208e+00 
             30%          31%          32%          33%          34%          35% 
    2.748989e+00 3.246071e+00 3.695769e+00 3.938109e+00 4.330994e+00 4.782435e+00 
             36%          37%          38%          39%          40%          41% 
    5.205661e+00 5.676341e+00 6.188823e+00 6.655115e+00 7.163916e+00 7.674608e+00 
             42%          43%          44%          45%          46%          47% 
    8.126851e+00 8.652743e+00 9.190081e+00 9.719332e+00 1.004782e+01 1.064354e+01 
             48%          49%          50%          51%          52%          53% 
    1.128213e+01 1.190149e+01 1.260344e+01 1.341930e+01 1.419885e+01 1.503706e+01 
             54%          55%          56%          57%          58%          59% 
    1.585860e+01 1.676363e+01 1.771142e+01 1.865736e+01 1.959911e+01 1.999900e+01 
             60%          61%          62%          63%          64%          65% 
    2.100415e+01 2.203817e+01 2.304932e+01 2.417973e+01 2.543540e+01 2.668534e+01 
             66%          67%          68%          69%          70%          71% 
    2.789201e+01 2.908139e+01 2.955812e+01 3.017336e+01 3.157506e+01 3.308296e+01 
             72%          73%          74%          75%          76%          77% 
    3.472724e+01 3.643012e+01 3.841753e+01 3.989918e+01 4.183904e+01 4.394264e+01 
             78%          79%          80%          81%          82%          83% 
    4.604083e+01 4.865292e+01 5.073663e+01 5.360739e+01 5.682364e+01 5.940401e+01 
             84%          85%          86%          87%          88%          89% 
    6.269522e+01 6.648403e+01 7.061358e+01 7.530228e+01 8.014714e+01 8.587139e+01 
             90%          91%          92%          93%          94%          95% 
    9.213052e+01 9.994196e+01 1.086448e+02 1.191588e+02 1.324290e+02 1.483218e+02 
             96%          97%          98%          99%         100% 
    1.690630e+02 2.009080e+02 2.423389e+02 3.306847e+02 2.566803e+03 
    attr(,"units")
    $numerator
    [1] "m"

    $denominator
    character(0)

    attr(,"class")
    [1] "symbolic_units"
    attr(,"class")
    [1] "units"

We selected the 100th percentile value of the nearest neighbour
interpatch distances as the minimum search radius (2.6 km).

## Connectivity modelling

### Data preparation

R scripts were developed to generate composite resistance and source
weight rasters using the feature layers compiled in the previous steps:

- The resistance values range from 1 to 1000 (low value = high
  biodiversity) ;
- The source weight values range from 0 to 1 (low value = no habitat
  potential).

Rasterization was performed at a 30 m spatial resolution, aligned with
the national 2020 landcover raster, and prepared using the `terra`
package (Hijmans 2025). Feature layers were rasterized from vector data
into a resistance raster and a source weight raster.

#### Input layer creation

Data layers with associated variables and attributes were compiled into
a spreadsheet to organize the downloaded feature data.

A column detailing data treatment for Omniscape was created, including
resistance/source weights rationales, if/how the data was buffered, or
if/how the data was filtered).

Columns were created for the assignment of resistance and source weight
values; where possible, justifications were recorded and used from
peer-reviewed landscape connectivity studies.

**Environmental Features:**

Projected stand age after significant disturbances (Simple Inferred
Forest Age, SIFA) from the Forest Disturbance layer was joined with VRI
(dominant species) and Natural Disturbance Type and BEC Zone (NDT-BEC)
layers.

Each polygon was assigned a seral stage using thresholds following the
Biodiversity Guidebook (British Columbia 1995), and landscape patches
identified following the Forest Biodiversity Cumulative Effects
Framework (§3.2.2, Provincial Forest Biodiversity Technical Working
Group 2020).

![Overview of seral stage workflow](workflow_seral.png)

![Overview of patch size workflow](workflow_patches.png)

Seral stage patch calculations adapted from BC Gov `arcpy` scripts:

<details>

<summary>

Click to expand
</summary>

1.  `get_input_data` loads the seral stage polygons and dissolves by
    seral stage: a. loads `r1_seral_managed` polygon layer, saving as
    `seral_managed`; b. loads `aoi` (LU) study area polygon(s); c. takes
    `seral_managed` polygon layer and repairs geometry, then dissolves
    polygons (`SINGLE_PART`) based on attributes `SERAL_STAGE` and
    `early_less20yrs`, saving as `seral` polygon layer;

2.  `create_old_and_old_mature` creates `OLD` and `OLD_MATURE` feature
    classes: a. takes `seral` polygon layer, adds field/attribute
    `INTERIOR_CATEGORY` with default value `'other'`, then filters
    polygons with `SERAL_STAGE %in% c('old', 'mature')` and sets
    `INTERIOR_CATEGORY = "MO"` for these polygons, saving to
    `x1_mature_old_from_seral` polygon layer; b. takes
    `x1_mature_old_from_seral` polygon layer, dissolves (`SINGLE_PART`,
    `DISSOLVE_LINES`) all polygons based on `INTERIOR_CATEGORY`
    attribute, saving to `x2_dissolved_interior_category` polygon layer;
    c. takes `x2_dissolved_interior_category` polygon layer, filters
    polygons with `INTERIOR_CATEGORY != "MO"` and merges those smaller
    than $1 ha$ with neighbouring polygon with the longest shared
    border, saving to `x3_matold_eliminated_lessthan_1ha` polygon layer;
    d. takes `x3_matold_eliminated_lessthan_1ha` polygon layer, filters
    polygons with `INTERIOR_CATEGORY == "MO"` and adds
    fields/attributes, setting `mature_old = "MO"`,
    `mature_old_patch_size = <AREA>/10000`, then filters polygons with
    `mature_old_patch_size > 0` and adds field/attribute, setting
    `mature_old_patch_category = "patch_class_0_40_ha"`, then filters
    polygons with `mature_old_patch_size > 40` and adds field/attribute,
    setting `mature_old_patch_category = "patch_class_41_80_ha"`, then
    filters polygons with `mature_old_patch_size > 80` and adds
    field/attribute, setting
    `mature_old_patch_category = "patch_class_81_250_ha"`, then filters
    polygons with `mature_old_patch_size > 250` and adds
    field/attribute, setting
    `mature_old_patch_category = "patch_class_250up_ha"`, saving to
    `r1_mature_old_1ha_eliminated` polygon layer; e. takes `seral`
    polygon layer, adds field/attribute `INTERIOR_CATEGORY` with default
    value `'other'`, then filters polygons with `SERAL_STAGE %in% 'old'`
    and sets `INTERIOR_CATEGORY = "O"` for these polygons, saving to
    `x1_old_from_seral` polygon layer; f. takes `x1_old_from_seral`
    polygon layer, dissolves (`SINGLE_PART`, `DISSOLVE_LINES`) all
    polygons based on `INTERIOR_CATEGORY` attribute, saving to
    `x2_dissolved_interior_category_old` polygon layer; g. takes
    `x2_dissolved_interior_category_old` polygon layer, filters polygons
    with `INTERIOR_CATEGORY != "O"` and merges those smaller than $1 ha$
    with neighbouring polygon with the longest shared border, saving to
    `x3_old_eliminated_lessthan_1ha` polygon layer; h. takes
    `x3_old_eliminated_lessthan_1ha` polygon layer, filters polygons
    with `INTERIOR_CATEGORY == "O"` and adds fields/attributes, setting
    `old = "MO"`, `old_patch_size = <AREA>/10000`, then filters polygons
    with `old_patch_size > 0` and adds field/attribute, setting
    `old_patch_category = "patch_class_0_40_ha"`, then filters polygons
    with `old_patch_size > 40` and adds field/attribute, setting
    `old_patch_category = "patch_class_41_80_ha"`, then filters polygons
    with `old_patch_size > 80` and adds field/attribute, setting
    `old_patch_category = "patch_class_81_250_ha"`, then filters
    polygons with `old_patch_size > 250` and adds field/attribute,
    setting `old_patch_category = "patch_class_250up_ha"`, saving to
    `r1_old_1ha_eliminated` polygon layer;

3.  `create_buffers_to_delete` creates multiple sets of buffered
    polygons to be removed from the `OLD`/`OLD_MATURE` feature
    classes: a. takes `seral` polygon layer, copying it for each of the
    buffer distances (nominally $200 m$, $100 m$, $50 m$, $25 m$), and
    saving to polygon layers `x1_200m_to_buffer`, `x1_100m_to_buffer`,
    `x1_50m_to_buffer`, `x1_25m_to_buffer`, respectively; b. takes each
    of polygon layers `x1_200m_to_buffer`, `x1_100m_to_buffer`,
    `x1_50m_to_buffer`, `x1_25m_to_buffer`, dissolves the polygons
    (`SINGLE_PART`), saving to polygon layers `x2_200m_to_buffer_dis`,
    `x2_100m_to_buffer_dis`, `x2_50m_to_buffer_dis`,
    `x2_25m_to_buffer_dis`, respectively; c. takes each of polygon
    layers `x2_200m_to_buffer_dis`, `x2_100m_to_buffer_dis`,
    `x2_50m_to_buffer_dis`, `x2_25m_to_buffer_dis`, filters those
    polygons larger than 1 $ha$ and buffer these to the corresponding
    buffer distance (actually using $200 m$, $101 m$, $52 m$, $25 m$),
    saving polygon layers `x3_200m_to_erase`, `x3_100m_to_erase`,
    `x3_50m_to_erase`, `x3_25m_to_erase`, respectively;

4.  `create_interior_forest` creates interior forest layer by erasing
    relevant buffers from `OLD`/`OLD_MATURE` patches: a. takes
    `r1_old_1ha_eliminated` polygon layer and erases `x3_200m_to_erase`
    from it, saving `x1_old_200_erased` polygon layer; b. takes
    `x1_old_200_erased` polygon layer and erases `x3_100m_to_erase` from
    it, saving `x2_old_100_erased` polygon layer; c. takes
    `x2_old_100_erased` polygon layer and erases `x3_50m_to_erase` from
    it, saving `x4_old_50_erased` polygon layer; d. takes
    `x4_old_50_erased` polygon layer and erases `x3_25m_to_erase` from
    it, saving `x5_old_25_erased` polygon layer; e. takes
    `r1_mature_old_1ha_eliminated` polygon layer and erases
    `x3_200m_to_erase` from it, saving to `x1_matold_200_erased` polygon
    layer; f. takes `x1_matold_200_erased` polygon layer and erases
    `x3_100m_to_erase` from it, saving `x2_matold_100_erased` polygon
    layer; g. takes `x2_matold_100_erased` polygon layer and erases
    `x3_50m_to_erase` from it, saving `x4_matold_50_erased` polygon
    layer; h. takes `x4_matold_50_erased` polygon layer, adds a
    field/attribute, setting `matold_interior = "matold_interior"` for
    polygons with `mature_old == "MO"`, saving to `r1_matold_interior`
    polygon layer; i. takes `x5_old_25_erased` polygon layer, adds a
    field/attribute, setting `old_interior = "old_interior"` for
    polygons with `old == "O"`, saving to `r1_old_interior` polygon
    layer;

5.  `create_patch_size_data` calculates patch sizes: a. takes `seral`
    polygon layer, dissolves (`SINGLE_PART`, `DISSOLVE_LINES`) all
    polygons based on `seral_stage` attribute, and add field/attribute,
    setting `patch_size = "<10 ha"` for polygons with
    `<AREA> <= 100000`, then `patch_size = "11-40 ha"` for polygons with
    `<AREA> > 100000`, then `patch_size = "41-80 ha"` for polygons with
    `<AREA> > 400000`, then `patch_size = "81-250 ha"` for polygons with
    `<AREA> > 800000`, then `patch_size = "251-1000 ha"` for polygons
    with `<AREA> > 2500000`, then `patch_size = "1001-10000 ha"` for
    polygons with `<AREA> > 10000000`, then `patch_size = ">1000 ha"`
    for polygons with `<AREA> > 1000000`, then filters polygons with
    `seral_stage is NULL` setting `seral_stage = NA`, then add
    field/attribute `patch_cat` setting it to
    `paste0(seral_stage, "_", patch_size)`, and finally saving to
    `x1_dissolved_on_seral_stage` polygon layer;

6.  `union_into_final_resultant` creates the final polygon unions: a.
    takes polygon layers `r1_matold_interior`, `r1_old_interior`, and
    `x1_dissolved_on_seral_stage`, repairs geometries, then performs
    union, saving to `r1_patch` polygon layer; b. takes polygon layers
    `r1_patch` and `seral_managed`, repairs geomtries, then unions,
    saving to `r1_final_resultant_union` polygon layer;

</details>

Corresponding resistance and source weight values were subsequently
applied (*e.g.*, early forest = high resistance, old forest = low
resistance; early forest = low source weight, old forest = high source
weight).

**Biodiversity Features:**

General wetlands were assigned moderate resistance (250) and source
weight (0.75), reflecting secondary biodiversity potential.

Other biodiversity features were used for summarizing connectivity
analyses, rather than informing landscape resistance and source weight
values directly:

- BC Parks, Protected Areas, and Ecological Reserves layers;
- Old Growth Management Areas (OGMA);
- Wildlife Habitat Areas (WHA);
- Mule Deer Winter Ranges (MDWR);
- High Value Moose Wetlands (HVMW);

**Anthropogenic Disturbance Features:**

A consolidated roads layer for the Cariboo region was merged with a
provincial railways layer.

Resistance and source weights were applied using tiered values based on
road class, tenure, and usage intensity, with buffers being applied
(25-250 m) representing a negative impact on biodiversity.

**Water Features:**

Lakes, rivers, and streams were assigned high resistance and low source
weight, reflecting barriers to biodiversity for most terrestrial
species.

Stream resistance values varied by stream order, and streams were
buffered by order; S2 and S3 stream buffers were exaggerated to ensure
presence in the 30m raster.

### Composite raster creation

**Resistance:**

To create a composite resistance raster, all feature layer resistance
rasters were combined using the following stacking rules:

- Roads and water features can only increase resistance, not decrease
  it;

- Final composite raster was reclassified to avoid 0 values (set to 1)
  and fill `NA` values as high resistance (1000).

**Source Weight:**

To create a composite source weight raster used inverse logic, all
feature layer source weight rasters were combined using the following
stacking rules:

- Roads and water features can only reduce source weight, never increase
  it;

- `NA` values were replaced with 0 to ensure compatibility with
  Omniscape.

### Omniscape runs

Used Omniscape to produce connectivity maps.

**NOTE:** Omniscape is pinned to 0.6.2, Circuitscape to 5.15.0 and Julia
to 1.11.7, and the pins are deliberate. Omniscape 0.6.3 and later fix
the Julia 1.12 problems
([\#160](https://github.com/Circuitscape/Omniscape.jl/issues/160),
[\#165](https://github.com/Circuitscape/Omniscape.jl/issues/165)) and
run faster, but they require Julia 1.12 and Circuitscape 6, so the three
versions move together.

**Those releases do not reproduce the results this pipeline produces.**
[Omniscape.jl#171](https://github.com/Circuitscape/Omniscape.jl/pull/171)
changes the artifact correction so that cells whose block-source current
sits at solver-noise level get a correction factor of 1, instead of a
factor derived from the ratio of two near-zero currents. That affects
every configuration this pipeline writes. Measured on this study area at
the regional radius, the layer means of cumulative current, flow
potential and normalized current fall by 0.2% to 1.0%, and about 5% of
pixels move by more than 1%.

The pins keep every district comparable with the Quesnel results, so the
upgrade is not planned. If it is ever made, it is a results change, not
a version bump: it needs a measured before-and-after recorded in the
Corrections section below, and it should not be started while production
runs are in flight.

Omniscape runs are launched from the `targets` workflow, so a district’s
whole analysis is two `tar_make()` calls. (This previously had to be
done by hand: R exports `LD_LIBRARY_PATH` pointing at its own bundled
shared libraries, which any Julia subprocess inherits, so Julia resolved
libraries such as `libcurl` against R’s copies and segfaulted on
`using Omniscape`. Dropping that variable from the child environment –
see `julia_env()` in `R/run_omniscape.R` – is all that was needed.)

Because a single run takes hours to days and can need hundreds of GB of
RAM, they are opt-in: set `BC_CONN_OMNISCAPE` to `nn`, `alldist`, or
`all` before running the pipeline. Runs execute sequentially, since each
one already saturates the machine.

The data preparation workflow generates several Omniscape configurations
by adjusting the following:

- *pixel size* (`p`): either 30m or 90m (smaller pixel sizes increase
  computation time but may not produced qualitatively different results
  than larger pixel sizes);
- *radius* (`r`): the moving window size (in pixels), based on the
  results of the nearest neighbour / all nseighbour analyses (the
  smaller `r` value for a given pixel size corresponds to the nearest
  neighbour patch distances, whereas the larger `r` value for a given
  pixel size corresponds to the result of all patch distances);
- *block size* (`bs`): used to speed up computations, set to
  approximately 10% of `r` (in pixels), per (Phillips *et al.* 2021)).

Resistance and source weight rasters can optionally be split into tiles
(`t`) so that runs with large `r` values fit in memory, with
corresponding Omniscape configurations produced for each tile.

**NOTE:** tiles must overlap by at least `2 * radius` for the mosaicked
result to be free of edge artifacts
([Omniscape.jl#75](https://github.com/Circuitscape/Omniscape.jl/issues/75)).
`write_omniscape_config()` computed that overlap in the wrong units
until 2026-08-25, giving 101 pixels of overlap where a radius of 1507 px
needs 3014 – so any previously mosaicked tiled output (including
`2026-01-13_p30_r1802_bs181`) is artifact-ridden and should not be used.
Note also that at a correct overlap the buffered tiles are nearly as
large as the untiled raster for large `r`, so tiling buys very little
there; `ntiles = c(1, 1)` (the current default) runs untiled.

Omniscape configurations produced by the data preparation workflow:

    _No Omniscape runs recorded in this store; set `BC_CONN_OMNISCAPE` and rerun._

Resource use is measured, not estimated: each run is executed under
`time -v`, and its peak resident set size and wall-clock time are
written to `omniscape_metrics.csv` in the run’s output directory.
`targets` records neither – its metadata has `seconds` and the size of
the *stored object*, but nothing about memory – and `crew`’s worker
metrics would instrument the R worker rather than the Julia subprocess
Omniscape actually runs in.

Tiled variants exist to benchmark resource use against the untiled run
rather than because the analysis needs them, so they are opt-in via
`BC_CONN_OMNISCAPE_BENCH`.

Runs execute on a single machine, with the thread count chosen per
configuration by default (see `BC_CONN_JULIA_THREADS`).

#### Thread scaling

Measured 2026-09-02 on a two-socket AMD EPYC 7702 (64 physical cores per
socket), `performance` governor, Julia 1.11.7, at `r` = 477 and
`bs = 75` (1,323 targets). Times are for the solve phase only. Startup
is a fixed serial cost, so including it would flatter the low thread
counts.

| threads | placement  |   solve | speedup | peak RSS |
|--------:|------------|--------:|--------:|---------:|
|      16 | default    | 7,616 s |   1.00x |  32.7 GB |
|      24 | default    | 5,528 s |   1.38x |  49.9 GB |
|      32 | default    | 5,054 s |   1.51x |  72.0 GB |
|      32 | one socket | 4,497 s |   1.69x |  67.5 GB |
|      40 | default    | 4,345 s |   1.75x |  88.3 GB |
|      48 | default    | 3,980 s |   1.91x | 107.5 GB |
|      64 | default    | 3,317 s |   2.30x | 144.1 GB |
|      64 | one socket | 5,123 s |   1.49x |        – |

There is no plateau: throughput keeps improving to 64 threads, but
sublinearly, since four times the threads buys 2.30x. Memory is linear
in thread count, as the accumulator allocation
`2 * nrows * ncols * 8 * nthreads` requires, so in practice the thread
count is set by available RAM rather than by diminishing returns.

Binding to one socket with `numactl --cpunodebind=0` is worth 1.12x at
32 threads and costs 1.54x at 64, because one socket cannot supply 64
physical cores and the pinned run falls back onto SMT siblings. Pin at
or below a socket’s physical core count, never above it.

The curve was measured at 90 m but it transfers. Two 30 m regional runs
at `r` = 1429, identical apart from thread count, give 40 -\> 64 = 1.30x
against 1.31x here, so the scaling holds across a 9x change in window
area and a 4.1x change in per-thread working set. Memory at 30 m came in
at 10.4 GB per thread.

Individual runs can still be launched by hand from a terminal if needed,
e.g.,

``` bash
## NOTE: adjust number of threads (`-t` argument) based on CPU and RAM availability
julia -t 64 Omniscape/2026-01-23_p30_r1507_bs151/script.jl
```

## Corrections (2026-08-25)

Several defects were found in the patch-construction chain. Together
they mean that **any result produced by this pipeline before 2026-08-25
is invalid and must be regenerated** – the patch statistics, both
interpatch-distance distributions, the Omniscape radii derived from
them, the resistance and source-weight rasters, and every Omniscape run.

Measured on the Quesnel NRD, on a final layer covering 2,733,136 ha:

| Defect | Effect on the modelled landscape |
|----|----|
| `patches_create_interior_forest()` erased the 25 m (Mature) edge-influence buffer from the mature+old target as well as the old-only target. Mature stands are part of the mature+old patch, so erasing their own edge influence removed every mature stand plus a 25 m margin. | `patches_interior_forest_mature_old` was numerically identical to `patches_interior_forest_old` (both 326,081.5 ha over 13,783 polygons). Anything reported as “mature+old interior forest” was really old-only interior forest. |
| `patches_create_old_mature()` never dropped the non-target `INTERIOR_CATEGORY` class before the erase (arcpy steps 2d/2h). None of the four buffers cover unclassified (`NA` seral) land, so that land survived the erase. | 165,527 ha of the 326,036 ha “old interior forest” layer – **50.8%** – was not old forest. It entered the final layer as `Mature`, at Resistance 250 / SourceWt 0.75 instead of 1000 / 0. |
| `patches_create_interior_forest()` overwrote `Seral` with the interior-forest age class, and `st_union_analysis()` then propagated `x`’s attributes onto every intersection. | 160,417 ha of old forest core – 45% of all old forest – was relabelled `Mature` and modelled at Resistance 250 / SourceWt 0.75 instead of 1 / 1.0. `patches_union_final_1` came out 100% `Mature`, with `Old` reduced to 179 slivers totalling 2.4e-11 ha. |
| `create_forest_disturbance_seral()` used `sf::st_join()`, which duplicates whole geometries rather than splitting them at the overlay boundaries. | The seral layer was inflated from 4.02 M polygons / 4.09 Mha to 7.78 M / 39.5 Mha, and ~165,000 ha (6% of the landscape) belonged to two or more seral stages at once, resolved arbitrarily by union order. |
| `write_omniscape_config()` divided the tile overlap by the pixel size, but `radius` is already in pixels. | Tiles overlapped by 101 px where a radius of 1507 px needs 3014. Mosaicked tiled output (e.g. `2026-01-13_p30_r1802_bs181`) has seam artifacts across essentially the whole tile. |
| `calc_patch_stats()` measured patches on the final resultant, whose polygons are overlay fragments rather than patches. | Reported patch sizes described the overlay: the smallest `Old` “patch” was 4.6e-6 m^2 and the median 1,936 m^2 (0.19 ha). Statistics are now computed on the dissolved seral layer (arcpy step 5a). |
| Sliver elimination passed `overlap = TRUE` to `terra::combineGeoms()`, which assigns a sliver by overlap area rather than by shared-border length. | The arcpy `Eliminate` step this ports uses the *LENGTH* rule – “the neighbouring polygon with the longest shared border” (steps 2c/2g). Now delegated to `spatialutils::eliminate_slivers()`, which implements that rule. |
| Areas were about to be measured with `terra::expanse()`, whose `transform = TRUE` default returns *geodesic* area. | 2.69% larger than planar area in this study area’s Lambert projection (3,010,405 ha vs 2,931,558 ha for the seral layer) – enough to move stands across the 1 ha buffer threshold and inflate every reported total. All areas are now planar, matching `sf::st_area()` and ArcGIS `Shape_Area`. |

Reconciling the corrected areas against the published ones closes
exactly: `Old` 355,530 - 160,417 = 195,113 ha (reported: 195,083);
`Mature` 714,243 + 160,417 + 165,527 = 1,040,187 ha (reported:
1,040,306).

Interior forest is now carried as `old_interior` / `matold_interior`
attribute columns alongside `Seral`, as the arcpy `Union` it ports does,
rather than by overwriting the seral stage.

Two defects prevented the pipeline from running at all on its pinned
dependencies, and were presumably why it had to be driven by hand:

- `error = "trim"` no longer validates – it was renamed `"abridge"` in
  `targets` 1.5.0.
- `.Rprofile` attached `dplyr`, `sf`, and `targets`. `.Rprofile` runs
  *before* R attaches the default packages, so those landed **below**
  `stats` on the search path, and `library()` on an already-attached
  package cannot lift them back up. A bare `filter()` therefore resolved
  to `stats::filter()`, failing with an unrelated-looking error. Nothing
  is attached there now, and every call in `R/` is qualified.

Two further changes affect run time rather than results:
`patches_union_final_3` was removed (it re-unioned a layer step 2 had
already unioned in, costing 33.5 h to change 12 polygons out of 162,905
and zero area), and the nearest-neighbour distance calculation no longer
rebuilds a GEOS index once per polygon.

## Corrections (2026-09-01)

Two defects in `terra`’s overlay operators were found while rerunning
the pipeline, and both were reported upstream. Neither produces an
error: they return plausible-looking wrong geometry.

| Defect | Effect on the modelled landscape |
|----|----|
| `terra::union()` returns output polygons that overlap one another *and* a dissolved footprint smaller than its input, so it double-counts some land while dropping other land outright. Reported as [rspatial/terra#2175](https://github.com/rspatial/terra/issues/2175); fixed upstream 2026-08-29. | On the VRI x NDT-BEC overlay it dropped **22,628 ha** and double-counted **15,449 ha**. On a 2,933-polygon window of the final resultant it returned 74,959.504 ha against a base of 74,738.411 ha with a dissolved footprint of 74,656.115 ha: 303 ha counted twice, 82 ha lost. It is also superlinear – 418x slower than the equivalent on one tile, and one target ran 25 h before being killed. Replaced by `spatialutils::overlay_left_join()` (intersection plus difference), which partitions the left-hand layer exactly. |
| `terra::erase()` can return a `SpatVector` carrying more attribute rows than it has geometries: a polygon whose difference comes out empty loses its geometry but keeps its row. Reported as [rspatial/terra#2179](https://github.com/rspatial/terra/issues/2179); fixed upstream in [`12df7fbd`](https://github.com/rspatial/terra/commit/12df7fbd4f85eb01faa02c580a31ce7e34275c6a), which is **not** in the pinned build. | Nothing complains at the time; whatever next reads the attributes fails instead, a long way from the cause – one run got six hours in before dying on `[[<-,SpatVector] cannot add these values`. It hit 5 of 49 tiles of the seral overlay, each off by exactly one row. Replaced by `spatialutils::erase_polygons()`, which goes through `sf` and cannot desynchronise. |

Neither defect reproduces on synthetic geometry, so a passing unit test
is not evidence that either operator is safe on real data.

**The Omniscape radii change**, which is the correction that propagates
furthest. Radii are derived from quantiles of the interpatch distance
distribution, and that distribution is measured between patches whose
construction the 2026-08-25 corrections changed:

| Quantity | Published | Corrected | px at 30 m | px at 90 m |
|----|----|----|----|----|
| Regional (all-pairs q25) | 45,202 m | **42,857 m** (-5.2%) | 1507 -\> **1429** | 503 -\> **477** |
| Local (nearest-neighbour q100) | 1,726 m | **2,567 m** (+49%) | 58 -\> **86** | 20 -\> **29** |

Both move by more than one pixel at either resolution, so every
published Omniscape run needs redoing with a new configuration. The
corrected configurations are stamped `2026-08-26`.

`patches_union_final` is now tiled over `study_area_tiles`, which cuts
it from **5 h 51 m 58 s to 17 m 48 s** (19.8x). Cropping splits polygons
at the tile seams, so `forest_patches_final.gpkg` carries **192,683
features against 189,666** (+1.59%). No area moves: the tiled and serial
layers agree to **0.000000 ha**, and to sub-mm^2 on every combination of
`Seral`, `matold_interior` and `old_interior`. The split does not reach
the distance calculations, because `calc_matold()` dissolves first –
serial and tiled nearest-neighbour quantiles agree to under a metre at
every level, and the q100 that sets the radius is identical.

## Corrections (2026-11)

The stand ages behind the seral stages now include stand-replacing fire
and insect mortality that the CEF disturbance record does not hold. CEF
has no fire severity before 2015 inside Quesnel, so a stand that burned
between 1985 and 2014 kept its pre-fire age. Fires are now taken from
CanLaBS burn severity (dNBR of 270 or more, calibrated against CEF’s
2015-2024 moderate and high severity classes), and severe insect damage
from CanLaD’s high-defoliation class, which here is most likely mountain
pine beetle. Where CEF records an event, CEF’s record is kept. The
methods report describes the rules and the calibration.

Measured on the Quesnel NRD, inside the district boundary, against the
results reported in September:

| Quantity                     | September  | Now        | Change             |
|------------------------------|------------|------------|--------------------|
| Early seral                  | 789,967 ha | 838,358 ha | +48,391 ha (+6.1%) |
| Early seral under 20 years   | 548,751 ha | 595,225 ha | +46,475 ha (+8.5%) |
| Mid seral                    | 341,223 ha | 327,044 ha | -14,179 ha (-4.2%) |
| Mature seral                 | 485,675 ha | 464,137 ha | -21,537 ha (-4.4%) |
| Old seral                    | 244,957 ha | 232,296 ha | -12,661 ha (-5.2%) |
| Old interior forest          | 118,556 ha | 107,878 ha | -10,678 ha (-9.0%) |
| Mature + old interior forest | 372,908 ha | 342,549 ha | -30,360 ha (-8.1%) |

The early-seral gain matches the mid, mature and old losses to within 15
ha: stands move to younger stages, and no land is gained or lost.
Interior forest falls about twice as fast as the stage areas, because a
reset stand also adds edge to the patches around it.

Connectivity, for both Omniscape runs (local radius 29 px, regional 477
px, at 90 m):

| Quantity | Local | Regional |
|----|----|----|
| Mean cumulative current | -2.6% | -3.1% |
| Pixels in the same connectivity category | 95.4% | 92.9% |
| Impeded | -14,423 ha (-3.1%) | -19,861 ha (-2.3%) |
| Diffuse | +20,804 ha (+1.6%) | +26,130 ha (+3.1%) |
| Intensified | +2,019 ha (+1.9%) | +4,146 ha (+5.1%) |
| Channelized | -8,401 ha (-4.4%) | -10,415 ha (-3.9%) |

These changes are due to the resets alone. A build of the same code with
the resets switched off differs from the September results by at most
107 ha in any stage or interior-forest class and by under 700 ha in any
connectivity category, with mean current within 0.05%. The Omniscape
radii were not changed.

The CEF disturbance layer also overlaps itself (77 ha around Quesnel),
so some land was counted twice; each overlap now goes to the youngest
stand, as the methods report describes. This moves the figures above by
at most 33 ha (early seral) and every connectivity category by at most 1
ha.

## Corrections (2026-12)

Resource roads with no tenure code were left off the resistance and
source-weight surfaces. The filter for non-FSR resource roads compared
the tenure code with `!=`, which is `NA` when the code is missing, and
`filter()` drops `NA` rows. They are now treated like other non-FSR
resource roads (Resistance 500, SourceWt 0.5).

Measured on the Quesnel NRD at 90 m: 697 road features are added (200 km
in the buffered study area, 85 km inside the district), and 780 of
7,696,260 composite resistance cells change (632 ha, 0.010%). Mean
composite resistance moves from 785.990 to 785.954, and mean source
weight is unchanged to three decimals.

Connectivity inside the district, from both Omniscape runs repeated on
the corrected composites (local radius 29 px, regional 477 px, at 90 m):

| Quantity | Local | Regional |
| --- | --- | --- |
| Mean cumulative current | +0.002% | +0.002% |
| Pixels in the same connectivity category | 99.989% | 99.987% |
| Impeded | -70 ha | -46 ha |
| Diffuse | +88 ha | +47 ha |
| Intensified | -13 ha | +10 ha |
| Channelized | -5 ha | -11 ha |

The Omniscape radii were not changed.

# Using this repository

## Getting the code

``` bash
git clone https://github.com/Heckford/bc-connectivity
```

## Software environment

### Platform

This project was developed and tested on **Ubuntu 24.04 LTS (noble)**,
with R 4.5.3 and Julia 1.11.7. Prebuilt package binaries for this
platform are available from [Posit Package
Manager](https://packagemanager.posit.co), so `renv::restore()`
completes without compiling packages from source.

**Ubuntu 26.04 LTS (resolute) is not currently supported.** Its updated
toolchain (glibc 2.43, GCC 15 / clang 21) introduces two problems:

- glibc 2.43 defines the C23 `once_flag` type in `<stdlib.h>`. Packages
  that bundle their own copy of `tinycthread` and are compiled with
  `-D_GNU_SOURCE` – which sets `__GLIBC_USE(ISOC23)` – then fail to
  build with a `typedef redefinition` error. This affects the version of
  `later` pinned in `renv.lock` (fixed upstream in `later` 1.4.7).

- Most versions pinned in `renv.lock` predate the Posit Package Manager
  binaries built for resolute. Because binary repositories carry only
  current package versions, those pins fall back to building from
  source, where further incompatibilities with the newer compilers are
  likely.

Running on Ubuntu 26.04 therefore requires updating the pinned package
versions (see [R packages](#r-packages)), which changes the recorded
computational environment. Use Ubuntu 24.04 to reproduce the published
results.

### R 4.5.3

Install `rig` to manage R installations:

``` shell
## Windows
winget install posit.rig

## macOS
brew tap r-lib/rig
brew install --cask rig

## Ubuntu Linux
`which sudo` curl -L https://rig.r-pkg.org/deb/rig.gpg -o /etc/apt/trusted.gpg.d/rig.gpg
`which sudo` sh -c 'echo "deb http://rig.r-pkg.org/deb rig main" > /etc/apt/sources.list.d/rig.list'
`which sudo` apt update
`which sudo` apt install r-rig
```

Install R 4.5.3:

``` shell
rig add 4.5.3
```

This also puts a version-suffixed `Rscript-4.5.3` on the path, which is
what the commands above use. A bare `Rscript` resolves to whichever R
comes first on the path, and `renv/library/` is per R minor version, so
under a different one the project library looks completely empty and
every command fails as though the project itself were broken.

### R packages

``` r
renv::restore()
```

### Julia 1.11.7

Install `juliaup` to manage Julia installations:

``` shell
## Windows
winget install --name Julia --id 9NJNWW8PVKMN -e -s msstore

## macOS
brew install juliaup

## Linux
curl -fsSL https://install.julialang.org | sh
```

Install Julia 1.11.7:

``` shell
juliaup add 1.11.7
```

### Julia packages

Install Omniscape into the project’s own Julia environment, from the
repository root:

``` shell
julia +1.11.7 Omniscape/install.jl
```

This installs the exact versions recorded in `Omniscape/Manifest.toml` –
Omniscape 0.6.2 and Circuitscape 5.15.0 – and stops with an error if
anything else resolves. Do not install Omniscape into the global Julia
environment: `Pkg.add(name = "Omniscape", version = "0.6.2")` pulls in
the newest Circuitscape 5.x, which changes the results without any
error. See the note in the *Omniscape runs* section above.

# Contributing

Contributions, bug reports, and questions are welcome. See
[`CONTRIBUTING.md`](.github/CONTRIBUTING.md).

# Licence

Copyright 2025-2026 Province of British Columbia Copyright 2025-2026
FOR-CAST Research & Analytics

Licensed under the Apache License, Version 2.0 (the “License”); you may
not use this project except in compliance with the License. You may
obtain a copy of the License at

<http://www.apache.org/licenses/LICENSE-2.0>

Unless required by applicable law or agreed to in writing, software
distributed under the License is distributed on an “AS IS” BASIS,
WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
See the [License](LICENSE.md) for the specific language governing
permissions and limitations under the License.

This licence applies to the **code** in this repository. Input data are
covered by their own licences – see [Data licence and
attribution](#data-licence-and-attribution).

# Citation

If you use this software or the analyses it produces, please cite it
using the metadata in [`CITATION.cff`](CITATION.cff).

# References

<div id="refs" class="references csl-bib-body hanging-indent"
entry-spacing="0">

<div id="ref-BritishColumbia:1995" class="csl-entry">

British Columbia (Ed.). (1995). *[Biodiversity
guidebook](https://www2.gov.bc.ca/assets/gov/farming-natural-resources-and-industry/forestry/frep/frep-docs/biodiversityguidebook.pdf)*.
Forest practices code of British Columbia. Province of British Columbia,
Victoria.

</div>

<div id="ref-Hijmans:2025" class="csl-entry">

Hijmans, R.J. (2025). *[Terra: Spatial data
analysis](https://rspatial.org/)*.

</div>

<div id="ref-Landau:2021" class="csl-entry">

Landau, V.A., Shah, V.B., Anantharaman, R. & Hall, K.R. (2021).
[Omniscape.jl: Software to compute omnidirectional landscape
connectivity](https://doi.org/10.21105/joss.02829). *Journal of Open
Source Software*, 6, 2829.

</div>

<div id="ref-McRae:2008" class="csl-entry">

McRae, B.H., Dickson, B.G., Keitt, T.H. & Shah, V.B. (2008). [Using
circuit theory to model connectivity in ecology, evolution, and
conservation](https://doi.org/10.1890/07-1861.1). *Ecology*, 89,
2712–2724.

</div>

<div id="ref-McRae:2016" class="csl-entry">

McRae, B., K. Popper, A. Jones, M. Schindel, S. Buttrick, K. Hall, *et
al.* (2016). [Conserving Nature’s Stage: Mapping Omnidirectional
Connectivity for Resilient Terrestrial Landscapes in the Pacific
Northwest](https://doi.org/10.13140/RG.2.1.4158.6166).

</div>

<div id="ref-Pebesma:2018" class="csl-entry">

Pebesma, E. (2018). [<span class="nocase">Simple Features for R:
Standardized Support for Spatial Vector
Data</span>](https://doi.org/10.32614/RJ-2018-009). *The R Journal*, 10,
439–446.

</div>

<div id="ref-Pebesma:2023" class="csl-entry">

Pebesma, E. & Bivand, R. (2023). *[<span class="nocase">Spatial Data
Science: With applications in
R</span>](https://doi.org/10.1201/9780429459016)*. Chapman and Hall/CRC.

</div>

<div id="ref-Phillips:2021" class="csl-entry">

Phillips, P., Clark, M.M., Baral, S., Koen, E.L. & Bowman, J. (2021).
[Comparison of methods for estimating omnidirectional landscape
connectivity](https://doi.org/10.1007/s10980-021-01254-2). *Landscape
Ecology*, 36, 1647–1661.

</div>

<div id="ref-CEF:2020" class="csl-entry">

Provincial Forest Biodiversity Technical Working Group. (2020).
*[Interim Assessment Protocol for Forest Biodiversity in British
Columbia: Standards for Assessing the Condition of Forest Biodiversity
under British Columbia’s Cumulative Effects
Framework](https://www2.gov.bc.ca/assets/gov/environment/natural-resource-stewardship/cumulative-effects/protocols/cef_forest_biodiversity_protocol_sept2020_final.pdf)*.
Ministry of Environment and Climate Change Strategy; Ministry of
Forests, Lands and Natural Resource Operations and Rural Development.

</div>

<div id="ref-RCore:2025" class="csl-entry">

R Core Team. (2025). *[R: A language and environment for statistical
computing](https://www.R-project.org/)*. R Foundation for Statistical
Computing, Vienna, Austria.

</div>

<div id="ref-Teucher:2024" class="csl-entry">

Teucher, A., Albers, S. & Hazlitt, S. (2024). *[Bcmaps: Map layers and
spatial utilities for british
columbia](https://github.com/bcgov/bcmaps)*.

</div>

<div id="ref-Teucher:2021" class="csl-entry">

Teucher, A.C., Albers, S.J. & Hazlitt, S.L. (2021). [Bcdata: An r
package for searching and retrieving data from the b.c. Data
catalogue](https://doi.org/10.21105/joss.02927). *Journal of Open Source
Software*, 6, 2927.

</div>

</div>
