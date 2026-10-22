import AppKit
import SwiftUI

struct InterfaceTypographySettings: View {
    @AppStorage(InterfaceTypography.familyKey) private var family = ""
    @AppStorage(InterfaceTypography.scaleKey) private var scale = 1.0
    @AppStorage(InterfaceTypography.boldKey) private var boldText = false
    @State private var families = NSFontManager.shared.availableFontFamilies.sorted {
        $0.localizedStandardCompare($1) == .orderedAscending
    }

    private var scaleBinding: Binding<Double> {
        Binding(get: { InterfaceTypography(scale: scale).effectiveScale },
                set: { scale = InterfaceTypography(scale: $0).effectiveScale })
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text("界面字体").interfaceFont(.title2.bold())
                Text("统一调整侧边栏、文稿列表、节拍卡片、资料和其他普通面板中的文字。")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 14) {
                    Picker("字体", selection: $family) {
                        Text("系统字体").tag("")
                        if !family.isEmpty && !families.contains(family) {
                            Text("\(family)（不可用，将使用系统字体）").tag(family)
                        }
                        ForEach(families, id: \.self) { name in
                            Text(name).tag(name)
                        }
                    }
                    .accessibilityIdentifier("interfaceFontFamily")

                    HStack {
                        Text("文字大小")
                        Spacer()
                        Text("\(Int((scaleBinding.wrappedValue * 100).rounded()))%")
                            .monospacedDigit()
                            .accessibilityIdentifier("interfaceTextScaleValue")
                    }
                    Slider(value: scaleBinding, in: InterfaceTypography.scaleRange, step: 0.05)
                        .accessibilityLabel("界面文字大小")
                        .accessibilityIdentifier("interfaceTextScale")
                    Toggle("加粗文字", isOn: $boldText)
                        .accessibilityIdentifier("interfaceBoldText")
                }

                GroupBox("实时预览") {
                    InterfaceTypographySample()
                        .padding(12)
                }

                Text("小说与笔记正文、剧本正文和导出版式继续使用各自的字体设置。系统菜单和系统对话框由 macOS 管理。")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                Button("恢复界面字体默认值") {
                    family = ""
                    scale = 1
                    boldText = false
                }
                .accessibilityIdentifier("resetInterfaceTypography")
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 560, idealWidth: 620, minHeight: 520, idealHeight: 680)
    }
}

/// Includes the same text hierarchy used by lists and beat cards, with long CJK and Latin text.
struct InterfaceTypographySample: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("资料库 · Library", systemImage: "books.vertical")
                .interfaceFont(.body)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("人物与故事线索").interfaceFont(.system(size: 13, weight: .semibold))
                Text("整理人物目标、场景细节与参考资料，保留每一条创作线索。")
                    .interfaceFont(.system(size: 12.5))
                Text("今天 · 3 份资料").interfaceFont(.caption).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("核心冲突").interfaceFont(.system(size: 13, weight: .bold))
                Text("角色必须在守护家园与追寻真相之间做出选择。Story & Character 123")
                    .interfaceFont(.system(size: 12))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

#Preview("界面字体 · 宋体 150%") {
    InterfaceTypographySample()
        .environment(\.interfaceTypography, InterfaceTypography(family: "Songti SC", scale: 1.5, boldText: true))
        .padding(24)
        .frame(width: 560)
}

#Preview("界面字体 · 默认") {
    InterfaceTypographySample()
        .padding(24)
        .frame(width: 560)
}

#Preview("外观设置 · 宋体 150%") {
    if let defaults = UserDefaults(suiteName: "com.liuyicheng.StoryMentor.typography-preview") {
        let _ = defaults.set("Songti SC", forKey: InterfaceTypography.familyKey)
        let _ = defaults.set(1.5, forKey: InterfaceTypography.scaleKey)
        let _ = defaults.set(true, forKey: InterfaceTypography.boldKey)
        InterfaceTypographySettings()
            .interfaceTypographyPreferences()
            .defaultAppStorage(defaults)
            .frame(width: 620, height: 760)
    }
}
