import Foundation

extension ScreenplayStudioSession {
    /// 一集存下的文档选项。别的集（整剧交付、改名）也按这条规则读。
    static func documentOptions(data: Data, format: StoryProjectFormat) -> ScreenplayDocumentOptions {
        var value = (try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: data)) ?? ScreenplayDocumentOptions()
        // Imported/history metadata may predate project formats. The live
        // document still obeys the project's episode-sheet contract.
        value.projectFormat = format
        if format == .shortDrama {
            value.targetScriptLength = 1
            value.automaticMores = false
            value.automaticContinueds = false
            value.automaticCharacterContinueds = false
        }
        return value
    }

    static func productionOptions(data: Data) -> ScreenplayProductionOptions {
        guard !data.isEmpty,
              let value = try? JSONDecoder().decode(ScreenplayProductionOptions.self, from: data)
        else { return .standard }
        return value
    }

    var documentOptions: ScreenplayDocumentOptions {
        get {
            Self.documentOptions(data: workspace.documentOptionsData, format: project.projectFormat)
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            workspace.documentOptionsData = data
            save()
        }
    }

    var productionOptions: ScreenplayProductionOptions {
        get { Self.productionOptions(data: workspace.productionOptionsData) }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            workspace.productionOptionsData = data
            workspace.updatedAt = .now
        }
    }
}
