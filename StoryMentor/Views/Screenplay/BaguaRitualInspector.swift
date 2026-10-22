import SwiftUI

/// 八卦页右侧的固定详情栏：工序、作品框架、问卡、卦象、解卦、立世界、卦位详情、人物、八折、出目、分集都排在这里。
/// 这里没有悬停浮层——鼠标离开不会让正在读的东西消失。
/// 解卦往后每一道推演之前先问作者（`BaguaStageBriefCard`）：「下一步」只走到那一道的问卡，点「按这些推演」才调模型。
/// 人物、八折、分集与世界的每一行都能直接改（`BaguaRitualEditableRows.swift`），改过的重推时留着。
struct BaguaRitualInspector: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings

    private var session: BaguaRitualSession { controller.baguaRitualSession }
    private let gold = BaguaPalette.gold

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                stageSection

                BaguaFrameSection(controller: controller)

                if session.stage.asksAuthorFirst {
                    BaguaStageBriefCard(controller: controller, stage: session.stage)
                        .id(session.stage)
                }

                if session.stage == .inquire || session.questions.isEmpty {
                    inquirySection
                }

                if let cast = session.cast {
                    castSection(cast)
                }

                if let oracle = session.oracle {
                    oracleSection(oracle)
                    BaguaWorldSection(controller: controller)
                }

                if let trigram = session.selectedTrigram {
                    trigramSection(trigram)
                }

                if !session.personas.isEmpty {
                    personasSection
                }

                if !session.folds.isEmpty {
                    foldsSection
                }

                if !session.stagings.isEmpty {
                    stagingSection
                }

                if !session.episodeOutlines.isEmpty {
                    episodesSection
                }
            }
            .padding(16)
        }
        .background(Color(red: 0.06, green: 0.07, blue: 0.09))
        .accessibilityIdentifier("screenplay.baguaRitual")
    }

    // MARK: - 工序

    /// 立世界要作者先写下时代与世界；没写时不算欠着，「全推完了」不等它。
    private var worldIsWaiting: Bool {
        !controller.baguaHasWorldFrame && !session.isComplete(.world)
    }

    /// 往后走：当前这一道之后第一道还没推的。立世界没有时代也照样走到它的问卡，问卡上先问时代。
    private var nextStage: BaguaRitualStage {
        if session.cast == nil {
            return session.questions.isEmpty ? .inquire : .cast
        }
        let later = BaguaRitualStage.allCases.filter { $0.rawValue > session.stage.rawValue }
        return later.first { !session.isComplete($0) } ?? later.first ?? session.stage
    }

    private var stageSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "circle.lefthalf.filled")
                    .foregroundColor(gold)
                Text("\(session.stage.title) · \(session.stage.subtitle)")
                    .interfaceFont(.system(size: 12, weight: .semibold))
                    .foregroundColor(.white)
                Spacer()
                if let running = session.runningStage {
                    ProgressView().controlSize(.small)
                    Text(session.runningNote ?? running.title)
                        .interfaceFont(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            if let error = session.errorMessage {
                Text(error)
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(Color(red: 1.0, green: 0.55, blue: 0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                // 当前工序尚未完成：问卦、起卦在这里直接做；其余各道在下面的问卡里推
                if !session.isComplete(session.stage) {
                    if session.stage.asksAuthorFirst {
                        Text("先在下面答几句（都可以不答），再点「按这些推演」")
                            .interfaceFont(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Button {
                            controller.runBaguaRitualStage(session.stage, settings: aiSettings)
                        } label: {
                            Label(actionTitle(for: session.stage), systemImage: actionSymbol(for: session.stage))
                                .interfaceFont(.system(size: 11, weight: .bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(gold)
                        .foregroundColor(.black)
                        .disabled(session.isRunning || !controller.baguaCanRun(session.stage))
                    }
                } else {
                    // 当前工序已完成：往下一道走。要问作者的工序只走到它的问卡，不直接推
                    if !allComplete && nextStage != session.stage {
                        Button {
                            session.stage = nextStage
                            if !nextStage.asksAuthorFirst {
                                controller.runBaguaRitualStage(nextStage, settings: aiSettings)
                            }
                        } label: {
                            Label(nextStage.asksAuthorFirst ? "下一步：\(nextStage.title) · 先听你说"
                                                           : "下一步：\(actionTitle(for: nextStage))",
                                  systemImage: "arrow.right.circle.fill")
                                .interfaceFont(.system(size: 11, weight: .bold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(gold)
                        .foregroundColor(.black)
                        .disabled(session.isRunning || (!nextStage.asksAuthorFirst && !controller.baguaCanRun(nextStage)))
                    }

                    // 重推当前工序
                    Button {
                        controller.runBaguaRitualStage(session.stage, settings: aiSettings)
                    } label: {
                        Label("重推\(session.stage.title)", systemImage: "arrow.triangle.2.circlepath")
                            .interfaceFont(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                    .disabled(session.isRunning || !controller.baguaCanRun(session.stage))
                    .help("照上次的回答直接重推；你改过的条目原样留着，其余重来")
                }

                if session.cast != nil && session.stage == .cast {
                    Button {
                        controller.recastBaguaRitual(salt: Int(Date().timeIntervalSince1970))
                    } label: {
                        Label("再起一卦", systemImage: "arrow.triangle.2.circlepath")
                            .interfaceFont(.system(size: 11))
                    }
                    .buttonStyle(.bordered)
                }
            }

            if let seed = session.castSeed.nonEmpty {
                Text("所问：\(seed)")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }

            BaguaAdoptionNotesView(notes: session.adoptionNotes)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(gold.opacity(0.35), lineWidth: 1))
    }

    private var allComplete: Bool {
        BaguaRitualStage.allCases.allSatisfy { stage in
            (stage == .world && worldIsWaiting) || session.isComplete(stage)
        }
    }

    private func actionTitle(for stage: BaguaRitualStage) -> String {
        switch stage {
        case .inquire: return "问卦（五问定用神）"
        case .cast: return "起卦（大衍十八变）"
        case .oracle: return "解卦（立一人一事主脑）"
        case .world: return "立世界（天时 · 地利 · 人事）"
        case .personas: return "推演生旦谱（五行生克）"
        case .arc: return "推演周天八折（帝出乎震）"
        case .staging: return "推演排场录（出目排场）"
        case .episodes: return "推演每集梗概（分集纪）"
        }
    }

    private func actionSymbol(for stage: BaguaRitualStage) -> String {
        switch stage {
        case .inquire: return "questionmark.bubble"
        case .cast: return "circle.hexagongrid"
        case .oracle: return "text.book.closed"
        case .world: return "globe.asia.australia"
        case .personas: return "person.3.fill"
        case .arc: return "circle.dashed"
        case .staging: return "list.bullet.rectangle.portrait"
        case .episodes: return "doc.text.below.ecg"
        }
    }

    // MARK: - 问卦

    private var inquirySection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeader("问卦 · 先定用神", note: "五问各管一端：所问何事、所图何果、所惧何物、所恃何物、所限何时")

            VStack(alignment: .leading, spacing: 4) {
                Text("所问何事")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                TextField("先写下你想问的这一件事，一句话就够", text: invocationBinding, axis: .vertical)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 11))
                    .lineLimit(1...3)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.06)))
            }

            if session.questions.isEmpty {
                Text("卦未起，先问事。点上面的「问卦」，让 AI 按你写在卡片上的东西问五问；问过之后，同一组回答起同一卦。")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(.white.opacity(0.72))
                    .fixedSize(horizontal: false, vertical: true)
            }

            ForEach(session.questions) { question in
                BaguaQuestionRow(question: question.question, note: question.note,
                                 options: question.options, answer: answerBinding(question))
            }

            if !session.questions.isEmpty {
                Button {
                    controller.runBaguaRitualStage(.cast, settings: aiSettings)
                } label: {
                    Label("以此五问起卦", systemImage: "circle.hexagongrid.fill")
                        .interfaceFont(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.45, green: 0.72, blue: 0.95))
                .foregroundColor(.black)
            }
        }
    }

    private var invocationBinding: Binding<String> {
        Binding(get: { session.invocation }, set: { session.invocation = $0 })
    }

    private func answerBinding(_ question: BaguaRitualQuestion) -> Binding<String> {
        Binding(
            get: { session.answer(for: question) },
            set: { session.setAnswer($0, for: question) }
        )
    }

    // MARK: - 卦象

    private func castSection(_ cast: BaguaCast) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("卦象 · 十八变所得", note: "本卦为因，变卦为果，互卦是没说出口的第二层")

            HStack(alignment: .top, spacing: 12) {
                BaguaHexagramView(lines: cast.lines, tint: gold)
                VStack(alignment: .leading, spacing: 4) {
                    Text(cast.primary.displayTitle)
                        .interfaceFont(.system(size: 12, weight: .bold))
                        .foregroundColor(.white)
                    Text("动爻：\(cast.movingLines.isEmpty ? "六爻安静" : cast.movingLines.map { "第\($0)爻" }.joined(separator: "、"))")
                        .interfaceFont(.system(size: 10))
                        .foregroundColor(gold)
                    Text(cast.relating.displayTitle)
                        .interfaceFont(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                hexagramCell("互卦", cast.nuclear, "卦中藏卦：没挑明的那一层")
                hexagramCell("错卦", cast.opposite, "六爻皆反：对面的活法")
                hexagramCell("综卦", cast.reversedHexagram, "上下颠倒：另一头看过来")
                hexagramCell("变卦", cast.relating, "动爻变后：事之所往")
            }

            BaguaGoverningView(cast: cast)

            if !cast.structuralNotes.isEmpty {
                Text(cast.structuralNotes.joined(separator: " · "))
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }

    private func hexagramCell(_ label: String, _ hexagram: BaguaHexagram, _ note: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .interfaceFont(.system(size: 9))
                .foregroundStyle(.secondary)
            Text(hexagram.fullName)
                .interfaceFont(.system(size: 11, weight: .semibold))
                .foregroundColor(.white)
                .lineLimit(1)
            Text(note)
                .interfaceFont(.system(size: 8))
                .foregroundStyle(.white.opacity(0.45))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.04)))
    }

    // MARK: - 解卦

    private func oracleSection(_ oracle: BaguaOracleReading) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("解卦 · 立主脑", note: oracle.image)

            Text(oracle.mainBrain)
                .interfaceFont(.system(size: 12, weight: .bold))
                .foregroundColor(gold)
                .fixedSize(horizontal: false, vertical: true)

            oracleLine("用神", oracle.yongShen)
            oracleLine("忌神", oracle.jiShen)
            oracleLine("原神", oracle.yuanShen)
            oracleLine("阳仪", oracle.yangCore)
            oracleLine("阴仪", oracle.yinCore)
            oracleLine("相摩", oracle.coreTension)
            oracleLine("时位", oracle.shiWei)
            oracleLine("断势", oracle.verdict)

            BaguaUnverifiedQuotesView(quotes: oracle.unverifiedQuotes ?? [])

            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        controller.adoptBaguaRitualMainBrain()
                    }
                } label: {
                    Label(
                        controller.isBaguaMainBrainAdopted ? "再写一次主脑" : "把主脑写进一句话",
                        systemImage: controller.isBaguaMainBrainAdopted ? "checkmark.circle.fill" : "arrow.down.to.line"
                    )
                    .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(controller.isBaguaMainBrainAdopted ? .green : gold)
                .help("你写的一句话原样保留，下面加一行「主脑：……」；你改过那一行就不覆盖")

                retryButton(.oracle, title: "重推解卦")
            }

            if controller.isBaguaMainBrainAdopted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundColor(.green)
                    Text("主脑已写进一句话卡（你的原句保留）")
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(.green.opacity(0.85))
                }
                .padding(.top, 2)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }

    private func oracleLine(_ label: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .interfaceFont(.system(size: 9))
                .foregroundColor(gold.opacity(0.85))
                .frame(width: 28, alignment: .leading)
            Text(text)
                .interfaceFont(.system(size: 10))
                .foregroundColor(.white.opacity(0.82))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - 卦位详情

    private func trigramSection(_ trigram: BaguaTrigram) -> some View {
        let fold = session.folds.first { $0.trigram == trigram }
        let persona = session.personas.first { $0.trigram == trigram }
        let scenes = fold.map { fold in session.stagings.filter { $0.foldIndex == fold.index } } ?? []
        let places = session.world?.places.filter { $0.trigram == trigram } ?? []
        let factions = session.world?.factions.filter { $0.trigramRaw == trigram.rawValue } ?? []
        let isEmpty = fold == nil && persona == nil && scenes.isEmpty && places.isEmpty && factions.isEmpty

        return VStack(alignment: .leading, spacing: 8) {
            trigramHeader(trigram)

            if let fold {
                BaguaFoldEditRow(controller: controller, fold: fold)
            }

            if let persona {
                BaguaPersonaEditRow(controller: controller, persona: persona)
            }

            ForEach(places) { place in
                BaguaPlaceEditRow(controller: controller, place: place)
            }

            ForEach(factions) { faction in
                BaguaFactionEditRow(controller: controller, faction: faction)
            }

            ForEach(scenes) { scene in
                stagingRow(scene)
            }

            if isEmpty {
                Text("这一卦还没有落到人物、折目、地点或出目上。推完立世界、生旦谱与周天折，这里会显示它承载的那一部分。")
                    .interfaceFont(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(trigram.themeColor.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(trigram.themeColor.opacity(0.45), lineWidth: 1))
    }

    private func trigramHeader(_ trigram: BaguaTrigram) -> some View {
        HStack(spacing: 8) {
            Text(trigram.symbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundColor(trigram.themeColor)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(trigram.rawValue)卦 · \(trigram.natureName) · \(trigram.wuXing.rawValue)")
                    .interfaceFont(.system(size: 12, weight: .bold))
                    .foregroundColor(.white)
                Text("德\(trigram.de) · \(trigram.solarTerm) · 月建\(trigram.monthBranch) · \(BaguaXiangLei.family(for: trigram))")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .help("类象：\(BaguaXiangLei.things(for: trigram))")
            }
            Spacer()
            if let relation = relationToYongShen(trigram) {
                Text(relation)
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(.black)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(gold))
            }
        }
    }

    private func relationToYongShen(_ trigram: BaguaTrigram) -> String? {
        guard let oracle = session.oracle,
              let yong = BaguaTrigram(rawValue: oracle.yongShenTrigramRaw) else { return nil }
        let relation = BaguaYongShen(
            trigram: yong,
            subject: oracle.yongShen,
            fear: oracle.jiShen,
            support: oracle.yuanShen
        ).relation(of: trigram)
        return relation == "旁位" ? nil : relation
    }

    // MARK: - 人物

    private var personasSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("生旦谱 · \(session.personas.count) 位", note: "人物从用神的五行生克里生出来；字都能改，改过的重推时留着")

            ForEach(session.personas) { persona in
                BaguaPersonaEditRow(controller: controller, persona: persona)
            }

            BaguaBondsList(personas: session.personas)

            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        controller.adoptBaguaRitualPersonas()
                    }
                } label: {
                    Label(
                        controller.isBaguaPersonasAdopted ? "再写进八卦方位" : "把人物落进八卦方位",
                        systemImage: controller.isBaguaPersonasAdopted ? "checkmark.circle.fill" : "arrow.down.to.line"
                    )
                    .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(controller.isBaguaPersonasAdopted ? .green : gold)
                .help("再写一次只更新八卦写过、你没改过的人物卡，不会多出重复的卡")

                retryButton(.personas, title: "重排人物")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }

    // MARK: - 八折

    private var foldsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("周天八折 · 帝出乎震", note: "震巽离坤兑乾坎艮，走完一圈，成终成始；定象由程序按卦给出")

            ForEach(session.folds) { fold in
                BaguaFoldEditRow(controller: controller, fold: fold)
            }

            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        controller.adoptBaguaRitualFolds()
                    }
                } label: {
                    Label(
                        controller.isBaguaFoldsAdopted ? "再写进环线" : "把八折落成一条环线",
                        systemImage: controller.isBaguaFoldsAdopted ? "checkmark.circle.fill" : "arrow.down.to.line"
                    )
                    .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(controller.isBaguaFoldsAdopted ? .green : gold)
                .help("再写一次只更新八卦写过、你没改过的折目卡")

                retryButton(.arc, title: "重排八折")
            }
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }

    // MARK: - 出目

    private var stagingSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("排场录 · \(session.stagings.count) 出", note: "冷热相间，出出立关目，锁尾留扣；这是分集纪的底稿，不写进计划")

            ForEach(session.stagings) { scene in
                stagingRow(scene)
            }

            retryButton(.staging, title: "重排场")
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }

    private func stagingRow(_ scene: BaguaStagingScene) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Text(scene.episodeRange)
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(gold)
                Text(scene.title)
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Text("第\(scene.foldIndex)折")
                    .interfaceFont(.system(size: 8))
                    .foregroundStyle(.secondary)
            }
            if !scene.hook.isEmpty {
                Text("关目：\(scene.hook)")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(.white.opacity(0.7))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !scene.cliffhanger.isEmpty {
                Text("锁尾：\(scene.cliffhanger)")
                    .interfaceFont(.system(size: 9))
                    .foregroundColor(BaguaPalette.hook)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(7)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.03)))
    }

    // MARK: - 小件

    private func retryButton(_ stage: BaguaRitualStage, title: String) -> some View {
        Button {
            controller.runBaguaRitualStage(stage, settings: aiSettings)
        } label: {
            Label(title, systemImage: "arrow.clockwise")
                .interfaceFont(.system(size: 10, weight: .semibold))
        }
        .buttonStyle(.bordered)
        .disabled(session.isRunning)
        .help("你改过的条目原样留着，其余重来")
    }

    private func sectionHeader(_ title: String, note: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .interfaceFont(.system(size: 12, weight: .bold))
                .foregroundColor(.white)
            if !note.isEmpty {
                Text(note)
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    // MARK: - 每集梗概（周天分集纪）

    private var episodesSection: some View {
        let total = controller.baguaEpisodeTotal
        let override = session.endingOverride
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("周天分集纪 · \(session.episodeOutlines.count) 集",
                          note: "集归何折由程序按 \(total) 集分好；中间各集留扣，最后一集收场")

            BaguaEndingPicker(controller: controller)

            ForEach(session.episodeOutlines) { outline in
                BaguaEpisodeEditRow(
                    controller: controller,
                    outline: outline,
                    ending: BaguaEndingMode.mode(forEpisode: outline.episode, total: total, finalOverride: override)
                )
            }

            HStack(spacing: 8) {
                Button {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                        controller.adoptBaguaRitualEpisodeOutlines()
                    }
                } label: {
                    Label(
                        controller.isBaguaEpisodesAdopted ? "再写进各集大纲" : "写入各集大纲与节拍",
                        systemImage: controller.isBaguaEpisodesAdopted ? "checkmark.circle.fill" : "arrow.down.to.line"
                    )
                    .interfaceFont(.system(size: 10, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(controller.isBaguaEpisodesAdopted ? .green : gold)
                .help("只改八卦建过、你没动过的集卡与一句话梗概；你的卡一张不碰")

                retryButton(.episodes, title: "重排分集梗概")
            }

            BaguaRerunFromControl(controller: controller)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.04)))
    }
}

private extension String {
    var nonEmpty: String? {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
