import AppKit
import SwiftUI

/// 八卦详情栏里可以改的那几区：人物、八折、分集、立世界。每一行是独立的小结构体，
/// 改一个字就标「作者改过」，0.8 秒后存盘，离开输入框时马上存；重推时作者改过的原样留着。
enum BaguaPalette {
    static let gold = Color(red: 0.95, green: 0.82, blue: 0.40)
    static let hook = Color(red: 1.0, green: 0.62, blue: 0.45)
    static let edited = Color(red: 0.45, green: 0.85, blue: 0.55)
}

// MARK: - 小件

/// 一栏可改的字：标签在左，字在右。
struct BaguaEditLine: View {
    let controller: ScreenplayPlanningController
    let label: String
    @Binding var text: String
    var size: CGFloat = 10
    var color: Color = .white.opacity(0.82)
    var weight: NSFont.Weight = .regular
    @FocusState private var focused: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .interfaceFont(.system(size: 9))
                .foregroundColor(BaguaPalette.gold.opacity(0.85))
                .frame(width: 30, alignment: .leading)
            TextField(label, text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: size, weight: weight))
                .foregroundColor(color)
                .lineLimit(1...6)
                .focused($focused)
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { controller.flushBaguaEdits() }
                }
        }
    }
}

/// 「作者改过」：重推时这一条原样留着
struct BaguaEditedBadge: View {
    var body: some View {
        Text("作者改过")
            .interfaceFont(.system(size: 8, weight: .semibold))
            .foregroundColor(.black)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(BaguaPalette.edited))
            .help("重推时这一条原样留着，写进计划时也照你改的写")
    }
}

/// 上一次写入或推演留给作者的话
struct BaguaAdoptionNotesView: View {
    let notes: [String]

    var body: some View {
        if !notes.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                ForEach(notes, id: \.self) { note in
                    HStack(alignment: .top, spacing: 4) {
                        Image(systemName: "info.circle")
                            .font(.system(size: 9))
                            .foregroundColor(BaguaPalette.gold)
                        Text(note)
                            .interfaceFont(.system(size: 9))
                            .foregroundColor(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

// MARK: - 卦象：主爻与大象

/// 以何为主（朱熹《考变占》）、动爻落在哪一折、本卦与变卦的大象。都由程序给出。
struct BaguaGoverningView: View {
    let cast: BaguaCast

    var body: some View {
        let governing = cast.governing
        let folds = BaguaRitualService.movingFolds(cast)
        VStack(alignment: .leading, spacing: 4) {
            Text("主爻：\(governing.summary)")
                .interfaceFont(.system(size: 10))
                .foregroundColor(BaguaPalette.gold)
                .fixedSize(horizontal: false, vertical: true)
            if !folds.isEmpty {
                Text("动爻落折：" + folds.joined(separator: "；"))
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let line = BaguaDaXiang.line(for: cast.primary) {
                Text("本卦大象：\(line)")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !cast.movingLines.isEmpty, let line = BaguaDaXiang.line(for: cast.relating) {
                Text("变卦大象：\(line)")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// 解卦里引号中的句子，在大象、易理底座与作者原话里都没找到的
struct BaguaUnverifiedQuotesView: View {
    let quotes: [String]

    var body: some View {
        if !quotes.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("未核对的引文（大象表、易理底座和你的原话里都没找到）：")
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(BaguaPalette.hook)
                ForEach(quotes, id: \.self) { quote in
                    Text("「\(quote)」")
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(.white.opacity(0.65))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

// MARK: - 生旦谱

struct BaguaPersonaEditRow: View {
    let controller: ScreenplayPlanningController
    let persona: BaguaPersona

    private func binding(_ field: BaguaPersona.Field) -> Binding<String> {
        let id = persona.id
        return Binding(
            get: { controller.baguaRitualSession.personas.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaPersona(id, field, $0) }
        )
    }

    var body: some View {
        let appearances = controller.baguaRitualSession.appearances[persona.name]
        HStack(alignment: .top, spacing: 8) {
            Text(persona.trigram.symbol)
                .font(.system(size: 14))
                .foregroundColor(persona.trigram.themeColor)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    TextField("名字", text: binding(.name))
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                        .frame(maxWidth: 120)
                    TextField("行当", text: binding(.role))
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(persona.trigram.themeColor)
                        .frame(width: 34)
                    Text("\(persona.trigram.rawValue) · \(persona.relation) · \(persona.wuXing.rawValue)")
                        .interfaceFont(.system(size: 8))
                        .foregroundColor(persona.trigram.themeColor)
                        .help("卦位与六亲位由程序按五行算定")
                    Spacer(minLength: 0)
                    if persona.isAuthorEdited { BaguaEditedBadge() }
                }
                BaguaEditLine(controller: controller, label: "要", text: binding(.desire), size: 9)
                BaguaEditLine(controller: controller, label: "付", text: binding(.cost), size: 9)
                BaguaEditLine(controller: controller, label: "牵缠", text: binding(.tieToMain), size: 9,
                              color: .white.opacity(0.6))
                Text(BaguaCastingIndex.label(for: appearances))
                    .interfaceFont(.system(size: 8))
                    .foregroundStyle(.white.opacity(0.45))
                    .help("只认正文人物行上一字不差的名字")
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.03)))
    }
}

/// 人物之间的五行生克，程序算定，只读
struct BaguaBondsList: View {
    let personas: [BaguaPersona]

    var body: some View {
        let bonds = BaguaPersonaBond.web(of: personas)
        if !bonds.isEmpty {
            VStack(alignment: .leading, spacing: 3) {
                Text("人物生克（程序按五行算定）")
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(BaguaPalette.gold.opacity(0.85))
                ForEach(Array(bonds.enumerated()), id: \.offset) { _, bond in
                    Text(bond.text)
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(.white.opacity(0.62))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.02)))
        }
    }
}

// MARK: - 周天八折

struct BaguaFoldEditRow: View {
    let controller: ScreenplayPlanningController
    let fold: BaguaArcFold

    private func binding(_ field: BaguaArcFold.Field) -> Binding<String> {
        let id = fold.id
        return Binding(
            get: { controller.baguaRitualSession.folds.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaFold(id, field, $0) }
        )
    }

    var body: some View {
        let session = controller.baguaRitualSession
        let template = BaguaZhouTian.fold(for: fold.trigram)
        let anchors = session.cast.map { BaguaZhouTian.anchors(for: $0)[fold.index] ?? [] } ?? []
        HStack(alignment: .top, spacing: 8) {
            Text("\(fold.index)")
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(.black)
                .frame(width: 20, height: 20)
                .background(Circle().fill(fold.trigram.themeColor))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    TextField("折目", text: binding(.title))
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 11, weight: .bold))
                        .foregroundColor(.white)
                    Text("\(fold.trigram.rawValue) · \(template?.messageHexagram ?? "")")
                        .interfaceFont(.system(size: 8))
                        .foregroundColor(fold.trigram.themeColor)
                        .fixedSize()
                    if fold.isAuthorEdited { BaguaEditedBadge() }
                }
                ForEach(anchors, id: \.self) { anchor in
                    Text("定象：\(anchor)")
                        .interfaceFont(.system(size: 8))
                        .foregroundColor(BaguaPalette.gold.opacity(0.75))
                        .fixedSize(horizontal: false, vertical: true)
                }
                BaguaEditLine(controller: controller, label: "关目", text: binding(.guanMu), size: 9)
                BaguaEditLine(controller: controller, label: "动作", text: binding(.action), size: 9,
                              color: .white.opacity(0.65))
                BaguaEditLine(controller: controller, label: "反扣", text: binding(.reversal), size: 9,
                              color: BaguaPalette.hook)
                BaguaFoldProgressLine(progress: session.foldProgress[fold.index] ?? [])
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.03)))
    }
}

/// 这一折之下各集写到哪：没字、动笔、到篇幅
struct BaguaFoldProgressLine: View {
    let progress: [BaguaEpisodeProgress]

    static func mark(_ level: BaguaEpisodeProgress.Level) -> String {
        switch level {
        case .empty: return "○"
        case .started: return "◐"
        case .reached: return "●"
        }
    }

    var body: some View {
        if !progress.isEmpty {
            let reached = progress.filter { $0.level == .reached }.count
            let started = progress.filter { $0.level == .started }.count
            Text("正文：" + progress.map { "第\($0.episode)集\(Self.mark($0.level))" }.joined(separator: " ")
                 + "（到篇幅\(reached)，动笔\(started)）")
                .interfaceFont(.system(size: 8))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(2)
                .help("○ 没字 · ◐ 动笔 · ● 到作品框架的每集篇幅")
        }
    }
}

// MARK: - 分集纪

struct BaguaEpisodeEditRow: View {
    let controller: ScreenplayPlanningController
    let outline: BaguaZhouTianEpisode
    let ending: BaguaEndingMode

    private func binding(_ field: BaguaZhouTianEpisode.Field) -> Binding<String> {
        let id = outline.id
        return Binding(
            get: { controller.baguaRitualSession.episodeOutlines.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaEpisode(id, field, $0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                Text("第 \(outline.episode) 集")
                    .interfaceFont(.system(size: 10, weight: .bold))
                    .foregroundColor(BaguaPalette.gold)
                    .fixedSize()
                TextField("戏题", text: binding(.title))
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 11, weight: .semibold))
                    .foregroundColor(.white)
                if outline.isAuthorEdited { BaguaEditedBadge() }
                Text("\(outline.foldLabel) · \(outline.trigramRaw)卦")
                    .interfaceFont(.system(size: 8))
                    .foregroundColor(outline.trigram.themeColor)
                    .fixedSize()
            }
            BaguaEditLine(controller: controller, label: "情境", text: binding(.situation), size: 9)
            BaguaEditLine(controller: controller, label: "交锋", text: binding(.conflict), size: 9,
                          color: .white.opacity(0.65))
            BaguaEditLine(controller: controller, label: ending == .gather ? "收煞" : "留扣",
                          text: binding(.cliffhanger), size: 9, color: BaguaPalette.hook)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.03)))
    }
}

/// 全剧收场：按作品框架（最后一集大收煞），或改成留扣（留给续集、下一季）
struct BaguaEndingPicker: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let session = controller.baguaRitualSession
        let total = controller.baguaEpisodeTotal
        HStack(spacing: 6) {
            Text(total == 1 ? "收场" : "第\(total)集收场")
                .interfaceFont(.system(size: 9))
                .foregroundStyle(.secondary)
            Picker("收场", selection: Binding(
                get: { controller.baguaRitualSession.endingOverride == .hook },
                set: { controller.setBaguaEndingOverride($0 ? .hook : nil) }
            )) {
                Text("大收煞 · 收拢").tag(false)
                Text("留扣 · 待续").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)
            .disabled(session.isRunning)
        }
        .help(controller.baguaFinalEnding.rule)
    }
}

/// 从第 N 集起重推：之前的集为定局（已写正文的以正文结尾为准），作者改过的集都留着
struct BaguaRerunFromControl: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var start = 1

    var body: some View {
        let total = controller.baguaEpisodeTotal
        HStack(spacing: 6) {
            Text("从第")
                .interfaceFont(.system(size: 10))
            Stepper(value: $start, in: 1...max(1, total)) {
                Text("\(min(start, total))")
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .monospacedDigit()
            }
            .fixedSize()
            Text("集起重推")
                .interfaceFont(.system(size: 10))
            Button {
                controller.rerunBaguaEpisodes(from: min(start, total), settings: aiSettings)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(controller.baguaRitualSession.isRunning || controller.baguaRitualSession.oracle == nil)
            .help("之前的集为定局：已写正文的以正文结尾为准；你改过的集不论前后都留着")
        }
    }
}

// MARK: - 立世界

struct BaguaWorldSection: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings

    var body: some View {
        let session = controller.baguaRitualSession
        let world = session.world
        VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("立世界 · 三才")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                Text("天时、地利、人事：时代由你在作品框架里写，八卦只在这个框里取象落位")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            BaguaWorldFrameLine(controller: controller)

            if let world, !world.isEmpty {
                BaguaWorldHeavenRows(controller: controller, world: world)
                if !world.places.isEmpty {
                    Text("地 · 地点")
                        .interfaceFont(.system(size: 9, weight: .semibold))
                        .foregroundColor(BaguaPalette.gold.opacity(0.85))
                    ForEach(world.places) { place in
                        BaguaPlaceEditRow(controller: controller, place: place)
                    }
                }
                if !world.props.isEmpty {
                    Text("地 · 物件")
                        .interfaceFont(.system(size: 9, weight: .semibold))
                        .foregroundColor(BaguaPalette.gold.opacity(0.85))
                    ForEach(world.props) { prop in
                        BaguaPropEditRow(controller: controller, prop: prop)
                    }
                }
                if !world.rules.isEmpty || !world.factions.isEmpty {
                    Text("人 · 规矩与势力")
                        .interfaceFont(.system(size: 9, weight: .semibold))
                        .foregroundColor(BaguaPalette.gold.opacity(0.85))
                    ForEach(world.rules) { rule in
                        BaguaRuleEditRow(controller: controller, rule: rule)
                    }
                    ForEach(world.factions) { faction in
                        BaguaFactionEditRow(controller: controller, faction: faction)
                    }
                }
            }

            BaguaWorldActions(controller: controller)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }
}

/// 立世界一区里的时代与世界：只读一行。在作品框架或立世界的问卡里写。
struct BaguaWorldFrameLine: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let world = controller.frame.world.trimmingCharacters(in: .whitespacesAndNewlines)
        Text(world.isEmpty ? "时代与世界还没写：在上面的作品框架，或立世界的问卡里写" : "时代与世界：\(world)")
            .interfaceFont(.system(size: 9))
            .foregroundColor(world.isEmpty ? BaguaPalette.hook : .white.opacity(0.7))
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// 作品框架的「时代与世界」：空着就先在这里写下，写好之前立世界推不了。立世界的问卡里用。
struct BaguaWorldFrameField: View {
    let controller: ScreenplayPlanningController
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        let world = controller.frame.world.trimmingCharacters(in: .whitespacesAndNewlines)
        if world.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text("先写下这部戏的时代与世界（存进作品框架）")
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(BaguaPalette.hook)
                HStack(spacing: 6) {
                    TextField("例如：明末，江南漕运小城", text: $draft)
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 10))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
                        .focused($focused)
                        .onSubmit(save)
                    Button("存进作品框架", action: save)
                        .buttonStyle(.bordered)
                        .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        } else {
            Text("时代与世界：\(world)")
                .interfaceFont(.system(size: 9))
                .foregroundColor(.white.opacity(0.7))
                .fixedSize(horizontal: false, vertical: true)
                .help("在作品框架里改")
        }
    }

    private func save() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        controller.setBaguaWorldFrame(text)
        draft = ""
    }
}

/// 天：大势、时限与八折各一个时点
struct BaguaWorldHeavenRows: View {
    let controller: ScreenplayPlanningController
    let world: BaguaWorld

    private func binding(_ field: BaguaWorld.Field) -> Binding<String> {
        Binding(
            get: { controller.baguaRitualSession.world?[field: field] ?? "" },
            set: { controller.editBaguaWorld(field, $0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Text("天 · 时")
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(BaguaPalette.gold.opacity(0.85))
                if world.currentsEdited == true { BaguaEditedBadge() }
            }
            BaguaEditLine(controller: controller, label: "大势", text: binding(.currents), size: 9)
            BaguaEditLine(controller: controller, label: "时限", text: binding(.deadline), size: 9,
                          color: BaguaPalette.hook)
            ForEach(world.timeline.sorted { $0.foldIndex < $1.foldIndex }) { point in
                BaguaMomentEditRow(controller: controller, point: point)
            }
        }
    }
}

struct BaguaMomentEditRow: View {
    let controller: ScreenplayPlanningController
    let point: BaguaTimePoint

    var body: some View {
        let id = point.id
        let trigram = BaguaZhouTian.order[max(0, min(7, point.foldIndex - 1))]
        BaguaEditLine(
            controller: controller,
            label: "\(point.foldIndex)\(trigram.rawValue)",
            text: Binding(
                get: { controller.baguaRitualSession.world?.timeline.first { $0.id == id }?.moment ?? "" },
                set: { controller.editBaguaMoment(id, $0) }
            ),
            size: 9,
            color: .white.opacity(0.65)
        )
    }
}

struct BaguaPlaceEditRow: View {
    let controller: ScreenplayPlanningController
    let place: BaguaPlace

    private func binding(_ field: BaguaPlace.Field) -> Binding<String> {
        let id = place.id
        return Binding(
            get: { controller.baguaRitualSession.world?.places.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaPlace(id, field, $0) }
        )
    }

    var body: some View {
        HStack(alignment: .top, spacing: 6) {
            Text(place.trigram?.symbol ?? "·")
                .font(.system(size: 12))
                .foregroundColor(place.trigram?.themeColor ?? .white)
                .frame(width: 16)
                .help(place.trigram.map { "\($0.rawValue)：\(BaguaXiangLei.things(for: $0))" } ?? "")
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    TextField("地点", text: binding(.name))
                        .textFieldStyle(.plain)
                        .interfaceFont(.system(size: 10, weight: .semibold))
                        .foregroundColor(.white)
                    if place.isAuthorEdited { BaguaEditedBadge() }
                }
                TextField("这里什么样、谁常在、会发生什么", text: binding(.detail), axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(.white.opacity(0.7))
                    .lineLimit(1...4)
            }
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.03)))
    }
}

struct BaguaPropEditRow: View {
    let controller: ScreenplayPlanningController
    let prop: BaguaProp

    private func binding(_ field: BaguaProp.Field) -> Binding<String> {
        let id = prop.id
        return Binding(
            get: { controller.baguaRitualSession.world?.props.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaProp(id, field, $0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                TextField("物件", text: binding(.name))
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                TextField("在哪", text: binding(.place))
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .frame(width: 90)
                if prop.isAuthorEdited { BaguaEditedBadge() }
            }
            TextField("它是什么、谁想要、落到谁手里会怎样", text: binding(.detail), axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 9))
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(1...4)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.03)))
    }
}

struct BaguaRuleEditRow: View {
    let controller: ScreenplayPlanningController
    let rule: BaguaWorldRule

    private func binding(_ field: BaguaWorldRule.Field) -> Binding<String> {
        let id = rule.id
        return Binding(
            get: { controller.baguaRitualSession.world?.rules.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaRule(id, field, $0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                BaguaEditLine(controller: controller, label: "规矩", text: binding(.rule), size: 9)
                if rule.isAuthorEdited { BaguaEditedBadge() }
            }
            BaguaEditLine(controller: controller, label: "违者", text: binding(.price), size: 9,
                          color: BaguaPalette.hook)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.03)))
    }
}

struct BaguaFactionEditRow: View {
    let controller: ScreenplayPlanningController
    let faction: BaguaFaction

    private func binding(_ field: BaguaFaction.Field) -> Binding<String> {
        let id = faction.id
        return Binding(
            get: { controller.baguaRitualSession.world?.factions.first { $0.id == id }?[field: field] ?? "" },
            set: { controller.editBaguaFaction(id, field, $0) }
        )
    }

    var body: some View {
        let trigram = BaguaTrigram(rawValue: faction.trigramRaw)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(trigram?.symbol ?? "·")
                    .font(.system(size: 11))
                    .foregroundColor(trigram?.themeColor ?? .white)
                TextField("势力", text: binding(.name))
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                if faction.isAuthorEdited { BaguaEditedBadge() }
            }
            TextField("立场与所求", text: binding(.stance), axis: .vertical)
                .textFieldStyle(.plain)
                .interfaceFont(.system(size: 9))
                .foregroundColor(.white.opacity(0.7))
                .lineLimit(1...4)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.03)))
    }
}

/// 立世界：去它的问卡（推演在问卡里），写进资料
struct BaguaWorldActions: View {
    let controller: ScreenplayPlanningController

    var body: some View {
        let session = controller.baguaRitualSession
        let hasWorld = session.world.map { !$0.isEmpty } ?? false
        HStack(spacing: 8) {
            if session.stage != .world {
                Button {
                    session.stage = .world
                } label: {
                    Label(hasWorld ? "重立世界…" : "立世界（天时 · 地利 · 人事）…",
                          systemImage: hasWorld ? "arrow.clockwise" : "globe.asia.australia")
                        .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .disabled(session.oracle == nil || session.isRunning)
                .help(session.oracle == nil ? "先解卦" : "先到立世界的问卡：说说你的想法，再推")
            }

            if hasWorld {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        controller.adoptBaguaWorld()
                    }
                } label: {
                    Label(controller.isBaguaWorldAdopted ? "再写进资料" : "把世界写进资料",
                          systemImage: controller.isBaguaWorldAdopted ? "checkmark.circle.fill" : "arrow.down.to.line")
                        .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(controller.isBaguaWorldAdopted ? .green : BaguaPalette.gold)
                .help("写成地点、物件、规矩、世界、时间线几类资料；正文的 AI 照资料写。你改过的资料不覆盖")
            }
        }
    }
}
