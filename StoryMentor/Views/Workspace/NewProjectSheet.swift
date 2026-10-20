import SwiftUI

/// A new story starts from a working title only. Form, genre, length and
/// episode plans are chosen later, if ever; nothing here presets them.
struct NewProjectRequest: Sendable {
    var title: String
}

struct NewProjectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var title: String
    let defaultTitle: String
    let onCreate: (NewProjectRequest) -> Bool

    init(defaultTitle: String, onCreate: @escaping (NewProjectRequest) -> Bool) {
        self.defaultTitle = defaultTitle
        _title = State(initialValue: defaultTitle)
        self.onCreate = onCreate
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            Text("开始一个故事").font(.title2.weight(.semibold))
            TextField("先起一个工作名称", text: $title).textFieldStyle(.roundedBorder)
                .accessibilityLabel("故事名称")
            Text("从任意一个想法开始。直接落笔，或在正文里请 AI 试一笔。形式、篇幅、集数和故事资料都可以边写边定。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GlassEffectContainer(spacing: 12) {
                HStack(spacing: 12) {
                    Spacer()
                    Button("取消", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                        .buttonStyle(.glass)
                    Button("开始写作") {
                        let request = NewProjectRequest(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
                        if onCreate(request) { dismiss() }
                    }.keyboardShortcut(.defaultAction)
                        .buttonStyle(.glassProminent)
                        .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }.padding(28).frame(width: 460)
    }
}
