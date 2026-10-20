import Foundation
import SwiftData

@Model
final class StoryProject {
    @Attribute(.unique) var id: UUID
    var title: String
    var genreRawValue: String
    var projectFormatRawValue: String = ""
    var screenplayText: String = ""
    var createdAt: Date
    var updatedAt: Date
    var targetPages: Double = 120
    var activeEpisodeID: UUID?
    var episodeSourcesData: Data = Data()

    @Relationship(deleteRule: .cascade, inverse: \StoryEpisode.project)
    var episodes: [StoryEpisode] = []

    init(
        id: UUID = UUID(),
        title: String,
        genre: StoryGenre = .unselected,
        projectFormat: StoryProjectFormat = .standard,
        createdAt: Date = .now,
        updatedAt: Date = .now
    ) {
        self.id = id
        self.title = title
        self.genreRawValue = genre.rawValue
        self.projectFormatRawValue = (genre == .shortDrama ? StoryProjectFormat.shortDrama : projectFormat).rawValue
        self.targetPages = (genre == .shortDrama ? StoryProjectFormat.shortDrama : projectFormat).targetPages
        self.activeEpisodeID = nil
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

extension StoryProject {
    var projectFormat: StoryProjectFormat {
        get { StoryProjectFormat(rawValue: projectFormatRawValue) ?? (genre == .shortDrama ? .shortDrama : .standard) }
        set { projectFormatRawValue = newValue.rawValue }
    }

    @MainActor
    var currentEpisode: StoryEpisode? {
        guard let activeEpisodeID else { return episodes.first(where: { $0.id == id }) ?? episodes.sorted { $0.ordinal < $1.ordinal }.first }
        return episodes.first(where: { $0.id == activeEpisodeID })
    }

    @MainActor
    var currentDocumentID: UUID { currentEpisode?.id ?? id }
    var genre: StoryGenre {
        get { StoryGenre(rawValue: genreRawValue) ?? .unselected }
        set { genreRawValue = newValue.rawValue }
    }

    @MainActor
    var episodeSources: [EpisodeSourceBinding] {
        get {
            PersistentPayloadCodec.decode(
                [EpisodeSourceBinding].self,
                from: episodeSourcesData,
                default: [],
                label: "StoryProject.episodeSources"
            )
        }
        set {
            episodeSourcesData = PersistentPayloadCodec.encode(
                newValue,
                preserving: episodeSourcesData,
                label: "StoryProject.episodeSources"
            )
            touch()
        }
    }

    func touch() {
        updatedAt = .now
    }
}
