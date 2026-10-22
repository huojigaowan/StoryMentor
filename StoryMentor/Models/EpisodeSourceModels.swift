import Foundation

public enum EpisodeScriptFormat: String, Codable, Hashable, Sendable {
    case fountain
    case fdx
    /// A newly imported literal manuscript. Element styling may be inferred,
    /// but opening or editing must not rewrite authored text into Fountain.
    case plainText

    var preservesLiteralText: Bool { self == .fdx || self == .plainText }
}

public struct EpisodeSourceBinding: Codable, Hashable, Identifiable, Sendable {
    public var id: String { episodeId }
    public var episodeId: String
    public var ordinal: Int
    public var title: String
    public var sourceFileName: String
    public var sourcePath: String
    public var format: EpisodeScriptFormat
    public var embeddedText: String

    public init(
        episodeId: String,
        ordinal: Int,
        title: String,
        sourceFileName: String = "",
        sourcePath: String = "",
        format: EpisodeScriptFormat,
        embeddedText: String
    ) {
        self.episodeId = episodeId
        self.ordinal = ordinal
        self.title = title
        self.sourceFileName = sourceFileName
        self.sourcePath = sourcePath
        self.format = format
        self.embeddedText = embeddedText
    }
}

public struct FDXImportLossReport: Codable, Hashable, Sendable, Equatable {
    public var unrecognizedTypes: [String]
    public var degradedParagraphs: [String]
    public var discardedDualDialogue: [String]
    public var discardedRevisions: [String]

    public init(
        unrecognizedTypes: [String] = [],
        degradedParagraphs: [String] = [],
        discardedDualDialogue: [String] = [],
        discardedRevisions: [String] = []
    ) {
        self.unrecognizedTypes = unrecognizedTypes
        self.degradedParagraphs = degradedParagraphs
        self.discardedDualDialogue = discardedDualDialogue
        self.discardedRevisions = discardedRevisions
    }

    public static var empty: FDXImportLossReport { FDXImportLossReport() }

    public var isEmpty: Bool {
        unrecognizedTypes.isEmpty
            && degradedParagraphs.isEmpty
            && discardedDualDialogue.isEmpty
            && discardedRevisions.isEmpty
    }

    public var trustLine: String {
        if isEmpty {
            return "自产往返：高保真，未记录导入损失。"
        }
        return "外部或复杂 FDX：中等保真，已记录导入损失。"
    }

    public var detailLines: [String] {
        var lines = [trustLine]
        for item in unrecognizedTypes {
            lines.append("未识别 Type：\(item)")
        }
        lines.append(contentsOf: degradedParagraphs.map { "降级：\($0)" })
        lines.append(contentsOf: discardedDualDialogue)
        lines.append(contentsOf: discardedRevisions)
        return lines
    }
}
