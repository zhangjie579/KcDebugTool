# KcUIInspector

Objective-C 实现的运行时 UI 布局检查器，iOS 11+。遍历给定 UIView 子树，在主线程完成布局后检查 frame、bounds、祖先安装的活动约束及控件、CALayer 属性。使用公开 API，无全局 hook，不自动启动。

## 接入

```ruby
pod 'KcDebugTool/ui_inspector', :path => '../'
```

已有 `KcDebugTool/DebugTool` 会依赖该模块。修改 Podfile 后执行 `pod install`。也可以直接将 `KcUIInspector.h/.m` 加入 ARC target，并链接 UIKit、QuartzCore。

```objc
#import <KcDebugTool/KcUIInspector.h>

// 主线程，在 viewDidAppear: 或界面数据刷新、布局结束后调用。
KcUIInspector *inspector = [KcUIInspector new];
KcUIInspectionReport *report = [inspector scanView:self.view];
NSLog(@"%@", report.textReport);

NSError *error = nil;
NSData *json = [NSJSONSerialization dataWithJSONObject:report.dictionaryRepresentation
                                             options:NSJSONWritingPrettyPrinted
                                               error:&error];
```

报告包含 rule、severity、viewPath、message、suggestion、details 和弱引用 view。路径例如 `UIView[0]/UIStackView[1]{header}/UILabel[0]{title}`，方括号为兄弟索引，花括号为 accessibilityIdentifier。details 保存扫描时的几何信息、约束描述；UIImageView 的问题还带图片尺寸、scale 和 contentMode。不会采集文本内容，但会记录文本长度。索引路径随层级调整而改变，建议关键控件设置 accessibilityIdentifier。

## 自动扫描与配置

```objc
// 控制器持有 inspector，避免实例释放导致监控停止。
self.uiInspector = [KcUIInspector new];
self.uiInspector.configuration.maximumDepth = 15;
self.uiInspector.configuration.maximumDimension = 8000;
self.uiInspector.configuration.shouldIgnoreView = ^BOOL(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:@"intentionalOverflow"];
};
[self.uiInspector startMonitoringView:self.view interval:2.0
                             handler:^(KcUIInspectionReport *report) {
    if (report.issues.count) NSLog(@"%@", report.textReport);
}];

// 界面退出时，在主线程调用。
[self.uiInspector stopMonitoring];
```

每次回调返回完整报告，不做差异过滤。监控弱引用 rootView，实例释放、rootView 释放或 stopMonitoring 后停止。回调若引用控制器，应使用 weak 引用避免控制器 → inspector → timer → handler → 控制器循环。配置修改、扫描、启动及停止监控均须在主线程；后台调用抛出异常。定时扫描不代表逐帧检测，动画与数据更新期间建议暂停或延后检查。建议仅在 Debug 构建显式启用。

## 新增规则配置

以上新增检查默认全部开启。可用 `checksTextClipping`、`checksInteraction`、`checksAncestorClipping`、`checksScrollReachability`、`checksSafeArea`、`checksKeyboard`、`checksAutoresizingMask`、`checksImages`、`checksTouchSize`、`checksLayoutInstability`、`checksAccessibility` 单独关闭一组检查。

```objc
KcUIInspectorConfiguration *config = [KcUIInspectorConfiguration new];
config.allowsTextTruncation = ^BOOL(UILabel *label) {
    return [label.accessibilityIdentifier isEqualToString:@"feed.preview"];
};
config.scrollAxesForView = ^KcUIScrollAxes(UIScrollView *scroll) {
    return KcUIScrollAxesVertical; // Automatic(0) / Horizontal / Vertical / 两者按位或
};
config.requiresSafeArea = ^BOOL(UIView *view) {
    return [view isKindOfClass:UIControl.class];
};
config.isKeyboardTarget = ^BOOL(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:@"submit"];
};
// 用 weak 引用捕获业务对象；数据更新时重置历史，避免推断业务意图。
config.expectsLayoutChanges = ^BOOL(UIView *view) {
    return [view.accessibilityIdentifier isEqualToString:@"liveTicker"];
};
config.shouldReportIssue = ^BOOL(KcUIIssue *issue) {
    return !([issue.rule isEqualToString:@"partially-occluded"] &&
             [issue.view.accessibilityIdentifier isEqualToString:@"decoratedCard"]);
};
KcUIInspector *inspector = [[KcUIInspector alloc] initWithConfiguration:config];
```

`shouldIgnoreView` 跳过整棵子树；`shouldReportIssue` 仅过滤该问题，保留其余检查。`expectsInteraction` 可以覆盖默认交互意图，例如把禁用的业务按钮声明为本应可交互；刻意不可用的控件默认不报错。

新增数值配置：`minimumTouchDimension=44`、`imageUpscaleThreshold=1.5`、`partialOcclusionThreshold=0.2`、`instabilityMinimumInterval=0.1`、`instabilityMaximumInterval=3`、`instabilityChangeCount=3`。阈值必须有限且在有效范围内；变化次数至少为 2。最小快照间隔允许设为 0（用于确定性测试）。布局抖动最早需要 4 次快照（基线 + 3 次变化），单次扫描不会判断持续抖动。调用 `resetLayoutHistory` 可在数据集切换时清空历史。

键盘使用 `UIKeyboardDidChangeFrameNotification` / `UIKeyboardDidHideNotification` 记录最终区域，下一次扫描检查目标。键盘已显示后才创建 inspector 时，需等待下一次通知，或由宿主调用 `updateKeyboardFrame:` 提供当前键盘矩形；隐藏时传入 CGRectNull。矩形使用目标 window 所属 UIScreen 的坐标；多屏场景请由宿主筛选通知并手动传入正确区域，或关闭键盘检查。不会枚举其他 Scene 或捕获键盘窗口。

## 规则与边界

| rule | 检查 | 解释 |
| --- | --- | --- |
| label-max-width | UILabel 最大宽度缺失 | 检查优先级 >= 750 的宽度等式/上界，或指向祖先的两侧边界；支持 secondItem 和 UILayoutGuide。手工 frame 保守跳过；arrangedSubview 参与检查，不再整体豁免。间接宽度链、RTL 边缘组合仍需人工确认；preferredMaxLayoutWidth 只是文本排版参数，不是布局宽度上界。 |
| constraint-conflict | required 约束冲突 | 证明安装在同一视图、item/attribute/multiplier 相同的两条约束区间不相交；不覆盖任意多约束循环冲突。 |
| required-dimension-mismatch | 布局结果违反 required 宽高条件 | 约束可能被求解器打破，或尚未稳定。检查宽高及宽高比例，不用 frame 推算 baseline、RTL 或位置约束。 |
| ambiguous-layout | Auto Layout 多解 | 使用 hasAmbiguousLayout；只报告 translatesAutoresizingMaskIntoConstraints 为 NO 的视图。 |
| abnormal-size | 非有限/负数/过大尺寸、叶子控件零尺寸 | 最大尺寸默认 10000pt；零尺寸仅检查未隐藏的 UILabel、UIImageView、UIControl，可关闭。 |
| outside-parent | 内容超出父视图 | 将 bounds 转换到父坐标比较，容差默认 1pt，考虑 bounds.origin。UIScrollView 的直接内容跳过；有意溢出需忽略。变换后的矩形为包围盒。 |
| occluded / partially-occluded | 前方实色矩形完整/部分联合覆盖 | 按 zPosition 和 subviews 顺序检查同级及祖先的兄弟视图。不依赖 userInteractionEnabled。跳过半透明、圆角、mask 和 transform；支持部分覆盖比例和多个视图的矩形并集，跳过圆角、mask、透明和变换覆盖物；不覆盖跨 UIWindow、图片透明区域和自定义绘制。 |
| invalid-constraint | 活动约束数值或所属层级异常 | 检查 finite、priority 及 item 对安装视图的归属。UIKit 通常会在安装非法约束时先抛异常，本工具不能捕获扫描前发生的异常；未安装/未激活约束不会出现在 UIView.constraints 中。 |
| hierarchy-complexity | 层级过深/子视图过多 | 默认深度 20、直接子视图 100；在首次越过深度阈值处报告，不终止遍历。系统内部层级也会被扫描，可按业务忽略子树。 |
| offscreen-rendering-risk | 离屏渲染/栅格缓存风险 | mask、无 shadowPath 的阴影、shouldRasterize、圆角裁剪与子视图组合。只是风险提示，实际 GPU 行为取决于系统、内容和硬件，需用 Instruments 验证。 |

| text-clipped | 文本显示不完整 | 测量 UILabel 当前文本在实际宽度下的所需空间，检查单行/多行、最大行数、富文本和缩小字体。允许省略请配置 allowsTextTruncation；自定义 UILabel 的绘制与 padding 需人工确认。 |
| interaction-unreachable | 可见但无法点击 | 在 UIWindow 中对可见部分做 5×5 命中采样，命中自身或子视图算通过。默认检查启用的 UIControl 和带启用手势的视图；无窗口、完全离屏或隐藏时不检查。 |
| ancestor-clipped | 被更高层祖先裁剪 | 计算全部矩形裁剪祖先的交集，报告部分/完全裁剪及可见比例；正常 UIScrollView 视口裁剪豁免，非滚动裁剪祖先仍检查。 |
| scroll-content-unreachable | 滚动内容不可达 | 结合 contentSize、adjustedContentInset、scrollEnabled 计算可能到达的内容范围，支持显式方向。每个内容视图检查最近滚动容器，嵌套容器的视口另行检查外层，避免直接比较内层未滚动坐标造成误报。不改变真实 contentOffset。 |
| safe-area-intrusion | 内容侵入安全区域 | 文字和预期交互视图的可见区域与最近控制器根视图的安全区域比较，无控制器时使用 window。背景与沉浸式内容通过 requiresSafeArea 排除。 |
| keyboard-overlap | 键盘遮挡输入位置 | 默认检查 firstResponder，可配置额外目标。UITextView 使用当前选区末端的光标区域；其余目标使用 bounds。基于键盘矩形实际交集，标注是否可能向上滚动避让，后者为保守估计。 |
| autoresizing-constraint-mix | 布局方式混用风险 | 视图启用 translatesAutoresizingMaskIntoConstraints 且存在显式定位/尺寸约束；过滤固有尺寸、autoresizing 系统约束、控制器根视图和仅引用其子视图的容器约束。 |
| image-distorted | 图片拉伸变形 | ScaleToFill 的显示比例与图片比例相差超过 5%。跳过 capInsets 非零的可拉伸图、动画图和 SF Symbols。 |
| image-upscaled | 图片像素不足 | 按屏幕 scale、contentMode、图片方向和 CGImage 源像素计算放大比例，默认超过 1.5 提示；无法可靠识别全部矢量/PDF 资源，请按业务过滤。 |
| small-touch-target | 有效触摸区域过小 | 在至少 44×44pt 的区域做 9×9 实际命中采样，包括 bounds 外的自定义点击扩展。按窗口坐标估算命中包围盒，不是像素级面积或连通性证明。 |
| layout-unstable | 布局持续变化 | 同一个弱引用视图在 0.1–3 秒间隔的快照中连续变化 3 次才报告。稳定布局、内容签名变化、换父视图、已知动画、图片动画、拖动/减速会重置计数；bounds.origin 不计为布局抖动。自定义数据变化请使用 expectsLayoutChanges。 |
| accessibility-missing-label | 无障碍名称缺失 | 检查预期交互且独立暴露的元素是否具有普通或富文本 accessibilityLabel；使用 UIKit 提供的实际名称，支持按钮标题的默认推导。 |
| accessibility-unreachable | 无障碍被隐藏或合并 | 检查 accessibilityElementsHidden、父级 isAccessibilityElement、自定义 accessibilityElements 和目标独立暴露状态。合并可能是有意设计，因此默认提示级别。 |

severity：0 提示、1 警告、2 错误。扫描只生成报告，不自动修改约束或插入标记视图；layoutIfNeeded 会执行业务布局代码。报告弱引用目标，不延长视图生命周期。未加入窗口的子树也能扫描；不自动枚举应用中的 UIWindow，避免多个 Scene 混淆，调用方应传入目标 window 或页面根视图。

这是规则扫描器，不是 UIKit 约束求解器，也不是像素级遮挡分析器。完整约束冲突定位可配合 `UIViewAlertForUnsatisfiableConstraints` 符号断点。hitTest 和布局测量会执行业务重写的方法，检查器不发送真实触摸、不触发控件 action、不调整真实视图的布局属性。文本测量使用独立 UILabel，适合标准 UIKit 文本；自定义绘制、富文本排版差异需要人工确认。大树中祖先约束查询、命中采样、兄弟遮挡和约束对比有额外开销，建议按页面扫描并使用合理周期。

## 验证

`Tests/KcUIInspectorTests.m` 覆盖原有规则及新增规则：普通/富文本/多行截断、StackView、透明拦截、手势意图、点击扩展、祖先裁剪、嵌套滚动和 inset、安全区域、键盘通知与避让、布局方式混用、图片变形与放大、无障碍名称与合并、连续抖动及动画/内容变化豁免、多覆盖物并集、规则过滤和生命周期。

```bash
# 需要 Xcode、已安装的 iOS Simulator 和 xcodeproj Ruby gem（CocoaPods 自带）。
bash KcDebugTool/Classes/ui-inspector/Tests/run.sh
# 可指定本机设备：
DESTINATION='platform=iOS Simulator,id=YOUR_DEVICE_UUID' bash KcDebugTool/Classes/ui-inspector/Tests/run.sh
```

脚本在临时目录生成独立 XCTest 工程，输出 Results.xcresult，不修改 Example 工程或现有 Pods。也可用 CocoaPods 的 `ui_inspector/Tests` test spec 集成测试。
