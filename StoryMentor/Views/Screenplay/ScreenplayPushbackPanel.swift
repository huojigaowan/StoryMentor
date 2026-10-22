import SwiftUI

/// 推回 beside the 节拍板: what about a card, a line or an episode's outline
/// the audience may see coming and what it takes for granted, or (换镜头)
/// the same words read two or three other ways; then one question. The
/// board stays editable while this is open; the answer is the author's to
/// write, here as a new card or on the board itself.
struct ScreenplayPushbackPanel: View {
    let controller: ScreenplayPlanningController
    let target: BoardPushbackTarget
    @State private var answer = ""
    @State private var showsEarlier = false
    @FocusState private var answering: Bool

    private var pushbacks: BoardPushbackSession { controller.pushbacks }
    private var rounds: [BoardPushbackRound] { pushbacks.rounds[target] ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Label("推回", systemImage: "arrow.uturn.left.circle").interfaceFont(.headline)
                    .help(explanation)
                Spacer(minLength: 8)
                Button { controller.closeMaterialPanel() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .help("收起")
                    .accessibilityLabel("收起推回")
            }
            .padding(.horizontal, 14).interfaceMinHeight(40)
            Divider()
            if let subject = controller.pushbackSubject(target) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(subject.title)
                            .interfaceFont(.system(size: 13, weight: .bold))
                        ScreenplayPushbackActions(controller: controller, target: target, subject: subject, noun: noun)
                        if let newest = rounds.last {
                            ScreenplayPushbackRoundView(round: newest, target: target,
                                                        changedSince: newest.fingerprint != subject.fingerprint,
                                                        showsQuotedCard: !isCard, controller: controller) {
                                if !newest.isSetAside, controller.answerCard(of: newest) == nil {
                                    answerField(newest)
                                }
                            }
                        }
                        if rounds.count > 1 {
                            DisclosureGroup("之前 \(rounds.count - 1) 轮", isExpanded: $showsEarlier) {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(rounds.dropLast().reversed()) { round in
                                        ScreenplayPushbackRoundView(round: round, target: target,
                                                                    changedSince: round.fingerprint != subject.fingerprint,
                                                                    showsQuotedCard: !isCard, controller: controller)
                                    }
                                }
                                .padding(.top, 6)
                            }
                            .interfaceFont(.caption)
                            .foregroundStyle(.secondary)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                }
            } else {
                // Deleted, or its line removed, while it was open.
                Color.clear.onAppear { controller.materialPanel = nil }
            }
        }
        .accessibilityIdentifier("screenplay.pushback")
    }

    private var isCard: Bool {
        if case .card = target { return true }
        return false
    }

    private var noun: String {
        switch target {
        case .card: "这张卡"
        case .link: "这条连线"
        case .outline: "本集大纲"
        }
    }

    private var explanation: String {
        switch target {
        case .card: "推回：AI 照出这张卡观众可能猜到的走向和你默认的前提。换镜头：同一处换两三种读法。都只问一个问题，不给答案，下一张卡由你来写。"
        case .link: "推回：AI 照出这两张卡之间观众可能猜到的连接。换镜头：这条连接换两三种读法。都只问一个问题，不给答案。"
        case .outline: "推回：AI 按大纲先后，找出观众最早可能猜到后面走向的那张卡。换镜头：这一集换两三种读法。都只问一个问题，不给答案。"
        }
    }

    /// The newest question, answered with a card of the author's own, right under it.
    private func answerField(_ round: BoardPushbackRound) -> some View {
        HStack(alignment: .top, spacing: 6) {
            TextField("用一张新卡回答：第一行是标题", text: $answer, axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)
                .focused($answering)
                .onSubmit { place(round) }
                .accessibilityLabel("回答推回的问题")
            Button("放上节拍板") { place(round) }
                .disabled(answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .help("放在被问到的那张卡旁边，并从它连一条线过来；⌘Z 可以撤销")
        }
    }

    private func place(_ round: BoardPushbackRound) {
        guard controller.answerPushback(round, on: target, with: answer) != nil else { return }
        answer = ""
        answering = false
    }
}

/// Ask, ask again, or stop; and what went wrong.
struct ScreenplayPushbackActions: View {
    let controller: ScreenplayPlanningController
    let target: BoardPushbackTarget
    let subject: BoardPushbackSubject
    let noun: String
    @Environment(AISettingsStore.self) private var aiSettings

    private var pushbacks: BoardPushbackSession { controller.pushbacks }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if pushbacks.sending == target {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(pushbacks.sendingKind == .lens ? "正在换镜头…" : "正在推回…").foregroundStyle(.secondary)
                    Button("停止") { pushbacks.stop() }
                }
            } else if subject.isBlank {
                Text("先写下你自己的一句，再推回。")
                    .foregroundStyle(.secondary)
            } else {
                HStack(spacing: 8) {
                    Button(title) { controller.pushBack(target, settings: aiSettings) }
                        .help(pushbacks.isSending ? "另一处正在推回" : "把\(noun)现在的样子发给 AI；它只问，不改")
                    Button(lensTitle) { controller.changeLens(target, settings: aiSettings) }
                        .help(pushbacks.isSending ? "另一处正在推回" : "同一处换两三种互相不同的读法，再问你一个问题；不改，不选哪种对")
                }
                .disabled(pushbacks.isSending)
            }
            if let error = pushbacks.errors[target] {
                Text(error)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if let problem = pushbacks.storageProblem {
                Text(problem)
                    .interfaceFont(.footnote)
                    .foregroundStyle(.orange)
            }
        }
    }

    /// Unchanged since the last 推回, the next one looks somewhere else.
    private var title: String {
        guard let last = pushbacks.rounds[target]?.last(where: { !$0.isLens }) else { return "推回" + noun }
        return last.fingerprint == subject.fingerprint ? "换一处推回" : "按现在的样子再推一次"
    }

    private var lensTitle: String {
        guard let last = pushbacks.rounds[target]?.last(where: \.isLens) else { return "换镜头" }
        return last.fingerprint == subject.fingerprint ? "再换几个镜头" : "换镜头"
    }
}

/// One round, the question first: it is what the author works with. One
/// guess (or, 换镜头, each reading in a line) and the words it comes from
/// follow; the rest is one click away, so a round reads at a glance.
struct ScreenplayPushbackRoundView<Answer: View>: View {
    let round: BoardPushbackRound
    let target: BoardPushbackTarget
    let changedSince: Bool
    /// For a line or an outline, which card the words are on.
    var showsQuotedCard = false
    let controller: ScreenplayPlanningController
    /// Where the newest question is answered: right under it.
    let answer: Answer
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var showsMore = false

    init(round: BoardPushbackRound, target: BoardPushbackTarget, changedSince: Bool, showsQuotedCard: Bool = false,
         controller: ScreenplayPlanningController, @ViewBuilder answer: () -> Answer) {
        self.round = round
        self.target = target
        self.changedSince = changedSince
        self.showsQuotedCard = showsQuotedCard
        self.controller = controller
        self.answer = answer()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if round.isSetAside { caption("你标了：有道理，但不适合这个故事") }
            Text(round.question)
                .interfaceFont(.system(size: 13, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            answer
            // An answer whose card was undone or deleted no longer answers.
            if let text = round.answer, let id = controller.answerCard(of: round) {
                Text("你的回答：\(text)")
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("找到这张卡") { controller.reveal(id) }
                    Button("推回这张新卡") { controller.pushBack(.card(id), settings: aiSettings) }
                        .disabled(controller.pushbacks.isSending)
                    Button("换个条件看它") { controller.drawCondition(for: id) }
                        .help("从换条件牌里抽一张（“如果这是最后一场…”），放在新卡旁边并连线；不用 AI")
                }
                .buttonStyle(.borderless)
                .interfaceFont(.caption)
            }
            Group {
                if round.isLens { readings } else { pushback }
            }
            .interfaceFont(.callout)
            HStack(spacing: 8) {
                if hasMore {
                    Button(showsMore ? "收起" : "更多") { showsMore.toggle() }
                        .buttonStyle(.borderless)
                }
                if changedSince {
                    Text("这之后改过").foregroundStyle(.tertiary)
                }
                Spacer(minLength: 0)
                Button(round.isSetAside ? "收回“不适合”" : "不适合这个故事") { controller.setAside(round, on: target) }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                    .help(round.isSetAside
                          ? "这一轮的角度重新算数"
                          : "有道理，但不适合这个故事：之后节拍板上任何一处推回和换镜头都不再从这个角度来")
            }
            .interfaceFont(.caption2)
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 6).fill(.quaternary.opacity(0.5)))
        .opacity(round.isSetAside ? 0.55 : 1)
    }

    private var hasMore: Bool {
        if round.isLens { return true }
        return round.guesses.count > 1 || round.assumption != nil || showsQuotedCard
    }

    @ViewBuilder private var pushback: some View {
        if let first = round.guesses.first {
            Text("\(Text("观众可能会猜：").foregroundStyle(.secondary))\(first)")
                .lineLimit(showsMore ? nil : 2)
        }
        Text("因为写着「\(round.quote)」")
            .foregroundStyle(.secondary)
            .lineLimit(showsMore ? nil : 1)
        if showsMore {
            ForEach(Array(round.guesses.dropFirst().enumerated()), id: \.offset) { _, guess in
                Text("· " + guess)
            }
            if showsQuotedCard, let title = round.quotedCardTitle {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    caption("这句在「\(title.isEmpty ? "未命名卡片" : title)」上")
                    find(round.quotedCardID)
                }
            }
            if let note = round.assumption, let words = round.assumptionQuote {
                caption("这里默认了")
                Text("「\(words)」")
                Text(note).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var readings: some View {
        ForEach(Array((round.readings ?? []).enumerated()), id: \.offset) { _, reading in
            VStack(alignment: .leading, spacing: 2) {
                Text("\(Text(reading.lens + "：").foregroundStyle(.tint))\(reading.reading)")
                    .lineLimit(showsMore ? nil : 2)
                if showsMore {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text("「\(reading.quote)」").foregroundStyle(.secondary)
                        if showsQuotedCard { find(reading.cardID) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func find(_ id: UUID?) -> some View {
        if let id, controller.plan.beats.contains(where: { $0.id == id }) {
            Button("找到它") { controller.reveal(id) }
                .buttonStyle(.borderless)
                .interfaceFont(.caption)
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text).interfaceFont(.caption).foregroundStyle(.secondary)
    }
}

extension ScreenplayPushbackRoundView where Answer == EmptyView {
    init(round: BoardPushbackRound, target: BoardPushbackTarget, changedSince: Bool, showsQuotedCard: Bool = false,
         controller: ScreenplayPlanningController) {
        self.init(round: round, target: target, changedSince: changedSince, showsQuotedCard: showsQuotedCard,
                  controller: controller) { EmptyView() }
    }
}
