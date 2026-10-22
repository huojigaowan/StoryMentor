import AppKit
import SwiftData
import SwiftUI
import UniformTypeIdentifiers

/// The 操作面板 beside the editor, as Ulysses lays it out: 概览, 进度, 大纲,
/// 附件, 笔记 and 链接 (with the sheets linking here, as Obsidian shows them).
struct LibraryInspector: View {
    @Environment(\.modelContext) private var context
    let model: LibraryWorkspaceModel
    let sheets: [LibrarySheet]
    @Binding var tab: LibraryInspectorTab
    let onOpenLink: (LibraryLinkTarget) -> Void
    let onReveal: (LibrarySheet) -> Void

    @State private var showsGoalEditor = false
    @State private var addingKeyword = false
    @State private var keywordDraft = ""
    @State private var editingNote: LibrarySheetNote?
    @State private var erasingAttachment: LibraryAttachment?

    var body: some View {
        let session = model.activeSession
        let sheet = sheets.first { $0.id == session.sheetID }
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(LibraryInspectorTab.allCases) { item in
                    Button {
                        tab = item
                    } label: {
                        Image(systemName: item.symbol)
                            .interfaceFont(.system(size: 13, weight: .medium))
                            .frame(width: 30, height: 24)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(tab == item ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .help(item.title)
                    .accessibilityLabel(item.title)
                    .accessibilityAddTraits(tab == item ? .isSelected : [])
                }
                Spacer()
                Button {
                    showsGoalEditor = true
                } label: {
                    Label("文稿目标", systemImage: "target")
                        .labelStyle(.iconOnly)
                        .frame(width: 26, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("文稿目标")
                .accessibilityLabel("文稿目标")
                .disabled(sheet == nil)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            Divider()
            if let sheet {
                ScrollView {
                    // Lazy: a long sheet's outline and links run to hundreds of rows.
                    LazyVStack(alignment: .leading, spacing: 0) {
                        content(sheet, session: session)
                    }
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                Spacer()
                Text("没有已选的文稿")
                    .foregroundStyle(.tertiary)
                Spacer()
            }
        }
        .popover(isPresented: $showsGoalEditor, arrowEdge: .bottom) {
            if let sheet {
                LibrarySheetGoalEditor(sheet: sheet, statistics: session.statistics(of: sheet.id) ?? sheet.statistics) {
                    showsGoalEditor = false
                    model.save(context)
                }
            }
        }
        .sheet(item: $editingNote) { note in
            LibraryNoteEditor(text: note.text) { text in
                if let sheet { saveNote(note, text: text, in: sheet) }
                editingNote = nil
            } onCancel: {
                editingNote = nil
            }
        }
        .confirmationDialog("删除这个附件？", isPresented: Binding(get: { erasingAttachment != nil },
                                                             set: { if !$0 { erasingAttachment = nil } }),
                            presenting: erasingAttachment) { attachment in
            Button("删除", role: .destructive) {
                context.delete(attachment)
                erasingAttachment = nil
                model.save(context)
            }
            Button("取消", role: .cancel) { erasingAttachment = nil }
        } message: { attachment in
            Text(sheet.map { $0.text.contains(attachment.reference) } == true
                 ? "正文里指向它的图片或链接会显示为空白。删除后不能恢复。" : "删除后不能恢复。")
        }
        .task(id: model.noteRequest) {
            // 编辑 › 附加笔记…
            guard model.noteRequest != nil, sheet != nil else { return }
            model.noteRequest = nil
            editingNote = LibrarySheetNote(text: "")
        }
    }

    @ViewBuilder
    private func content(_ sheet: LibrarySheet, session: LibraryEditorSession) -> some View {
        switch tab {
        case .overview:
            progressSection(sheet, session: session, detailed: false)
            keywordSection(sheet)
            outlineSection(sheet, session: session)
            linkSection(sheet, includesBacklinks: false)
            notesSection(sheet)
            if !sheet.attachments.isEmpty { attachmentsSection(sheet, session: session) }
        case .progress:
            countsSection(sheet, session: session)
            progressSection(sheet, session: session, detailed: true)
            containerGoals(sheet)
        case .outline:
            outlineSection(sheet, session: session)
        case .attachments:
            attachmentsSection(sheet, session: session)
        case .notes:
            notesSection(sheet)
        case .links:
            linkSection(sheet, includesBacklinks: true)
        }
    }

    // MARK: Sections

    private func sectionHeader(_ title: String, add: (() -> Void)? = nil, help: String = "") -> some View {
        HStack {
            Text(title)
                .interfaceFont(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            Spacer()
            if let add {
                Button(action: add) {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help(help)
            }
        }
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func progressSection(_ sheet: LibrarySheet, session: LibraryEditorSession, detailed: Bool) -> some View {
        let statistics = session.statistics(of: sheet.id) ?? sheet.statistics
        sectionHeader(detailed ? "目标" : "进度")
        Button {
            showsGoalEditor = true
        } label: {
            HStack(spacing: 12) {
                if let goal = sheet.goal {
                    let value = statistics.value(goal.unit)
                    LibraryGoalRing(progress: goal.progress(value), state: goal.state(value), lineWidth: 5)
                        .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(goal.comparison == .perDay ? "今天已写" : "已经完成")
                            .interfaceFont(.caption)
                        Text(goal.measured(value).formatted())
                            .interfaceFont(.title3.weight(.semibold))
                            .monospacedDigit()
                        Text(goal.unit.goalTitle)
                            .interfaceFont(.caption)
                    }
                } else {
                    Circle()
                        .fill(.quaternary)
                        .frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("无").interfaceFont(.caption)
                        Text("目标").interfaceFont(.title3.weight(.semibold))
                        Text("设置").interfaceFont(.caption)
                    }
                }
                Spacer()
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(sheet.goal?.summary ?? "设定文稿目标")
        if detailed, let goal = sheet.goal {
            let value = statistics.value(goal.unit)
            VStack(alignment: .leading, spacing: 4) {
                Text(goal.summary)
                if let quota = goal.dailyQuota(value), let deadline = goal.deadline {
                    Text("截止 \(deadline.formatted(date: .abbreviated, time: .omitted))，每天约 \(quota.formatted()) \(goal.unit.goalTitle)")
                }
                Text(stateText(goal, value: value))
                    .foregroundStyle(.secondary)
            }
            .interfaceFont(.callout)
            .padding(.top, 8)
        }
        Divider().padding(.top, 12)
    }

    private func stateText(_ goal: WritingGoal, value: Int) -> String {
        switch goal.state(value) {
        case .underway:
            let left = max(0, goal.target - goal.measured(value))
            return "还差 \(left.formatted()) \(goal.unit.goalTitle)"
        case .reached: return goal.comparison == .atMost ? "在目标之内" : "已达到目标"
        case .exceeded: return "超出目标"
        }
    }

    @ViewBuilder
    private func countsSection(_ sheet: LibrarySheet, session: LibraryEditorSession) -> some View {
        let statistics = session.selectionStatistics ?? session.statistics(of: sheet.id) ?? sheet.statistics
        sectionHeader(session.selectionStatistics == nil ? "计数器" : "计数器（所选文字）")
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            countRow("字符", statistics.display(.characters))
            countRow("不计空格", statistics.display(.charactersExcludingSpaces))
            countRow("字", statistics.display(.words))
            countRow("句", statistics.display(.sentences))
            countRow("字/句", statistics.wordsPerSentence.formatted(.number.precision(.fractionLength(1))))
            countRow("段落", statistics.display(.paragraphs))
            countRow("行", statistics.display(.lines))
            countRow("页面", statistics.display(.pages))
        }
        Divider().padding(.top, 12)
        sectionHeader("阅读时间")
        Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 4) {
            countRow("慢", statistics.display(.slowReading))
            countRow("平均", statistics.display(.averageReading))
            countRow("快", statistics.display(.fastReading))
            countRow("朗读", statistics.display(.speaking))
        }
        Divider().padding(.top, 12)
    }

    private func countRow(_ title: String, _ value: String) -> some View {
        GridRow {
            Text(title)
            Text(value)
                .monospacedDigit()
                .gridColumnAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .interfaceFont(.callout)
    }

    /// The goals of the groups and the project the sheet is in.
    @ViewBuilder
    private func containerGoals(_ sheet: LibrarySheet) -> some View {
        let holders = ancestors(of: sheet).filter { $0.goal != nil }
        if !holders.isEmpty {
            sectionHeader("所在组的目标")
            ForEach(holders) { group in
                if let goal = group.goal {
                    let value = group.statistics.value(goal.unit)
                    HStack(spacing: 10) {
                        LibraryGoalRing(progress: goal.progress(value), state: goal.state(value), lineWidth: 3)
                            .frame(width: 22, height: 22)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.title).interfaceFont(.callout.weight(.medium))
                            Text("\(goal.measured(value).formatted()) / \(goal.target.formatted()) \(goal.unit.goalTitle)")
                                .interfaceFont(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    .padding(.vertical, 3)
                }
            }
        }
    }

    private func ancestors(of sheet: LibrarySheet) -> [LibraryGroup] {
        var result: [LibraryGroup] = []
        var node = sheet.group
        while let group = node {
            result.append(group)
            node = group.parent
        }
        return result
    }

    @ViewBuilder
    private func keywordSection(_ sheet: LibrarySheet) -> some View {
        let written = LibrarySheetDigests.shared.digest(for: sheet).tags.filter { !sheet.keywords.contains($0) }
        sectionHeader("关键字", add: {
            keywordDraft = ""
            addingKeyword = true
        }, help: "添加关键字")
        if sheet.keywords.isEmpty, written.isEmpty, !addingKeyword {
            Button("添加关键字") {
                keywordDraft = ""
                addingKeyword = true
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
        }
        LibraryFlowLayout(spacing: 5) {
            ForEach(sheet.keywords, id: \.self) { keyword in
                LibraryKeywordChip(text: keyword)
                    .contextMenu {
                        Button("移除关键字") {
                            sheet.keywords.removeAll { $0 == keyword }
                            model.save(context)
                        }
                    }
            }
            ForEach(written, id: \.self) { tag in
                LibraryKeywordChip(text: "#" + tag)
                    .help("写在正文里的标签")
            }
        }
        if addingKeyword {
            TextField("关键字", text: $keywordDraft)
                .textFieldStyle(.roundedBorder)
                .onSubmit {
                    let value = keywordDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !value.isEmpty { sheet.keywords.append(value) }
                    model.save(context)
                    keywordDraft = ""
                    addingKeyword = false
                }
                .onExitCommand { addingKeyword = false }
                .padding(.top, 6)
        }
        Divider().padding(.top, 12)
    }

    @ViewBuilder
    private func outlineSection(_ sheet: LibrarySheet, session: LibraryEditorSession) -> some View {
        let headings = LibrarySheetDigests.shared.digest(for: sheet).outline
        sectionHeader("大纲")
        if headings.isEmpty {
            Text("用 # 写下标题，大纲就会列在这里。")
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
        }
        LibraryInspectorOutline(model: model, sheet: sheet, session: session, headings: headings)
        if tab == .overview { Divider().padding(.top, 12) }
    }

    @ViewBuilder
    private func linkSection(_ sheet: LibrarySheet, includesBacklinks: Bool) -> some View {
        let digest = LibrarySheetDigests.shared.digest(for: sheet)
        let links = (sheets: digest.sheetLinks, addresses: digest.addresses)
        let titles = Array(NSOrderedSet(array: links.sheets.map(MarkdownXL.wikiTargetTitle))) as? [String] ?? []
        let addresses = Array(NSOrderedSet(array: links.addresses)) as? [String] ?? []
        if tab == .links || !titles.isEmpty || !addresses.isEmpty {
            // Every title read once for all the links, not the 文库 fetched for each.
            let known = titles.isEmpty ? [:] : LibraryStore.titleIndex(of: sheets)
            sectionHeader(includesBacklinks ? "这篇文稿链接到" : "链接")
            if titles.isEmpty, addresses.isEmpty {
                Text("用 [[标题]] 链接到别的文稿，或按 ⌘K 加入链接。")
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(titles, id: \.self) { title in
                let exists = known[LibraryStore.normalizedTitle(title)] != nil
                linkRow(title, symbol: exists ? "doc.text" : "doc.badge.plus",
                        help: exists ? "打开这篇文稿" : "还没有这篇文稿，点按新建") {
                    onOpenLink(.sheet(title))
                }
            }
            ForEach(addresses, id: \.self) { address in
                linkRow(address, symbol: "link", help: "打开链接") { onOpenLink(.address(address)) }
            }
            if !includesBacklinks { Divider().padding(.top, 12) }
        }
        if includesBacklinks {
            let backlinks = LibraryStore.backlinks(to: sheet, among: sheets)
            let wanted = LibraryStore.normalizedTitle(sheet.title)
            sectionHeader("链接到这里的文稿")
            if backlinks.isEmpty {
                Text(sheet.title.isEmpty
                     ? "这篇文稿还没有标题。"
                     : "还没有文稿用 [[\(sheet.title)]] 链接到这里。")
                    .interfaceFont(.callout)
                    .foregroundStyle(.secondary)
            }
            ForEach(backlinks) { other in
                Button {
                    onReveal(other)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(other.title.isEmpty ? "空白文稿" : other.title)
                            .interfaceFont(.callout.weight(.medium))
                        Text(LibrarySheetDigests.shared.digest(for: other).mentions[wanted] ?? "")
                            .interfaceFont(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(8)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 7))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.bottom, 4)
            }
        }
    }

    private func linkRow(_ title: String, symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .interfaceFont(.callout)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 3)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private func notesSection(_ sheet: LibrarySheet) -> some View {
        sectionHeader("笔记", add: {
            guard sheet.notesAreReadable else {
                model.errorMessage = "这份文稿的笔记无法读取，原数据已保留。请从备份恢复后再编辑。"
                return
            }
            editingNote = LibrarySheetNote(text: "")
        }, help: "添加文稿笔记")
        if !sheet.notesAreReadable {
            Text("笔记无法读取。已保留原数据并停止覆盖，请从备份恢复。")
                .foregroundStyle(.red).interfaceFont(.callout)
        } else if sheet.notes.isEmpty {
            Text("笔记写在文稿旁边，不算进正文，也不会导出。")
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
        }
        ForEach(sheet.notes) { note in
            Text(note.text)
                .interfaceFont(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.yellow.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { editingNote = note }
                .contextMenu {
                    Button("编辑…") { editingNote = note }
                    Button("删除笔记", role: .destructive) {
                        sheet.notes.removeAll { $0.id == note.id }
                        model.save(context)
                    }
                }
                .padding(.bottom, 6)
        }
    }

    // MARK: 附件

    @ViewBuilder
    private func attachmentsSection(_ sheet: LibrarySheet, session: LibraryEditorSession) -> some View {
        let items = sheet.attachments.sorted { $0.createdAt < $1.createdAt }
        let digest = LibrarySheetDigests.shared.digest(for: sheet)
        let used = Set(digest.images + digest.addresses)
        sectionHeader("附件", add: { addAttachments(to: sheet) }, help: "添加图片或文件")
        if items.isEmpty {
            Button("添加…") { addAttachments(to: sheet) }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
            Text("图片和文件跟着文稿保存。把图片拖进正文，或在正文里粘贴，也会加到这里。")
                .interfaceFont(.callout)
                .foregroundStyle(.secondary)
        }
        ForEach(items) { attachment in
            LibraryAttachmentRow(attachment: attachment, isUsed: used.contains(attachment.reference))
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { open(attachment) }
                .draggable(LibraryStore.markdown(for: attachment))
                .contextMenu {
                    Button("插入到正文") {
                        session.insert(LibraryStore.markdown(for: attachment), action: "插入附件")
                        session.focus()
                    }
                    .disabled(!session.isEditing || LibraryStore.isInTrash(sheet))
                    Button("打开") { open(attachment) }
                    Button("存储为…") { saveCopy(of: attachment) }
                    Divider()
                    Button("删除附件…", role: .destructive) { erasingAttachment = attachment }
                }
                .padding(.bottom, 4)
        }
        if tab == .overview { Divider().padding(.top, 12) }
    }

    private func addAttachments(to sheet: LibrarySheet) {
        var problems: [String] = []
        for url in LibraryAttachmentPanel.chooseFiles(imagesOnly: false) {
            do {
                try LibraryStore.attach(fileAt: url, to: sheet, in: context)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        model.save(context)
        if !problems.isEmpty { model.errorMessage = problems.joined(separator: "\n") }
    }

    private func open(_ attachment: LibraryAttachment) {
        do {
            try LibraryStore.open(attachment)
        } catch {
            model.errorMessage = "没能打开附件：\(error.localizedDescription)"
        }
    }

    private func saveCopy(of attachment: LibraryAttachment) {
        guard let url = LibraryAttachmentPanel.chooseDestination(named: attachment.fileName) else { return }
        do {
            try attachment.data.write(to: url, options: .atomic)
        } catch {
            model.errorMessage = "没能存储附件：\(error.localizedDescription)"
        }
    }

    private func saveNote(_ note: LibrarySheetNote, text: String, in sheet: LibrarySheet) {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var notes = sheet.notes
        if let index = notes.firstIndex(where: { $0.id == note.id }) {
            if value.isEmpty { notes.remove(at: index) } else { notes[index].text = value }
        } else if !value.isEmpty {
            notes.append(LibrarySheetNote(id: note.id, text: value))
        }
        sheet.notes = notes
        model.save(context)
    }
}

/// 大纲's headings in the 操作面板, the one the caret is under marked. A
/// view of its own, so the caret moving redraws only these rows.
private struct LibraryInspectorOutline: View {
    let model: LibraryWorkspaceModel
    let sheet: LibrarySheet
    let session: LibraryEditorSession
    let headings: [MarkdownXL.Heading]

    var body: some View {
        let current = session.sheetID == sheet.id
            ? headings.last { $0.location <= session.caretLocation }?.location : nil
        ForEach(headings) { heading in
            Button {
                if let editor = model.layout.editorTab {
                    model.layout.activate(editor)
                }
                session.reveal(heading.location, in: sheet.id, flashes: true)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "circle")
                        .interfaceFont(.system(size: 7, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Text(heading.title.isEmpty ? "无标题" : heading.title)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                .interfaceFont(.callout.weight(heading.level <= 2 ? .medium : .regular))
                .padding(.leading, CGFloat(min(heading.level, 6) - 1) * 12)
                .padding(.vertical, 3)
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(current == heading.location ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear),
                            in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }
}

/// Writing a 文稿笔记.
struct LibraryNoteEditor: View {
    @State var text: String
    let onDone: (String) -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("文稿笔记").interfaceFont(.headline)
            TextEditor(text: $text)
                .interfaceFont(.body)
                .frame(minHeight: 160)
                .scrollContentBackground(.hidden)
                .padding(6)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
            HStack {
                Spacer()
                Button("取消", role: .cancel, action: onCancel)
                    .keyboardShortcut(.cancelAction)
                Button("完成") { onDone(text) }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
    }
}

/// Chips that wrap onto the next line.
struct LibraryFlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                y += line + spacing
                x = 0
                line = 0
            }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: min(width, widest), height: subviews.isEmpty ? 0 : y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX {
                y += line + spacing
                x = bounds.minX
                line = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}

/// One attachment in the 操作面板: a thumbnail or the file's icon, its name and size.
struct LibraryAttachmentRow: View {
    let attachment: LibraryAttachment
    let isUsed: Bool

    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    Image(nsImage: NSWorkspace.shared.icon(for: UTType(attachment.typeIdentifier) ?? .data))
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                }
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.fileName.isEmpty ? "附件" : attachment.fileName)
                    .interfaceFont(.callout)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.data.count), countStyle: .file)
                     + (isUsed ? "" : " · 未用在正文"))
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(6)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .help("连按打开；拖进正文插入")
        .accessibilityElement(children: .combine)
        .task(id: attachment.id) {
            guard attachment.kind == .image else { return }
            let data = attachment.data
            let image = await Task.detached(priority: .utility) {
                LibraryImagePreview.make(from: data, height: 44, scale: 2, fullColor: true)
            }.value
            thumbnail = image.map { NSImage(cgImage: $0, size: NSSize(width: $0.width, height: $0.height)) }
        }
    }
}

/// The open and save panels for 附件.
@MainActor
enum LibraryAttachmentPanel {
    /// Files to attach; only images for 附加图片….
    static func chooseFiles(imagesOnly: Bool) -> [URL] {
        let panel = NSOpenPanel()
        panel.title = imagesOnly ? "附加图片" : "添加附件"
        panel.prompt = "添加"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        if imagesOnly { panel.allowedContentTypes = [.image] }
        return panel.runModal() == .OK ? panel.urls : []
    }

    static func chooseDestination(named name: String) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name.isEmpty ? "附件" : name
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }
}
