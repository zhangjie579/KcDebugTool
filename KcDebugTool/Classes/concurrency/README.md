# Swift Concurrency 自动调度诊断

将 `KcDebugTool/concurrency` 加入 Debug 配置，更新 Pods 后启动 App 即自动采集。
`KcDebugTool/DebugTool` 已依赖本模块；不需要调用 start，不需要改写 `Task`、
`Task.detached`、`TaskGroup`、`async let`，也不需要注册业务方法。

```ruby
pod 'KcDebugTool/concurrency', :configurations => ['Debug']
```

完整工具的悬浮按钮**长按 → Swift 并发诊断**可查看、刷新、清空、分享 JSON。
单独集成可调用 `[KcConcurrencyMonitor presentReportFrom:self]` 打开报告，或从
LLDB/eval 调用 `[KcConcurrencyMonitor report]`。打开报告不是开启监控的必要步骤。
静态库手工集成需要 `-ObjC`，以确保含 `+load` 的对象文件被链接。

## 当前可以诊断什么

- 全局任务入队洪峰：单调时钟的一秒时间桶中至少 200 次入队。
- 同一任务高频入队：保留事件中 5 秒内至少 100 次；可排查高频 yield 和任务拆分。
- 取消后持续调度：至少三次观测到取消标记，首尾间隔至少一秒；清理工作也可能触发，
  不直接断言“取消失败”。
- 同一任务跨至少 10 秒仍有调度活动：提示检查业务预期；不是 CPU 耗时或泄漏证明。
- 捕获到 main 路径时统计主执行器入队洪峰，并展示不同调度类别之间的切换次数。
- 每次事件保存 runtime task/job ID、提交方当前 task ID、线程 ID、地址、取消标记、
  同步调用栈；delay/deadline 路径保留原始参数。

报告的 `tasks` 是**观测到过的任务**，不是当前仍存活的任务列表。
`submitterTaskID` 是提交现场的任务，不是结构化并发的父任务。

## 自动采集的边界

运行时导出的旧 hook 只有入队等事件，**没有完整的创建/完成通知**。
因此当前不支持自动证明 Task 泄漏、确定任务页面归属、完整父子任务树、
还原完整 async 调用链或测量 MainActor 执行耗时。首次观察不等于创建，
最后观察不等于完成；长期没有事件也不代表任务已结束。

Darwin 的标准 MainActor 会直接走 DispatchQueue 路径，可能绕过 main hook；
模块通过 fishhook 尝试观察 `swift_task_enqueueOnDispatchQueue`，但共享缓存、
直接绑定、内联、系统版本及 arm64e 的认证绑定均可能限制覆盖。
时钟的内部调度和 actor 内部队列也可能绕过旧 hook。
**注册重绑定成功不代表这些路径已被捕获**。查看
`coverage.observedEventCounts`；`completeMainActorCoverage` 固定为 false。
全局、main、延时、deadline 事件只表示实际经过对应入口的调度。

在当前 arm64 macOS / Swift 6.2.3 的真实 Task 测试中，自动捕获到的是 global 路径；
普通 MainActor 和 sleep 没有产生对应的旧 hook 事件。测试另用非消费型 original
验证四种 hook 的 Swift ABI 及参数完整转发，不把它算成系统实际覆盖能力。
iOS 真机覆盖情况需要通过相同的计数核实。

## 实现与开销

`+load` 在 DEBUG 安装 hook，按 `ConcurrencyHooks.def` 使用 `swiftcall` ABI，
所有回调在采集后原样调用 original，且仅调用一次；不改变执行器、QoS 或取消行为。
记录时只在原始 job 仍有效的回调现场读取运行时信息，不持有 task，不在报告时解引用旧地址。
一个固定 4096 事件环形缓冲区限制内存；锁竞争时直接丢弃事件，并报告
`droppedEvents`，覆盖旧记录时增加 `overwrittenEvents`。不声称全量追踪。
回调采集最多 16 帧；符号化在生成报告时执行。栈采集仍会增加调度开销。

已有任何旧 hook 被占用时拒绝安装，状态为 `hookAlreadyOwned`；缺少所需运行时符号时
为 `unsupportedRuntime`。这些导出接口不是稳定的产品监控 API，应仅用于诊断构建。

`stop` 关闭采集，已安装的转发入口保持驻留，避免运行中卸载回调的竞态。
`start` 可恢复，`reset` 清空窗口。Release 中不会安装 hook，显式 start 也返回 NO。
可用 `KC_CONCURRENCY_DISABLE_AUTOSTART=1` 禁止自动启动（仅用于定向诊断/测试）。

```objc
NSDictionary *report = [KcConcurrencyMonitor report];
[KcConcurrencyMonitor exportToURL:url error:&error];
```

## 验证

```bash
bash KcDebugTool/Classes/concurrency/Tests/run.sh
```

测试使用仓库 Example/Pods/fishhook 中的已有依赖。覆盖 DEBUG 自动启动、真实
detached/group/async-let/MainActor/sleep 的结果、自动 global 事件与取消后调度诊断、
四种 hook ABI 和 original 恰好一次转发、JSON、停止/恢复、缓冲区上限、已有 hook
冲突及 Release 禁用。iOS SDK 另进行模块编译检查；不替代真机运行验证。

接口来源：[Swift ConcurrencyHooks.def](https://github.com/swiftlang/swift/blob/swift-6.2-RELEASE/include/swift/Runtime/ConcurrencyHooks.def)、
[Swift ExecutorImpl.h](https://github.com/swiftlang/swift/blob/swift-6.2-RELEASE/stdlib/public/Concurrency/ExecutorImpl.h)、
[MainActor hook 的运行时路径讨论](https://forums.swift.org/t/concurrency-runtime-main-executor-hook-behaviour/62551)。
