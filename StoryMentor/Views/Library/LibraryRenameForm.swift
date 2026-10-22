import SwiftUI

/// Renaming has its own small form; it never changes a project's other settings.
struct LibraryRenameForm: View {
    @Environment(\.dismiss) private var dismiss
    let group: LibraryGroup
    let onRename: (String) -> Bool
    @State private var title = ""
    @FocusState private var titleFocused: Bool

    private var heading: String {
        if group.kind.isProject { return "重命名项目" }
        return group.kind == .filter ? "重命名过滤器" : "重命名文件夹"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(heading)
                .interfaceFont(.headline)
            TextField("名称", text: $title)
                .textFieldStyle(.roundedBorder)
                .focused($titleFocused)
                .accessibilityIdentifier("library.rename.title")
            HStack {
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成") {
                    if onRename(title) { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(22)
        .frame(width: 360)
        .onAppear {
            title = group.title
            titleFocused = true
        }
    }
}
