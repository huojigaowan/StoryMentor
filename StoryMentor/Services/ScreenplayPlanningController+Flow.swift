import Foundation

/// 进度's next step, written where it belongs: an episode's line becomes a
/// card on that episode's outline. Nothing here asks a model.
extension ScreenplayPlanningController {
    var frame: WorkFrame { WorkFrameStore.shared.frame(for: session.project.id) }

    /// The screenplay now, as 进度 shows it. `current` is the episode open on the paper.
    func flowSnapshot(place: ScreenplayFlow.Place) -> ScreenplayFlow.Snapshot {
        ScreenplayFlow.snapshot(frame: frame, plan: plan, episodes: flowEpisodes(),
                                current: session.project.currentEpisode?.ordinal ?? 1, place: place)
    }

    func flowEpisodes() -> [ScreenplayFlow.Episode] {
        let unit = frame.unit
        return flowTexts().map { ScreenplayFlow.Episode(ordinal: $0.ordinal, measure: WorkFrame.measure($0.text, in: unit)) }
    }

    /// Every episode's text as it is now, in order: the open one from the paper.
    func flowTexts() -> [(ordinal: Int, text: String)] {
        let project = session.project
        return project.episodes.sorted { $0.ordinal < $1.ordinal }.map { episode in
            (episode.ordinal, episode.id == project.currentDocumentID ? project.screenplayText : episode.bodyText)
        }
    }

    /// The board's cards, older 资料 among them, and an older 主题 table's
    /// 题材与形式, for reading a 作品框架 the author has in fact already
    /// written. A deck's card or a 发现 is not the author's words.
    func frameSuggestion() -> WorkFrame? {
        var notes = plan.beats.filter { !isPractice($0) }.map { (title: $0.title, text: $0.body) }
        if let theme = plan.beats.first(where: { $0.templateArea?.pillar == .theme }) {
            let form = StoryForm.parse(theme.body, as: .theme)
            notes.append((title: "题材与形式", text: form["题材与形式"]))
        }
        return WorkFrame.suggestion(from: notes)
    }

    /// The 一句话, or one line for an episode's outline. Other steps are
    /// written where they are: the frame in 进度, an episode on the paper.
    @discardableResult func answer(_ step: ScreenplayFlow.Step, with text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return false }
        switch step {
        case .premise: return writePremise(words)
        case .outline(let episode): return outlineEpisode(episode, with: words) != nil
        case .frame, .draft, .finished: return false
        }
    }

    /// A card titled 第N集 with the author's line, on that episode's outline.
    @discardableResult func outlineEpisode(_ episode: Int, with text: String) -> UUID? {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, let lane = plan.lanes.first?.id else { return nil }
        var beat = ScreenplayBeat(title: "第\(episode)集", body: words)
        let spot = plan.openSpot(width: beat.width, height: beat.height)
        beat.x = spot.x
        beat.y = spot.y
        let before = plan.beats.count
        change { plan in
            plan.beats.append(beat)
            plan.place(beat.id, episode: episode, lane: lane)
        }
        guard plan.beats.count > before else { return nil }
        revealBeatID = beat.id
        return beat.id
    }

    /// Leaves a planning step for later; it stays in the list, the bar no longer waits for it.
    func skip(_ step: ScreenplayFlow.Step) {
        guard step.canSkip else { return }
        var frame = self.frame
        guard !frame.skipped.contains(step.key) else { return }
        frame.skipped.append(step.key)
        WorkFrameStore.shared.save(frame, for: session.project.id)
    }

    func unskip(_ keys: [String]) {
        var frame = self.frame
        frame.skipped.removeAll { keys.contains($0) }
        WorkFrameStore.shared.save(frame, for: session.project.id)
    }
}
