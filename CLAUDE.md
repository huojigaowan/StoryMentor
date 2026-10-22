# 剧本工作室

macOS 原生故事与剧本写作应用，SwiftUI + AppKit / TextKit 2，SwiftData 持久化。
主体由两大核心极统领：**【正文（原稿撰写）】** 与 **【八卦戏理（主故事设计）】**。
作者写正文；AI 负责东方戏理推演与客观“看一眼”——提供关于这部戏的新信息与结构对照，不写正文，不替作者决定剧情。

## 开发入口与工具链

- **工程**：`剧本工作室.xcodeproj`；scheme：`StoryMentor`。Swift 6，严格并发 `complete`，默认 MainActor；源码按文件夹加入目标。
- **本机工具链**：Xcode 27.2 / macOS 27.2。使用新 Apple API 前先用 `xcrun --show-sdk-path` 定位本机 SDK，核对对应框架的 `.swiftinterface`。
- **构建脚本**：
  - `./script/build_and_run.sh`：Debug 增量构建，在项目 `.build/` 中运行，不替换 `/Applications` 的版本。
  - `./script/build_and_run.sh --debug`：Debug 增量构建后进入 LLDB。
  - `./script/build_and_run.sh --release`：Release 全量构建、签名、安装并启动。
  - `./script/build_and_run.sh --install`：同样的 Release 安装流程，但不启动。
  - `./script/build_and_run.sh --dry-run [模式]`：只查看配置、构建动作与运行位置，无构建和安装副作用。
- **单元测试**：使用 Swift Testing（`import Testing`）。通过 `xcodebuild test -scheme StoryMentor -only-testing:StoryMentorTests/... -destination 'platform=macOS'` 执行。

## 顶层模式体系（核心两大极）

顶层规划模式由 `ScreenplayPlanningMode` 统一管理，已彻底移除独立的西方节拍板页面，全面以八卦戏理作为主故事设计功能区域：
1. **正文（`.script`）**：
   - 沉浸式剧本编辑器（Fountain / Final Draft 体系），支持单栏聚焦、水平/垂直双栏对照分屏、纸面缩放、打字机模式、折目条指示（`ScriptBeatBar`）。
   - 快捷键：`⌘⌥1`。
2. **八卦戏理（`.bagua`）**：
   - 全功能主故事设计与推演大殿。融合李渔《闲情偶寄》（立主脑、密针线、减头绪、设波澜）与《易经》阴阳生克体系。
   - 涵盖四大核心设计维度：**立主脑**（主题冲突）、**生旦谱**（角色网络）、**周天折**（八折大纲）、**排场录**（分集节拍）。
   - 快捷键：`⌘⌥2`。
3. **数据向下兼容**：
   - `ScreenplayPlanningMode.stored(_ raw:)` 自动将历史存档中的 `"节拍板"`、`"节拍规划"`、`"并排"` 等平滑映射至 `.bagua`，杜绝任何崩溃或空状态。

## 八卦戏理：起卦演算（主故事设计）

八卦页（`ScreenplayYinYangBaguaWorkspace`）：左边周天罗盘（`BaguaRitualCompass`），右边固定详情栏（`BaguaRitualInspector`）。
**不靠悬停浮层给结果**：鼠标只做聚光，点选卦位，详情固定显示在右侧，读完不会被鼠标带走。

八道工序（`BaguaRitualStage`）：起卦在本地算，其余每道一次模型调用；前一道的成果是后一道的输入，可单独重推，也可退回去改问卦的回答。

- **每道之前先问作者**（`BaguaStageBriefCard`）：解卦往后，「下一步」只走到那一道的问卡，点「按这些推演」才调模型。问卡上有作品框架里这一道要用的几栏（立世界的时代；排场录的集数、篇幅；分集纪的集数、收场）、程序写定的几问（`BaguaRitualStage.briefQuestions`）、「你的想法」，以及「让 AI 问我几句」（`baguaStageAsk`，点了才调，最多三问，答过的追问留着）。都可以不答，只有立世界要先有时代。
- 作者的话存在 `BaguaRitualRecord.briefs`（键为 `stage.key`，可选解码），换卦不清；作为 `authorBriefs` 送给这一道及之后各道（`BaguaRitualService.briefsJSON(upTo:)`）。名字、人物、画面原样用上；与程序算定的卦象冲突时卦象不动。

1. **问卦**（`baguaInquiry`）：作者先写「所问何事」，AI 像卜者问事，问五问（用神、所求、所惧、所恃、时位），每问三个真正不同的选项，也可自己写。时代与世界不在这里问。
2. **起卦**：本地大衍筮法（`BaguaDivination`，分二挂一揲四归奇、十八变、六七八九）。种子只用「所问何事」与五问的回答，一句话不入种；同一问同一卦。得本卦、变卦、互卦、错卦、综卦、动爻与当位得中应。
3. **解卦**（`baguaOracle`）：读象立主脑（一人一事），定用神、忌神、原神，断势（通塞险明进退）不断吉凶。引《易》只许引大象表（`BaguaDaXiang`，64 句，依维基文库逐句核对）里的原句；表外的引文记进 `unverifiedQuotes`，详情栏注明「未核对」。
4. **立世界**（`baguaWorld`，`BaguaWorld`）：三才。天：大势、时限、八折各一个时点。地：3–5 处地点与物件，按说卦类象取象。人：规矩（违者付什么）与两方势力（本卦、错卦对待）。时代与地域由作者写在作品框架的「时代与世界」里，没写之前推不了；AI 不替作者定时代。
5. **生旦谱**（`baguaPersonas`）：以用神为中心排人物，行当只作本色。六亲位（原神、忌神、仇神、泄神、比肩）由程序按五行算定（`BaguaYongShen.relation`），不用模型给的；人物之间的生克（`BaguaPersonaBond.web`）也由程序算。
6. **周天折**（`baguaArc`）：《说卦传》「帝出乎震」一圈八折（震巽离坤兑乾坎艮），卦与次序由程序定死，配节气与十二消息卦（大壮→乾→姤→否→观→坤→复→泰）。程序给每折附定象（`BaguaZhouTian.anchors`）：
   - 首折取本卦，末折取变卦；六爻安静时末折写作「回到原处，而人已变」。
   - 四、五两折是互卦。
   - 动爻所落的折（初1 二2 三4 四5 五6 上8）是换气重镇。
   - 主爻依朱熹《考变占》（`BaguaCast.governing`）。
7. **排场录**（`baguaStaging`）：出目排场，冷热相间，出出立关目。只作分集纪的底稿，不写进计划。
8. **分集纪**（`baguaEpisodes`）：集归何折由程序定（`BaguaZhouTian.episodeFoldSpans`）。集数不少于八，八折均分，余数从第一折起各多一集；不足八，就把八折连续切给各集。
   - 集数超过 12 时按折分批推演，每批带上前面各集的收尾。
   - 「从第 N 集起重推」：之前的集为定局，已写正文的以正文结尾为准。

- **结局形态**（`BaguaEndingMode`）：按作品框架自动。最后一集（电影即第 1 集）用大收煞：「无包括之痕，而有团圆之趣」，收拢的是结构，不定人物命运。其余各集留扣。作者可以把收场改成留扣（`endingOverride`），留给续集或下一季。
- **写入规则**（`BaguaAdoptionLedger`，存在 `BaguaRitualRecord.adoption`）：账本记着每个目标对应的卡，以及八卦上次写进去的字。
  - 再写时，字仍是八卦上次写的，才更新；作者改过的跳过，并在详情栏列出；卡没了就新建。全部经 `change {}`，一步撤销。
  - 主脑写进一句话卡下方的「主脑：……」一行，作者的原句不动。
  - 分集纪只改八卦建过的卡；logline 只写空着的，或仍是八卦上次写的。
  - 把作者的卡读给 AI 时，排除八卦写的卡。
- **立世界写进资料**：地点、物件、规矩、世界、时间线写成带类型的计划卡（`templateAreaRaw`）。`StoryMaterialCatalog` 把它们当作 `.current` 资料发给正文 AI。不经 WorkshopStore。
- **详情栏可改**（`BaguaRitualEditableRows.swift`）：人物、八折、分集、世界每一条都能直接改。改过的标「作者改过」，重推时原样留着；0.8 秒防抖，失焦时也存盘。
- **正文回流**：
  - 正文页节拍条左侧的位置条（`BaguaPlacementPill`）显示本集在第几折、何卦；点一下回八卦页，选中那一卦。
  - 人物行显示正文里出场的集（`BaguaCastingIndex`）。只认人物提示行上一字不差的名字。
  - 罗盘每折显示其下各集写到哪：没字、动笔、到篇幅。
  - 看一眼新增「八卦」视角（`GlanceVantage.bagua`），只对着一集看，对照本集梗概与作者的字。
- 易理底座在 `BaguaRitualPrompt.doctrine`，各道工序共用：卦德、京房八宫五行、先天对待与后天流行、爻位、互错综变、消息卦、周天本义，以及【动人】一节（要的与怕失去的撞在一处、情绪交给画面与物件、钩子是观众心里关乎人的问题；只是写法，不评好坏）。**卦象、六亲、动爻落折、集归何折由程序算定，模型只读象落戏，不得另立。**
- 演算随项目落盘：`BaguaRitualStore`（`planning/bagua-ritual.json`）。新字段一律可选解码，旧存档照常打开。
- 编译规范：详情栏各区与小行拆成独立结构体，禁止在单个 View body 里堆巨型推导闭包，避免 Swift 编译器超时。

## 必须保持的行为准则

- **正文绝对权威**：正文是作者的绝对权威内容，离线仍可写、保存和导出。AI 的字只在作者点了以后才上纸（正文页的替换胶囊、补一行动作、接着写、核对后的改法），每次一步原生撤销，上纸前核对那几个字没变；不在后台改正式稿。
- **主故事设计聚焦八卦**：故事的结构设计、人物谱系、情节时序全面依托八卦戏理推演展开，不引入西方机械化教条表格，不恢复已被废弃的共创垃圾面板与抽约束牌底栏。
- **Langer 专注（Mindfulness）与心流守则**：所有 AI 回复须经 Ellen J. Langer mindfulness 检查且简洁扼要，由 `MindfulWritingPolicy` 经 `StoryAITask.instruction` 注入。不得替作者决定人物命运，不打分，不贴好坏标签。
- **「看一眼」（Glance）守则**：
  - 看什么（全局、单卡、连线、分集大纲、正文选段）× 从哪里看（随它挑、导演/演员/剪辑视角、市场/心理/神话原型、自创视角）。
  - 落在作者原话（程序核对引用，正文引文可「找到它」）或表明没核对过的现实与市场参照；不替作者做主观剧情决断。
- **作品框架**（`WorkFrame`，`frame.json`）：类型与基调、时代与世界、集数、每集篇幅，只由作者写，程序不猜。试一笔与资料试写没有类型不发（`WorkFrame.missingGenre`）。写的地方：八卦页顶部（`BaguaFrameSection` / `WorkFrameForm`），以及试一笔输入条下方，缺类型时就地写（`StrokeFrameRow`）。改框架经 `WorkFrameStore.update`。
- **数据与迁移安全**：保留旧项目读取与迁移能力，不要在代码清理时删除应用的数据目录；保证开发版与安装版在共享环境下的数据稳定性。
