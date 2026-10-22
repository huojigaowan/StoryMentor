import AppKit
import Foundation
import PDFKit

/// A delivery is a snapshot of the author's board and formal episode documents.
/// It never synthesizes missing material or adopts an AI candidate during export.
@MainActor
enum ProjectDeliveryExport {
    struct Snapshot {
        var title: String
        var outline: String
        var synopsis: String
        var characters: String
        var board: String
        var episodes: [ManuscriptExport.EpisodeSlice]
        var names: Set<String>
        /// Episodes that exist in the project file.
        var actualCount: Int
        /// Episodes planned in the series workshop (may be nil before a plan exists).
        var plannedCount: Int?

        static let emptyStatus = "尚无正文"

        var writtenEpisodeCount: Int { episodes.filter { $0.status != Snapshot.emptyStatus }.count }
        var emptyEpisodeCount: Int { episodes.count - writtenEpisodeCount }
    }

    static func snapshot(project: StoryProject, plan: ScreenplayStoryPlan, workshop: StoryWorkshop?) -> Snapshot {
        let board = workshop.map { plan.mergingWorkshop($0) } ?? plan
        let cards = Dictionary(uniqueKeysWithValues: (workshop?.cards ?? []).map { ($0.id, $0) })
        func entry(_ beat: ScreenplayBeat) -> String {
            let card = beat.workshopCardID.flatMap { cards[$0] }
            let state: String
            if let card, let workshop {
                state = WorkshopPolicy.state(of: card, in: workshop).title
            } else {
                state = "未锁定"
            }
            let text = beat.body.trimmingCharacters(in: .whitespacesAndNewlines)
            let content = text.isEmpty ? "（尚未填写）" : text
            return "### \(beat.title.isEmpty ? "未命名卡片" : beat.title)\n状态：\(state) · 类型：\(beat.templateArea?.title ?? "自由卡片")\n\n\(content)"
        }
        let byID = Dictionary(uniqueKeysWithValues: board.beats.map { ($0.id, $0) })
        var outline: [String] = []
        let plannedEpisodes = Set(board.timeline.map { $0.episode ?? 0 }).sorted()
        for episode in plannedEpisodes {
            let number = episode == 0 ? nil : episode
            outline.append("## " + (number.map { "第\($0)集" } ?? "未定集"))
            for lane in board.lanes {
                for slot in board.slots(episode: number, lane: lane.id) {
                    guard let beat = byID[slot.beatID] else { continue }
                    outline.append("\(entry(beat))\n\n安排：\(lane.title) · 第 \(board.pageRange(of: beat.id) ?? "?") 页")
                }
            }
        }
        func category(_ areas: Set<WorkshopArea>) -> String {
            board.beats.filter { $0.templateArea.map(areas.contains) ?? false }
                .map(entry).joined(separator: "\n\n")
        }
        var fullBoard: [String] = []
        for area in WorkshopArea.allCases where area != .manuscript {
            let text = category([area])
            if !text.isEmpty { fullBoard.append("## \(area.title)\n\n\(text)") }
        }
        let free = board.beats.filter { $0.templateArea == nil }.map(entry)
        if !free.isEmpty { fullBoard.append("## 自由卡片\n\n" + free.joined(separator: "\n\n")) }
        let links = board.connections.compactMap { link -> String? in
            guard let from = byID[link.sourceID], let to = byID[link.targetID] else { return nil }
            return "\(from.title) \(link.bidirectional ? "↔" : "→") \(to.title)"
        }
        if !links.isEmpty { fullBoard.append("## 卡片连线\n\n" + links.joined(separator: "\n")) }
        let actualEpisodes = project.episodes.sorted { $0.ordinal < $1.ordinal }
        let expectedCount = max(workshop?.spec.episodeCount ?? 0, actualEpisodes.map(\.ordinal).max() ?? 0)
        let episodes: [ManuscriptExport.EpisodeSlice] = (1...max(1, expectedCount)).map { ordinal in
            let episode = actualEpisodes.first { $0.ordinal == ordinal }
            let text: String
            if let episode, project.currentEpisode?.id == episode.id {
                // An intentionally emptied current document must remain empty.
                text = project.screenplayText
            } else {
                text = episode?.bodyText ?? ""
            }
            return .init(ordinal: ordinal, title: episode?.title ?? "第\(ordinal)集",
                         status: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? Snapshot.emptyStatus : "剧本页当前正文",
                         text: text)
        }
        return Snapshot(title: project.title, outline: outline.joined(separator: "\n\n"),
                        synopsis: category([.synopsis]), characters: category([.characters, .relationships]),
                        board: fullBoard.joined(separator: "\n\n"), episodes: episodes,
                        names: Set(board.beats.filter { $0.templateArea == .characters }.map(\.title)),
                        actualCount: actualEpisodes.count, plannedCount: workshop?.spec.episodeCount)
    }

    /// `includeEmptyEpisodes` false drops episodes with no text, so a 2-episode project does not write 40 files.
    static func files(_ snapshot: Snapshot, includeEmptyEpisodes: Bool = true) throws -> [ManuscriptExport.File] {
        func section(_ part: String, _ text: String, _ lead: String, _ empty: String) -> ManuscriptExport.File {
            ManuscriptExport.plainFile(projectTitle: snapshot.title, part: part,
                                      markdown: text.isEmpty ? empty : text, lead: lead)
        }
        var files = [
            section("01-大纲", snapshot.outline, "来自大纲，按集排列；每集按泳道从上到下，泳道里按页码先后。", "尚未在大纲上安排卡片。"),
            section("02-梗概", snapshot.synopsis, "来自节拍板的全剧梗概卡片，保留每一部分及确认状态。", "尚无全剧梗概。请在节拍板选择「模板 → 全剧梗概」撰写。"),
            section("03-人设", snapshot.characters, "汇总节拍板所有人物与人物关系卡片；分开设计的部分逐项保留，未锁定内容仍标明状态。", "尚无人物卡片。请在节拍板用人物模板设计人设。")
        ]
        let episodes = includeEmptyEpisodes ? snapshot.episodes : snapshot.episodes.filter { $0.status != Snapshot.emptyStatus }
        for episode in episodes {
            files.append(ManuscriptExport.episodeSliceFile(projectTitle: snapshot.title, episode: episode, names: snapshot.names))
        }
        files.append(section("05-节拍板资料", snapshot.board, "节拍板全部卡片按类型归类，保留自由卡片、设定与连线，供交付核对。", "节拍板为空。"))
        let combined = PDFDocument()
        for file in files {
            guard let document = PDFDocument(data: file.data), document.pageCount > 0 else {
                throw WorkbenchError.message("PDF 生成失败：\(file.name)。未写入交付文件。")
            }
            for index in 0..<document.pageCount {
                guard let page = document.page(at: index)?.copy() as? PDFPage else {
                    throw WorkbenchError.message("无法合订 PDF：\(file.name)。")
                }
                combined.insert(page, at: combined.pageCount)
            }
        }
        combined.documentAttributes = [PDFDocumentAttribute.titleAttribute: snapshot.title + " · 整剧交付", PDFDocumentAttribute.creatorAttribute: ProductIdentity.displayName]
        guard let data = combined.dataRepresentation() else { throw WorkbenchError.message("整剧合订 PDF 生成失败。") }
        let name = ManuscriptExport.filename(snapshot.title, "00-整剧合订")
        files.insert(.init(name: name, data: data, watermark: "\(snapshot.title) · \(ProductIdentity.displayName)"), at: 0)
        return files
    }

    /// Stage a complete new folder so an unsuccessful export never replaces a previous delivery.
    static func write(_ files: [ManuscriptExport.File], projectTitle: String, to parent: URL) throws -> URL {
        guard !files.isEmpty, Set(files.map(\.name)).count == files.count,
              files.allSatisfy({ PDFDocument(data: $0.data)?.pageCount ?? 0 > 0 }) else {
            throw WorkbenchError.message("交付文件不完整，已停止导出。")
        }
        let scoped = parent.startAccessingSecurityScopedResource()
        defer { if scoped { parent.stopAccessingSecurityScopedResource() } }
        let stem = String(ManuscriptExport.filename(projectTitle, "整剧交付").dropLast(4))
        let folder = parent.appendingPathComponent(stem + "-" + String(UUID().uuidString.prefix(8)), isDirectory: true)
        let staging = parent.appendingPathComponent(".delivery-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false)
        do {
            for file in files { try file.data.write(to: staging.appendingPathComponent(file.name), options: .atomic) }
            try FileManager.default.moveItem(at: staging, to: folder)
        } catch {
            try? FileManager.default.removeItem(at: staging)
            throw error
        }
        for file in files { ExportLedger.append(fileName: file.name, data: file.data, watermark: file.watermark) }
        return folder
    }

    /// Shows the export manifest first (actual / planned / empty episodes) and asks whether to include empty episodes.
    /// Returns nil when the author cancels.
    static func confirmManifest(_ snapshot: Snapshot) -> Bool? {
        let alert = NSAlert()
        alert.messageText = "导出整剧交付"
        let planned = snapshot.plannedCount.map { "\($0) 集" } ?? "未设定"
        alert.informativeText = """
        实际集数：\(snapshot.actualCount) 集
        有正文：\(snapshot.writtenEpisodeCount) 集
        规划集数：\(planned)
        空集：\(snapshot.emptyEpisodeCount) 集

        将写出大纲、梗概、人设、节拍板资料各 1 份，有正文的集各 1 份，以及整剧合订 PDF。
        “只导出有正文的集”不写空集；“包含空集”会为每个空集写一份“尚无正文”的 PDF。
        """
        alert.addButton(withTitle: "只导出有正文的集")
        alert.addButton(withTitle: "包含空集")
        alert.addButton(withTitle: "取消")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return false
        case .alertSecondButtonReturn: return true
        default: return nil
        }
    }

    static func promptAndWrite(_ snapshot: Snapshot) throws -> URL? {
        guard let includeEmpty = confirmManifest(snapshot) else { return nil }
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "导出整剧"
        let written = includeEmpty ? snapshot.episodes.count : snapshot.writtenEpisodeCount
        panel.message = "新建交付文件夹，包含大纲、梗概、人设、\(written) 集正文、节拍板资料及整剧合订 PDF。未完成和未锁定内容会注明。"
        guard panel.runModal() == .OK, let parent = panel.url else { return nil }
        return try write(files(snapshot, includeEmptyEpisodes: includeEmpty), projectTitle: snapshot.title, to: parent)
    }
}
