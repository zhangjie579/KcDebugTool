#import "KcUIInspector.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>

@interface KcUIIssue ()
@property (nonatomic, readwrite, copy) NSString *rule;
@property (nonatomic, readwrite) KcUIIssueSeverity severity;
@property (nonatomic, readwrite, copy) NSString *viewPath;
@property (nonatomic, readwrite, copy) NSString *message;
@property (nonatomic, readwrite, copy) NSString *suggestion;
@property (nonatomic, readwrite, copy) NSDictionary *details;
@property (nonatomic, readwrite, weak) UIView *view;
@end
@implementation KcUIIssue
@end

@interface KcUIInspectionReport ()
@property (nonatomic, readwrite, copy) NSArray<KcUIIssue *> *issues;
@property (nonatomic, readwrite) NSUInteger scannedViewCount;
@property (nonatomic, readwrite) NSTimeInterval duration;
@end
@implementation KcUIInspectionReport
- (NSDictionary *)dictionaryRepresentation {
    NSMutableArray *items = [NSMutableArray array];
    for (KcUIIssue *issue in self.issues) {
        [items addObject:@{@"rule": issue.rule, @"severity": @(issue.severity),
                           @"path": issue.viewPath, @"message": issue.message,
                           @"suggestion": issue.suggestion, @"details": issue.details}];
    }
    return @{@"scannedViewCount": @(self.scannedViewCount), @"duration": @(self.duration), @"issues": items};
}
- (NSString *)textReport {
    NSMutableString *text = [NSMutableString stringWithFormat:@"UI 检查：%lu 个视图，%lu 个问题，%.3fs\n",
                             (unsigned long)self.scannedViewCount, (unsigned long)self.issues.count, self.duration];
    for (KcUIIssue *issue in self.issues) {
        [text appendFormat:@"[%@][%@] %@\n%@\n建议：%@\n", @[@"提示", @"警告", @"错误"][issue.severity],
         issue.rule, issue.viewPath, issue.message, issue.suggestion];
    }
    return text;
}
@end

@implementation KcUIInspectorConfiguration
- (instancetype)init {
    if ((self = [super init])) {
        _geometryTolerance = 1; _maximumDimension = 10000;
        _maximumDepth = 20; _maximumSubviews = 100; _reportsZeroSize = YES;
        _checksTextClipping = _checksInteraction = _checksAncestorClipping = YES;
        _checksScrollReachability = _checksSafeArea = _checksKeyboard = YES;
        _checksAutoresizingMask = _checksImages = _checksTouchSize = YES;
        _checksLayoutInstability = _checksAccessibility = YES;
        _minimumTouchDimension = 44; _imageUpscaleThreshold = 1.5; _partialOcclusionThreshold = 0.2;
        _instabilityMinimumInterval = 0.1; _instabilityMaximumInterval = 3; _instabilityChangeCount = 3;
    }
    return self;
}
- (id)copyWithZone:(NSZone *)zone {
    KcUIInspectorConfiguration *copy = [[[self class] allocWithZone:zone] init];
    copy.geometryTolerance = self.geometryTolerance; copy.maximumDimension = self.maximumDimension;
    copy.maximumDepth = self.maximumDepth; copy.maximumSubviews = self.maximumSubviews;
    copy.reportsZeroSize = self.reportsZeroSize; copy.shouldIgnoreView = self.shouldIgnoreView;
    copy.checksTextClipping = self.checksTextClipping;
    copy.checksInteraction = self.checksInteraction;
    copy.checksAncestorClipping = self.checksAncestorClipping;
    copy.checksScrollReachability = self.checksScrollReachability;
    copy.checksSafeArea = self.checksSafeArea;
    copy.checksKeyboard = self.checksKeyboard;
    copy.checksAutoresizingMask = self.checksAutoresizingMask;
    copy.checksImages = self.checksImages;
    copy.checksTouchSize = self.checksTouchSize;
    copy.checksLayoutInstability = self.checksLayoutInstability;
    copy.checksAccessibility = self.checksAccessibility;
    copy.minimumTouchDimension = self.minimumTouchDimension;
    copy.imageUpscaleThreshold = self.imageUpscaleThreshold;
    copy.partialOcclusionThreshold = self.partialOcclusionThreshold;
    copy.instabilityMinimumInterval = self.instabilityMinimumInterval;
    copy.instabilityMaximumInterval = self.instabilityMaximumInterval;
    copy.instabilityChangeCount = self.instabilityChangeCount;
    copy.allowsTextTruncation = self.allowsTextTruncation;
    copy.expectsInteraction = self.expectsInteraction;
    copy.requiresSafeArea = self.requiresSafeArea;
    copy.scrollAxesForView = self.scrollAxesForView;
    copy.isKeyboardTarget = self.isKeyboardTarget;
    copy.expectsLayoutChanges = self.expectsLayoutChanges;
    copy.shouldReportIssue = self.shouldReportIssue;
    return copy;
}
@end

static void KCRequireMainThread(void) {
    if (![NSThread isMainThread]) {
        [NSException raise:NSInternalInconsistencyException format:@"KcUIInspector 必须在主线程调用"];
    }
}
static BOOL KCFiniteRect(CGRect r) {
    return isfinite(r.origin.x) && isfinite(r.origin.y) && isfinite(r.size.width) && isfinite(r.size.height);
}
static UIView *KCItemView(id item) {
    if ([item isKindOfClass:UIView.class]) return item;
    if ([item isKindOfClass:UILayoutGuide.class]) return ((UILayoutGuide *)item).owningView;
    return nil;
}
static BOOL KCDimension(NSLayoutAttribute a) {
    return a == NSLayoutAttributeWidth || a == NSLayoutAttributeHeight;
}
// UIKit 把 hugging 与 compression resistance 合并表示成一个 equality；
// 它的 priority 不能解释为开发者设置的宽度上界。不调用任何私有 selector。
static BOOL KCIntrinsicConstraint(NSLayoutConstraint *constraint) {
    return [NSStringFromClass(constraint.class) isEqualToString:@"NSContentSizeLayoutConstraint"];
}
static NSString *KCComponent(UIView *view, NSUInteger index) {
    NSString *identifier = view.accessibilityIdentifier;
    return [NSString stringWithFormat:@"%@[%lu]%@", NSStringFromClass(view.class), (unsigned long)index,
            identifier.length ? [NSString stringWithFormat:@"{%@}", identifier] : @""];
}

@interface KcUIInspector ()
@property (nonatomic, strong, readwrite) KcUIInspectorConfiguration *configuration;
@property (nonatomic, strong) NSTimer *timer;
@property (nonatomic, strong) NSMapTable<UIView *, NSDictionary *> *layoutHistory;
@property (nonatomic, weak) UIView *historyRoot;
@property (nonatomic) CGRect keyboardFrame;
@property (nonatomic, copy) NSArray *keyboardObservers;
@end

@implementation KcUIInspector
- (instancetype)init { return [self initWithConfiguration:[KcUIInspectorConfiguration new]]; }
- (instancetype)initWithConfiguration:(KcUIInspectorConfiguration *)configuration {
    if ((self = [super init])) {
        _configuration = [configuration copy];
        _layoutHistory = [NSMapTable weakToStrongObjectsMapTable];
        _keyboardFrame = CGRectNull;
        __weak typeof(self) weakSelf = self;
        id changed = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidChangeFrameNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            NSValue *value = note.userInfo[UIKeyboardFrameEndUserInfoKey];
            if (value) [weakSelf updateKeyboardFrame:value.CGRectValue];
        }];
        id hidden = [[NSNotificationCenter defaultCenter] addObserverForName:UIKeyboardDidHideNotification
            object:nil queue:NSOperationQueue.mainQueue usingBlock:^(NSNotification *note) {
            (void)note;
            [weakSelf updateKeyboardFrame:CGRectNull];
        }];
        _keyboardObservers = @[changed, hidden];
    }
    return self;
}
- (void)dealloc {
    [_timer invalidate];
    for (id observer in _keyboardObservers) [[NSNotificationCenter defaultCenter] removeObserver:observer];
}
- (void)resetLayoutHistory { KCRequireMainThread(); [self.layoutHistory removeAllObjects]; }
- (void)updateKeyboardFrame:(CGRect)screenFrame {
    KCRequireMainThread();
    if (!CGRectIsNull(screenFrame) && !KCFiniteRect(screenFrame))
        [NSException raise:NSInvalidArgumentException format:@"键盘矩形必须有限或为 CGRectNull"];
    self.keyboardFrame = screenFrame;
}
- (void)stopMonitoring { KCRequireMainThread(); [self.timer invalidate]; self.timer = nil; }
- (void)startMonitoringView:(UIView *)rootView interval:(NSTimeInterval)interval handler:(void (^)(KcUIInspectionReport *))handler {
    KCRequireMainThread();
    if (!isfinite(interval) || interval < 0.1 || !handler || !rootView) {
        [NSException raise:NSInvalidArgumentException format:@"需要 rootView、handler 和至少 0.1 秒的有限 interval"];
    }
    [self stopMonitoring];
    __weak typeof(self) weakSelf = self;
    __weak UIView *weakRoot = rootView;
    self.timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(NSTimer *timer) {
        KcUIInspector *inspector = weakSelf;
        UIView *root = weakRoot;
        if (!inspector || !root) { [timer invalidate]; return; }
        handler([inspector scanView:root]);
    }];
    [[NSRunLoop mainRunLoop] addTimer:self.timer forMode:NSRunLoopCommonModes];
}
- (void)addRule:(NSString *)rule severity:(KcUIIssueSeverity)severity view:(UIView *)view path:(NSString *)path
       message:(NSString *)message suggestion:(NSString *)suggestion details:(NSDictionary *)details to:(NSMutableArray *)issues {
    KcUIIssue *issue = [KcUIIssue new];
    issue.rule = rule; issue.severity = severity; issue.view = view; issue.viewPath = path;
    issue.message = message; issue.suggestion = suggestion;
    NSMutableDictionary *snapshot = [@{@"frame": NSStringFromCGRect(view.frame), @"bounds": NSStringFromCGRect(view.bounds)} mutableCopy];
    snapshot[@"contentMode"] = @(view.contentMode);
    if ([view isKindOfClass:UIImageView.class]) {
        UIImageView *imageView = (UIImageView *)view;
        snapshot[@"imageSize"] = NSStringFromCGSize(imageView.image.size);
        snapshot[@"imageScale"] = @(imageView.image.scale);
        snapshot[@"isAnimating"] = @(imageView.isAnimating);
    }
    [snapshot addEntriesFromDictionary:details ?: @{}]; issue.details = snapshot;
    if (!self.configuration.shouldReportIssue || self.configuration.shouldReportIssue(issue)) [issues addObject:issue];
}

// 仅收集有效安装约束；父级约束也可能约束当前控件。
- (NSArray<NSLayoutConstraint *> *)constraintsForView:(UIView *)view {
    NSMutableArray *result = [NSMutableArray array];
    for (UIView *owner = view; owner; owner = owner.superview) {
        for (NSLayoutConstraint *c in owner.constraints) {
            if (c.active && (c.firstItem == view || c.secondItem == view)) [result addObject:c];
        }
    }
    return result;
}
- (BOOL)labelHasWidthBound:(UILabel *)label constraints:(NSArray<NSLayoutConstraint *> *)constraints {
    // 手工 frame 本身就是宽度限制；此规则关注 Auto Layout 的文本扩张风险。
    if (label.translatesAutoresizingMaskIntoConstraints) return YES;
    BOOL left = NO, right = NO;
    for (NSLayoutConstraint *c in constraints) {
        if (KCIntrinsicConstraint(c) || [c.identifier hasPrefix:@"_UITemporaryLayout"]) continue;
        if (c.priority < UILayoutPriorityDefaultHigh || c.multiplier <= 0 || c.firstItem == c.secondItem) continue;
        BOOL first = c.firstItem == label;
        NSLayoutAttribute a = first ? c.firstAttribute : c.secondAttribute;
        NSLayoutRelation relation = first ? c.relation : -c.relation;
        if (a == NSLayoutAttributeWidth && relation != NSLayoutRelationGreaterThanOrEqual) {
            if (!c.secondItem || KCDimension(first ? c.secondAttribute : c.firstAttribute)) return YES;
        }
        UIView *other = KCItemView(first ? c.secondItem : c.firstItem);
        if (!other || other == label || ![label isDescendantOfView:other] || fabs(c.multiplier - 1) > 0.0001) continue;
        if ((a == NSLayoutAttributeLeft || a == NSLayoutAttributeLeading) && relation != NSLayoutRelationLessThanOrEqual) left = YES;
        if ((a == NSLayoutAttributeRight || a == NSLayoutAttributeTrailing) && relation != NSLayoutRelationGreaterThanOrEqual) right = YES;
    }
    return left && right;
}

- (void)checkConstraints:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    CGFloat tolerance = self.configuration.geometryTolerance;
    NSArray *constraints = [self constraintsForView:view];
    if (view.hasAmbiguousLayout && !view.translatesAutoresizingMaskIntoConstraints) {
        [self addRule:@"ambiguous-layout" severity:KcUIIssueSeverityWarning view:view path:path message:@"布局存在多个可行解。"
           suggestion:@"补全水平和垂直位置、尺寸约束，检查内容抗压缩与 hugging 优先级。" details:nil to:issues];
    }
    if ([view isKindOfClass:UILabel.class] && ![self labelHasWidthBound:(UILabel *)view constraints:constraints]) {
        UILabel *label = (UILabel *)view;
        [self addRule:@"label-max-width" severity:KcUIIssueSeverityWarning view:view path:path message:@"未发现可靠的文本最大宽度限制（启发式）。"
           suggestion:@"设置 width <= 可用宽度，或提供 leading 与 trailing 边界；用长文本和 Dynamic Type 验证。"
              details:@{@"numberOfLines": @(label.numberOfLines), @"preferredMaxLayoutWidth": @(label.preferredMaxLayoutWidth),
                        @"lineBreakMode": @(label.lineBreakMode), @"textLength": @((label.attributedText.string ?: label.text).length)} to:issues];
    }
    // 每条约束只在安装视图报告一次。
    for (NSLayoutConstraint *c in view.constraints) {
        if (!c.active || KCIntrinsicConstraint(c)) continue;
        UIView *first = KCItemView(c.firstItem), *second = KCItemView(c.secondItem);
        BOOL invalid = !isfinite(c.constant) || !isfinite(c.multiplier) || !isfinite(c.priority) || c.priority <= 0 || c.priority > 1000 ||
            !first || ![first isDescendantOfView:view] ||
            (c.secondItem && (!second || ![second isDescendantOfView:view]));
        if (invalid) {
            [self addRule:@"invalid-constraint" severity:KcUIIssueSeverityError view:view path:path message:@"活动约束包含无效数值或不属于安装视图子树的 item。"
               suggestion:@"检查约束 item 的共同祖先、UILayoutGuide 的 owningView 和约束参数。" details:@{@"constraint": c.description} to:issues];
        }
        // 同一表达式上的 required 区间不相交：无需模拟 UIKit 求解器即可证明冲突。
        if (c.priority < UILayoutPriorityRequired) continue;
        for (NSLayoutConstraint *other in view.constraints) {
            if (other == c) break;
            if (!other.active || KCIntrinsicConstraint(other) || other.priority < UILayoutPriorityRequired ||
                c.firstItem != other.firstItem || c.secondItem != other.secondItem ||
                c.firstAttribute != other.firstAttribute || c.secondAttribute != other.secondAttribute || c.multiplier != other.multiplier) continue;
            double lower = -INFINITY, upper = INFINITY;
            for (NSLayoutConstraint *bound in @[c, other]) {
                if (bound.relation != NSLayoutRelationLessThanOrEqual) lower = fmax(lower, bound.constant);
                if (bound.relation != NSLayoutRelationGreaterThanOrEqual) upper = fmin(upper, bound.constant);
            }
            if (lower > upper + tolerance) {
                [self addRule:@"constraint-conflict" severity:KcUIIssueSeverityError view:view path:path message:@"同一约束表达式的 required 条件互相矛盾。"
                   suggestion:@"删除重复约束、修正常量或调整可选约束优先级。"
                      details:@{@"constraints": @[other.description, c.description]} to:issues];
            }
        }
        // 只验证宽高：位置、baseline、RTL 和 transform 不能简单用 frame 方程验证。
        if (!KCDimension(c.firstAttribute) || (c.secondItem && !KCDimension(c.secondAttribute)) || invalid) continue;
        CGSize firstSize = [c.firstItem isKindOfClass:UILayoutGuide.class] ? ((UILayoutGuide *)c.firstItem).layoutFrame.size : first.bounds.size;
        CGSize secondSize = [c.secondItem isKindOfClass:UILayoutGuide.class] ? ((UILayoutGuide *)c.secondItem).layoutFrame.size : second.bounds.size;
        double lhs = c.firstAttribute == NSLayoutAttributeWidth ? firstSize.width : firstSize.height;
        double rhs = c.constant + (c.secondItem ? c.multiplier * (c.secondAttribute == NSLayoutAttributeWidth ? secondSize.width : secondSize.height) : 0);
        if (!isfinite(lhs) || !isfinite(rhs)) continue;
        BOOL violated = c.relation == NSLayoutRelationEqual ? fabs(lhs - rhs) > tolerance :
            c.relation == NSLayoutRelationLessThanOrEqual ? lhs > rhs + tolerance : lhs < rhs - tolerance;
        if (violated) {
            [self addRule:@"required-dimension-mismatch" severity:KcUIIssueSeverityWarning view:view path:path
                 message:@"布局后的尺寸不满足 required 约束，可能被求解器打破或布局尚未稳定。"
              suggestion:@"结合 UIViewAlertForUnsatisfiableConstraints 符号断点定位完整冲突链，并在动画结束后复查。"
                 details:@{@"constraint": c.description, @"actual": @(lhs), @"expected": @(rhs)} to:issues];
        }
    }
}

- (KcUIInspectionReport *)scanView:(UIView *)rootView {
    KCRequireMainThread();
    if (!rootView) [NSException raise:NSInvalidArgumentException format:@"rootView 不能为空"];
    KcUIInspectorConfiguration *config = self.configuration;
    if (!isfinite(config.geometryTolerance) || config.geometryTolerance < 0 || !isfinite(config.maximumDimension) || config.maximumDimension <= 0) {
        [NSException raise:NSInvalidArgumentException format:@"geometryTolerance 必须有限且非负，maximumDimension 必须有限且为正"];
    }
    if (!isfinite(config.minimumTouchDimension) || config.minimumTouchDimension <= 0 ||
        !isfinite(config.imageUpscaleThreshold) || config.imageUpscaleThreshold < 1 ||
        !isfinite(config.partialOcclusionThreshold) || config.partialOcclusionThreshold <= 0 || config.partialOcclusionThreshold > 1 ||
        !isfinite(config.instabilityMinimumInterval) || config.instabilityMinimumInterval < 0 ||
        !isfinite(config.instabilityMaximumInterval) || config.instabilityMaximumInterval <= config.instabilityMinimumInterval ||
        config.instabilityChangeCount < 2) {
        [NSException raise:NSInvalidArgumentException format:@"无效的触摸、图片、遮挡或连续快照阈值"];
    }
    if (self.historyRoot != rootView) { [self resetLayoutHistory]; self.historyRoot = rootView; }
    NSTimeInterval start = CACurrentMediaTime();
    [rootView layoutIfNeeded];
    NSMutableArray *issues = [NSMutableArray array];
    // 迭代遍历避免深层视图导致递归栈溢出；路径不依赖内存地址。
    NSMutableArray *pending = [NSMutableArray arrayWithObject:@{@"view": rootView, @"path": KCComponent(rootView, 0), @"depth": @0, @"hidden": @NO}];
    NSUInteger count = 0;
    while (pending.count) {
        NSDictionary *node = pending.lastObject; [pending removeLastObject];
        UIView *view = node[@"view"]; NSString *path = node[@"path"]; NSUInteger depth = [node[@"depth"] unsignedIntegerValue];
        if (config.shouldIgnoreView && config.shouldIgnoreView(view)) continue;
        count++;
        BOOL hidden = [node[@"hidden"] boolValue];
        for (UIView *ancestor = view; ancestor && !hidden; ancestor = ancestor.superview) {
            hidden = ancestor.hidden || ancestor.alpha <= 0.01 || ancestor.layer.opacity <= 0.01;
        }
        NSArray *children = [view.subviews copy];
        for (NSUInteger i = children.count; i > 0; i--) {
            UIView *child = children[i - 1];
            [pending addObject:@{@"view": child, @"path": [path stringByAppendingFormat:@"/%@", KCComponent(child, i - 1)],
                                 @"depth": @(depth + 1), @"hidden": @(hidden)}];
        }
        BOOL finite = KCFiniteRect(view.frame) && KCFiniteRect(view.bounds);
        BOOL abnormal = !finite || view.bounds.size.width < 0 || view.bounds.size.height < 0 ||
            view.bounds.size.width > config.maximumDimension || view.bounds.size.height > config.maximumDimension;
        BOOL zero = !hidden && config.reportsZeroSize && children.count == 0 &&
            ([view isKindOfClass:UILabel.class] || [view isKindOfClass:UIImageView.class] || [view isKindOfClass:UIControl.class]) && CGRectIsEmpty(view.bounds);
        if (abnormal || zero) {
            [self addRule:@"abnormal-size" severity:abnormal ? KcUIIssueSeverityError : KcUIIssueSeverityWarning view:view path:path
                 message:abnormal ? @"视图尺寸包含非有限值、负数或超过阈值。" : @"可见叶子控件的宽度或高度为零。"
              suggestion:@"检查尺寸计算、数据状态、固有内容尺寸与宽高约束；有意隐藏的控件可加入忽略规则。" details:nil to:issues];
        }
        [self checkConstraints:view path:path issues:issues];
        [self checkAdditionalRules:view path:path hidden:hidden issues:issues];
        if (!hidden && finite && !CGRectIsEmpty(view.bounds) && view.superview) {
            UIView *parent = view.superview;
            CGRect rect = [view convertRect:view.bounds toView:parent];
            // ScrollView 的视口外内容属于正常滚动布局，不按越界报告。
            if (![parent isKindOfClass:UIScrollView.class] && !CGRectContainsRect(CGRectInset(parent.bounds, -config.geometryTolerance, -config.geometryTolerance), rect)) {
                [self addRule:@"outside-parent" severity:KcUIIssueSeverityWarning view:view path:path message:@"视图内容超出父视图 bounds（可能是有意设计）。"
                   suggestion:@"检查边缘约束及坐标转换；若需要裁剪，确认 clipsToBounds；滚动内容请放入 UIScrollView。"
                      details:@{@"parentBounds": NSStringFromCGRect(parent.bounds), @"clipsToBounds": @(parent.clipsToBounds)} to:issues];
            }
            [self checkOcclusion:view path:path issues:issues];
        }
        if (depth == config.maximumDepth + 1 || children.count > config.maximumSubviews) {
            [self addRule:@"hierarchy-complexity" severity:KcUIIssueSeverityInfo view:view path:path message:@"层级深度或直接子视图数量超过配置阈值。"
               suggestion:@"检查无业务作用的包装层；列表优先使用复用容器。" details:@{@"depth": @(depth), @"subviews": @(children.count)} to:issues];
        }
        CALayer *layer = view.layer;
        if (!hidden && (layer.mask || (layer.shadowOpacity > 0 && !layer.shadowPath) || layer.shouldRasterize ||
                        (layer.cornerRadius > 0 && layer.masksToBounds && children.count > 0))) {
            [self addRule:@"offscreen-rendering-risk" severity:KcUIIssueSeverityInfo view:view path:path message:@"图层配置可能增加离屏渲染或栅格缓存开销。"
               suggestion:@"用 Instruments 验证；静态阴影设置 shadowPath，避免不必要的 mask；栅格化时核对 rasterizationScale。"
                  details:@{@"mask": @(layer.mask != nil), @"shadowWithoutPath": @(layer.shadowOpacity > 0 && !layer.shadowPath),
                            @"shouldRasterize": @(layer.shouldRasterize), @"cornerRadius": @(layer.cornerRadius)} to:issues];
        }
    }
    KcUIInspectionReport *report = [KcUIInspectionReport new];
    report.issues = issues; report.scannedViewCount = count; report.duration = CACurrentMediaTime() - start;
    return report;
}
// 有效可见矩形始终在目标自身坐标中；矩形变换仅作包围盒近似。
- (CGRect)visibleRectForView:(UIView *)view {
    CGRect visible = view.bounds;
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        if (parent.clipsToBounds || parent.layer.masksToBounds || [parent isKindOfClass:UIWindow.class]) {
            visible = CGRectIntersection(visible, [parent convertRect:parent.bounds toView:view]);
            if (CGRectIsEmpty(visible) || CGRectIsNull(visible)) return CGRectNull;
        }
    }
    return visible;
}
- (BOOL)expectsInteractionForView:(UIView *)view {
    if (self.configuration.expectsInteraction) return self.configuration.expectsInteraction(view);
    if ([view isKindOfClass:UIControl.class]) return ((UIControl *)view).enabled;
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) if (gesture.enabled) return YES;
    return NO;
}
- (BOOL)isScrollingOrAnimating:(UIView *)view {
    for (UIView *v = view; v; v = v.superview) {
        if (v.layer.animationKeys.count) return YES;
        if ([v isKindOfClass:UIImageView.class] && ((UIImageView *)v).isAnimating) return YES;
        if ([v isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)v;
            if (scroll.dragging || scroll.decelerating || scroll.tracking) return YES;
        }
    }
    return NO;
}
- (void)checkText:(UILabel *)label path:(NSString *)path issues:(NSMutableArray *)issues {
    if ((self.configuration.allowsTextTruncation && self.configuration.allowsTextTruncation(label)) ||
        !(label.attributedText.length || label.text.length) || CGRectIsEmpty(label.bounds)) return;
    // 测量副本，避免测量 API 或临时调整属性改变真实视图布局。
    UILabel *probe = [[UILabel alloc] initWithFrame:CGRectZero];
    probe.font = label.font; probe.numberOfLines = 0; probe.lineBreakMode = NSLineBreakByWordWrapping;
    probe.textAlignment = label.textAlignment;
    if (label.attributedText.length) probe.attributedText = label.attributedText;
    else probe.text = label.text;
    CGFloat width = label.bounds.size.width;
    CGSize needed = [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
    BOOL clipped = needed.height > label.bounds.size.height + self.configuration.geometryTolerance;
    // 单行使用无宽度限制的测量，防止“多行测量能装下”掩盖单行截断。
    if (label.numberOfLines == 1) {
        CGSize single = [probe sizeThatFits:CGSizeMake(CGFLOAT_MAX, CGFLOAT_MAX)];
        CGFloat scale = label.adjustsFontSizeToFitWidth ? fmax(0.01, fmin(1, label.minimumScaleFactor)) : 1;
        clipped = single.width * scale > width + self.configuration.geometryTolerance ||
                  single.height * scale > label.bounds.size.height + self.configuration.geometryTolerance;
    } else if (label.numberOfLines > 1) {
        probe.numberOfLines = label.numberOfLines;
        CGSize limited = [probe sizeThatFits:CGSizeMake(width, CGFLOAT_MAX)];
        clipped |= needed.height > limited.height + self.configuration.geometryTolerance;
    }
    if (clipped) [self addRule:@"text-clipped" severity:KcUIIssueSeverityWarning view:label path:path
        message:@"当前文本可能被宽高或最大行数截断。" suggestion:@"增加可用尺寸或行数；若省略为预期行为，用 allowsTextTruncation 显式允许。"
        details:@{@"requiredSize": NSStringFromCGSize(needed), @"numberOfLines": @(label.numberOfLines), @"textLength": @((label.attributedText.string ?: label.text).length)} to:issues];
}
- (void)checkInteraction:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    UIWindow *window = view.window;
    CGRect visible = [self visibleRectForView:view];
    if (!window || window.hidden || CGRectIsEmpty(visible)) return;
    CGFloat minSize = self.configuration.minimumTouchDimension;
    BOOL hitInside = NO, testedInside = NO;
    for (NSUInteger y = 0; y < 5; y++) for (NSUInteger x = 0; x < 5; x++) {
        CGPoint local = CGPointMake(CGRectGetMinX(view.bounds) + (x + 0.5) * view.bounds.size.width / 5,
                                   CGRectGetMinY(view.bounds) + (y + 0.5) * view.bounds.size.height / 5);
        if (!CGRectContainsPoint(visible, local)) continue;
        testedInside = YES;
        UIView *hit = [window hitTest:[view convertPoint:local toView:window] withEvent:nil];
        if (hit == view || [hit isDescendantOfView:view]) hitInside = YES;
    }
    if (self.configuration.checksInteraction && testedInside && !hitInside) {
        [self addRule:@"interaction-unreachable" severity:KcUIIssueSeverityWarning view:view path:path
            message:@"预期可交互的视图在可见区域采样点均无法命中。"
            suggestion:@"检查透明遮罩、祖先交互开关、控件 enabled 和 hitTest/pointInside 实现。"
            details:@{@"sampleGrid": @5} to:issues];
    }
    if (!self.configuration.checksTouchSize || !hitInside) return;
    CGRect sample = CGRectMake(CGRectGetMidX(view.bounds) - fmax(view.bounds.size.width, minSize) / 2,
                               CGRectGetMidY(view.bounds) - fmax(view.bounds.size.height, minSize) / 2,
                               fmax(view.bounds.size.width, minSize), fmax(view.bounds.size.height, minSize));
    CGFloat minX = CGFLOAT_MAX, minY = CGFLOAT_MAX, maxX = -CGFLOAT_MAX, maxY = -CGFLOAT_MAX;
    // 探测 bounds 以外的自定义命中扩展；不调用 sendActions 或发送真实触摸事件。
    for (NSUInteger y = 0; y < 9; y++) for (NSUInteger x = 0; x < 9; x++) {
        CGPoint p = CGPointMake(CGRectGetMinX(sample) + 0.01 + x * (sample.size.width - 0.02) / 8,
                                CGRectGetMinY(sample) + 0.01 + y * (sample.size.height - 0.02) / 8);
        UIView *hit = [window hitTest:[view convertPoint:p toView:window] withEvent:nil];
        if (hit == view || [hit isDescendantOfView:view]) {
            minX = fmin(minX, p.x); maxX = fmax(maxX, p.x); minY = fmin(minY, p.y); maxY = fmax(maxY, p.y);
        }
    }
    if (maxX < minX || maxY < minY) return;
    CGRect measured = [view convertRect:CGRectMake(minX, minY, maxX - minX, maxY - minY) toView:window];
    if (measured.size.width + self.configuration.geometryTolerance < minSize || measured.size.height + self.configuration.geometryTolerance < minSize) {
        [self addRule:@"small-touch-target" severity:KcUIIssueSeverityInfo view:view path:path message:@"采样得到的实际命中范围小于配置的触摸尺寸。"
            suggestion:@"扩大控件或有效 pointInside 区域，并检查相邻控件是否抢占点击。"
            details:@{@"sampledSize": NSStringFromCGSize(measured.size), @"minimumDimension": @(minSize), @"approximate": @YES} to:issues];
    }
}
- (void)checkScrollReachability:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    // 内容相对最近的滚动容器检查；嵌套滚动容器的视口本身在遍历时相对外层检查。
    // 不能直接把内层未滚动的内容坐标与外层 contentSize 比较。
    for (UIView *ancestor = view.superview; ancestor; ancestor = ancestor.superview) {
        if (![ancestor isKindOfClass:UIScrollView.class]) continue;
        UIScrollView *scroll = (UIScrollView *)ancestor;
        if ([NSStringFromClass(view.class) hasPrefix:@"_"]) continue;
        UIEdgeInsets inset = scroll.adjustedContentInset;
        CGFloat minX = -inset.left, minY = -inset.top;
        CGFloat maxX = fmax(minX, scroll.contentSize.width - scroll.bounds.size.width + inset.right);
        CGFloat maxY = fmax(minY, scroll.contentSize.height - scroll.bounds.size.height + inset.bottom);
        KcUIScrollAxes axes = self.configuration.scrollAxesForView ? self.configuration.scrollAxesForView(scroll) : KcUIScrollAxesAutomatic;
        if (!scroll.scrollEnabled || (axes != KcUIScrollAxesAutomatic && !(axes & KcUIScrollAxesHorizontal))) minX = maxX = scroll.bounds.origin.x;
        if (!scroll.scrollEnabled || (axes != KcUIScrollAxesAutomatic && !(axes & KcUIScrollAxesVertical))) minY = maxY = scroll.bounds.origin.y;
        CGRect reachable = CGRectMake(minX, minY, maxX - minX + scroll.bounds.size.width, maxY - minY + scroll.bounds.size.height);
        CGRect content = [view convertRect:view.bounds toView:scroll];
        if (!KCFiniteRect(reachable) || !KCFiniteRect(content)) continue;
        if (!CGRectContainsRect(CGRectInset(reachable, -self.configuration.geometryTolerance, -self.configuration.geometryTolerance), content)) {
            [self addRule:@"scroll-content-unreachable" severity:KcUIIssueSeverityWarning view:view path:path
                message:@"内容的一部分超出滚动视图的可到达范围。"
                suggestion:@"核对 contentSize、adjustedContentInset、contentLayoutGuide 的四边约束和 frameLayoutGuide 的宽高约束；有意悬浮内容可过滤。"
                details:@{@"reachableRect": NSStringFromCGRect(reachable), @"contentRect": NSStringFromCGRect(content),
                          @"scrollClass": NSStringFromClass(scroll.class), @"scrollEnabled": @(scroll.scrollEnabled)} to:issues];
            break;
        }
        break;
    }
}
- (void)checkSafeArea:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    if (!view.window) return;
    BOOL requires = self.configuration.requiresSafeArea ? self.configuration.requiresSafeArea(view) :
        ([view isKindOfClass:UILabel.class] || [self expectsInteractionForView:view]);
    if (!requires) return;
    UIView *owner = view.window;
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        if ([parent.nextResponder isKindOfClass:UIViewController.class]) { owner = parent; break; }
    }
    CGRect safe = [owner convertRect:owner.safeAreaLayoutGuide.layoutFrame toView:view];
    CGRect visible = [self visibleRectForView:view];
    if (CGRectIsEmpty(visible) || CGRectIsNull(visible)) return;
    if (!CGRectContainsRect(CGRectInset(safe, -self.configuration.geometryTolerance, -self.configuration.geometryTolerance), visible))
        [self addRule:@"safe-area-intrusion" severity:KcUIIssueSeverityWarning view:view path:path
            message:@"可见的文字或交互内容进入安全区域之外。"
            suggestion:@"使用页面 safeAreaLayoutGuide 布局；有意沉浸式内容通过 requiresSafeArea 排除。"
            details:@{@"safeRectInView": NSStringFromCGRect(safe)} to:issues];
}
- (void)checkKeyboard:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    if (!view.window || CGRectIsNull(self.keyboardFrame) || CGRectIsEmpty(self.keyboardFrame)) return;
    BOOL target = view.isFirstResponder || (self.configuration.isKeyboardTarget && self.configuration.isKeyboardTarget(view));
    if (!target) return;
    UIWindow *window = view.window;
    CGRect keyboard = [window convertRect:self.keyboardFrame fromCoordinateSpace:window.screen.coordinateSpace];
    CGRect localTarget = view.bounds;
    if ([view isKindOfClass:UITextView.class] && view.isFirstResponder) {
        UITextView *textView = (UITextView *)view;
        if (textView.selectedTextRange) {
            localTarget = [textView caretRectForPosition:textView.selectedTextRange.end];
            localTarget.size.width = fmax(1, localTarget.size.width);
        }
    }
    CGRect targetRect = [view convertRect:localTarget toView:window];
    CGRect overlap = CGRectIntersection(keyboard, targetRect);
    if (CGRectIsNull(overlap) || CGRectIsEmpty(overlap)) return;
    BOOL mayScroll = NO;
    for (UIView *v = view.superview; v; v = v.superview) if ([v isKindOfClass:UIScrollView.class]) {
        UIScrollView *scroll = (UIScrollView *)v;
        CGFloat available = CGRectGetMinY(keyboard) - CGRectGetMinY([scroll convertRect:scroll.bounds toView:window]);
        CGFloat remaining = fmax(0, scroll.contentSize.height - scroll.bounds.size.height + scroll.adjustedContentInset.bottom - scroll.contentOffset.y);
        if (scroll.scrollEnabled && available >= targetRect.size.height && remaining >= CGRectGetMaxY(targetRect) - CGRectGetMinY(keyboard)) mayScroll = YES;
    }
    [self addRule:@"keyboard-overlap" severity:KcUIIssueSeverityWarning view:view path:path
        message:mayScroll ? @"输入目标当前被键盘覆盖，但可能通过滚动避让。" : @"输入目标被键盘覆盖，未发现足够的向上滚动空间。"
        suggestion:@"调整键盘避让约束或滚动 inset，并将输入位置滚动到可见区域；检查浮动键盘的实际交集。"
        details:@{@"overlap": NSStringFromCGRect(overlap), @"mayScrollToReveal": @(mayScroll)} to:issues];
}
- (void)checkImage:(UIImageView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    UIImage *image = view.image;
    if (!image || !UIEdgeInsetsEqualToEdgeInsets(image.capInsets, UIEdgeInsetsZero) || image.images.count || !image.CGImage) return;
    if (@available(iOS 13.0, *)) { if (image.isSymbolImage) return; }
    CGSize source = image.size, target = view.bounds.size;
    if (source.width <= 0 || source.height <= 0 || target.width <= 0 || target.height <= 0) return;
    if (view.contentMode == UIViewContentModeScaleToFill && fabs(target.width / target.height - source.width / source.height) / (source.width / source.height) > 0.05) {
        [self addRule:@"image-distorted" severity:KcUIIssueSeverityWarning view:view path:path message:@"图片使用 ScaleToFill 且宽高比与显示区域明显不同。"
            suggestion:@"按设计使用 AspectFit/AspectFill，或修正图片容器比例；有意拉伸的资源可过滤。" details:nil to:issues];
    }
    CGFloat displayScale = view.window ? view.window.screen.scale : view.traitCollection.displayScale;
    if (displayScale <= 0) displayScale = 1;
    CGFloat outputWidth = target.width, outputHeight = target.height;
    if (view.contentMode == UIViewContentModeScaleAspectFit || view.contentMode == UIViewContentModeScaleAspectFill) {
        CGFloat scale = view.contentMode == UIViewContentModeScaleAspectFit ? fmin(target.width / source.width, target.height / source.height) : fmax(target.width / source.width, target.height / source.height);
        outputWidth = source.width * scale; outputHeight = source.height * scale;
    } else if (view.contentMode != UIViewContentModeScaleToFill && view.contentMode != UIViewContentModeRedraw) {
        outputWidth = source.width; outputHeight = source.height;
    }
    CGFloat pixelWidth = CGImageGetWidth(image.CGImage), pixelHeight = CGImageGetHeight(image.CGImage);
    if (image.imageOrientation == UIImageOrientationLeft || image.imageOrientation == UIImageOrientationRight ||
        image.imageOrientation == UIImageOrientationLeftMirrored || image.imageOrientation == UIImageOrientationRightMirrored) {
        CGFloat temp = pixelWidth; pixelWidth = pixelHeight; pixelHeight = temp;
    }
    CGFloat ratio = fmax(outputWidth * displayScale / pixelWidth, outputHeight * displayScale / pixelHeight);
    if (ratio > self.configuration.imageUpscaleThreshold) [self addRule:@"image-upscaled" severity:KcUIIssueSeverityInfo view:view path:path
        message:@"图片源像素不足以支持当前显示尺寸，可能模糊。"
        suggestion:@"提供适合当前显示 scale 的位图；矢量或允许放大的图片通过 shouldReportIssue 排除。"
        details:@{@"pixelUpscaleRatio": @(ratio)} to:issues];
}
- (void)checkAccessibility:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    if (![self expectsInteractionForView:view]) return;
    BOOL grouped = NO, inaccessible = view.accessibilityElementsHidden;
    for (UIView *parent = view.superview; parent; parent = parent.superview) {
        inaccessible |= parent.accessibilityElementsHidden;
        grouped |= parent.isAccessibilityElement;
        // 显式 accessibilityElements 是宿主自定义的访问顺序，不推断其正确性。
        if (parent.accessibilityElements != nil && ![parent.accessibilityElements containsObject:view]) grouped = YES;
    }
    if (inaccessible || grouped || !view.isAccessibilityElement) {
        [self addRule:@"accessibility-unreachable" severity:KcUIIssueSeverityInfo view:view path:path
            message:@"交互视图可能被无障碍容器合并、隐藏，或未作为独立元素暴露。"
            suggestion:@"确认父容器是否有意代理该交互；否则修正 accessibilityElementsHidden、isAccessibilityElement 或访问顺序。"
            details:@{@"hiddenByAccessibility": @(inaccessible), @"groupedByAncestor": @(grouped)} to:issues];
    } else if (!view.accessibilityLabel.length && !view.accessibilityAttributedLabel.length) {
        [self addRule:@"accessibility-missing-label" severity:KcUIIssueSeverityWarning view:view path:path
            message:@"交互无障碍元素缺少可读名称。"
            suggestion:@"为图标按钮等控件提供简短的 accessibilityLabel；避免用 accessibilityIdentifier 代替可读名称。" details:nil to:issues];
    }
}
- (void)checkInstability:(UIView *)view path:(NSString *)path hidden:(BOOL)hidden issues:(NSMutableArray *)issues {
    if (!self.configuration.checksLayoutInstability || hidden || [self isScrollingOrAnimating:view] ||
        (self.configuration.expectsLayoutChanges && self.configuration.expectsLayoutChanges(view))) {
        [self.layoutHistory removeObjectForKey:view]; return;
    }
    NSTimeInterval now = CACurrentMediaTime();
    NSDictionary *previous = [self.layoutHistory objectForKey:view];
    CGRect frame = view.frame, bounds = view.bounds;
    NSUInteger changes = 0;
    if (previous) {
        NSTimeInterval elapsed = now - [previous[@"time"] doubleValue];
        if (elapsed < self.configuration.instabilityMinimumInterval) return;
        CGRect oldFrame = [previous[@"frame"] CGRectValue], oldBounds = [previous[@"bounds"] CGRectValue];
        CGFloat delta = fmax(fmax(fabs(frame.origin.x - oldFrame.origin.x), fabs(frame.origin.y - oldFrame.origin.y)),
                            fmax(fabs(frame.size.width - oldFrame.size.width), fabs(frame.size.height - oldFrame.size.height)));
        delta = fmax(delta, fmax(fabs(bounds.size.width - oldBounds.size.width), fabs(bounds.size.height - oldBounds.size.height)));
        BOOL sameParent = [previous[@"parent"] isEqual:[NSValue valueWithNonretainedObject:view.superview]];
        BOOL sameContent = [previous[@"content"] isEqual:[self contentSignature:view]];
        if (elapsed <= self.configuration.instabilityMaximumInterval && sameParent && sameContent && delta > self.configuration.geometryTolerance)
            changes = [previous[@"changes"] unsignedIntegerValue] + 1;
    }
    [self.layoutHistory setObject:@{@"frame": [NSValue valueWithCGRect:frame], @"bounds": [NSValue valueWithCGRect:bounds], @"time": @(now),
        @"changes": @(changes), @"parent": [NSValue valueWithNonretainedObject:view.superview], @"content": [self contentSignature:view]} forKey:view];
    if (changes >= self.configuration.instabilityChangeCount) [self addRule:@"layout-unstable" severity:KcUIIssueSeverityWarning view:view path:path
        message:@"无已知动画或内容变化时，布局在连续快照间持续变化。"
        suggestion:@"检查 layoutSubviews/updateConstraints 的反馈循环；数据刷新期间使用 expectsLayoutChanges 或 resetLayoutHistory。"
        details:@{@"consecutiveChanges": @(changes)} to:issues];
}
- (NSString *)contentSignature:(UIView *)view {
    // 仅保存 hash/尺寸，不保存用户文本或图片，也不持有业务视图。
    if ([view isKindOfClass:UILabel.class]) {
        UILabel *label = (UILabel *)view;
        return [NSString stringWithFormat:@"%lu-%lu-%@-%ld", (unsigned long)label.text.hash,
                (unsigned long)label.attributedText.hash, label.font, (long)label.numberOfLines];
    }
    if ([view isKindOfClass:UIImageView.class]) return [NSString stringWithFormat:@"%lu", (unsigned long)((UIImageView *)view).image.hash];
    if ([view isKindOfClass:UIButton.class]) {
        UIButton *button = (UIButton *)view;
        return [NSString stringWithFormat:@"%lu-%lu-%lu", (unsigned long)button.currentTitle.hash,
                (unsigned long)button.currentAttributedTitle.hash, (unsigned long)button.state];
    }
    if ([view isKindOfClass:UITextField.class]) return [NSString stringWithFormat:@"%lu", (unsigned long)((UITextField *)view).text.hash];
    if ([view isKindOfClass:UITextView.class]) return [NSString stringWithFormat:@"%lu", (unsigned long)((UITextView *)view).attributedText.hash];
    return [NSString stringWithFormat:@"%lu", (unsigned long)view.subviews.count];
}
- (void)checkAdditionalRules:(UIView *)view path:(NSString *)path hidden:(BOOL)hidden issues:(NSMutableArray *)issues {
    BOOL finite = KCFiniteRect(view.bounds) && KCFiniteRect(view.frame);
    if (finite) [self checkInstability:view path:path hidden:hidden issues:issues];
    else [self.layoutHistory removeObjectForKey:view];
    if (self.configuration.checksAutoresizingMask && view.superview && view.translatesAutoresizingMaskIntoConstraints &&
        ![view isKindOfClass:UIWindow.class] && ![view.superview isKindOfClass:UIStackView.class]) {
        for (NSLayoutConstraint *constraint in [self constraintsForView:view]) {
            NSString *className = NSStringFromClass(constraint.class);
            if (KCIntrinsicConstraint(constraint) || [className containsString:@"AutoresizingMaskLayoutConstraint"]) continue;
            // 容器仅被其子视图引用，不代表容器自身由显式约束定位。
            id otherItem = constraint.firstItem == view ? constraint.secondItem : constraint.firstItem;
            UIView *other = KCItemView(otherItem);
            if (other && other != view && [other isDescendantOfView:view]) continue;
            if ([view.nextResponder isKindOfClass:UIViewController.class] || [className hasPrefix:@"_UITemporary"]) continue;
            [self addRule:@"autoresizing-constraint-mix" severity:KcUIIssueSeverityWarning view:view path:path
                message:@"视图同时启用 autoresizing 约束转换并使用显式 Auto Layout 约束。"
                suggestion:@"确认是否应关闭 translatesAutoresizingMaskIntoConstraints；系统管理或有意混用的视图可过滤。" details:@{@"constraint": constraint.description} to:issues];
            break;
        }
    }
    if (hidden || !finite || CGRectIsEmpty(view.bounds)) return;
    if (self.configuration.checksTextClipping && [view isKindOfClass:UILabel.class]) [self checkText:(UILabel *)view path:path issues:issues];
    if (self.configuration.checksAncestorClipping) {
        CGRect visible = [self visibleRectForView:view];
        CGFloat original = view.bounds.size.width * view.bounds.size.height;
        CGFloat area = CGRectIsEmpty(visible) ? 0 : visible.size.width * visible.size.height;
        BOOL scrollViewport = NO;
        for (UIView *p = view.superview; p; p = p.superview) if ([p isKindOfClass:UIScrollView.class]) { scrollViewport = YES; break; }
        // 滚动视口裁剪是正常行为，但非滚动裁剪祖先仍需单独检测。
        CGRect nonScrollVisible = view.bounds;
        for (UIView *p = view.superview; p; p = p.superview) if ((p.clipsToBounds || p.layer.masksToBounds) && ![p isKindOfClass:UIScrollView.class])
            nonScrollVisible = CGRectIntersection(nonScrollVisible, [p convertRect:p.bounds toView:view]);
        if (scrollViewport) { visible = nonScrollVisible; area = CGRectIsEmpty(visible) ? 0 : visible.size.width * visible.size.height; }
        if (original > 0 && area + self.configuration.geometryTolerance * (view.bounds.size.width + view.bounds.size.height) < original)
            [self addRule:@"ancestor-clipped" severity:KcUIIssueSeverityWarning view:view path:path
                message:area == 0 ? @"内容被裁剪祖先完全裁掉。" : @"内容被裁剪祖先部分裁掉。"
                suggestion:@"检查整条祖先链的 clipsToBounds/masksToBounds、布局和坐标；正常滚动视口裁剪不报告。"
                details:@{@"visibleFraction": @(area / original)} to:issues];
    }
    if ((self.configuration.checksInteraction || self.configuration.checksTouchSize) && [self expectsInteractionForView:view])
        [self checkInteraction:view path:path issues:issues];
    if (self.configuration.checksScrollReachability) [self checkScrollReachability:view path:path issues:issues];
    if (self.configuration.checksSafeArea) [self checkSafeArea:view path:path issues:issues];
    if (self.configuration.checksKeyboard) [self checkKeyboard:view path:path issues:issues];
    if (self.configuration.checksImages && [view isKindOfClass:UIImageView.class]) [self checkImage:(UIImageView *)view path:path issues:issues];
    if (self.configuration.checksAccessibility) [self checkAccessibility:view path:path issues:issues];
}

// 精确计算轴对齐矩形并集面积，避免多个遮挡矩形重叠时重复计数。
- (CGFloat)unionArea:(NSArray<NSValue *> *)rectangles {
    NSMutableArray<NSNumber *> *xs = [NSMutableArray array];
    for (NSValue *value in rectangles) { CGRect r = value.CGRectValue; [xs addObject:@(CGRectGetMinX(r))]; [xs addObject:@(CGRectGetMaxX(r))]; }
    [xs sortUsingSelector:@selector(compare:)];
    CGFloat area = 0;
    for (NSUInteger i = 1; i < xs.count; i++) {
        CGFloat left = xs[i - 1].doubleValue, right = xs[i].doubleValue;
        if (right <= left) continue;
        NSMutableArray<NSValue *> *ys = [NSMutableArray array];
        for (NSValue *value in rectangles) {
            CGRect r = value.CGRectValue;
            if (CGRectGetMinX(r) < right && CGRectGetMaxX(r) > left) [ys addObject:value];
        }
        [ys sortUsingComparator:^NSComparisonResult(NSValue *a, NSValue *b) {
            CGFloat ay = CGRectGetMinY(a.CGRectValue), by = CGRectGetMinY(b.CGRectValue);
            return ay < by ? NSOrderedAscending : ay > by ? NSOrderedDescending : NSOrderedSame;
        }];
        CGFloat length = 0, end = -CGFLOAT_MAX;
        for (NSValue *value in ys) {
            CGRect r = value.CGRectValue;
            length += fmax(0, CGRectGetMaxY(r) - fmax(end, CGRectGetMinY(r)));
            end = fmax(end, CGRectGetMaxY(r));
        }
        area += (right - left) * length;
    }
    return area;
}
- (void)checkOcclusion:(UIView *)view path:(NSString *)path issues:(NSMutableArray *)issues {
    CGRect visible = [self visibleRectForView:view];
    if (CGRectIsEmpty(visible) || !KCFiniteRect(visible)) return;
    NSMutableArray<NSValue *> *rectangles = [NSMutableArray array];
    NSMutableArray<NSString *> *covers = [NSMutableArray array];
    for (UIView *branch = view; branch.superview; branch = branch.superview) {
        UIView *parent = branch.superview;
        BOOL simple = YES;
        for (UIView *v = view; v != parent; v = v.superview)
            if (!CATransform3DIsIdentity(v.layer.transform)) { simple = NO; break; }
        if (!simple) continue;
        NSUInteger index = [parent.subviews indexOfObjectIdenticalTo:branch];
        for (NSUInteger i = 0; i < parent.subviews.count; i++) {
            UIView *cover = parent.subviews[i];
            BOOL front = cover.layer.zPosition > branch.layer.zPosition || (cover.layer.zPosition == branch.layer.zPosition && i > index);
            if (!front || cover.hidden || cover.alpha < 0.999 || cover.layer.opacity < 0.999 || cover.layer.mask || cover.layer.cornerRadius > 0 ||
                !CATransform3DIsIdentity(cover.layer.transform) || !cover.backgroundColor || CGColorGetAlpha(cover.backgroundColor.CGColor) < 0.999) continue;
            CGRect coverVisible = [self visibleRectForView:cover];
            CGRect intersection = CGRectIntersection(visible, [cover convertRect:coverVisible toView:view]);
            if (CGRectIsEmpty(intersection) || !KCFiniteRect(intersection)) continue;
            [rectangles addObject:[NSValue valueWithCGRect:intersection]];
            [covers addObject:cover.accessibilityIdentifier ?: NSStringFromClass(cover.class)];
        }
    }
    if (!rectangles.count) return;
    CGFloat fraction = fmin(1, [self unionArea:rectangles] / (visible.size.width * visible.size.height));
    if (fraction < self.configuration.partialOcclusionThreshold) return;
    BOOL full = fraction >= 0.999;
    [self addRule:full ? @"occluded" : @"partially-occluded" severity:KcUIIssueSeverityWarning view:view path:path
        message:full ? @"可见区域被前方实色矩形视图联合完整覆盖。" : @"可见区域被前方实色矩形视图部分覆盖。"
        suggestion:@"检查 subviews 顺序和 zPosition；确认覆盖为预期设计，必要时过滤该规则。"
        details:@{@"coveredFraction": @(fraction), @"covers": covers, @"approximate": @YES} to:issues];
}

@end
