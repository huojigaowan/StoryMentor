import AppKit
import SwiftUI

/// What the line checks found on the paper, kept for the desk's columns.
/// Counted by `ScriptDeskTracker` a moment after the author stops typing.
@MainActor
@Observable
final class ScriptDeskModel {
    private(set) var issues: [ScriptLineIssue] = []
    private(set) var checkup: ScriptEpisodeCheckup?

    func update(issues: [ScriptLineIssue], checkup: ScriptEpisodeCheckup) {
        if self.issues != issues { self.issues = issues }
        if self.checkup != checkup { self.checkup = checkup }
    }

    /// The issue the caret is in, or between the two speeches of.
    func issue(at caret: Int) -> ScriptLineIssue? {
        issues.first { issue in
            let range = issue.paragraphRange
            return caret >= range.location && caret <= NSMaxRange(range)
                || issue.insertAfter.map { caret >= $0.location && caret <= NSMaxRange($0) } == true
        }
    }
}

/// Where the desk's columns are, saved across launches.
enum ScriptDeskLayout {
    static let ledgerKey = "storymentor.desk.ledger"
    static let reviewKey = "storymentor.desk.review"
    static let ledgerWidth: CGFloat = 250
    static let reviewWidth: CGFloat = 340
}

/// Counts the line checks after a pause in typing and puts their marks on the paper.
struct ScriptDeskTracker: View {
    let controller: ScreenplayPlanningController
    let model: ScriptDeskModel

    private struct Key: Equatable {
        let text: String
        let assignments: [ScreenplayParagraphElementAssignment]
        let ledger: ScriptLedger
        let episode: UUID
    }

    var body: some View {
        let session = controller.session
        Color.clear
            .task(id: Key(text: session.project.screenplayText, assignments: session.paragraphAssignments,
                          ledger: controller.desk.ledger, episode: session.project.currentDocumentID)) {
                if model.checkup != nil {
                    try? await Task.sleep(for: .milliseconds(450))
                    guard !Task.isCancelled else { return }
                }
                guard session.isCurrentDocument else { return }
                let text = session.text
                let found = controller.deskIssues(in: text)
                let props = controller.desk.ledger.props.map(\.name)
                model.update(issues: found.issues,
                             checkup: .make(text: text, paragraphs: found.paragraphs, issues: found.issues, props: props,
                                            openSetups: controller.desk.ledger.openSetups))
                // The marks go on the text the paper shows; a paper a keystroke
                // ahead gets them on the next pass.
                if session.editor.shownText == text {
                    session.editor.markIssues(found.issues.map { ($0.range, $0.kind.isRed) })
                }
                controller.desk.keepOptions(for: Set(found.issues.map(\.id)))
            }
            .onDisappear { controller.session.editor.markIssues([]) }
            .accessibilityHidden(true)
    }
}

// MARK: 中上：本集节拍条

/// The episode's outline as one row over the paper, the beat the caret is in
/// picked out; a click goes to the page it starts on.
struct ScriptBeatBar: View {
    let controller: ScreenplayPlanningController
    @AppStorage(ScreenplayPlanningMode.storageKey) private var modeRaw = ScreenplayPlanningMode.script.rawValue

    var body: some View {
        let page = Double(controller.session.editor.currentPage)
        HStack(spacing: 6) {
            if let placement = controller.journeyPlacement(for: controller.deskEpisode) {
                StoryJourneyPlacementPill(placement: placement, onOpen: { openStory(placement.episode) })
                StoryJourneyGrowthButton(controller: controller, episode: placement.episode)
            } else if let placement = controller.baguaPlacement(for: controller.deskEpisode) {
                BaguaPlacementPill(placement: placement, onOpen: { openBagua(placement.trigram) })
            }
            if let found = controller.deskBeats() {
                Text("第\(controller.deskEpisode)集 · \(found.lane)")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize()
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(found.beats.enumerated()), id: \.element.id) { index, beat in
                            if index > 0 {
                                Image(systemName: "arrow.right").font(.system(size: 8)).foregroundStyle(.tertiary)
                            }
                            let here = page >= beat.start.rounded(.down) && page < max(beat.end, beat.start + 1)
                            Button { controller.showPage(beat.start) } label: {
                                Text(beat.title.isEmpty ? "未命名" : beat.title)
                                    .interfaceFont(.system(size: 11, weight: here ? .semibold : .regular))
                                    .lineLimit(1)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Capsule().fill(here ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.08)))
                            }
                            .buttonStyle(.plain)
                            .help("第" + ScreenplayTimelineSlot.pageLabel(beat.start) + "页起；点一下到那一页")
                        }
                    }
                }
            } else {
                Text("第\(controller.deskEpisode)集还没有大纲")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                Button("去故事页设计") { openStory(controller.deskEpisode) }
                    .buttonStyle(.link)
                    .interfaceFont(.caption)
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .accessibilityIdentifier("screenplay.desk.beat-bar")
        .onAppear { controller.loadBaguaRitualIfNeeded() }
    }

    /// 先把正文存下，再去故事页，落在这一集所在的那一处
    private func openStory(_ episode: Int) {
        ScreenplayEditorSync.flush(projectID: controller.session.project.id)
        controller.openJourney(episode: episode)
        modeRaw = ScreenplayPlanningMode.bagua.rawValue
    }

    /// 先把正文存下，再去八卦页；带着卦就选中那一卦
    private func openBagua(_ trigram: BaguaTrigram?) {
        ScreenplayEditorSync.flush(projectID: controller.session.project.id)
        if let trigram { controller.selectTrigram(trigram) }
        modeRaw = ScreenplayPlanningMode.bagua.rawValue
    }
}

/// 本集在故事线上的位置：演的是第几步；悬停看本集的题、上一集怎么收的、这一集留扣还是收场，点一下回故事页。
/// 写正文时长出来的、和原来想的不一样的地方，就地记回故事线。
/// 正文为准：和大纲不一样不是偏差，是写的时候新看见的。只记作者自己的话，不调模型。
struct StoryJourneyGrowthButton: View {
    let controller: ScreenplayPlanningController
    let episode: Int
    @State private var isOpen = false
    @State private var text = ""
    @State private var saved = false

    var body: some View {
        Button {
            saved = false
            isOpen = true
        } label: {
            Image(systemName: "leaf")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5).padding(.vertical, 3)
                .background(Capsule().fill(Color.secondary.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("写着写着，和原来想的不一样了？把正文里新长出来的写回故事线")
        .accessibilityIdentifier("screenplay.desk.story-growth")
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("正文里新长出来的")
                    .interfaceFont(.system(size: 12, weight: .semibold))
                Text("写这一集的时候，哪一处和原来想的不一样了？以正文为准：这不是写偏了，是你写的时候才看见的。")
                    .interfaceFont(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("一两句就行", text: $text, axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(2...5)
                HStack {
                    if saved {
                        Text("记在故事线上了。").interfaceFont(.system(size: 10)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Button("写回故事线") {
                        if controller.noteJourneyGrowth(episode: episode, text: text) {
                            text = ""
                            saved = true
                        }
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(14)
            .frame(width: 320)
        }
    }
}

struct StoryJourneyPlacementPill: View {
    let placement: ScreenplayPlanningController.JourneyPlacement
    let onOpen: () -> Void

    private var detail: String {
        var lines = ["第\(placement.episode)集演的是\(placement.stepLabel)《\(placement.stepTitle)》"]
        if let title = placement.title, !title.isEmpty { lines.append("本集：\(title)") }
        if let close = placement.previousClose { lines.append("上一集收在：\(close)") }
        lines.append(placement.isLast ? "这一集收场" : "这一集留扣")
        lines.append("点一下回故事页")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 3) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
                Text("\(placement.stepLabel) · \(placement.stepTitle)")
                    .interfaceFont(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(Color.accentColor.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(detail)
        .accessibilityIdentifier("screenplay.desk.story-placement")
    }
}

/// 本集在周天上的位置：第几折、何卦；悬停看本集戏题、上集留扣与本集结尾形态，点一下去八卦页看这一卦。
struct BaguaPlacementPill: View {
    let placement: ScreenplayPlanningController.BaguaPlacement
    let onOpen: () -> Void

    private var detail: String {
        var lines = ["第\(placement.episode)集在周天\(placement.foldLabel)，\(placement.trigram.rawValue)卦（\(placement.trigram.de)）"]
        if let title = placement.title, !title.isEmpty { lines.append("本集戏题：\(title)") }
        if let hook = placement.previousHook { lines.append("上集留扣：\(hook)") }
        lines.append(placement.ending == .gather ? "本集收场：大收煞" : "本集结尾：留扣")
        lines.append("点一下去八卦页看这一卦")
        return lines.joined(separator: "\n")
    }

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 3) {
                Text(placement.trigram.symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(placement.trigram.themeColor)
                Text("\(placement.foldLabel) · \(placement.trigram.rawValue)")
                    .interfaceFont(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(Capsule().fill(placement.trigram.themeColor.opacity(0.12)))
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(detail)
        .accessibilityIdentifier("screenplay.desk.bagua-placement")
    }
}

// MARK: 左栏：活体账本

struct ScriptLedgerColumn: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var adding: Adding?
    @State private var newName = ""

    private enum Adding: String { case person = "人物", prop = "道具", secret = "秘密", rule = "铁律", setup = "伏笔" }

    private var desk: ScriptDeskSession { controller.desk }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Label("账本", systemImage: "list.bullet.rectangle").interfaceFont(.headline)
                Spacer(minLength: 4)
                if desk.sending == .ledger {
                    ProgressView().controlSize(.small)
                    Button("停止") { desk.stop() }.buttonStyle(.borderless)
                } else {
                    Button("更新这一场") { controller.updateLedger(settings: aiSettings) }
                        .disabled(desk.isSending)
                        .help("AI 读光标所在的这一场，把人物的位置、服装、手里的东西，道具的状态和谁知道了什么记进账本；每条都对得上这一场的原文。点了才读。")
                }
            }
            .padding(.horizontal, 12).interfaceMinHeight(40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    status
                    rules
                    people
                    props
                    secrets
                    setups
                    adder
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityIdentifier("screenplay.desk.ledger")
    }

    @ViewBuilder private var status: some View {
        if let error = desk.error, desk.sending == nil {
            Text(error).interfaceFont(.footnote).foregroundStyle(.red).textSelection(.enabled)
                .onTapGesture { desk.clearError() }
        }
        if let problem = desk.storageProblem {
            Text(problem).interfaceFont(.footnote).foregroundStyle(.orange)
        }
        if let update = desk.lastUpdate {
            VStack(alignment: .leading, spacing: 3) {
                Text("\(update.place)：" + (update.lines.isEmpty ? "没有新的变化" : "记下 \(update.lines.count) 条"))
                    .interfaceFont(.system(size: 11, weight: .semibold))
                ForEach(update.lines, id: \.self) { line in
                    Text("· " + line).interfaceFont(.caption).foregroundStyle(.secondary)
                }
                if desk.beforeUpdate != nil {
                    Button("撤销这次更新") { desk.undoUpdate() }.buttonStyle(.link).interfaceFont(.caption)
                }
            }
        }
        if desk.ledger.isEmpty, desk.lastUpdate == nil {
            Text("写完一场，点「更新这一场」：账本记下人物在哪、穿着什么、拿着什么、伤着还是死了，道具还在不在，谁知道了什么，这一场说出的世界规则和埋下的伏笔。之后再写到已损毁或遗失的道具、死了的人又开口，会画红线；锁定的铁律，AI 接着写和核对时都不能违背。")
                .interfaceFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private var people: some View {
        if !desk.ledger.people.isEmpty {
            section("人物状态")
            ForEach(desk.ledger.people) { person in
                VStack(alignment: .leading, spacing: 2) {
                    Text(person.name).interfaceFont(.system(size: 12, weight: .semibold))
                    if let place = person.whereabouts {
                        line("位置", place.text, at: place.at)
                    }
                    if let outfit = person.outfit {
                        line("服装", outfit.text, at: outfit.at)
                    }
                    if !person.holding.isEmpty {
                        line("持有", person.holding.joined(separator: "、"), at: nil)
                    }
                    if let condition = person.condition {
                        line("状态", condition.text, at: condition.at)
                    }
                    if let died = person.diedAt {
                        line("已死", died.label, at: died)
                            .foregroundStyle(.red)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.07)))
                .contextMenu {
                    Button("从账本里删掉「\(person.name)」", role: .destructive) {
                        desk.edit { $0.people.removeAll { $0.id == person.id } }
                    }
                }
            }
        }
    }

    @ViewBuilder private var props: some View {
        if !desk.ledger.props.isEmpty {
            section("道具")
            ForEach(desk.ledger.props) { prop in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(prop.name).interfaceFont(.system(size: 12, weight: .medium))
                            .strikethrough(prop.state.isGone)
                        let detail = [prop.holder.map { "在\($0)手里" }, prop.note, prop.at?.label].compactMap { $0 }
                        if !detail.isEmpty {
                            Text(detail.joined(separator: " · ")).interfaceFont(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 4)
                    Menu(prop.state.title) {
                        ForEach(ScriptLedger.PropState.allCases, id: \.self) { state in
                            Button(state.title) {
                                desk.edit { ledger in
                                    guard let index = ledger.props.firstIndex(where: { $0.id == prop.id }) else { return }
                                    ledger.props[index].state = state
                                }
                            }
                        }
                        Divider()
                        Button("从账本里删掉", role: .destructive) { desk.edit { $0.props.removeAll { $0.id == prop.id } } }
                    }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                    .foregroundStyle(prop.state.isGone ? Color.red : Color.secondary)
                    .help("道具的状态：已损毁或遗失之后，正文再写到它会画红线")
                }
            }
        }
    }

    /// 世界铁律：锁定的排在最前，每次接着写和核对都先送去，不能违背。
    @ViewBuilder private var rules: some View {
        if !desk.ledger.rules.isEmpty {
            section("世界铁律")
            ForEach(desk.ledger.rules) { rule in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Button {
                        desk.edit { ledger in
                            guard let index = ledger.rules.firstIndex(where: { $0.id == rule.id }) else { return }
                            ledger.rules[index].locked.toggle()
                        }
                    } label: {
                        Image(systemName: rule.locked ? "lock.fill" : "lock.open")
                            .foregroundStyle(rule.locked ? Color.accentColor : Color.secondary)
                    }
                    .buttonStyle(.plain)
                    .help(rule.locked ? "已锁定：AI 写和核对时都不能违背；点一下解锁" : "点一下锁定：之后 AI 写和核对时都不能违背它")
                    .accessibilityLabel(rule.locked ? "解锁铁律" : "锁定铁律")
                    Text(rule.text).interfaceFont(.caption).fixedSize(horizontal: false, vertical: true)
                        .help(rule.at.map { "记于\($0.label)：\($0.quote)" } ?? rule.text)
                }
                .contextMenu {
                    Button("删掉这条", role: .destructive) { desk.edit { $0.rules.removeAll { $0.id == rule.id } } }
                }
            }
        }
    }

    /// 伏笔：埋下的、等着回来的。回收了的划掉。
    @ViewBuilder private var setups: some View {
        if !desk.ledger.setups.isEmpty {
            section("伏笔（没回收 \(desk.ledger.openSetups.count)）")
            ForEach(desk.ledger.setups) { setup in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Button {
                        desk.edit { ledger in
                            guard let index = ledger.setups.firstIndex(where: { $0.id == setup.id }) else { return }
                            ledger.setups[index].paidAt = ledger.setups[index].paidAt == nil
                                ? ScriptLedger.Place(episode: controller.deskEpisode, scene: 0, quote: "") : nil
                        }
                    } label: {
                        Image(systemName: setup.paidAt == nil ? "circle" : "checkmark.circle.fill")
                            .foregroundStyle(setup.paidAt == nil ? Color.secondary : Color.green)
                    }
                    .buttonStyle(.plain)
                    .help(setup.paidAt == nil ? "还没回收；点一下标为已回收" : "已回收；点一下改回没回收")
                    VStack(alignment: .leading, spacing: 1) {
                        Text(setup.text).interfaceFont(.caption).strikethrough(setup.paidAt != nil)
                            .fixedSize(horizontal: false, vertical: true)
                        let detail = [setup.at.map { "埋于\($0.label)" }, setup.paidAt.map { "回收于\($0.label)" }].compactMap { $0 }
                        if !detail.isEmpty {
                            Text(detail.joined(separator: " · ")).interfaceFont(.system(size: 10)).foregroundStyle(.secondary)
                        }
                    }
                }
                .contextMenu {
                    Button("删掉这条", role: .destructive) { desk.edit { $0.setups.removeAll { $0.id == setup.id } } }
                }
            }
        }
    }

    /// 信息差矩阵：每个秘密一行，每个人物一列，点一格改谁知道。
    @ViewBuilder private var secrets: some View {
        if !desk.ledger.secrets.isEmpty {
            let names = desk.ledger.people.map(\.name)
            section("信息差")
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 4) {
                    GridRow {
                        Text("")
                        ForEach(names, id: \.self) { name in
                            Text(name).interfaceFont(.caption).lineLimit(1).frame(maxWidth: 44)
                        }
                    }
                    ForEach(desk.ledger.secrets) { secret in
                        GridRow {
                            Text(secret.text).interfaceFont(.caption).lineLimit(3).frame(width: 96, alignment: .leading)
                                .help(secret.at.map { "记于\($0.label)：\($0.quote)" } ?? secret.text)
                                .contextMenu {
                                    Button("删掉这条", role: .destructive) { desk.edit { $0.secrets.removeAll { $0.id == secret.id } } }
                                }
                            ForEach(names, id: \.self) { name in
                                let knows = secret.knownBy.contains(name)
                                Button { toggle(name, in: secret) } label: {
                                    Image(systemName: knows ? "circle.fill" : "circle")
                                        .foregroundStyle(knows ? Color.accentColor : Color.secondary)
                                }
                                .buttonStyle(.plain)
                                .frame(maxWidth: 44)
                                .help(knows ? "\(name) 知道；点一下改成不知道" : "\(name) 不知道；点一下改成知道")
                                .accessibilityLabel("\(name)\(knows ? "知道" : "不知道")：\(secret.text)")
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private var adder: some View {
        if let adding {
            HStack(spacing: 4) {
                TextField(adding == .secret || adding == .rule || adding == .setup ? "一句话" : adding.rawValue + "名", text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(add)
                Button("加") { add() }.disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("取消") { self.adding = nil; newName = "" }.buttonStyle(.borderless)
            }
        } else {
            Menu("手动加一条") {
                Button("人物") { adding = .person }
                Button("道具") { adding = .prop }
                Button("秘密") { adding = .secret }
                Button("世界铁律（锁定）") { adding = .rule }
                Button("伏笔") { adding = .setup }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .interfaceFont(.caption)
        }
    }

    private func add() {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, let adding else { return }
        desk.edit { ledger in
            switch adding {
            case .person: if !ledger.people.contains(where: { $0.name == name }) { ledger.people.append(.init(name: name)) }
            case .prop: if !ledger.props.contains(where: { $0.name == name }) { ledger.props.append(.init(name: name)) }
            case .secret: ledger.secrets.append(.init(text: name))
            case .rule: if !ledger.rules.contains(where: { $0.text == name }) { ledger.rules.append(.init(text: name, locked: true)) }
            case .setup: if !ledger.setups.contains(where: { $0.text == name }) { ledger.setups.append(.init(text: name)) }
            }
        }
        newName = ""
        self.adding = nil
    }

    private func toggle(_ name: String, in secret: ScriptLedger.Secret) {
        desk.edit { ledger in
            guard let index = ledger.secrets.firstIndex(where: { $0.id == secret.id }) else { return }
            if let at = ledger.secrets[index].knownBy.firstIndex(of: name) {
                ledger.secrets[index].knownBy.remove(at: at)
            } else {
                ledger.secrets[index].knownBy.append(name)
            }
        }
    }

    private func section(_ title: String) -> some View {
        Text(title).interfaceFont(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
    }

    private func line(_ title: String, _ value: String, at place: ScriptLedger.Place?) -> some View {
        Text("\(title)：\(value)")
            .interfaceFont(.caption)
            .fixedSize(horizontal: false, vertical: true)
            .help(place.map { "记于\($0.label)：\($0.quote)" } ?? "")
    }
}

// MARK: 右栏：审稿

/// The right column: 审稿 (the line checks, the capsules and 本集自检) or 看一眼.
struct ScriptDeskInspector: View {
    let controller: ScreenplayPlanningController
    let model: ScriptDeskModel
    @Binding var showsReview: Bool

    var body: some View {
        VStack(spacing: 0) {
            if controller.materialPanel == .glance {
                ScreenplayMaterialPanel(controller: controller)
            } else {
                ScriptReviewColumn(controller: controller, model: model, showsReview: $showsReview)
            }
        }
    }
}

struct ScriptReviewColumn: View {
    let controller: ScreenplayPlanningController
    let model: ScriptDeskModel
    @Binding var showsReview: Bool
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var showsCheckup = false
    @State private var notice: String?

    private var desk: ScriptDeskSession { controller.desk }

    var body: some View {
        let caret = controller.session.editor.selectedRange.location
        let here = model.issue(at: caret)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("审稿", systemImage: "checklist").interfaceFont(.headline)
                Spacer(minLength: 4)
                Button("看一眼") { controller.openGlance() }
                    .buttonStyle(.borderless)
                    .help("换到看一眼：AI 从你以外的位置看正文（⌥⌘I）")
                Button { showsReview = false } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起审稿栏")
                    .accessibilityLabel("收起审稿栏")
            }
            .padding(.horizontal, 14).interfaceMinHeight(40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if let notice {
                        Text(notice).interfaceFont(.footnote).foregroundStyle(.orange)
                            .onTapGesture { self.notice = nil }
                    }
                    if let error = desk.error, desk.sending == nil {
                        Text(error).interfaceFont(.footnote).foregroundStyle(.red).textSelection(.enabled)
                            .onTapGesture { desk.clearError() }
                    }
                    ScriptContinueSection(controller: controller, notice: $notice)
                    ScriptCheckSection(controller: controller, notice: $notice)
                    Divider()
                    if let here {
                        Text("光标这一行").interfaceFont(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
                        ScriptIssueCard(issue: here, controller: controller, expanded: true, notice: $notice)
                    }
                    checkup
                    let others = model.issues.filter { $0.id != here?.id }
                    if !others.isEmpty {
                        Text("本集 \(model.issues.count) 处").interfaceFont(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        ForEach(others) { issue in
                            ScriptIssueCard(issue: issue, controller: controller, expanded: false, notice: $notice)
                        }
                    } else if here == nil {
                        Text("这一集没有红线和黄线。红线：动作行里写了镜头拍不出的心理，或写到账本里已损毁、遗失的道具、已死的人又开口；黄线：两段对白之间没有动作，或一句台词超过 \(ScriptLineChecks.longSentence) 字。")
                            .interfaceFont(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityIdentifier("screenplay.desk.review")
    }

    @ViewBuilder private var checkup: some View {
        if let sheet = model.checkup {
            DisclosureGroup(isExpanded: $showsCheckup) {
                Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 4) {
                    ForEach(sheet.rows) { row in
                        GridRow {
                            Image(systemName: row.passes == nil ? "circle.dotted" : row.passes == true ? "checkmark.circle" : "exclamationmark.circle")
                                .foregroundStyle(row.passes == nil ? Color.secondary : row.passes == true ? Color.green : Color.orange)
                            Text(row.title).interfaceFont(.system(size: 11, weight: .medium))
                            Text(row.value).interfaceFont(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 4)
            } label: {
                Text("本集自检").interfaceFont(.system(size: 12, weight: .semibold))
            }
            .help("按规则数出来的数据，不调用模型，也不评价写得好不好")
        }
    }
}

/// One red or yellow line: what it is, a click to find it, and for a line
/// the camera cannot see or two speeches without action, the capsules.
struct ScriptIssueCard: View {
    let issue: ScriptLineIssue
    let controller: ScreenplayPlanningController
    let expanded: Bool
    @Binding var notice: String?
    @Environment(AISettingsStore.self) private var aiSettings

    private var desk: ScriptDeskSession { controller.desk }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Circle().fill(issue.kind.isRed ? Color.red : Color.orange).frame(width: 7, height: 7)
                Text(issue.kind.title).interfaceFont(.system(size: 11, weight: .semibold))
                Text(issue.scene > 0 ? "第\(issue.scene)场" : "开场前").interfaceFont(.caption).foregroundStyle(.secondary)
                Spacer(minLength: 4)
            }
            Text(issue.message).interfaceFont(.caption).fixedSize(horizontal: false, vertical: true)
            if expanded || desk.options[issue.id] != nil {
                Text(issue.paragraphText).interfaceFont(.caption).foregroundStyle(.secondary).lineLimit(3)
                capsules
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill((issue.kind.isRed ? Color.red : Color.orange).opacity(expanded ? 0.1 : 0.05)))
        .contentShape(Rectangle())
        .onTapGesture {
            controller.session.editor.selectRange(issue.range)
            controller.session.editor.focusEditor()
        }
        .help("点一下在纸面上找到它")
    }

    @ViewBuilder private var capsules: some View {
        switch issue.kind {
        case .innerLife, .bareExchange:
            let replacing = issue.kind == .innerLife
            if let options = desk.options[issue.id], replacing {
                ForEach(options) { option in
                    Button {
                        notice = controller.apply(option, to: issue)
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            if !option.label.isEmpty {
                                Text(option.label).interfaceFont(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                            }
                            Text(option.text).interfaceFont(.caption).multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.accentColor.opacity(0.5)))
                    }
                    .buttonStyle(.plain)
                    .help("换上这一行（⌘Z 撤销）")
                }
            }
            HStack(spacing: 6) {
                if desk.sending == .craft(issue.id) {
                    ProgressView().controlSize(.small)
                    Button("停止") { desk.stop() }.buttonStyle(.borderless)
                } else {
                    Button(replacing ? (desk.options[issue.id] == nil ? "给几个替换" : "再给几个") : "+ 插入△动作反馈") {
                        controller.craft(issue, settings: aiSettings)
                    }
                    .disabled(desk.isSending)
                    .help(replacing
                          ? "AI 写 2–3 行拍得到的动作，点一个换上原来这一行"
                          : "AI 按前后文写一行对手戏的动作反馈，直接插在两段对白之间（⌘Z 撤销）")
                }
            }
            .controlSize(.small)
        case .longLine, .continuity:
            EmptyView()
        }
    }
}
