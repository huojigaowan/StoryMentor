import Foundation
import SwiftData

/// A formal episode/document. Beats and characters remain project-owned; this
/// record only owns the episode's text and its per-episode arrangement.
@Model
final class StoryEpisode {
    @Attribute(.unique) var id: UUID
    var ordinal: Int
    var title: String
    var logline: String
    var bodyText: String
    var sourceFileName: String = ""
    var sourceFormatRaw: String = ""
    var importLossData: Data = Data()
    var targetPages: Double
    var activeRevisionID: UUID?
    /// Scene anchors adopted into this episode's formal document. The owning
    /// adoption service defines the Codable payload while this model preserves
    /// it independently per document.
    var adoptedScenesData: Data
    var createdAt: Date
    var updatedAt: Date
    var project: StoryProject?

    init(id: UUID = UUID(), ordinal: Int, title: String, bodyText: String = "",
         targetPages: Double = 120,
         createdAt: Date = .now, updatedAt: Date = .now) {
        self.id = id; self.ordinal = ordinal; self.title = title
        self.logline = ""; self.bodyText = bodyText; self.targetPages = targetPages
        activeRevisionID = nil; adoptedScenesData = Data()
        self.createdAt = createdAt; self.updatedAt = updatedAt
    }
}

@MainActor
extension StoryEpisode {
    var importLoss: FDXImportLossReport {
        get {
            PersistentPayloadCodec.decode(
                FDXImportLossReport.self,
                from: importLossData,
                default: .empty,
                label: "StoryEpisode.importLoss"
            )
        }
        set {
            importLossData = PersistentPayloadCodec.encode(
                newValue,
                preserving: importLossData,
                label: "StoryEpisode.importLoss"
            )
            updatedAt = .now
        }
    }

    var sourceFormat: EpisodeScriptFormat {
        get { EpisodeScriptFormat(rawValue: sourceFormatRaw) ?? .fountain }
        set { sourceFormatRaw = newValue.rawValue }
    }

}
