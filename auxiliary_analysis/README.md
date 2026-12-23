# Auxiliary grain and boundary analysis

These two standalone MATLAB tools extend the post-processing of fitted masks exported by [LCOI](../README.md). They were developed for analysis of CrB-type and CsCl-type/BCC-like nanoparticle crystal cross-sections. They operate on the application output, rather than on raw microscopy images, and do not modify the LCOI application or re-detect particles.

| Tool | Purpose |
| --- | --- |
| [CrB mask analysis](analyze_CrB_masks.m) | Reconstruct local six-particle geometry, measure head and edge angles, estimate grain orientations and compare selected twin boundaries. |
| [CsCl/BCC nested grain analysis](analyze_CsCl_masks.m) | Compare orientation and spatial variability across whole grains with the local orientations on either side of selected grain boundaries. |

## Requirements and common workflow

- MATLAB R2023a (the version targeted by these scripts) and Image Processing Toolbox for interactive polygon drawing. A MATLAB desktop session is needed for the interactive workflow.
- LCOI v1.0.1 is recommended for preparing the input MAT files. The scripts work independently of the main application once the required data have been exported. They also accept the legacy MAT variable names described below.
- The analysis assumes **two-fold (180-degree) orientational symmetry**. Do not use four-fold or six-fold orientation data as a substitute. Coordinates and dimensions are in pixels; the input mask orientations are in radians, and the principal reported angles are in degrees.
- Use processed images and mask/particle coordinates from the same analysis and crop. The scripts do not require an image to be supplied separately.

1. Open the image in LCOI, identify particles, fit the appropriate mask type and refine/filter the fits as needed.
2. Export the required variables using the **Exporting** tab (see the individual tool instructions below), or save the complete LCOI project as a MAT file.
3. Navigate to the `auxiliary_analysis` directory in MATLAB or add it to the MATLAB path.
4. Run the command for the desired tool. By default a file chooser opens. The options near the top of each file allow setting a MAT filename, output prefix, spatial analysis scale and other parameters in advance.
5. Select grains and boundary ROIs as required. Save results in a writable location. By default, outputs are saved alongside the input MAT file and may overwrite earlier results made with the same prefix.

The scripts close existing figures at startup; the CrB script also clears the MATLAB workspace. Save any unrelated work first.

## 1. CrB mask analysis

### Input

Use **two-fold hexagonal** masks, not six-fold masks. After obtaining the final retained masks, go to **Tessellation & Strains – Hexagonal**, then click **Plot association of particles with masks' centers** so that the six particle indices for each mask are populated. In the **Exporting** tab select:

- Processed image
- Detected particles' centers, radii and metric
- Detected masks' coordinates and metric (sorted) – hexagonal
- Mask parameters – hexagonal
- Particles' indices associated with masks – hexagonal

The following MAT variables are supported:

| Meaning | Exporting tab (v1.0.1) | Saved LCOI project | Legacy export |
| --- | --- | --- | --- |
| Particle-center coordinates, `N_particles x 2` | `centers` | `centers` | `centers` |
| Retained mask centers and angles, `N_masks x 3`, [x, y, theta] | `coorOfHullsHexa` | `coorOfMasksHexa` | `coorOfHulls` |
| Associated particle indices, `N_masks x 6` | `indPerCent` | `indPerCentHexa` | `indPerCent` |
| Mask dimensions, [a, b, c] | `hullHexa` | `hullHexa` | `hull` |
| Fitting metric (optional) | `eOfHullsHexa` | `eOfMasksHexa` | `eOfHulls` |
| Processed image (required for interactive ROI selection) | `imageP` | `imageP` | `imageP` |

Each retained mask must have a matching row of six valid, one-based particle indices in the LCOI vertex order. If the row counts differ, or associations are missing, return to LCOI and regenerate/check the associations for the final retained mask set. Do not independently sort or truncate the arrays to force a match.

### Run

```matlab
analyze_CrB_masks
```

Choose the exported MAT file. Draw the grain polygons, confirming each one, and then click **Finish**. Draw grains in their spatial order if you want consecutive grain IDs to represent candidate twin boundaries. In the boundary-pair selection window, confirm the actual adjacent grains to be compared. An angle-range suggestion is provided only to assist selection.

### Measured quantities

The orientation of a fitted, fixed template does not determine the local CrB head angle. This tool reconstructs the actual geometry of each six-particle mask from the detected particle centers. It measures:

- **a:** mean length of the two straight side edges.
- **b:** mean separation between the corresponding upper and lower vertices.
- **c:** mean perpendicular distance of the two tips from the lines joining their respective shoulder vertices.
- **alpha:** bulk/lattice head angle, `2 atan[(b/2)/(a+c)]`.
- **beta:** inclination of the slanted head edge, `atan[(b/2)/c]`.
- **theta:** axial orientation of the fitted masks.

For the grain and finite-patch estimates, the geometry is pooled first and the angles are then calculated from the pooled dimensions. Single-mask values are available as diagnostics and are sensitive to particle localization noise.

For orientation uncertainty, the script uses axial circular statistics of non-overlapping spatial patches. For narrow grains that cannot accommodate enough circular patches, it attempts a longitudinal-block estimate with a guard spacing. The standard error is the circular SD of the patch or block means divided by the square root of their count. Pairwise orientation uncertainties are propagated in quadrature. These are spatial sampling estimates, not a guarantee of statistically independent measurements: check the patch-size convergence and the number of independent regions. Overlapping grain regions and shared particles may introduce correlations.

### Main outputs

All are prefixed by `<input-name>_CrB_head_angle` unless `P.outputPrefix` is set.

| Output suffix | Contents |
| --- | --- |
| `_grain_summary.csv` | Grain geometry, angles, orientation statistics, uncertainty estimates and method. |
| `_orientation_pairs.csv` | Selected grain-pair rotations and comparison with alpha and beta (if pairs were selected). |
| `_patches.csv`, `_convergence.csv`, `_grain_patch_stats.csv` | Finite-patch statistics and convergence across patch sizes, when available. |
| `_mask_diagnostics.csv` | Per-mask geometry, orientations and analysis-selection flags. |
| `_theta_longitudinal_blocks.csv` | Narrow-grain fallback diagnostics, when used. |
| `_results.mat` | Results, options, grain selections, and geometry data. |
| `_regions.mat`, `_pair_selection.mat` | Saved selections for reproducibility. |
| `.fig`, `.pdf`, `.png` | Orientation fields, grain and angle maps, histograms and comparison plots. |

To repeat the analysis, set `P.reuseSavedRegions = true` and `P.reuseSavedPairSelection = true` as appropriate. The script can optionally recompute orientations from existing particle associations with `P.recomputeOrientationFromParticles = true`. This does not repeat the fitting, screening or association steps. For data originally fitted with LCOI v1.0.0, repeat mask fitting and any refinement using v1.0.1 rather than relying on this option alone.

## 2. CsCl/BCC nested grain analysis

### Input

Use **two-fold rectangular** masks suited to the projected CsCl/BCC-like structure. In LCOI's **Exporting** tab select:

- Processed image
- Detected masks' coordinates and metric (sorted) – rectangular
- Mask parameters – rectangular

The script also accepts a saved LCOI project and legacy exports using BCC variable names. Particle centers and indices may be exported as well (not required for the orientation calculations performed here).

| Meaning | Exporting tab (v1.0.1) | Saved LCOI project | Legacy export |
| --- | --- | --- | --- |
| Image | `imageP` | `imageP` (or `imageOri`) | `imageP` (or `imageOri`) |
| Retained mask centers and angles, [x, y, theta] | `coorOfHullsRect` | `coorOfMasksRect` | `coorOfHullsBCC` or `coorOfMasksBCC` |
| Rectangle dimensions | `hullRect` | `hullRect` | `hullBCC` |
| Fitting metric (optional) | `eOfHullsRect` | `eOfMasksRect` | `eOfHullsBCC` or `eOfMasksBCC` |
| Particle indices (optional) | `indPerCentRect` | `indPerCentRect` | `indPerCentBCC` |

Supply the fitted rectangle dimensions so that the script can estimate the spatial block size. If these parameters are unavailable, the original implementation falls back to a characteristic spacing of 15 pixels, which may not be appropriate for other images.

### Run

```matlab
analyze_CsCl_masks
```

1. Select the MAT file.
2. Use **Add large grain** to draw the polygons delimiting each full parent grain.
3. Choose the parent grains A and B for a boundary, then click **Add boundary**. Draw a smaller local ROI on side A and then on side B.
4. Repeat for the other boundaries. Grain polygons and local ROIs may be nested or overlap; membership in each polygon is evaluated independently.
5. Click **Save selections** if you want to reuse the polygons, and **Finish + analyze** to measure and export results.

### Measured quantities

The script calculates axial circular mean orientations, mask-level circular SD, spatial-block circular SD, and the estimated SEM of the block means. This distinguishes a measure of spatial orientation variability from an estimate of the precision of the regional mean at the selected coarse-graining scale. For each boundary it compares:

- **Bulk rotation:** between both full parent grains.
- **Local rotation:** between the two selected boundary-side regions.

Signed orientation differences are wrapped to [-90, 90) degrees; absolute differences are also saved. Two reference rotation lines (38 degrees and the ideal BCC {112} twin angle) are included by default in the comparison plot. They are configurable plotting references, not fitting constraints. The estimates depend on the selected ROIs, the minimum mask counts and the spatial block size; overlapping ROIs may share data and introduce correlations not accounted for by quadrature propagation. A missing or insufficiently sampled region may produce NaN statistics.

### Main outputs

All are prefixed by the input filename (or `P.outputPrefix`).

| Output suffix | Contents |
| --- | --- |
| `_CsCl_grain_summary.csv` | Full-grain mean orientation, SD, SEM and mask/block counts. |
| `_CsCl_boundary_summary.csv` | Bulk and local rotations, spreads and uncertainty estimates. |
| `_CsCl_nested_selections.mat` | Saved grain and boundary ROIs and options. |
| `_CsCl_results.mat` | Complete results, selections and settings. |
| `.fig`, `.pdf`, `.png` | Grain/boundary direction fields, bulk-versus-local rotation and spatial-spread plots. |

Use **Load selections**, or set `P.reuseSavedSelections = true`, to open a saved set of ROIs.

## Reproducibility and citation

These are optional research post-processing tools, not a new version of the core LCOI application. The analysis parameters near the top of each script are retained from the original workflows; review them for the scale and quality of your own data. No experimental MAT files are bundled.

Please cite the original software paper when using LCOI:

Meiri, S., & Efrati, E. (2025). LCOI: Local crystalline orientation identifier using mask fitting implemented in MATLAB. *Journal of Open Source Software*, 10(109), 7748. [doi:10.21105/joss.07748](https://doi.org/10.21105/joss.07748).

See the repository [license](../LICENSE).
