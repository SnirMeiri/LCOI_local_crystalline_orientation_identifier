function tests = testHexaFitCorrection
tests = functiontests(localfunctions);
end

function setupOnce(testCase)
    folder = fileparts(fileparts(mfilename('fullpath')));
    oldPath = path;
    addpath(folder);
    testCase.addTeardown(@() path(oldPath));
    % The experimentally tested app keeps the two expressions inline.
    % Extract only the small arithmetic blocks from its exported class so
    % both implementations can be tested without changing production code.
    source = fileread(fullfile(folder,'LCOI_CrystalAnalysis_exported.m'));
    blocks = regexp(source,'beta\s*=\s*atan\(b/a\);[\s\S]*?ang\s*=\s*atan2\(num,den\);','match');
    testCase.assertEqual(numel(blocks),2, ...
        'Expected one corrected orientation block in each fitting method.');
    testCase.TestData.orientationBlocks = blocks;
end

function testExactRotations(testCase)
    % Includes both the 2-fold and regular 6-fold masks, and all quadrants.
    shapes = [26.843096,32.071063,19.719065; 12,12*sqrt(3),6; 8,20,3];
    rotations = [-179,-145,-90,-30,0,17,38,90,138,179]*pi/180;
    for k = 1:size(shapes,1)
        hu = shapes(k,:);
        for theta = rotations
            p = associatedVertices(hu,[115,-42],theta);
            for j = 1:numel(testCase.TestData.orientationBlocks)
                actual = evalOrientation(testCase.TestData.orientationBlocks{j},p,hu);
                testCase.verifyEqual(wrap2Pi(actual-theta),0,'AbsTol',1e-12);
            end
        end
    end
end

function testNoisyAgainstProcrustes(testCase)
    % Use an independent SVD solution of the centered, labelled problem.
    oldRng = rng;
    testCase.addTeardown(@() rng(oldRng));
    rng(17,'twister');
    hu = [26.843096,32.071063,19.719065];
    X = associatedVertices(hu,[0,0],0);
    for i = 1:100
        theta = -pi+2*pi*rand;
        p = associatedVertices(hu,[200,-100],theta)+1.5*randn(6,2);
        Y = p-mean(p,1);
        [U,~,V] = svd(X.'*Y);
        R = V*diag([1,det(V*U.')])*U.';
        expected = atan2(R(2,1),R(1,1));
        for j = 1:numel(testCase.TestData.orientationBlocks)
            actual = evalOrientation(testCase.TestData.orientationBlocks{j},p,hu);
            testCase.verifyEqual(wrap2Pi(actual-expected),0,'AbsTol',1e-12);
            Ractual = [cos(actual),-sin(actual);sin(actual),cos(actual)];
            residual = sum((Y-X*Ractual.').^2,'all');
            reference = sum((Y-X*R.').^2,'all');
            testCase.verifyEqual(residual,reference,'AbsTol',1e-9);
        end
    end
end

function ang = evalOrientation(block,p,hu)
    % Evaluate the repository's own arithmetic, not a second implementation.
    a = hu(1);
    b = hu(2);
    c = hu(3);
    eval(block);
end

function testExportedAppRefinement(testCase)
    verifyAppRefinement(testCase,LCOI_CrystalAnalysis_exported());
end

function testAppDesignerRefinement(testCase)
    verifyAppRefinement(testCase,LCOI_CrystalAnalysis());
end

function verifyAppRefinement(testCase,app)
    testCase.addTeardown(@() delete(app));
    % Set up retained associations, without image data. The actual button
    % callback refines the shape; its subsequent image fit returns early.
    app.imageP = [];
    app.ParallelcomputationSwitch.Value = 'Off';
    hu = [12,19,5];
    p1 = associatedVertices(hu,[20,20],0);
    p2 = associatedVertices(hu,[100,100],pi/2);
    % Single mask, then orthogonal masks, then different tip distances.
    verifyRefinedShape(testCase,app,hu,p1,1:6,hu);
    verifyRefinedShape(testCase,app,hu,[p1;p2],[1:6;7:12],hu);
    p1 = associatedVertices([12,19,3],[20,20],0.31);
    p2 = associatedVertices([12,24,7],[100,100],-1.27);
    verifyRefinedShape(testCase,app,hu,[p1;p2],[1:6;7:12],[12,21.5,5]);
end

function verifyRefinedShape(testCase,app,initial,centers,indices,expected)
    app.hullHexa = initial;
    app.centers = centers;
    app.indPerCentHexa = indices;
    button = app.OptimizemaskhexagonButton;
    callback = button.ButtonPushedFcn;
    callback(button,[]);
    testCase.verifyEqual(app.hullHexa,expected,'AbsTol',1e-10);
end

function testExportedAppPerturbedMask(testCase)
    verifyAppOrientation(testCase,LCOI_CrystalAnalysis_exported());
end

function testAppDesignerPerturbedMask(testCase)
    verifyAppOrientation(testCase,LCOI_CrystalAnalysis());
end

function verifyAppOrientation(testCase,app)
    testCase.addTeardown(@() delete(app));
    hu = [12,19,5];
    theta = deg2rad(38);
    app.hullHexa = hu;
    app.imageP = zeros(128,128,'uint8');
    % Small deterministic non-rigid offsets keep the initial guesses viable.
    offsets = [0.09,-0.12; -0.06,0.04; 0.11,0.03; -0.04,-0.08; 0.05,0.07; -0.02,0.01];
    app.centers = associatedVertices(hu,[55,61],theta) + offsets;
    app.radii = ones(6,1);
    app.SymmetryhexagonSwitch.Value = '2';
    app.MultiplicativehexagonalEditField.Value = 6;
    app.FractionhexagonalEditField.Value = 1.4;
    previousFigure = findall(groot,'Type','figure','Number',50);
    app.identifyHexa();
    if isempty(previousFigure)
        colorWheel = findall(groot,'Type','figure','Number',50);
        if ~isempty(colorWheel)
            testCase.addTeardown(@() delete(colorWheel));
        end
    end
    testCase.assertEqual(size(app.coorOfMasksHexa,1),1);
    % Compute an independent optimum using actual retained associations.
    X = associatedVertices(hu,[0,0],0);
    p = app.centers(app.indPerCentHexa(1,:),:);
    Y = p-mean(p,1);
    [U,~,V] = svd(X.'*Y);
    R = V*diag([1,det(V*U.')])*U.';
    expected = atan2(R(2,1),R(1,1));
    err = mod(app.coorOfMasksHexa(1,3)-expected+pi/2,pi)-pi/2;
    testCase.verifyEqual(err,0,'AbsTol',1e-10);
    testCase.verifyEqual(app.coorOfMasksHexa(1,1:2),mean(p,1),'AbsTol',1e-10);
end

function p = associatedVertices(hu,center,theta)
    % Use the existing geometry generator, but convert its left-tip-first
    % ordering to the right-tip-first order used for fitting associations.
    p0 = convertToHexaExternal(hu,center,theta);
    p = p0([4,3,2,1,6,5],:);
end

function delta = wrap2Pi(delta)
    delta = mod(delta+pi,2*pi)-pi;
end
