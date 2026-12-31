# SwiftEval 注册代码生成器

在仓库根目录运行，目录和单文件任选一种。

```bash
tool=LocalPods/DebugHelperManager/Classes/swift_eval/Generator/generate.sh
"$tool" Sawa/Extensions
# 或只处理一个 Swift 文件
"$tool" Sawa/Extensions/Userdefaults+Extension.swift
```

目录输入会递归扫描非隐藏路径下的 Swift 文件，单文件输入只解析该文件。两种示例都写入 `Sawa/Extensions/SwiftEvalGenerated.swift`。同一目录再次执行会更新同一份结果，不会追加。一个模块保留一份生成文件即可。原有业务文件和非本工具生成的同名文件不会被覆盖。

SwiftSyntax 解析的是源码，无法预知最终 Release 包具体裁掉了哪些符号。默认保留可能依赖 Swift 符号或反射元数据的入口，包括 `UserDefaults.standard.isUpdateUser` 的真实 getter。对显式 `@objc`、`@objcMembers` 和 `@objc extension` 中基础类型的常规属性及方法，优先沿用 ObjC 动态调用。改名 selector、默认参数、静态赋值等仍生成绑定。需要完整生成时加 `--include-objc`。

若要预览而不写入源码目录，添加 `--output /tmp/SwiftEvalGenerated.swift`。用 `--help` 查看可选参数。生成器使用 Xcode 自带的 SwiftSyntax 和 SwiftParser，不向 iOS 包引入解析库。

## 接入内部构建

1. 每个业务模块单独生成一个文件，输入该模块实际编译的 Swift 文件或目录。多个路径以空格分隔。不要混合多个产品、测试目录或第三方依赖。生成器不读取 Xcode target membership。
2. 在编译前运行脚本，把输出文件加入**声明所在模块**的 Compile Sources。Xcode 脚本可用 `--output "$DERIVED_FILE_DIR/SwiftEvalGenerated.swift"`，并将文件声明为脚本输出和 Swift 编译输入。不要只把生成文件加入调试 Pod，否则访问不到业务模块的 internal 成员。重新生成内容相同时保留时间戳。
3. 生成文件所在模块必须能导入运行时。默认 `--runtime-module DebugHelperManager`，独立 Pod 用 `--runtime-module SwiftEval`，与运行时同模块用 `--runtime-module -`。如果已有反向依赖，应将 SwiftEval 作为独立依赖，避免引入循环。每个模块的 `--module` 必须唯一，默认读取 `PRODUCT_MODULE_NAME`，否则使用 Main。
4. 生成文件受 `DEBUG || ADHOC || SWIFT_EVAL_BINDINGS` 保护。内部 Release 配置需要显式链接运行时并在生成文件所属模块定义 `SWIFT_EVAL_BINDINGS`。当前工程常规 Release 未引入 DebugHelperManager。本工具不会修改 Podfile、构建阶段或发布配置，也不会自动启动 HTTP 服务。调试服务没有鉴权，应仅在可信内部环境使用。
5. 首次使用时从 ObjC 类表发现 `SESwiftEvalGenerated_<模块名>`，并通过协议安装闭包。静态库需要确保注册类所在目标文件被链接，例如使用 `-ObjC`。首次查询之后才加载的镜像不会自动加入本次快照。在成员清单查找 `[generated]` 可区分注册结果和动态回退。

## 范围与限制

| 输入 | 生成行为 |
| --- | --- |
| class、struct、enum、嵌套类型、无约束 extension | 生成可访问成员，保留原有条件编译分支 |
| 存储、计算、lazy、static、class 属性 | 读取和合法的引用类型或类型属性写入，跳过私有 setter |
| 普通、静态、类方法和显式构造器 | 支持同步 throws、参数标签、尾部默认值、可失败构造和 Void |
| 重载 | 先按接收者、操作、名称和标签筛选，再检查参数可转换性。仍有歧义时拒绝执行 |
| 简单结构体、无父类的简单类 | 语法能确定时补充逐成员或默认构造入口 |
| 枚举 | 无关联值项、关联值构造、部分原始值枚举的 rawValue 和 init(rawValue:) |
| 下标 | 使用 `实例.subscriptAt(参数)` 读取，不扩展表达式语法 |
| 顶层变量和函数 | 通过 `SwiftEvalGlobals.名称` 或 `SwiftEvalGlobals.方法(...)` 访问 |
| 成员查询 | `Type.members`、`/api/catalog` 和 `/api/describe`；同名类型优先写完整模块名 |

- `--type` 可重复，精确匹配，不传时扫描全部声明。嵌套类型单独指定。用 `--exclude Type` 或 `--exclude Type.member` 排除类型或成员。`--read-only` 仅生成读取入口和无关联值枚举项。筛选只影响生成表，原有 ObjC、Mirror 和 Mach-O 回退仍可用。
- 默认跳过 private、fileprivate、未特化泛型、协议、actor、显式隔离或可用性受限声明、async、inout、变参、闭包参数和 mutating 方法。值类型实例不做赋值回写。没有增加任意 Swift 语法执行能力。
- SwiftSyntax 只提供语法信息，不能还原所有类型别名、继承隔离、宏展开、按返回值重载或跨文件可见性。生成器会重新解析输出，最终类型检查仍由业务模块编译完成。出现语义冲突时可用 `--exclude` 缩小范围。报告列出生成签名和主要跳过原因，各条件分支分别统计。
- 主机需有随 Xcode 提供的 SwiftSyntax 和 SwiftParser，已在 Swift 6.2.3 主机工具链验证生成。可以通过 `DEVELOPER_DIR` 选择 Xcode。

## 独立样例

```bash
cd LocalPods/DebugHelperManager/Classes/swift_eval
Generator/generate.sh --runtime-module - --module Fixture \
  --output /tmp/SwiftEvalFixture.swift --report /tmp/SwiftEvalFixture.json \
  Generator/Examples/Probe.swift
```

`Tests/main.swift` 中的可选回归用例依赖示例源文件及其生成文件，需同时定义 `SWIFT_EVAL_GENERATOR_FIXTURE` 和 `SWIFT_EVAL_BINDINGS`。样例文件不在 Pod 的 Classes 路径内。
