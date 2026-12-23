%% analyze_CrB_masks.m
% Standalone post-processing of the CrB bulk head angle alpha, local
% head-to-side edge angle beta, and grain orientation theta from fitted
% HEXAGONAL masks.
%
% MATLAB R2023a compatible.
% The TEM theta/alpha/beta overlay shows all fitted directions by default.
% The grain-selection window closes only when Finish or Cancel is chosen.
%
% Extension in this version:
%   uncertainty of each grain orientation is estimated from the scatter of
%   independent, non-overlapping finite-patch orientation measurements.
%   The reported uncertainty of the grain mean is the patch-level axial
%   circular SD divided by sqrt(Npatch), and twin-rotation uncertainties are
%   propagated from the two adjoining grains in quadrature.
%   Narrow grains that cannot contain enough circular patches use a
%   geometry-adaptive longitudinal-block fallback with a one-spacing guard.
%
% Purpose
% -------
% The mask-fitting app determines the position and orientation of a fixed
% 2-fold-symmetric hexagonal template.  Therefore the fitted mask angle alone
% does NOT contain the local CrB head angle.  This script instead goes back to
% the six experimentally detected particle centers associated with every
% retained hexagonal mask and reconstructs the local hexagon geometry.
%
% For an ordered six-particle mask
%
%                       p3 ----- p2
%                      /           \
%                    p4             p1
%                      \           /
%                       p5 ----- p6
%
% the app defines the 2-fold hexagonal hull parameters
%
%   a = mean(|p2-p3|, |p5-p6|)
%   b = mean(|p2-p6|, |p3-p5|)
%   c = mean(perpendicular distance of p1 from p2-p6,
%            perpendicular distance of p4 from p3-p5)
%
% Two distinct projected angles are measured:
%
%   alpha = 2*atan( (b/2) / (a+c) )
%
% is the bulk/lattice head angle defined by the two lattice directions,
% whereas
%
%   beta = atan( (b/2) / c )
%
% is the inclination of the slanted head edge relative to the horizontal
% side edge.  These are identical only on the ideal coherent-twin-compatible
% manifold.
%
% A single six-particle estimate is sensitive to localization noise.  The
% primary measurements are therefore POOLED finite-domain estimates:
% within each patch, many fitted masks contribute their experimentally
% measured (a,b,c), and alpha and beta are then calculated from the pooled
% geometry.
%
% Statistical convention
% ----------------------
% Neighboring sorted masks may share particles, which is expected for the
% CrB lattice. The sorted mask set itself is the accepted dataset.
% Therefore:
%   * single-mask alpha and beta values are shown only as diagnostics;
%   * finite patches are generated non-overlapping within each selected grain;
%   * patch-to-patch and grain-to-grain statistics are the relevant statistics.
%
% The script also evaluates several patch sizes so the scale at which
% localization noise is sufficiently averaged can be chosen empirically.
%
% Input compatibility
% -------------------
% LCOI v1.0.1 Exporting tab:
%   centers, coorOfHullsHexa, indPerCent, hullHexa, eOfHullsHexa, imageP
%
% LCOI saved project names:
%   centers, coorOfMasksHexa, indPerCentHexa, hullHexa, eOfMasksHexa, imageP
%
% Legacy export names:
%   centers, coorOfHulls, indPerCent, hull, eOfHulls, imageP
%
% Outputs
% -------
% <prefix>_grain_summary.csv
% <prefix>_patches.csv
% <prefix>_mask_diagnostics.csv
% <prefix>_results.mat
% <prefix>_regions.mat
% <prefix>_map.fig / .png
% <prefix>_histograms.fig / .png
% <prefix>_grain_alpha.fig / .png
% <prefix>_grain_orientations.fig / .png
% <prefix>_orientation_pairs.csv   (includes propagated theta uncertainty)
% <prefix>_selected_grains_measured.fig / .png
% <prefix>_patch_size_convergence.fig / .png
% <prefix>_convergence.csv
% <prefix>_grain_patch_stats.csv
%
% -------------------------------------------------------------------------

clearvars;
close all;
clc;

%% --------------------------- USER OPTIONS -------------------------------

% Input exported by LCOI after fitting two-fold hexagonal masks and
% associating the six particles with each retained mask.
% Leave empty to choose a MAT file interactively, or set a file path.
P.dataFile = '';

% If empty, prefix is generated from the input filename.
P.outputPrefix = '';

% ---------------------------- Grain GUI ----------------------------------
% false: open the grain-selection GUI.
% true : load P.regionFile and skip manual selection.
P.reuseSavedRegions = false;
P.regionFile = '';               % empty -> <prefix>_regions.mat
P.numberOfGrains = [];            % [] = draw any number and click Finish
P.editLoadedRegions = false;      % true = open GUI with loaded regions
P.confirmEachGrain = true;

% Twin-boundary statistics are intentionally separated from grain selection.
% If an explicit N x 2 matrix is supplied here, it is used directly.
% Otherwise, with P.chooseOrientationPairsGUI=true, all consecutive grain
% pairs are shown in a second GUI after the grain statistics are computed.
% The user explicitly checks which candidate boundaries are genuine CrB twins.
P.orientationPairGrainIDs = [];   % explicit N x 2 matrix overrides the pair GUI
% Example: P.orientationPairGrainIDs = [1 2; 2 3];
P.chooseOrientationPairsGUI = true;
P.twinPairInitialRangeDeg = [20 60]; % only an initial GUI suggestion; user decides
P.reuseSavedPairSelection = false;
P.pairSelectionFile = '';         % empty -> <prefix>_pair_selection.mat

% Legacy fallback used only when chooseOrientationPairsGUI=false and no
% explicit pair list is supplied.
P.pairBreakAfterGrain = [];

% -------------------------- Orientation ----------------------------------
% Recompute the fitted-mask orientation analytically from the existing six
% particle associations using the corrected least-squares algebra. This does
% NOT change particle localization or mask membership and makes the analysis
% independent of whether the input MAT was exported before/after the GUI fix.
P.recomputeOrientationFromParticles = false;

% -------------------------- Alpha and beta -------------------------------
% alpha is the lattice/head angle:
%       alpha = 2 atan[(b/2)/(a+c)]
% beta is the local head-edge inclination:
%       beta  = atan[(b/2)/c]
%
% The direct edge-vector control evaluates beta independently from the actual
% slanted particle-to-particle edges and the fitted mask orientation.
P.computeDirectEdgeControl = true;

% Keep finite-domain patches away from manually selected grain boundaries.
P.boundarySamples = 32;
P.patchRadiusSpacings = [2 3 4 5];
P.mainPatchRadiusSpacings = 3;
P.patchCenterSpacingOverRadius = 2.0;
P.minMasksPerPatch = 15;
P.minMasksPerGrain = 30;

% ---------------------- Orientation uncertainty --------------------------
% Estimate the uncertainty of each whole-grain mean orientation from the
% independent finite patches, rather than from the SD of the many overlapping
% fitted masks.  By default use the same patch scale as the alpha/beta maps.
%
% For each grain:
%   orientationPatchSDDeg  = axial circular SD of patch mean orientations
%   orientationUncertaintyDeg = orientationPatchSDDeg/sqrt(Npatch)
%
% For a boundary G_i--G_j:
%   sigma_theta = sqrt(sigma_i^2 + sigma_j^2).
P.thetaUncertaintyRadiusSpacings = P.mainPatchRadiusSpacings;
P.thetaUncertaintyMinPatches = 2;

% Fallback for narrow grains that cannot contain enough circular patches.
% The grain is projected onto its spatial long axis (first principal axis)
% and divided into non-overlapping longitudinal blocks.  Each block contains
% approximately the same number of masks as a normal circular patch at the
% reference theta-uncertainty scale.  A guard region separates neighboring
% blocks so masks sharing particles across a block boundary are not treated
% as independent.
P.thetaUncertaintyFallbackEnabled = true;
P.thetaUncertaintyFallbackPreferredBlocks = 3;
P.thetaUncertaintyFallbackMinimumBlocks = 2;
P.thetaUncertaintyFallbackGuardSpacings = 1.0;
P.thetaUncertaintyFallbackMinMasksPerBlock = P.minMasksPerPatch;

% [] -> automatically use the median number of masks contained in the
% successful circular patches at P.thetaUncertaintyRadiusSpacings.
P.thetaUncertaintyFallbackTargetMasks = [];

% Use all sorted/accepted masks by default.
P.energyKeepFraction = 1.0;

% -------------------------- Selection display ----------------------------
P.showMaskCenters = false;
P.showDirectionsOnSelection = true;
P.selectionDirectionPlotStride = 1;    % less clutter while selecting grains
P.directionPlotStride = P.selectionDirectionPlotStride; % compatibility alias
P.publicationDirectionPlotStride = 1;  % sparse publication TEM direction field
P.directionLineLengthPx = [];          % [] -> hullHexa(1)
P.directionLineWidth = 0.65;
P.hexDirectionSymmetry = 2;
P.plotOnlyAnalysisAcceptedDirections = false;
P.saveDirectionColorWheel = true;

% TEM display is linearly contrast-windowed only for visualization; particle
% coordinates and all measurements remain unchanged.
P.temContrastPercentiles = [0.5 99.5];
P.temGamma = 1.0;
P.temInvert = false;
P.temRegionLineWidth = 1.15;
P.temRegionFaceAlpha = 0.030;
P.temMeanDirectionLengthPx = [];  % [] -> 2.5*hullHexa(1)
P.annotateTEMValues = false;      % false -> clean G# labels only
P.directionFieldOnlySelectedGrains = true;
P.directionFieldLineLengthScale = 0.60;
P.directionFieldNeutralRegions = true;
P.temNeutralOutlineDarkWidth = 1.55;
P.temNeutralOutlineLightWidth = 0.65;

% TEM-integrated measured-value figure (theta, alpha and beta on each grain).
P.makeTEMThetaAlphaOverlay = true;
P.temThetaAlphaDirectionStride = 1;   % show every fitted direction in theta/alpha TEM overlay
P.temThetaAlphaDirectionLengthScale = 0.70;
P.temThetaAlphaDirectionLineWidth = 0.70;
P.temThetaAlphaRegionLineWidth = 1.8;
P.temThetaAlphaLabelFontSize = 8.5;
P.temThetaAlphaLabelBackgroundAlpha = 0.78;

% ------------------------- Analysis plotting -----------------------------
P.alphaMapLimits = [];
P.betaMapLimits = [];
P.patchMapMarkerSize = 24;
P.referenceAlphaDeg = [];
P.referenceBetaDeg = [];
P.showIndividualGrainConvergence = true;

P.recordMeanOrientations = true;

% Publication-quality output.
P.saveFigures = true;
P.saveFIG = true;
P.savePDF = true;
P.savePNGdpi = 600;
P.figureFont = 'Arial';

%% ----------------------------- LOAD DATA --------------------------------

if isempty(P.dataFile) || ~isfile(P.dataFile)
    [f,p] = uigetfile('*.mat','Choose exported mask data');
    if isequal(f,0)
        error('No input file selected.');
    end
    P.dataFile = fullfile(p,f);
end

S = load(P.dataFile);

centers = requireVariable(S, {'centers'});

coorMasks = requireVariable(S, ...
    {'coorOfMasksHexa','coorOfHullsHexa','coorOfHulls'});

indPerMask = requireVariable(S, ...
    {'indPerCentHexa','indPerCent'});

hullHexa = requireVariable(S, ...
    {'hullHexa','hull'});

maskEnergy = optionalVariable(S, ...
    {'eOfMasksHexa','eOfHullsHexa','eOfHulls'}, []);

imageP = optionalVariable(S, {'imageP'}, []);

% Match the app's direction-segment length exactly. In plotDirectionColor,
% the app uses a=hullHexa(1)/2 on each side of the mask center, hence the
% full plotted segment length is hullHexa(1).
if isempty(P.directionLineLengthPx)
    P.directionLineLengthPx = hullHexa(1);
end

if isempty(P.outputPrefix)
    [folder,name] = fileparts(P.dataFile);
    if isempty(folder)
        folder = pwd;
    end
    P.outputPrefix = fullfile(folder,[name '_CrB_head_angle']);
end

if isempty(P.regionFile)
    P.regionFile = [P.outputPrefix '_regions.mat'];
end
if isempty(P.pairSelectionFile)
    P.pairSelectionFile = [P.outputPrefix '_pair_selection.mat'];
end

% Basic consistency.
if size(coorMasks,2) < 3
    error('Hexagonal mask coordinates must be N x 3: [x,y,angle].');
end
if size(indPerMask,2) ~= 6
    error('Hexagonal particle association must have six particle indices per mask.');
end
if size(coorMasks,1) ~= size(indPerMask,1)
    error('Number of masks and number of particle-association rows do not match.');
end

% MATLAB export should already use 1-based indices.
if any(indPerMask(:) < 1) || any(indPerMask(:) > size(centers,1))
    error('Particle association indices are outside the valid centers array.');
end

fprintf('\nLoaded %s\n', P.dataFile);
fprintf('  detected particles: %d\n', size(centers,1));
fprintf('  retained hexagonal masks: %d\n', size(coorMasks,1));

% Keep the stored orientation for diagnostics, but use the corrected analytic
% orientation for all grain/twin statistics when requested.
coorMasksStored = coorMasks;
if P.recomputeOrientationFromParticles
    thetaCorrectedRad = correctedHexOrientation(centers,indPerMask,hullHexa);
    coorMasks(:,3) = thetaCorrectedRad;
    dOldNew = axialDifferenceRad(coorMasksStored(:,3),thetaCorrectedRad);
    fprintf('  orientation recomputed with corrected analytic least-squares estimator.\n');
    fprintf('  stored-corrected axial difference: mean %.4f deg, SD %.4f deg.\n', ...
        mean(rad2deg(dOldNew),'omitnan'),std(rad2deg(dOldNew),'omitnan'));
else
    thetaCorrectedRad = coorMasks(:,3);
end

%% -------- RECONSTRUCT ACTUAL SIX-PARTICLE GEOMETRY FOR EVERY MASK -------

G = measureActualHexagons(centers, indPerMask);
if P.computeDirectEdgeControl
    [G.betaDirectDeg,G.betaDirectSDComponentDeg] = ...
        measureDirectEdgeBeta(centers,indPerMask,coorMasks(:,3));
else
    G.betaDirectDeg = nan(size(G.betaDeg));
    G.betaDirectSDComponentDeg = nan(size(G.betaDeg));
end

% Fixed-hull values are diagnostics only; experimental values below are
% reconstructed from the actual six-particle associations.
alphaTemplateDeg = 2*atan2d(hullHexa(2)/2, hullHexa(1)+hullHexa(3));
betaTemplateDeg  = atan2d(hullHexa(2)/2, hullHexa(3));

fprintf('  fixed mask-template alpha: %.4f deg\n', alphaTemplateDeg);
fprintf('  fixed mask-template beta : %.4f deg\n', betaTemplateDeg);
fprintf('  raw six-particle alpha: median %.4f deg, mean %.4f deg, SD %.4f deg\n', ...
    median(G.alphaDeg,'omitnan'), mean(G.alphaDeg,'omitnan'), ...
    std(G.alphaDeg,'omitnan'));
fprintf('  raw six-particle beta : median %.4f deg, mean %.4f deg, SD %.4f deg\n', ...
    median(G.betaDeg,'omitnan'), mean(G.betaDeg,'omitnan'), ...
    std(G.betaDeg,'omitnan'));

% Characteristic mask spacing.  For the app's hexagonal mask, hullHexa(2)
% is normally very close to the nearest-neighbor spacing of mask centers.
maskSpacing = hullHexa(2);
fprintf('  characteristic mask spacing used for patches: %.3f pixels\n\n', maskSpacing);

%% -------------------- MASK SET USED FOR ANALYSIS ------------------------

% The sorted fits in coorMasks / indPerMask are already the accepted masks.
% The alpha post-processing therefore uses the full sorted set by default.
analysisKeep = isfinite(coorMasks(:,1)) & isfinite(coorMasks(:,2)) ...
    & isfinite(coorMasks(:,3));

if ~isempty(maskEnergy) && P.energyKeepFraction < 1
    if numel(maskEnergy) ~= size(coorMasks,1)
        warning('Energy array length does not match number of masks; energy filter ignored.');
    else
        nKeepEnergy = max(1, round(P.energyKeepFraction*numel(maskEnergy)));
        [~,ordE] = sort(maskEnergy(:),'ascend'); % lower is better
        keepE = false(size(maskEnergy(:)));
        keepE(ordE(1:nKeepEnergy)) = true;
        analysisKeep = analysisKeep & keepE;
    end
end

fprintf('Angle analysis uses %d / %d sorted fitted masks (%.1f%%).\n', ...
    nnz(analysisKeep), numel(analysisKeep), 100*nnz(analysisKeep)/numel(analysisKeep));

% IMPORTANT: grain-identification plotting is independent of any optional
% extra filtering. By default all fitted hexagonal masks are displayed, just
% as in the app.
if P.plotOnlyAnalysisAcceptedDirections
    directionPlotMask = analysisKeep;
else
    directionPlotMask = isfinite(coorMasks(:,1)) & isfinite(coorMasks(:,2)) ...
        & isfinite(coorMasks(:,3));
end
fprintf('Direction overlay plots %d / %d fitted masks (stride %d).\n', ...
    nnz(directionPlotMask),size(coorMasks,1),P.directionPlotStride);

%% -------------------------- CHOOSE GRAIN REGIONS -------------------------

regions = {};
if P.reuseSavedRegions && isfile(P.regionFile)
    R = load(P.regionFile,'regions');
    regions = R.regions;
    fprintf('Loaded %d saved grain region(s) from %s\n',numel(regions),P.regionFile);
end

if isempty(imageP) && (isempty(regions) || P.editLoadedRegions)
    error(['Interactive grain selection requires imageP in the MAT file. ' ...
           'Provide/reuse saved regions if imageP is unavailable.']);
end

if isempty(regions) || P.editLoadedRegions
    regions = selectGrainRegionsGUI(imageP,coorMasks,directionPlotMask,hullHexa,P,regions);
    save(P.regionFile,'regions');
    fprintf('Saved %d grain regions to %s\n',numel(regions),P.regionFile);
end

%% ----------------------- GRAIN + PATCH ANALYSIS --------------------------

patchRows = struct([]);
grainRows = struct([]);

allPatchCounter = 0;

for g = 1:numel(regions)
    poly = regions{g};

    inGrain = inpolygon(coorMasks(:,1),coorMasks(:,2),poly(:,1),poly(:,2));
    idxGrain = find(inGrain & analysisKeep);

    if numel(idxGrain) < P.minMasksPerGrain
        warning('Grain %d has only %d fitted masks in the selected region; skipped.',g,numel(idxGrain));
        continue;
    end

    fitGrain = pooledAngles(G,idxGrain);

    thetaGrainDeg = twoFoldCircularMeanDeg(coorMasks(idxGrain,3));
    thetaCircularSDDeg = twoFoldCircularSDDeg(coorMasks(idxGrain,3));

    gr.grainID = g;
    gr.nMasksRaw = numel(idxGrain);
    gr.nMasksUsed = numel(idxGrain);
    gr.meanOrientationDeg = thetaGrainDeg;
    gr.orientationCircularSDDeg = thetaCircularSDDeg;

    gr.alphaDeg = fitGrain.alphaDeg;
    gr.alphaMaskSDDeg = std(G.alphaDeg(idxGrain),'omitnan');
    gr.alphaLeftDeg = fitGrain.alphaLeftDeg;
    gr.alphaRightDeg = fitGrain.alphaRightDeg;
    gr.alphaLeftRightDifferenceDeg = fitGrain.alphaRightDeg-fitGrain.alphaLeftDeg;

    gr.betaDeg = fitGrain.betaDeg;
    gr.betaMaskSDDeg = std(G.betaDeg(idxGrain),'omitnan');
    gr.betaLeftDeg = fitGrain.betaLeftDeg;
    gr.betaRightDeg = fitGrain.betaRightDeg;
    gr.betaLeftRightDifferenceDeg = fitGrain.betaRightDeg-fitGrain.betaLeftDeg;
    gr.betaDirectDeg = mean(G.betaDirectDeg(idxGrain),'omitnan');
    gr.betaDirectSDDeg = std(G.betaDirectDeg(idxGrain),'omitnan');
    gr.betaMinusAlphaDeg = fitGrain.betaDeg-fitGrain.alphaDeg;

    gr.aPx = fitGrain.a;
    gr.bPx = fitGrain.b;
    gr.cPx = fitGrain.c;
    gr.sideEdgeLengthPx = fitGrain.a;
    gr.headEdgeLengthPx = hypot(fitGrain.c,fitGrain.b/2);
    gr.compatibilityLengthMismatchPx = ...
        gr.sideEdgeLengthPx-gr.headEdgeLengthPx;
    gr.compatibilityLengthMismatchFraction = ...
        gr.compatibilityLengthMismatchPx/gr.headEdgeLengthPx;

    grainRows = appendStruct(grainRows,gr);

    fprintf(['Grain %d: Nmask=%d, mean orientation=%.3f deg ' ...
             '(axial circular SD %.3f deg), alpha=%.3f deg, beta=%.3f deg, ' ...
             'beta-alpha=%.3f deg\n'], ...
        g,numel(idxGrain),thetaGrainDeg,thetaCircularSDDeg, ...
        fitGrain.alphaDeg,fitGrain.betaDeg,fitGrain.betaDeg-fitGrain.alphaDeg);

    % Evaluate all requested finite-domain sizes.
    for rr = 1:numel(P.patchRadiusSpacings)
        radiusSp = P.patchRadiusSpacings(rr);
        radiusPx = radiusSp*maskSpacing;

        patchCenters = generatePatchCenters(poly,radiusPx, ...
            P.patchCenterSpacingOverRadius,P.boundarySamples);

        for j = 1:size(patchCenters,1)
            ctr = patchCenters(j,:);
            d2 = sum((coorMasks(idxGrain,1:2)-ctr).^2,2);
            idxPatch = idxGrain(d2 <= radiusPx^2);

            if numel(idxPatch) < P.minMasksPerPatch
                continue;
            end

            fitPatch = pooledAngles(G,idxPatch);

            allPatchCounter = allPatchCounter + 1;
            pr.patchID = allPatchCounter;
            pr.grainID = g;
            pr.radiusSpacings = radiusSp;
            pr.radiusPx = radiusPx;
            pr.centerX = ctr(1);
            pr.centerY = ctr(2);
            pr.nMasks = numel(idxPatch);
            pr.thetaDeg = twoFoldCircularMeanDeg(coorMasks(idxPatch,3));

            pr.alphaDeg = fitPatch.alphaDeg;
            pr.alphaLeftDeg = fitPatch.alphaLeftDeg;
            pr.alphaRightDeg = fitPatch.alphaRightDeg;
            pr.alphaLeftRightDifferenceDeg = ...
                fitPatch.alphaRightDeg-fitPatch.alphaLeftDeg;

            pr.betaDeg = fitPatch.betaDeg;
            pr.betaLeftDeg = fitPatch.betaLeftDeg;
            pr.betaRightDeg = fitPatch.betaRightDeg;
            pr.betaLeftRightDifferenceDeg = ...
                fitPatch.betaRightDeg-fitPatch.betaLeftDeg;
            pr.betaMinusAlphaDeg = fitPatch.betaDeg-fitPatch.alphaDeg;

            pr.aPx = fitPatch.a;
            pr.bPx = fitPatch.b;
            pr.cPx = fitPatch.c;
            pr.sideEdgeLengthPx = fitPatch.a;
            pr.headEdgeLengthPx = hypot(fitPatch.c,fitPatch.b/2);
            pr.compatibilityLengthMismatchPx = ...
                pr.sideEdgeLengthPx-pr.headEdgeLengthPx;
            pr.compatibilityLengthMismatchFraction = ...
                pr.compatibilityLengthMismatchPx/pr.headEdgeLengthPx;

            patchRows = appendStruct(patchRows,pr);
        end
    end
end

if isempty(grainRows)
    error('No grains passed the minimum-mask criterion.');
end
if isempty(patchRows)
    warning('No patches passed the current patch/minimum-mask settings.');
end

grainTable = struct2table(grainRows);
if isempty(patchRows)
    patchTable = table();
else
    patchTable = struct2table(patchRows);
end

%% --------------- ADAPTIVE PATCH-BASED ORIENTATION UNCERTAINTY ------------
% The fitted masks strongly overlap, so their within-grain SD is a measure of
% local mask-level scatter rather than the uncertainty of the grain mean.
%
% Primary estimator:
%   use the non-overlapping circular finite patches already generated above.
%
% Narrow-grain fallback:
%   if fewer than P.thetaUncertaintyMinPatches circular patches fit, project
%   the accepted mask centers onto the spatial long axis of that grain and
%   divide them into contiguous, non-overlapping longitudinal blocks.  The
%   target number of masks per block is matched to a normal circular patch at
%   the same reference scale.  Neighboring blocks are separated by a guard
%   interval in projected position.
%
% In either case each independent spatial region contributes one axial mean
% orientation, and
%
%   orientationUncertaintyDeg =
%       axial_SD(independent-region orientations)/sqrt(Nregions).
%
% This leaves the reported whole-grain orientation itself unchanged.

nGrain = height(grainTable);

% Backward-compatible circular-patch diagnostics.
grainTable.nOrientationPatches = zeros(nGrain,1);
grainTable.patchOrientationMeanDeg = nan(nGrain,1);
grainTable.orientationPatchSDDeg = nan(nGrain,1);

% Generic fields used by the final uncertainty estimate.
grainTable.nOrientationIndependentRegions = zeros(nGrain,1);
grainTable.orientationIndependentRegionMeanDeg = nan(nGrain,1);
grainTable.orientationIndependentRegionSDDeg = nan(nGrain,1);
grainTable.orientationUncertaintyDeg = nan(nGrain,1);
grainTable.orientationFallbackNBlocks = zeros(nGrain,1);
grainTable.orientationFallbackTargetMasks = nan(nGrain,1);
grainTable.orientationUncertaintyMethod = repmat("unavailable",nGrain,1);

thetaFallbackRows = struct([]);

if P.patchCenterSpacingOverRadius < 2
    warning(['P.patchCenterSpacingOverRadius = %.3g gives geometrically ' ...
        'overlapping circular patch disks. The theta uncertainty is intended ' ...
        'to use non-overlapping spatial regions (set this to >= 2).'], ...
        P.patchCenterSpacingOverRadius);
end

rTheta = P.thetaUncertaintyRadiusSpacings;

% Determine the nominal information content of a normal circular patch.
thetaReferenceTargetMasks = NaN;
if ~isempty(patchTable) && any(abs(P.patchRadiusSpacings-rTheta) < 1e-12)
    selRef = abs(patchTable.radiusSpacings-rTheta)<1e-12 & ...
        isfinite(patchTable.thetaDeg) & ...
        patchTable.nMasks>=P.minMasksPerPatch;
    refCounts = patchTable.nMasks(selRef);
    if ~isempty(refCounts)
        thetaReferenceTargetMasks = round(median(refCounts,'omitnan'));
    end
end
if ~isempty(P.thetaUncertaintyFallbackTargetMasks) && ...
        isfinite(P.thetaUncertaintyFallbackTargetMasks)
    thetaReferenceTargetMasks = round(P.thetaUncertaintyFallbackTargetMasks);
end
if ~isfinite(thetaReferenceTargetMasks)
    thetaReferenceTargetMasks = max(P.thetaUncertaintyFallbackMinMasksPerBlock, ...
        P.minMasksPerPatch);
end
thetaReferenceTargetMasks = max(thetaReferenceTargetMasks, ...
    P.thetaUncertaintyFallbackMinMasksPerBlock);

fprintf('\nTheta uncertainty reference information content: %d masks/region.\n', ...
    thetaReferenceTargetMasks);

% -------------------------- Primary circular estimator -------------------
if isempty(patchTable)
    warning(['No finite circular patches are available. Theta uncertainties ' ...
        'will use the narrow-grain longitudinal fallback where possible.']);
elseif ~any(abs(P.patchRadiusSpacings-rTheta) < 1e-12)
    warning(['P.thetaUncertaintyRadiusSpacings = %.3g is not present in ' ...
        'P.patchRadiusSpacings. Circular theta uncertainties are unavailable; ' ...
        'the longitudinal fallback will be attempted.'],rTheta);
else
    for ig = 1:nGrain
        gid = grainTable.grainID(ig);
        selThetaPatch = patchTable.grainID==gid & ...
            abs(patchTable.radiusSpacings-rTheta)<1e-12 & ...
            isfinite(patchTable.thetaDeg);

        thetaPatchDeg = patchTable.thetaDeg(selThetaPatch);
        nThetaPatch = numel(thetaPatchDeg);
        grainTable.nOrientationPatches(ig) = nThetaPatch;

        if nThetaPatch >= 1
            muPatch = twoFoldCircularMeanDeg(deg2rad(thetaPatchDeg));
            grainTable.patchOrientationMeanDeg(ig) = muPatch;
        end

        if nThetaPatch >= P.thetaUncertaintyMinPatches
            sdPatch = twoFoldCircularSDDeg(deg2rad(thetaPatchDeg));
            grainTable.orientationPatchSDDeg(ig) = sdPatch;

            grainTable.nOrientationIndependentRegions(ig) = nThetaPatch;
            grainTable.orientationIndependentRegionMeanDeg(ig) = ...
                grainTable.patchOrientationMeanDeg(ig);
            grainTable.orientationIndependentRegionSDDeg(ig) = sdPatch;
            grainTable.orientationUncertaintyDeg(ig) = ...
                sdPatch/sqrt(nThetaPatch);
            grainTable.orientationUncertaintyMethod(ig) = "circular patches";
        end
    end
end

% ---------------------- Narrow-grain longitudinal fallback ----------------
if P.thetaUncertaintyFallbackEnabled
    guardPx = P.thetaUncertaintyFallbackGuardSpacings*maskSpacing;

    for ig = 1:nGrain
        if isfinite(grainTable.orientationUncertaintyDeg(ig))
            continue;
        end

        gid = grainTable.grainID(ig);
        if gid < 1 || gid > numel(regions)
            warning('Cannot construct theta fallback for grain %d: no matching polygon.',gid);
            continue;
        end

        poly = regions{gid};
        inGrain = inpolygon(coorMasks(:,1),coorMasks(:,2),poly(:,1),poly(:,2));
        idxGrain = find(inGrain & analysisKeep & ...
            isfinite(coorMasks(:,3)));

        if numel(idxGrain) < ...
                P.thetaUncertaintyFallbackMinimumBlocks * ...
                P.thetaUncertaintyFallbackMinMasksPerBlock
            warning(['Grain %d: only %d accepted masks; insufficient for even ' ...
                '%d fallback blocks of %d masks. Theta uncertainty remains NaN.'], ...
                gid,numel(idxGrain),P.thetaUncertaintyFallbackMinimumBlocks, ...
                P.thetaUncertaintyFallbackMinMasksPerBlock);
            continue;
        end

        xy = coorMasks(idxGrain,1:2);
        [blockLocalIdx,longAxis,projCoord,targetUsed] = ...
            makeLongitudinalThetaBlocks( ...
                xy,thetaReferenceTargetMasks, ...
                P.thetaUncertaintyFallbackMinMasksPerBlock, ...
                guardPx,P.thetaUncertaintyFallbackPreferredBlocks, ...
                P.thetaUncertaintyFallbackMinimumBlocks);

        nBlock = numel(blockLocalIdx);
        if nBlock < P.thetaUncertaintyFallbackMinimumBlocks
            warning(['Grain %d: longitudinal fallback produced only %d ' ...
                'independent block(s); theta uncertainty remains NaN.'],gid,nBlock);
            continue;
        end

        thetaBlockDeg = nan(nBlock,1);
        for ib = 1:nBlock
            idxBlock = idxGrain(blockLocalIdx{ib});
            thetaBlockDeg(ib) = ...
                twoFoldCircularMeanDeg(coorMasks(idxBlock,3));

            fb.grainID = gid;
            fb.blockID = ib;
            fb.nMasks = numel(idxBlock);
            fb.thetaDeg = thetaBlockDeg(ib);
            fb.targetMasks = targetUsed;
            fb.guardPx = guardPx;
            fb.longAxisX = longAxis(1);
            fb.longAxisY = longAxis(2);
            fb.projectionMinPx = min(projCoord(blockLocalIdx{ib}));
            fb.projectionMaxPx = max(projCoord(blockLocalIdx{ib}));
            thetaFallbackRows = appendStruct(thetaFallbackRows,fb);
        end

        muBlock = twoFoldCircularMeanDeg(deg2rad(thetaBlockDeg));
        sdBlock = twoFoldCircularSDDeg(deg2rad(thetaBlockDeg));
        semBlock = sdBlock/sqrt(nBlock);

        grainTable.orientationFallbackNBlocks(ig) = nBlock;
        grainTable.orientationFallbackTargetMasks(ig) = targetUsed;
        grainTable.nOrientationIndependentRegions(ig) = nBlock;
        grainTable.orientationIndependentRegionMeanDeg(ig) = muBlock;
        grainTable.orientationIndependentRegionSDDeg(ig) = sdBlock;
        grainTable.orientationUncertaintyDeg(ig) = semBlock;

        if nBlock >= P.thetaUncertaintyFallbackPreferredBlocks
            grainTable.orientationUncertaintyMethod(ig) = ...
                "longitudinal blocks";
        else
            grainTable.orientationUncertaintyMethod(ig) = ...
                "longitudinal blocks (2 only)";
            warning(['Grain %d: theta uncertainty uses only two longitudinal ' ...
                'blocks; retain this value but regard it as less well constrained.'],gid);
        end

        fprintf(['Grain %d theta fallback: %d longitudinal blocks, ' ...
            '%d masks/block target, axial SD %.4f deg, SEM %.4f deg.\n'], ...
            gid,nBlock,targetUsed,sdBlock,semBlock);
    end
end

if isempty(thetaFallbackRows)
    thetaFallbackBlockTable = table();
else
    thetaFallbackBlockTable = struct2table(thetaFallbackRows);
end

fprintf('\nAdaptive grain-orientation uncertainties reference circular radius %.3g mask spacings):\n',rTheta);
disp(grainTable(:,{'grainID','meanOrientationDeg', ...
    'nOrientationPatches','orientationFallbackNBlocks', ...
    'nOrientationIndependentRegions','orientationIndependentRegionSDDeg', ...
    'orientationUncertaintyDeg','orientationUncertaintyMethod'}));

%% --------------------------- DERIVED STATISTICS ---------------------------

% Equal-grain statistics: every manually identified grain contributes once,
% independent of its selected area or number of fitted masks.
meanGrainAlpha = mean(grainTable.alphaDeg,'omitnan');
sdGrainAlpha = std(grainTable.alphaDeg,'omitnan');
semGrainAlpha = sdGrainAlpha/sqrt(height(grainTable));

meanGrainBeta = mean(grainTable.betaDeg,'omitnan');
sdGrainBeta = std(grainTable.betaDeg,'omitnan');
semGrainBeta = sdGrainBeta/sqrt(height(grainTable));

fprintf('\nWhole-grain pooled estimates:\n');
disp(grainTable(:,{'grainID','nMasksUsed','meanOrientationDeg', ...
    'orientationCircularSDDeg','alphaDeg','betaDeg', ...
    'alphaLeftDeg','alphaRightDeg','betaLeftDeg','betaRightDeg', ...
    'compatibilityLengthMismatchFraction'}));
fprintf('Equal-grain alpha = %.5f +/- %.5f deg (SD), SEM = %.5f deg, Ngrain = %d.\n', ...
    meanGrainAlpha,sdGrainAlpha,semGrainAlpha,height(grainTable));
fprintf('Equal-grain beta  = %.5f +/- %.5f deg (SD), SEM = %.5f deg, Ngrain = %d.\n', ...
    meanGrainBeta,sdGrainBeta,semGrainBeta,height(grainTable));
fprintf('Equal-grain beta-alpha = %.5f +/- %.5f deg (SD).\n', ...
    mean(grainTable.betaDeg-grainTable.alphaDeg,'omitnan'), ...
    std(grainTable.betaDeg-grainTable.alphaDeg,'omitnan'));

% Pairwise grain rotations from the measured mean fitted-mask orientations.
% signedRotationDeg is wrapped to [-90,90) because the mask orientation has
% 2-fold (180-deg) symmetry. absRotationDeg is the directly useful quantity
% for comparison with previously measured inter-grain rotation magnitudes.
orientationPairTable = table();
if P.recordMeanOrientations
    if ~isempty(P.orientationPairGrainIDs)
        pairIDs = P.orientationPairGrainIDs;
    elseif P.chooseOrientationPairsGUI
        % Candidate boundaries are consecutive grain IDs only.  They are
        % displayed with their measured rotation and alpha so the user can
        % decide which are actual CrB twin boundaries.  No pair is silently
        % discarded from the final statistics.
        grainIDsTmp = grainTable.grainID(:);
        if numel(grainIDsTmp) >= 2
            candidateIDs = [grainIDsTmp(1:end-1),grainIDsTmp(2:end)];
            candidateTable = buildOrientationPairTable(grainTable,candidateIDs);
            candidateTable = addAnglesToPairTable(candidateTable,grainTable);

            if P.reuseSavedPairSelection && isfile(P.pairSelectionFile)
                Q = load(P.pairSelectionFile,'pairIDs');
                pairIDs = Q.pairIDs;
                fprintf('Loaded %d selected twin boundary pair(s) from %s\n', ...
                    size(pairIDs,1),P.pairSelectionFile);
            else
                pairIDs = selectOrientationPairsGUI(candidateTable,P);
                save(P.pairSelectionFile,'pairIDs');
                fprintf('Saved %d selected twin boundary pair(s) to %s\n', ...
                    size(pairIDs,1),P.pairSelectionFile);
            end
        else
            pairIDs = zeros(0,2);
        end
    else
        pairIDs = resolveOrientationPairs(grainTable.grainID,[], ...
            P.pairBreakAfterGrain);
    end

    if isempty(pairIDs)
        orientationPairTable = table();
    else
        orientationPairTable = buildOrientationPairTable(grainTable,pairIDs);
        orientationPairTable = addAnglesToPairTable(orientationPairTable,grainTable);
    end

    fprintf('\nMean fitted-mask orientations (2-fold circular mean):\n');
    disp(grainTable(:,{'grainID','meanOrientationDeg','orientationCircularSDDeg', ...
        'nOrientationPatches','orientationPatchSDDeg','orientationUncertaintyDeg', ...
        'alphaDeg','betaDeg','betaDirectDeg'}));
    if ~isempty(orientationPairTable)
        fprintf('Neighboring-grain angle comparison:\n');
        disp(orientationPairTable(:,{'grain1','grain2','absRotationDeg', ...
            'rotationUncertaintyDeg','alphaPairDeg','betaPairDeg', ...
            'betaMinusAlphaPairDeg','rotationMinusAlphaDeg', ...
            'rotationMinusBetaDeg'}));
    end
end

% Add alpha and beta residuals relative to each patch's parent grain.
if ~isempty(patchTable)
    patchTable.alphaGrainDeg = nan(height(patchTable),1);
    patchTable.alphaResidualDeg = nan(height(patchTable),1);
    patchTable.betaGrainDeg = nan(height(patchTable),1);
    patchTable.betaResidualDeg = nan(height(patchTable),1);
    for i = 1:height(patchTable)
        rowG = find(grainTable.grainID==patchTable.grainID(i),1);
        if ~isempty(rowG)
            patchTable.alphaGrainDeg(i) = grainTable.alphaDeg(rowG);
            patchTable.alphaResidualDeg(i) = ...
                patchTable.alphaDeg(i)-grainTable.alphaDeg(rowG);
            patchTable.betaGrainDeg(i) = grainTable.betaDeg(rowG);
            patchTable.betaResidualDeg(i) = ...
                patchTable.betaDeg(i)-grainTable.betaDeg(rowG);
        end
    end
end

% Grain-resolved convergence table. Each grain is one statistical unit.
% Alpha and beta are treated in parallel.
convergenceTable = table();
grainPatchTable = table();
if ~isempty(patchTable)
    radii = unique(patchTable.radiusSpacings);
    grainIDs = grainTable.grainID(:);

    convRows = struct([]);
    grainPatchRows = struct([]);
    for ir = 1:numel(radii)
        r = radii(ir);

        alphaMeanPerGrain = nan(numel(grainIDs),1);
        alphaSDPerGrain = nan(numel(grainIDs),1);
        betaMeanPerGrain = nan(numel(grainIDs),1);
        betaSDPerGrain = nan(numel(grainIDs),1);
        thetaMeanPerGrain = nan(numel(grainIDs),1);
        thetaSDPerGrain = nan(numel(grainIDs),1);
        thetaSEMPerGrain = nan(numel(grainIDs),1);
        nPatchPerGrain = zeros(numel(grainIDs),1);

        for ig = 1:numel(grainIDs)
            gid = grainIDs(ig);
            sel = patchTable.radiusSpacings==r & patchTable.grainID==gid;

            valsA = patchTable.alphaDeg(sel);
            valsA = valsA(isfinite(valsA));
            valsB = patchTable.betaDeg(sel);
            valsB = valsB(isfinite(valsB));
            valsT = patchTable.thetaDeg(sel);
            valsT = valsT(isfinite(valsT));

            nPatchPerGrain(ig) = max([numel(valsA),numel(valsB),numel(valsT)]);

            if ~isempty(valsA), alphaMeanPerGrain(ig)=mean(valsA); end
            if numel(valsA)>=2, alphaSDPerGrain(ig)=std(valsA); end
            if ~isempty(valsB), betaMeanPerGrain(ig)=mean(valsB); end
            if numel(valsB)>=2, betaSDPerGrain(ig)=std(valsB); end
            if ~isempty(valsT)
                thetaMeanPerGrain(ig) = twoFoldCircularMeanDeg(deg2rad(valsT));
            end
            if numel(valsT)>=2
                thetaSDPerGrain(ig) = twoFoldCircularSDDeg(deg2rad(valsT));
                thetaSEMPerGrain(ig) = thetaSDPerGrain(ig)/sqrt(numel(valsT));
            end

            rowWhole = find(grainTable.grainID==gid,1);
            gp.grainID = gid;
            gp.radiusSpacings = r;
            gp.diameterSpacings = 2*r;
            gp.nPatches = nPatchPerGrain(ig);

            gp.wholeGrainAlphaDeg = grainTable.alphaDeg(rowWhole);
            gp.meanPatchAlphaDeg = alphaMeanPerGrain(ig);
            gp.meanPatchAlphaMinusWholeGrainDeg = ...
                alphaMeanPerGrain(ig)-grainTable.alphaDeg(rowWhole);
            gp.withinGrainPatchAlphaSDDeg = alphaSDPerGrain(ig);

            gp.wholeGrainBetaDeg = grainTable.betaDeg(rowWhole);
            gp.meanPatchBetaDeg = betaMeanPerGrain(ig);
            gp.meanPatchBetaMinusWholeGrainDeg = ...
                betaMeanPerGrain(ig)-grainTable.betaDeg(rowWhole);
            gp.withinGrainPatchBetaSDDeg = betaSDPerGrain(ig);

            gp.wholeGrainOrientationDeg = grainTable.meanOrientationDeg(rowWhole);
            gp.meanPatchOrientationDeg = thetaMeanPerGrain(ig);
            if isfinite(thetaMeanPerGrain(ig))
                gp.meanPatchOrientationMinusWholeGrainDeg = ...
                    twoFoldSignedDifferenceDeg(thetaMeanPerGrain(ig), ...
                    grainTable.meanOrientationDeg(rowWhole));
            else
                gp.meanPatchOrientationMinusWholeGrainDeg = NaN;
            end
            gp.withinGrainPatchOrientationSDDeg = thetaSDPerGrain(ig);
            gp.patchOrientationSEMDeg = thetaSEMPerGrain(ig);

            grainPatchRows = appendStruct(grainPatchRows,gp);
        end

        va = isfinite(alphaMeanPerGrain);
        vasd = isfinite(alphaSDPerGrain);
        vb = isfinite(betaMeanPerGrain);
        vbsd = isfinite(betaSDPerGrain);
        vt = isfinite(thetaMeanPerGrain);
        vtsd = isfinite(thetaSDPerGrain);
        vtsem = isfinite(thetaSEMPerGrain);

        cr.radiusSpacings = r;
        cr.diameterSpacings = 2*r;
        cr.nGrainsWithPatches = nnz(va);

        cr.meanPatchAlphaEqualGrainDeg = mean(alphaMeanPerGrain(va),'omitnan');
        cr.sdPatchAlphaMeanAcrossGrainsDeg = std(alphaMeanPerGrain(va),'omitnan');
        cr.meanWithinGrainAlphaSDDeg = mean(alphaSDPerGrain(vasd),'omitnan');
        cr.sdWithinGrainAlphaSDAcrossGrainsDeg = std(alphaSDPerGrain(vasd),'omitnan');
        cr.rmsWithinGrainAlphaSDDeg = sqrt(mean(alphaSDPerGrain(vasd).^2,'omitnan'));

        cr.meanPatchBetaEqualGrainDeg = mean(betaMeanPerGrain(vb),'omitnan');
        cr.sdPatchBetaMeanAcrossGrainsDeg = std(betaMeanPerGrain(vb),'omitnan');
        cr.meanWithinGrainBetaSDDeg = mean(betaSDPerGrain(vbsd),'omitnan');
        cr.sdWithinGrainBetaSDAcrossGrainsDeg = std(betaSDPerGrain(vbsd),'omitnan');
        cr.rmsWithinGrainBetaSDDeg = sqrt(mean(betaSDPerGrain(vbsd).^2,'omitnan'));

        % Theta is axial; the mean across grains is not physically useful here,
        % but the within-grain patch SD and SEM quantify orientation precision.
        cr.nGrainsWithThetaPatches = nnz(vt);
        cr.meanWithinGrainThetaSDDeg = mean(thetaSDPerGrain(vtsd),'omitnan');
        cr.sdWithinGrainThetaSDAcrossGrainsDeg = std(thetaSDPerGrain(vtsd),'omitnan');
        cr.meanThetaSEMDeg = mean(thetaSEMPerGrain(vtsem),'omitnan');
        cr.sdThetaSEMAcrossGrainsDeg = std(thetaSEMPerGrain(vtsem),'omitnan');

        cr.totalPatches = sum(nPatchPerGrain);
        convRows = appendStruct(convRows,cr);
    end

    convergenceTable = struct2table(convRows);
    grainPatchTable = struct2table(grainPatchRows);

    fprintf('\nFinite-patch convergence (equal grain weighting):\n');
    disp(convergenceTable);
end

%% ------------------------------- PLOTS -----------------------------------

% Clean TEM-integrated documentation figures.  The publication view does not
% cover the TEM with all individual mask directions; a separate sparse
% direction-field panel is produced for orientation documentation.
figTEMRegions = [];
figTEMDirections = [];
figTEMMeasured = [];
figTEMThetaAlphaBeta = [];
if ~isempty(imageP)
    figTEMRegions = makeTEMRegionFigure(imageP,regions,P, ...
        'Selected CrB grains',false,coorMasks,directionPlotMask,hullHexa);

    figTEMDirections = makeTEMRegionFigure(imageP,regions,P, ...
        'CrB fitted-mask direction field',true,coorMasks,directionPlotMask,hullHexa);

    if P.recordMeanOrientations
        figTEMMeasured = makeTEMMeasuredFigure(imageP,regions,grainTable,hullHexa,P);

        if P.makeTEMThetaAlphaOverlay
            figTEMThetaAlphaBeta = makeTEMThetaAlphaBetaOverlay( ...
                imageP,regions,grainTable,patchTable,coorMasks, ...
                directionPlotMask,hullHexa,P);
        end
    end
end

% (1) Alpha map on contrast-windowed TEM.
figAlphaMap = figure('Color','w','Name','CrB alpha finite-domain map', ...
    'Units','centimeters','Position',[2 2 18 15]);
axAlphaMap = axes(figAlphaMap);
showTEM(axAlphaMap,imageP,centers,P);
hold(axAlphaMap,'on');
plotRegionOutlinesNeutral(axAlphaMap,regions,P,false);

mainSel = false(0,1);
if ~isempty(patchTable)
    mainSel = abs(patchTable.radiusSpacings-P.mainPatchRadiusSpacings)<1e-12;
    if any(mainSel)
        scatter(axAlphaMap,patchTable.centerX(mainSel),patchTable.centerY(mainSel), ...
            P.patchMapMarkerSize,patchTable.alphaDeg(mainSel),'filled', ...
            'MarkerEdgeColor',[0.15 0.15 0.15],'LineWidth',0.25);
        colormap(axAlphaMap,'parula');
        alphaLimits = chooseAlphaLimits(patchTable.alphaDeg(mainSel),P.alphaMapLimits);
        clim(axAlphaMap,alphaLimits);
        cb = colorbar(axAlphaMap);
        cb.Label.String = '\alpha (deg)';
        cb.FontName = P.figureFont; cb.FontSize = 10;
    end
end
axis(axAlphaMap,'image'); axis(axAlphaMap,'off');
set(axAlphaMap,'FontName',P.figureFont);

% (2) Beta map on the same finite-domain patches.
figBetaMap = figure('Color','w','Name','CrB beta finite-domain map', ...
    'Units','centimeters','Position',[2 2 18 15]);
axBetaMap = axes(figBetaMap);
showTEM(axBetaMap,imageP,centers,P);
hold(axBetaMap,'on');
plotRegionOutlinesNeutral(axBetaMap,regions,P,false);

if ~isempty(patchTable) && any(mainSel)
    scatter(axBetaMap,patchTable.centerX(mainSel),patchTable.centerY(mainSel), ...
        P.patchMapMarkerSize,patchTable.betaDeg(mainSel),'filled', ...
        'MarkerEdgeColor',[0.15 0.15 0.15],'LineWidth',0.25);
    colormap(axBetaMap,'parula');
    betaLimits = chooseAlphaLimits(patchTable.betaDeg(mainSel),P.betaMapLimits);
    clim(axBetaMap,betaLimits);
    cb = colorbar(axBetaMap);
    cb.Label.String = '\beta (deg)';
    cb.FontName = P.figureFont; cb.FontSize = 10;
end
axis(axBetaMap,'image'); axis(axBetaMap,'off');
set(axBetaMap,'FontName',P.figureFont);

% Whole-grain alpha and beta.
figGrain = figure('Color','w','Name','CrB whole-grain alpha and beta', ...
    'Units','centimeters','Position',[2 2 15.5 10]);
axGrain = axes(figGrain); hold(axGrain,'on');
xG = grainTable.grainID;
hA = plot(axGrain,xG,grainTable.alphaDeg,'o-','MarkerSize',6.5, ...
    'MarkerFaceColor','w','LineWidth',1.35);
hB = plot(axGrain,xG,grainTable.betaDeg,'s-','MarkerSize',6.0, ...
    'MarkerFaceColor','w','LineWidth',1.35);
yline(axGrain,meanGrainAlpha,'--','LineWidth',1.0,'HandleVisibility','off');
yline(axGrain,meanGrainBeta,':','LineWidth',1.0,'HandleVisibility','off');
if ~isempty(P.referenceAlphaDeg)
    yline(axGrain,P.referenceAlphaDeg,'--','LineWidth',1.0,'HandleVisibility','off');
end
if ~isempty(P.referenceBetaDeg)
    yline(axGrain,P.referenceBetaDeg,':','LineWidth',1.0,'HandleVisibility','off');
end
xlabel(axGrain,'Grain ID');
ylabel(axGrain,'Angle (deg)');
xticks(axGrain,xG);
xlim(axGrain,[min(xG)-0.5 max(xG)+0.5]);
legend(axGrain,[hA hB],{'\alpha: lattice head angle','\beta: head-edge inclination'}, ...
    'Location','best','Box','off');
setPublicationAxes(axGrain,P);

% Main angle-summary figure:
% (a) alpha and beta by grain;
% (b) alpha, beta and twin rotation by boundary;
% (c) theta-alpha and theta-beta residuals.
figAngleSummary = figure('Color','w','Name','CrB alpha beta and twin rotation summary', ...
    'Units','centimeters','Position',[2 2 18.5 20]);
tl = tiledlayout(figAngleSummary,3,1,'Padding','compact','TileSpacing','compact');

axA = nexttile(tl); hold(axA,'on');
plot(axA,xG,grainTable.alphaDeg,'o-','MarkerSize',6,'MarkerFaceColor','w','LineWidth',1.3);
plot(axA,xG,grainTable.betaDeg,'s-','MarkerSize',5.7,'MarkerFaceColor','w','LineWidth',1.3);
ylabel(axA,'Angle (deg)');
xticks(axA,xG);
xlim(axA,[min(xG)-0.5 max(xG)+0.5]);
legend(axA,{'\alpha','\beta'},'Location','best','Box','off');
setPublicationAxes(axA,P);
text(axA,0.01,0.96,'(a)','Units','normalized','FontWeight','bold', ...
    'FontName',P.figureFont,'VerticalAlignment','top');

axB = nexttile(tl); hold(axB,'on');
if ~isempty(orientationPairTable)
    xP = 1:height(orientationPairTable);
    labelsP = compose('G%d-G%d',orientationPairTable.grain1,orientationPairTable.grain2);
    plot(axB,xP,orientationPairTable.alphaPairDeg,'o-','LineWidth',1.4, ...
        'MarkerSize',6,'MarkerFaceColor','w');
    plot(axB,xP,orientationPairTable.betaPairDeg,'d-','LineWidth',1.4, ...
        'MarkerSize',5.5,'MarkerFaceColor','w');
    errorbar(axB,xP,orientationPairTable.absRotationDeg, ...
        orientationPairTable.rotationUncertaintyDeg,'s-', ...
        'LineWidth',1.4,'MarkerSize',5.5,'MarkerFaceColor','w', ...
        'CapSize',6);
    xticks(axB,xP); xticklabels(axB,labelsP); xtickangle(axB,35);
    xlim(axB,[0.5 height(orientationPairTable)+0.5]);
    ylabel(axB,'Angle (deg)');
    legend(axB,{'\alpha: adjacent-grain mean','\beta: adjacent-grain mean', ...
        'Twin rotation \theta'},'Location','best','Box','off');
end
setPublicationAxes(axB,P);
text(axB,0.01,0.96,'(b)','Units','normalized','FontWeight','bold', ...
    'FontName',P.figureFont,'VerticalAlignment','top');

axC = nexttile(tl); hold(axC,'on');
if ~isempty(orientationPairTable)
    xP = 1:height(orientationPairTable);
    labelsP = compose('G%d-G%d',orientationPairTable.grain1,orientationPairTable.grain2);
    plot(axC,xP,orientationPairTable.rotationMinusAlphaDeg,'o-', ...
        'LineWidth',1.35,'MarkerSize',6,'MarkerFaceColor','w');
    plot(axC,xP,orientationPairTable.rotationMinusBetaDeg,'s-', ...
        'LineWidth',1.35,'MarkerSize',5.7,'MarkerFaceColor','w');
    yline(axC,0,'--','LineWidth',0.9,'HandleVisibility','off');
    xticks(axC,xP); xticklabels(axC,labelsP); xtickangle(axC,35);
    xlim(axC,[0.5 numel(xP)+0.5]);
    ylabel(axC,'Residual (deg)');
    xlabel(axC,'Twin boundary');
    legend(axC,{'\theta-\alpha','\theta-\beta'}, ...
        'Location','best','Box','off');
end
setPublicationAxes(axC,P);
text(axC,0.01,0.96,'(c)','Units','normalized','FontWeight','bold', ...
    'FontName',P.figureFont,'VerticalAlignment','top');

% Standalone measured-values plot.
figMeasuredAngles = figure('Color','w','Name','Measured CrB alpha beta and twin rotation', ...
    'Units','centimeters','Position',[2 2 17.5 9.8]);
axMeasured = axes(figMeasuredAngles); hold(axMeasured,'on');
if ~isempty(orientationPairTable)
    xP = 1:height(orientationPairTable);
    labelsP = compose('G%d-G%d',orientationPairTable.grain1,orientationPairTable.grain2);

    hA = plot(axMeasured,xP,orientationPairTable.alphaPairDeg,'o-', ...
        'LineWidth',1.5,'MarkerSize',6.5,'MarkerFaceColor','w');
    hB = plot(axMeasured,xP,orientationPairTable.betaPairDeg,'d-', ...
        'LineWidth',1.5,'MarkerSize',6.0,'MarkerFaceColor','w');
    hT = errorbar(axMeasured,xP,orientationPairTable.absRotationDeg, ...
        orientationPairTable.rotationUncertaintyDeg,'s-', ...
        'LineWidth',1.5,'MarkerSize',6.0,'MarkerFaceColor','w', ...
        'CapSize',7);

    xticks(axMeasured,xP);
    xticklabels(axMeasured,labelsP);
    xtickangle(axMeasured,35);
    xlim(axMeasured,[0.5 height(orientationPairTable)+0.5]);

    thetaLo = orientationPairTable.absRotationDeg - ...
        orientationPairTable.rotationUncertaintyDeg;
    thetaHi = orientationPairTable.absRotationDeg + ...
        orientationPairTable.rotationUncertaintyDeg;
    allAngles = [orientationPairTable.alphaPairDeg; ...
                 orientationPairTable.betaPairDeg; ...
                 orientationPairTable.absRotationDeg; thetaLo; thetaHi];
    allAngles = allAngles(isfinite(allAngles));
    if ~isempty(allAngles)
        yLo = min(allAngles);
        yHi = max(allAngles);
        span = max(yHi-yLo,0.8);
        pad = max(0.18,0.12*span);
        ylim(axMeasured,[yLo-pad yHi+pad]);
    end

    ylabel(axMeasured,'Angle (deg)');
    xlabel(axMeasured,'Twin boundary');
    legend(axMeasured,[hA hB hT], ...
        {'Lattice head angle \alpha','Edge angle \beta','Twin rotation \theta'}, ...
        'Location','best','Box','off');
end
setPublicationAxes(axMeasured,P);

% Consistency scatter: theta versus alpha and theta versus beta.
figConsistency = figure('Color','w','Name','CrB theta comparison with alpha and beta', ...
    'Units','centimeters','Position',[2 2 18 9]);
tiledlayout(figConsistency,1,2,'Padding','compact','TileSpacing','compact');

axConsA = nexttile; hold(axConsA,'on');
if ~isempty(orientationPairTable)
    x = orientationPairTable.alphaPairDeg;
    y = orientationPairTable.absRotationDeg;
    errorbar(axConsA,x,y,orientationPairTable.rotationUncertaintyDeg, ...
        'LineStyle','none','CapSize',5,'HandleVisibility','off');
    scatter(axConsA,x,y,48,'o','LineWidth',1.3);
    lo = min([x;y])-0.25; hi = max([x;y])+0.25;
    xx = linspace(lo,hi,200);
    plot(axConsA,xx,xx,'--','LineWidth',1.0);
    axis(axConsA,'square'); xlim(axConsA,[lo hi]); ylim(axConsA,[lo hi]);
    xlabel(axConsA,'Mean \alpha of adjacent grains (deg)');
    ylabel(axConsA,'Twin rotation \theta (deg)');
    legend(axConsA,{'boundaries','\theta=\alpha'},'Location','best','Box','off');
end
setPublicationAxes(axConsA,P);

axConsB = nexttile; hold(axConsB,'on');
if ~isempty(orientationPairTable)
    x = orientationPairTable.betaPairDeg;
    y = orientationPairTable.absRotationDeg;
    errorbar(axConsB,x,y,orientationPairTable.rotationUncertaintyDeg, ...
        'LineStyle','none','CapSize',5,'HandleVisibility','off');
    scatter(axConsB,x,y,48,'s','LineWidth',1.3);
    lo = min([x;y])-0.25; hi = max([x;y])+0.25;
    xx = linspace(lo,hi,200);
    plot(axConsB,xx,xx,'--','LineWidth',1.0);
    axis(axConsB,'square'); xlim(axConsB,[lo hi]); ylim(axConsB,[lo hi]);
    xlabel(axConsB,'Mean \beta of adjacent grains (deg)');
    ylabel(axConsB,'Twin rotation \theta (deg)');
    legend(axConsB,{'boundaries','\theta=\beta'},'Location','best','Box','off');
end
setPublicationAxes(axConsB,P);

% Direct-edge beta control.
figDirectBeta = [];
if P.computeDirectEdgeControl
    figDirectBeta = figure('Color','w','Name','Direct-edge beta control', ...
        'Units','centimeters','Position',[2 2 15 9.5]);
    axD = axes(figDirectBeta); hold(axD,'on');
    plot(axD,xG,grainTable.betaDeg,'o-','LineWidth',1.3,'MarkerFaceColor','w');
    plot(axD,xG,grainTable.betaDirectDeg,'s-','LineWidth',1.3,'MarkerFaceColor','w');
    xlabel(axD,'Grain ID'); ylabel(axD,'\beta (deg)');
    xticks(axD,xG);
    legend(axD,{'pooled a,b,c \beta','direct-edge \beta'}, ...
        'Location','best','Box','off');
    setPublicationAxes(axD,P);
end

% Diagnostics: single-mask alpha/beta and main-patch residuals.
figHist = figure('Color','w','Name','CrB angle diagnostics', ...
    'Units','centimeters','Position',[2 2 18 14]);
tiledlayout(figHist,2,2,'Padding','compact','TileSpacing','compact');

axH1 = nexttile;
histogram(axH1,G.alphaDeg(analysisKeep),60,'Normalization','probability');
xlabel(axH1,'Single-mask \alpha (deg)'); ylabel(axH1,'Probability');
xline(axH1,alphaTemplateDeg,'--','LineWidth',1.1); setPublicationAxes(axH1,P);

axH2 = nexttile;
histogram(axH2,G.betaDeg(analysisKeep),60,'Normalization','probability');
xlabel(axH2,'Single-mask \beta (deg)'); ylabel(axH2,'Probability');
xline(axH2,betaTemplateDeg,'--','LineWidth',1.1); setPublicationAxes(axH2,P);

axH3 = nexttile;
if ~isempty(patchTable)
    vals = patchTable.alphaResidualDeg(mainSel);
    vals = vals(isfinite(vals));
    histogram(axH3,vals,25,'Normalization','probability');
    xline(axH3,0,'--','LineWidth',1.1);
    xlabel(axH3,'\alpha_{patch}-\alpha_{grain} (deg)');
    ylabel(axH3,'Probability');
else
    axis(axH3,'off');
end
setPublicationAxes(axH3,P);

axH4 = nexttile;
if ~isempty(patchTable)
    vals = patchTable.betaResidualDeg(mainSel);
    vals = vals(isfinite(vals));
    histogram(axH4,vals,25,'Normalization','probability');
    xline(axH4,0,'--','LineWidth',1.1);
    xlabel(axH4,'\beta_{patch}-\beta_{grain} (deg)');
    ylabel(axH4,'Probability');
else
    axis(axH4,'off');
end
setPublicationAxes(axH4,P);

% Convergence of alpha and beta with finite-domain size.
figConv = figure('Color','w','Name','CrB alpha beta patch-size convergence', ...
    'Units','centimeters','Position',[2 2 18 15]);
tiledlayout(figConv,2,2,'Padding','compact','TileSpacing','compact');
if ~isempty(convergenceTable)
    xDiam = convergenceTable.diameterSpacings;

    axV1 = nexttile; hold(axV1,'on');
    errorbar(axV1,xDiam,convergenceTable.meanPatchAlphaEqualGrainDeg, ...
        convergenceTable.sdPatchAlphaMeanAcrossGrainsDeg,'o-', ...
        'LineWidth',1.25,'MarkerFaceColor','w');
    yline(axV1,meanGrainAlpha,'--','LineWidth',1.0);
    xlabel(axV1,'Patch diameter (mask spacings)'); ylabel(axV1,'\alpha (deg)');
    setPublicationAxes(axV1,P);

    axV2 = nexttile; hold(axV2,'on');
    errorbar(axV2,xDiam,convergenceTable.meanPatchBetaEqualGrainDeg, ...
        convergenceTable.sdPatchBetaMeanAcrossGrainsDeg,'s-', ...
        'LineWidth',1.25,'MarkerFaceColor','w');
    yline(axV2,meanGrainBeta,'--','LineWidth',1.0);
    xlabel(axV2,'Patch diameter (mask spacings)'); ylabel(axV2,'\beta (deg)');
    setPublicationAxes(axV2,P);

    axV3 = nexttile; hold(axV3,'on');
    if P.showIndividualGrainConvergence
        grainIDs = grainTable.grainID(:);
        for ig = 1:numel(grainIDs)
            gid = grainIDs(ig);
            yG = nan(size(xDiam));
            for ir = 1:numel(convergenceTable.radiusSpacings)
                r = convergenceTable.radiusSpacings(ir);
                vals = patchTable.alphaDeg(patchTable.grainID==gid & ...
                    patchTable.radiusSpacings==r);
                if numel(vals)>=2, yG(ir)=std(vals); end
            end
            plot(axV3,xDiam,yG,'-','LineWidth',0.55,'Color',[0.72 0.72 0.72]);
        end
    end
    errorbar(axV3,xDiam,convergenceTable.meanWithinGrainAlphaSDDeg, ...
        convergenceTable.sdWithinGrainAlphaSDAcrossGrainsDeg,'o-', ...
        'LineWidth',1.35,'MarkerFaceColor','w');
    xlabel(axV3,'Patch diameter (mask spacings)');
    ylabel(axV3,'Within-grain SD of patch \alpha (deg)');
    setPublicationAxes(axV3,P);

    axV4 = nexttile; hold(axV4,'on');
    if P.showIndividualGrainConvergence
        grainIDs = grainTable.grainID(:);
        for ig = 1:numel(grainIDs)
            gid = grainIDs(ig);
            yG = nan(size(xDiam));
            for ir = 1:numel(convergenceTable.radiusSpacings)
                r = convergenceTable.radiusSpacings(ir);
                vals = patchTable.betaDeg(patchTable.grainID==gid & ...
                    patchTable.radiusSpacings==r);
                if numel(vals)>=2, yG(ir)=std(vals); end
            end
            plot(axV4,xDiam,yG,'-','LineWidth',0.55,'Color',[0.72 0.72 0.72]);
        end
    end
    errorbar(axV4,xDiam,convergenceTable.meanWithinGrainBetaSDDeg, ...
        convergenceTable.sdWithinGrainBetaSDAcrossGrainsDeg,'s-', ...
        'LineWidth',1.35,'MarkerFaceColor','w');
    xlabel(axV4,'Patch diameter (mask spacings)');
    ylabel(axV4,'Within-grain SD of patch \beta (deg)');
    setPublicationAxes(axV4,P);
end

%% ----------------------------- SAVE OUTPUT -------------------------------

writetable(grainTable,[P.outputPrefix '_grain_summary.csv']);
if P.recordMeanOrientations && ~isempty(orientationPairTable)
    writetable(orientationPairTable,[P.outputPrefix '_orientation_pairs.csv']);
end
if ~isempty(convergenceTable)
    writetable(convergenceTable,[P.outputPrefix '_convergence.csv']);
end
if ~isempty(grainPatchTable)
    writetable(grainPatchTable,[P.outputPrefix '_grain_patch_stats.csv']);
end
if ~isempty(patchTable)
    writetable(patchTable,[P.outputPrefix '_patches.csv']);
end
if ~isempty(thetaFallbackBlockTable)
    writetable(thetaFallbackBlockTable, ...
        [P.outputPrefix '_theta_longitudinal_blocks.csv']);
end

maskDiag = table((1:size(coorMasks,1))',coorMasks(:,1),coorMasks(:,2), ...
    rad2deg(coorMasksStored(:,3)),rad2deg(coorMasks(:,3)), ...
    G.alphaDeg,G.betaDeg,G.betaDeg-G.alphaDeg,G.betaDirectDeg, ...
    G.alphaLeftDeg,G.alphaRightDeg,G.betaLeftDeg,G.betaRightDeg, ...
    G.a,G.b,G.c, ...
    G.a-hypot(G.c,G.b/2), ...
    (G.a-hypot(G.c,G.b/2))./hypot(G.c,G.b/2), ...
    analysisKeep, ...
    'VariableNames',{'maskID','x','y','storedOrientationDeg','correctedOrientationDeg', ...
    'alphaDeg','betaDeg','betaMinusAlphaDeg','betaDirectDeg', ...
    'alphaLeftDeg','alphaRightDeg','betaLeftDeg','betaRightDeg', ...
    'aPx','bPx','cPx','compatibilityLengthMismatchPx', ...
    'compatibilityLengthMismatchFraction','usedInAnalysis'});
writetable(maskDiag,[P.outputPrefix '_mask_diagnostics.csv']);

save([P.outputPrefix '_results.mat'], ...
    'P','regions','G','analysisKeep','grainTable','patchTable','convergenceTable', ...
    'grainPatchTable','thetaFallbackBlockTable','orientationPairTable', ...
    'meanGrainAlpha','sdGrainAlpha','semGrainAlpha', ...
    'meanGrainBeta','sdGrainBeta','semGrainBeta', ...
    'alphaTemplateDeg','betaTemplateDeg','maskSpacing', ...
    'coorMasksStored','coorMasks','-v7.3');

if ~isempty(orientationPairTable)
    muTheta = mean(orientationPairTable.absRotationDeg,'omitnan');
    sdTheta = std(orientationPairTable.absRotationDeg,'omitnan');

    muPairAlpha = mean(orientationPairTable.alphaPairDeg,'omitnan');
    sdPairAlpha = std(orientationPairTable.alphaPairDeg,'omitnan');
    muPairBeta = mean(orientationPairTable.betaPairDeg,'omitnan');
    sdPairBeta = std(orientationPairTable.betaPairDeg,'omitnan');

    muThetaMinusAlpha = mean(orientationPairTable.rotationMinusAlphaDeg,'omitnan');
    sdThetaMinusAlpha = std(orientationPairTable.rotationMinusAlphaDeg,'omitnan');
    muThetaMinusBeta = mean(orientationPairTable.rotationMinusBetaDeg,'omitnan');
    sdThetaMinusBeta = std(orientationPairTable.rotationMinusBetaDeg,'omitnan');

    Rtmp = corrcoef(orientationPairTable.alphaPairDeg, ...
        orientationPairTable.absRotationDeg,'Rows','complete');
    if numel(Rtmp)>=4, corrAlphaTheta = Rtmp(1,2); else, corrAlphaTheta = NaN; end

    Rtmp = corrcoef(orientationPairTable.betaPairDeg, ...
        orientationPairTable.absRotationDeg,'Rows','complete');
    if numel(Rtmp)>=4, corrBetaTheta = Rtmp(1,2); else, corrBetaTheta = NaN; end

    fid = fopen([P.outputPrefix '_angle_statistics.txt'],'w');
    fprintf(fid,'CrB alpha, beta and twin-angle statistics\n\n');
    fprintf(fid,'whole-grain alpha: %.6f +/- %.6f deg (grain SD), N=%d\n', ...
        meanGrainAlpha,sdGrainAlpha,height(grainTable));
    fprintf(fid,'whole-grain beta : %.6f +/- %.6f deg (grain SD), N=%d\n', ...
        meanGrainBeta,sdGrainBeta,height(grainTable));
    fprintf(fid,'pair alpha: %.6f +/- %.6f deg\n',muPairAlpha,sdPairAlpha);
    fprintf(fid,'pair beta : %.6f +/- %.6f deg\n',muPairBeta,sdPairBeta);
    fprintf(fid,'pair beta-alpha: %.6f +/- %.6f deg\n', ...
        mean(orientationPairTable.betaMinusAlphaPairDeg,'omitnan'), ...
        std(orientationPairTable.betaMinusAlphaPairDeg,'omitnan'));
    fprintf(fid,'twin rotation theta: %.6f +/- %.6f deg (boundary-to-boundary SD)\n',muTheta,sdTheta);
    thetaUnc = orientationPairTable.rotationUncertaintyDeg;
    thetaUnc = thetaUnc(isfinite(thetaUnc));
    if ~isempty(thetaUnc)
        fprintf(fid,'individual theta uncertainty from non-overlapping patch SEM: mean %.6f deg, median %.6f deg\n', ...
            mean(thetaUnc),median(thetaUnc));
    end
    fprintf(fid,'theta-alpha: %.6f +/- %.6f deg\n',muThetaMinusAlpha,sdThetaMinusAlpha);
    fprintf(fid,'theta-beta : %.6f +/- %.6f deg\n',muThetaMinusBeta,sdThetaMinusBeta);
    fprintf(fid,'corr(pair alpha, theta): %.6f\n',corrAlphaTheta);
    fprintf(fid,'corr(pair beta, theta) : %.6f\n',corrBetaTheta);
    fclose(fid);

    fprintf('\nFigure-summary angle statistics:\n');
    fprintf('  theta = %.5f +/- %.5f deg (boundary-to-boundary SD)\n',muTheta,sdTheta);
    thetaUnc = orientationPairTable.rotationUncertaintyDeg;
    thetaUnc = thetaUnc(isfinite(thetaUnc));
    if ~isempty(thetaUnc)
        fprintf('  individual theta uncertainty: mean %.5f deg, median %.5f deg\n', ...
            mean(thetaUnc),median(thetaUnc));
    end
    fprintf('  pair alpha = %.5f +/- %.5f deg\n',muPairAlpha,sdPairAlpha);
    fprintf('  pair beta  = %.5f +/- %.5f deg\n',muPairBeta,sdPairBeta);
    fprintf('  theta-alpha = %.5f +/- %.5f deg\n', ...
        muThetaMinusAlpha,sdThetaMinusAlpha);
    fprintf('  theta-beta  = %.5f +/- %.5f deg\n', ...
        muThetaMinusBeta,sdThetaMinusBeta);
    fprintf('  corr(alpha,theta) = %.5f\n',corrAlphaTheta);
    fprintf('  corr(beta,theta)  = %.5f\n',corrBetaTheta);
end

if P.saveFigures
    saveFigureSet(figTEMRegions,[P.outputPrefix '_TEM_grains_clean'],P);
    saveFigureSet(figTEMDirections,[P.outputPrefix '_TEM_direction_field'],P);
    saveFigureSet(figTEMMeasured,[P.outputPrefix '_TEM_grain_mean_orientations'],P);
    saveFigureSet(figTEMThetaAlphaBeta,[P.outputPrefix '_TEM_grain_theta_alpha_beta_values'],P);
    saveFigureSet(figAlphaMap,[P.outputPrefix '_TEM_alpha_map'],P);
    saveFigureSet(figBetaMap,[P.outputPrefix '_TEM_beta_map'],P);
    saveFigureSet(figGrain,[P.outputPrefix '_grain_alpha_beta_publication'],P);
    saveFigureSet(figAngleSummary,[P.outputPrefix '_angle_summary_publication'],P);
    saveFigureSet(figMeasuredAngles,[P.outputPrefix '_theta_alpha_beta_measured_values'],P);
    saveFigureSet(figConsistency,[P.outputPrefix '_theta_vs_alpha_beta_consistency'],P);
    saveFigureSet(figDirectBeta,[P.outputPrefix '_beta_direct_edge_control'],P);
    saveFigureSet(figHist,[P.outputPrefix '_histograms'],P);
    saveFigureSet(figConv,[P.outputPrefix '_patch_size_convergence'],P);

    if P.saveDirectionColorWheel
        saveHexDirectionColorWheel(P.outputPrefix,P.hexDirectionSymmetry,P.savePNGdpi);
    end
end

fprintf('\nSaved outputs with prefix:\n  %s\n',P.outputPrefix);

%% ============================ LOCAL FUNCTIONS ============================

function value = requireVariable(S,names)
    value = [];
    for i=1:numel(names)
        if isfield(S,names{i})
            value = S.(names{i});
            return;
        end
    end
    error('Required variable not found. Tried: %s',strjoin(names,', '));
end

function value = optionalVariable(S,names,defaultValue)
    value = defaultValue;
    for i=1:numel(names)
        if isfield(S,names{i})
            value = S.(names{i});
            return;
        end
    end
end

function G = measureActualHexagons(centers,indPerMask)
    n = size(indPerMask,1);

    a = nan(n,1);
    b = nan(n,1);
    c = nan(n,1);
    bRight = nan(n,1);
    bLeft = nan(n,1);
    cRight = nan(n,1);
    cLeft = nan(n,1);

    alphaDeg = nan(n,1);
    alphaRightDeg = nan(n,1);
    alphaLeftDeg = nan(n,1);

    betaDeg = nan(n,1);
    betaRightDeg = nan(n,1);
    betaLeftDeg = nan(n,1);

    for i=1:n
        p = centers(indPerMask(i,:),:);

        % Ordering inherited from the app:
        % p1=right tip, p2=upper right, p3=upper left,
        % p4=left tip, p5=lower left, p6=lower right.
        aTop = norm(p(2,:)-p(3,:));
        aBottom = norm(p(5,:)-p(6,:));
        a(i) = (aTop+aBottom)/2;

        bRight(i) = norm(p(2,:)-p(6,:));
        bLeft(i)  = norm(p(3,:)-p(5,:));
        b(i) = (bRight(i)+bLeft(i))/2;

        cRight(i) = pointLineDistance(p(1,:),p(2,:),p(6,:));
        cLeft(i)  = pointLineDistance(p(4,:),p(3,:),p(5,:));
        c(i) = (cRight(i)+cLeft(i))/2;

        % Bulk/lattice head angle alpha.
        alphaRightDeg(i) = 2*atan2d(bRight(i)/2, a(i)+cRight(i));
        alphaLeftDeg(i)  = 2*atan2d(bLeft(i)/2,  a(i)+cLeft(i));
        alphaDeg(i) = 2*atan2d(b(i)/2, a(i)+c(i));

        % Local head-edge inclination beta.
        betaRightDeg(i) = atan2d(bRight(i)/2,cRight(i));
        betaLeftDeg(i)  = atan2d(bLeft(i)/2,cLeft(i));
        betaDeg(i) = atan2d(b(i)/2,c(i));
    end

    G = struct('a',a,'b',b,'c',c, ...
        'bRight',bRight,'bLeft',bLeft, ...
        'cRight',cRight,'cLeft',cLeft, ...
        'alphaDeg',alphaDeg, ...
        'alphaRightDeg',alphaRightDeg, ...
        'alphaLeftDeg',alphaLeftDeg, ...
        'betaDeg',betaDeg, ...
        'betaRightDeg',betaRightDeg, ...
        'betaLeftDeg',betaLeftDeg);
end

function d = pointLineDistance(p,a,b)
    v = b-a;
    w = p-a;
    nv = norm(v);
    if nv==0
        d = NaN;
    else
        d = abs(v(1)*w(2)-v(2)*w(1))/nv;
    end
end

function fit = pooledAngles(G,idx)
    % Pool geometry first, then calculate both alpha and beta.
    % This is intentionally not the arithmetic mean of single-mask angles.
    fit.a = mean(G.a(idx),'omitnan');
    fit.b = mean(G.b(idx),'omitnan');
    fit.c = mean(G.c(idx),'omitnan');

    fit.bRight = mean(G.bRight(idx),'omitnan');
    fit.bLeft  = mean(G.bLeft(idx),'omitnan');
    fit.cRight = mean(G.cRight(idx),'omitnan');
    fit.cLeft  = mean(G.cLeft(idx),'omitnan');

    fit.alphaDeg = 2*atan2d(fit.b/2,fit.a+fit.c);
    fit.alphaRightDeg = 2*atan2d(fit.bRight/2,fit.a+fit.cRight);
    fit.alphaLeftDeg  = 2*atan2d(fit.bLeft/2,fit.a+fit.cLeft);

    fit.betaDeg = atan2d(fit.b/2,fit.c);
    fit.betaRightDeg = atan2d(fit.bRight/2,fit.cRight);
    fit.betaLeftDeg  = atan2d(fit.bLeft/2,fit.cLeft);
end

function thetaDeg = twoFoldCircularMeanDeg(thetaRad)
    z = mean(exp(1i*2*thetaRad),'omitnan');
    theta = 0.5*angle(z);
    theta = mod(theta,pi);
    thetaDeg = rad2deg(theta);
end

function sdDeg = twoFoldCircularSDDeg(thetaRad)
    % Axial circular SD for an orientation with period pi.
    % Map theta -> 2 theta, calculate the ordinary circular resultant, then
    % divide the angular spread by two.
    thetaRad = thetaRad(isfinite(thetaRad));
    if numel(thetaRad) < 2
        sdDeg = NaN;
        return;
    end
    R = abs(mean(exp(1i*2*thetaRad)));
    R = min(max(R,eps),1);
    sdRad = 0.5*sqrt(-2*log(R));
    sdDeg = rad2deg(sdRad);
end

function dDeg = twoFoldSignedDifferenceDeg(theta2Deg,theta1Deg)
    % Signed axial orientation difference theta2-theta1, wrapped to
    % [-90,90) deg because theta and theta+180 deg are equivalent.
    dDeg = mod((theta2Deg-theta1Deg)+90,180)-90;
end

function T = buildOrientationPairTable(grainTable,pairsRequested)
    if isempty(grainTable) || height(grainTable)<2
        T = table();
        return;
    end

    availableIDs = grainTable.grainID(:);

    if isempty(pairsRequested)
        pairIDs = nchoosek(availableIDs,2);
    else
        if size(pairsRequested,2) ~= 2
            error('P.orientationPairGrainIDs must be N x 2 rows of grain IDs.');
        end
        pairIDs = pairsRequested;
    end

    rows = struct([]);
    for i=1:size(pairIDs,1)
        g1 = pairIDs(i,1);
        g2 = pairIDs(i,2);
        i1 = find(grainTable.grainID==g1,1);
        i2 = find(grainTable.grainID==g2,1);

        if isempty(i1) || isempty(i2)
            warning('Skipping orientation pair G%d-G%d because one grain is unavailable.',g1,g2);
            continue;
        end

        th1 = grainTable.meanOrientationDeg(i1);
        th2 = grainTable.meanOrientationDeg(i2);
        d = twoFoldSignedDifferenceDeg(th2,th1);

        if ismember('orientationUncertaintyDeg',grainTable.Properties.VariableNames)
            sig1 = grainTable.orientationUncertaintyDeg(i1);
            sig2 = grainTable.orientationUncertaintyDeg(i2);
        else
            sig1 = NaN;
            sig2 = NaN;
        end
        if isfinite(sig1) && isfinite(sig2)
            sigRot = hypot(sig1,sig2);
        else
            sigRot = NaN;
        end

        r.grain1 = g1;
        r.grain2 = g2;
        r.orientation1Deg = th1;
        r.orientation2Deg = th2;
        r.orientation1UncertaintyDeg = sig1;
        r.orientation2UncertaintyDeg = sig2;
        r.signedRotationDeg = d;
        r.absRotationDeg = abs(d);
        r.rotationUncertaintyDeg = sigRot;
        rows = appendStruct(rows,r);
    end

    if isempty(rows)
        T = table();
    else
        T = struct2table(rows);
    end
end

function centersOut = generatePatchCenters(poly,radiusPx,spacingOverRadius,nBoundary)
    xmin=min(poly(:,1)); xmax=max(poly(:,1));
    ymin=min(poly(:,2)); ymax=max(poly(:,2));

    step = spacingOverRadius*radiusPx;
    xs = (xmin+radiusPx):step:(xmax-radiusPx);
    ys = (ymin+radiusPx):step:(ymax-radiusPx);

    centersOut = zeros(0,2);
    phi = linspace(0,2*pi,nBoundary+1);
    phi(end)=[];

    for iy=1:numel(ys)
        for ix=1:numel(xs)
            ctr=[xs(ix),ys(iy)];

            % Require center and sampled circumference to lie in polygon.
            testPts = [ctr; ctr + radiusPx*[cos(phi(:)),sin(phi(:))]];
            in = inpolygon(testPts(:,1),testPts(:,2),poly(:,1),poly(:,2));
            if all(in)
                centersOut(end+1,:) = ctr; %#ok<AGROW>
            end
        end
    end
end

function lims = chooseAlphaLimits(vals,userLimits)
    if ~isempty(userLimits)
        lims = userLimits;
        return;
    end
    vals=vals(isfinite(vals));
    if isempty(vals)
        lims=[0 1];
        return;
    end
    lo=min(vals); hi=max(vals);
    if hi<=lo
        pad=0.25;
    else
        pad=0.05*(hi-lo);
    end
    % Round outward to convenient 0.1-degree limits.
    lims=[floor(10*(lo-pad))/10, ceil(10*(hi+pad))/10];
end

function plotMaskDirectionsColorWheel(ax,coorMasks,stride,lineLengthPx,lineWidth,symmetry)
    % Plot hexagonal-mask directions using the same HSV color-wheel logic
    % as the app, for visual consistency between the app and this script.
    if isempty(coorMasks)
        return;
    end
    if nargin < 3 || isempty(stride)
        stride = 1;
    end
    if nargin < 4 || isempty(lineLengthPx)
        lineLengthPx = 18;
    end
    if nargin < 5 || isempty(lineWidth)
        lineWidth = 0.8;
    end
    if nargin < 6 || isempty(symmetry)
        symmetry = 2;
    end

    idx = 1:stride:size(coorMasks,1);
    xy = coorMasks(idx,1:2);
    th = coorMasks(idx,3);
    col = directionColorsHex(th,symmetry);
    a = lineLengthPx/2;

    hold(ax,'on');
    for i = 1:numel(idx)
        if any(isnan(col(i,:))) || ~isfinite(th(i))
            continue;
        end
        if symmetry == 2
            angList = th(i);
        else
            angList = th(i) + pi/2 + [0, pi/3, 2*pi/3];
        end
        for ang = angList
            x1 = xy(i,1) - cos(ang)*a;
            x2 = xy(i,1) + cos(ang)*a;
            y1 = xy(i,2) - sin(ang)*a;
            y2 = xy(i,2) + sin(ang)*a;
            plot(ax,[x1 x2],[y1 y2],'Color',col(i,:),'LineWidth',lineWidth);
        end
    end
end

function col = directionColorsHex(thetaRad,symmetry)
    % Same HSV convention as the app, but wrap angles into the symmetry
    % interval first so an exactly 0, pi, etc. orientation is not lost by
    % interp1 at the endpoint.
    thetaRad = thetaRad(:);
    if symmetry == 2
        period = pi;
        x = ((1:256).'/256)*period;
        cmap = hsv(256);
    elseif symmetry == 6
        period = pi/3;
        x = ((1:256).'/256)*period;
        cmap = hsv(256);
    else
        error('Hex direction symmetry must be 2 or 6.');
    end

    thetaPlot = mod(thetaRad,period);
    % 0 and period are symmetry-equivalent. Map exact zeros to the upper
    % endpoint because the app's lookup grid is (period/256 ... period).
    thetaPlot(abs(thetaPlot) < 10*eps) = period;
    col = interp1(x,cmap,thetaPlot,'linear',NaN);
end

function saveHexDirectionColorWheel(outputPrefix,symmetry,dpiVal)
    fig = figure('Color','w','Name','Hex direction color wheel');
    ax = axes(fig);
    hold(ax,'on');
    axis(ax,'equal');
    axis(ax,'off');

    n = 600;
    [X,Y] = meshgrid(linspace(-1,1,n), linspace(-1,1,n));
    [phi,rho] = cart2pol(X,Y);
    phi(phi<0) = phi(phi<0) + 2*pi;

    if symmetry == 2
        period = pi;
        wheelTitle = 'Hexagonal-mask direction color wheel (2-fold)';
    else
        period = pi/3;
        wheelTitle = 'Hexagonal-mask direction color wheel (6-fold)';
    end

    hue = mod(phi,period) / period;
    sat = double(rho <= 1);
    val = ones(size(hue));
    rgb = hsv2rgb(cat(3,hue,sat,val));

    alphaIm = zeros(size(rho));
    alphaIm(rho <= 1 & rho >= 0.25) = 1;
    image(ax,[-1 1],[-1 1],rgb,'AlphaData',alphaIm);
    set(ax,'YDir','normal');
    title(ax,wheelTitle,'Interpreter','none');

    if symmetry == 2
        txt = {'0','\pi/2','\pi'};
        ang = [0, pi/2, pi];
    else
        txt = {'0','\pi/6','\pi/3'};
        ang = [0, pi/6, pi/3];
    end
    rr = 1.1;
    for k = 1:numel(ang)
        text(ax, rr*cos(ang(k)), rr*sin(ang(k)), txt{k}, ...
            'HorizontalAlignment','center','VerticalAlignment','middle');
    end

    savefig(fig,[outputPrefix '_direction_color_wheel.fig']);
    exportgraphics(fig,[outputPrefix '_direction_color_wheel.png'],'Resolution',dpiVal);
    close(fig);
end

function s = appendStruct(s,newRow)
    if isempty(s)
        s = newRow;
    else
        s(end+1) = newRow;
    end
end

function theta = correctedHexOrientation(centers,indPerMask,hullHexa)
    % Correct analytic least-squares orientation for the existing six-particle
    % association. Algebraically equivalent to the exact 2D Procrustes angle.
    a = hullHexa(1); b = hullHexa(2); c = hullHexa(3);
    X = [ +(a/2+c),  0; ...
          +(a/2),   +b/2; ...
          -(a/2),   +b/2; ...
          -(a/2+c),  0; ...
          -(a/2),   -b/2; ...
          +(a/2),   -b/2 ];

    n = size(indPerMask,1);
    theta = nan(n,1);
    for i=1:n
        p = centers(indPerMask(i,:),:);
        Y = p-mean(p,1);
        num = sum(X(:,1).*Y(:,2)-X(:,2).*Y(:,1));
        den = sum(X(:,1).*Y(:,1)+X(:,2).*Y(:,2));
        theta(i) = mod(atan2(num,den),pi);
    end
end

function d = axialDifferenceRad(theta1,theta2)
    d = mod((theta1-theta2)+pi/2,pi)-pi/2;
end

function [betaDirectDeg,componentSpreadDeg] = ...
        measureDirectEdgeBeta(centers,indPerMask,thetaRad)
    % Independent direct-edge estimate of beta from the four slanted edges
    % relative to the fitted two-fold mask direction.
    n = size(indPerMask,1);
    betaDirectDeg = nan(n,1);
    componentSpreadDeg = nan(n,1);
    for i=1:n
        p = centers(indPerMask(i,:),:);
        th = rad2deg(thetaRad(i));
        bLL = axialLineDifferenceDeg(p(5,:)-p(4,:),th);
        bLU = axialLineDifferenceDeg(p(3,:)-p(4,:),th);
        bRL = axialLineDifferenceDeg(p(6,:)-p(1,:),th);
        bRU = axialLineDifferenceDeg(p(2,:)-p(1,:),th);
        vals = abs([bLL bLU bRL bRU]);
        betaDirectDeg(i) = mean(vals,'omitnan');
        componentSpreadDeg(i) = std(vals,'omitnan');
    end
end

function d = axialLineDifferenceDeg(v,thetaDeg)
    ang = atan2d(v(2),v(1));
    d = mod((ang-thetaDeg)+90,180)-90;
end


function pairIDs = selectOrientationPairsGUI(candidateTable,P)
    % Explicitly choose which consecutive grain pairs are genuine CrB twin
    % boundaries.  This GUI uses uifigure/uitable for MATLAB R2023a
    % compatibility.  All grains remain in alpha statistics regardless of
    % this choice; the selection only controls theta/alpha boundary plots.

    if isempty(candidateTable)
        pairIDs = zeros(0,2);
        return;
    end

    n = height(candidateTable);

    % Initial suggestion only; the user explicitly confirms the final list.
    use0 = true(n,1);
    if ~isempty(P.twinPairInitialRangeDeg) && numel(P.twinPairInitialRangeDeg)==2
        lo = min(P.twinPairInitialRangeDeg);
        hi = max(P.twinPairInitialRangeDeg);
        use0 = candidateTable.absRotationDeg>=lo & ...
               candidateTable.absRotationDeg<=hi;
    end

    pairLabels = compose('G%d-G%d',candidateTable.grain1,candidateTable.grain2);

    data = table( ...
        use0, ...
        pairLabels, ...
        candidateTable.absRotationDeg, ...
        candidateTable.rotationUncertaintyDeg, ...
        candidateTable.alphaPairDeg, ...
        candidateTable.betaPairDeg, ...
        candidateTable.rotationMinusAlphaDeg, ...
        candidateTable.rotationMinusBetaDeg, ...
        'VariableNames', ...
        {'Use','Boundary','thetaDeg','thetaUncertaintyDeg','alphaDeg','betaDeg', ...
         'thetaMinusAlphaDeg','thetaMinusBetaDeg'});

    pairIDs = zeros(0,2);
    cancelled = false;

    % IMPORTANT: uitable in R2023a must live in a uifigure, not figure.
    fig = uifigure( ...
        'Color','w', ...
        'Name','Choose CrB twin boundaries', ...
        'Position',[220 170 1080 620], ...
        'CloseRequestFcn',@onClose);

    uilabel(fig, ...
        'Position',[30 553 1020 45], ...
        'Text', ...
        ['Check only boundaries that are genuine CrB twins. ' ...
         'All grains remain included in the alpha/beta statistics; ' ...
         'this selection controls only the twin-boundary comparison plots.'], ...
        'FontWeight','bold', ...
        'FontSize',12, ...
        'WordWrap','on');

    tbl = uitable(fig, ...
        'Position',[30 125 1020 415], ...
        'Data',data, ...
        'ColumnEditable',[true false false false false false false false], ...
        'ColumnName', ...
        {'Use','Boundary','theta (deg)','sigma_theta (deg)','alpha (deg)','beta (deg)', ...
         'theta-alpha (deg)','theta-beta (deg)'}, ...
        'RowName',[]);

    % Give the text columns enough room to remain readable.
    try
        tbl.ColumnWidth = {55 95 100 115 100 100 125 125};
    catch
    end

    uibutton(fig,'push', ...
        'Position',[30 38 115 40], ...
        'Text','Suggested', ...
        'ButtonPushedFcn',@onSuggested);

    uibutton(fig,'push', ...
        'Position',[160 38 85 40], ...
        'Text','All', ...
        'ButtonPushedFcn',@onAll);

    uibutton(fig,'push', ...
        'Position',[260 38 85 40], ...
        'Text','None', ...
        'ButtonPushedFcn',@onNone);

    uibutton(fig,'push', ...
        'Position',[820 38 95 40], ...
        'Text','Cancel', ...
        'ButtonPushedFcn',@onCancel);

    uibutton(fig,'push', ...
        'Position',[930 38 120 40], ...
        'Text','Use selected', ...
        'FontWeight','bold', ...
        'ButtonPushedFcn',@onFinish);

    % Unlike uiwait, waitfor does not interfere with ROI drawing elsewhere
    % in the analysis.  It simply waits until this uifigure is deleted.
    waitfor(fig);

    if cancelled
        error('Twin-boundary selection was cancelled.');
    end

    function onSuggested(~,~)
        D = tbl.Data;

        if isempty(P.twinPairInitialRangeDeg) || ...
                numel(P.twinPairInitialRangeDeg)~=2
            use = true(height(candidateTable),1);
        else
            lo2 = min(P.twinPairInitialRangeDeg);
            hi2 = max(P.twinPairInitialRangeDeg);
            use = candidateTable.absRotationDeg>=lo2 & ...
                  candidateTable.absRotationDeg<=hi2;
        end

        D.Use = use;
        tbl.Data = D;
    end

    function onAll(~,~)
        D = tbl.Data;
        D.Use(:) = true;
        tbl.Data = D;
    end

    function onNone(~,~)
        D = tbl.Data;
        D.Use(:) = false;
        tbl.Data = D;
    end

    function onFinish(~,~)
        D = tbl.Data;
        use = logical(D.Use);

        newPairIDs = [candidateTable.grain1(use), ...
                      candidateTable.grain2(use)];

        if isempty(newPairIDs)
            choice = uiconfirm(fig, ...
                ['No twin boundaries are selected. ' ...
                 'Continue with grain-only alpha/beta analysis?'], ...
                'No selected boundaries', ...
                'Options',{'Continue','Keep editing'}, ...
                'DefaultOption',2, ...
                'CancelOption',2);

            if ~strcmp(choice,'Continue')
                return;
            end
        end

        pairIDs = newPairIDs;

        if isvalid(fig)
            delete(fig);
        end
    end

    function onCancel(~,~)
        choice = uiconfirm(fig, ...
            'Cancel the analysis?', ...
            'Cancel pair selection', ...
            'Options',{'Cancel analysis','Keep editing'}, ...
            'DefaultOption',2, ...
            'CancelOption',2);

        if strcmp(choice,'Cancel analysis')
            cancelled = true;
            if isvalid(fig)
                delete(fig);
            end
        end
    end

    function onClose(~,~)
        choice = uiconfirm(fig, ...
            'Cancel the analysis?', ...
            'Close pair selection', ...
            'Options',{'Cancel analysis','Keep editing'}, ...
            'DefaultOption',2, ...
            'CancelOption',2);

        if strcmp(choice,'Cancel analysis')
            cancelled = true;
            if isvalid(fig)
                delete(fig);
            end
        end
    end
end

function pairIDs = resolveOrientationPairs(grainIDs,pairsRequested,pairBreakAfter)
    if ~isempty(pairsRequested)
        if size(pairsRequested,2)~=2
            error('P.orientationPairGrainIDs must be N x 2.');
        end
        pairIDs = pairsRequested;
        return;
    end
    grainIDs = grainIDs(:);
    if numel(grainIDs)<2
        pairIDs = zeros(0,2);
        return;
    end
    pairIDs = [grainIDs(1:end-1),grainIDs(2:end)];
    if ~isempty(pairBreakAfter)
        pairIDs(ismember(pairIDs(:,1),pairBreakAfter(:)),:) = [];
    end
end

function T = addAnglesToPairTable(T,grainTable)
    if isempty(T), return; end
    n = height(T);
    alphaPair = nan(n,1);
    betaPair = nan(n,1);
    for i=1:n
        i1 = find(grainTable.grainID==T.grain1(i),1);
        i2 = find(grainTable.grainID==T.grain2(i),1);
        alphaPair(i) = mean([grainTable.alphaDeg(i1),grainTable.alphaDeg(i2)],'omitnan');
        betaPair(i)  = mean([grainTable.betaDeg(i1),grainTable.betaDeg(i2)],'omitnan');
    end
    T.alphaPairDeg = alphaPair;
    T.betaPairDeg = betaPair;
    T.betaMinusAlphaPairDeg = betaPair-alphaPair;
    T.rotationMinusAlphaDeg = T.absRotationDeg-alphaPair;
    T.rotationMinusBetaDeg = T.absRotationDeg-betaPair;
end

function regions = selectGrainRegionsGUI(imageP,coorMasks,directionPlotMask,hullHexa,P,regions)
    if nargin<6 || isempty(regions), regions = {}; end
    cancelled = false;

    fig = figure('Color','w','Name','Select CrB grain regions','NumberTitle','off', ...
        'Units','normalized','Position',[0.02 0.05 0.96 0.90], ...
        'CloseRequestFcn',@onClose);
    ax = axes(fig,'Units','normalized','Position',[0.025 0.10 0.95 0.87]);
    showTEM(ax,imageP,[],P);
    hold(ax,'on');

    if P.showMaskCenters
        scatter(ax,coorMasks(directionPlotMask,1),coorMasks(directionPlotMask,2), ...
            3,[0.9 0.2 0.2],'filled','Tag','MaskCenter');
    end

    dirHandles = gobjects(0);
    if P.showDirectionsOnSelection
        before = findall(ax,'Type','line');
        plotMaskDirectionsColorWheel(ax,coorMasks(directionPlotMask,:), ...
            P.selectionDirectionPlotStride,P.directionLineLengthPx, ...
            P.directionLineWidth,P.hexDirectionSymmetry);
        after = findall(ax,'Type','line');
        dirHandles = setdiff(after,before);
        set(dirHandles,'Tag','MaskDirection');
    end

    try
        axtoolbar(ax,{'zoomin','zoomout','pan','restoreview'});
    catch
    end
    fullX = xlim(ax); fullY = ylim(ax);

    status = uicontrol(fig,'Style','text','Units','normalized', ...
        'Position',[0.02 0.015 0.31 0.055],'BackgroundColor','w', ...
        'HorizontalAlignment','left','FontWeight','bold','FontSize',10);
    btnDraw = uicontrol(fig,'Style','pushbutton','Units','normalized', ...
        'Position',[0.35 0.018 0.14 0.05],'FontWeight','bold','FontSize',10, ...
        'Callback',@onDraw);
    btnUndo = uicontrol(fig,'Style','pushbutton','Units','normalized', ...
        'Position',[0.50 0.018 0.10 0.05],'String','Undo last', ...
        'FontSize',10,'Callback',@onUndo);
    btnReset = uicontrol(fig,'Style','pushbutton','Units','normalized', ...
        'Position',[0.61 0.018 0.10 0.05],'String','Reset view', ...
        'FontSize',10,'Callback',@onReset);
    chkDir = uicontrol(fig,'Style','checkbox','Units','normalized', ...
        'Position',[0.72 0.023 0.13 0.04],'String','Show directions', ...
        'BackgroundColor','w','Value',P.showDirectionsOnSelection, ...
        'FontSize',9,'Callback',@onToggleDirections);
    btnFinish = uicontrol(fig,'Style','pushbutton','Units','normalized', ...
        'Position',[0.86 0.018 0.12 0.05],'String','Finish', ...
        'FontWeight','bold','FontSize',10,'Callback',@onFinish);

    redrawRegions();
    updateStatus();

    % Do not use uiwait/uiresume here. drawpolygon has its own interactive
    % wait/resume lifecycle and can inadvertently release an outer uiwait
    % when an ROI is completed. Instead, keep this function blocked until
    % the selection figure is explicitly deleted by Finish or Cancel.
    waitfor(fig);

    if cancelled
        error('Grain selection cancelled.');
    end

    function updateStatus()
        n = numel(regions);
        if isempty(P.numberOfGrains)
            status.String = sprintf('%d grain(s) selected. Draw in the intended sequence.',n);
            btnDraw.String = sprintf('Draw grain G%d',n+1);
            btnDraw.Enable = 'on';
        else
            status.String = sprintf('%d / %d grains selected.',n,P.numberOfGrains);
            btnDraw.String = sprintf('Draw grain G%d',min(n+1,P.numberOfGrains));
            if n>=P.numberOfGrains, btnDraw.Enable='off'; else, btnDraw.Enable='on'; end
        end
        if n==0, btnUndo.Enable='off'; else, btnUndo.Enable='on'; end
    end

    function onDraw(~,~)
        try zoom(fig,'off'); pan(fig,'off'); catch, end
        g = numel(regions)+1;
        col = grainColor(g,max(g,7));
        h = drawpolygon(ax,'LineWidth',1.7,'Color',col);
        if isempty(h) || ~isvalid(h) || size(h.Position,1)<3
            if ~isempty(h) && isvalid(h), delete(h); end
            return;
        end
        keep = true;
        if P.confirmEachGrain
            answ = questdlg(sprintf('Keep polygon for G%d?',g), ...
                'Confirm grain','Keep','Redraw','Keep');
            keep = strcmp(answ,'Keep');
        end
        if keep
            regions{end+1,1} = h.Position;
        end
        delete(h);
        redrawRegions();
        updateStatus();
    end

    function onUndo(~,~)
        if ~isempty(regions)
            regions(end)=[];
            redrawRegions();
            updateStatus();
        end
    end

    function onReset(~,~)
        xlim(ax,fullX); ylim(ax,fullY);
    end

    function onToggleDirections(src,~)
        if isempty(dirHandles), return; end
        if src.Value, set(dirHandles(isgraphics(dirHandles)),'Visible','on');
        else, set(dirHandles(isgraphics(dirHandles)),'Visible','off'); end
    end

    function onFinish(~,~)
        if isempty(regions)
            warndlg('Select at least one grain before finishing.');
            return;
        end
        if ~isempty(P.numberOfGrains) && numel(regions)~=P.numberOfGrains
            answ = questdlg(sprintf('You selected %d of %d requested grains. Finish anyway?', ...
                numel(regions),P.numberOfGrains),'Finish selection','Finish','Continue','Continue');
            if ~strcmp(answ,'Finish'), return; end
        end
        % Explicit deletion is the only normal way to leave waitfor(fig).
        % This prevents drawpolygon from closing the grain-selection GUI.
        if isgraphics(fig)
            delete(fig);
        end
    end

    function onClose(~,~)
        answ = questdlg('Cancel grain selection?','Close','Cancel selection','Keep working','Keep working');
        if strcmp(answ,'Cancel selection')
            cancelled = true;
            if isgraphics(fig)
                delete(fig);
            end
        end
    end

    function redrawRegions()
        delete(findall(ax,'Tag','GrainRegion'));
        delete(findall(ax,'Tag','GrainLabel'));
        for j=1:numel(regions)
            p = regions{j};
            col = grainColor(j,max(numel(regions),7));
            patch(ax,p(:,1),p(:,2),col,'FaceAlpha',0.035,'EdgeColor',col, ...
                'LineWidth',1.7,'Tag','GrainRegion');
            text(ax,mean(p(:,1)),mean(p(:,2)),sprintf('G%d',j), ...
                'Color','w','BackgroundColor',col,'Margin',1.2, ...
                'FontWeight','bold','HorizontalAlignment','center','FontSize',11, ...
                'Tag','GrainLabel');
        end
    end
end

function fig = makeTEMRegionFigure(imageP,regions,P,figName,showDirections, ...
        coorMasks,directionPlotMask,hullHexa)
    fig = figure('Color','w','Name',figName,'NumberTitle','off', ...
        'Units','centimeters','Position',[2 2 18 18]);
    ax = axes(fig,'Position',[0.01 0.01 0.98 0.98]);
    showTEM(ax,imageP,[],P); hold(ax,'on');

    if showDirections && ~isempty(coorMasks)
        plotSel = directionPlotMask(:);
        if P.directionFieldOnlySelectedGrains
            insideAny = false(size(coorMasks,1),1);
            for ig = 1:numel(regions)
                pg = regions{ig};
                insideAny = insideAny | inpolygon(coorMasks(:,1),coorMasks(:,2), ...
                    pg(:,1),pg(:,2));
            end
            plotSel = plotSel & insideAny;
        end

        plotMaskDirectionsColorWheel(ax,coorMasks(plotSel,:), ...
            P.publicationDirectionPlotStride, ...
            P.directionFieldLineLengthScale*P.directionLineLengthPx, ...
            max(0.45,0.85*P.directionLineWidth),P.hexDirectionSymmetry);

        if P.directionFieldNeutralRegions
            plotRegionOutlinesNeutral(ax,regions,P,true);
        else
            plotRegionsPublication(ax,regions,P,true);
        end
    else
        plotRegionsPublication(ax,regions,P,true);
    end

    axis(ax,'image'); axis(ax,'off');
end

function fig = makeTEMThetaAlphaBetaOverlay(imageP,regions,grainTable,patchTable, ...
        coorMasks,directionPlotMask,hullHexa,P)
    % TEM-integrated measurement map:
    %   - contrast-windowed TEM
    %   - ALL fitted-mask axial directions
    %   - selected grain boundaries
    %   - G#, theta +/- uncertainty, alpha +/- SD, beta +/- SD
    %
    % theta uncertainty: SEM of non-overlapping finite-patch mean orientations
    % at P.thetaUncertaintyRadiusSpacings. The mask-level axial circular SD is
    % retained in grainTable only as a local-scatter diagnostic.
    % alpha/beta SD: within-grain SD of finite-patch values at
    % P.mainPatchRadiusSpacings; single-mask SD is used only as fallback.

    fig = figure('Color','w', ...
        'Name','Selected CrB grains: measured theta alpha and beta', ...
        'NumberTitle','off','Units','centimeters', ...
        'Position',[2 2 19.5 18.5]);

    ax = axes(fig,'Position',[0.015 0.015 0.97 0.97]);
    showTEM(ax,imageP,[],P);
    hold(ax,'on');

    plotSel = directionPlotMask(:);
    plotMaskDirectionsColorWheel(ax,coorMasks(plotSel,:), ...
        1, ...
        P.temThetaAlphaDirectionLengthScale*P.directionLineLengthPx, ...
        P.temThetaAlphaDirectionLineWidth, ...
        P.hexDirectionSymmetry);

    nReg = numel(regions);
    for g = 1:nReg
        pg = regions{g};
        xx = [pg(:,1);pg(1,1)];
        yy = [pg(:,2);pg(1,2)];
        cReg = grainColor(g,max(nReg,7));
        plot(ax,xx,yy,'-','Color',[0.08 0.08 0.08], ...
            'LineWidth',P.temThetaAlphaRegionLineWidth+0.8);
        plot(ax,xx,yy,'-','Color',cReg, ...
            'LineWidth',P.temThetaAlphaRegionLineWidth);
    end

    for i = 1:height(grainTable)
        gid = grainTable.grainID(i);
        if gid < 1 || gid > numel(regions), continue; end

        pg = regions{gid};
        try
            ps = polyshape(pg(:,1),pg(:,2),'Simplify',false);
            [cx,cy] = centroid(ps);
            if ~isfinite(cx) || ~isfinite(cy)
                cx = mean(pg(:,1)); cy = mean(pg(:,2));
            end
        catch
            cx = mean(pg(:,1)); cy = mean(pg(:,2));
        end

        thetaVal = grainTable.meanOrientationDeg(i);
        thetaSD  = grainTable.orientationUncertaintyDeg(i);
        alphaVal = grainTable.alphaDeg(i);
        betaVal  = grainTable.betaDeg(i);

        alphaSD = NaN;
        betaSD = NaN;
        if ~isempty(patchTable)
            selPatch = patchTable.grainID == gid & ...
                abs(patchTable.radiusSpacings-P.mainPatchRadiusSpacings) < 1e-12;

            valsA = patchTable.alphaDeg(selPatch);
            valsA = valsA(isfinite(valsA));
            if numel(valsA) >= 2, alphaSD = std(valsA); end

            valsB = patchTable.betaDeg(selPatch);
            valsB = valsB(isfinite(valsB));
            if numel(valsB) >= 2, betaSD = std(valsB); end
        end

        if ~isfinite(alphaSD), alphaSD = grainTable.alphaMaskSDDeg(i); end
        if ~isfinite(betaSD),  betaSD  = grainTable.betaMaskSDDeg(i); end

        if isfinite(thetaSD)
            thetaLabel = sprintf('\\theta = %.2f^{\\circ} \\pm %.2f^{\\circ}', ...
                thetaVal,thetaSD);
        else
            thetaLabel = sprintf('\\theta = %.2f^{\\circ}',thetaVal);
        end

        label = { ...
            sprintf('G%d',gid), ...
            thetaLabel, ...
            sprintf('\\alpha = %.2f^{\\circ} \\pm %.2f^{\\circ}', ...
                alphaVal,alphaSD), ...
            sprintf('\\beta = %.2f^{\\circ} \\pm %.2f^{\\circ}', ...
                betaVal,betaSD)};

        cReg = grainColor(gid,max(nReg,7));
        text(ax,cx,cy,label, ...
            'Color','w', ...
            'BackgroundColor',cReg, ...
            'EdgeColor',[0.12 0.12 0.12], ...
            'Margin',1.2, ...
            'FontWeight','bold', ...
            'HorizontalAlignment','center', ...
            'VerticalAlignment','middle', ...
            'FontName',P.figureFont, ...
            'FontSize',P.temThetaAlphaLabelFontSize, ...
            'Interpreter','tex');
    end

    axis(ax,'image');
    axis(ax,'off');
end

function fig = makeTEMMeasuredFigure(imageP,regions,grainTable,hullHexa,P)
    fig = figure('Color','w','Name','CrB grains: mean orientations on TEM', ...
        'NumberTitle','off','Units','centimeters','Position',[2 2 18 18]);
    ax = axes(fig,'Position',[0.01 0.01 0.98 0.98]);
    showTEM(ax,imageP,[],P); hold(ax,'on');
    plotRegionsPublication(ax,regions,P,false);

    if isempty(P.temMeanDirectionLengthPx)
        L = 2.5*hullHexa(1);
    else
        L = P.temMeanDirectionLengthPx;
    end
    for i=1:height(grainTable)
        gid = grainTable.grainID(i);
        p = regions{gid}; ctr = mean(p,1);
        th = deg2rad(grainTable.meanOrientationDeg(i));
        col = directionColorsHex(th,P.hexDirectionSymmetry);
        dx = 0.5*L*cos(th); dy = 0.5*L*sin(th);
        % Thin dark halo followed by the direction-wheel color improves
        % visibility over both bright and dark TEM regions.
        plot(ax,ctr(1)+[-dx dx],ctr(2)+[-dy dy],'-','Color',[0.08 0.08 0.08], ...
            'LineWidth',3.4);
        plot(ax,ctr(1)+[-dx dx],ctr(2)+[-dy dy],'-','Color',col, ...
            'LineWidth',2.0);
        if P.annotateTEMValues
            label = sprintf(['G%d  \\theta=%.2f^\\circ  ' ...
                '\\alpha=%.2f^\\circ  \\beta=%.2f^\\circ'], ...
                gid,grainTable.meanOrientationDeg(i), ...
                grainTable.alphaDeg(i),grainTable.betaDeg(i));
        else
            label = sprintf('G%d',gid);
        end
        cReg = grainColor(gid,max(numel(regions),7));
        text(ax,ctr(1),ctr(2),label,'Color','w','BackgroundColor',cReg, ...
            'Margin',1.1,'FontWeight','bold','HorizontalAlignment','center', ...
            'VerticalAlignment','bottom','FontName',P.figureFont,'FontSize',9, ...
            'Interpreter','tex');
    end
    axis(ax,'image'); axis(ax,'off');
end

function showTEM(ax,imageP,centers,P)
    cla(ax);
    if ~isempty(imageP)
        rgb = temDisplayRGB(imageP,P.temContrastPercentiles,P.temGamma,P.temInvert);
        image(ax,rgb);
        set(ax,'YDir','reverse');
    elseif ~isempty(centers)
        scatter(ax,centers(:,1),centers(:,2),2,[0.55 0.55 0.55],'filled');
        set(ax,'YDir','reverse');
    end
    axis(ax,'image'); axis(ax,'tight');
end

function rgb = temDisplayRGB(im,percentiles,gammaVal,invertFlag)
    x = double(im);
    if ndims(x)==3
        x = mean(x,3,'omitnan');
    end
    finiteX = x(isfinite(x));
    if isempty(finiteX)
        g = zeros(size(x));
    else
        s = sort(finiteX(:));
        n = numel(s);
        p1 = max(0,min(100,percentiles(1)))/100;
        p2 = max(0,min(100,percentiles(2)))/100;
        i1 = 1 + round((n-1)*p1);
        i2 = 1 + round((n-1)*p2);
        lo = s(i1); hi = s(i2);
        if ~(hi>lo)
            lo = s(1); hi = s(end);
        end
        if hi>lo, g=(x-lo)/(hi-lo); else, g=zeros(size(x)); end
        g(~isfinite(g))=0;
        g = min(max(g,0),1);
    end
    if ~isempty(gammaVal) && isfinite(gammaVal) && gammaVal>0 && gammaVal~=1
        g = g.^gammaVal;
    end
    if invertFlag, g=1-g; end
    rgb = repmat(g,1,1,3);
end

function plotRegionsPublication(ax,regions,P,showLabels)
    hold(ax,'on');
    for g=1:numel(regions)
        p = regions{g};
        col = grainColor(g,max(numel(regions),7));
        patch(ax,p(:,1),p(:,2),col,'FaceAlpha',P.temRegionFaceAlpha, ...
            'EdgeColor',col,'LineWidth',P.temRegionLineWidth);
        if showLabels
            text(ax,mean(p(:,1)),mean(p(:,2)),sprintf('G%d',g), ...
                'Color','w','BackgroundColor',col,'Margin',1.0, ...
                'FontWeight','bold','HorizontalAlignment','center', ...
                'FontName',P.figureFont,'FontSize',9);
        end
    end
end

function col = grainColor(g,n)
    C = lines(max(n,7));
    col = C(1+mod(g-1,size(C,1)),:);
end

function plotRegionOutlinesNeutral(ax,regions,P,showLabels)
    if nargin < 4, showLabels = false; end
    hold(ax,'on');
    for g=1:numel(regions)
        p = regions{g};
        xx=[p(:,1);p(1,1)];
        yy=[p(:,2);p(1,2)];

        % Thin dark/light halo keeps the boundary visible on both bright and
        % dark parts of the TEM without introducing another categorical color.
        plot(ax,xx,yy,'-','Color',[0.10 0.10 0.10], ...
            'LineWidth',P.temNeutralOutlineDarkWidth);
        plot(ax,xx,yy,'-','Color',[0.98 0.98 0.98], ...
            'LineWidth',P.temNeutralOutlineLightWidth);

        if showLabels
            ctr = mean(p,1);
            text(ax,ctr(1),ctr(2),sprintf('G%d',g), ...
                'Color','w','BackgroundColor',[0.15 0.15 0.15], ...
                'Margin',0.8,'FontWeight','bold', ...
                'HorizontalAlignment','center','VerticalAlignment','middle', ...
                'FontName',P.figureFont,'FontSize',8.5);
        end
    end
end

function setPublicationAxes(ax,P)
    set(ax,'FontName',P.figureFont,'FontSize',10,'LineWidth',0.9, ...
        'Box','off','TickDir','out','Layer','top');
    grid(ax,'off');
end

function saveFigureSet(fig,baseName,P)
    if isempty(fig) || ~isgraphics(fig), return; end
    if P.saveFIG
        savefig(fig,[baseName '.fig']);
    end
    exportgraphics(fig,[baseName '.png'],'Resolution',P.savePNGdpi,'BackgroundColor','white');
    if P.savePDF
        exportgraphics(fig,[baseName '.pdf'],'ContentType','vector','BackgroundColor','white');
    end
end

function [blocks,longAxis,projCoord,targetUsed] = ...
        makeLongitudinalThetaBlocks(xy,targetNominal,minMasksPerBlock, ...
        guardPx,preferredBlocks,minimumBlocks)
% makeLongitudinalThetaBlocks
% Construct spatially separated blocks along the long axis of a narrow grain.
%
% xy                 : N-by-2 accepted mask-center coordinates.
% targetNominal      : desired masks/block, normally median circular-patch count.
% minMasksPerBlock   : smallest allowed block information content.
% guardPx            : minimum projected gap between neighboring blocks.
% preferredBlocks    : aim for at least this many blocks.
% minimumBlocks      : absolute minimum accepted number of blocks.
%
% The function first finds the first principal spatial axis without requiring
% the Statistics and Machine Learning Toolbox. It then greedily forms compact
% slabs in projected position. The largest target block size that yields the
% preferred number of blocks is used. If that is impossible, the largest
% target yielding the minimum number is returned.

    n = size(xy,1);
    blocks = {};
    longAxis = [1;0];
    projCoord = nan(n,1);
    targetUsed = NaN;

    if n < max(2,minMasksPerBlock*minimumBlocks)
        return;
    end

    x0 = xy - mean(xy,1,'omitnan');
    C = (x0.'*x0)/max(n-1,1);
    [V,D] = eig(C);
    [~,imax] = max(diag(D));
    longAxis = V(:,imax);

    % Deterministic sign convention for reproducible block ordering.
    [~,jmax] = max(abs(longAxis));
    if longAxis(jmax) < 0
        longAxis = -longAxis;
    end

    projCoord = x0*longAxis;
    [sSorted,ord] = sort(projCoord,'ascend');

    targetNominal = min(n,max(minMasksPerBlock,round(targetNominal)));
    candidates = targetNominal:-1:minMasksPerBlock;

    bestMinimum = {};
    bestMinimumTarget = NaN;

    for target = candidates
        candidate = greedyLongitudinalBlocks(sSorted,ord,target,guardPx);

        if numel(candidate) >= preferredBlocks
            blocks = candidate;
            targetUsed = target;
            return;
        end

        if isempty(bestMinimum) && numel(candidate) >= minimumBlocks
            bestMinimum = candidate;
            bestMinimumTarget = target;
        end
    end

    blocks = bestMinimum;
    targetUsed = bestMinimumTarget;
end


function blocks = greedyLongitudinalBlocks(sSorted,ord,targetMasks,guardPx)
% Partition sorted projected positions into contiguous blocks containing
% targetMasks entries, leaving a projected guard interval after each block.

    blocks = {};
    n = numel(ord);
    pos = 1;

    while pos + targetMasks - 1 <= n
        last = pos + targetMasks - 1;
        localSortedIdx = pos:last;
        blocks{end+1,1} = ord(localSortedIdx); %#ok<AGROW>

        blockEnd = sSorted(last);
        pos = last + 1;

        % Drop masks in the guard strip before starting the next block.
        while pos <= n && (sSorted(pos)-blockEnd) < guardPx
            pos = pos + 1;
        end
    end
end

