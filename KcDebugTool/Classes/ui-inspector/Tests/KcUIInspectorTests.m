#import <XCTest/XCTest.h>
#import "KcUIInspector.h"

@interface KcExpandedHitButton : UIButton
@end
@implementation KcExpandedHitButton
- (BOOL)pointInside:(CGPoint)point withEvent:(UIEvent *)event {
    return CGRectContainsPoint(CGRectInset(self.bounds, -20, -20), point);
}
@end

@interface KcUIInspectorTests : XCTestCase
@property (nonatomic, strong) UIView *root;
@property (nonatomic, strong) UIWindow *testWindow;
@property (nonatomic, strong) KcUIInspector *inspector;
@end

@implementation KcUIInspectorTests
- (void)setUp {
    [super setUp];
    self.root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 640)];
    self.inspector = [KcUIInspector new];
}
- (void)tearDown {
    self.testWindow.hidden = YES; self.testWindow = nil;
    [self.inspector stopMonitoring]; self.inspector = nil; self.root = nil;
    [super tearDown];
}
- (NSArray<KcUIIssue *> *)issues:(NSString *)rule {
    return [[self.inspector scanView:self.root].issues filteredArrayUsingPredicate:
            [NSPredicate predicateWithBlock:^BOOL(KcUIIssue *issue, NSDictionary *bindings) {
        return [issue.rule isEqualToString:rule];
    }]];
}
- (UILabel *)label {
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectMake(10, 10, 80, 20)];
    label.text = @"动态文本";
    [self.root addSubview:label];
    return label;
}
- (void)testFrameLabelHasWidthBound {
    [self label];
    XCTAssertEqual([self issues:@"label-max-width"].count, 0U);
}
- (void)testMissingWidthAndAncestorBounds {
    UILabel *label = [self label];
    label.translatesAutoresizingMaskIntoConstraints = NO;
    XCTAssertEqual([self issues:@"label-max-width"].count, 1U);
    [NSLayoutConstraint activateConstraints:@[
        [label.leadingAnchor constraintGreaterThanOrEqualToAnchor:self.root.safeAreaLayoutGuide.leadingAnchor constant:10],
        [label.trailingAnchor constraintLessThanOrEqualToAnchor:self.root.safeAreaLayoutGuide.trailingAnchor constant:-10],
        [label.topAnchor constraintEqualToAnchor:self.root.topAnchor constant:10]
    ]];
    XCTAssertEqual([self issues:@"label-max-width"].count, 0U);
}
- (void)testLowerWidthBoundDoesNotLimitExpansion {
    UILabel *label = [self label]; label.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *lower = [label.widthAnchor constraintGreaterThanOrEqualToConstant:10];
    lower.active = YES;
    XCTAssertEqual([self issues:@"label-max-width"].count, 1U, @"constraints: %@", label.constraints);
    lower.active = NO;
    [label.widthAnchor constraintLessThanOrEqualToConstant:200].active = YES;
    XCTAssertEqual([self issues:@"label-max-width"].count, 0U);
}
- (void)testInactiveWidthConstraintIsIgnored {
    UILabel *label = [self label]; label.translatesAutoresizingMaskIntoConstraints = NO;
    NSLayoutConstraint *limit = [label.widthAnchor constraintLessThanOrEqualToConstant:200];
    XCTAssertFalse(limit.active);
    XCTAssertEqual([self issues:@"label-max-width"].count, 1U);
}
- (void)testWidthBoundWithLabelAsSecondItem {
    UILabel *label = [self label]; label.translatesAutoresizingMaskIntoConstraints = NO;
    [self.root.widthAnchor constraintGreaterThanOrEqualToAnchor:label.widthAnchor].active = YES;
    XCTAssertEqual([self issues:@"label-max-width"].count, 0U);
}
- (void)testConflictingRequiredConstraints {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero]; view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.root addSubview:view];
    [NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:100], [view.widthAnchor constraintEqualToConstant:200]]];
    XCTAssertEqual([self issues:@"constraint-conflict"].count, 1U);
    XCTAssertGreaterThan([self issues:@"required-dimension-mismatch"].count, 0U);
}
- (void)testOptionalConstraintIsNotRequiredConflict {
    UIView *view = [[UIView alloc] initWithFrame:CGRectZero]; view.translatesAutoresizingMaskIntoConstraints = NO;
    [self.root addSubview:view];
    NSLayoutConstraint *optional = [view.widthAnchor constraintEqualToConstant:200]; optional.priority = 750;
    [NSLayoutConstraint activateConstraints:@[[view.widthAnchor constraintEqualToConstant:100], optional]];
    XCTAssertEqual([self issues:@"constraint-conflict"].count, 0U);
    XCTAssertEqual([self issues:@"required-dimension-mismatch"].count, 0U);
}
- (void)testZeroSizeAndHiddenAncestor {
    UIView *parent = [[UIView alloc] initWithFrame:self.root.bounds]; [self.root addSubview:parent];
    UILabel *label = [[UILabel alloc] initWithFrame:CGRectZero]; [parent addSubview:label];
    XCTAssertEqual([self issues:@"abnormal-size"].count, 1U);
    parent.hidden = YES;
    XCTAssertEqual([self issues:@"abnormal-size"].count, 0U);
}
- (void)testScrolledContentDoesNotCountAsOverflow {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.root.bounds];
    scroll.contentSize = CGSizeMake(320, 2000); [self.root addSubview:scroll];
    UIView *child = [[UIView alloc] initWithFrame:CGRectMake(0, 1500, 100, 100)]; [scroll addSubview:child];
    XCTAssertEqual([self issues:@"outside-parent"].count, 0U);
}
- (void)testOverflowUsesParentBoundsOrigin {
    self.root.bounds = CGRectMake(100, 200, 320, 640);
    UIView *child = [[UIView alloc] initWithFrame:CGRectMake(110, 210, 100, 100)]; [self.root addSubview:child];
    XCTAssertEqual([self issues:@"outside-parent"].count, 0U);
    child.frame = CGRectMake(90, 210, 100, 100);
    XCTAssertEqual([self issues:@"outside-parent"].count, 1U);
}
- (void)testOpaqueCoverAndTransparentCover {
    UILabel *label = [self label];
    UIView *cover = [[UIView alloc] initWithFrame:label.frame]; cover.backgroundColor = UIColor.blackColor;
    cover.userInteractionEnabled = NO; [self.root addSubview:cover];
    XCTAssertEqual([self issues:@"occluded"].count, 1U);
    cover.alpha = 0.5;
    XCTAssertEqual([self issues:@"occluded"].count, 0U);
    cover.alpha = 1; cover.frame = CGRectMake(10, 10, 40, 20);
    XCTAssertEqual([self issues:@"occluded"].count, 0U);
}
- (void)testZPositionTakesPrecedenceOverSubviewOrder {
    UILabel *label = [self label]; label.layer.zPosition = 10;
    UIView *cover = [[UIView alloc] initWithFrame:label.frame]; cover.backgroundColor = UIColor.blackColor;
    [self.root addSubview:cover];
    XCTAssertEqual([self issues:@"occluded"].count, 0U);
}
- (void)testAncestorSiblingCanCoverTarget {
    UIView *parent = [[UIView alloc] initWithFrame:self.root.bounds]; [self.root addSubview:parent];
    UILabel *label = [self label]; [parent addSubview:label];
    UIView *cover = [[UIView alloc] initWithFrame:self.root.bounds]; cover.backgroundColor = UIColor.blackColor;
    [self.root addSubview:cover];
    NSArray *issues = [self issues:@"occluded"];
    XCTAssertTrue([[issues valueForKey:@"view"] containsObject:label]);
}
- (void)testShadowRiskAndShadowPath {
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(10, 10, 100, 100)]; [self.root addSubview:view];
    view.layer.shadowOpacity = 0.5;
    XCTAssertEqual([self issues:@"offscreen-rendering-risk"].count, 1U);
    view.layer.shadowPath = [UIBezierPath bezierPathWithRect:view.bounds].CGPath;
    XCTAssertEqual([self issues:@"offscreen-rendering-risk"].count, 0U);
}
- (void)testDepthThresholdAndIgnoreSubtree {
    self.inspector.configuration.maximumDepth = 1;
    UIView *parent = [[UIView alloc] initWithFrame:self.root.bounds]; [self.root addSubview:parent];
    [parent addSubview:[[UIView alloc] initWithFrame:parent.bounds]];
    XCTAssertEqual([self issues:@"hierarchy-complexity"].count, 1U);
    self.inspector.configuration.shouldIgnoreView = ^BOOL(UIView *v) { return v == parent; };
    XCTAssertEqual([self.inspector scanView:self.root].scannedViewCount, 1U);
}
- (void)testReportContainsPathAndSerializableSnapshotWithoutRetainingView {
    __weak UILabel *weakLabel;
    KcUIInspectionReport *report;
    @autoreleasepool {
        UILabel *label = [self label]; label.frame = CGRectZero;
        label.accessibilityIdentifier = @"title"; weakLabel = label;
        report = [self.inspector scanView:self.root];
        XCTAssertTrue([report.textReport containsString:@"UILabel[0]{title}"]);
        XCTAssertTrue([NSJSONSerialization isValidJSONObject:report.dictionaryRepresentation]);
        [label removeFromSuperview];
    }
    XCTAssertNil(weakLabel);
    XCTAssertNil(report.issues.firstObject.view);
    XCTAssertGreaterThan(report.textReport.length, 0U);
}
- (void)testBackgroundCallFailsBeforeAccessingUIKit {
    XCTestExpectation *done = [self expectationWithDescription:@"main-thread contract"];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_DEFAULT, 0), ^{
        XCTAssertThrowsSpecificNamed([self.inspector scanView:self.root], NSException, NSInternalInconsistencyException);
        [done fulfill];
    });
    [self waitForExpectationsWithTimeout:5 handler:nil];
}
- (void)testMonitoringStopsAndDoesNotRetainRoot {
    __weak UIView *weakRoot;
    @autoreleasepool {
        UIView *root = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]; weakRoot = root;
        [self.inspector startMonitoringView:root interval:0.1 handler:^(KcUIInspectionReport *report) {}];
    }
    XCTAssertNil(weakRoot);
    [self.inspector stopMonitoring];
    XCTAssertThrows([self.inspector startMonitoringView:self.root interval:0 handler:^(KcUIInspectionReport *report) {}]);
}
- (void)testMonitoringProducesReport {
    XCTestExpectation *done = [self expectationWithDescription:@"timer report"];
    __weak KcUIInspector *weakInspector = self.inspector;
    [self.inspector startMonitoringView:self.root interval:0.1 handler:^(KcUIInspectionReport *report) {
        XCTAssertEqual(report.scannedViewCount, 1U);
        [weakInspector stopMonitoring]; [done fulfill];
    }];
    [self waitForExpectationsWithTimeout:5 handler:nil];
}
- (UIWindow *)attachWindow {
    self.testWindow = [[UIWindow alloc] initWithFrame:self.root.bounds];
    [self.testWindow addSubview:self.root]; self.testWindow.hidden = NO;
    return self.testWindow;
}
- (UIButton *)button:(CGRect)frame {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeCustom]; button.frame = frame;
    [button setTitle:@"提交" forState:UIControlStateNormal];
    [self.root addSubview:button]; return button;
}
- (void)testTextClippingAndIntentionalTruncation {
    UILabel *label = [self label]; label.text = @"A very long title that does not fit";
    XCTAssertEqual([self issues:@"text-clipped"].count, 1U);
    self.inspector.configuration.allowsTextTruncation = ^BOOL(UILabel *v) { return v == label; };
    XCTAssertEqual([self issues:@"text-clipped"].count, 0U);
}
- (void)testMultilineClippingAndAdequateHeight {
    UILabel *label = [self label]; label.numberOfLines = 0;
    label.text = @"one two three four five six seven eight nine ten";
    XCTAssertEqual([self issues:@"text-clipped"].count, 1U);
    label.frame = CGRectMake(10, 10, 80, 400);
    XCTAssertEqual([self issues:@"text-clipped"].count, 0U);
    label.numberOfLines = 2;
    XCTAssertEqual([self issues:@"text-clipped"].count, 1U);
}
- (void)testAttributedTextAndFontShrinking {
    UILabel *label = [self label];
    label.attributedText = [[NSAttributedString alloc] initWithString:@"Long attributed title that cannot fit"
        attributes:@{NSFontAttributeName: [UIFont systemFontOfSize:30]}];
    XCTAssertEqual([self issues:@"text-clipped"].count, 1U);
    label.attributedText = nil; label.text = @"abc";
    label.frame = CGRectMake(10, 10, 20, 30);
    label.adjustsFontSizeToFitWidth = YES; label.minimumScaleFactor = 0.1;
    XCTAssertEqual([self issues:@"text-clipped"].count, 0U);
}
- (void)testStackLabelIsMeasuredAndNoLongerBlanketSkipped {
    UIStackView *stack = [[UIStackView alloc] initWithFrame:CGRectMake(0, 0, 100, 30)];
    UILabel *label = [self label]; label.text = @"A long title that cannot fit into this stack";
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [stack addArrangedSubview:label]; [self.root addSubview:stack];
    XCTAssertGreaterThan([self issues:@"text-clipped"].count, 0U);
}
- (void)testTransparentOverlayBlocksInteraction {
    [self attachWindow];
    UIButton *button = [self button:CGRectMake(20, 20, 100, 60)];
    UIView *cover = [[UIView alloc] initWithFrame:button.frame]; [self.root addSubview:cover];
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 1U);
    cover.userInteractionEnabled = NO;
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 0U);
    self.root.userInteractionEnabled = NO;
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 1U);
}
- (void)testDisabledControlsAndDetachedViewsAreNotInteractionErrors {
    UIButton *button = [self button:CGRectMake(20, 20, 100, 60)];
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 0U);
    [self attachWindow]; button.enabled = NO;
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 0U);
}
- (void)testTouchSizeAndExtendedPointInside {
    [self attachWindow];
    UIButton *button = [self button:CGRectMake(30, 30, 20, 20)];
    XCTAssertEqual([self issues:@"small-touch-target"].count, 1U);
    [button removeFromSuperview];
    KcExpandedHitButton *expanded = [[KcExpandedHitButton alloc] initWithFrame:CGRectMake(30, 30, 20, 20)];
    [self.root addSubview:expanded];
    XCTAssertEqual([self issues:@"small-touch-target"].count, 0U);
}
- (void)testAncestorClippingAndScrollViewportExemption {
    UIView *outer = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]; outer.clipsToBounds = YES;
    UIView *inner = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 300, 300)];
    [self.root addSubview:outer]; [outer addSubview:inner];
    UILabel *label = [self label]; [inner addSubview:label]; label.frame = CGRectMake(150, 20, 80, 30);
    NSArray *issues = [self issues:@"ancestor-clipped"];
    XCTAssertTrue([[issues valueForKey:@"view"] containsObject:label]);
    [outer removeFromSuperview];
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.root.bounds]; scroll.contentSize = CGSizeMake(320, 2000);
    [self.root addSubview:scroll]; [scroll addSubview:label]; label.frame = CGRectMake(10, 1500, 80, 30);
    XCTAssertEqual([self issues:@"ancestor-clipped"].count, 0U);
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 0U);
}
- (void)testScrollReachabilityIncludesInsetsAndDisabledScrolling {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
    scroll.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    scroll.contentSize = CGSizeMake(200, 400); [self.root addSubview:scroll];
    UIView *child = [[UIView alloc] initWithFrame:CGRectMake(0, 400, 100, 40)]; [scroll addSubview:child];
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 1U);
    scroll.contentInset = UIEdgeInsetsMake(0, 0, 50, 0);
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 0U);
    scroll.scrollEnabled = NO;
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 1U);
}
- (void)testExplicitScrollDirection {
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)];
    scroll.contentSize = CGSizeMake(500, 500); [self.root addSubview:scroll];
    UIView *child = [[UIView alloc] initWithFrame:CGRectMake(300, 0, 50, 50)]; [scroll addSubview:child];
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 0U);
    self.inspector.configuration.scrollAxesForView = ^KcUIScrollAxes(UIScrollView *v) { return KcUIScrollAxesVertical; };
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 1U);
}
- (void)testSafeAreaAndIntentionalEdgeContent {
    self.testWindow = [[UIWindow alloc] initWithFrame:self.root.bounds];
    UIViewController *controller = [UIViewController new]; controller.view = self.root;
    self.testWindow.rootViewController = controller; self.testWindow.hidden = NO;
    controller.additionalSafeAreaInsets = UIEdgeInsetsMake(60, 0, 0, 0);
    [self.root layoutIfNeeded]; [self label];
    XCTAssertEqual([self issues:@"safe-area-intrusion"].count, 1U);
    self.inspector.configuration.requiresSafeArea = ^BOOL(UIView *v) { return NO; };
    XCTAssertEqual([self issues:@"safe-area-intrusion"].count, 0U);
}
- (void)testKeyboardIntersectionAndHide {
    UIWindow *window = [self attachWindow];
    UIButton *button = [self button:CGRectMake(20, 500, 100, 60)];
    self.inspector.configuration.isKeyboardTarget = ^BOOL(UIView *v) { return v == button; };
    CGRect keyboard = [window convertRect:CGRectMake(0, 480, 320, 160) toCoordinateSpace:window.screen.coordinateSpace];
    [self.inspector updateKeyboardFrame:keyboard];
    XCTAssertEqual([self issues:@"keyboard-overlap"].count, 1U);
    [self.inspector updateKeyboardFrame:CGRectNull];
    XCTAssertEqual([self issues:@"keyboard-overlap"].count, 0U);
    keyboard = [window convertRect:CGRectMake(200, 480, 100, 160) toCoordinateSpace:window.screen.coordinateSpace];
    [[NSNotificationCenter defaultCenter] postNotificationName:UIKeyboardDidChangeFrameNotification object:nil
        userInfo:@{UIKeyboardFrameEndUserInfoKey: [NSValue valueWithCGRect:keyboard]}];
    XCTAssertEqual([self issues:@"keyboard-overlap"].count, 0U); // floating keyboard does not intersect
}
- (void)testAutoresizingMixAndFrameContainerWithConstrainedChildren {
    UILabel *label = [self label];
    [label.widthAnchor constraintEqualToConstant:80].active = YES;
    XCTAssertEqual([self issues:@"autoresizing-constraint-mix"].count, 1U);
    label.translatesAutoresizingMaskIntoConstraints = NO;
    [label.leadingAnchor constraintEqualToAnchor:self.root.leadingAnchor].active = YES;
    XCTAssertEqual([self issues:@"autoresizing-constraint-mix"].count, 0U);
}
- (UIImage *)testImage {
    UIGraphicsBeginImageContextWithOptions(CGSizeMake(10, 10), NO, 1);
    [UIColor.redColor setFill]; UIRectFill(CGRectMake(0, 0, 10, 10));
    UIImage *image = UIGraphicsGetImageFromCurrentImageContext(); UIGraphicsEndImageContext();
    return image;
}
- (void)testImageDistortionUpscalingAndResizableExemption {
    UIImageView *view = [[UIImageView alloc] initWithImage:[self testImage]];
    view.frame = CGRectMake(0, 0, 200, 100); [self.root addSubview:view];
    XCTAssertEqual([self issues:@"image-distorted"].count, 1U);
    XCTAssertEqual([self issues:@"image-upscaled"].count, 1U);
    view.contentMode = UIViewContentModeScaleAspectFit;
    XCTAssertEqual([self issues:@"image-distorted"].count, 0U);
    view.image = [[self testImage] resizableImageWithCapInsets:UIEdgeInsetsMake(2, 2, 2, 2)];
    XCTAssertEqual([self issues:@"image-upscaled"].count, 0U);
}
- (void)testAccessibilityLabelAndAncestorGrouping {
    UIButton *button = [self button:CGRectMake(20, 20, 100, 60)];
    [button setTitle:nil forState:UIControlStateNormal]; button.isAccessibilityElement = YES;
    XCTAssertEqual([self issues:@"accessibility-missing-label"].count, 1U);
    button.accessibilityLabel = @"提交";
    XCTAssertEqual([self issues:@"accessibility-missing-label"].count, 0U);
    self.root.isAccessibilityElement = YES;
    XCTAssertEqual([self issues:@"accessibility-unreachable"].count, 1U);
    self.root.isAccessibilityElement = NO; self.root.accessibilityElementsHidden = YES;
    XCTAssertEqual([self issues:@"accessibility-unreachable"].count, 1U);
}
- (void)testLayoutInstabilityContentResetAndExpectedChanges {
    self.inspector.configuration.instabilityMinimumInterval = 0;
    UILabel *label = [self label];
    [self.inspector scanView:self.root];
    for (NSUInteger i = 0; i < 3; i++) {
        label.frame = CGRectOffset(label.frame, 3, 0);
        KcUIInspectionReport *report = [self.inspector scanView:self.root];
        NSArray *rules = [report.issues valueForKey:@"rule"];
        XCTAssertEqual([rules containsObject:@"layout-unstable"], i == 2);
    }
    label.text = @"new data"; label.frame = CGRectOffset(label.frame, 3, 0);
    XCTAssertEqual([self issues:@"layout-unstable"].count, 0U);
    self.inspector.configuration.expectsLayoutChanges = ^BOOL(UIView *v) { return YES; };
    for (NSUInteger i = 0; i < 4; i++) { label.frame = CGRectOffset(label.frame, 3, 0); XCTAssertEqual([self issues:@"layout-unstable"].count, 0U); }
    [self.inspector resetLayoutHistory];
}
- (void)testMultipleCoversAndUnionDoesNotDoubleCount {
    UIView *target = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]; [self.root addSubview:target];
    UIView *a = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 50, 100)]; a.backgroundColor = UIColor.blackColor;
    UIView *b = [[UIView alloc] initWithFrame:a.frame]; b.backgroundColor = UIColor.blackColor;
    [self.root addSubview:a]; [self.root addSubview:b];
    KcUIIssue *partial = [[self issues:@"partially-occluded"] filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(KcUIIssue *i, NSDictionary *bindings) { return i.view == target; }]].firstObject;
    XCTAssertEqualWithAccuracy([partial.details[@"coveredFraction"] doubleValue], 0.5, 0.001);
    b.frame = CGRectMake(50, 0, 50, 100);
    XCTAssertTrue([[[self issues:@"occluded"] valueForKey:@"view"] containsObject:target]);
}
- (void)testRuleFilteringAndConfigurationCopy {
    KcUIInspectorConfiguration *config = [KcUIInspectorConfiguration new];
    config.minimumTouchDimension = 48;
    config.shouldReportIssue = ^BOOL(KcUIIssue *issue) { return ![issue.rule isEqualToString:@"text-clipped"]; };
    self.inspector = [[KcUIInspector alloc] initWithConfiguration:config]; config.minimumTouchDimension = 60;
    XCTAssertEqual(self.inspector.configuration.minimumTouchDimension, 48);
    UILabel *label = [self label]; label.text = @"A very long text that is truncated";
    XCTAssertEqual([self issues:@"text-clipped"].count, 0U);
    self.inspector.configuration.checksTextClipping = NO;
    self.inspector.configuration.shouldReportIssue = nil;
    XCTAssertEqual([self issues:@"text-clipped"].count, 0U);
    XCTAssertTrue([NSJSONSerialization isValidJSONObject:[self.inspector scanView:self.root].dictionaryRepresentation]);
}

- (void)testAnimatedLayoutAndStableFramesResetHistory {
    self.inspector.configuration.instabilityMinimumInterval = 0;
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 30, 30)]; [self.root addSubview:view];
    [self.inspector scanView:self.root];
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:@"opacity"];
    animation.fromValue = @1; animation.toValue = @0.5; animation.duration = 10;
    [view.layer addAnimation:animation forKey:@"expected"];
    for (NSUInteger i = 0; i < 4; i++) { view.frame = CGRectOffset(view.frame, 3, 0); XCTAssertEqual([self issues:@"layout-unstable"].count, 0U); }
    [view.layer removeAllAnimations];
    [self.inspector scanView:self.root];
    view.frame = CGRectOffset(view.frame, 3, 0); [self.inspector scanView:self.root];
    [self.inspector scanView:self.root]; // stable frame resets consecutive changes
    view.frame = CGRectOffset(view.frame, 3, 0);
    XCTAssertEqual([self issues:@"layout-unstable"].count, 0U);
}
- (void)testGestureInteractionIntentAndOverride {
    [self attachWindow];
    UIView *view = [[UIView alloc] initWithFrame:CGRectMake(20, 20, 80, 80)]; [self.root addSubview:view];
    [view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:nil action:nil]];
    view.userInteractionEnabled = NO;
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 1U);
    self.inspector.configuration.expectsInteraction = ^BOOL(UIView *v) { return NO; };
    XCTAssertEqual([self issues:@"interaction-unreachable"].count, 0U);
}
- (void)testKeyboardOverlapReportsPossibleScrollReveal {
    UIWindow *window = [self attachWindow];
    UIScrollView *scroll = [[UIScrollView alloc] initWithFrame:self.root.bounds]; scroll.contentSize = CGSizeMake(320, 1200);
    [self.root addSubview:scroll];
    UIButton *button = [self button:CGRectMake(20, 500, 100, 60)]; [scroll addSubview:button];
    self.inspector.configuration.isKeyboardTarget = ^BOOL(UIView *v) { return v == button; };
    [self.inspector updateKeyboardFrame:[window convertRect:CGRectMake(0, 480, 320, 160) toCoordinateSpace:window.screen.coordinateSpace]];
    KcUIIssue *issue = [self issues:@"keyboard-overlap"].firstObject;
    XCTAssertNotNil(issue); XCTAssertTrue([issue.details[@"mayScrollToReveal"] boolValue]);
    [[NSNotificationCenter defaultCenter] postNotificationName:UIKeyboardDidHideNotification object:nil];
    XCTAssertEqual([self issues:@"keyboard-overlap"].count, 0U);
}
- (void)testNestedScrollContentAndHorizontalReachability {
    UIScrollView *outer = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 200)]; outer.contentSize = CGSizeMake(200, 600);
    UIScrollView *inner = [[UIScrollView alloc] initWithFrame:CGRectMake(0, 0, 200, 100)]; inner.contentSize = CGSizeMake(600, 100);
    [self.root addSubview:outer]; [outer addSubview:inner];
    UIView *content = [[UIView alloc] initWithFrame:CGRectMake(500, 0, 50, 50)]; [inner addSubview:content];
    // Child is reachable inside its own horizontal scroll and should not be compared
    // directly to the outer scroll's unscrolled content coordinates.
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 0U);
    content.frame = CGRectMake(610, 0, 50, 50);
    XCTAssertEqual([self issues:@"scroll-content-unreachable"].count, 1U);
}
- (void)testOpacityAndMasksAreNotTreatedAsOpaqueCovers {
    UIView *target = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 100, 100)]; [self.root addSubview:target];
    UIView *cover = [[UIView alloc] initWithFrame:target.frame]; cover.backgroundColor = UIColor.blackColor;
    [self.root addSubview:cover]; cover.layer.opacity = 0.5;
    XCTAssertEqual([self issues:@"occluded"].count, 0U);
    cover.layer.opacity = 1; cover.layer.mask = [CALayer layer];
    XCTAssertEqual([self issues:@"occluded"].count, 0U);
}
- (void)testNewThresholdValidationAndWeakHistory {
    self.inspector.configuration.partialOcclusionThreshold = 0;
    XCTAssertThrows([self.inspector scanView:self.root]);
    self.inspector.configuration.partialOcclusionThreshold = 0.2;
    self.inspector.configuration.instabilityChangeCount = 1;
    XCTAssertThrows([self.inspector scanView:self.root]);
    self.inspector.configuration.instabilityChangeCount = 3;
    XCTAssertThrows([self.inspector updateKeyboardFrame:CGRectMake(NAN, 0, 10, 10)]);
    __weak UIView *weakView;
    @autoreleasepool {
        UIView *view = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 10, 10)]; weakView = view;
        [self.root addSubview:view]; [self.inspector scanView:self.root]; [view removeFromSuperview];
    }
    XCTAssertNil(weakView);
}

@end
