import Foundation

/// User-visible product name. Bundle ID and Swift module stay `StoryMentor`.
nonisolated enum ProductIdentity {
    static let displayName = "剧本工作室"
    static let englishName = "ScriptCore"
    static let windowTitle = "剧本工作室"
    static let brandedTitle = "剧本工作室"
    static let exportHeader = "剧本工作室"
    /// Existing projects live in this folder. Renaming it would hide them.
    static let applicationSupportFolder = "剧核"
    static let legacyApplicationSupportFolder = "编剧台"
}
