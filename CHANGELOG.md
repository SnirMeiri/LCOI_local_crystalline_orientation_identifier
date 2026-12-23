# Changelog

## v1.1.0

### Added
- Standalone CrB mask analysis for measuring local hexagonal geometry, head and edge angles, grain orientations and twin rotations, including spatially estimated orientation uncertainties.
- Standalone CsCl/BCC grain and boundary analysis using nested and overlapping regions of interest.
- Documentation describing input requirements, analysis workflows and outputs.

The core LCOI application and MATLAB installer remain unchanged from v1.0.1.

## v1.0.1

### Fixed
- Corrected the closed-form least-squares orientation for hexagonal masks in both serial and parallel analysis. The four shoulder vertices have radius `sqrt(a^2+b^2)/2`; the former expression used an incorrect relative tip weight and reversed signs for the transverse contributions. The corrected calculation uses the centered template and `atan2`, with the existing 2-fold and 6-fold angle mapping retained after initial uniqueness screening.
- Corrected the refinement of the hexagonal tip-distance parameter `c`: perpendicular distances are computed separately for each mask and averaged, rather than applying a matrix norm to all masks.
- Fixed mask-screening and boundary-plotting array bounds for small numbers of masks in all three geometries. The code counts matrix rows using `size(...,1)` rather than the largest array dimension.
- Corrected the triangular mask-center plotting routine to use numeric, positive marker sizes and one RGB row per mask.
- Fixed the serial fallback for optional particle-center optimization: the padded image is indexed directly in serial computation and via a parallel constant in parallel computation. The existing Parallel computation switch is now respected, and the optional Optimization Toolbox dependency is checked before optimization starts. Both branches pass the same objective, bounds and settings to `fmincon` using its documented function-handle interface.

### Documentation and tests
- Corrected the hexagonal-mask derivation in the mathematical documentation and explained the per-mask refinement.
- Added regression tests for known rotations and noisy data against independent Procrustes/SVD fits in both inline estimators, plus multi-mask parameter refinement and orientation fitting in both the exported and App Designer applications.
- Added small-mask-count regression tests for all three geometries and boundary-layer plotting.
- Added regression tests for serial particle-center optimization in both application formats and documented the optional Optimization Toolbox dependency.

The particle detection algorithm, particle-center optimization objective, initial mask construction, particle-to-mask assignment, geometric screening criteria, and the triangular and rectangular orientation estimators have not been changed. The small-mask indexing fix affects execution and plotting, not the intended screening criteria. Hexagonal fit orientations, fit energies, refined mask parameters and downstream results can nevertheless change when recalculated with the corrected algorithm.

Users who analyzed hexagonal masks with v1.0.0 should repeat mask fitting (and, if used, mask refinement) using the corrected release before relying on orientation, grain or strain statistics derived from the old results.

## v1.0.0

Initial JOSS-published version. See [the article](https://doi.org/10.21105/joss.07748) and [original software archive](https://doi.org/10.5281/zenodo.15479299).
