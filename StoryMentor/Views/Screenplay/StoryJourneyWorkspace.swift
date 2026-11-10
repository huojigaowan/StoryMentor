import SwiftUI

/// 故事页：左边是你的戏（就是故事本身，随每一回合变长），右边是这一回合。
/// 一回合：看一眼眼前 → 再看一眼 → 你先写这一处 → AI 照你写的落、再摆一种别的样子 → 牌摊开 → 你判。
struct StoryJourneyWorkspace: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        VStack(spacing: 0) {
            BaguaFrameSection(controller: controller)
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
            Divider()
            HStack(spacing: 0) {
                StoryJourneyLine(controller: controller)
                    .frame(width: 290)
                Divider()
                StoryJourneyTurn(controller: controller)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(StoryJourneyPalette.page)
        .onAppear { controller.loadStoryJourneyIfNeeded() }
    }
}

enum StoryJourneyPalette {
    static let page = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let card = Color.white.opacity(0.05)
    static let accent = Color(red: 0.98, green: 0.78, blue: 0.36)
    static let yours = Color(red: 0.50, green: 0.86, blue: 0.62)
    /// 观众席：猜中、沾边、没猜中都是这一种颜色。被猜中只是信息，颜色不替作者打分
    static let audience = Color(red: 0.68, green: 0.75, blue: 0.93)
    static let dim = Color.white.opacity(0.55)
    static let text = Color.white.opacity(0.9)
}

// MARK: - 左：你的戏

struct StoryJourneyLine: View {
    let controller: ScreenplayPlanningController
    @State private var showsSheet = false

    private var record: StoryJourneyRecord { controller.storyJourney.record }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("你的故事")
                .interfaceFont(.system(size: 13, weight: .bold))
                .foregroundColor(.white)
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 6)
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    StoryJourneyStageRow(controller: controller, stage: .who, target: .who,
                                         summary: record.who.map { "\($0.name)：\($0.task)" })
                    StoryJourneyStageRow(controller: controller, stage: .stake, target: .stake,
                                         summary: record.stake?.want)
                    StoryJourneyStageRow(controller: controller, stage: .world, target: .world,
                                         summary: record.world?.rules.first?.rule ?? record.world?.places.first?.name)
                    StoryJourneyPeopleRows(controller: controller)
                    StoryJourneyStepRows(controller: controller)
                    if record.form == .open {
                        StoryJourneyStageRow(controller: controller, stage: .ending, target: .ending,
                                             summary: record.ending.flatMap { $0.isDrafted ? $0.title : $0.got?.title })
                    }
                    if controller.journeyEpisodeTotal > 1 {
                        StoryJourneyEpisodeRows(controller: controller)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 12)
            }
            Divider()
            StoryJourneyTraceLine(trace: record.trace)
            Button {
                showsSheet = true
            } label: {
                Label("全剧一页", systemImage: "doc.plaintext")
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)
            .foregroundColor(StoryJourneyPalette.accent)
            .padding(.vertical, 10)
            .disabled(controller.journeySheet.isEmpty)
            .sheet(isPresented: $showsSheet) { StoryJourneySheet(text: controller.journeySheet) }
        }
    }
}

/// 这部戏里作者自己做过的事：只是数，不是分数，只有作者看得到，也不给模型。
/// 这一页成不成，看的是作者有没有在看；看没看，记下来才知道。
struct StoryJourneyTraceLine: View {
    let trace: StoryJourneyTrace
    @State private var isOpen = false

    var body: some View {
        if !trace.isEmpty {
            Button {
                isOpen = true
            } label: {
                Text("你看了 \(trace.looked) 眼 · 亲手写了 \(trace.written) 处 · 改过 \(trace.edited) 处")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
            }
            .buttonStyle(.plain)
            .help("只是记数，不是分数；只有你看得到")
            .popover(isPresented: $isOpen, arrowEdge: .trailing) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("这部戏里，你做过的").interfaceFont(.system(size: 12, weight: .semibold))
                    ForEach(rows, id: \.0) { row in
                        HStack {
                            Text(row.0)
                            Spacer(minLength: 16)
                            Text("\(row.1)").monospacedDigit()
                        }
                        .interfaceFont(.system(size: 11))
                    }
                    Text("只是数，没有该是多少。不给模型看，也不评你的戏。")
                        .interfaceFont(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
                .padding(14)
                .frame(width: 250)
            }
        }
    }

    private var rows: [(String, Int)] {
        [("走过的回合", trace.turns), ("写下新看见的", trace.looked), ("其中和前面的话差不多的", trace.echoed),
         ("自己问自己的", trace.ownQuestions), ("出戏前亲手写的", trace.written),
         ("几版里留下自己那一版", trace.keptOwn), ("几版里留下 AI 落的", trace.keptDrafted),
         ("落出来以后亲手改的", trace.edited), ("从正文写回来的", trace.grown), ("改过、加过、跳过的站", trace.reshaped),
         ("翻牌之前先猜了一句的", trace.foresaw), ("回头看、写下了的", trace.lookedBack)]
    }
}

/// 写正文时在这一处长出来的：以正文为准。
struct StoryJourneyGrownLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: "leaf")
                .font(.system(size: 7))
            Text(text)
                .interfaceFont(.system(size: 9))
                .lineLimit(1)
        }
        .foregroundColor(StoryJourneyPalette.accent.opacity(0.85))
        .help("正文里长出来的：" + text)
    }
}

/// 故事线上留着作者在这一处新看见的：这部戏是他一眼一眼看出来的。
struct StoryJourneyNoticedLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Image(systemName: "eye")
                .font(.system(size: 7))
            Text(text)
                .interfaceFont(.system(size: 9))
                .lineLimit(1)
        }
        .foregroundColor(StoryJourneyPalette.yours.opacity(0.85))
        .help("你在这里新看见的：" + text)
    }
}

/// 一行的状态：空心、半、等你判、落定。
struct StoryJourneyStateMark: View {
    let state: StoryJourneyState
    var isCurrent = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 9, weight: .semibold))
            .foregroundColor(isCurrent ? StoryJourneyPalette.accent : color)
            .frame(width: 12)
            .help(help)
    }

    private var symbol: String {
        if isCurrent { return "play.fill" }
        switch state {
        case .empty: return "circle"
        case .drafted: return "circle.dotted"
        case .shown: return "circle.lefthalf.filled"
        case .settled: return "circle.fill"
        }
    }

    private var color: Color {
        state == .settled ? StoryJourneyPalette.yours : StoryJourneyPalette.dim
    }

    private var help: String {
        switch state {
        case .empty: return "还没出戏"
        case .drafted: return "出了戏，还没摊牌"
        case .shown: return "出来了，等你看"
        case .settled: return "先这样了；随时可以回来改"
        }
    }
}

struct StoryJourneyStageRow: View {
    let controller: ScreenplayPlanningController
    let stage: StoryJourneyStage
    let target: StoryJourneyTarget
    let summary: String?

    var body: some View {
        let journey = controller.storyJourney
        Button {
            controller.openJourney(target)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                    Text(stage.title(in: journey.record.form))
                        .interfaceFont(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                    Spacer(minLength: 0)
                }
                if let summary, !summary.isEmpty {
                    Text(summary)
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .lineLimit(2)
                        .padding(.leading, 18)
                }
                if let noticed = journey.record.noticed(for: target) {
                    StoryJourneyNoticedLine(text: noticed).padding(.leading, 18)
                }
                if let grown = journey.record.grown(for: target).last {
                    StoryJourneyGrownLine(text: grown).padding(.leading, 18)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 正在出戏、摊牌时走不开（openJourney 不理）：灰着，不让人白点
        .disabled(journey.isRunning)
    }
}

struct StoryJourneyPeopleRows: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState)
                Text(StoryJourneyStage.people.title(in: journey.record.form))
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Menu {
                    ForEach(StoryJourneyBond.choices(in: journey.record.form)) { bond in
                        Button(bond.title) { controller.addJourneyPerson(bond) }
                    }
                } label: {
                    Image(systemName: "plus")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .help("再立一个人")
                .disabled(journey.isRunning)
            }
            ForEach(journey.record.people) { person in
                let target = StoryJourneyTarget.person(person.id)
                Button {
                    controller.openJourney(target)
                } label: {
                    HStack(spacing: 6) {
                        StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                        Text(person.name)
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.text)
                        Text(person.bond.title)
                            .interfaceFont(.system(size: 9))
                            .foregroundColor(StoryJourneyPalette.dim)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(journey.isRunning)
            }
        }
    }

    private var stageState: StoryJourneyState {
        let record = controller.storyJourney.record
        if record.people.isEmpty { return .empty }
        return record.people.allSatisfy { record.state(of: .person($0.id)) == .settled } ? .settled : .shown
    }
}

struct StoryJourneyStepRows: View {
    let controller: ScreenplayPlanningController
    @State private var showsAhead = false

    var body: some View {
        let journey = controller.storyJourney
        let record = journey.record
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState)
                Text(StoryJourneyStage.steps.title(in: record.form))
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                if record.form == .open {
                    Button {
                        controller.addJourneyStep()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(StoryJourneyPalette.dim)
                    .help("再走一步")
                    .disabled(journey.isRunning)
                }
            }
            ForEach(Array(record.steps.enumerated()), id: \.element.id) { index, step in
                StoryJourneyStepRow(controller: controller, index: index, step: step)
            }
            if record.form == .hero {
                // 还没走到的各站：只把下一站摆出来。后面的收着——先知道了后面全部，眼前这一站就没什么可选的了；
                // 想看这条路有多长时自己点开。
                let ahead = Array(record.stations.enumerated().dropFirst(record.steps.count))
                if let next = ahead.first {
                    StoryJourneyStationRow(controller: controller, station: next.element, number: next.offset + 1, isNext: true)
                }
                if ahead.count > 1 {
                    Button {
                        showsAhead.toggle()
                    } label: {
                        Text(showsAhead ? "后面的站收起来" : "后面还有 \(ahead.count - 1) 站，可以改、可以跳过")
                            .interfaceFont(.system(size: 9))
                            .foregroundColor(StoryJourneyPalette.dim)
                            .padding(.leading, 30)
                    }
                    .buttonStyle(.plain)
                    if showsAhead {
                        ForEach(ahead.dropFirst(), id: \.element.id) { index, station in
                            StoryJourneyStationRow(controller: controller, station: station, number: index + 1, isNext: false)
                        }
                    }
                }
                if !record.skippedStations.isEmpty {
                    Button("把跳过的 \(record.skippedStations.count) 站摆回来") { controller.restoreJourneyStations() }
                        .buttonStyle(.plain)
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(StoryJourneyPalette.accent)
                        .padding(.leading, 30)
                        .disabled(journey.isRunning)
                }
            }
            if record.steps.count >= 2 {
                StoryJourneyShape(controller: controller)
                    .padding(.leading, 12)
                    .padding(.top, 6)
            }
        }
    }

    private var stageState: StoryJourneyState {
        let record = controller.storyJourney.record
        if record.steps.isEmpty { return .empty }
        return record.steps.allSatisfy { record.state(of: .step($0.id)) == .settled } ? .settled : .shown
    }
}

/// 走过的一步。英雄之旅里前面带站名。
struct StoryJourneyStepRow: View {
    let controller: ScreenplayPlanningController
    let index: Int
    let step: StoryJourneyStep

    var body: some View {
        let journey = controller.storyJourney
        let target = StoryJourneyTarget.step(step.id)
        Button {
            controller.openJourney(target)
        } label: {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: journey.record.state(of: target), isCurrent: journey.target == target)
                Text("\(index + 1)")
                    .interfaceFont(.system(size: 10, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .frame(width: 14, alignment: .trailing)
                StoryJourneyDriftMark(drift: step.drift)
                VStack(alignment: .leading, spacing: 0) {
                    if let station = journey.record.station(at: index) {
                        Text(station.title)
                            .interfaceFont(.system(size: 9))
                            .foregroundColor(StoryJourneyPalette.accent.opacity(0.8))
                    }
                    Text(step.title.isEmpty ? step.action : step.title)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(StoryJourneyPalette.text)
                        .lineLimit(1)
                    if let noticed = journey.record.noticed(for: target) {
                        StoryJourneyNoticedLine(text: noticed)
                    }
                    if let grown = journey.record.grown(for: target).last {
                        StoryJourneyGrownLine(text: grown)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 正在出戏、摊牌时走不开（openJourney 不理）：灰着，不让人白点
        .disabled(journey.isRunning)
    }
}

/// 还没走到的一站。下一站点得开，再后面的只是让人看见这条路有多长。
struct StoryJourneyStationRow: View {
    let controller: ScreenplayPlanningController
    let station: StoryJourneyStation
    /// 它在这条路上排第几
    let number: Int
    let isNext: Bool

    var body: some View {
        let journey = controller.storyJourney
        let isCurrent: Bool = {
            if case .step(let id) = journey.target { return isNext && !journey.record.steps.contains { $0.id == id } }
            return false
        }()
        Button {
            controller.addJourneyStep()
        } label: {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: .empty, isCurrent: isCurrent)
                Text("\(number)")
                    .interfaceFont(.system(size: 10, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .frame(width: 14, alignment: .trailing)
                Text(station.title)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(isNext ? StoryJourneyPalette.text : StoryJourneyPalette.dim.opacity(0.6))
                Spacer(minLength: 0)
            }
            .padding(.leading, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isNext || journey.record.stake == nil || journey.isRunning)
        .help(station.plain)
    }
}

/// 一集一集：挨着的、演同一步的几集一批，一批一个回合。底下是写入各集大纲。
struct StoryJourneyEpisodeRows: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        let batches = controller.journeyBatches
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                StoryJourneyStateMark(state: stageState(batches))
                Text(StoryJourneyStage.episodes.title)
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Text("共 \(controller.journeyEpisodeTotal) 集")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim)
                Spacer(minLength: 0)
            }
            if batches.isEmpty {
                Text("收了场再分集")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .padding(.leading, 18)
            }
            ForEach(batches, id: \.episodes.lowerBound) { batch in
                Button {
                    controller.openJourney(.episode(batch.episodes.lowerBound))
                } label: {
                    HStack(spacing: 6) {
                        StoryJourneyStateMark(state: controller.journeyBatchState(batch),
                                              isCurrent: controller.journeyBatch == batch)
                        Text(ScreenplayPlanningController.journeyBatchTitle(batch))
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.text)
                        Text(journey.record.episodes.first { $0.episode == batch.episodes.lowerBound }?.title ?? "")
                            .interfaceFont(.system(size: 10))
                            .foregroundColor(StoryJourneyPalette.dim)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.leading, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(journey.isRunning)
            }
            if !journey.record.episodes.isEmpty {
                Button {
                    controller.adoptJourneyEpisodes()
                } label: {
                    Label("写入各集大纲", systemImage: "square.and.arrow.down.on.square")
                        .interfaceFont(.system(size: 11, weight: .medium))
                }
                .buttonStyle(.plain)
                .foregroundColor(StoryJourneyPalette.accent)
                .padding(.leading, 12)
                .padding(.top, 4)
                .help("只改故事页写过、你没动过的大纲卡；你自己的卡不碰。一步可撤销。")
                .disabled(controller.journeyDraftingEpisodes)
                ForEach(journey.adoptionNotes, id: \.self) { note in
                    Text(note)
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .padding(.leading, 12)
                }
            }
        }
    }

    private func stageState(_ batches: [StoryJourneyAllocation.Batch]) -> StoryJourneyState {
        let states = batches.map(controller.journeyBatchState)
        if states.isEmpty || states.allSatisfy({ $0 == .empty }) { return .empty }
        return states.allSatisfy { $0 == .settled } ? .settled : .shown
    }
}

/// 这部戏的形状：每一步之后他离要的东西有多远。一列是一步，越高越远。
/// 空心的是照 AI 说的近了远了推出来的，点一格就是你自己定的（实心）；再点同一格交还回去。
struct StoryJourneyShape: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let record = controller.storyJourney.record
        let levels = record.distances
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Text("形状")
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(StoryJourneyPalette.dim)
                Text("上远下近，点一格由你定")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim.opacity(0.7))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .bottom, spacing: 3) {
                    ForEach(Array(record.steps.enumerated()), id: \.element.id) { index, step in
                        VStack(spacing: 2) {
                            ForEach((0..<StoryJourneyRecord.distanceLevels).reversed(), id: \.self) { level in
                                Button {
                                    controller.setJourneyDistance(level, step: step.id)
                                } label: {
                                    Circle()
                                        .fill(fill(level: level, at: levels[index], own: step.distance != nil))
                                        .overlay(Circle().strokeBorder(Color.white.opacity(level == levels[index] ? 0.7 : 0.12)))
                                        .frame(width: 9, height: 9)
                                }
                                .buttonStyle(.plain)
                            }
                            Text("\(index + 1)")
                                .interfaceFont(.system(size: 8))
                                .foregroundColor(StoryJourneyPalette.dim)
                        }
                    }
                }
            }
            if record.runsFlat {
                Text("最近四步他一直停在同一格：这条线是平的。")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(StoryJourneyPalette.dim)
            }
        }
    }

    private func fill(level: Int, at current: Int, own: Bool) -> Color {
        guard level == current else { return .clear }
        return own ? StoryJourneyPalette.accent : Color.white.opacity(0.18)
    }
}

/// 这一步之后，离他要的东西近了还是远了。只看箭头朝哪：远了不是坏事，颜色不分好坏。
/// 箭头跟着下面的形状走（上远下近）：远了朝上、近了朝下，两处不能一个说上一个说下。
struct StoryJourneyDriftMark: View {
    let drift: StoryJourneyDrift?

    var body: some View {
        if let drift {
            Image(systemName: drift == .farther ? "arrow.up.right" : "arrow.down.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundColor(StoryJourneyPalette.dim)
                .help(drift == .closer ? "离他要的近了" : "离他要的远了")
        }
    }
}

struct StoryJourneySheet: View {
    let text: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("全剧一页").font(.headline)
                Spacer()
                Button("拷贝") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
                Button("好") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                Text(text)
                    .font(.system(size: 13))
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(18)
        .frame(width: 560, height: 620)
    }
}

// MARK: - 右：这一回合

struct StoryJourneyTurn: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        let state = controller.journeyTurnState
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StoryJourneyTurnHeader(controller: controller)
                if journey.target == .ending {
                    StoryJourneyEndingChoice(controller: controller)
                }
                if controller.journeyCanChooseForm {
                    StoryJourneyFormChoice(controller: controller)
                }
                if controller.journeyStationIndex != nil {
                    StoryJourneyStationEditor(controller: controller)
                }
                if controller.journeyLookBack != nil {
                    StoryJourneyLookBackCard(controller: controller)
                }
                if controller.journeyChoicePending {
                    StoryJourneyChoice(controller: controller)
                } else if state != .empty {
                    StoryJourneyResultCard(controller: controller)
                    StoryJourneyGrownCard(controller: controller)
                    if journey.target.stage.isScreened {
                        // 换了一处就是另一副牌：上一处逐张翻的那一趟不带过来
                        StoryJourneyCards(controller: controller)
                            .id(journey.target.key)
                    }
                    StoryJourneyVerdictBar(controller: controller, state: state)
                }
                StoryJourneyAsk(controller: controller, isRedraw: state != .empty)
                if let error = journey.errorMessage {
                    Text(error)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(BaguaPalette.hook)
                }
            }
            .frame(maxWidth: 620, alignment: .leading)
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

struct StoryJourneyTurnHeader: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .interfaceFont(.system(size: 20, weight: .bold))
                .foregroundColor(.white)
            Text(goal)
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.dim)
            if journey.record.runsTooSmooth, case .step = journey.target,
               journey.record.state(of: journey.target) == .empty {
                Text("他前面三步一路太顺了。这一步会让他丢点什么。")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(BaguaPalette.hook)
            }
        }
    }

    private var station: StoryJourneyStation? {
        guard case .step(let id) = controller.storyJourney.target else { return nil }
        return controller.storyJourney.record.station(for: id)
    }

    private var title: String {
        let journey = controller.storyJourney
        let form = journey.record.form
        switch journey.target {
        case .step(let id):
            if let station { return "第 \(controller.journeyStepNumber(id)) 站 · \(station.title)" }
            return "第 \(controller.journeyStepNumber(id)) 步"
        case .person:
            let stage = StoryJourneyStage.people.title(in: form)
            return controller.journeyBond.map { "\(stage) · \($0.title)" } ?? stage
        case .episode: return controller.journeyBatch.map(ScreenplayPlanningController.journeyBatchTitle) ?? "一集一集"
        default: return journey.target.stage.title(in: form)
        }
    }

    private var goal: String {
        station?.plain ?? controller.storyJourney.target.stage.goal(in: controller.storyJourney.record.form)
    }
}

/// 收场只由作者定：拿到了没有，交出了什么。
struct StoryJourneyEndingChoice: View {
    let controller: ScreenplayPlanningController
    @State private var paid = ""

    var body: some View {
        let ending = controller.storyJourney.record.ending
        VStack(alignment: .leading, spacing: 8) {
            Text("他要的那样东西，最后——")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            HStack(spacing: 8) {
                ForEach(StoryJourneyEnding.Got.allCases) { got in
                    BaguaOptionChip(option: got.title, selected: ending?.got == got) {
                        controller.setJourneyEnding(got: got)
                    }
                }
            }
            TextField("他最后交出了什么？", text: $paid, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 13))
                .foregroundColor(.white)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 8).fill(StoryJourneyPalette.card))
                .onChange(of: paid) { _, text in controller.setJourneyEnding(paid: text) }
        }
        .onAppear { paid = ending?.paid ?? "" }
        // 正在照它出戏：出回来的戏要和它对得上
        .disabled(controller.storyJourney.isDrafting)
    }
}

/// 这一处落出来的戏。
struct StoryJourneyResultCard: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let target = controller.storyJourney.target
        VStack(alignment: .leading, spacing: 8) {
            ForEach(controller.journeyLines(target)) { line in
                StoryJourneyEditableLine(controller: controller, line: line, target: target)
            }
            if let from = controller.journeyFrom(target) {
                Text("来自你说的：「\(from)」")
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.yours)
                    .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(StoryJourneyPalette.card))
        // 正在重出：这一处的字出完就换掉，这时改它白改
        .disabled(controller.storyJourney.isDrafting)
    }
}

/// 一栏字。能改的点进去直接改，离开那一栏就存。
/// 存到哪一处由这一栏自己带着：点了别处才存的那一下，不能落到新打开的一处上。
struct StoryJourneyEditableLine: View {
    let controller: ScreenplayPlanningController
    let line: StoryJourneyLineItem
    let target: StoryJourneyTarget
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if !line.label.isEmpty {
                Text(line.label)
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.accent)
                    .frame(width: 58, alignment: .leading)
            }
            if let key = line.key {
                TextField(line.label, text: $text, axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: line.label.isEmpty ? 15 : 13, weight: line.label.isEmpty ? .bold : .regular))
                    .foregroundColor(line.label.isEmpty ? .white : StoryJourneyPalette.text)
                    .lineSpacing(3)
                    .focused($focused)
                    .onChange(of: focused) { _, isFocused in
                        if !isFocused, text != line.text { controller.editJourneyLine(key, to: text, in: target, from: line.text) }
                    }
                    .help("点进去可以直接改")
            } else {
                Text(line.text)
                    .interfaceFont(.system(size: 13))
                    .foregroundColor(StoryJourneyPalette.text)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .onAppear { text = line.text }
        .onDisappear {
            if let key = line.key, text != line.text { controller.editJourneyLine(key, to: text, in: target, from: line.text) }
        }
    }
}

/// 一步戏的两版，走不同的路。作者挑一版，挑中的接着摊牌。
struct StoryJourneyChoice: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        let journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 10) {
            Text("它可以是这样，也可以是那样")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            if let own = controller.journeyOwnVersion {
                StoryJourneyOwnCard(text: own, disabled: journey.isRunning) {
                    controller.chooseJourneyOwn(settings: aiSettings)
                }
            }
            HStack(alignment: .top, spacing: 12) {
                if case .step(let id) = journey.target, let first = journey.record.steps.first(where: { $0.id == id }) {
                    StoryJourneyVersionCard(name: "甲", step: first, disabled: journey.isRunning) {
                        controller.chooseJourney(rival: false, settings: aiSettings)
                    }
                }
                if let rival = controller.journeyRival {
                    StoryJourneyVersionCard(name: "乙", step: rival, disabled: journey.isRunning) {
                        controller.chooseJourney(rival: true, settings: aiSettings)
                    }
                }
            }
            Text(controller.journeyOwnVersion == nil
                 ? "这只是两种样子，不是全部。都不是你看见的那样？在下面自己写一句，或再看一眼，照你看见的再出。"
                 : "你写的是这一步的正本；甲照你写的落，乙走了另一条路。留哪一版都行，留下以后每一栏还能改。")
                .interfaceFont(.system(size: 11))
                .foregroundColor(StoryJourneyPalette.dim)
        }
    }
}

/// 作者亲手写的那一版，摆在最前面：这是他的戏，AI 落的只是旁边的另外两种样子。
struct StoryJourneyOwnCard: View {
    let text: String
    let disabled: Bool
    let choose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("你写的")
                    .interfaceFont(.system(size: 11, weight: .bold))
                    .foregroundColor(StoryJourneyPalette.yours)
                Text(text)
                    .interfaceFont(.system(size: 13))
                    .foregroundColor(.white)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: choose) {
                Text("就用我这一句")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(StoryJourneyPalette.yours))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(StoryJourneyPalette.yours.opacity(0.45)))
    }
}

struct StoryJourneyVersionCard: View {
    let name: String
    let step: StoryJourneyStep
    let disabled: Bool
    let choose: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(name)
                    .interfaceFont(.system(size: 11, weight: .bold))
                    .foregroundColor(.black)
                    .frame(width: 20, height: 20)
                    .background(Circle().fill(StoryJourneyPalette.accent))
                Text(step.title)
                    .interfaceFont(.system(size: 14, weight: .bold))
                    .foregroundColor(.white)
            }
            Text(step.action)
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.text)
                .lineSpacing(3)
                .textSelection(.enabled)
            Text(step.hook)
                .interfaceFont(.system(size: 11))
                .foregroundColor(StoryJourneyPalette.accent)
            if let from = step.from {
                Text("来自你说的：「\(from)」")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.yours)
            }
            Spacer(minLength: 0)
            Button(action: choose) {
                Text("先走这一条")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.black)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(StoryJourneyPalette.yours))
            }
            .buttonStyle(.plain)
            .disabled(disabled)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12).fill(StoryJourneyPalette.card))
    }
}

/// 摊开的牌：观众会怎么猜、局面变了没有、前面有没有来路。只摆出来，不判。
/// 牌先扣着：翻之前作者可以先坐到观众席上猜一句，也可以直接翻。猜中猜不中都不算分。
struct StoryJourneyCards: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    /// 翻到第几张。nil 是都翻开了：只有作者刚翻牌时才逐张翻，牌不靠动画才看得见。
    @State private var revealed: Int?

    var body: some View {
        let journey = controller.storyJourney
        let current = controller.journeyScreening
        VStack(alignment: .leading, spacing: 8) {
            Text("观众席上的一种看法")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            if let current, current.faceDown == true {
                StoryJourneyFaceDown(controller: controller, count: current.guesses.count) {
                    deal(current.guesses.count)
                }
            } else if let current {
                if let foreseen = current.foreseen {
                    StoryJourneyForeseenLine(text: foreseen)
                }
                ForEach(Array(current.guesses.enumerated()), id: \.element.id) { index, guess in
                    if index < (revealed ?? .max) {
                        StoryJourneyGuessCard(guess: guess)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                }
                if (revealed ?? .max) >= current.guesses.count {
                    StoryJourneyFacts(screening: current)
                }
            } else if journey.isRunning {
                Text(journey.running ?? "")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.dim)
            } else {
                Button("这一处改过了，再让观众猜一次") { controller.screenJourney(settings: aiSettings) }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.accent)
            }
        }
    }

    /// 翻牌：一张一张翻开。
    private func deal(_ count: Int) {
        revealed = 0
        controller.flipJourneyCards()
        Task { @MainActor in
            for step in 1...max(1, count) {
                try? await Task.sleep(for: .milliseconds(320))
                withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { revealed = step }
            }
            revealed = nil
        }
    }
}

/// 牌还扣着。翻之前，作者先坐到观众席上猜一句：猜不猜都行，猜中猜不中都不算分。
struct StoryJourneyFaceDown: View {
    let controller: ScreenplayPlanningController
    let count: Int
    let flip: () -> Void

    var body: some View {
        @Bindable var journey = controller.storyJourney
        let guessed = !journey.foreseen.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ForEach(0..<max(1, count), id: \.self) { _ in
                    StoryJourneyCardBack()
                }
                Text("观众猜了 \(count) 种，牌还扣着")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.dim)
                    .padding(.leading, 4)
            }
            Text(controller.journeyForesightPrompt)
                .interfaceFont(.system(size: 13))
                .foregroundColor(StoryJourneyPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            TextField("我猜观众会以为……（可不猜）", text: $journey.foreseen, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 13))
                .foregroundColor(.white)
                .lineLimit(1...4)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.audience.opacity(0.08)))
            Button(action: flip) {
                Text(guessed ? "翻牌" : "不猜，直接翻")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(StoryJourneyPalette.audience))
            }
            .buttonStyle(.plain)
            .help("猜中猜不中都不算分。翻出来和你想的不一样的那张，是新消息。")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.audience.opacity(0.3)))
        // 正在出戏：出完了这一轮牌就换掉，这时猜、翻都白费
        .disabled(journey.isRunning)
        .opacity(journey.isRunning ? 0.5 : 1)
    }
}

/// 一张扣着的牌。
struct StoryJourneyCardBack: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(StoryJourneyPalette.audience.opacity(0.12))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(StoryJourneyPalette.audience.opacity(0.4)))
            .overlay(
                Image(systemName: "questionmark")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundColor(StoryJourneyPalette.audience)
            )
            .frame(width: 30, height: 42)
    }
}

/// 翻牌之前作者猜的那一句，和牌摆在一起。不算对错。
struct StoryJourneyForeseenLine: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("你猜的：「\(text)」")
                .interfaceFont(.system(size: 12))
                .foregroundColor(StoryJourneyPalette.text)
                .fixedSize(horizontal: false, vertical: true)
            Text("不算对错。和你想的不一样的那张，是新消息。")
                .interfaceFont(.system(size: 10))
                .foregroundColor(StoryJourneyPalette.dim)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.audience.opacity(0.3)))
    }
}

/// 观众的一个猜测。猜中、沾边、没猜中是同一种颜色：被猜中只是信息，不是错。
struct StoryJourneyGuessCard: View {
    let guess: StoryJourneyGuess

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(guess.verdict.title)
                .interfaceFont(.system(size: 10, weight: .bold))
                .foregroundColor(StoryJourneyPalette.audience)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().strokeBorder(StoryJourneyPalette.audience.opacity(0.6)))
                .fixedSize()
            VStack(alignment: .leading, spacing: 3) {
                Text(guess.text)
                    .interfaceFont(.system(size: 12))
                    .foregroundColor(StoryJourneyPalette.text)
                if let overlap = guess.overlap {
                    Text("对上的是：「\(overlap)」")
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card))
    }
}

/// 对照的人另外看到的几件事。它看得宽，只当参考；变没变、有没有来路，颜色都一样。
struct StoryJourneyFacts: View {
    let screening: StoryJourneyScreening

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let shifted = screening.shifted {
                Text(shifted ? "它说这一步之后变了：\(screening.shift ?? "")" : "它说这一步之后局面没变：它没找到一件收不回去的事。")
            }
            if screening.grounded == false {
                Text("它在前面没找到这一下的来路。")
            } else if let ground = screening.ground {
                Text("前面的来路：「\(ground)」")
            }
            Text("这只是一种看法，不是结论。")
                .foregroundColor(StoryJourneyPalette.dim.opacity(0.7))
        }
        .foregroundColor(StoryJourneyPalette.dim)
        .interfaceFont(.system(size: 10))
        .padding(.top, 2)
    }
}

/// 作者判：落定，或者往下看「换一个」。
struct StoryJourneyVerdictBar: View {
    let controller: ScreenplayPlanningController
    let state: StoryJourneyState

    var body: some View {
        let journey = controller.storyJourney
        HStack(spacing: 12) {
            if state == .settled {
                Label("先这样了", systemImage: "checkmark.circle.fill")
                    .interfaceFont(.system(size: 12, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.yours)
                Spacer(minLength: 0)
                Group {
                    if case .step = journey.target, journey.record.form == .open {
                        Button("再走一步") { controller.addJourneyStep() }
                        Button("去收场") { controller.openJourneyEnding() }
                    } else if case .step = journey.target, !journey.record.isJourneyComplete {
                        Button("下一站") { controller.addJourneyStep() }
                    } else if case .step = journey.target, controller.journeyBatches.isEmpty {
                        Text("各站走完了。左下角可以看全剧一页。")
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.dim)
                    } else {
                        Button("往下走") { controller.openJourneyFrontier() }
                    }
                }
                // 正在出戏、摊牌时走不开（openJourney 不理）：灰着，不让人白点
                .disabled(journey.isRunning)
            } else {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { controller.acceptJourney() }
                } label: {
                    Text("先这样，往下走")
                        .interfaceFont(.system(size: 13, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .background(Capsule().fill(StoryJourneyPalette.yours))
                }
                .buttonStyle(.plain)
                .disabled(journey.isRunning && journey.running != "盲猜观众在猜")
                Text("还没定死，随时可以回来改。")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.dim)
                Spacer(minLength: 0)
            }
        }
    }
}

/// 这个故事怎么走。两种走法并排摆着：一种是别人给的十二站，一种没有站。还什么都没落的时候可以换。
struct StoryJourneyFormChoice: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let form = controller.storyJourney.record.form
        VStack(alignment: .leading, spacing: 8) {
            Text("这个故事怎么走：可以是这样，也可以是那样")
                .interfaceFont(.system(size: 12, weight: .semibold))
                .foregroundColor(.white)
            HStack(alignment: .top, spacing: 10) {
                ForEach(StoryJourneyForm.allCases) { option in
                    Button {
                        controller.setJourneyForm(option)
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(option.title)
                                .interfaceFont(.system(size: 13, weight: .bold))
                                .foregroundColor(option == form ? StoryJourneyPalette.accent : .white)
                            Text(option.note)
                                .interfaceFont(.system(size: 10))
                                .foregroundColor(StoryJourneyPalette.dim)
                                .lineSpacing(2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card))
                        .overlay(RoundedRectangle(cornerRadius: 10)
                            .strokeBorder(option == form ? StoryJourneyPalette.accent.opacity(0.7) : Color.clear))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            // 正在出戏：这时不换走法（`setJourneyForm` 不理），灰着，不让人白点
            .disabled(controller.storyJourney.isRunning)
            Text("落下第一样以后，走法就不在这里换了；路上的站随时可以改。")
                .interfaceFont(.system(size: 10))
                .foregroundColor(StoryJourneyPalette.dim)
        }
    }
}

/// 这一站是谁给的叫法，在你这部戏里叫什么、做什么。可以改，没走到的可以跳过，也可以在前面加一站。
struct StoryJourneyStationEditor: View {
    let controller: ScreenplayPlanningController
    @State private var title = ""
    @State private var job = ""
    @State private var isOpen = false

    var body: some View {
        let journey = controller.storyJourney
        if let index = controller.journeyStationIndex, let station = journey.record.station(at: index) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(origin(of: station))
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    Button(isOpen ? "收起" : "改这一站") { isOpen.toggle() }
                        .buttonStyle(.plain)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(StoryJourneyPalette.accent)
                        .fixedSize()
                }
                if isOpen {
                    TextField("在你这部戏里，这一站叫什么", text: $title)
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 13, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(StoryJourneyPalette.card))
                        .onSubmit { controller.editJourneyStation(title: title, job: job) }
                        // 等的时候（出戏、出另一版、观众盲猜）不改：出戏和另一版都照原来的站名出，这时改名就对不上了
                        .disabled(journey.isRunning)
                    TextField("这一站做什么。空着也行：那就照站名和你这一回合说的话落", text: $job, axis: .vertical)
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 12))
                        .foregroundColor(StoryJourneyPalette.text)
                        .lineLimit(2...7)
                        .padding(8)
                        .background(RoundedRectangle(cornerRadius: 8).fill(StoryJourneyPalette.card))
                        .disabled(journey.isRunning)
                    HStack(spacing: 14) {
                        Button("存下") { controller.editJourneyStation(title: title, job: job) }
                            .foregroundColor(StoryJourneyPalette.yours)
                        if controller.journeyStationIsAhead {
                            Button("跳过这一站") { controller.skipJourneyStation() }
                            Button("在它前面加一站") { controller.insertJourneyStation() }
                        }
                        Spacer(minLength: 0)
                    }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .foregroundColor(StoryJourneyPalette.accent)
                    .disabled(journey.isRunning)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(0.08)))
            .task(id: station.id) {
                title = station.title
                job = station.job
                // 自己加的站还没写做什么：直接摆开让他写
                isOpen = station.isOwn && station.job.isEmpty
            }
        }
    }

    private func origin(of station: StoryJourneyStation) -> String {
        if station.isOwn { return "这一站是你加的。" }
        let original = StoryJourneyStation.station(station.number)?.title ?? station.title
        if station.edited == true { return "这一站你改过。起头是 Vogler 的「\(original)」。" }
        return "「\(original)」是 Vogler《作家之旅》里的叫法：一个人给的一种分法，不是规矩。在你这部戏里它可以叫别的、做别的。"
    }
}

/// 写正文时在这一处长出来的。以正文为准。
struct StoryJourneyGrownCard: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let grown = controller.storyJourney.record.grown(for: controller.storyJourney.target)
        if !grown.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("正文里长出来的", systemImage: "leaf")
                    .interfaceFont(.system(size: 11, weight: .semibold))
                    .foregroundColor(StoryJourneyPalette.accent)
                ForEach(Array(grown.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .interfaceFont(.system(size: 12))
                        .foregroundColor(StoryJourneyPalette.text)
                        .textSelection(.enabled)
                }
                Text("以正文为准。上面的字可以点进去直接改；也可以在下面照它再出。")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(StoryJourneyPalette.dim)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.accent.opacity(0.3)))
        }
    }
}

/// 一回合：先看一眼眼前 → 再看一眼 → 你先写这一处 → AI 照你写的落，再摆一种别的样子。
/// 默认只摊开「看眼前」那一个框；再看一眼、你先写、自己问自己一句各收成一行，行里就是那一问本身，点了才展开。
/// 一回合摆满了框就成了填表：同一件事当成活儿做，人就走神（Langer 的 work/play 实验）。说明都收进鼠标悬停里。
struct StoryJourneyAsk: View {
    let controller: ScreenplayPlanningController
    let isRedraw: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if isRedraw {
                    Text("它也可以是别的样子")
                        .interfaceFont(.system(size: 12, weight: .semibold))
                        .foregroundColor(.white)
                } else {
                    StoryJourneyLookAround(controller: controller)
                }
                StoryJourneyLookAgain(controller: controller)
                StoryJourneyOwnBox(controller: controller, isRedraw: isRedraw)
            }
            // 正在出戏：这一回合写的已经交出去了，没出成会原样放回这几栏。这时再写、换问、换看法，放回来就对不上了。
            // 「取消」在下面那一行，不锁
            .disabled(controller.storyJourney.isDrafting)
            if controller.journeyHasGuessed {
                Toggle("这一次避开观众猜到的那几种走向", isOn: Binding(
                    get: { controller.journeyAvoidsGuessed },
                    set: { controller.journeyAvoidsGuessed = $0 }))
                    .toggleStyle(.checkbox)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.text)
                    .help("被猜中只是一条信息，不是错。避不避开由你定；不勾，AI 就不刻意躲。")
                    // 这一趟已经照勾没勾发出去了，等的时候改了也赶不上它
                    .disabled(controller.storyJourney.isDrafting)
            }
            StoryJourneyDrawRow(controller: controller, isRedraw: isRedraw)
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.white.opacity(0.1)))
    }
}

/// 先看一眼：眼前的一问，或自己问自己一句。这一回合默认摊开的只有这里的回答框。
struct StoryJourneyLookAround: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        @Bindable var journey = controller.storyJourney
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("先看一眼")
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer(minLength: 0)
                Button("换一问") { controller.swapJourneyQuestions() }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(StoryJourneyPalette.accent)
            }
            ForEach(journey.questions, id: \.self) { question in
                StoryJourneyQuestionChip(question: question,
                                         selected: journey.ownQuestion.isEmpty && journey.chosenQuestion == question) {
                    journey.chosenQuestion = question
                    journey.ownQuestion = ""
                }
            }
            if controller.journeyAsksOwnOpen {
                StoryJourneyOwnQuestionField(text: $journey.ownQuestion)
            } else {
                Button {
                    journey.asksOwn = true
                } label: {
                    Label("或者，自己问自己一句", systemImage: "questionmark.bubble")
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(StoryJourneyPalette.accent)
                        .padding(.leading, 2)
                }
                .buttonStyle(.plain)
                .help("题库里的问法是别人起的。你自己问的那一句，才必然和你有关。")
            }
            TextField("看见什么写什么，一两句就行", text: $journey.answer, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 14))
                .foregroundColor(.white)
                .lineLimit(2...6)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.card))
        }
    }
}

/// 自己问自己的那一句：点开就能写。
struct StoryJourneyOwnQuestionField: View {
    @Binding var text: String
    @FocusState private var focused: Bool

    var body: some View {
        TextField("自己问自己一句", text: $text)
            .textFieldStyle(.plain)
            .interfaceFont(.system(size: 12))
            .foregroundColor(StoryJourneyPalette.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(text.isEmpty ? Color.white.opacity(0.08) : StoryJourneyPalette.accent.opacity(0.6)))
            .focused($focused)
            .task { focused = text.isEmpty }
            .help("题库里的问法是别人起的。你自己问的那一句，才必然和你有关。")
    }
}

/// 收成一行的那一栏：行里就是那一问本身，点了才展开。
struct StoryJourneyFoldedRow: View {
    let symbol: String
    let title: String
    let line: String
    /// 连着几回没写：这一行也淡下去，不再招呼
    var faded = false
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundColor(faded ? StoryJourneyPalette.dim : StoryJourneyPalette.yours)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .interfaceFont(.system(size: 11, weight: .semibold))
                        .foregroundColor(faded ? StoryJourneyPalette.dim : StoryJourneyPalette.yours)
                    Text(line)
                        .interfaceFont(.system(size: 12))
                        .foregroundColor(faded ? StoryJourneyPalette.dim : StoryJourneyPalette.text)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundColor(StoryJourneyPalette.dim)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(Color.white.opacity(faded ? 0.05 : 0.09)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 再看一眼：对着自己刚写的话，或刚出来的那版戏，换一种看法多看一眼，写下新看见的。
/// 六种看法轮着来。默认收成一行，那一行就是这一回合那一问（问法每回合换）；想写时点开。
/// 连着几回没写，那一行也淡下去。
struct StoryJourneyLookAgain: View {
    let controller: ScreenplayPlanningController
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var journey = controller.storyJourney
        if controller.journeyLooksAgainOpen {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "eye")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundColor(StoryJourneyPalette.yours)
                    Text("再看一眼 · \(journey.move.title)")
                        .interfaceFont(.system(size: 11, weight: .semibold))
                        .foregroundColor(StoryJourneyPalette.yours)
                    Spacer(minLength: 0)
                    // 写了字就不换看法、不收起：那一句是对着这一种看法写的
                    if journey.noticed.isEmpty {
                        Button("换一种看法") { controller.swapJourneyMove() }
                            .buttonStyle(.plain)
                            .interfaceFont(.system(size: 11))
                            .foregroundColor(StoryJourneyPalette.accent)
                        Button {
                            journey.asksAgain = false
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(StoryJourneyPalette.dim)
                        .help("收起来")
                    }
                }
                Text(controller.journeyMovePrompt)
                    .interfaceFont(.system(size: 13))
                    .foregroundColor(StoryJourneyPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                TextField("新看见的，写在这里（可不写）", text: $journey.noticed, axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 14))
                    .foregroundColor(.white)
                    .lineLimit(1...5)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.yours.opacity(0.08)))
                    .focused($focused)
                    .task { focused = true }
                if controller.journeyNoticeEchoes {
                    Text("这一句和你前面写的差不多。还有别的吗？没有也行。")
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(StoryJourneyPalette.dim)
                }
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.yours.opacity(0.25)))
        } else {
            StoryJourneyFoldedRow(symbol: "eye", title: "再看一眼 · \(journey.move.title)", line: controller.journeyMovePrompt,
                                  faded: controller.journeyIsQuiet) {
                journey.asksAgain = true
            }
            .help("想写的时候点开；不写也行。")
        }
    }
}

/// 你先写这一处。默认收成一行，点了才展开；写了，AI 照你写的落。
struct StoryJourneyOwnBox: View {
    let controller: ScreenplayPlanningController
    let isRedraw: Bool
    @FocusState private var focused: Bool

    var body: some View {
        @Bindable var journey = controller.storyJourney
        let title = isRedraw ? "这一处，你自己来写" : "然后，你先写"
        if controller.journeyWritesOwnOpen {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                        .font(.system(size: 10, weight: .semibold))
                    Text(title)
                        .interfaceFont(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 0)
                    if journey.own.isEmpty {
                        Button {
                            journey.writesOwn = false
                        } label: {
                            Image(systemName: "chevron.up")
                                .font(.system(size: 9, weight: .semibold))
                        }
                        .buttonStyle(.plain)
                        .foregroundColor(StoryJourneyPalette.dim)
                        .help("收起来")
                    }
                }
                .foregroundColor(StoryJourneyPalette.yours)
                TextField(controller.journeyOwnPrompt + "（可不写）", text: $journey.own, axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 14))
                    .foregroundColor(.white)
                    .lineLimit(2...6)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.yours.opacity(0.08)))
                    .focused($focused)
                    .task { focused = true }
                    .help(ownNote)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.yours.opacity(0.25)))
        } else {
            StoryJourneyFoldedRow(symbol: "pencil", title: title, line: controller.journeyOwnPrompt) {
                journey.writesOwn = true
            }
            .help(ownNote)
        }
    }

    private var ownNote: String {
        if case .step = controller.storyJourney.target {
            return "你写了，AI 照你写的落一版，再走另一条路落一版，和你这一句摆在一起，留哪个由你。不写也能出，只是那就全是 AI 的。"
        }
        return "你写了，AI 就照你写的把各栏落出来，不替你改主意。不写也能出，只是那就全是 AI 的。"
    }
}

/// 出戏那一行：按钮、取消、出不了戏的缘故。
struct StoryJourneyDrawRow: View {
    let controller: ScreenplayPlanningController
    let isRedraw: Bool
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        let journey = controller.storyJourney
        let wrote = !journey.own.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        HStack(spacing: 10) {
            Button {
                controller.drawJourney(settings: aiSettings)
            } label: {
                HStack(spacing: 6) {
                    if journey.isRunning { ProgressView().controlSize(.small) }
                    Text(journey.running ?? drawTitle(wrote: wrote))
                        .interfaceFont(.system(size: 13, weight: .bold))
                }
                .foregroundColor(.black)
                .padding(.horizontal, 18)
                .padding(.vertical, 7)
                .background(Capsule().fill(StoryJourneyPalette.accent))
            }
            .buttonStyle(.plain)
            .disabled(journey.isRunning || controller.journeyBlocker != nil)
            .opacity(controller.journeyBlocker == nil ? 1 : 0.4)
            .help("你写的话会随这次请求发给模型。")
            if journey.isRunning {
                Button("取消") { controller.cancelJourney() }
                    .buttonStyle(.plain)
                    .interfaceFont(.system(size: 12, weight: .medium))
                    .foregroundColor(BaguaPalette.hook)
                    .help("停下这一趟；已经出好的戏留着")
            }
            if let blocker = controller.journeyBlocker {
                Text(blocker)
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(BaguaPalette.hook)
            }
        }
    }

    private func drawTitle(wrote: Bool) -> String {
        if wrote { return isRedraw ? "照我写的再落" : "照我写的落" }
        return isRedraw ? "照这样再出" : "出戏"
    }
}

/// 回头看一眼：走过几站，挑一处先这样了的，知道了后面的事再看它。只问一句，写不写由你。
/// 那一问默认收成一行（这一回合摊开的仍只有「看眼前」那一个框），点了才摊开写字的地方。
struct StoryJourneyLookBackCard: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        @Bindable var journey = controller.storyJourney
        if let look = controller.journeyLookBack {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.uturn.backward")
                        .font(.system(size: 10, weight: .semibold))
                    Text("回头看一眼 · \(look.label)")
                        .interfaceFont(.system(size: 11, weight: .semibold))
                    Spacer(minLength: 0)
                    Button("这次不看") { controller.skipJourneyLookBack() }
                        .buttonStyle(.plain)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(StoryJourneyPalette.dim)
                }
                .foregroundColor(StoryJourneyPalette.yours)
                VStack(alignment: .leading, spacing: 2) {
                    if !look.step.title.isEmpty {
                        Text(look.step.title)
                            .interfaceFont(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                    }
                    Text(look.step.action)
                        .interfaceFont(.system(size: 11))
                        .foregroundColor(StoryJourneyPalette.dim)
                        .lineLimit(2)
                }
                .padding(.leading, 16)
                if controller.journeyLooksBackOpen {
                    StoryJourneyLookBackField(prompt: look.prompt, text: $journey.lookBack) {
                        journey.looksBack = false
                    }
                } else {
                    StoryJourneyFoldedRow(symbol: "eye", title: "知道了后面的事，再看它", line: look.prompt) {
                        journey.looksBack = true
                    }
                    .help("想写的时候点开；不写也行。")
                }
                HStack(spacing: 14) {
                    if controller.journeyLooksBackOpen {
                        Button("记下") { controller.noteJourneyLookBack() }
                            .foregroundColor(StoryJourneyPalette.yours)
                            .disabled(journey.lookBack.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .help("记在那一处，算它新看见的；那一处仍是先这样了的。")
                    }
                    Button("回到那一处") { controller.openJourneyLookBack() }
                        .foregroundColor(StoryJourneyPalette.accent)
                        .help("回到那一处：看着它改，或照你新看见的再出一版。写了的先记下。")
                    Spacer(minLength: 0)
                }
                .buttonStyle(.plain)
                .interfaceFont(.system(size: 11, weight: .medium))
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 10).strokeBorder(StoryJourneyPalette.yours.opacity(0.3)))
            // 正在出戏：这时写的字，出完了卡片一收就看不见了
            .disabled(journey.isRunning)
        }
    }
}

/// 回头看摊开以后：那一问，和写字的地方。没写字时可以再收起来。
struct StoryJourneyLookBackField: View {
    let prompt: String
    @Binding var text: String
    let fold: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(prompt)
                    .interfaceFont(.system(size: 13))
                    .foregroundColor(StoryJourneyPalette.text)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if text.isEmpty {
                    Button(action: fold) {
                        Image(systemName: "chevron.up")
                            .font(.system(size: 9, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(StoryJourneyPalette.dim)
                    .help("收起来")
                }
            }
            TextField("现在再看它，写在这里（可不写）", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 13))
                .foregroundColor(.white)
                .lineLimit(1...4)
                .padding(10)
                .background(RoundedRectangle(cornerRadius: 10).fill(StoryJourneyPalette.yours.opacity(0.08)))
                .focused($focused)
                .task { focused = text.isEmpty }
        }
    }
}

struct StoryJourneyQuestionChip: View {
    let question: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 10))
                    .foregroundColor(selected ? StoryJourneyPalette.accent : StoryJourneyPalette.dim)
                Text(question)
                    .interfaceFont(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundColor(selected ? .white : StoryJourneyPalette.text)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

#if DEBUG
import SwiftData

/// 预览用：一部走到第二站的戏。
@MainActor
private enum StoryJourneyPreviewRig {
    enum Scene {
        /// 第二站出了戏，牌还扣着
        case faceDown
        /// 作者先猜了一句，翻开了
        case flipped
        /// 三版并排：作者那一句、甲、乙
        case choosing
        /// 走过三站，到了第四站：回头看第一站
        case lookBack
    }

    static func controller(_ scene: Scene) -> ScreenplayPlanningController? {
        guard let container = try? ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
                                                  configurations: ModelConfiguration(isStoredInMemoryOnly: true)) else { return nil }
        let context = container.mainContext
        let project = StoryProject(title: "故事页预览")
        context.insert(project)
        _ = StoryEpisodeStore.ensureLegacyEpisode(project: project, in: context)
        guard let state = try? ProjectPersistenceStore.screenplayState(for: project, in: context) else { return nil }
        let session = ScreenplayStudioSession(project: project, workspace: state, modelContext: context,
                                              editor: FountainEditorController())
        let controller = ScreenplayPlanningController(session: session)
        keep = container

        var record = StoryJourneyRecord()
        record.who = StoryJourneyWho(name: "梅素芬", identity: "县纺织厂挡车工，三十四岁", task: "在留岗名单定下来之前，把当年签给弟弟的让岗字据要回来")
        record.stake = StoryJourneyStake(want: "保住工位和那间筒子楼", fear: "母亲知道字是她自己签的", block: "弟弟管着名单", price: "当着全家把字据的来历说破")
        record.world = StoryJourneyWorld(places: [StoryJourneyPlace(name: "细纱车间", detail: "三班倒，说话靠喊")],
                                         rules: [StoryJourneyRule(rule: "一户只能留一个岗", price: "另一个买断回家")])
        record.people = [
            StoryJourneyPerson(name: "梅素林", identity: "弟弟，厂办副主任", bond: .shadow, want: "把自己和妻子都留在名单上", pull: "嘴上叫姐，名单一个字不松"),
            StoryJourneyPerson(name: "老孔", identity: "保全工，她的师傅", bond: .mentor, want: "退休前把徒弟的事办了", pull: "不说话，替她把机器停了")
        ]
        record.steps = [
            StoryJourneyStep(title: "饭盒摆在门口", action: "梅素芬把搪瓷饭盒敞着盖摆在厂办门口，连摆五天。", hook: "梅素林哪天才会打开那个抽屉？", drift: .closer),
            StoryJourneyStep(title: "袖口擦三下", action: "梅素林独自回厂办，钢笔在袖口上擦了三下，把姐姐的名字划进了买断栏。", hook: "她什么时候会发现那一笔是弟弟亲手落下的？",
                             drift: .farther, from: "他只在签不想签的东西时这样")
        ]
        for target in [StoryJourneyTarget.who, .stake, .world] + record.people.map({ .person($0.id) }) + [.step(record.steps[0].id)] {
            record.accept(target)
        }
        record.notes[StoryJourneyTarget.step(record.steps[0].id).key] = [
            StoryJourneyNote(kind: .noticed, answer: "从门卫那边看，她摆的不是饭盒，是一张谁都得绕着走的状子")
        ]
        record.usedMoves = ["notice", "seat"]
        var current = StoryJourneyTarget.step(record.steps[1].id)
        let guesses = [
            StoryJourneyGuess(text: "梅素芬当场发现名单被改，姐弟在厂办翻脸。", verdict: .miss),
            StoryJourneyGuess(text: "梅素林瞒着姐姐把她的名字报了上去。", verdict: .hit, overlap: "把姐姐的名字划进了买断栏"),
            StoryJourneyGuess(text: "老孔替她出头，去厂办查档案。", verdict: .near)
        ]
        switch scene {
        case .faceDown, .flipped:
            record.record(StoryJourneyScreening(
                guesses: guesses, grounded: true, ground: "弟弟管着名单", shifted: true, shift: "弟弟亲手把她划进了买断",
                tested: record.fingerprint(for: current), faceDown: scene == .faceDown ? true : nil,
                foreseen: scene == .flipped ? "弟弟到最后还是会护着姐姐" : nil, drift: .farther), for: current)
            // 牌扣着时近了远了还没落到这一步上：故事线上没有箭头
            if scene == .faceDown { record.steps[1].drift = nil }
        case .choosing:
            record.owns[current.key] = "素林没划名字，把钢笔搁在名单上，回家吃饭去了"
            record.rivals[current.key] = StoryJourneyStep(
                id: record.steps[1].id, title: "名单贴在食堂", action: "梅素林没划那一笔。他把草表原样贴到了食堂门口，姐姐和他妻子的名字并排，底下写着：一户留一个，本周五前自己报。",
                hook: "周五之前，是姐姐先去报，还是弟媳先去？")
        case .lookBack:
            record.steps.append(StoryJourneyStep(title: "名单贴出来", action: "厂办把留岗名单贴在食堂门口，梅素芬的名字排在买断栏第一行。",
                                                 hook: "她先去找弟弟，还是先回家？", drift: .farther))
            for step in record.steps { record.accept(.step(step.id)) }
            current = .step(UUID())
        }
        controller.storyJourney.record = record
        controller.storyJourney.loaded = true
        controller.openJourney(current)
        return controller
    }

    private static var keep: ModelContainer?

    @ViewBuilder
    static func page(_ scene: Scene) -> some View {
        if let controller = controller(scene) {
            StoryJourneyWorkspace(controller: controller)
                .environment(AISettingsStore())
        } else {
            Text("预览搭不起来")
        }
    }
}

#Preview("故事页", traits: .fixedLayout(width: 1100, height: 760)) {
    StoryJourneyPreviewRig.page(.faceDown)
}

#Preview("翻牌以后", traits: .fixedLayout(width: 1100, height: 760)) {
    StoryJourneyPreviewRig.page(.flipped)
}

#Preview("二选一", traits: .fixedLayout(width: 1100, height: 760)) {
    StoryJourneyPreviewRig.page(.choosing)
}

#Preview("回头看", traits: .fixedLayout(width: 1100, height: 760)) {
    StoryJourneyPreviewRig.page(.lookBack)
}
#endif
