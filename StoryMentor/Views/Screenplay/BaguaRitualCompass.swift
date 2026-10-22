import SwiftUI

/// 八卦罗盘：中心是程序算定的本卦，八方是这条卦在戏里落下的位置。
/// 悬停只做聚光，不再浮出信息卡；点选卦位，详情固定出现在右侧详情栏。
struct BaguaRitualCompass: View {
    let session: BaguaRitualSession
    let stage: BaguaRitualStage
    var isMainBrainAdopted: Bool = false
    var onAdoptMainBrain: (() -> Void)? = nil
    let onSelect: (BaguaTrigram) -> Void

    @State private var hovered: BaguaTrigram?
    @State private var isCenterHovered: Bool = false

    private var activeTrigram: BaguaTrigram? { session.selectedTrigram ?? hovered }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let center = CGPoint(x: size.width / 2, y: size.height / 2)
            let radius = min(size.width, size.height) * 0.36

            ZStack {
                compassCanvas(size: size, center: center, radius: radius)

                ForEach(BaguaTrigram.allCases) { trigram in
                    pedestal(trigram)
                        .position(position(of: trigram, center: center, radius: radius))
                        .onHover { hovering in
                            withAnimation(.easeOut(duration: 0.15)) {
                                hovered = hovering ? trigram : (hovered == trigram ? nil : hovered)
                            }
                        }
                }

                centerCard
                    .contentShape(RoundedRectangle(cornerRadius: 14))
                    .onHover { hovering in
                        withAnimation(.easeOut(duration: 0.16)) {
                            isCenterHovered = hovering
                        }
                    }
                    .position(center)

                if isCenterHovered, let oracle = session.oracle, let cast = session.cast {
                    floatingOracleCard(oracle: oracle, cast: cast)
                        .position(center)
                        .allowsHitTesting(false)
                        .transition(
                            .asymmetric(
                                insertion: .scale(scale: 0.96).combined(with: .opacity),
                                removal: .opacity.animation(.easeOut(duration: 0.12))
                            )
                        )
                        .zIndex(100)
                }
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .onChange(of: stage) { _, _ in
                isCenterHovered = false
            }
            .onChange(of: session.stage) { _, _ in
                isCenterHovered = false
            }
        }
    }

    // MARK: - 底盘

    private func compassCanvas(size: CGSize, center: CGPoint, radius: CGFloat) -> some View {
        Canvas { context, _ in
            let full = CGRect(origin: .zero, size: size)
            context.fill(Path(full), with: .color(Color(red: 0.07, green: 0.08, blue: 0.11)))

            for ratio in [0.55, 0.78, 1.0] {
                let r = radius * ratio
                let rect = CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2)
                context.stroke(
                    Path(ellipseIn: rect),
                    with: .color(Color.white.opacity(ratio == 1 ? 0.10 : 0.05)),
                    style: StrokeStyle(lineWidth: 1, dash: [5, 8])
                )
            }

            for trigram in BaguaTrigram.allCases {
                let rad = (trigram.angleDegrees - 90) * Double.pi / 180
                var ray = Path()
                ray.move(to: CGPoint(x: center.x + cos(rad) * radius * 0.30,
                                     y: center.y + sin(rad) * radius * 0.30))
                ray.addLine(to: CGPoint(x: center.x + cos(rad) * radius * 1.02,
                                        y: center.y + sin(rad) * radius * 1.02))
                let isOn = (activeTrigram == trigram)
                context.stroke(
                    ray,
                    with: .color(isOn ? trigram.themeColor.opacity(0.85) : Color.white.opacity(0.07)),
                    style: StrokeStyle(lineWidth: isOn ? 2.5 : 1)
                )
            }
        }
    }

    // MARK: - 八方位

    private func position(of trigram: BaguaTrigram, center: CGPoint, radius: CGFloat) -> CGPoint {
        let rad = (trigram.angleDegrees - 90) * Double.pi / 180
        return CGPoint(x: center.x + cos(rad) * radius, y: center.y + sin(rad) * radius)
    }

    private func pedestal(_ trigram: BaguaTrigram) -> some View {
        let isSelected = session.selectedTrigram == trigram
        let isHovered = hovered == trigram
        let dimmed = activeTrigram != nil && activeTrigram != trigram
        let lines = pedestalLines(for: trigram)

        return Button {
            onSelect(trigram)
        } label: {
            VStack(spacing: 3) {
                HStack(spacing: 4) {
                    Text(trigram.symbol).font(.system(size: 13, weight: .bold))
                    Text(trigram.rawValue).interfaceFont(.system(size: 12, weight: .bold))
                    Text(trigram.wuXing.rawValue)
                        .interfaceFont(.system(size: 9))
                        .opacity(0.75)
                }
                .foregroundColor(isSelected || isHovered ? .white : trigram.themeColor)

                Text(lines.primary)
                    .interfaceFont(.system(size: 10, weight: .semibold))
                    .foregroundColor(.white.opacity(0.92))
                    .lineLimit(1)

                Text(lines.secondary)
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.55))
                    .lineLimit(1)

                if let progress = progressLine(for: trigram) {
                    Text(progress)
                        .interfaceFont(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.45))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(width: 150)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .fill(
                        isHovered ? trigram.themeColor.opacity(0.55)
                        : (isSelected ? trigram.themeColor.opacity(0.38)
                           : Color(red: 0.12, green: 0.14, blue: 0.18).opacity(0.94))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(
                        isHovered ? Color.white
                        : (isSelected ? trigram.themeColor : Color.white.opacity(0.12)),
                        lineWidth: isHovered ? 2 : (isSelected ? 1.6 : 1)
                    )
            )
            .shadow(color: isHovered ? trigram.themeColor.opacity(0.6) : .black.opacity(0.35),
                    radius: isHovered ? 12 : 4)
        }
        .buttonStyle(.plain)
        .opacity(dimmed ? 0.55 : 1)
        .help("\(trigram.rawValue)卦 · \(trigram.de) · \(trigram.wuXing.rawValue)")
    }

    private func pedestalLines(for trigram: BaguaTrigram) -> (primary: String, secondary: String) {
        switch stage {
        case .personas:
            if let persona = session.personas.first(where: { $0.trigram == trigram }) {
                return (persona.name, "\(persona.role) · \(persona.relation)")
            }
            return (trigram.de, "待排人物")
        case .arc:
            if let fold = session.folds.first(where: { $0.trigram == trigram }) {
                return ("第\(fold.index)折", fold.title)
            }
            return (trigram.solarTerm, "待排八折")
        case .staging:
            if let fold = session.folds.first(where: { $0.trigram == trigram }),
               let scene = session.stagings.first(where: { $0.foldIndex == fold.index }) {
                return (scene.episodeRange, scene.title)
            }
            return (trigram.solarTerm, "待排出目")
        case .episodes:
            if let outline = session.episodeOutlines.first(where: { $0.trigram == trigram }) {
                return ("第\(outline.episode)集", outline.title)
            }
            if let fold = session.folds.first(where: { $0.trigram == trigram }),
               let scene = session.stagings.first(where: { $0.foldIndex == fold.index }) {
                return (scene.episodeRange, scene.title)
            }
            return (trigram.solarTerm, "待排分集")
        case .world:
            let places = session.world?.places.filter { $0.trigram == trigram } ?? []
            if let place = places.first {
                return (place.name, places.count > 1 ? "地点 · 另有\(places.count - 1)处" : "地点 · \(trigram.solarTerm)")
            }
            if let faction = session.world?.factions.first(where: { $0.trigramRaw == trigram.rawValue }) {
                return (faction.name, "势力")
            }
            return (trigram.de, BaguaXiangLei.family(for: trigram) + " · " + trigram.solarTerm)
        case .inquire, .cast, .oracle:
            if let oracle = session.oracle, let yong = yongShenTrigram {
                let relation = BaguaYongShen(
                    trigram: yong,
                    subject: oracle.yongShen,
                    fear: oracle.jiShen,
                    support: oracle.yuanShen
                ).relation(of: trigram)
                return (trigram.de, "\(relation) · \(trigram.solarTerm)")
            }
            return (trigram.de, trigram.solarTerm)
        }
    }

    /// 这一折之下各集写到哪：○ 没字 · ◐ 动笔 · ● 到篇幅（只在推过分集纪后显示）
    private func progressLine(for trigram: BaguaTrigram) -> String? {
        guard let index = BaguaZhouTian.order.firstIndex(of: trigram),
              let progress = session.foldProgress[index + 1], !progress.isEmpty else { return nil }
        let marks = progress.map { BaguaFoldProgressLine.mark($0.level) }.joined()
        let reached = progress.filter { $0.level == .reached }.count
        return "正文 \(marks) \(reached)/\(progress.count)"
    }

    private var yongShenTrigram: BaguaTrigram? {
        guard let raw = session.oracle?.yongShenTrigramRaw else { return nil }
        return BaguaTrigram(rawValue: raw)
    }

    // MARK: - 中宫常态卡片（隐藏不重要信息，保持庄严典雅，无任何UI重叠）

    private var centerCard: some View {
        VStack(spacing: 8) {
            if let cast = session.cast {
                HStack(spacing: 4) {
                    Text("☯️")
                        .font(.system(size: 11))
                    Text("太极中宫")
                        .interfaceFont(.system(size: 11, weight: .bold))
                        .foregroundColor(Color(red: 0.96, green: 0.85, blue: 0.45))
                    if session.oracle != nil {
                        Circle()
                            .fill(isMainBrainAdopted ? Color.green : Color(red: 0.95, green: 0.82, blue: 0.40))
                            .frame(width: 5, height: 5)
                        Text(isMainBrainAdopted ? "已定盘" : "待定盘")
                            .interfaceFont(.system(size: 8, weight: .semibold))
                            .foregroundColor(isMainBrainAdopted ? .green : Color(red: 0.95, green: 0.82, blue: 0.40))
                    }
                }

                // 完整典雅的六爻图，没有任何文字覆盖
                BaguaHexagramView(lines: cast.lines, tint: Color(red: 0.95, green: 0.82, blue: 0.40))
                    .frame(height: 86)

                Text(cast.primary.fullName)
                    .interfaceFont(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(red: 0.96, green: 0.85, blue: 0.45))

                Text("本卦 \(cast.primary.name) · 动爻 \(cast.movingLines.map { "第\($0)爻" }.joined(separator: "、"))")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(1)

                if session.oracle != nil {
                    HStack(spacing: 3) {
                        Image(systemName: "cursorarrow.rays")
                            .font(.system(size: 8))
                        Text("悬停看主脑")
                            .interfaceFont(.system(size: 8, weight: .medium))
                    }
                    .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40).opacity(0.85))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.white.opacity(0.06)))
                }
            } else {
                Image(systemName: "circle.lefthalf.filled")
                    .font(.system(size: 26))
                    .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40))
                Text("太极未分")
                    .interfaceFont(.system(size: 13, weight: .bold))
                    .foregroundColor(.white)
                Text("先问五问，再起一卦")
                    .interfaceFont(.system(size: 10))
                    .foregroundStyle(.white.opacity(0.55))
            }
        }
        .padding(.vertical, 12)
        .padding(.horizontal, 14)
        .frame(width: 170)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(red: 0.10, green: 0.12, blue: 0.16).opacity(0.95))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(
                    isMainBrainAdopted
                        ? Color.green.opacity(0.4)
                        : Color(red: 0.95, green: 0.85, blue: 0.50).opacity(0.4),
                    lineWidth: 1
                )
        )
    }

    // MARK: - 鼠标悬停浮动展示重要信息卡片

    private func floatingOracleCard(oracle: BaguaOracleReading, cast: BaguaCast) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text("☯️")
                    .font(.system(size: 14))
                Text("太极中宫 · 立主脑")
                    .interfaceFont(.system(size: 13, weight: .bold))
                    .foregroundColor(Color(red: 0.96, green: 0.85, blue: 0.45))
                Text("(\(cast.primary.fullName))")
                    .interfaceFont(.system(size: 11))
                    .foregroundColor(.white.opacity(0.65))

                Spacer(minLength: 0)

                if isMainBrainAdopted {
                    HStack(spacing: 3) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 9))
                        Text("已定盘")
                            .interfaceFont(.system(size: 8, weight: .bold))
                    }
                    .foregroundColor(.green)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.green.opacity(0.18)))
                } else {
                    Text("待定盘")
                        .interfaceFont(.system(size: 8, weight: .medium))
                        .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.white.opacity(0.08)))
                }
            }

            Divider()
                .background(Color.white.opacity(0.12))

            // 重要信息：一人一事主脑
            VStack(alignment: .leading, spacing: 5) {
                Text("一人一事 · 核心主脑")
                    .interfaceFont(.system(size: 9, weight: .semibold))
                    .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40))

                Text(oracle.mainBrain)
                    .interfaceFont(.system(size: 11, weight: .medium))
                    .foregroundColor(.white)
                    .lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.05)))

            // 关键戏理精要信息
            VStack(alignment: .leading, spacing: 4) {
                floatingInfoRow(label: "用神", content: oracle.yongShen)
                floatingInfoRow(label: "相摩", content: oracle.coreTension)
                floatingInfoRow(label: "时位", content: oracle.shiWei)
                floatingInfoRow(label: "断势", content: oracle.verdict)
            }

            if isMainBrainAdopted {
                HStack(spacing: 4) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundColor(.green)
                        .font(.system(size: 10))
                    Text("主脑已定盘为全剧故事轴心")
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(.green.opacity(0.85))
                }
                .padding(.top, 2)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: "info.circle")
                        .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40))
                        .font(.system(size: 9))
                    Text("可在右侧详情栏点击“把主脑落进太极中宫”定盘")
                        .interfaceFont(.system(size: 9))
                        .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40).opacity(0.85))
                }
                .padding(.top, 2)
            }
        }
        .padding(14)
        .frame(width: 330)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(red: 0.08, green: 0.09, blue: 0.13).opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .strokeBorder(Color(red: 0.95, green: 0.85, blue: 0.50).opacity(0.55), lineWidth: 1.2)
        )
        .shadow(color: Color(red: 0.95, green: 0.82, blue: 0.40).opacity(0.18), radius: 14)
        .shadow(color: .black.opacity(0.75), radius: 24, y: 12)
    }

    private func floatingInfoRow(label: String, content: String) -> some View {
        HStack(alignment: .top, spacing: 6) {
            Text(label)
                .interfaceFont(.system(size: 9, weight: .semibold))
                .foregroundColor(Color(red: 0.95, green: 0.82, blue: 0.40).opacity(0.9))
                .frame(width: 28, alignment: .leading)
            Text(content)
                .interfaceFont(.system(size: 9))
                .foregroundColor(.white.opacity(0.78))
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// 六爻图：自下而上为初、二、三、四、五、上；阳爻一画，阴爻两段，动爻标 ○ 或 ×。
struct BaguaHexagramView: View {
    let lines: [BaguaYaoKind]
    var tint: Color = .white

    var body: some View {
        VStack(spacing: 5) {
            ForEach(Array(lines.enumerated().reversed()), id: \.offset) { index, line in
                HStack(spacing: 6) {
                    Text(Self.positionName(index))
                        .interfaceFont(.system(size: 8))
                        .foregroundStyle(.white.opacity(0.45))
                        .frame(width: 12, alignment: .trailing)

                    lineShape(line)

                    Text(line.isMoving ? (line == .laoYang ? "○" : "×") : " ")
                        .font(.system(size: 9))
                        .foregroundColor(tint)
                        .frame(width: 10, alignment: .leading)
                }
            }
        }
    }

    private func lineShape(_ line: BaguaYaoKind) -> some View {
        Group {
            if line.isYang {
                Capsule().fill(tint).frame(width: 112, height: 5)
            } else {
                HStack(spacing: 14) {
                    Capsule().fill(tint).frame(width: 49, height: 5)
                    Capsule().fill(tint).frame(width: 49, height: 5)
                }
                .frame(width: 112, height: 5)
            }
        }
    }

    private static func positionName(_ index: Int) -> String {
        ["初", "二", "三", "四", "五", "上"][min(max(index, 0), 5)]
    }
}
