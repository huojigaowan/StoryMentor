import AppKit

enum ScreenplayRevisionRendering {
    static func isVisible(_ mark: ProductionRevisionMark, options: ScreenplayProductionOptions) -> Bool {
        switch options.revisionDisplay {
        case .none: false
        case .activeOnly: mark.revisionSetID == options.activeRevisionSetID
        case .all, .collated: true
        case .afterLatestFullDraft:
            (options.revisionSets.firstIndex { $0.id == mark.revisionSetID } ?? -1) >= (options.revisionSets.lastIndex { $0.isFullDraft } ?? 0)
        }
    }
}

extension NSColor {
    convenience init?(studioHex: String) {
        let value = studioHex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard value.count == 6, let rgb = UInt32(value, radix: 16) else { return nil }
        self.init(srgbRed: CGFloat((rgb >> 16) & 255) / 255,
                  green: CGFloat((rgb >> 8) & 255) / 255, blue: CGFloat(rgb & 255) / 255, alpha: 1)
    }
}
