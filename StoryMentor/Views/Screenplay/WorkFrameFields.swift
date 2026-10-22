import SwiftUI

/// 作品框架的几栏：类型与基调、时代与世界、集数、每集篇幅。试一笔与八卦各道推演都读它。
/// 字边打边存：停 0.8 秒存一次，离开输入框时马上存。只由作者写，程序不猜。
/// 每一栏是独立的小结构体，免得一个 body 里堆太多推导。
struct WorkFrameForm: View {
    let projectID: UUID
    /// 集数空着时按几集算（已建的集数），只用来提示
    var fallbackEpisodes: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            WorkFrameRow(label: "类型") {
                WorkFrameTextField(projectID: projectID, keyPath: \.genre,
                                   prompt: "类型与基调，如：古装权谋，大女主")
            }
            WorkFrameRow(label: "时代") {
                WorkFrameTextField(projectID: projectID, keyPath: \.world,
                                   prompt: "时代与世界，如：明末，江南漕运小城")
            }
            WorkFrameRow(label: "集数") {
                WorkFrameEpisodeCountField(projectID: projectID, fallback: fallbackEpisodes)
            }
            WorkFrameRow(label: "篇幅") {
                WorkFrameLengthField(projectID: projectID)
            }
        }
    }
}

/// 一栏：标签在左，输入在右
struct WorkFrameRow<Content: View>: View {
    let label: String
    let content: Content

    init(label: String, @ViewBuilder content: () -> Content) {
        self.label = label
        self.content = content()
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label)
                .interfaceFont(.system(size: 9))
                .foregroundColor(BaguaPalette.gold.opacity(0.85))
                .frame(width: 30, alignment: .leading)
            content
        }
    }
}

/// 框里的一栏字：类型与基调，或时代与世界。
struct WorkFrameTextField: View {
    let projectID: UUID
    let keyPath: WritableKeyPath<WorkFrame, String>
    let prompt: String
    @State private var draft = ""
    @State private var pending: Task<Void, Never>?
    @FocusState private var focused: Bool

    private var stored: String { WorkFrameStore.shared.frame(for: projectID)[keyPath: keyPath] }

    var body: some View {
        TextField(prompt, text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .interfaceFont(.system(size: 10))
            .foregroundColor(.white.opacity(0.9))
            .lineLimit(1...3)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
            .focused($focused)
            .onAppear { draft = stored }
            .onChange(of: draft) { _, _ in schedule() }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onChange(of: stored) { _, value in
                if !focused, value != draft { draft = value }
            }
            .onSubmit(commit)
            .onDisappear(perform: commit)
    }

    private func schedule() {
        pending?.cancel()
        pending = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            commit()
        }
    }

    private func commit() {
        pending?.cancel()
        pending = nil
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let keyPath = keyPath
        WorkFrameStore.shared.update(projectID) { $0[keyPath: keyPath] = text }
    }
}

/// 一个数：集数、篇幅的最少或最多。只认数字，空着就是没定。
struct WorkFrameNumberField: View {
    let prompt: String
    let value: Int?
    let range: ClosedRange<Int>
    var width: CGFloat = 52
    let onCommit: (Int?) -> Void
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField(prompt, text: $draft)
            .textFieldStyle(.plain)
            .interfaceFont(.system(size: 10))
            .foregroundColor(.white.opacity(0.9))
            .frame(width: width)
            .padding(.horizontal, 6)
            .padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.06)))
            .focused($focused)
            .onAppear { draft = value.map(String.init) ?? "" }
            .onChange(of: value) { _, newValue in
                if !focused { draft = newValue.map(String.init) ?? "" }
            }
            .onChange(of: focused) { _, isFocused in
                if !isFocused { commit() }
            }
            .onSubmit(commit)
    }

    private func commit() {
        let digits = draft.filter(\.isNumber)
        guard !digits.isEmpty else {
            draft = ""
            if value != nil { onCommit(nil) }
            return
        }
        let number = min(range.upperBound, max(range.lowerBound, Int(digits) ?? range.lowerBound))
        draft = String(number)
        if number != value { onCommit(number) }
    }
}

/// 集数：写个数，或用步进。空着时八卦按已建的集数算。
struct WorkFrameEpisodeCountField: View {
    let projectID: UUID
    var fallback: Int?

    var body: some View {
        let count = WorkFrameStore.shared.frame(for: projectID).episodeCount
        let range = 1...WorkFrame.maximumEpisodes
        HStack(spacing: 6) {
            WorkFrameNumberField(prompt: fallback.map { "\($0)" } ?? "集数", value: count, range: range) { value in
                save(value)
            }
            Stepper {
                Text("集")
                    .interfaceFont(.system(size: 10))
                    .foregroundColor(.white.opacity(0.8))
            } onIncrement: {
                save(min(range.upperBound, (count ?? fallback ?? 0) + 1))
            } onDecrement: {
                save(max(range.lowerBound, (count ?? fallback ?? 2) - 1))
            }
            .fixedSize()
            if count == nil, let fallback {
                Text("没写，按已建的 \(fallback) 集算")
                    .interfaceFont(.system(size: 9))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func save(_ value: Int?) {
        WorkFrameStore.shared.update(projectID) { $0.episodeCount = value }
    }
}

/// 每集篇幅：最少到最多，单位字、分钟或页。只写一头时两头相同。
struct WorkFrameLengthField: View {
    let projectID: UUID

    var body: some View {
        let frame = WorkFrameStore.shared.frame(for: projectID)
        let range = 1...99_999
        HStack(spacing: 5) {
            WorkFrameNumberField(prompt: "最少", value: frame.lengthMin, range: range) { value in
                WorkFrameStore.shared.update(projectID) { $0.lengthMin = value }
            }
            Text("–")
                .interfaceFont(.system(size: 10))
                .foregroundStyle(.secondary)
            WorkFrameNumberField(prompt: "最多", value: frame.lengthMax, range: range) { value in
                WorkFrameStore.shared.update(projectID) { $0.lengthMax = value }
            }
            Picker("单位", selection: Binding(
                get: { WorkFrameStore.shared.frame(for: projectID).unit },
                set: { unit in WorkFrameStore.shared.update(projectID) { $0.unit = unit } }
            )) {
                ForEach(WorkFrame.Unit.allCases) { unit in
                    Text(unit.title).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
        }
    }
}

// MARK: - 试一笔下方

/// 作品框架还没有类型时，试一笔的输入条下面就地写一句；存下以后试一笔才亮。
struct StrokeFrameRow: View {
    let projectID: UUID?
    let onSaved: () -> Void
    @State private var genre = ""
    @State private var world = ""

    private var canSave: Bool { !genre.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(WorkFrame.missingGenre, systemImage: "info.circle")
                .fixedSize(horizontal: false, vertical: true)
            if let projectID {
                HStack(spacing: 8) {
                    TextField("类型与基调，如：古装权谋，大女主", text: $genre)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { save(projectID) }
                        .accessibilityLabel("类型与基调")
                    TextField("时代与世界（可以空着）", text: $world)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { save(projectID) }
                        .accessibilityLabel("时代与世界")
                    Button("存进作品框架") { save(projectID) }
                        .disabled(!canSave)
                        .help("存下以后试一笔就能用；以后在八卦页顶部的作品框架里改")
                }
                .foregroundStyle(.primary)
                .onAppear {
                    let frame = WorkFrameStore.shared.frame(for: projectID)
                    if world.isEmpty { world = frame.world }
                }
            }
        }
        .accessibilityIdentifier("authoring.frame-row")
    }

    private func save(_ projectID: UUID) {
        let genre = genre.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !genre.isEmpty else { return }
        let world = world.trimmingCharacters(in: .whitespacesAndNewlines)
        guard WorkFrameStore.shared.update(projectID, { frame in
            frame.genre = genre
            if !world.isEmpty { frame.world = world }
        }) else { return }
        onSaved()
    }
}
