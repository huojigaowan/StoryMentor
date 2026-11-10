# 剧本工作室

macOS 原生剧本写作应用，SwiftUI + AppKit / TextKit 2，SwiftData 持久化。**纯本地，没有任何 AI 功能**（2026-11-16 起，作者决定：删掉全部 AI 代码，节拍板改回 Final Draft 式）。
两页：**【正文】**（剧本原稿）、**【节拍板】**（Final Draft 式卡片板与分集大纲）。另有**文库**（小说、笔记，Markdown）。资料页也已去掉（作者 2026-11-16：「不要这个资料库」）。

## 开发入口与工具链

- **工程**：`剧本工作室.xcodeproj`；scheme：`StoryMentor`。Swift 6，严格并发 `complete`，默认 MainActor；源码按文件夹加入目标（加删文件不用改工程）。
- **工具链**：先 `ls -d /Applications/Xcode*.app` 看装的是哪个 Xcode。2026-11-10 起本机只有 Xcode-beta 27.3，`xcode-select` 已指向它，直接 `xcodebuild` 即可。使用新 Apple API 前用 `xcrun --show-sdk-path` 定位 SDK，核对 `.swiftinterface`。
- **运行**：在 Xcode 里构建运行（仓库里没有构建脚本）。
- **单元测试**：Swift Testing（`import Testing`）。`xcodebuild test -project 剧本工作室.xcodeproj -scheme StoryMentor -only-testing:StoryMentorTests/... -destination 'platform=macOS'`。测试宿主就是应用本身，跑的时候会开窗口，别去点。`LibraryLongTextBenchmark` 是长文性能基准，平时跳过。

## 顶层模式

`ScreenplayPlanningMode`（`ScreenplayPlanningWorkspace.swift`），⌘⌥1 / 2：
1. **正文（`.script`，存储值 `"剧本"`）**：剧本编辑器（Fountain / Final Draft 体系），单栏、双栏对照、纸面缩放、打字机模式、节拍条（`ScriptBeatBar`）。
2. **节拍板（`.plan`，存储值 `"节拍规划"`）**：Final Draft 式卡片板（`ScreenplayBeatBoard`）与按集的大纲时间线（`ScreenplayEpisodeTimeline`，固定行高，`ScreenplayTimelineLayout`）。

存储值是历史遗留，别改：`stored(_:)` 把旧的 `"节拍板"`（已删的资料页，`legacyMaterialPage`）和 `"阴阳八卦"`（已删的故事页）映射到节拍板，`"并排"` 映射到正文。

导入原稿只往正文里放（`ScriptIntake.importText`，正文为空时按集号分集；FDX 走 `importFinalDraft`），不再拆成资料。

**资料只剩数据层**：旧项目里的资料卡（带 `templateArea` 的节拍、`WorkshopStore` 的卡）照常读写和迁移（`synchronizeWorkshop`、`retireLocks`、版本历史），但界面上不显示——节拍板只画 `templateArea == nil` 的卡。`addTemplate` 现在只有测试在用，用来造资料卡测迁移。

## 必须保持的行为准则

- **正文绝对权威**：正文是作者的绝对权威内容，离线可写、保存和导出；每次改动一步原生撤销。
- **不再加 AI**：不要把模型调用、提示词、API key、「试一笔」「看一眼」「整理」这类功能加回来，除非作者明确要求。
- **数据与迁移安全**：
  - SwiftData schema 不变；存档里的旧字段（锁定版本 `WorkshopLockVersion`、`directionDecisions`、`CreativeStoryMaterial` 等）照常解码，不能删。
  - 旧项目里 AI 时代留下的文件（`planning/story-journey.json`、`planning/bagua-ritual.json`、`story-digests/`、资料试稿记录等）留在磁盘上，不读也不删。删分集时 `StoryEpisodeStore.delete` 仍把那一集的 `story-digests/<id>.json` 一起移进备份文件夹。
  - 旧版本可以锁定资料卡；现在打开时由 `retireLocks` 退掉锁，原文留作版本历史。
  - 不要在代码清理时删除应用的数据目录；保证开发版与安装版在共享环境下的数据稳定性。
- **作品框架**（`WorkFrame`，`frame.json`）：类型与基调、时代与世界、集数、每集篇幅，只由作者写。编辑表单 `WorkFrameForm` 目前没有挂在界面上。
- **编译规范**：大视图拆成独立结构体，禁止在单个 View body 里堆巨型推导闭包，避免 Swift 编译器超时。

## 恢复点

去 AI 之前的完整版本是提交 `89b47829`（含故事页、八卦戏理、全部 AI 服务）；旧的 Final Draft 式节拍板取自 `fa946a82`。
