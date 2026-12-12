#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, KcUIIssueSeverity) {
    KcUIIssueSeverityInfo,
    KcUIIssueSeverityWarning,
    KcUIIssueSeverityError,
};

typedef NS_OPTIONS(NSUInteger, KcUIScrollAxes) {
    KcUIScrollAxesAutomatic = 0,
    KcUIScrollAxesHorizontal = 1 << 0,
    KcUIScrollAxesVertical = 1 << 1,
};

/// 不持有被检查的视图；details 是扫描时的快照。
@interface KcUIIssue : NSObject
@property (nonatomic, readonly, copy) NSString *rule;
@property (nonatomic, readonly) KcUIIssueSeverity severity;
@property (nonatomic, readonly, copy) NSString *viewPath;
@property (nonatomic, readonly, copy) NSString *message;
@property (nonatomic, readonly, copy) NSString *suggestion;
@property (nonatomic, readonly, copy) NSDictionary<NSString *, id> *details;
@property (nonatomic, readonly, weak, nullable) UIView *view;
@end

@interface KcUIInspectionReport : NSObject
@property (nonatomic, readonly, copy) NSArray<KcUIIssue *> *issues;
@property (nonatomic, readonly) NSUInteger scannedViewCount;
@property (nonatomic, readonly) NSTimeInterval duration;
- (NSString *)textReport;
- (NSDictionary<NSString *, id> *)dictionaryRepresentation;
@end

@interface KcUIInspectorConfiguration : NSObject <NSCopying>
@property (nonatomic) CGFloat geometryTolerance;              // 默认 1pt
@property (nonatomic) CGFloat maximumDimension;               // 默认 10000pt
@property (nonatomic) NSUInteger maximumDepth;                // 默认 20
@property (nonatomic) NSUInteger maximumSubviews;             // 默认 100
@property (nonatomic) BOOL reportsZeroSize;                    // 默认 YES，仅叶子控件
@property (nonatomic) BOOL checksTextClipping;                 // 以下检查默认 YES
@property (nonatomic) BOOL checksInteraction;
@property (nonatomic) BOOL checksAncestorClipping;
@property (nonatomic) BOOL checksScrollReachability;
@property (nonatomic) BOOL checksSafeArea;
@property (nonatomic) BOOL checksKeyboard;
@property (nonatomic) BOOL checksAutoresizingMask;
@property (nonatomic) BOOL checksImages;
@property (nonatomic) BOOL checksTouchSize;
@property (nonatomic) BOOL checksLayoutInstability;
@property (nonatomic) BOOL checksAccessibility;
@property (nonatomic) CGFloat minimumTouchDimension;           // 默认 44pt，采样实际命中范围
@property (nonatomic) CGFloat imageUpscaleThreshold;            // 默认 1.5，输出像素/源像素
@property (nonatomic) CGFloat partialOcclusionThreshold;        // 默认 0.2，矩形覆盖面积比例
@property (nonatomic) NSTimeInterval instabilityMinimumInterval; // 默认 0.1s
@property (nonatomic) NSTimeInterval instabilityMaximumInterval; // 默认 3s
@property (nonatomic) NSUInteger instabilityChangeCount;        // 默认 3 次连续布局变化
/// 返回 YES 允许省略/截断。默认所有有文本的 UILabel 都检查，允许单规则过滤。
@property (nonatomic, copy, nullable) BOOL (^allowsTextTruncation)(UILabel *label);
/// 覆盖默认“启用的 UIControl 或带有启用手势的视图”的交互意图判断。
@property (nonatomic, copy, nullable) BOOL (^expectsInteraction)(UIView *view);
/// 默认检查文字和交互控件。NO 可允许背景/沉浸式内容延伸。
@property (nonatomic, copy, nullable) BOOL (^requiresSafeArea)(UIView *view);
/// 默认依据 contentSize 自动判断；返回显式方向可检查错误的跨轴滚动范围。
@property (nonatomic, copy, nullable) KcUIScrollAxes (^scrollAxesForView)(UIScrollView *view);
/// 默认检查 firstResponder；可额外声明提交按钮等键盘检查目标。
@property (nonatomic, copy, nullable) BOOL (^isKeyboardTarget)(UIView *view);
/// 数据刷新、动画、自定义连续布局时返回 YES，清空该视图的抖动计数。
@property (nonatomic, copy, nullable) BOOL (^expectsLayoutChanges)(UIView *view);
/// 最后过滤单条问题，不影响子树扫描。默认 nil 表示全部保留。
@property (nonatomic, copy, nullable) BOOL (^shouldReportIssue)(KcUIIssue *issue);
/// 返回 YES 时跳过该视图及其子树。主线程调用。
@property (nonatomic, copy, nullable) BOOL (^shouldIgnoreView)(UIView *view);
@end

/// UIKit 访问、配置修改及以下 API 均需在主线程执行；不使用私有 API 或 swizzling。
@interface KcUIInspector : NSObject
@property (nonatomic, strong, readonly) KcUIInspectorConfiguration *configuration;
- (instancetype)initWithConfiguration:(KcUIInspectorConfiguration *)configuration NS_DESIGNATED_INITIALIZER;
- (instancetype)init;
/// 扫描前执行 layoutIfNeeded。后台线程调用抛出 NSInternalInconsistencyException。
- (KcUIInspectionReport *)scanView:(UIView *)rootView;
/// 显式启用周期扫描；rootView 为弱引用。每次回调包含完整报告。interval 至少 0.1 秒。
- (void)startMonitoringView:(UIView *)rootView
                  interval:(NSTimeInterval)interval
                   handler:(void (^)(KcUIInspectionReport *report))handler;
- (void)stopMonitoring;
/// 键盘通知自动记录屏幕坐标；也可手工传入宿主提供的键盘区域。CGRectNull 表示隐藏。
/// 非主屏幕窗口请传入该窗口所属 UIScreen 坐标中的矩形。
- (void)updateKeyboardFrame:(CGRect)screenFrame;
/// 数据集切换等场景可清空连续快照。
- (void)resetLayoutHistory;
@end

NS_ASSUME_NONNULL_END
