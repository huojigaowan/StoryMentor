import SwiftUI

struct ICloudBackupSettings: View {
    @Environment(ICloudBackupController.self) private var backup
    @State private var restoreTarget: ICloudBackupItem?

    var body: some View {
        @Bindable var backup = backup
        VStack(alignment: .leading, spacing: 14) {
            Text("iCloud 备份").interfaceFont(.title2.weight(.semibold))
            Text("本机编辑，独立备份到 iCloud Drive。每份备份包含所有剧本、资料与关联、文库、附件、候选及历史；保留全部备份，不自动覆盖旧版本。")
                .interfaceFont(.callout).foregroundStyle(.secondary)
            if let problem = LibraryStore.screenplayOpenProblem ?? LibraryStore.openProblem {
                Text(problem).foregroundStyle(.red).textSelection(.enabled)
                Text("当前仅可恢复备份；本机原文件不会被覆盖。").interfaceFont(.caption)
            }
            GroupBox("备份位置") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(backup.folderLabel).lineLimit(2)
                        Spacer()
                        Button("选择 iCloud 文件夹…") { backup.selectFolder() }
                            .disabled(backup.isBusy)
                    }
                    Toggle("自动备份（每 30 分钟检查，有变化时生成）", isOn: $backup.automatic)
                        .disabled(!backup.isConfigured || !backup.canBackUp)
                    HStack {
                        Button("立即备份") { Task { await backup.backUp() } }
                            .disabled(!backup.isConfigured || !backup.canBackUp || backup.isBusy)
                        Button("在 Finder 中显示") { backup.revealFolder() }.disabled(!backup.isConfigured)
                        Spacer()
                        Button("刷新状态") { Task { await backup.refresh() } }
                            .disabled(!backup.isConfigured || backup.isBusy)
                    }
                    if let date = backup.lastBackup {
                        Text("最近生成：\(date.formatted(date: .abbreviated, time: .shortened))")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                }.padding(6)
            }
            if backup.isBusy {
                HStack { ProgressView().controlSize(.small); Text(backup.status).interfaceFont(.callout) }
            } else if !backup.status.isEmpty {
                Text(backup.status).interfaceFont(.callout).textSelection(.enabled)
            }
            if !backup.errorMessage.isEmpty {
                Text(backup.errorMessage).foregroundStyle(.red).interfaceFont(.callout).textSelection(.enabled)
            }
            Text("可恢复的备份").interfaceFont(.headline)
            List(backup.backups) { item in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        if let manifest = item.manifest {
                            Text(manifest.createdAt.formatted(date: .abbreviated, time: .shortened))
                            Text("\(manifest.projectCount) 个剧本项目 · \(manifest.sheetCount) 篇文库文稿 · \(manifest.attachmentCount) 个附件")
                                .interfaceFont(.caption).foregroundStyle(.secondary)
                        } else {
                            Text(item.url.lastPathComponent).lineLimit(2)
                            Text("清单尚未下载或无法读取，恢复时会重新校验")
                                .interfaceFont(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button("恢复副本…") { restoreTarget = item }.disabled(backup.isBusy)
                }
            }
            .frame(minHeight: 100, maxHeight: .infinity)
            .overlay {
                if backup.backups.isEmpty { Text("选择备份文件夹后，备份会列在这里。").foregroundStyle(.secondary) }
            }
            HStack {
                Menu("本机数据副本") {
                    Button("原始数据" + (backup.currentGeneration == "original" ? "（当前）" : "")) {
                        backup.switchOnNextLaunch(to: "original")
                    }
                    ForEach(backup.restoredCopies) { copy in
                        Button("恢复于 " + copy.createdAt.formatted(date: .abbreviated, time: .shortened)
                               + (backup.currentGeneration == copy.id ? "（当前）" : "")) {
                            backup.switchOnNextLaunch(to: copy.id)
                        }
                    }
                    if backup.pendingGeneration != nil {
                        Divider()
                        Button("取消下次启动切换") { backup.switchOnNextLaunch(to: backup.currentGeneration) }
                    }
                }.disabled(backup.isBusy)
                Spacer()
                Text("设置与登录凭据不会全部迁移；API 密钥不进入备份。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
            }
            if backup.pendingGeneration != nil {
                Text("数据副本已准备好。请正常退出并重新打开软件以完成切换。")
                    .interfaceFont(.callout).foregroundStyle(.tint)
            }
        }
        .interfaceFont(.body)
        .padding(22)
        .frame(width: 650, height: 650)
        .task { await backup.refresh() }
        .confirmationDialog("恢复为独立的本机数据副本？", isPresented: Binding(
            get: { restoreTarget != nil }, set: { if !$0 { restoreTarget = nil } }),
            titleVisibility: .visible, presenting: restoreTarget) { item in
                Button("校验并恢复副本") {
                    restoreTarget = nil
                    Task { await backup.restore(item) }
                }
                Button("取消", role: .cancel) { restoreTarget = nil }
            } message: { _ in
                Text("校验通过后，软件将在下次启动使用恢复副本。当前数据完整保留，可在“本机数据副本”中切回。")
            }
    }
}

#Preview("iCloud 备份") {
    ICloudBackupSettings().environment(ICloudBackupController(defaults: UserDefaults(suiteName: "StoryMentor.backup.preview") ?? .standard))
}
