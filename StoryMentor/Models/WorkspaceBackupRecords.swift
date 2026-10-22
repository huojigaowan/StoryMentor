import Foundation
import SwiftData

// Lossless storage records: opaque payloads remain bytes, including older versions.
// Relationships are restored by stable IDs; attachment bytes are separate files.

nonisolated struct BackupStoryProject: Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let genreRawValue: String
    let projectFormatRawValue: String
    let screenplayText: String
    let createdAt: Date
    let updatedAt: Date
    let targetPages: Double
    let activeEpisodeID: UUID?
    let episodeSourcesData: Data

    @MainActor init(_ value: StoryProject) {
        id = value.id
        title = value.title
        genreRawValue = value.genreRawValue
        projectFormatRawValue = value.projectFormatRawValue
        screenplayText = value.screenplayText
        createdAt = value.createdAt
        updatedAt = value.updatedAt
        targetPages = value.targetPages
        activeEpisodeID = value.activeEpisodeID
        episodeSourcesData = value.episodeSourcesData
    }

    @MainActor func make() -> StoryProject {
        let value = StoryProject(id: id, title: title, createdAt: createdAt, updatedAt: updatedAt)
        value.id = id
        value.title = title
        value.genreRawValue = genreRawValue
        value.projectFormatRawValue = projectFormatRawValue
        value.screenplayText = screenplayText
        value.createdAt = createdAt
        value.updatedAt = updatedAt
        value.targetPages = targetPages
        value.activeEpisodeID = activeEpisodeID
        value.episodeSourcesData = episodeSourcesData
        return value
    }
}

nonisolated struct BackupStoryEpisode: Codable, Equatable, Sendable {
    let id: UUID
    let ordinal: Int
    let title: String
    let logline: String
    let bodyText: String
    let sourceFileName: String
    let sourceFormatRaw: String
    let importLossData: Data
    let targetPages: Double
    let activeRevisionID: UUID?
    let adoptedScenesData: Data
    let createdAt: Date
    let updatedAt: Date
    let projectRecordID: UUID?

    @MainActor init(_ value: StoryEpisode) {
        id = value.id
        ordinal = value.ordinal
        title = value.title
        logline = value.logline
        bodyText = value.bodyText
        sourceFileName = value.sourceFileName
        sourceFormatRaw = value.sourceFormatRaw
        importLossData = value.importLossData
        targetPages = value.targetPages
        activeRevisionID = value.activeRevisionID
        adoptedScenesData = value.adoptedScenesData
        createdAt = value.createdAt
        updatedAt = value.updatedAt
        projectRecordID = value.project?.id
    }

    @MainActor func make() -> StoryEpisode {
        let value = StoryEpisode(id: id, ordinal: ordinal, title: title, bodyText: bodyText, targetPages: targetPages, createdAt: createdAt, updatedAt: updatedAt)
        value.id = id
        value.ordinal = ordinal
        value.title = title
        value.logline = logline
        value.bodyText = bodyText
        value.sourceFileName = sourceFileName
        value.sourceFormatRaw = sourceFormatRaw
        value.importLossData = importLossData
        value.targetPages = targetPages
        value.activeRevisionID = activeRevisionID
        value.adoptedScenesData = adoptedScenesData
        value.createdAt = createdAt
        value.updatedAt = updatedAt
        return value
    }
}

nonisolated struct BackupScreenplayWorkspaceState: Codable, Equatable, Sendable {
    let id: UUID
    let projectID: UUID
    let activeSceneIndex: Int
    let metadataData: Data
    let sceneRecordsData: Data
    let revisionsData: Data
    let activeSceneID: UUID?
    let generationStatus: String
    let generationCompletedScenes: Int
    let generationTotalScenes: Int
    let generationCurrentScene: Int
    let generationMessage: String
    let generationStartedAt: Date?
    let generationFinishedAt: Date?
    let documentOptionsData: Data
    let productionOptionsData: Data
    let writingToolsData: Data
    let elementStylesData: Data
    let documentElementAssignmentsData: Data
    let elementStyleDefaultsVersion: Int
    let paragraphElementAssignmentsVersion: Int
    let reviewRoundsData: Data
    let memoryLedgerData: Data
    let flowSuggestionAcceptedCount: Int
    let flowSuggestionRejectedCount: Int
    let createdAt: Date
    let updatedAt: Date

    @MainActor init(_ value: ScreenplayWorkspaceState) {
        id = value.id
        projectID = value.projectID
        activeSceneIndex = value.activeSceneIndex
        metadataData = value.metadataData
        sceneRecordsData = value.sceneRecordsData
        revisionsData = value.revisionsData
        activeSceneID = value.activeSceneID
        generationStatus = value.generationStatus
        generationCompletedScenes = value.generationCompletedScenes
        generationTotalScenes = value.generationTotalScenes
        generationCurrentScene = value.generationCurrentScene
        generationMessage = value.generationMessage
        generationStartedAt = value.generationStartedAt
        generationFinishedAt = value.generationFinishedAt
        documentOptionsData = value.documentOptionsData
        productionOptionsData = value.productionOptionsData
        writingToolsData = value.writingToolsData
        elementStylesData = value.elementStylesData
        documentElementAssignmentsData = value.documentElementAssignmentsData
        elementStyleDefaultsVersion = value.elementStyleDefaultsVersion
        paragraphElementAssignmentsVersion = value.paragraphElementAssignmentsVersion
        reviewRoundsData = value.reviewRoundsData
        memoryLedgerData = value.memoryLedgerData
        flowSuggestionAcceptedCount = value.flowSuggestionAcceptedCount
        flowSuggestionRejectedCount = value.flowSuggestionRejectedCount
        createdAt = value.createdAt
        updatedAt = value.updatedAt
    }

    @MainActor func make() -> ScreenplayWorkspaceState {
        let value = ScreenplayWorkspaceState(id: id, projectID: projectID, activeSceneIndex: activeSceneIndex, createdAt: createdAt, updatedAt: updatedAt)
        value.id = id
        value.projectID = projectID
        value.activeSceneIndex = activeSceneIndex
        value.metadataData = metadataData
        value.sceneRecordsData = sceneRecordsData
        value.revisionsData = revisionsData
        value.activeSceneID = activeSceneID
        value.generationStatus = generationStatus
        value.generationCompletedScenes = generationCompletedScenes
        value.generationTotalScenes = generationTotalScenes
        value.generationCurrentScene = generationCurrentScene
        value.generationMessage = generationMessage
        value.generationStartedAt = generationStartedAt
        value.generationFinishedAt = generationFinishedAt
        value.documentOptionsData = documentOptionsData
        value.productionOptionsData = productionOptionsData
        value.writingToolsData = writingToolsData
        value.elementStylesData = elementStylesData
        value.documentElementAssignmentsData = documentElementAssignmentsData
        value.elementStyleDefaultsVersion = elementStyleDefaultsVersion
        value.paragraphElementAssignmentsVersion = paragraphElementAssignmentsVersion
        value.reviewRoundsData = reviewRoundsData
        value.memoryLedgerData = memoryLedgerData
        value.flowSuggestionAcceptedCount = flowSuggestionAcceptedCount
        value.flowSuggestionRejectedCount = flowSuggestionRejectedCount
        value.createdAt = createdAt
        value.updatedAt = updatedAt
        return value
    }
}

nonisolated struct BackupLibraryGroup: Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let kindRaw: String
    let ordinal: Int
    let tintRaw: String
    let symbolName: String
    let isMaterial: Bool
    let goalData: Data
    let sortRaw: String
    let screenplayProjectID: UUID?
    let deadline: Date?
    let trashedAt: Date?
    let createdAt: Date
    let updatedAt: Date
    let parentRecordID: UUID?
    let filterData: Data?

    @MainActor init(_ value: LibraryGroup) {
        id = value.id
        title = value.title
        kindRaw = value.kindRaw
        ordinal = value.ordinal
        tintRaw = value.tintRaw
        symbolName = value.symbolName
        isMaterial = value.isMaterial
        goalData = value.goalData
        sortRaw = value.sortRaw
        screenplayProjectID = value.screenplayProjectID
        deadline = value.deadline
        trashedAt = value.trashedAt
        createdAt = value.createdAt
        updatedAt = value.updatedAt
        parentRecordID = value.parent?.id
        filterData = value.filterData
    }

    @MainActor func make() -> LibraryGroup {
        let value = LibraryGroup(id: id, title: title, kind: .group, createdAt: createdAt)
        value.id = id
        value.title = title
        value.kindRaw = kindRaw
        value.ordinal = ordinal
        value.tintRaw = tintRaw
        value.symbolName = symbolName
        value.isMaterial = isMaterial
        value.goalData = goalData
        value.sortRaw = sortRaw
        value.screenplayProjectID = screenplayProjectID
        value.deadline = deadline
        value.trashedAt = trashedAt
        value.createdAt = createdAt
        value.updatedAt = updatedAt
        value.filterData = filterData
        return value
    }
}

nonisolated struct BackupLibrarySheet: Codable, Equatable, Sendable {
    let id: UUID
    let text: String
    let ordinal: Int
    let keywordsData: Data
    let notesData: Data
    let goalData: Data
    let isFavorite: Bool
    let isMaterial: Bool
    let characterCount: Int
    let characterNoSpaceCount: Int
    let wordCount: Int
    let sentenceCount: Int
    let paragraphCount: Int
    let lineCount: Int
    let trashedAt: Date?
    let createdAt: Date
    let updatedAt: Date
    let groupRecordID: UUID?
    let glueID: UUID?
    let graphTintRaw: String?
    let linkAliasesData: Data?
    let writingFormRaw: String?

    @MainActor init(_ value: LibrarySheet) {
        id = value.id
        text = value.text
        ordinal = value.ordinal
        keywordsData = value.keywordsData
        notesData = value.notesData
        goalData = value.goalData
        isFavorite = value.isFavorite
        isMaterial = value.isMaterial
        characterCount = value.characterCount
        characterNoSpaceCount = value.characterNoSpaceCount
        wordCount = value.wordCount
        sentenceCount = value.sentenceCount
        paragraphCount = value.paragraphCount
        lineCount = value.lineCount
        trashedAt = value.trashedAt
        createdAt = value.createdAt
        updatedAt = value.updatedAt
        groupRecordID = value.group?.id
        glueID = value.glueID
        graphTintRaw = value.graphTintRaw
        linkAliasesData = value.linkAliasesData
        writingFormRaw = value.writingFormRaw
    }

    @MainActor func make() -> LibrarySheet {
        let value = LibrarySheet(id: id, text: text, createdAt: createdAt)
        value.id = id
        value.text = text
        value.ordinal = ordinal
        value.keywordsData = keywordsData
        value.notesData = notesData
        value.goalData = goalData
        value.isFavorite = isFavorite
        value.isMaterial = isMaterial
        value.characterCount = characterCount
        value.characterNoSpaceCount = characterNoSpaceCount
        value.wordCount = wordCount
        value.sentenceCount = sentenceCount
        value.paragraphCount = paragraphCount
        value.lineCount = lineCount
        value.trashedAt = trashedAt
        value.createdAt = createdAt
        value.updatedAt = updatedAt
        value.glueID = glueID
        value.graphTintRaw = graphTintRaw
        value.linkAliasesData = linkAliasesData
        value.writingFormRaw = writingFormRaw
        return value
    }
}

nonisolated struct BackupLibraryAttachment: Codable, Equatable, Sendable {
    let id: UUID
    let kindRaw: String
    let fileName: String
    let typeIdentifier: String
    let caption: String
    let createdAt: Date
    let sheetRecordID: UUID?

    @MainActor init(_ value: LibraryAttachment) {
        id = value.id
        kindRaw = value.kindRaw
        fileName = value.fileName
        typeIdentifier = value.typeIdentifier
        caption = value.caption
        createdAt = value.createdAt
        sheetRecordID = value.sheet?.id
    }

    @MainActor func make(data: Data) -> LibraryAttachment {
        let value = LibraryAttachment(id: id, kind: .file, fileName: fileName, typeIdentifier: typeIdentifier, data: data, caption: caption, createdAt: createdAt)
        value.id = id
        value.kindRaw = kindRaw
        value.fileName = fileName
        value.typeIdentifier = typeIdentifier
        value.caption = caption
        value.createdAt = createdAt
        return value
    }
}
