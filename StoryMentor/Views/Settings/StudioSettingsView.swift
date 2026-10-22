import AppKit
import SwiftUI

/// The tabs of 设置, remembered between openings.
enum StudioSettingsTab: String {
    case general, appearance, markup, styles, model, backup, usage

    static let storageKey = "storymentor.settings.tab"
}

/// 设置: 外观, iCloud 备份, 模型连接, AI 用量.
struct StudioSettingsView: View {
    @AppStorage(StudioSettingsTab.storageKey) private var tabRaw = StudioSettingsTab.appearance.rawValue

    var body: some View {
        TabView(selection: Binding(get: { StudioSettingsTab(rawValue: tabRaw) ?? .appearance },
                                   set: { tabRaw = $0.rawValue })) {
            Tab("外观", systemImage: "textformat.size", value: StudioSettingsTab.appearance) {
                InterfaceTypographySettings()
            }
            Tab("iCloud 备份", systemImage: "icloud", value: StudioSettingsTab.backup) {
                ICloudBackupSettings()
            }
            Tab("模型连接", systemImage: "network", value: StudioSettingsTab.model) {
                AISettingsView()
            }
            Tab("AI 用量", systemImage: "chart.bar.xaxis", value: StudioSettingsTab.usage) {
                AIUsageSettings()
            }
        }
    }
}

/// Opens the system font panel and sends what the author picks back.
@MainActor
final class LibraryFontPanel: NSObject {
    static let shared = LibraryFontPanel()

    private var current = NSFont.systemFont(ofSize: 15)
    private var onPick: ((NSFont) -> Void)?

    func open(current font: NSFont, onPick: @escaping (NSFont) -> Void) {
        current = font
        self.onPick = onPick
        let manager = NSFontManager.shared
        manager.target = self
        manager.action = #selector(changeFont(_:))
        manager.setSelectedFont(font, isMultiple: false)
        manager.orderFrontFontPanel(self)
    }

    @objc func changeFont(_ sender: Any?) {
        guard let manager = sender as? NSFontManager else { return }
        current = manager.convert(current)
        onPick?(current)
    }

    /// The panel goes back to serving the first responder.
    func close() {
        let manager = NSFontManager.shared
        if manager.target === self { manager.target = nil }
        onPick = nil
    }
}
