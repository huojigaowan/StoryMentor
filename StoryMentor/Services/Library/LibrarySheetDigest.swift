import Foundation
import Observation
import Synchronization

/// What the 操作面板, the 大纲 pane, the graph, keywords and filters read
/// from a sheet's text — its headings, written #标签, links and images —
/// found in one pass instead of one pass each.
nonisolated struct LibrarySheetDigest: Equatable, Sendable {
    var outline: [MarkdownXL.Heading] = []
    var tags: [String] = []
    /// `[[双链]]` targets, in order.
    var sheetLinks: [String] = []
    /// `[文字](地址)` addresses, in order.
    var addresses: [String] = []
    /// Inline images' addresses, in order.
    var images: [String] = []
    /// For each title a `[[双链]]` leads to (normalized), the first line
    /// leading there as a reader sees it: what 反向链接 quotes.
    var mentions: [String: String] = [:]

    init() {}

    init(markdown: String) {
        self = LibrarySheetDigestMemo().digest(of: markdown)
    }
}

/// Reads one sheet's digest again and again as it is edited, reading only
/// the lines whose text or block changed (`MarkdownLineMemo`), as
/// `TextStatisticsMemo` keeps counts. Gives what a reading of the whole
/// text gives. Safe to use from any thread.
nonisolated final class LibrarySheetDigestMemo: Sendable {
    private struct Line: Sendable {
        var headingLevel: Int?
        var headingTitle = ""
        var tags: [String] = []
        var sheetLinks: [String] = []
        var addresses: [String] = []
        var images: [String] = []
        /// The line as a reader sees it, when it holds a `[[双链]]`.
        var mention: String?
    }

    private let state = Mutex(MarkdownLineMemo<Line>())

    init() {}

    func digest(of markdown: String) -> LibrarySheetDigest {
        let markup = LibraryMarkupRegistry.active
        return state.withLock { memo in
            memo.read(markdown as NSString, markup: markup) { block, text in Self.read(block, in: text, markup: markup) }
            var digest = LibrarySheetDigest()
            var seenTags = Set<String>()
            for (index, line) in memo.values.enumerated() {
                if let level = line.headingLevel {
                    digest.outline.append(MarkdownXL.Heading(level: level, title: line.headingTitle,
                                                             location: memo.map.lines.starts[index]))
                }
                for tag in line.tags where seenTags.insert(tag).inserted { digest.tags.append(tag) }
                digest.sheetLinks += line.sheetLinks
                digest.addresses += line.addresses
                digest.images += line.images
                if let mention = line.mention {
                    for target in line.sheetLinks {
                        let title = LibraryStore.normalizedTitle(MarkdownXL.wikiTargetTitle(target))
                        if digest.mentions[title] == nil { digest.mentions[title] = mention }
                    }
                }
            }
            return digest
        }
    }

    private static func read(_ block: MarkdownXL.Block, in text: NSString,
                             markup: LibraryMarkupRegistry.Compiled) -> Line {
        var read = Line()
        if case .heading(let level) = block.kind {
            read.headingLevel = level
            read.headingTitle = MarkdownXL.plainContent(of: block, in: text).trimmingCharacters(in: .whitespaces)
        }
        guard block.kind.hasInlineMarks else { return read }
        for span in MarkdownXL.inlineSpans(of: block, in: text, markup: markup) {
            guard let target = span.target, !target.isEmpty else { continue }
            switch span.kind {
            case .wikiLink: read.sheetLinks.append(target)
            case .link: read.addresses.append(target)
            case .image: read.images.append(target)
            case .tag: read.tags.append(target)
            default: break
            }
        }
        if !read.sheetLinks.isEmpty {
            read.mention = MarkdownXL.plainInline(text.substring(with: block.range)).trimmingCharacters(in: .whitespaces)
        }
        return read
    }
}

/// Each sheet's digest, kept until the sheet or the markup changes. A long
/// sheet is read off the main thread, only its changed lines again: until
/// the reading arrives the last one stands, and views showing it update
/// when it brings something new.
@MainActor
@Observable
final class LibrarySheetDigests {
    static let shared = LibrarySheetDigests()
    /// Sheets up to this size (UTF-8 bytes, about 60 000 Chinese characters)
    /// are read where they are asked for.
    static let inlineBytes = 180_000
    /// Long sheets whose line readings are kept: the ones being written.
    private static let keptMemos = 3

    /// Goes up when a reading made in the background changes a digest.
    private(set) var revision = 0

    private struct Entry {
        let stamp: Date
        let markup: Int
        let digest: LibrarySheetDigest
    }

    @ObservationIgnored private var entries: [UUID: Entry] = [:]
    @ObservationIgnored private var reading: Set<UUID> = []
    /// Long sheets' line readings, the most recently read last.
    @ObservationIgnored private var memos: [(id: UUID, memo: LibrarySheetDigestMemo)] = []

    private init() {}

    func digest(for sheet: LibrarySheet) -> LibrarySheetDigest {
        _ = revision
        let markup = LibraryMarkupStore.shared.revision
        let stamp = sheet.updatedAt
        if let entry = entries[sheet.id], entry.stamp == stamp, entry.markup == markup { return entry.digest }
        let text = sheet.text
        if text.utf8.count <= Self.inlineBytes {
            let digest = LibrarySheetDigest(markdown: text)
            entries[sheet.id] = Entry(stamp: stamp, markup: markup, digest: digest)
            return digest
        }
        // One reading at a time per sheet; when it lands, a newer change asks again.
        if reading.insert(sheet.id).inserted {
            let id = sheet.id
            let memo = memo(for: id)
            Task { [weak self] in
                let digest = await Task.detached(priority: .userInitiated) { memo.digest(of: text) }.value
                guard let self else { return }
                self.reading.remove(id)
                let previous = self.entries[id]?.digest
                self.entries[id] = Entry(stamp: stamp, markup: markup, digest: digest)
                // Typing mostly leaves headings, links and tags as they were.
                if digest != previous { self.revision &+= 1 }
            }
        }
        return entries[sheet.id]?.digest ?? LibrarySheetDigest()
    }

    private func memo(for id: UUID) -> LibrarySheetDigestMemo {
        let memo = memos.first { $0.id == id }?.memo ?? LibrarySheetDigestMemo()
        memos.removeAll { $0.id == id }
        memos.append((id, memo))
        if memos.count > Self.keptMemos { memos.removeFirst(memos.count - Self.keptMemos) }
        return memo
    }
}
