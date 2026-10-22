import AppKit
import SwiftUI

/// 快速打开 (⌘O) finds sheets and groups by title and text; the 命令面板
/// (⇧⌘P) finds what the menus do. ↑↓ choose, ↩ opens in the tab in use,
/// ⌘↩ in a new tab, ⌘⌥↩ in a new tab group, as Obsidian's 快速切换; esc closes.
struct LibraryQuickOpen: View {
    let mode: LibraryQuickOpenMode
    let sheets: [LibrarySheet]
    let groups: [LibraryGroup]
    let commands: [LibraryCommand]
    let onOpenSheet: (LibrarySheet, LibraryOpenPlacement) -> Void
    let onOpenGroup: (LibraryGroup) -> Void
    let onCommand: (LibraryCommand) -> Void
    let onClose: () -> Void
    var onOpenMatch: ((LibrarySheet, LibraryOpenPlacement, Int) -> Void)? = nil

    @State private var query = ""
    @State private var highlighted = 0
    @State private var index = LibrarySearchIndex()
    @State private var hits: [LibrarySearchHit] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    enum Result: Identifiable {
        case sheet(LibrarySheet)
        case group(LibraryGroup)
        case command(LibraryCommand)

        var id: String {
            switch self {
            case .sheet(let sheet): "s" + sheet.id.uuidString
            case .group(let group): "g" + group.id.uuidString
            case .command(let command): "c" + command.title
            }
        }
    }

    private var results: [Result] {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .commands:
            let found = needle.isEmpty ? commands : commands.filter { $0.title.localizedCaseInsensitiveContains(needle) }
            return found.map(Result.command)
        case .sheets:
            var ranked: [(rank: Int, date: Date, result: Result)] = []
            let byID = Dictionary(sheets.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for hit in hits {
                if let sheet = byID[hit.id], !LibraryStore.isInTrash(sheet) {
                    ranked.append((hit.rank, hit.updatedAt, .sheet(sheet)))
                }
            }
            if needle.isEmpty { return ranked.prefix(30).map(\.result) }
            for group in groups where !group.isTrashed && group.kind != .screenplay && group.kind != .inbox
                && group.title.localizedCaseInsensitiveContains(needle) {
                ranked.append((2, group.updatedAt, .group(group)))
            }
            return ranked.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.date > $1.date }
                .prefix(60).map(\.result)
        }
    }

    private var searchKey: String {
        query + "|" + sheets.map { "\($0.id)@\($0.updatedAt.timeIntervalSinceReferenceDate):\(LibraryStore.isInTrash($0))" }.joined(separator: "|")
    }

    private func refreshSearch() async {
        guard mode == .sheets else { return }
        searching = true
        do {
            if !query.isEmpty { try await Task.sleep(for: .milliseconds(120)) }
            try Task.checkCancellation()
            let capturedQuery = query
            let documents = sheets.filter { !LibraryStore.isInTrash($0) }.map {
                LibrarySearchDocument(id: $0.id, title: $0.title, text: $0.text, updatedAt: $0.updatedAt)
            }
            let result = try await index.search(capturedQuery, documents: documents)
            try Task.checkCancellation()
            hits = result
            highlighted = min(highlighted, max(0, results.count - 1))
            searching = false
        } catch is CancellationError {
            // A newer query owns the spinner and result list.
        } catch { searching = false }
    }

    var body: some View {
        let found = results
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: mode == .sheets ? "magnifyingglass" : "command")
                    .interfaceFont(.system(size: 18))
                    .foregroundStyle(.secondary)
                TextField(mode == .sheets ? "快速打开" : "输入命令", text: $query)
                    .textFieldStyle(.plain)
                    .interfaceFont(.system(size: 22))
                    .focused($focused)
                    .onSubmit { open(found) }
                    .onExitCommand(perform: onClose)
                    .onKeyPress(.downArrow) {
                        highlighted = min(highlighted + 1, max(0, found.count - 1))
                        return .handled
                    }
                    .onKeyPress(.upArrow) {
                        highlighted = max(highlighted - 1, 0)
                        return .handled
                    }
                Text(mode == .sheets ? "文库" : "命令")
                    .interfaceFont(.title3.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)
            Divider()
            if found.isEmpty {
                Text(searching ? "正在检索…" : (query.isEmpty ? "文库里还没有文稿" : "没有找到"))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(24)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(found.enumerated()), id: \.element.id) { index, result in
                                row(result, isHighlighted: index == highlighted)
                                    .id(index)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        highlighted = index
                                        let flags = NSEvent.modifierFlags
                                        open(found, placement: flags.contains(.command)
                                             ? (flags.contains(.option) ? .split(.horizontal) : .newTab) : .current)
                                    }
                            }
                        }
                        .padding(8)
                    }
                    .frame(maxHeight: 380)
                    .onChange(of: highlighted) { _, value in proxy.scrollTo(value) }
                }
            }
            if mode == .sheets {
                Divider()
                hints
            }
        }
        .background {
            // ⌘↩ and ⌘⌥↩ reach these before the search field reads the key.
            Group {
                Button("在新标签页中打开") { open(found, placement: .newTab) }
                    .keyboardShortcut(.return, modifiers: .command)
                Button("在新标签组中打开") { open(found, placement: .split(.horizontal)) }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
            }
            .opacity(0)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .frame(width: 580)
        .studioGlassSurface(cornerRadius: 18)
        .shadow(color: .black.opacity(0.18), radius: 24, y: 10)
        .onChange(of: query) { _, _ in highlighted = 0; hits = []; searching = mode == .sheets }
        .onAppear { focused = true }
        .task(id: searchKey) { await refreshSearch() }
    }

    @ViewBuilder
    private func row(_ result: Result, isHighlighted: Bool) -> some View {
        HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                switch result {
                case .sheet(let sheet):
                    Text(sheet.title.isEmpty ? "空白文稿" : sheet.title)
                        .interfaceFont(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                    let excerpt = hits.first { $0.id == sheet.id }?.excerpt ?? ""
                    if !excerpt.isEmpty {
                        Text(excerpt)
                            .interfaceFont(.system(size: 12))
                            .lineLimit(2)
                            .opacity(0.85)
                    }
                    if let group = sheet.group, group.kind != .inbox {
                        Text(path(of: group))
                            .interfaceFont(.caption)
                            .opacity(0.6)
                    }
                case .group(let group):
                    Label(group.title, systemImage: group.displaySymbol)
                        .interfaceFont(.system(size: 13, weight: .semibold))
                    Text(group.parent.map(path) ?? "组")
                        .interfaceFont(.caption)
                        .opacity(0.6)
                case .command(let command):
                    Label(command.title, systemImage: command.symbol)
                        .interfaceFont(.system(size: 13, weight: .medium))
                }
            }
            Spacer(minLength: 8)
            if isHighlighted {
                VStack(spacing: 0) {
                    Image(systemName: "return")
                    Text(actionTitle(result)).interfaceFont(.caption)
                }
                .opacity(0.9)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .foregroundStyle(isHighlighted ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
        .background(isHighlighted ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .contextMenu {
            if case .sheet(let sheet) = result {
                Button("复制固定文稿链接") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(LibraryDocumentLink.markdown(for: sheet.id, title: sheet.title), forType: .string)
                }
            }
        }
    }

    private func actionTitle(_ result: Result) -> String {
        switch result {
        case .sheet: "编辑"
        case .group: "显示"
        case .command: "执行"
        }
    }

    private func path(of group: LibraryGroup) -> String {
        var names: [String] = []
        var node: LibraryGroup? = group
        while let current = node {
            if current.kind != .inbox { names.insert(current.title, at: 0) }
            node = current.parent
        }
        return names.joined(separator: " › ")
    }

    /// Obsidian's line of keys under the results.
    private var hints: some View {
        HStack(spacing: 14) {
            hint("↑↓", "导航")
            hint("↵", "打开")
            hint("⌘ ↵", "在新标签页中打开")
            hint("⌘ ⌥ ↵", "在新标签组中打开")
            hint("esc", "退出")
        }
        .interfaceFont(.system(size: 11))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func hint(_ keys: String, _ title: String) -> some View {
        HStack(spacing: 4) {
            Text(keys).fontWeight(.semibold)
            Text(title)
        }
    }

    private func open(_ found: [Result], placement: LibraryOpenPlacement = .current) {
        guard found.indices.contains(highlighted) else { return }
        switch found[highlighted] {
        case .sheet(let sheet):
            if let onOpenMatch, let hit = hits.first(where: { $0.id == sheet.id }), !query.isEmpty {
                onOpenMatch(sheet, placement, hit.location)
            } else { onOpenSheet(sheet, placement) }
        case .group(let group): onOpenGroup(group)
        case .command(let command): onCommand(command)
        }
    }
}
