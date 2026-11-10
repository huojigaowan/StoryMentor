# 剧本工作室

macOS 原生故事与剧本写作应用，SwiftUI + AppKit / TextKit 2，SwiftData 持久化。
两页：**【正文】**（原稿撰写）与 **【故事】**（主故事设计）。
作者写正文、判故事；AI 负责问、落戏、把牌摊开——不替作者决定剧情，不判好坏。

## 开发入口与工具链

- **工程**：`剧本工作室.xcodeproj`；scheme：`StoryMentor`。Swift 6，严格并发 `complete`，默认 MainActor；源码按文件夹加入目标。
- **工具链**：先 `ls -d /Applications/Xcode*.app` 看装的是哪个 Xcode。2026-11-10 起本机只有 Xcode-beta 27.3，`xcode-select` 已指向它，直接 `xcodebuild` 即可。使用新 Apple API 前用 `xcrun --show-sdk-path` 定位 SDK，核对 `.swiftinterface`。
- **运行**：在 Xcode 里构建运行（仓库里没有构建脚本）。
- **单元测试**：Swift Testing（`import Testing`）。`xcodebuild test -project 剧本工作室.xcodeproj -scheme StoryMentor -only-testing:StoryMentorTests/... -destination 'platform=macOS'`。测试宿主就是应用本身，跑的时候会开窗口，别去点。
- **真模型实测**：`StoryMentorTests/StoryJourneyLiveTests.swift`，各有环境变量开关（经 xcodebuild 传要加 `TEST_RUNNER_` 前缀，如 `TEST_RUNNER_STORYMENTOR_LIVE_JOURNEY_WALK=1`）。key 取 `DEEPSEEK_API_KEY` 或沙盒里的 Debug key 文件。只用 `deepseek-flash`、不开推理。
- **界面自查**：Xcode MCP 的 `RenderPreview`，`StoryJourneyWorkspace.swift` 末尾有两个 `#Preview`。

## 顶层模式

`ScreenplayPlanningMode`（`ScreenplayPlanningWorkspace.swift`）：
1. **正文（`.script`，⌘⌥1）**：剧本编辑器（Fountain / Final Draft 体系），单栏、双栏对照、纸面缩放、打字机模式、节拍条（`ScriptBeatBar`）。
2. **故事（`.bagua`，⌘⌥2）**：`StoryJourneyWorkspace`。枚举名与存储值沿用旧的 `"阴阳八卦"`，旧偏好照常打开；`stored(_:)` 仍把 `"节拍板"` 等旧值映射过来。

## 故事页：一回合一屏

左边是「你的戏」（故事线，就是故事本身），右边是这一回合。代码前缀 `StoryJourney`，存档 `planning/story-journey.json`（`StoryJourneyStore`，字段一律可选解码）。

- **七关**（`StoryJourneyStage`）：讲谁 → 他要什么 → 他活在哪 → 身边的人 → 一步一步 → 收场 → 一集一集。步数不固定，何时收场由作者定。
- **一回合**：本地题库问一句作者亲眼见过的真事（`StoryJourneyQuestions`，不调模型，可「换一问」）→ 作者答 → 出戏 → 牌摊开 → 作者点「落定」或再答一句「换一个」。
- **作者判，AI 不判**：状态只有 empty / drafted / shown / settled（`StoryJourneyState`），只有作者能落定。盲猜观众的猜测、局面变没变、近了远了、前面有没有来路，都只是摆出来的牌。实测过（deepseek-flash）：让模型当裁判分不出好坏，别再把它们做成关卡。
- **盲是程序裁的**：盲猜的请求只装 `StoryJourneyRecord.seen(for:)`，这一处和之后的字不进请求；分集时后面还没演到的各步也不给模型看。不靠提示词让模型装作没看见。
- **一步戏出两版**（`draftRival`）：走不同的路，作者二选一；挑中的再摊牌。
- **本地检查**（`StoryJourneyChecks`，出戏后自动查，违规只重出一次）：照抄作者真事原话 12 字以上；又用上前面三步以上反复出现的词（人名、作者落定的世界里的地方与东西不算）。
- **落定的事实模型改不了**：分集时，作者落定的那一步原文由程序放进这一批最后一集的交锋，钩子放进收尾；模型只写怎么走到那儿。
- **程序盯着的**：连着三步「近了」，下一步要求让他丢点什么（`runsTooSmooth`）；收场的「拿到了没有、交出了什么」只由作者定；没写类型不出戏，「他活在哪」没写时代不出。
- **来自你说的**：每处可带 `from`，逐字引用作者的话，`StoryJourneyService.verified` 核对得上才显示。
- **可改、可拖**：落出来的每一栏点进去直接改（`editJourneyLine`），改过摊的牌作废；形状条每步五格，作者自己定他离要的东西多远（`distance`）。
- **不卡作者**：出戏最多等 300 秒、摊牌 180 秒（`journeyTimed`），有取消；观众还在猜时照样能落定。应用实际常走 Gemini 网页版，一次调用可能几分钟，也可能不回话。
- **分集与写入**：按作品框架的集数把各步（含收场）分给各集，挨着的、演同一步的几集一批（`StoryJourneyAllocation.batches`），一批一回合。「写入各集大纲」沿用 `BaguaAdoptionLedger`：只改故事页写过、作者没动过的卡，一句话梗概只写空着的；经 `change {}`，一步撤销。
- **回到正文**：写正文的请求带 `storyJourney`（`CreativeWritingContextBuilder.buildJourneyPayload`，只带作者落定的）；节拍条左侧 `StoryJourneyPlacementPill` 显示本集演的是第几步，点一下回故事页；「看一眼」的「大纲」座位对照故事页的本集梗概（`glanceJourney`）。没有故事页存档的旧项目仍读八卦存档。
- **没接界面的**：`journeyAsk`（AI 按局面当场问）已写已测，flash 上会重复、会把剧情塞进问句，作者选了只用固定题。
- **已知的窄处**：整套设计假定「一个人想要一样东西、拿不到」。主题先行、不靠冲突的故事它装不下；这是作者提出、尚未动手的方向。

## 旧的八卦戏理（保留，不再有入口）

代码与 `planning/bagua-ritual.json` 都在，页面 `ScreenplayYinYangBaguaWorkspace` 不再挂载。旧项目的正文页仍会读它（位置条、看一眼、试一笔的 `baguaRitual`）。下面这一节是它的说明，改动旧代码时用得上。

### 八卦戏理：起卦演算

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
- **主故事设计在故事页**：结构由一步接一步长出来，不引入西方机械化教条表格，不恢复「AI 出 N 个方向给作者挑」、共创面板与抽约束牌底栏，界面上不出现卦名。
- **Langer 专注（Mindfulness）与心流守则**：所有 AI 回复须经 Ellen J. Langer mindfulness 检查且简洁扼要，由 `MindfulWritingPolicy` 经 `StoryAITask.instruction` 注入。不得替作者决定人物命运，不打分，不贴好坏标签。
- **「看一眼」（Glance）守则**：
  - 看什么（全局、单卡、连线、分集大纲、正文选段）× 从哪里看（随它挑、导演/演员/剪辑视角、市场/心理/神话原型、自创视角）。
  - 落在作者原话（程序核对引用，正文引文可「找到它」）或表明没核对过的现实与市场参照；不替作者做主观剧情决断。
- **作品框架**（`WorkFrame`，`frame.json`）：类型与基调、时代与世界、集数、每集篇幅，只由作者写，程序不猜。试一笔与资料试写没有类型不发（`WorkFrame.missingGenre`）。写的地方：八卦页顶部（`BaguaFrameSection` / `WorkFrameForm`），以及试一笔输入条下方，缺类型时就地写（`StrokeFrameRow`）。改框架经 `WorkFrameStore.update`。
- **数据与迁移安全**：保留旧项目读取与迁移能力，不要在代码清理时删除应用的数据目录；保证开发版与安装版在共享环境下的数据稳定性。
