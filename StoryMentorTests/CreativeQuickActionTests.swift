import Testing
@testable import StoryMentor

@MainActor
struct CreativeQuickActionTests {
    @Test func changingPresetPreservesAuthorRequirementsAndDoesNotSubmit() {
        let desk = AuthoringDesk()
        desk.composerScope = .selection
        desk.composerText = "结尾仍然让她离开。"
        desk.composerPreservations = "钥匙留给我。"
        desk.isComposing = true

        desk.useQuickAction(.compress)
        desk.useQuickAction(.subtext)

        #expect(desk.composerText.hasPrefix(CreativeQuickAction.subtext.instruction))
        #expect(!desk.composerText.contains(CreativeQuickAction.compress.instruction))
        #expect(desk.composerText.hasSuffix("结尾仍然让她离开。"))
        #expect(desk.composerPreservations == "钥匙留给我。")
        #expect(desk.composerScope == .selection)
        #expect(desk.isComposing)
        #expect(!desk.awaitsStroke)
        #expect(!desk.isPreviewing)
    }

    @Test func authorEditsAreNotDiscardedWhenAnotherPresetIsChosen() {
        let desk = AuthoringDesk()
        desk.composerScope = .scene
        desk.useQuickAction(.subtext)
        desk.composerText = "让这两句对白更冷淡，但不改变她离开的决定。"
        let authored = desk.composerText

        desk.useQuickAction(.reaction)

        #expect(desk.composerText.hasSuffix(authored))
        let once = desk.composerText
        desk.useQuickAction(.reaction)
        #expect(desk.composerText == once)
        desk.composerText = ""
        desk.useQuickAction(.reaction)
        #expect(desk.composerText == CreativeQuickAction.reaction.instruction)
    }

    @Test func switchingToNewWritingRemovesOnlyUntouchedRewritePreset() {
        let desk = AuthoringDesk()
        desk.composerScope = .selection
        desk.composerText = "让她把钥匙留下。"
        desk.useQuickAction(.compress)

        desk.composerScope = .insertion

        #expect(desk.composerText == "让她把钥匙留下。")
        #expect(!CreativeQuickAction.available(in: .insertion).contains(.compress))
        #expect(!CreativeQuickAction.available(in: .continuation).contains(.compress))
        #expect(!CreativeQuickAction.available(in: .beginning).contains(.compress))
        desk.useQuickAction(.compress)
        #expect(desk.composerText == "让她把钥匙留下。")
    }

    @Test func switchingScopePreservesAnEditedPresetAndClearAllowsReuse() {
        let desk = AuthoringDesk()
        desk.composerScope = .scene
        desk.useQuickAction(.compress)
        desk.composerText = "压缩说明，但保留门外的脚步声。"
        desk.composerScope = .continuation
        #expect(desk.composerText == "压缩说明，但保留门外的脚步声。")

        desk.useQuickAction(.reaction)
        desk.clearComposer()
        desk.useQuickAction(.reaction)
        #expect(desk.composerText == CreativeQuickAction.reaction.instruction)
        #expect(desk.composerScope == .continuation)
    }
}
