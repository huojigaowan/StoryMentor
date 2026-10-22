import Foundation
import SwiftData
import Testing
@testable import StoryMentor

@MainActor
struct BackupFieldCoverageTests {
    @Test func everyPersistedFieldSurvivesCaptureAndRestore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = try LibraryStore.makeContainer(inMemory: true)
        let project = StoryProject(title: "备份完整性")
        source.mainContext.insert(project)
        project.title = "StoryProject.title：重要原文"
        project.genreRawValue = "StoryProject.genreRawValue：重要原文"
        project.projectFormatRawValue = "StoryProject.projectFormatRawValue：重要原文"
        project.screenplayText = "StoryProject.screenplayText：重要原文"
        project.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        project.updatedAt = Date(timeIntervalSince1970: 1_700_123_456)
        project.targetPages = 23.5
        project.activeEpisodeID = nil
        project.episodeSourcesData = Data([1, 3, 5, 7, 255])
        let episode = StoryEpisode(ordinal: 1, title: "开场")
        source.mainContext.insert(episode)
        episode.ordinal = 17
        episode.title = "StoryEpisode.title：重要原文"
        episode.logline = "StoryEpisode.logline：重要原文"
        episode.bodyText = "StoryEpisode.bodyText：重要原文"
        episode.sourceFileName = "StoryEpisode.sourceFileName：重要原文"
        episode.sourceFormatRaw = "StoryEpisode.sourceFormatRaw：重要原文"
        episode.importLossData = Data([1, 3, 5, 7, 255])
        episode.targetPages = 23.5
        episode.activeRevisionID = UUID()
        episode.adoptedScenesData = Data([1, 3, 5, 7, 255])
        episode.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        episode.updatedAt = Date(timeIntervalSince1970: 1_700_123_456)
        let workspace = ScreenplayWorkspaceState(projectID: episode.id)
        source.mainContext.insert(workspace)
        workspace.activeSceneIndex = 17
        workspace.metadataData = Data([1, 3, 5, 7, 255])
        workspace.sceneRecordsData = Data([1, 3, 5, 7, 255])
        workspace.revisionsData = Data([1, 3, 5, 7, 255])
        workspace.activeSceneID = UUID()
        workspace.generationStatus = "ScreenplayWorkspaceState.generationStatus：重要原文"
        workspace.generationCompletedScenes = 17
        workspace.generationTotalScenes = 17
        workspace.generationCurrentScene = 17
        workspace.generationMessage = "ScreenplayWorkspaceState.generationMessage：重要原文"
        workspace.generationStartedAt = Date(timeIntervalSince1970: 1_700_123_456)
        workspace.generationFinishedAt = Date(timeIntervalSince1970: 1_700_123_456)
        workspace.documentOptionsData = Data([1, 3, 5, 7, 255])
        workspace.productionOptionsData = Data([1, 3, 5, 7, 255])
        workspace.writingToolsData = Data([1, 3, 5, 7, 255])
        workspace.elementStylesData = Data([1, 3, 5, 7, 255])
        workspace.documentElementAssignmentsData = Data([1, 3, 5, 7, 255])
        workspace.elementStyleDefaultsVersion = 17
        workspace.paragraphElementAssignmentsVersion = 17
        workspace.reviewRoundsData = Data([1, 3, 5, 7, 255])
        workspace.memoryLedgerData = Data([1, 3, 5, 7, 255])
        workspace.flowSuggestionAcceptedCount = 17
        workspace.flowSuggestionRejectedCount = 17
        workspace.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        workspace.updatedAt = Date(timeIntervalSince1970: 1_700_123_456)
        let group = LibraryGroup(title: "组", kind: .notes)
        source.mainContext.insert(group)
        group.title = "LibraryGroup.title：重要原文"
        group.kindRaw = "LibraryGroup.kindRaw：重要原文"
        group.ordinal = 17
        group.tintRaw = "LibraryGroup.tintRaw：重要原文"
        group.symbolName = "LibraryGroup.symbolName：重要原文"
        group.isMaterial = true
        group.goalData = Data([1, 3, 5, 7, 255])
        group.sortRaw = "LibraryGroup.sortRaw：重要原文"
        group.screenplayProjectID = UUID()
        group.deadline = Date(timeIntervalSince1970: 1_700_123_456)
        group.trashedAt = Date(timeIntervalSince1970: 1_700_123_456)
        group.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        group.updatedAt = Date(timeIntervalSince1970: 1_700_123_456)
        group.filterData = Data([1, 3, 5, 7, 255])
        let sheet = LibrarySheet(text: "内容")
        source.mainContext.insert(sheet)
        sheet.text = "LibrarySheet.text：重要原文"
        sheet.ordinal = 17
        sheet.keywordsData = Data([1, 3, 5, 7, 255])
        sheet.notesData = Data([1, 3, 5, 7, 255])
        sheet.goalData = Data([1, 3, 5, 7, 255])
        sheet.isFavorite = true
        sheet.isMaterial = true
        sheet.characterCount = 17
        sheet.characterNoSpaceCount = 17
        sheet.wordCount = 17
        sheet.sentenceCount = 17
        sheet.paragraphCount = 17
        sheet.lineCount = 17
        sheet.trashedAt = Date(timeIntervalSince1970: 1_700_123_456)
        sheet.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        sheet.updatedAt = Date(timeIntervalSince1970: 1_700_123_456)
        sheet.glueID = UUID()
        sheet.graphTintRaw = "可选文字"
        sheet.linkAliasesData = Data([1, 3, 5, 7, 255])
        sheet.writingFormRaw = WritingForm.poetry.rawValue
        let attachment = LibraryAttachment(kind: .file, fileName: "附件", typeIdentifier: "public.data", data: Data([1]))
        source.mainContext.insert(attachment)
        attachment.kindRaw = "LibraryAttachment.kindRaw：重要原文"
        attachment.fileName = "LibraryAttachment.fileName：重要原文"
        attachment.typeIdentifier = "LibraryAttachment.typeIdentifier：重要原文"
        attachment.data = Data([1, 3, 5, 7, 255])
        attachment.caption = "LibraryAttachment.caption：重要原文"
        attachment.createdAt = Date(timeIntervalSince1970: 1_700_123_456)
        episode.project = project
        project.activeEpisodeID = episode.id
        sheet.group = group
        attachment.sheet = sheet
        try source.mainContext.save()
        let snapshot = try WorkspaceBackupSnapshot.capture(source.mainContext, attachmentsAt: root.appendingPathComponent("attachments"))
        let destination = try LibraryStore.makeContainer(inMemory: true)
        try snapshot.restore(into: destination.mainContext, attachmentsAt: root.appendingPathComponent("attachments"))
        let restoredStoryProject = try #require(destination.mainContext.fetch(FetchDescriptor<StoryProject>()).first)
        #expect(restoredStoryProject.id == project.id)
        #expect(restoredStoryProject.title == project.title)
        #expect(restoredStoryProject.genreRawValue == project.genreRawValue)
        #expect(restoredStoryProject.projectFormatRawValue == project.projectFormatRawValue)
        #expect(restoredStoryProject.screenplayText == project.screenplayText)
        #expect(restoredStoryProject.createdAt == project.createdAt)
        #expect(restoredStoryProject.updatedAt == project.updatedAt)
        #expect(restoredStoryProject.targetPages == project.targetPages)
        #expect(restoredStoryProject.activeEpisodeID == project.activeEpisodeID)
        #expect(restoredStoryProject.episodeSourcesData == project.episodeSourcesData)
        let restoredStoryEpisode = try #require(destination.mainContext.fetch(FetchDescriptor<StoryEpisode>()).first)
        #expect(restoredStoryEpisode.id == episode.id)
        #expect(restoredStoryEpisode.ordinal == episode.ordinal)
        #expect(restoredStoryEpisode.title == episode.title)
        #expect(restoredStoryEpisode.logline == episode.logline)
        #expect(restoredStoryEpisode.bodyText == episode.bodyText)
        #expect(restoredStoryEpisode.sourceFileName == episode.sourceFileName)
        #expect(restoredStoryEpisode.sourceFormatRaw == episode.sourceFormatRaw)
        #expect(restoredStoryEpisode.importLossData == episode.importLossData)
        #expect(restoredStoryEpisode.targetPages == episode.targetPages)
        #expect(restoredStoryEpisode.activeRevisionID == episode.activeRevisionID)
        #expect(restoredStoryEpisode.adoptedScenesData == episode.adoptedScenesData)
        #expect(restoredStoryEpisode.createdAt == episode.createdAt)
        #expect(restoredStoryEpisode.updatedAt == episode.updatedAt)
        let restoredScreenplayWorkspaceState = try #require(destination.mainContext.fetch(FetchDescriptor<ScreenplayWorkspaceState>()).first)
        #expect(restoredScreenplayWorkspaceState.id == workspace.id)
        #expect(restoredScreenplayWorkspaceState.projectID == workspace.projectID)
        #expect(restoredScreenplayWorkspaceState.activeSceneIndex == workspace.activeSceneIndex)
        #expect(restoredScreenplayWorkspaceState.metadataData == workspace.metadataData)
        #expect(restoredScreenplayWorkspaceState.sceneRecordsData == workspace.sceneRecordsData)
        #expect(restoredScreenplayWorkspaceState.revisionsData == workspace.revisionsData)
        #expect(restoredScreenplayWorkspaceState.activeSceneID == workspace.activeSceneID)
        #expect(restoredScreenplayWorkspaceState.generationStatus == workspace.generationStatus)
        #expect(restoredScreenplayWorkspaceState.generationCompletedScenes == workspace.generationCompletedScenes)
        #expect(restoredScreenplayWorkspaceState.generationTotalScenes == workspace.generationTotalScenes)
        #expect(restoredScreenplayWorkspaceState.generationCurrentScene == workspace.generationCurrentScene)
        #expect(restoredScreenplayWorkspaceState.generationMessage == workspace.generationMessage)
        #expect(restoredScreenplayWorkspaceState.generationStartedAt == workspace.generationStartedAt)
        #expect(restoredScreenplayWorkspaceState.generationFinishedAt == workspace.generationFinishedAt)
        #expect(restoredScreenplayWorkspaceState.documentOptionsData == workspace.documentOptionsData)
        #expect(restoredScreenplayWorkspaceState.productionOptionsData == workspace.productionOptionsData)
        #expect(restoredScreenplayWorkspaceState.writingToolsData == workspace.writingToolsData)
        #expect(restoredScreenplayWorkspaceState.elementStylesData == workspace.elementStylesData)
        #expect(restoredScreenplayWorkspaceState.documentElementAssignmentsData == workspace.documentElementAssignmentsData)
        #expect(restoredScreenplayWorkspaceState.elementStyleDefaultsVersion == workspace.elementStyleDefaultsVersion)
        #expect(restoredScreenplayWorkspaceState.paragraphElementAssignmentsVersion == workspace.paragraphElementAssignmentsVersion)
        #expect(restoredScreenplayWorkspaceState.reviewRoundsData == workspace.reviewRoundsData)
        #expect(restoredScreenplayWorkspaceState.memoryLedgerData == workspace.memoryLedgerData)
        #expect(restoredScreenplayWorkspaceState.flowSuggestionAcceptedCount == workspace.flowSuggestionAcceptedCount)
        #expect(restoredScreenplayWorkspaceState.flowSuggestionRejectedCount == workspace.flowSuggestionRejectedCount)
        #expect(restoredScreenplayWorkspaceState.createdAt == workspace.createdAt)
        #expect(restoredScreenplayWorkspaceState.updatedAt == workspace.updatedAt)
        let restoredLibraryGroup = try #require(destination.mainContext.fetch(FetchDescriptor<LibraryGroup>()).first)
        #expect(restoredLibraryGroup.id == group.id)
        #expect(restoredLibraryGroup.title == group.title)
        #expect(restoredLibraryGroup.kindRaw == group.kindRaw)
        #expect(restoredLibraryGroup.ordinal == group.ordinal)
        #expect(restoredLibraryGroup.tintRaw == group.tintRaw)
        #expect(restoredLibraryGroup.symbolName == group.symbolName)
        #expect(restoredLibraryGroup.isMaterial == group.isMaterial)
        #expect(restoredLibraryGroup.goalData == group.goalData)
        #expect(restoredLibraryGroup.sortRaw == group.sortRaw)
        #expect(restoredLibraryGroup.screenplayProjectID == group.screenplayProjectID)
        #expect(restoredLibraryGroup.deadline == group.deadline)
        #expect(restoredLibraryGroup.trashedAt == group.trashedAt)
        #expect(restoredLibraryGroup.createdAt == group.createdAt)
        #expect(restoredLibraryGroup.updatedAt == group.updatedAt)
        #expect(restoredLibraryGroup.filterData == group.filterData)
        let restoredLibrarySheet = try #require(destination.mainContext.fetch(FetchDescriptor<LibrarySheet>()).first)
        #expect(restoredLibrarySheet.id == sheet.id)
        #expect(restoredLibrarySheet.text == sheet.text)
        #expect(restoredLibrarySheet.ordinal == sheet.ordinal)
        #expect(restoredLibrarySheet.keywordsData == sheet.keywordsData)
        #expect(restoredLibrarySheet.notesData == sheet.notesData)
        #expect(restoredLibrarySheet.goalData == sheet.goalData)
        #expect(restoredLibrarySheet.isFavorite == sheet.isFavorite)
        #expect(restoredLibrarySheet.isMaterial == sheet.isMaterial)
        #expect(restoredLibrarySheet.characterCount == sheet.characterCount)
        #expect(restoredLibrarySheet.characterNoSpaceCount == sheet.characterNoSpaceCount)
        #expect(restoredLibrarySheet.wordCount == sheet.wordCount)
        #expect(restoredLibrarySheet.sentenceCount == sheet.sentenceCount)
        #expect(restoredLibrarySheet.paragraphCount == sheet.paragraphCount)
        #expect(restoredLibrarySheet.lineCount == sheet.lineCount)
        #expect(restoredLibrarySheet.trashedAt == sheet.trashedAt)
        #expect(restoredLibrarySheet.createdAt == sheet.createdAt)
        #expect(restoredLibrarySheet.updatedAt == sheet.updatedAt)
        #expect(restoredLibrarySheet.glueID == sheet.glueID)
        #expect(restoredLibrarySheet.graphTintRaw == sheet.graphTintRaw)
        #expect(restoredLibrarySheet.linkAliasesData == sheet.linkAliasesData)
        #expect(restoredLibrarySheet.writingFormRaw == sheet.writingFormRaw)
        let restoredLibraryAttachment = try #require(destination.mainContext.fetch(FetchDescriptor<LibraryAttachment>()).first)
        #expect(restoredLibraryAttachment.id == attachment.id)
        #expect(restoredLibraryAttachment.kindRaw == attachment.kindRaw)
        #expect(restoredLibraryAttachment.fileName == attachment.fileName)
        #expect(restoredLibraryAttachment.typeIdentifier == attachment.typeIdentifier)
        #expect(restoredLibraryAttachment.data == attachment.data)
        #expect(restoredLibraryAttachment.caption == attachment.caption)
        #expect(restoredLibraryAttachment.createdAt == attachment.createdAt)

    }

    @Test func schemaChangesRequireUpdatingTheBackupFormat() {
        let covered: [String: Set<String>] = [
            "StoryProject": ["id", "title", "genreRawValue", "projectFormatRawValue", "screenplayText", "createdAt", "updatedAt", "targetPages", "activeEpisodeID", "episodeSourcesData", "episodes"],
            "StoryEpisode": ["id", "ordinal", "title", "logline", "bodyText", "sourceFileName", "sourceFormatRaw", "importLossData", "targetPages", "activeRevisionID", "adoptedScenesData", "createdAt", "updatedAt", "project"],
            "ScreenplayWorkspaceState": ["id", "projectID", "activeSceneIndex", "metadataData", "sceneRecordsData", "revisionsData", "activeSceneID", "generationStatus", "generationCompletedScenes", "generationTotalScenes", "generationCurrentScene", "generationMessage", "generationStartedAt", "generationFinishedAt", "documentOptionsData", "productionOptionsData", "writingToolsData", "elementStylesData", "documentElementAssignmentsData", "elementStyleDefaultsVersion", "paragraphElementAssignmentsVersion", "reviewRoundsData", "memoryLedgerData", "flowSuggestionAcceptedCount", "flowSuggestionRejectedCount", "createdAt", "updatedAt"],
            "LibraryGroup": ["id", "title", "kindRaw", "ordinal", "tintRaw", "symbolName", "isMaterial", "goalData", "sortRaw", "screenplayProjectID", "deadline", "trashedAt", "createdAt", "updatedAt", "parent", "filterData", "children", "sheets"],
            "LibrarySheet": ["id", "text", "ordinal", "keywordsData", "notesData", "goalData", "isFavorite", "isMaterial", "characterCount", "characterNoSpaceCount", "wordCount", "sentenceCount", "paragraphCount", "lineCount", "trashedAt", "createdAt", "updatedAt", "group", "glueID", "graphTintRaw", "linkAliasesData", "writingFormRaw", "attachments"],
            "LibraryAttachment": ["id", "kindRaw", "fileName", "typeIdentifier", "data", "caption", "createdAt", "sheet"]
        ]
        let schema = Schema(LibraryStore.screenplayTypes + LibraryStore.libraryTypes)
        for entity in schema.entities {
            let name = entity.name.components(separatedBy: ".").last ?? entity.name
            let properties = Set(entity.storedProperties.map(\.name)).subtracting(["lastVersionError"])
            #expect(properties == covered[name], "Update the backup records when changing \(name)")
        }
    }
}
