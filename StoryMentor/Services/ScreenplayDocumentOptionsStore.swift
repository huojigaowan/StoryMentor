import Foundation

extension ScreenplayStudioSession {
    var documentOptions: ScreenplayDocumentOptions {
        get {
            var value = (try? JSONDecoder().decode(ScreenplayDocumentOptions.self, from: workspace.documentOptionsData)) ?? ScreenplayDocumentOptions()
            // Imported/history metadata may predate project formats. The live
            // document still obeys the project's episode-sheet contract.
            value.projectFormat = project.projectFormat
            if project.projectFormat == .shortDrama {
                value.targetScriptLength = 1
                value.automaticMores = false
                value.automaticContinueds = false
                value.automaticCharacterContinueds = false
            }
            return value
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            workspace.documentOptionsData = data
            save()
        }
    }

    var productionOptions: ScreenplayProductionOptions {
        get {
            guard !workspace.productionOptionsData.isEmpty,
                  let value = try? JSONDecoder().decode(
                    ScreenplayProductionOptions.self,
                    from: workspace.productionOptionsData
                  )
            else { return .standard }
            return value
        }
        set {
            guard let data = try? JSONEncoder().encode(newValue) else { return }
            workspace.productionOptionsData = data
            workspace.updatedAt = .now
        }
    }
}
