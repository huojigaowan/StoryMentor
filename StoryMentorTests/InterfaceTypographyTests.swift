import AppKit
import SwiftUI
import Testing
@testable import StoryMentor

@MainActor
@Suite(.serialized)
struct InterfaceTypographyTests {
    @Test func preferenceStorageDoesNotChangeDocumentTypography() throws {
        let name = "InterfaceTypographyTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        defaults.set("Songti SC", forKey: EditorPreferences.fontNameKey)
        defaults.set(19.0, forKey: EditorPreferences.fontSizeKey)
        let styles = ScreenplayElementStyleDefinition.defaultStyles
        defaults.set("PingFang SC", forKey: InterfaceTypography.familyKey)
        defaults.set(1.5, forKey: InterfaceTypography.scaleKey)
        defaults.set(true, forKey: InterfaceTypography.boldKey)
        let loaded = InterfaceTypography.read(from: defaults)
        #expect(loaded.family == "PingFang SC")
        #expect(loaded.nativeFont(size: 12).pointSize == 18)
        #expect(loaded.boldText)
        #expect(defaults.string(forKey: EditorPreferences.fontNameKey) == "Songti SC")
        #expect(defaults.double(forKey: EditorPreferences.fontSizeKey) == 19)
        #expect(ScreenplayElementStyleDefinition.defaultStyles == styles)
    }

    @Test func invalidScaleAndUnavailableFamilyHaveReadableFallbacks() {
        #expect(InterfaceTypography(scale: .nan).effectiveScale == 1)
        #expect(InterfaceTypography(scale: .infinity).effectiveScale == 1)
        #expect(InterfaceTypography(scale: 0).effectiveScale == 0.9)
        #expect(InterfaceTypography(scale: 8).effectiveScale == 1.5)
        let font = InterfaceTypography(family: "Missing-Family-\(UUID())", scale: 1.5).nativeFont(size: 12)
        #expect(font.pointSize == 18)
        #expect(font.familyName == NSFont.systemFont(ofSize: 18).familyName)
    }

    @Test func selectedFamilyAndWeightAreResolvedAtTheRequestedSize() throws {
        let regular = InterfaceTypography(family: "Songti SC", scale: 1.25).nativeFont(size: 12)
        let bold = InterfaceTypography(family: "Songti SC", scale: 1.25, boldText: true).nativeFont(size: 12)
        #expect(regular.familyName == "Songti SC")
        #expect(bold.familyName == regular.familyName)
        #expect(regular.pointSize == 15)
        #expect(NSFontManager.shared.weight(of: bold) >= NSFontManager.shared.weight(of: regular))
    }
}
