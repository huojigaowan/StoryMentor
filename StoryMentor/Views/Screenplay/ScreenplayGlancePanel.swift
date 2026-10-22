import SwiftUI

/// A card's group under the way 换个分法 shows on the board.
struct ScreenplayGroupMark: Equatable {
    let index: Int
    let label: String

    static let colors: [Color] = [.orange, .blue, .green, .purple]
    static func color(_ index: Int) -> Color { colors[index % colors.count] }
    var color: Color { Self.color(index) }

    static let beatColors: [ScreenplayBeatColor] = [.orange, .blue, .green, .purple]
    static func beatColor(_ index: Int) -> ScreenplayBeatColor {
        beatColors[index % beatColors.count]
    }
}

/// The places 看一眼 can look from, as menu items: a few of the model's
/// choosing, one the model finds for itself after reading, a character, an
/// audience, another episode, someone on the crew (the actor, the camera,
/// the editor and the sound on the 正文 only), a field of knowledge, a place
/// the model found before, or a place the author writes.
struct GlanceSeatItems: View {
    let controller: ScreenplayPlanningController
    let scope: GlanceScope
    /// Runs the look; nil lets the model pick.
    let look: (GlanceSeat?) -> Void

    var body: some View {
        Button("随它挑几个位置") { look(nil) }
        Button("让它自己找一个新位置") { look(.coined) }
        Divider()
        Menu("人物") {
            if controller.glanceCast.isEmpty {
                Text("正文里还没有人物上场")
            }
            ForEach(controller.glanceCast, id: \.self) { name in
                Button(name) { look(.character(name)) }
            }
        }
        Menu("观众") {
            ForEach(GlanceAudience.allCases, id: \.self) { audience in
                Button(audience.title) { look(.audience(audience)) }
            }
        }
        let episodes = controller.glanceEpisodes(besides: scope)
        Menu("另一集") {
            if episodes.isEmpty { Text("还没有别的集") }
            ForEach(episodes, id: \.self) { number in
                Button("第\(number)集") { look(.episode(number)) }
            }
        }
        ForEach(GlanceVantage.Group.allCases, id: \.self) { group in
            Menu(group.title) {
                ForEach(GlanceVantage.allCases.filter { $0.group == group }, id: \.self) { vantage in
                    if GlanceSeat.vantage(vantage).allowed(in: scope) {
                        Button(vantage.menuTitle) { look(.vantage(vantage)) }
                    }
                }
            }
        }
        let found = controller.glances.foundSeats
        if !found.isEmpty {
            Menu("它找过的位置") {
                ForEach(found, id: \.self) { name in
                    Button(name) { look(.custom(name)) }
                }
            }
        }
        Divider()
        Button("自己写一个位置…") { controller.askCustomSeat(for: scope) }
    }
}

/// 看一眼 beside the board or the paper: a look's new information, each item
/// on the author's own words, under what was looked at and where from. The
/// author keeps one as a 发现 card, answers the question with a card of
/// their own, notes an item (知道了), or says it does not fit this story.
/// Nothing on the board or the paper changes unless the author does it.
struct ScreenplayGlancePanel: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var showsEarlier = false
    @State private var customSeat = ""
    @FocusState private var writingSeat: Bool
    @AppStorage(ScreenplayPlanningMode.storageKey) private var modeRaw = ScreenplayPlanningMode.script.rawValue

    private var glances: BoardGlanceSession { controller.glances }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("看一眼", systemImage: "sparkles").interfaceFont(.headline)
                    .help("AI 从你以外的位置看你写的东西，给几条不同种类的新信息，都落在你写的字上；不替你决定故事，不改卡片和正文。")
                Spacer(minLength: 8)
                Button { controller.closeMaterialPanel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起（⌥⌘I）")
                    .accessibilityLabel("收起看一眼")
            }
            .padding(.horizontal, 14).interfaceMinHeight(40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    actions
                    if let look = glances.shown {
                        header(look)
                        ForEach(ordered(look)) { item in
                            ScreenplayGlanceItemView(item: item, look: look, controller: controller)
                        }
                    }
                    earlier
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
        .onAppear { controller.refreshCast() }
        .accessibilityIdentifier("screenplay.glance")
    }

    /// The 正文 page is in front: what the toolbar's 看一眼 cannot choose, chosen here.
    private var onScript: Bool { !ScreenplayPlanningMode.stored(modeRaw).hidesScript }

    /// The scope the panel looks at again: the look on show, or else the
    /// 正文 at the caret on the 正文 page and the whole board on the board.
    private var scope: GlanceScope {
        glances.customSeatScope ?? glances.shown?.scope ?? (onScript ? .manuscript(controller.defaultReach) : .board)
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if glances.sending == .glance {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在看" + (glances.sendingTitle.map { "：" + $0 } ?? "…"))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Button("停止") { glances.stop() }
                        .help("停止（⌘.）")
                }
            } else {
                HStack(spacing: 8) {
                    Menu {
                        GlanceSeatItems(controller: controller, scope: scope) { seat in
                            controller.glance(scope, from: seat, settings: aiSettings)
                        }
                    } label: {
                        Text(glances.latest == nil ? "看一眼" : "换个位置再看")
                    } primaryAction: {
                        controller.glance(scope, settings: aiSettings)
                    }
                    .fixedSize()
                    .disabled(glances.isSending)
                    .help(glances.isSending ? "正在换个分法" : "点一下：随它挑几个位置再看一次；箭头里选从哪里看")
                    if onScript {
                        Menu("看正文") {
                            ForEach(GlanceReach.allCases, id: \.self) { reach in
                                if reach != .selection || controller.session.selection.length > 0 {
                                    Menu("看" + reach.title) {
                                        GlanceSeatItems(controller: controller, scope: .manuscript(reach)) { seat in
                                            controller.glance(.manuscript(reach), from: seat, settings: aiSettings)
                                        }
                                    }
                                }
                            }
                        }
                        .fixedSize()
                        .disabled(glances.isSending)
                        .help("看所选文字、这一场或本集，再选从哪里看")
                    }
                    let changed = controller.cardsChangedSinceGlance()
                    if changed > 0, scope == .board {
                        Text("上次看整块板之后，你写了或改了 \(changed) 张卡")
                            .interfaceFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if let asked = glances.customSeatScope {
                HStack(spacing: 6) {
                    TextField("从哪里看，如：十年后的林舟", text: $customSeat)
                        .textFieldStyle(.roundedBorder)
                        .focused($writingSeat)
                        .onSubmit { lookFromCustomSeat(asked) }
                        .accessibilityLabel("自己写的位置")
                    Button("看") { lookFromCustomSeat(asked) }
                        .disabled(customSeat.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || glances.isSending)
                    Button("取消") { glances.customSeatScope = nil }
                        .buttonStyle(.borderless)
                }
                .onAppear { writingSeat = true }
            }
            if glances.latest == nil, !glances.isSending, glances.error == nil {
                Text("看一眼：选看什么——整块板、一张卡、一条连线、一集大纲，或正文里的一段——再选从哪里看：某个人物、某种观众、另一集、剧组里的人、一门知识，或者随它挑，也可以让它读完以后自己找一个新位置。AI 给几条不同种类的新信息，每次还会自己起名一两个新类别，每条都引你写的字；想留下的，放上节拍板。")
                    .interfaceFont(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let error = glances.error {
                Text(error)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if let problem = glances.storageProblem {
                Text(problem)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func header(_ look: BoardGlance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(Self.title(of: look))
                .interfaceFont(.system(size: 12, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if look.isFromCoinedSeat {
                Text("这个位置是它读完以后自己找的" + (look.seatWhy.map { "：" + $0 } ?? "。"))
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text(look.createdAt.formatted(date: .abbreviated, time: .shortened))
                if look.id != glances.latest?.id {
                    Button("回到最新一次") { glances.shownLookID = nil }
                        .buttonStyle(.borderless)
                }
            }
            .interfaceFont(.caption2)
            .foregroundStyle(.tertiary)
        }
    }

    @ViewBuilder private var earlier: some View {
        let shownID = glances.shown?.id
        let others = glances.glances.filter { $0.id != shownID }
        if !others.isEmpty {
            DisclosureGroup("之前 \(others.count) 次", isExpanded: $showsEarlier) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(others.reversed()) { look in
                        Button {
                            glances.shownLookID = look.id
                        } label: {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(Self.title(of: look))
                                    .lineLimit(1)
                                Text(look.createdAt.formatted(date: .abbreviated, time: .shortened) + " · \(look.items.count) 条")
                                    .foregroundStyle(.tertiary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("在这里看这一次")
                    }
                }
                .padding(.top, 6)
            }
            .interfaceFont(.caption)
            .foregroundStyle(.secondary)
        }
    }

    /// 看：「车站」 · 从：十年后的邮差（它找的） · 按：钱的流向
    static func title(of look: BoardGlance) -> String {
        "看：\(look.subjectTitle) · 从：" + (look.seat ?? "随它挑") + (look.isFromCoinedSeat ? "（它找的）" : "")
            + (look.kindFocus.map { " · 按：" + $0 } ?? "")
    }

    private func lookFromCustomSeat(_ scope: GlanceScope) {
        let words = customSeat.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !glances.isSending else { return }
        glances.customSeatScope = nil
        customSeat = ""
        controller.glance(scope, from: .custom(words), settings: aiSettings)
    }

    /// Open items first, those on the card the author came from before the
    /// rest; then the kept ones, then those noted or set aside.
    private func ordered(_ look: BoardGlance) -> [BoardGlanceItem] {
        let focus = glances.focusCardID
        func rank(_ item: BoardGlanceItem) -> Int {
            if controller.isOpen(item) { return item.quotes.contains { $0.cardID != nil && $0.cardID == focus } ? 0 : 1 }
            return item.status == .kept ? 2 : 3
        }
        return look.items.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }
            .map(\.element)
    }
}

/// One item: its kind (and whose eyes), the sentence, and the words it
/// stands on one click away. 放上节拍板 makes it a 发现 card beside them; a
/// question has room for the author's answer, which becomes their own card.
struct ScreenplayGlanceItemView: View {
    let item: BoardGlanceItem
    let look: BoardGlance
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var showsMore = false
    @State private var answer = ""
    @State private var notFound: String?
    @FocusState private var answering: Bool

    var body: some View {
        let open = controller.isOpen(item)
        let card = controller.discoveryCard(of: item)
        VStack(alignment: .leading, spacing: 6) {
            if let card {
                HStack(spacing: 8) {
                    caption("已放上节拍板")
                    Button("找到这张卡") { controller.reveal(card) }
                        .buttonStyle(.borderless)
                        .interfaceFont(.caption)
                }
            } else if item.status == .setAside {
                caption("你标了：有道理，但不适合这个故事")
            }
            if item.kind == .coined, look.kindFocus == nil {
                caption("它自己起名的新类别")
            }
            Text("\(Text(item.heading + "：").foregroundStyle(.tint))\(item.text)")
                .interfaceFont(.system(size: 13, weight: item.kind == .question ? .semibold : .regular))
                .fixedSize(horizontal: false, vertical: true)
            if item.isUnchecked {
                caption("现实参照，没有核对过：用之前请自己查证")
            }
            if item.kind == .question, let step = item.planningStep {
                caption("前期规划 \(step.number)/\(GlancePlanningStep.allCases.count) · \(step.title)：只有你能定的那一部分")
                    .help(step.brief)
            }
            quotes
            if item.kind == .question, item.status != .setAside { answerRow }
            HStack(spacing: 10) {
                if open, controller.canKeep(item) {
                    Button("放上节拍板") { controller.keepGlanceItem(item) }
                        .help(item.anchorID == nil
                              ? "变成一张「发现」卡，放在本集的卡旁边；⌘Z 可以撤销"
                              : "变成一张「发现」卡，放在它说到的那张卡旁边，并连线过去；⌘Z 可以撤销")
                }
                Button(showsMore ? "收起" : "更多") { showsMore.toggle() }
                    .buttonStyle(.borderless)
                if item.kind == .coined, let name = item.kindName, item.status != .setAside {
                    Button("按这一类再看") {
                        controller.glance(look.scope ?? .board, kind: name, settings: aiSettings)
                    }
                    .buttonStyle(.borderless)
                    .disabled(controller.glances.isSending)
                    .help("同一处，只按「\(name)」这一类再看一次，给几条落在不同地方的")
                }
                if changedSince {
                    Text("这之后改过").foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                if open || item.status == .dismissed {
                    Button(item.status == .dismissed ? "重新显示" : "知道了") { controller.dismissGlanceItem(item) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(item.status == .dismissed ? "这一条重新出现在卡片上" : "看过了，不放上节拍板；卡片上不再提示这一条")
                }
                if card == nil {
                    Button(item.status == .setAside ? "收回“不适合”" : "不适合这个故事") { controller.setAsideGlanceItem(item) }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(item.status == .setAside
                              ? "这一条重新算数"
                              : "有道理，但不适合这个故事：之后看一眼不再从这个角度来")
                }
            }
            .interfaceFont(.caption2)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
        .opacity(open || card != nil ? 1 : 0.55)
    }

    /// The words it stands on: the first in a line, all of them under 更多,
    /// each with where it is and a way to find it.
    @ViewBuilder private var quotes: some View {
        if showsMore {
            ForEach(Array(item.quotes.enumerated()), id: \.offset) { _, quote in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text("「\(quote.words)」").foregroundStyle(.secondary)
                    caption(quote.isManuscript ? "在\(quote.cardTitle)" : "在「\(quote.cardTitle.isEmpty ? "未命名卡片" : quote.cardTitle)」上")
                    if quote.isManuscript {
                        Button("找到它") { notFound = controller.locate(quote, in: look) }
                            .buttonStyle(.borderless)
                            .interfaceFont(.caption)
                            .help("在正文里选中这一句")
                    } else if let id = quote.cardID, controller.plan.beats.contains(where: { $0.id == id }) {
                        Button("找到它") { controller.reveal(id) }
                            .buttonStyle(.borderless)
                            .interfaceFont(.caption)
                    }
                }
                .interfaceFont(.callout)
            }
            if let notFound {
                caption(notFound)
            }
        } else if let first = item.quotes.first {
            Text("因为写着「\(first.words)」" + (item.quotes.count > 1 ? " 等 \(item.quotes.count) 处" : ""))
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    /// The author's answer: a card of their own once written, with a way to it.
    @ViewBuilder private var answerRow: some View {
        if let answered = controller.answerCard(of: item) {
            HStack(spacing: 8) {
                caption("你的回答成了一张卡")
                Button("找到这张卡") { controller.reveal(answered) }
                    .buttonStyle(.borderless)
                    .interfaceFont(.caption)
            }
        } else {
            HStack(alignment: .top, spacing: 6) {
                TextField("用一张新卡回答：第一行是标题", text: $answer, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .focused($answering)
                    .onSubmit { place() }
                    .accessibilityLabel("回答看一眼的问题")
                Button("放上节拍板") { place() }
                    .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .help(item.anchorID == nil
                          ? "成为你自己的一张卡，放在本集的卡旁边；⌘Z 可以撤销"
                          : "成为你自己的一张卡，放在被问到的那张卡旁边，并从它连一条线过来；⌘Z 可以撤销")
            }
            .interfaceFont(.callout)
        }
    }

    private func place() {
        guard controller.answerGlanceQuestion(item, with: answer) != nil else { return }
        answer = ""
        answering = false
    }

    /// The card it stands on was changed after the look.
    private var changedSince: Bool {
        guard let id = item.anchorID, let beat = controller.plan.beats.first(where: { $0.id == id }) else { return false }
        return look.fingerprints[id.uuidString] != BoardGlanceBoard.fingerprint(controller.subjectCard(beat))
    }

    private func caption(_ text: String) -> some View {
        Text(text).interfaceFont(.caption).foregroundStyle(.secondary)
    }
}

/// 换个分法 beside the 节拍板: the board's cards divided another way than
/// 主题、人物、情节 and the lines between them. The way picked here shows on
/// the board while this is open; nothing moves, and closing it leaves the
/// board as it was.
struct ScreenplayRegroupPanel: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var axis = ""
    @State private var appliedWayID: UUID?

    private var glances: BoardGlanceSession { controller.glances }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("换个分法", systemImage: "rectangle.3.group").interfaceFont(.headline)
                Spacer(minLength: 8)
                Button { controller.closeMaterialPanel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起，节拍板恢复原样")
                    .accessibilityLabel("收起换个分法")
            }
            .padding(.horizontal, 14).interfaceMinHeight(40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("同一批卡片换一种分法分组看，旧的分法遮住的东西也许会露出来。只是看：卡片不动，收起这里，节拍板就恢复原样；若选定某种分法，可点右下角确认落实到节拍板。")
                        .interfaceFont(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    actions
                    let cards = controller.glanceCards().cards
                    ForEach(glances.ways.reversed()) { way in
                        wayView(way, cards: cards)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }
        }
        .accessibilityIdentifier("screenplay.regroup")
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            if glances.sending == .regroup {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("正在分…").foregroundStyle(.secondary)
                    Button("停止") { glances.stop() }
                }
            } else {
                HStack(spacing: 8) {
                    Button(glances.ways.isEmpty ? "换个分法" : "再换几种") { controller.regroup(settings: aiSettings) }
                        .disabled(glances.isSending)
                        .help(glances.isSending ? "正在看一眼" : "AI 给两三种新的分法；不移动卡片")
                    if controller.plan.premiseText != nil {
                        Button("按那句话分") { controller.regroupByPremise(settings: aiSettings) }
                            .disabled(glances.isSending)
                            .help("按每张卡和你写的「一句话」的关系分几组；不移动卡片，不评价哪组好")
                    }
                }
                HStack(spacing: 6) {
                    TextField("自己定一种分法，如：谁在说谎", text: $axis)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { divideByAxis() }
                        .accessibilityLabel("自己定的分法")
                    Button("按这个分") { divideByAxis() }
                        .disabled(axis.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || glances.isSending)
                }
            }
            if let error = glances.regroupError {
                Text(error)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if let problem = glances.storageProblem {
                Text(problem)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    private func divideByAxis() {
        let words = axis.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, !glances.isSending else { return }
        controller.regroup(axis: words, settings: aiSettings)
        axis = ""
    }

    private func wayView(_ way: BoardRegroupWay, cards: [BoardPushbackSubject.Card]) -> some View {
        let shown = glances.shownWayID == way.id
        let grouped = Set(way.groups.flatMap(\.cardIDs))
        let left = cards.filter { !grouped.contains($0.id) && $0.id != controller.premiseID }.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(way.name).interfaceFont(.system(size: 13, weight: .semibold))
                if way.isAuthors { Text("你定的").interfaceFont(.caption).foregroundStyle(.secondary) }
                Spacer(minLength: 0)
                Button(shown ? "不在板上看" : "在板上看") { glances.shownWayID = shown ? nil : way.id }
                    .buttonStyle(.borderless)
                    .interfaceFont(.caption)
            }
            if let note = way.note {
                Text(note)
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(Array(way.groups.enumerated()), id: \.offset) { index, group in
                groupView(group, index: index)
            }
            HStack(alignment: .center) {
                if left > 0 {
                    Text("没分进去的：\(left) 张")
                        .interfaceFont(.caption)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                if shown {
                    Button {
                        controller.applyRegroup(way)
                        appliedWayID = way.id
                    } label: {
                        if appliedWayID == way.id {
                            Label("已落实", systemImage: "checkmark")
                        } else {
                            Text("确认")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .help("落实这种分法：把各组的颜色应用到节拍板卡片上")
                    .accessibilityLabel("确认落实分法")
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(shown ? 0.9 : 0.5)))
        .overlay {
            if shown { RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 1) }
        }
    }

    private func groupView(_ group: BoardRegroupWay.Group, index: Int) -> some View {
        let beats = group.cardIDs.compactMap { id in controller.plan.beats.first { $0.id == id } }
        return VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(ScreenplayGroupMark.color(index)).frame(width: 8, height: 8)
                Text(group.label).interfaceFont(.system(size: 12, weight: .semibold))
                Text("\(beats.count) 张").interfaceFont(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
            if beats.isEmpty {
                Text("一张也没有").interfaceFont(.caption).foregroundStyle(.secondary)
            }
            ForEach(beats) { beat in
                Button(beat.title.isEmpty ? "未命名卡片" : beat.title) { controller.reveal(beat.id) }
                    .buttonStyle(.borderless)
                    .interfaceFont(.caption)
                    .lineLimit(1)
                    .help("在节拍板上找到这张卡")
            }
            .padding(.leading, 14)
        }
    }
}
