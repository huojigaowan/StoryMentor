import Foundation

nonisolated struct ScreenplayPlanningDirectorySection: Identifiable, Equatable {
    var group: StoryMaterialGroup
    var beats: [ScreenplayBeat]
    var id: StoryMaterialGroup { group }
}

nonisolated enum ScreenplayPlanningDirectoryPolicy {
    /// The five 资料 groups. Inside a group the established influence order
    /// still applies, and the persisted board is never rewritten. Untyped cards
    /// are beat-board ideas and are shown there, not here.
    static func sections(beats: [ScreenplayBeat], document: StoryWorkshop?, search: String) -> [ScreenplayPlanningDirectorySection] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        let ordered = WorkshopInfluencePolicy.orderedBeats(beats.filter { $0.templateArea != nil }, document: document)
        var grouped: [StoryMaterialGroup: [ScreenplayBeat]] = [:]
        for beat in ordered {
            guard query.isEmpty || beat.title.localizedStandardContains(query)
                || beat.body.localizedStandardContains(query)
                || (beat.templateArea?.title.localizedStandardContains(query) ?? false) else { continue }
            grouped[group(of: beat), default: []].append(beat)
        }
        return StoryMaterialGroup.allCases.compactMap { group in
            guard let matches = grouped[group], !matches.isEmpty else { return nil }
            return ScreenplayPlanningDirectorySection(group: group, beats: matches)
        }
    }

    /// A free entry without a type is plot material until the author says otherwise.
    static func group(of beat: ScreenplayBeat) -> StoryMaterialGroup {
        beat.templateArea?.materialGroup ?? .plot
    }

    /// A bounded verbatim preview, never a generated summary or a replacement for the saved text.
    static func preview(_ body: String, limit: Int = 100) -> String {
        guard limit > 0 else { return "" }
        var result = ""
        var count = 0
        var pendingSpace = false
        for character in body {
            if character.isWhitespace {
                pendingSpace = !result.isEmpty
                continue
            }
            if pendingSpace, count < limit {
                result.append(" ")
                count += 1
            }
            pendingSpace = false
            guard count < limit else { break }
            result.append(character)
            count += 1
            if count == limit { break }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }
}
