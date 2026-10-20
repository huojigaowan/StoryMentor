# 剧本工作室

macOS 原生故事与剧本写作应用，SwiftUI + AppKit / TextKit 2，SwiftData 持久化。作者直接写正文，AI 试稿由作者决定是否采用。

## 开发入口

- 工程：`剧本工作室.xcodeproj`；scheme：`StoryMentor`。Swift 6，严格并发 `complete`，默认 MainActor；源码按文件夹加入目标。
- 本机工具链：Xcode 27.2 / macOS 27.2。使用新 Apple API 前先用 `xcrun --show-sdk-path` 定位本机 SDK，核对对应框架的 `.swiftinterface`。
- `./script/build_and_run.sh`：Debug 增量构建，在项目 `.build/` 中运行，不替换 `/Applications` 的版本。
- `./script/build_and_run.sh --debug`：Debug 增量构建后进入 LLDB。
- `./script/build_and_run.sh --release`：Release 全量构建、签名、安装并启动。
- `./script/build_and_run.sh --install`：同样的 Release 安装流程，但不启动。
- `./script/build_and_run.sh --dry-run [模式]`：只查看配置、构建动作与运行位置，无构建和安装副作用。
- 聚焦回归：`./script/check_creative_workbench.sh`。完整测试命令、签名和运行说明见 [开发与测试](docs/development.md)。

## 必须保持的行为

- 正文是作者的权威内容，离线仍可写、保存和导出；AI 试稿采用前不修改正式稿。采用须保留原生撤销与失败恢复。
- 资料可选；正文、资料、节拍板职责分开。AI 使用作者自己的正文、资料、大纲和决定，不恢复已移除的外部方法书库 RAG。
- 保留旧项目读取与迁移能力；不要因代码清理删除应用的数据目录。开发版与安装版使用相同 bundle ID 和用户数据，实机验证须留意作者正在编辑的文档。
- 真实视图测试会读取本机偏好：临时更改后必须恢复。程序化测试通过不能当作真实输入法、VoiceOver 或真实模型已验收。
- 正文输入、颜色面板、窗口工具栏有平台约束；修改相关功能前阅读下列对应文档。

## 按任务读取

这些是普通文档链接，不自动导入全文；只读取当前任务相关章节。

| 任务 | 文档 |
| --- | --- |
| 正文、输入、试稿、资料、节拍板、大纲、导入导出、模型连接 | [产品行为](docs/product.md) |
| 定位代码、持久化、采用事务、恢复、迁移与旧代码边界 | [代码与数据](docs/architecture.md) |
| 构建、安装、测试、颜色面板与工具栏平台约束 | [开发与测试](docs/development.md) |
| 排查现有问题、选择回归测试、确认验收边界 | [已知限制](docs/known-issues.md) |

代码主要在 `StoryMentor/{App,Models,AI,Services,Views}/`，测试在 `StoryMentorTests/`（Swift Testing）。`.build/` 是被 Git 忽略的构建产物。完整测试有一条已知粘贴板测试可能卡在符号化阶段，执行前查看 [已知限制](docs/known-issues.md)，跳过时明确报告。
