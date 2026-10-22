import Foundation

/// The 一句话: the one sentence the author writes for what the drama is —
/// its theme, its story in a line, its premise. The board is built around
/// it. Only the author writes it; 看一眼 reads it, every request carries it
/// after the 作品框架, and earlier wordings are kept so one can come back.
extension ScreenplayPlanningController {
    var premiseID: UUID? { plan.premise?.id }

    /// Writes the sentence from 进度, as one undo step; the wording it
    /// replaces is kept.
    @discardableResult func writePremise(_ text: String) -> Bool {
        let words = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, flushTextEdits() else { return false }
        change { plan in
            plan.ensurePremise()
            guard let index = plan.beats.firstIndex(where: \.isPremise) else { return }
            plan.keepPremiseVersion(plan.beats[index].body)
            plan.beats[index].body = words
        }
        guard plan.premiseText == words else { return false }
        revealPremise()
        return true
    }

    /// An earlier wording becomes the sentence again, as one undo step.
    func restorePremise(_ version: String) {
        change { $0.restorePremise(version) }
    }

    /// Picks the 一句话 on the board and brings it into view.
    func revealPremise() {
        guard let id = premiseID else { return }
        select(id)
        selectionOnTimeline = false
        revealBeatID = id
    }

    /// 看这句话: 看一眼 at the 一句话 itself.
    func lookAtPremise(from seat: GlanceSeat? = nil, settings: AISettingsStore) {
        guard let id = premiseID else { return }
        glance(.card(id), from: seat, settings: settings)
    }

    /// The axis 换个分法 takes for 按那句话分.
    static let premiseAxis = "每张卡和「一句话」的关系"

    /// 按那句话分: the cards divided by how each bears on the sentence.
    func regroupByPremise(settings: AISettingsStore) {
        regroup(axis: Self.premiseAxis, settings: settings)
    }
}
