function tests = testCenterOptimizationSerial
% Exercise the actual optional particle-center optimization callback.
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
    folder = fileparts(fileparts(mfilename('fullpath')));
    oldPath = path;
    addpath(folder);
    testCase.addTeardown(@() path(oldPath));
end

function testExportedAppSerialCenters(testCase)
    requireOptimizationToolbox(testCase);
    verifySerialCenters(testCase,LCOI_CrystalAnalysis_exported());
end

function testAppDesignerSerialCenters(testCase)
    requireOptimizationToolbox(testCase);
    verifySerialCenters(testCase,LCOI_CrystalAnalysis());
end

function requireOptimizationToolbox(testCase)
    testCase.assumeTrue(exist('fmincon','file')~=0 && ...
        license('test','Optimization_Toolbox'), ...
        'Optimization Toolbox is required for this optional-feature test.');
end

function verifySerialCenters(testCase,app)
    testCase.addTeardown(@() delete(app));
    app.ParallelcomputationSwitch.Value = 'Off';
    app.Switch_4.Value = 'Bright';
    % Two isolated bright particles far from each other and image boundaries.
    [X,Y] = meshgrid(1:100,1:100);
    I = 220*exp(-((X-34).^2+(Y-36).^2)/(2*4^2)) ...
        + 190*exp(-((X-69).^2+(Y-67).^2)/(2*4^2));
    app.imageP = uint8(round(I));
    app.segmentationMask = false(size(app.imageP));
    initial = [34.65,35.55;68.6,67.7];
    app.centers = initial;
    app.radii = [8;8];
    app.particlesMetric = zeros(2,1);

    % Invoke the actual registered callback, forcing the numeric-array branch.
    button = app.CentersoptimizationButton;
    callback = button.ButtonPushedFcn;
    callback(button,[]);

    testCase.assertSize(app.centers,[2,2]);
    testCase.verifyTrue(all(isfinite(app.centers(:))));
    testCase.verifyEqual(app.radii,[8;8]);
    testCase.verifySize(app.particlesMetric,[2,1]);
    testCase.verifyTrue(all(isfinite(app.particlesMetric)));
    testCase.verifyTrue(all(app.particlesMetric>0));
    % The implementation sorts by score; match the isolated particles by x.
    final = sortrows(app.centers,1);
    % Existing coordinate convention subtracts a half pixel after optimizing.
    bound = mean(app.radii)/8 + 0.5;
    testCase.verifyLessThanOrEqual(max(abs(final-initial),[],'all'), ...
        bound+1e-5);
end
