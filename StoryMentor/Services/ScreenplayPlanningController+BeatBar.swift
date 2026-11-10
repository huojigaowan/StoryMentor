import Foundation

/// The beat bar over the 正文 page: the episode's outline cards, by page.
extension ScreenplayPlanningController {
    var deskEpisode: Int { session.project.currentEpisode?.ordinal ?? 1 }

    /// The beat bar: the cards of the episode's first outline row with cards,
    /// in page order.
    func deskBeats() -> (lane: String, beats: [(id: UUID, title: String, start: Double, end: Double)])? {
        let episode = deskEpisode
        let byID = Dictionary(plan.beats.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for lane in plan.lanes {
            let beats = plan.slots(episode: episode, lane: lane.id).compactMap { slot -> (id: UUID, title: String, start: Double, end: Double)? in
                guard let beat = byID[slot.beatID] else { return nil }
                let title = beat.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let fallback = beat.body.split(separator: "\n").first.map(String.init) ?? ""
                return (slot.beatID, title.isEmpty ? fallback : title, slot.start, slot.end)
            }
            if !beats.isEmpty { return (lane.title, beats) }
        }
        return nil
    }

    /// The caret to the top of the page a beat starts on.
    func showPage(_ page: Double) {
        let slices = session.editor.pageSlices
        guard !slices.isEmpty else { return }
        let index = min(max(0, Int(page.rounded(.down)) - 1), slices.count - 1)
        session.editor.selectRange(NSRange(location: slices[index].range.location, length: 0))
        session.editor.focusEditor()
    }
}
