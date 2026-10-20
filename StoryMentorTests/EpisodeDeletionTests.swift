import Foundation
import SwiftData
import Testing
@testable import StoryMentor

/// Deleting episodes from the 正文 sidebar. Tests run inside the app, so the
/// tombstone list they add to is the app's own preference; each test puts it back.
@MainActor
struct EpisodeDeletionTests {
    private struct Rig {
        let container: ModelContainer
        let project: StoryProject
        let store: LockedBundleStore
        let digests: StoryDigestCoordinator
        var context: ModelContext { container.mainContext }

        func episode(_ id: UUID) -> StoryEpisode? { project.episodes.first { $0.id == id } }
        var ordered: [StoryEpisode] { project.episodes.sorted { $0.ordinal < $1.ordinal } }
    }

    private func makeRig(_ episodes: [(title: String, body: String)], firstUsesProjectID: Bool = false) throws -> Rig {
        let container = try ModelContainer(for: StoryProject.self, StoryEpisode.self, ScreenplayWorkspaceState.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true))
        let project = StoryProject(title: "删除分集")
        container.mainContext.insert(project)
        for (offset, item) in episodes.enumerated() {
            let episode = offset == 0 && firstUsesProjectID
                ? StoryEpisode(id: project.id, ordinal: 1, title: item.title)
                : StoryEpisode(ordinal: offset + 1, title: item.title)
            episode.bodyText = item.body
            episode.project = project
            project.episodes.append(episode)
            container.mainContext.insert(episode)
        }
        let first = project.episodes.sorted { $0.ordinal < $1.ordinal }.first
        project.activeEpisodeID = first?.id
        project.screenplayText = first?.bodyText ?? ""
        try container.mainContext.save()
        let store = LockedBundleStore(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let suite = "EpisodeDeletionTests-\(UUID().uuidString)"
        return Rig(container: container, project: project, store: store,
                   digests: StoryDigestCoordinator(defaults: UserDefaults(suiteName: suite)!))
    }

    private func keepingTombstones<T>(_ body: () throws -> T) rethrows -> T {
        let key = ProjectPersistenceStore.tombstonedProjectIDsKey
        let saved = UserDefaults.standard.array(forKey: key)
        defer {
            if let saved { UserDefaults.standard.set(saved, forKey: key) }
            else { UserDefaults.standard.removeObject(forKey: key) }
        }
        return try body()
    }

    @Test func deletingEpisodesClosesTheGapAndKeepsWhatWasRemoved() throws {
        try keepingTombstones {
            let rig = try makeRig([
                ("第1集", "内. 茶馆 - 日\n\n掌柜擦着桌子。\n"),
                ("第 2 集", "外. 码头 - 夜\n\n船靠岸了。\n"),
                ("雨夜", "内. 当铺 - 夜\n\n雨下个不停。\n"),
                ("第4集", "外. 城门 - 晨\n\n城门开了。\n"),
            ], firstUsesProjectID: true)
            defer { try? FileManager.default.removeItem(at: rig.store.root) }
            let ids = rig.ordered.map(\.id)
            // The third episode is open, and it is one of the two that go.
            _ = try StoryEpisodeStore.activate(episodeID: ids[2], project: rig.project, in: rig.context)
            rig.context.insert(ScreenplayWorkspaceState(projectID: ids[2]))
            try rig.store.write("{}", to: StoryDigestStore.path(for: ids[2]))
            var plan = ScreenplayStoryPlan()
            let beats = (1...5).map { ScreenplayBeat(title: "卡片\($0)") }
            plan.beats = beats
            plan.timeline = [
                ScreenplayTimelineSlot(beatID: beats[0].id, episode: 1),
                ScreenplayTimelineSlot(beatID: beats[1].id, episode: 2),
                ScreenplayTimelineSlot(beatID: beats[2].id, episode: 3),
                ScreenplayTimelineSlot(beatID: beats[3].id, episode: 4),
                ScreenplayTimelineSlot(beatID: beats[4].id, episode: 6),
            ]
            try SeriesStoryPlanStore.write(plan, store: rig.store)

            let result = try StoryEpisodeStore.delete([rig.episode(ids[0])!, rig.episode(ids[2])!],
                project: rig.project, in: rig.context, store: rig.store, digests: rig.digests)

            #expect(result.ordinals == [1, 3])
            #expect(!result.madeBlankEpisode)
            #expect(rig.ordered.map(\.id) == [ids[1], ids[3]])
            #expect(rig.ordered.map(\.ordinal) == [1, 2])
            // Names the app gave follow the number.
            #expect(rig.ordered.map(\.title) == ["第 1 集", "第2集"])
            // The open episode went, so the one after it opens.
            #expect(rig.project.currentDocumentID == ids[3])
            #expect(rig.project.screenplayText == "外. 城门 - 晨\n\n城门开了。\n")

            let folder = try #require(result.backupFolder)
            #expect(try rig.store.read("\(folder)/第1集.fountain") == "内. 茶馆 - 日\n\n掌柜擦着桌子。\n")
            #expect(try rig.store.read("\(folder)/第3集-雨夜.fountain") == "内. 当铺 - 夜\n\n雨下个不停。\n")
            #expect(!FileManager.default.fileExists(atPath: try rig.store.url(StoryDigestStore.path(for: ids[2])).path))
            #expect(FileManager.default.fileExists(atPath: try rig.store.url("\(folder)/\(StoryDigestStore.path(for: ids[2]))").path))

            let saved = try #require(try SeriesStoryPlanStore.read(store: rig.store))
            let episodeOf = Dictionary(uniqueKeysWithValues: saved.timeline.map { ($0.beatID, $0.episode) })
            #expect(episodeOf[beats[0].id] == .some(nil))
            #expect(episodeOf[beats[1].id] == 1)
            #expect(episodeOf[beats[2].id] == .some(nil))
            #expect(episodeOf[beats[3].id] == 2)
            // A planned episode past the end keeps its distance to the rest.
            #expect(episodeOf[beats[4].id] == 4)

            let states = try rig.context.fetch(FetchDescriptor<ScreenplayWorkspaceState>())
            #expect(!states.contains { $0.projectID == ids[2] })
            let tombstones = ProjectPersistenceStore.tombstonedProjectIDs()
            #expect(tombstones.contains(ids[2]))
            #expect(!tombstones.contains(rig.project.id))

            // Startup repair must not bring the first episode (it had the
            // project's ID) or a recovered project back.
            try ProjectPersistenceStore.repairGraph(projects: [rig.project], in: rig.context)
            #expect(try rig.context.fetch(FetchDescriptor<StoryProject>()).count == 1)
            #expect(rig.ordered.map(\.id) == [ids[1], ids[3]])
        }
    }

    @Test func deletingEveryEpisodeLeavesOneBlankEpisodeToWriteIn() throws {
        try keepingTombstones {
            let rig = try makeRig([("第1集", "内. 茶馆 - 日\n"), ("第 2 集", "")])
            defer { try? FileManager.default.removeItem(at: rig.store.root) }
            let ids = rig.ordered.map(\.id)

            let result = try StoryEpisodeStore.delete(rig.project.episodes, project: rig.project, in: rig.context,
                store: rig.store, digests: rig.digests)

            #expect(result.madeBlankEpisode)
            #expect(result.ordinals == [1, 2])
            let blank = try #require(rig.ordered.first)
            #expect(rig.project.episodes.count == 1)
            #expect(!ids.contains(blank.id))
            #expect(blank.ordinal == 1)
            #expect(blank.title == "第 1 集")
            #expect(blank.bodyText.isEmpty)
            #expect(rig.project.currentDocumentID == blank.id)
            #expect(rig.project.screenplayText.isEmpty)
            // Only the episode with text left a file behind.
            let folder = try #require(result.backupFolder)
            #expect(try rig.store.read("\(folder)/第1集.fountain") == "内. 茶馆 - 日\n")
            #expect(!FileManager.default.fileExists(atPath: try rig.store.url("\(folder)/第2集.fountain").path))

            try ProjectPersistenceStore.repairGraph(projects: [rig.project], in: rig.context)
            #expect(rig.project.episodes.map(\.id) == [blank.id])
        }
    }

    @Test func reorderingKeepsAppGivenTitlesInStep() throws {
        let rig = try makeRig([("第1集", "一"), ("雨夜", "二"), ("第 3 集", "三")])
        let ids = rig.ordered.map(\.id)
        try StoryEpisodeStore.reorder(rig.episode(ids[2])!, to: 1, project: rig.project)
        #expect(rig.ordered.map(\.id) == [ids[2], ids[0], ids[1]])
        #expect(rig.ordered.map(\.title) == ["第 1 集", "第2集", "雨夜"])
    }

    @Test func episodeRangesFoldConsecutiveNumbers() {
        #expect(EpisodeListFormatting.ranges([5, 1, 2, 3, 8, 9]) == "1–3、5、8–9")
        #expect(EpisodeListFormatting.ranges([4]) == "4")
        #expect(EpisodeListFormatting.ranges([]) == "")
    }
}
