# 剧本工作室 · 代码与数据

## 代码地图（`StoryMentor/`）

| 位置 | 内容 |
| --- | --- |
| `App/` | 应用入口、菜单命令（创作、剧本、工作区）、运行时与产品标识 |
| `Models/` | SwiftData 模型、剧本元素与样式、节拍板与大纲（`ScreenplayStoryPlan`：泳道 `ScreenplayOutlineLane`、卡片在大纲上的位置 `ScreenplayTimelineSlot.start`/`length`、颜色 `ScreenplayBeatColor`）、资料五组与请求快照（`StoryMaterial`）、正文整理（`StoryDigest`）、候选与创作记录模型、工作坊旧模型 |
| `AI/` | 模型客户端、网页桥、提示组装（`PromptAssembler`）、创作上下文预算（`CreativeWritingContext`）、设置存储 |
| `Services/CreativeSession/` | 一个文档上的创作会话：范围捕获、请求、手改、候选与元素草稿存储、原生采用提交 |
| `Services/Authoring/` | `ProposalProjection`：试稿投影、差异块、元素偏移映射 |
| `Services/` | 文本工具（查找、改名、报告、格式检查、行级对比 `ScreenplayTextTools`）、打印版渲染与分页（`ScreenplayPrintRenderer`）、试稿程序校验（`CreativeOutputChecks`）、Fountain 解析与格式化、FDX、版本存储、项目持久化、导出、故事记忆、资料快照（`StoryMaterialCatalog`）、资料版本（`MaterialHistoryStore`）、资料试写（`MaterialWritingService`、`MaterialTrialSession`）、正文整理（`StoryDigestService`、`StoryDigestCoordinator`）、导入原稿读进资料（`ScriptMaterialImport`；`ScriptIntake` 读文件、拆集、放进空白正文）、分集增删改号（`StoryEpisodeStore`）、旧工作坊服务 |
| `Views/Screenplay/` | 工具面板与宿主（`ScreenplayToolSheets`，菜单命令 `ScreenplayCommand`）、分屏与概览（`ScreenplayViewModes`）、剧本编辑器（`FountainTextEditor`、纸面布局与几何、纸张颜色与颜色面板 `ScreenplayPaperColor`；Tab/Return 规则、智能输入和浮动选择面板在 `ScreenplaySmartType`）、主编辑页、资料目录、资料纸面（`ScreenplayPlanningDetail`、`MaterialTextView`）与正文整理界面、节拍板（`ScreenplayBeatBoard`，网格 `ScreenplayBeatBoardLayout`）、大纲编辑器（`ScreenplayEpisodeTimeline`：尺寸 `ScreenplayTimelineLayout`、配色 `ScreenplayPlanningPalette`，正文行的场景页数 `ScreenplayOutlineScript`） |
| `Views/Authoring/` | 试一笔输入条、试稿操作条、`AuthoringDesk` 展示状态 |
| `Views/Creative/`、`Views/Workspace/`、`Views/Settings/` | 依据与讨论、故事记忆、工作区与新建项目、设置 |

测试在 `StoryMentorTests/`，用 Swift Testing。真实视图流程测试在 `AuthoringPaperFlowTests`（预览模型、程序化输入）。

## 数据与恢复

- 正文的权威是 SwiftData 里的分集记录；候选、请求记录、作者决定、故事记忆、元素草稿、正文整理（`story-digests/`）、资料版本（`material-versions/<条目 ID>.json`）、暂放的资料试稿（`material-trials/`）等保存在每个项目自己的文件夹（`Application Support/…/Projects/<项目 ID>/`）。
- 采用流程：先保存待处理回执 → 重新核对来源与范围 → 原生替换事务 → 保存正文与版本快照 → 登记一次原生撤销 → 完成回执。失败会恢复编辑器，已提交而回执未存时按哈希恢复，不重复写入。
- 项目不用 git：采用候选前的快照和资料的各个版本只保存在应用的项目文件夹和版本快照里，不依赖外部版本库。
- 导入原稿时原文另存为 `research/source-original.md`（读入的原样）和 `research/source.md`（清理符号、按集拆分后的整理稿），文件名在 `research/source-name.txt`，导入结果在 `research/import-status.txt`。删除的分集在 `deleted-episodes/`。
- 正文与候选、元素草稿分别保存，不是同一个原子事务；跨集成组采用尚未实现，现在每次只能采用当前文档的一项连续修改。
- 旧项目的卡片与历史继续可读；以前的“讨论与候选”聊天记录在资料的“历史”里只读显示。旧规划工具（工作坊、分集生成）的代码还在，资料页已不再打开它；它们在项目没有保存规格时，隐含按 40 集、每集 90 秒、800 字处理，新项目的“前往任意一集”因此列出 1–40 集。

## 目录里的其他内容

- `script/`：构建、测试与网页运行时脚本。`script/browser-web/content.js` 是独立浏览器会话注入网页的脚本。
- `.build/`：本地构建与测试产物，可以删除；已移出 Git 跟踪，由根目录 `.gitignore` 忽略。

## 旧代码清理

- 已移除无入口的旧任务页、锁定工作台、项目总览、工作坊侧栏及旧资料汇总页；前五集结构化生成、整剧初稿、关系图、全剧自动修订和旧事实台账等孤立服务及其专用测试也已移除。
- 当前仍使用的 `WorkshopAddMenu` 放在同名文件中；无调用入口的旧分集生成弹窗已移除，讨论界面的分集生成入口及共享服务仍保留（旧的 `ScriptCollaborationSheet` 与正文页“修订所选”已随菜单一起移除）。工作区的 `StudioSection` 收归 `WorkspaceView.swift`，只保留正文与工作坊状态。
- 旧项目读取和迁移、共享导入导出、当前协作服务仍保留；本次清理没有删除应用数据目录中的历史文件。共享提示上下文的回归测试从旧修订测试迁入 `LockedContextTests`。
