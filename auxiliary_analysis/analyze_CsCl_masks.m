function analyze_CsCl_masks
% analyze_CsCl_nested_grains_GUI
% -------------------------------------------------------------------------
% Interactive CsCl/BCC orientation analysis with nested/overlapping ROIs.
%
% MATLAB R2023a compatible.
%
% Motivation
% ----------
% The transformed CsCl-like crystals can have appreciable orientation
% variation within a macroscopic grain.  Consequently this analysis keeps
% two distinct spatial levels:
%
%   1. LARGE GRAIN ROIs:
%      describe the orientation of the full transformed grain.
%
%   2. BOUNDARY-SIDE LOCAL ROIs:
%      two smaller polygons, one on each side of a selected grain boundary.
%      These polygons are independent of the large-grain polygons and are
%      intentionally allowed to overlap them and other local ROIs.
%
% For each region the script reports
%
%   thetaMeanDeg       axial circular mean orientation
%   thetaMaskSDDeg     axial SD of all fitted-mask orientations
%   thetaSpatialSDDeg  axial SD of spatial block means
%   thetaMeanSEMDeg    SEM of the spatial block means
%
% thetaSpatialSDDeg is intended as the primary measure of real orientation
% heterogeneity within the region; thetaMeanSEMDeg describes the precision
% of the regional mean at the chosen spatial coarse-graining scale.
%
% For each chosen boundary the script reports both
%
%   dThetaBulkDeg      rotation between the two full parent grains
%   dThetaLocalDeg     rotation measured only in the two local ROIs next
%                      to that boundary
%
% together with propagated uncertainties of the two regional means.
%
% The two-fold axial difference is always reduced to [-90,+90) degrees.
% Both signed and absolute values are saved.
%
% INPUT
% -----
% LCOI v1.0.1 Exporting tab (two-fold rectangular masks):
%   imageP, coorOfHullsRect [x y theta(rad)], hullRect
% Optional: centers, eOfHullsRect, indPerCentRect
%
% Saved projects use coorOfMasksRect and eOfMasksRect instead.
% Legacy exports with BCC names (hullBCC, coorOfHullsBCC,
% eOfHullsBCC and indPerCentBCC) are also supported.
%
% OUTPUTS
% -------
% <prefix>_CsCl_nested_selections.mat
% <prefix>_CsCl_grain_summary.csv
% <prefix>_CsCl_boundary_summary.csv
% <prefix>_CsCl_results.mat
% <prefix>_CsCl_whole_grains_measured.{fig,pdf,png}
% <prefix>_CsCl_boundary_local_measured.{fig,pdf,png}
% <prefix>_CsCl_bulk_vs_boundary_rotation.{fig,pdf,png}
% <prefix>_CsCl_grain_orientation_spread.{fig,pdf,png}
%
% GUI WORKFLOW
% ------------
% 1. Add/Edit the large grains.
% 2. Choose two parent grains in the dropdowns and press "Add boundary".
% 3. Draw the small polygon on side A, then the small polygon on side B.
%    These can lie inside the large parent polygons and can overlap other
%    local selections.
% 4. Repeat for all boundaries of interest.
% 5. Press "Finish + analyze".
%
% IMPORTANT
% ---------
% No unique mask-to-grain assignment is imposed. Membership is evaluated
% independently for every polygon using inpolygon, so overlapping/nested
% ROIs are handled correctly by construction.
%
% -------------------------------------------------------------------------

close all;
clc;

%% =============================== OPTIONS =================================

% Leave empty to choose a MAT file interactively, or set a file path.
P.dataFile = '';

% Empty -> derive from input MAT filename and save next to the input file.
P.outputPrefix = '';

% Load a previous ROI selection immediately on startup.
P.reuseSavedSelections = false;
P.selectionFile = '';  % empty -> <prefix>_CsCl_nested_selections.mat

% Minimum number of fitted masks required for any reported region.
P.minMasksPerRegion = 20;

% Spatial coarse graining used for orientation heterogeneity and mean error.
% One "mask spacing" is estimated from the fitted BCC template dimensions.
P.blockSizeSpacings = 6;
P.minMasksPerBlock = 8;

% Selection / publication direction field.
P.selectionDirectionStride = 1;
P.publicationDirectionStride = 1;
P.directionLengthScale = 0.72;   % relative to min(hullBCC)
P.directionLineWidth = 0.70;
P.nDirectionColorBins = 96;

% TEM display only. Measurements use the original coordinates/angles.
P.temContrastPercentiles = [0.5 99.5];
P.temGamma = 1.0;

% Publication outputs.
P.saveFIG = true;
P.savePDF = true;
P.savePNGdpi = 600;
P.figureFont = 'Arial';

% Optional reference rotations shown only in the comparison plot.
% 38 deg = inherited CrB-like rotation; acosd(1/3) = ideal BCC {112} twin.
P.referenceRotationsDeg = [38, acosd(1/3)];
P.referenceRotationLabels = {'38^\circ', '{112}: cos^{-1}(1/3)'};

%% =============================== LOAD ====================================

if isempty(P.dataFile) || ~isfile(P.dataFile)
    [f,pth] = uigetfile('*.mat','Choose CsCl/BCC fitted-mask MAT file');
    if isequal(f,0)
        return;
    end
    P.dataFile = fullfile(pth,f);
end

S = load(P.dataFile);

[imageP, maskXY, maskTheta, hullBCC, maskEnergy, maskParticleIDs] = ...
    loadBCCVariables(S);

maskTheta = mod(maskTheta(:), pi);
maskXY = double(maskXY);

if isempty(maskXY)
    error('No retained CsCl/BCC masks were found.');
end

if size(maskXY,1) ~= numel(maskTheta)
    error('Mask-coordinate and orientation array lengths do not match.');
end

% Estimate one mask spacing from the fitted rectangle itself.
if isempty(hullBCC) || numel(hullBCC) < 2 || any(~isfinite(hullBCC(:)))
    maskSpacingPx = 15;
else
    % The long dimension of the fitted rectangle is a
    % conservative estimate of one mask-center spacing.
    maskSpacingPx = max(double(hullBCC(:)));
end
blockSizePx = P.blockSizeSpacings * maskSpacingPx;

if isempty(P.outputPrefix)
    [dataDir,dataBase] = fileparts(P.dataFile);
    if isempty(dataDir)
        dataDir = pwd;
    end
    prefix = fullfile(dataDir, dataBase);
else
    prefix = P.outputPrefix;
end

if isempty(P.selectionFile)
    P.selectionFile = [prefix '_CsCl_nested_selections.mat'];
end

%% =============================== STATE ===================================

grainPolys = {};
grainNames = {};
boundaries = struct( ...
    'name',{}, ...
    'grainA',{}, ...
    'grainB',{}, ...
    'polyA',{}, ...
    'polyB',{});

if P.reuseSavedSelections && isfile(P.selectionFile)
    T = load(P.selectionFile);
    if isfield(T,'grainPolys'), grainPolys = T.grainPolys; end
    if isfield(T,'grainNames'), grainNames = T.grainNames; end
    if isfield(T,'boundaries'), boundaries = T.boundaries; end
end

%% ================================ GUI ====================================

fig = uifigure( ...
    'Name','CsCl nested grain / boundary analysis', ...
    'Position',[60 40 1580 930], ...
    'Color','white', ...
    'CloseRequestFcn',@closeRequested);

ax = uiaxes(fig,'Position',[20 55 1190 850]);
hold(ax,'on');
axis(ax,'image');
ax.YDir = 'reverse';
ax.XTick = [];
ax.YTick = [];
ax.Box = 'on';
ax.Toolbar.Visible = 'on';

panel = uipanel(fig, ...
    'Title','Nested ROI controls', ...
    'FontWeight','bold', ...
    'Position',[1225 55 335 850]);

status = uitextarea(panel, ...
    'Position',[15 20 305 135], ...
    'Editable','off', ...
    'Value',{'Ready.'});

uibutton(panel,'Text','Add large grain', ...
    'Position',[15 785 145 32], ...
    'ButtonPushedFcn',@addGrain);

uibutton(panel,'Text','Edit selected grain', ...
    'Position',[175 785 145 32], ...
    'ButtonPushedFcn',@editGrain);

uilabel(panel,'Text','Large grain:', ...
    'Position',[15 746 90 22]);
grainDrop = uidropdown(panel, ...
    'Items',{'(none)'}, ...
    'Position',[105 744 215 28], ...
    'ValueChangedFcn',@selectionChanged);

uibutton(panel,'Text','Delete grain', ...
    'Position',[15 704 145 32], ...
    'ButtonPushedFcn',@deleteGrain);

uibutton(panel,'Text','Rename grain', ...
    'Position',[175 704 145 32], ...
    'ButtonPushedFcn',@renameGrain);

% Boundary controls.
uilabel(panel,'Text','Boundary parent A:', ...
    'Position',[15 645 120 22]);
grainADrop = uidropdown(panel, ...
    'Items',{'(none)'}, ...
    'Position',[140 643 180 28]);

uilabel(panel,'Text','Boundary parent B:', ...
    'Position',[15 607 120 22]);
grainBDrop = uidropdown(panel, ...
    'Items',{'(none)'}, ...
    'Position',[140 605 180 28]);

uibutton(panel,'Text','Add boundary', ...
    'Position',[15 558 145 34], ...
    'ButtonPushedFcn',@addBoundary);

uibutton(panel,'Text','Edit boundary ROIs', ...
    'Position',[175 558 145 34], ...
    'ButtonPushedFcn',@editBoundary);

uilabel(panel,'Text','Boundary:', ...
    'Position',[15 520 90 22]);
boundaryDrop = uidropdown(panel, ...
    'Items',{'(none)'}, ...
    'Position',[105 518 215 28], ...
    'ValueChangedFcn',@selectionChanged);

uibutton(panel,'Text','Delete boundary', ...
    'Position',[15 477 145 32], ...
    'ButtonPushedFcn',@deleteBoundary);

uibutton(panel,'Text','Measure selected', ...
    'Position',[175 477 145 32], ...
    'ButtonPushedFcn',@measureSelected);

% Display controls.
showDirectionsCheck = uicheckbox(panel, ...
    'Text','Show fitted directions', ...
    'Value',true, ...
    'Position',[15 430 180 24], ...
    'ValueChangedFcn',@(~,~) redraw());

showLocalCheck = uicheckbox(panel, ...
    'Text','Show local boundary ROIs', ...
    'Value',true, ...
    'Position',[15 400 200 24], ...
    'ValueChangedFcn',@(~,~) redraw());

uibutton(panel,'Text','Redraw', ...
    'Position',[15 352 95 30], ...
    'ButtonPushedFcn',@(~,~) redraw());

uibutton(panel,'Text','Save selections', ...
    'Position',[120 352 95 30], ...
    'ButtonPushedFcn',@saveSelections);

uibutton(panel,'Text','Load selections', ...
    'Position',[225 352 95 30], ...
    'ButtonPushedFcn',@loadSelections);

uibutton(panel,'Text','Finish + analyze', ...
    'Position',[15 290 305 42], ...
    'FontWeight','bold', ...
    'ButtonPushedFcn',@finishAnalysis);

summaryLabel = uitextarea(panel, ...
    'Position',[15 170 305 105], ...
    'Editable','off', ...
    'Value',{'No region selected.'});

refreshDropdowns();
redraw();

uiwait(fig);

%% ============================ GUI CALLBACKS ===============================

    function addGrain(~,~)
        setStatus('Draw the LARGE parent-grain polygon. Double-click to finish.');
        try
            roi = drawpolygon(ax,'Color',[0.10 0.45 0.85],'LineWidth',1.5);
            pos = roi.Position;
            if isempty(pos) || size(pos,1) < 3
                deleteValid(roi);
                setStatus('Large-grain selection cancelled.');
                return;
            end
            deleteValid(roi);
        catch ME
            setStatus(['Selection cancelled: ' ME.message]);
            return;
        end

        grainPolys{end+1} = pos;
        grainNames{end+1} = sprintf('G%d',numel(grainPolys));
        refreshDropdowns();
        grainDrop.Value = grainNames{end};
        setStatus(sprintf('Added %s.',grainNames{end}));
        redraw();
    end

    function editGrain(~,~)
        gid = selectedGrainIndex();
        if isempty(gid), return; end

        setStatus(sprintf('Edit %s, then double-click/press Enter to finish.',grainNames{gid}));
        try
            roi = drawpolygon(ax, ...
                'Position',grainPolys{gid}, ...
                'Color',[0.10 0.45 0.85], ...
                'LineWidth',1.8);
            wait(roi);
            pos = roi.Position;
            if ~isempty(pos) && size(pos,1) >= 3
                grainPolys{gid} = pos;
                setStatus(sprintf('Updated %s.',grainNames{gid}));
            end
            deleteValid(roi);
        catch ME
            setStatus(['Edit cancelled: ' ME.message]);
        end
        redraw();
    end

    function deleteGrain(~,~)
        gid = selectedGrainIndex();
        if isempty(gid), return; end

        % Delete boundaries that depend on this grain; renumber remaining
        % parent indices after removal.
        keep = true(1,numel(boundaries));
        for k = 1:numel(boundaries)
            if boundaries(k).grainA == gid || boundaries(k).grainB == gid
                keep(k) = false;
            end
        end
        boundaries = boundaries(keep);
        for k = 1:numel(boundaries)
            if boundaries(k).grainA > gid, boundaries(k).grainA = boundaries(k).grainA - 1; end
            if boundaries(k).grainB > gid, boundaries(k).grainB = boundaries(k).grainB - 1; end
        end

        grainPolys(gid) = [];
        grainNames(gid) = [];
        for k = 1:numel(grainNames)
            grainNames{k} = sprintf('G%d',k);
        end
        for k = 1:numel(boundaries)
            boundaries(k).name = sprintf('B%d: %s-%s',k, ...
                grainNames{boundaries(k).grainA},grainNames{boundaries(k).grainB});
        end

        refreshDropdowns();
        setStatus('Grain deleted; dependent boundaries were removed.');
        redraw();
    end

    function renameGrain(~,~)
        gid = selectedGrainIndex();
        if isempty(gid), return; end
        answer = inputdlg('New grain label:','Rename grain',1,{grainNames{gid}});
        if isempty(answer), return; end
        newName = strtrim(answer{1});
        if isempty(newName), return; end
        grainNames{gid} = newName;
        for k = 1:numel(boundaries)
            boundaries(k).name = sprintf('B%d: %s-%s',k, ...
                grainNames{boundaries(k).grainA},grainNames{boundaries(k).grainB});
        end
        refreshDropdowns();
        grainDrop.Value = newName;
        redraw();
    end

    function addBoundary(~,~)
        if numel(grainPolys) < 2
            setStatus('Add at least two large grains first.');
            return;
        end

        ga = dropdownGrainIndex(grainADrop);
        gb = dropdownGrainIndex(grainBDrop);
        if isempty(ga) || isempty(gb) || ga == gb
            setStatus('Choose two different parent grains.');
            return;
        end

        setStatus(sprintf('Draw LOCAL ROI on the %s side of the boundary.',grainNames{ga}));
        try
            r1 = drawpolygon(ax,'Color',[0.00 0.65 0.95],'LineWidth',2.0);
            p1 = r1.Position;
            if isempty(p1) || size(p1,1) < 3
                deleteValid(r1);
                setStatus('Boundary selection cancelled.');
                return;
            end
            deleteValid(r1);

            setStatus(sprintf('Now draw LOCAL ROI on the %s side of the same boundary.',grainNames{gb}));
            r2 = drawpolygon(ax,'Color',[0.95 0.35 0.10],'LineWidth',2.0);
            p2 = r2.Position;
            if isempty(p2) || size(p2,1) < 3
                deleteValid(r2);
                setStatus('Boundary selection cancelled.');
                return;
            end
            deleteValid(r2);
        catch ME
            setStatus(['Boundary selection cancelled: ' ME.message]);
            return;
        end

        k = numel(boundaries)+1;
        boundaries(k).name = sprintf('B%d: %s-%s',k,grainNames{ga},grainNames{gb});
        boundaries(k).grainA = ga;
        boundaries(k).grainB = gb;
        boundaries(k).polyA = p1;
        boundaries(k).polyB = p2;

        refreshDropdowns();
        boundaryDrop.Value = boundaries(k).name;
        setStatus(sprintf('Added %s.',boundaries(k).name));
        redraw();
    end

    function editBoundary(~,~)
        bid = selectedBoundaryIndex();
        if isempty(bid), return; end

        ga = boundaries(bid).grainA;
        gb = boundaries(bid).grainB;

        setStatus(sprintf('Edit local ROI on %s side.',grainNames{ga}));
        try
            r1 = drawpolygon(ax,'Position',boundaries(bid).polyA, ...
                'Color',[0.00 0.65 0.95],'LineWidth',2.0);
            wait(r1);
            p1 = r1.Position;
            if ~isempty(p1) && size(p1,1)>=3
                boundaries(bid).polyA = p1;
            end
            deleteValid(r1);

            setStatus(sprintf('Edit local ROI on %s side.',grainNames{gb}));
            r2 = drawpolygon(ax,'Position',boundaries(bid).polyB, ...
                'Color',[0.95 0.35 0.10],'LineWidth',2.0);
            wait(r2);
            p2 = r2.Position;
            if ~isempty(p2) && size(p2,1)>=3
                boundaries(bid).polyB = p2;
            end
            deleteValid(r2);
        catch ME
            setStatus(['Boundary edit cancelled: ' ME.message]);
        end
        redraw();
    end

    function deleteBoundary(~,~)
        bid = selectedBoundaryIndex();
        if isempty(bid), return; end
        boundaries(bid) = [];
        for k = 1:numel(boundaries)
            boundaries(k).name = sprintf('B%d: %s-%s',k, ...
                grainNames{boundaries(k).grainA},grainNames{boundaries(k).grainB});
        end
        refreshDropdowns();
        setStatus('Boundary deleted.');
        redraw();
    end

    function measureSelected(~,~)
        gid = selectedGrainIndex();
        bid = selectedBoundaryIndex();

        linesOut = {};

        if ~isempty(gid)
            st = regionStats(grainPolys{gid});
            linesOut{end+1} = grainNames{gid}; %#ok<AGROW>
            linesOut{end+1} = sprintf('theta = %.3f deg',st.thetaMeanDeg); %#ok<AGROW>
            linesOut{end+1} = sprintf('mask SD = %.3f deg',st.thetaMaskSDDeg); %#ok<AGROW>
            linesOut{end+1} = sprintf('spatial SD = %.3f deg',st.thetaSpatialSDDeg); %#ok<AGROW>
            linesOut{end+1} = sprintf('mean SEM = %.3f deg',st.thetaMeanSEMDeg); %#ok<AGROW>
            linesOut{end+1} = sprintf('N masks = %d; N blocks = %d',st.nMasks,st.nBlocks); %#ok<AGROW>
        end

        if ~isempty(bid)
            br = oneBoundaryStats(bid);
            linesOut{end+1} = ' '; %#ok<AGROW>
            linesOut{end+1} = boundaries(bid).name; %#ok<AGROW>
            linesOut{end+1} = sprintf('|dtheta| bulk = %.3f +/- %.3f deg', ...
                br.dThetaBulkAbsDeg,br.dThetaBulkUncDeg); %#ok<AGROW>
            linesOut{end+1} = sprintf('|dtheta| local = %.3f +/- %.3f deg', ...
                br.dThetaLocalAbsDeg,br.dThetaLocalUncDeg); %#ok<AGROW>
        end

        if isempty(linesOut)
            linesOut = {'No region selected.'};
        end
        summaryLabel.Value = linesOut;
    end

    function selectionChanged(~,~)
        measureSelected([],[]);
        redraw();
    end

    function saveSelections(~,~)
        save(P.selectionFile,'grainPolys','grainNames','boundaries','P');
        setStatus(['Saved selections: ' P.selectionFile]);
    end

    function loadSelections(~,~)
        [f,pth] = uigetfile('*.mat','Load CsCl nested selection file');
        if isequal(f,0), return; end
        T = load(fullfile(pth,f));
        if isfield(T,'grainPolys'), grainPolys = T.grainPolys; end
        if isfield(T,'grainNames'), grainNames = T.grainNames; end
        if isfield(T,'boundaries'), boundaries = T.boundaries; end
        refreshDropdowns();
        setStatus('Loaded selections.');
        redraw();
    end

    function finishAnalysis(~,~)
        if isempty(grainPolys)
            setStatus('No grains have been selected.');
            return;
        end

        saveSelections([],[]);

        [grainTable,boundaryTable,grainStats,boundaryStats] = calculateAllResults();

        writetable(grainTable,[prefix '_CsCl_grain_summary.csv']);
        writetable(boundaryTable,[prefix '_CsCl_boundary_summary.csv']);

        save([prefix '_CsCl_results.mat'], ...
            'grainStats','boundaryStats','grainTable','boundaryTable', ...
            'grainPolys','grainNames','boundaries','P','maskSpacingPx','blockSizePx');

        makeWholeGrainFigure(grainStats);
        makeBoundaryLocalFigure(boundaryStats);
        makeBulkVsLocalFigure(boundaryStats);
        makeSpreadFigure(grainStats,boundaryStats);

        setStatus({'Analysis complete.', ...
            ['Grain table: ' prefix '_CsCl_grain_summary.csv'], ...
            ['Boundary table: ' prefix '_CsCl_boundary_summary.csv']});

        uiresume(fig);
        delete(fig);
    end

    function closeRequested(~,~)
        choice = uiconfirm(fig, ...
            'Close without finishing the analysis?', ...
            'Close', ...
            'Options',{'Close','Cancel'}, ...
            'DefaultOption','Cancel', ...
            'CancelOption','Cancel');
        if strcmp(choice,'Close')
            uiresume(fig);
            delete(fig);
        end
    end

%% ========================== GUI HELPER FUNCTIONS ==========================

    function refreshDropdowns()
        if isempty(grainNames)
            itemsG = {'(none)'};
        else
            itemsG = grainNames;
        end
        grainDrop.Items = itemsG;
        grainADrop.Items = itemsG;
        grainBDrop.Items = itemsG;

        if ~isempty(grainNames)
            if ~ismember(grainDrop.Value,itemsG), grainDrop.Value = itemsG{1}; end
            if ~ismember(grainADrop.Value,itemsG), grainADrop.Value = itemsG{1}; end
            if ~ismember(grainBDrop.Value,itemsG)
                grainBDrop.Value = itemsG{min(2,numel(itemsG))};
            end
        else
            grainDrop.Value = '(none)';
            grainADrop.Value = '(none)';
            grainBDrop.Value = '(none)';
        end

        if isempty(boundaries)
            boundaryDrop.Items = {'(none)'};
            boundaryDrop.Value = '(none)';
        else
            itemsB = {boundaries.name};
            boundaryDrop.Items = itemsB;
            if ~ismember(boundaryDrop.Value,itemsB)
                boundaryDrop.Value = itemsB{1};
            end
        end
    end

    function gid = selectedGrainIndex()
        gid = [];
        if isempty(grainNames) || strcmp(grainDrop.Value,'(none)'), return; end
        gid = find(strcmp(grainNames,grainDrop.Value),1);
    end

    function gid = dropdownGrainIndex(dd)
        gid = [];
        if isempty(grainNames) || strcmp(dd.Value,'(none)'), return; end
        gid = find(strcmp(grainNames,dd.Value),1);
    end

    function bid = selectedBoundaryIndex()
        bid = [];
        if isempty(boundaries) || strcmp(boundaryDrop.Value,'(none)'), return; end
        bid = find(strcmp({boundaries.name},boundaryDrop.Value),1);
    end

    function setStatus(txt)
        if ischar(txt) || isstring(txt)
            status.Value = cellstr(string(txt));
        else
            status.Value = txt;
        end
        drawnow;
    end

    function redraw()
        cla(ax);
        hold(ax,'on');

        imDisp = prepareTEMForDisplay(imageP,P.temContrastPercentiles,P.temGamma);
        imagesc(ax,imDisp);
        colormap(ax,gray(256));
        axis(ax,'image');
        ax.YDir = 'reverse';
        ax.XTick = [];
        ax.YTick = [];

        if showDirectionsCheck.Value
            % Keep the complete fitted-direction field visible while ROIs are
            % added/edited.  Grain polygons are measurement selections only;
            % they should not act as a display mask for the underlying fits.
            useMask = true(size(maskTheta));
            plotDirectionField(ax,useMask,P.selectionDirectionStride);
        end

        grainCols = lines(max(numel(grainPolys),1));
        for g = 1:numel(grainPolys)
            p = grainPolys{g};
            isSel = ~isempty(selectedGrainIndex()) && selectedGrainIndex()==g;
            lw = 1.3 + 1.1*isSel;
            plot(ax,[p(:,1);p(1,1)],[p(:,2);p(1,2)], ...
                'Color',grainCols(g,:),'LineWidth',lw);
            c = polygonLabelPoint(p);
            text(ax,c(1),c(2),grainNames{g}, ...
                'Color','white','FontWeight','bold','FontSize',10, ...
                'HorizontalAlignment','center','VerticalAlignment','middle', ...
                'BackgroundColor',grainCols(g,:),'Margin',2);
        end

        if showLocalCheck.Value
            for b = 1:numel(boundaries)
                isSel = ~isempty(selectedBoundaryIndex()) && selectedBoundaryIndex()==b;
                lw = 1.5 + 1.2*isSel;
                pA = boundaries(b).polyA;
                pB = boundaries(b).polyB;
                plot(ax,[pA(:,1);pA(1,1)],[pA(:,2);pA(1,2)], ...
                    '-','Color',[0.00 0.75 1.00],'LineWidth',lw);
                plot(ax,[pB(:,1);pB(1,1)],[pB(:,2);pB(1,2)], ...
                    '-','Color',[1.00 0.35 0.05],'LineWidth',lw);

                ca = polygonLabelPoint(pA);
                cb = polygonLabelPoint(pB);
                cm = 0.5*(ca+cb);
                text(ax,cm(1),cm(2),sprintf('B%d',b), ...
                    'Color','black','FontWeight','bold','FontSize',9, ...
                    'HorizontalAlignment','center','BackgroundColor','white','Margin',1);
            end
        end

        title(ax,sprintf('CsCl/BCC orientation field: %d retained masks',size(maskXY,1)), ...
            'FontName',P.figureFont);
        drawnow;
    end

    function c = polygonLabelPoint(p)
        c = mean(p,1,'omitnan');
    end

    function deleteValid(h)
        try
            if isvalid(h), delete(h); end
        catch
        end
    end

%% ============================= STATISTICS ================================

    function st = regionStats(poly)
        inside = inpolygon(maskXY(:,1),maskXY(:,2),poly(:,1),poly(:,2));
        idx = find(inside);

        st = emptyRegionStats();
        st.nMasks = numel(idx);

        if st.nMasks < P.minMasksPerRegion
            return;
        end

        th = maskTheta(idx);
        xy = maskXY(idx,:);

        st.thetaMeanRad = axialMean(th);
        st.thetaMeanDeg = rad2deg(st.thetaMeanRad);
        st.thetaMaskSDDeg = rad2deg(axialSD(th));

        [blockMeans,blockCounts] = spatialBlockMeans(xy,th,poly);
        st.nBlocks = numel(blockMeans);
        st.blockCounts = blockCounts;
        st.blockMeansDeg = rad2deg(blockMeans);

        if st.nBlocks >= 2
            st.thetaSpatialSDDeg = rad2deg(axialSD(blockMeans));
            st.thetaMeanSEMDeg = st.thetaSpatialSDDeg / sqrt(st.nBlocks);
        elseif st.nBlocks == 1
            st.thetaSpatialSDDeg = NaN;
            st.thetaMeanSEMDeg = NaN;
        end
    end

    function st = emptyRegionStats()
        st = struct( ...
            'nMasks',0, ...
            'nBlocks',0, ...
            'thetaMeanRad',NaN, ...
            'thetaMeanDeg',NaN, ...
            'thetaMaskSDDeg',NaN, ...
            'thetaSpatialSDDeg',NaN, ...
            'thetaMeanSEMDeg',NaN, ...
            'blockCounts',[], ...
            'blockMeansDeg',[]);
    end

    function [blockMeans,blockCounts] = spatialBlockMeans(xy,th,poly)
        if isempty(xy)
            blockMeans = [];
            blockCounts = [];
            return;
        end

        x0 = min(poly(:,1));
        y0 = min(poly(:,2));

        ix = floor((xy(:,1)-x0)/blockSizePx);
        iy = floor((xy(:,2)-y0)/blockSizePx);

        keys = [ix iy];
        [uKeys,~,ic] = unique(keys,'rows'); %#ok<ASGLU>

        blockMeans = [];
        blockCounts = [];
        for q = 1:max(ic)
            idq = find(ic==q);
            if numel(idq) >= P.minMasksPerBlock
                blockMeans(end+1,1) = axialMean(th(idq)); %#ok<AGROW>
                blockCounts(end+1,1) = numel(idq); %#ok<AGROW>
            end
        end
    end

    function mu = axialMean(th)
        th = th(isfinite(th));
        if isempty(th)
            mu = NaN;
            return;
        end
        z = mean(exp(1i*2*th));
        mu = 0.5*angle(z);
        mu = mod(mu,pi);
    end

    function s = axialSD(th)
        th = th(isfinite(th));
        if numel(th) < 2
            s = NaN;
            return;
        end
        R = abs(mean(exp(1i*2*th)));
        R = min(max(R,eps),1);
        s = 0.5*sqrt(-2*log(R));
    end

    function d = axialDiffSignedDeg(thetaBdeg,thetaAdeg)
        if ~isfinite(thetaBdeg) || ~isfinite(thetaAdeg)
            d = NaN;
            return;
        end
        d = mod((thetaBdeg-thetaAdeg)+90,180)-90;
    end

    function br = oneBoundaryStats(bid)
        b = boundaries(bid);
        ga = b.grainA;
        gb = b.grainB;

        bulkA = regionStats(grainPolys{ga});
        bulkB = regionStats(grainPolys{gb});
        localA = regionStats(b.polyA);
        localB = regionStats(b.polyB);

        dBulk = axialDiffSignedDeg(bulkB.thetaMeanDeg,bulkA.thetaMeanDeg);
        dLocal = axialDiffSignedDeg(localB.thetaMeanDeg,localA.thetaMeanDeg);

        br = struct;
        br.boundaryID = bid;
        br.name = b.name;
        br.grainA = ga;
        br.grainB = gb;
        br.grainAName = grainNames{ga};
        br.grainBName = grainNames{gb};

        br.bulkA = bulkA;
        br.bulkB = bulkB;
        br.localA = localA;
        br.localB = localB;

        br.dThetaBulkSignedDeg = dBulk;
        br.dThetaBulkAbsDeg = abs(dBulk);
        br.dThetaLocalSignedDeg = dLocal;
        br.dThetaLocalAbsDeg = abs(dLocal);

        br.dThetaBulkUncDeg = hypot(bulkA.thetaMeanSEMDeg,bulkB.thetaMeanSEMDeg);
        br.dThetaLocalUncDeg = hypot(localA.thetaMeanSEMDeg,localB.thetaMeanSEMDeg);
    end

    function [grainTable,boundaryTable,grainStats,boundaryStats] = calculateAllResults()
        nG = numel(grainPolys);
        grainStats = repmat(emptyRegionStats(),nG,1);

        GrainID = (1:nG).';
        GrainName = strings(nG,1);
        N_masks = nan(nG,1);
        N_blocks = nan(nG,1);
        theta_mean_deg = nan(nG,1);
        theta_mask_SD_deg = nan(nG,1);
        theta_spatial_SD_deg = nan(nG,1);
        theta_mean_SEM_deg = nan(nG,1);

        for g = 1:nG
            grainStats(g) = regionStats(grainPolys{g});
            GrainName(g) = string(grainNames{g});
            N_masks(g) = grainStats(g).nMasks;
            N_blocks(g) = grainStats(g).nBlocks;
            theta_mean_deg(g) = grainStats(g).thetaMeanDeg;
            theta_mask_SD_deg(g) = grainStats(g).thetaMaskSDDeg;
            theta_spatial_SD_deg(g) = grainStats(g).thetaSpatialSDDeg;
            theta_mean_SEM_deg(g) = grainStats(g).thetaMeanSEMDeg;
        end

        grainTable = table(GrainID,GrainName,N_masks,N_blocks, ...
            theta_mean_deg,theta_mask_SD_deg,theta_spatial_SD_deg, ...
            theta_mean_SEM_deg);

        nB = numel(boundaries);
        if nB > 0
            boundaryStats = repmat(oneBoundaryStats(1),nB,1);
        else
            boundaryStats = struct([]);
        end

        BoundaryID = (1:nB).';
        BoundaryName = strings(nB,1);
        GrainA = strings(nB,1);
        GrainB = strings(nB,1);

        thetaA_bulk_deg = nan(nB,1);
        thetaB_bulk_deg = nan(nB,1);
        dTheta_bulk_signed_deg = nan(nB,1);
        dTheta_bulk_abs_deg = nan(nB,1);
        dTheta_bulk_unc_deg = nan(nB,1);

        thetaA_local_deg = nan(nB,1);
        thetaB_local_deg = nan(nB,1);
        dTheta_local_signed_deg = nan(nB,1);
        dTheta_local_abs_deg = nan(nB,1);
        dTheta_local_unc_deg = nan(nB,1);

        localA_spatial_SD_deg = nan(nB,1);
        localB_spatial_SD_deg = nan(nB,1);
        localA_mask_SD_deg = nan(nB,1);
        localB_mask_SD_deg = nan(nB,1);
        localA_N_masks = nan(nB,1);
        localB_N_masks = nan(nB,1);
        localA_N_blocks = nan(nB,1);
        localB_N_blocks = nan(nB,1);

        for b = 1:nB
            br = oneBoundaryStats(b);
            boundaryStats(b,1) = br; %#ok<AGROW>

            BoundaryName(b) = string(br.name);
            GrainA(b) = string(br.grainAName);
            GrainB(b) = string(br.grainBName);

            thetaA_bulk_deg(b) = br.bulkA.thetaMeanDeg;
            thetaB_bulk_deg(b) = br.bulkB.thetaMeanDeg;
            dTheta_bulk_signed_deg(b) = br.dThetaBulkSignedDeg;
            dTheta_bulk_abs_deg(b) = br.dThetaBulkAbsDeg;
            dTheta_bulk_unc_deg(b) = br.dThetaBulkUncDeg;

            thetaA_local_deg(b) = br.localA.thetaMeanDeg;
            thetaB_local_deg(b) = br.localB.thetaMeanDeg;
            dTheta_local_signed_deg(b) = br.dThetaLocalSignedDeg;
            dTheta_local_abs_deg(b) = br.dThetaLocalAbsDeg;
            dTheta_local_unc_deg(b) = br.dThetaLocalUncDeg;

            localA_spatial_SD_deg(b) = br.localA.thetaSpatialSDDeg;
            localB_spatial_SD_deg(b) = br.localB.thetaSpatialSDDeg;
            localA_mask_SD_deg(b) = br.localA.thetaMaskSDDeg;
            localB_mask_SD_deg(b) = br.localB.thetaMaskSDDeg;
            localA_N_masks(b) = br.localA.nMasks;
            localB_N_masks(b) = br.localB.nMasks;
            localA_N_blocks(b) = br.localA.nBlocks;
            localB_N_blocks(b) = br.localB.nBlocks;
        end

        boundaryTable = table(BoundaryID,BoundaryName,GrainA,GrainB, ...
            thetaA_bulk_deg,thetaB_bulk_deg, ...
            dTheta_bulk_signed_deg,dTheta_bulk_abs_deg,dTheta_bulk_unc_deg, ...
            thetaA_local_deg,thetaB_local_deg, ...
            dTheta_local_signed_deg,dTheta_local_abs_deg,dTheta_local_unc_deg, ...
            localA_spatial_SD_deg,localB_spatial_SD_deg, ...
            localA_mask_SD_deg,localB_mask_SD_deg, ...
            localA_N_masks,localB_N_masks,localA_N_blocks,localB_N_blocks);
    end

%% ============================ PUBLICATION PLOTS ===========================

    function makeWholeGrainFigure(grainStats)
        f = figure('Color','white','Position',[80 80 1200 1050]);
        a = axes(f);
        hold(a,'on');

        imagesc(a,prepareTEMForDisplay(imageP,P.temContrastPercentiles,P.temGamma));
        colormap(a,gray(256));
        axis(a,'image');
        a.YDir = 'reverse';
        a.XTick = [];
        a.YTick = [];

        useMask = false(size(maskTheta));
        for g = 1:numel(grainPolys)
            useMask = useMask | inpolygon(maskXY(:,1),maskXY(:,2), ...
                grainPolys{g}(:,1),grainPolys{g}(:,2));
        end
        plotDirectionField(a,useMask,P.publicationDirectionStride);

        cols = lines(max(numel(grainPolys),1));
        for g = 1:numel(grainPolys)
            p = grainPolys{g};
            plot(a,[p(:,1);p(1,1)],[p(:,2);p(1,2)], ...
                'Color',cols(g,:),'LineWidth',1.6);

            c = polygonLabelPoint(p);
            st = grainStats(g);
            if isfinite(st.thetaSpatialSDDeg)
                lab = sprintf('%s\n\\theta = %.2f^\\circ\n\\sigma_{sp} = %.2f^\\circ', ...
                    grainNames{g},st.thetaMeanDeg,st.thetaSpatialSDDeg);
            else
                lab = sprintf('%s\n\\theta = %.2f^\\circ', ...
                    grainNames{g},st.thetaMeanDeg);
            end
            text(a,c(1),c(2),lab, ...
                'Interpreter','tex', ...
                'Color','white','FontWeight','bold','FontSize',9, ...
                'HorizontalAlignment','center','VerticalAlignment','middle', ...
                'BackgroundColor',cols(g,:),'Margin',3);
        end

        title(a,'CsCl-like whole-grain orientations','FontName',P.figureFont);
        savePublicationFigure(f,[prefix '_CsCl_whole_grains_measured']);
    end

    function makeBoundaryLocalFigure(boundaryStats)
        f = figure('Color','white','Position',[100 80 1200 1050]);
        a = axes(f);
        hold(a,'on');

        imagesc(a,prepareTEMForDisplay(imageP,P.temContrastPercentiles,P.temGamma));
        colormap(a,gray(256));
        axis(a,'image');
        a.YDir = 'reverse';
        a.XTick = [];
        a.YTick = [];

        % Neutral parent-grain outlines.
        for g = 1:numel(grainPolys)
            p = grainPolys{g};
            plot(a,[p(:,1);p(1,1)],[p(:,2);p(1,2)],'w-','LineWidth',2.5);
            plot(a,[p(:,1);p(1,1)],[p(:,2);p(1,2)],'k-','LineWidth',1.0);
        end

        % Direction field only in local boundary ROIs.
        useMask = false(size(maskTheta));
        for b = 1:numel(boundaries)
            useMask = useMask | ...
                inpolygon(maskXY(:,1),maskXY(:,2),boundaries(b).polyA(:,1),boundaries(b).polyA(:,2)) | ...
                inpolygon(maskXY(:,1),maskXY(:,2),boundaries(b).polyB(:,1),boundaries(b).polyB(:,2));
        end
        plotDirectionField(a,useMask,max(1,round(P.publicationDirectionStride/2)));

        bcols = hsv(max(numel(boundaries),1));
        for b = 1:numel(boundaries)
            pA = boundaries(b).polyA;
            pB = boundaries(b).polyB;
            col = bcols(b,:);

            plot(a,[pA(:,1);pA(1,1)],[pA(:,2);pA(1,2)], ...
                '-','Color',col,'LineWidth',2.2);
            plot(a,[pB(:,1);pB(1,1)],[pB(:,2);pB(1,2)], ...
                '--','Color',col,'LineWidth',2.2);

            ca = polygonLabelPoint(pA);
            cb = polygonLabelPoint(pB);
            cm = 0.5*(ca+cb);

            br = boundaryStats(b);
            lab = sprintf('B%d\n|\\Delta\\theta_{GB}| = %.2f^\\circ \\pm %.2f^\\circ', ...
                b,br.dThetaLocalAbsDeg,br.dThetaLocalUncDeg);
            text(a,cm(1),cm(2),lab, ...
                'Interpreter','tex','FontWeight','bold','FontSize',9, ...
                'HorizontalAlignment','center','BackgroundColor','white','Margin',2);
        end

        title(a,'Boundary-local CsCl orientation measurements','FontName',P.figureFont);
        savePublicationFigure(f,[prefix '_CsCl_boundary_local_measured']);
    end

    function makeBulkVsLocalFigure(boundaryStats)
        nB = numel(boundaryStats);
        if nB == 0, return; end

        x = 1:nB;
        bulk = nan(1,nB);
        local = nan(1,nB);
        bulkErr = nan(1,nB);
        localErr = nan(1,nB);
        labels = strings(1,nB);

        for b = 1:nB
            bulk(b) = boundaryStats(b).dThetaBulkAbsDeg;
            local(b) = boundaryStats(b).dThetaLocalAbsDeg;
            bulkErr(b) = boundaryStats(b).dThetaBulkUncDeg;
            localErr(b) = boundaryStats(b).dThetaLocalUncDeg;
            labels(b) = string(boundaries(b).name);
        end

        f = figure('Color','white','Position',[120 120 1100 620]);
        a = axes(f);
        hold(a,'on');

        errorbar(a,x-0.08,bulk,bulkErr,'o-','LineWidth',1.5, ...
            'MarkerSize',7,'DisplayName','whole-grain rotation');
        errorbar(a,x+0.08,local,localErr,'s-','LineWidth',1.5, ...
            'MarkerSize',7,'DisplayName','boundary-local rotation');

        yl = [min([bulk local],[],'omitnan') max([bulk local],[],'omitnan')];
        if all(isfinite(yl)) && diff(yl)>0
            pad = max(1,0.12*diff(yl));
            ylim(a,[max(0,yl(1)-pad) min(90,yl(2)+pad)]);
        else
            ylim(a,[0 90]);
        end

        for r = 1:numel(P.referenceRotationsDeg)
            yline(a,P.referenceRotationsDeg(r),'--',P.referenceRotationLabels{r}, ...
                'HandleVisibility','off','LabelVerticalAlignment','bottom');
        end

        xlim(a,[0.5 nB+0.5]);
        a.XTick = x;
        a.XTickLabel = labels;
        a.XTickLabelRotation = 35;
        ylabel(a,'Rotation (deg)');
        xlabel(a,'Selected grain boundary');
        legend(a,'Location','best');
        box(a,'off');
        set(a,'FontName',P.figureFont);
        title(a,'Whole-grain versus boundary-local CsCl rotation');

        savePublicationFigure(f,[prefix '_CsCl_bulk_vs_boundary_rotation']);
    end

    function makeSpreadFigure(grainStats,boundaryStats)
        nG = numel(grainStats);
        xG = 1:nG;
        spatial = nan(1,nG);
        maskSD = nan(1,nG);
        for g = 1:nG
            spatial(g) = grainStats(g).thetaSpatialSDDeg;
            maskSD(g) = grainStats(g).thetaMaskSDDeg;
        end

        f = figure('Color','white','Position',[150 130 1050 600]);
        a = axes(f);
        hold(a,'on');
        plot(a,xG,maskSD,'o-','LineWidth',1.3,'DisplayName','mask-level axial SD');
        plot(a,xG,spatial,'s-','LineWidth',1.6,'DisplayName','spatial block-mean SD');
        a.XTick = xG;
        a.XTickLabel = grainNames;
        xlabel(a,'Large grain');
        ylabel(a,'Orientation spread (deg)');
        legend(a,'Location','best');
        box(a,'off');
        set(a,'FontName',P.figureFont);
        title(a,'Intragrain orientation heterogeneity');

        savePublicationFigure(f,[prefix '_CsCl_grain_orientation_spread']);

        if isempty(boundaryStats), return; end

        % Extra CSV-ready visualization of local side spreads.
        f2 = figure('Color','white','Position',[170 150 1050 600]);
        a2 = axes(f2);
        hold(a2,'on');
        nB = numel(boundaryStats);
        xa = 1:nB;
        sA = nan(1,nB);
        sB = nan(1,nB);
        for b = 1:nB
            sA(b) = boundaryStats(b).localA.thetaSpatialSDDeg;
            sB(b) = boundaryStats(b).localB.thetaSpatialSDDeg;
        end
        plot(a2,xa,sA,'o-','LineWidth',1.5,'DisplayName','local side A');
        plot(a2,xa,sB,'s-','LineWidth',1.5,'DisplayName','local side B');
        a2.XTick = xa;
        a2.XTickLabel = {boundaries.name};
        a2.XTickLabelRotation = 35;
        xlabel(a2,'Selected grain boundary');
        ylabel(a2,'Boundary-side spatial SD (deg)');
        legend(a2,'Location','best');
        box(a2,'off');
        set(a2,'FontName',P.figureFont);
        title(a2,'Local orientation heterogeneity next to boundaries');

        savePublicationFigure(f2,[prefix '_CsCl_boundary_side_orientation_spread']);
    end

    function savePublicationFigure(f,stem)
        set(findall(f,'-property','FontName'),'FontName',P.figureFont);
        if P.saveFIG
            savefig(f,[stem '.fig']);
        end
        if P.savePDF
            exportgraphics(f,[stem '.pdf'],'ContentType','vector');
        end
        exportgraphics(f,[stem '.png'],'Resolution',P.savePNGdpi);
    end

%% =========================== DIRECTION FIELD ==============================

    function plotDirectionField(a,useMask,stride)
        ids = find(useMask);
        ids = ids(1:max(1,stride):end);
        if isempty(ids), return; end

        th = maskTheta(ids);
        xy = maskXY(ids,:);

        if isempty(hullBCC)
            L = 8;
        else
            L = 0.5 * P.directionLengthScale * min(double(hullBCC(:)));
        end

        x1 = xy(:,1)-L*cos(th);
        x2 = xy(:,1)+L*cos(th);
        y1 = xy(:,2)-L*sin(th);
        y2 = xy(:,2)+L*sin(th);

        nb = P.nDirectionColorBins;
        h = mod(th,pi)/pi;
        bin = min(nb,max(1,1+floor(h*(nb-1))));
        cmap = hsv(nb);

        for q = 1:nb
            iq = find(bin==q);
            if isempty(iq), continue; end

            X = nan(3*numel(iq),1);
            Y = nan(3*numel(iq),1);
            X(1:3:end) = x1(iq);
            X(2:3:end) = x2(iq);
            Y(1:3:end) = y1(iq);
            Y(2:3:end) = y2(iq);

            plot(a,X,Y,'-','Color',cmap(q,:), ...
                'LineWidth',P.directionLineWidth);
        end
    end

end

%% =========================== FILE-LEVEL HELPERS ===========================

function [imageP,maskXY,maskTheta,hullBCC,maskEnergy,maskParticleIDs] = ...
    loadBCCVariables(S)

if isfield(S,'imageP')
    imageP = S.imageP;
elseif isfield(S,'imageOri')
    imageP = S.imageOri;
else
    error('Could not find imageP or imageOri in MAT file.');
end

if isfield(S,'coorOfHullsBCC')
    C = double(S.coorOfHullsBCC);
elseif isfield(S,'coorOfMasksBCC')
    C = double(S.coorOfMasksBCC);
elseif isfield(S,'coorOfMasksRect')
    C = double(S.coorOfMasksRect);
elseif isfield(S,'coorOfHullsRect')
    C = double(S.coorOfHullsRect);
else
    error(['Could not find retained CsCl/BCC mask coordinates. Expected ' ...
        'coorOfHullsBCC, coorOfMasksBCC, or a Rect equivalent.']);
end

if size(C,2) < 3
    error('The retained mask coordinate array must have columns [x y theta].');
end

maskXY = C(:,1:2);
maskTheta = C(:,3);

if isfield(S,'hullBCC')
    hullBCC = double(S.hullBCC(:)).';
elseif isfield(S,'hullRect')
    hullBCC = double(S.hullRect(:)).';
else
    hullBCC = [];
end

if isfield(S,'eOfHullsBCC')
    maskEnergy = double(S.eOfHullsBCC(:));
elseif isfield(S,'eOfMasksBCC')
    maskEnergy = double(S.eOfMasksBCC(:));
elseif isfield(S,'eOfMasksRect')
    maskEnergy = double(S.eOfMasksRect(:));
elseif isfield(S,'eOfHullsRect')
    maskEnergy = double(S.eOfHullsRect(:));
else
    maskEnergy = nan(size(maskTheta));
end

if isfield(S,'indPerCentBCC')
    maskParticleIDs = S.indPerCentBCC;
elseif isfield(S,'indPerCentRect')
    maskParticleIDs = S.indPerCentRect;
else
    maskParticleIDs = [];
end

end

function out = prepareTEMForDisplay(img,percentiles,gammaVal)
img = double(img);

v = img(isfinite(img));
if isempty(v)
    out = zeros(size(img));
    return;
end

lo = simplePercentile(v,percentiles(1));
hi = simplePercentile(v,percentiles(2));
if ~isfinite(lo) || ~isfinite(hi) || hi <= lo
    lo = min(v);
    hi = max(v);
end

out = (img-lo)/(hi-lo+eps);
out = min(max(out,0),1);

if nargin >= 3 && isfinite(gammaVal) && gammaVal > 0 && gammaVal ~= 1
    out = out.^gammaVal;
end
end

function q = simplePercentile(v,p)
v = sort(v(:));
n = numel(v);
if n == 0
    q = NaN;
    return;
end
p = min(max(double(p),0),100);
x = 1 + (n-1)*p/100;
i1 = floor(x);
i2 = ceil(x);
if i1 == i2
    q = v(i1);
else
    t = x-i1;
    q = (1-t)*v(i1) + t*v(i2);
end
end
