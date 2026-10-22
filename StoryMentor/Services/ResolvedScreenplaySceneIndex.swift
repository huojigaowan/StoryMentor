import Foundation

/// One boundary policy for navigation, AI scope and story memory. Author-set
/// paragraph types have the same precedence in each reader of the manuscript.
nonisolated enum ResolvedScreenplaySceneIndex {
    static func headings(in text: String, overrides: [FountainSceneHeadingOverride] = []) -> [FountainParagraphSnapshot] {
        let byIndex = Dictionary(overrides.map { ($0.lineIndex, $0) }, uniquingKeysWith: { _, latest in latest })
        return FountainParser.paragraphs(in: text).filter { paragraph in
            guard !paragraph.trimmedText.isEmpty else { return false }
            if let explicit = byIndex[paragraph.index], explicit.textFingerprint == paragraph.trimmedText {
                return explicit.isSceneHeading
            }
            return paragraph.inferredType == .sceneHeading
        }
    }
}
