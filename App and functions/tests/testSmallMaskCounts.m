function tests = testSmallMaskCounts
% Regression tests for the N-by-3 mask-count indexing correction.
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
    folder = fileparts(fileparts(mfilename('fullpath')));
    oldPath = path;
    addpath(folder);
    testCase.addTeardown(@() path(oldPath));
end

function testExportedAppSmallCounts(testCase)
    verifySelection(testCase,LCOI_CrystalAnalysis_exported());
end

function testAppDesignerSmallCounts(testCase)
    verifySelection(testCase,LCOI_CrystalAnalysis());
end

function verifySelection(testCase,app)
    testCase.addTeardown(@() delete(app));
    setHulls(app);
    props = {'coorOfMasksHexa','coorOfMasksRect','coorOfMasksTri'};
    selectors = {@() app.keepUniqueMinHexa(), ...
                 @() app.keepUniqueMinRect(), ...
                 @() app.keepUniqueMinTri()};
    cases = {zeros(0,3), [10,10,0.2], ...
             [10,10,0.2;10.1,10,0.3], ...
             [10,10,0.2;30,30,0.3], ...
             [10,10,0.2;10.1,10,0.3;30,30,0.4]};
    expected = {zeros(0,1), 1, [1;0], [1;1], [1;0;1]};
    for k = 1:numel(props)
        for j = 1:numel(cases)
            app.(props{k}) = cases{j};
            actual = selectors{k}();
            testCase.verifyEqual(actual(:),expected{j}(:), ...
                sprintf('%s: %d candidate masks',props{k},size(cases{j},1)));
        end
    end
end

function testExportedAppSmallBoundaryPlots(testCase)
    verifyBoundaries(testCase,LCOI_CrystalAnalysis_exported());
end

function testAppDesignerSmallBoundaryPlots(testCase)
    verifyBoundaries(testCase,LCOI_CrystalAnalysis());
end

function verifyBoundaries(testCase,app)
    testCase.addTeardown(@() delete(app));
    setHulls(app);
    app.imageP = zeros(100,100,'uint8');
    app.centers = [];
    app.ParticlesedgesCheckBox.Value = false;
    app.ParticlescentersCheckBox_2.Value = false;
    app.HexagonalorientationsCheckBox.Value = false;
    app.RectangularorientationsCheckBox.Value = false;
    app.TriangularorientationsCheckBox.Value = false;
    app.HexagonalboundaryCheckBox.Value = true;
    app.RectangularboundaryCheckBox.Value = true;
    app.TriangularboundaryCheckBox.Value = true;
    masks = [30,30,0.2;60,60,0.3];
    button = app.UpdatelayerssButton;
    callback = button.ButtonPushedFcn;
    for n = 1:2
        app.coorOfMasksHexa = masks(1:n,:);
        app.coorOfMasksRect = masks(1:n,:);
        app.coorOfMasksTri = masks(1:n,:);
        % Exercise the actual callback, which previously exceeded row bounds.
        callback(button,[]);
        testCase.verifyGreaterThanOrEqual(numel(app.UIAxes_3.Children),3*n);
    end
end

function setHulls(app)
    app.hullHexa = [6,12,3];
    app.hullRect = [6,4];
    app.hullTri = 6;
end
