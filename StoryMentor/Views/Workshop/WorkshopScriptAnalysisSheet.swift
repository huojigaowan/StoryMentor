import SwiftUI
import AppKit

/// Runs the imported-script analysis without changing the imported screenplay.
/// The session owns persistence and the all-or-nothing merge; this view only
/// presents the source state, progress, and the review hand-off.
struct WorkshopScriptAnalysisSheet: View {
    let session: WorkshopSession
    let onFinished: () -> Void

    @Environment(AISettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss
    @State private var preparing = false
    @State private var task: Task<Void, Never>?
    @State private var sourceFileName = ""
    @State private var sourceCharacterCount = 0
    @State private var sourceAvailable = false
    @State private var sourceEpisodeOrdinals: [Int] = []
    @State private var resumableJobAvailable = false
    @State private var requestPresentation: AIRequestTracePresentation?

    private var sourceSummary: String {
        guard sourceAvailable else { return "还没有可分析的导入原文。" }
        let name = sourceFileName.isEmpty ? "导入原文" : sourceFileName
        return "\(name) · \(sourceCharacterCount) 字"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            header
            Divider()
            sourceCard
            if session.analysisSavedCardCount > 0 {
                Text(session.analysisCoverageSummary(episodeOrdinals: sourceEpisodeOrdinals))
                    .font(.callout).foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }
            if session.analyzingScript {
                progressCard
            } else if !session.analysisSummary.isEmpty {
                resultCard
            } else if !session.error.isEmpty {
                errorCard
            } else if session.analysisIncomplete {
                partialCard
            } else {
                explanation
            }
            footer
        }
        .padding(28)
        .frame(width: 560)
        .task { loadSourceInfo() }
        .onDisappear { task?.cancel() }
        .sheet(item: $requestPresentation) { presentation in
            AIRequestTraceSheet(snapshot: presentation.snapshot, diagnostic: presentation.diagnostic)
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 6) {
                Text("分析导入剧本").font(.title2.weight(.semibold))
                Text("AI 读完整份导入稿，把人物、设定和分集整理成资料，再由你逐条修改。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
        }
    }

    private var sourceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("分析来源", systemImage: "doc.text.magnifyingglass")
                .font(.headline)
            Text(sourceSummary)
                .font(.callout)
                .foregroundStyle(sourceAvailable ? .primary : .secondary)
            Text("使用最近导入并保存的完整原稿。分析结果会放进资料页。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("分析全文，整理全部 \(WorkshopArea.allCases.filter { $0 != .manuscript }.count) 类模板").font(.headline)
            Text("在同一次模型请求中提交完整原稿，统一分析全部模板与所有分集，整理成资料条目。")
                .font(.callout).foregroundStyle(.secondary)
            Text("每条资料保留逐字原文来源和待确认标记。")
                .font(.callout).foregroundStyle(.secondary)
            Text("分析或来源校验失败时会停止，不自动重试；已经落盘的卡片会保留。")
                .font(.caption).foregroundStyle(.secondary)
            Text("需要重新提交完整原稿时，请使用下方“新建整稿分析”；它会保留旧任务记录。")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var progressCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProgressView().controlSize(.small)
                Text(session.analysisProgress.isEmpty ? "正在分析导入原文…" : session.analysisProgress)
                    .font(.callout)
                Spacer()
            }
            Text("模型返回期间会持续显示已落盘卡片数量；此期间不能启动另一项工作。")
                .font(.caption).foregroundStyle(.secondary)
            Text("当前已落盘 \(session.analysisSavedCardCount) 张卡片。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.blue.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var resultCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("分析完成", systemImage: "checkmark.circle.fill")
                .foregroundStyle(.green).font(.headline)
            Text(session.analysisSummary).font(.callout)
            Text("已放进资料页 \(session.analysisSavedCardCount) 条")
                .font(.callout.weight(.medium))
            Text("可以在资料页逐条修改，每次留下都会记成一个版本。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.green.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var partialCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("分析尚未完成", systemImage: "pause.circle")
                .foregroundStyle(.orange).font(.headline)
            Text("已落盘 \(session.analysisSavedCardCount) 张卡片；本批仍不能进入分集生成。查询只读取原会话；若原回复已截断，等待不会自动补写缺失卡片。")
                .font(.callout)
            Text(session.analysisProgress).font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var errorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("分析未完成", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange).font(.headline)
            if !session.error.isEmpty { Text(session.error).font(.callout).textSelection(.enabled) }
            Text("已落盘 \(session.analysisSavedCardCount) 张卡片；本批尚未完成，不能进入分集生成。可先读取原会话；若无法恢复完整回复，需新建整稿分析，旧卡片与原回复会归档保留。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(16)
        .background(.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack {
            if session.analyzingScript {
                Button("停止") { session.stop() }
            } else {
                if session.analysisSummary.isEmpty || session.analysisIncomplete {
                    Button {
                        start()
                    } label: {
                        Text(session.analysisIncomplete && resumableJobAvailable ? "继续查询原任务" : "开始分析")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!sourceAvailable || preparing || session.busy)
                }
            }
            Spacer()
            if !session.analyzingScript && sourceAvailable {
                Button("读取已保存分析") { restoreSaved() }
                    .disabled(preparing || session.busy)
                if !session.busy {
                    Button("新建整稿分析") { start(newConversation: true) }
                        .disabled(preparing)
                }
            }
            if session.analyzingScript || session.analysisIncomplete {
                Button("查看节拍板") {
                    onFinished()
                    dismiss()
                }
                .buttonStyle(.bordered)
                .disabled(session.analysisSavedCardCount == 0)
            }
            Button("查看最近请求") { showLatestRequest() }
            if !session.analysisSummary.isEmpty {
                Button("查看节拍板") {
                    onFinished()
                    dismiss()
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private func showLatestRequest() {
        do {
            // A write failure is newer evidence than the last successful
            // record; never present that older record as the latest request.
            if let diagnostic = AIRequestTrace.diagnostic(store: session.store) {
                requestPresentation = AIRequestTracePresentation(snapshot: nil,
                    diagnostic: "最近一次留档写入失败（安全代码：\(diagnostic.code)）。本地请求正文未能保存。")
            } else {
                let snapshot = try AIRequestTrace.latest(store: session.store)
                requestPresentation = AIRequestTracePresentation(snapshot: snapshot, diagnostic: nil)
            }
        } catch {
            requestPresentation = AIRequestTracePresentation(snapshot: nil,
                diagnostic: "最近一次留档无法读取。请求仍可能已发送，请检查项目本地存储权限。")
        }
    }

    private func loadSourceInfo() {
        guard let text = try? session.store.read("research/source.md") else {
            sourceAvailable = false
            return
        }
        sourceAvailable = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        sourceCharacterCount = text.count
        sourceEpisodeOrdinals = ScriptIntake.analyze(fileName: "导入原文", text: text).parts.map(\.ordinal)
        let sourceHash = LockedBundleStore.hash(text)
        resumableJobAvailable = ((try? GeminiImportJobClient.load(session.store))?.sourceHash == sourceHash)
        sourceFileName = (try? session.store.read("research/source-name.txt"))?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    }

    private func start(newConversation: Bool = false) {
        guard sourceAvailable, !session.busy else { return }
        preparing = true
        session.error = ""
        task = Task { @MainActor in
            defer { preparing = false; task = nil }
            do {
                let configuration = try await settings.readyConfiguration(for: .draft)
                try Task.checkCancellation()
                session.analyzeImportedScript(client: DeepSeekClient(configuration: configuration), newConversation: newConversation)
            } catch is CancellationError {
                return
            } catch {
                session.error = error.localizedDescription
            }
        }
    }

    private func restoreSaved() {
        guard sourceAvailable, !preparing, !session.busy else { return }
        preparing = true
        session.error = ""
        task = Task { @MainActor in
            defer { preparing = false; task = nil }
            do {
                let configuration = try await settings.readyConfiguration(for: .draft)
                try Task.checkCancellation()
                session.restoreSavedAnalysis(client: DeepSeekClient(configuration: configuration))
            } catch is CancellationError {
                return
            } catch {
                session.error = error.localizedDescription
            }
        }
    }
}

private struct AIRequestTracePresentation: Identifiable {
    let id = UUID()
    let snapshot: AIRequestTraceSnapshot?
    let diagnostic: String?
}

private struct AIRequestTraceSheet: View {
    let snapshot: AIRequestTraceSnapshot?
    let diagnostic: String?
    @Environment(\.dismiss) private var dismiss
    @State private var showingBody = true

    private struct Payload: Decodable {
        let messages: [Message]
    }

    private struct Message: Decodable {
        let role: String
        let content: String
    }

    private var messages: [Message] {
        guard let snapshot,
              let payload = try? JSONDecoder().decode(Payload.self, from: snapshot.body) else { return [] }
        return payload.messages
    }

    private var taskLabel: String {
        guard let rawValue = snapshot?.metadata.task else { return "未知任务" }
        return StoryAITask(rawValue: rawValue)?.title ?? rawValue
    }

    private var statusLabel: String {
        switch snapshot?.metadata.status {
        case "pending": "进行中"
        case "success": "成功"
        case "failure": "失败"
        default: snapshot?.metadata.status ?? "未知"
        }
    }

    private func roleLabel(_ role: String) -> String {
        switch role {
        case "system": "系统（system）"
        case "user": "任务资料（user）"
        case "assistant": "助手（assistant）"
        default: role
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("最近一次 AI 请求").font(.title2.bold())
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            if let snapshot {
                Text("这是软件提交给连接层的本地记录，不代表 Google 或其他服务已接收。")
                    .font(.callout).foregroundStyle(.secondary)
                Text("任务：\(taskLabel) · 服务：\(snapshot.metadata.provider) · 模型：\(snapshot.metadata.model)")
                    .font(.callout)
                Text("状态：\(statusLabel) · 时间：\(snapshot.metadata.createdAt.formatted()) · 正文 \(snapshot.body.count) 字节")
                    .font(.callout)
                if let error = snapshot.metadata.error { Text(error).foregroundStyle(.red).textSelection(.enabled) }
                DisclosureGroup("按消息角色查看请求", isExpanded: $showingBody) {
                    if messages.isEmpty {
                        Text("请求正文不是可解析的消息 JSON。可复制原始请求查看。")
                            .foregroundStyle(.secondary)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 12) {
                                ForEach(Array(messages.enumerated()), id: \.offset) { index, message in
                                    VStack(alignment: .leading, spacing: 5) {
                                        Text("消息 \(index + 1) · \(roleLabel(message.role))")
                                            .font(.headline)
                                        Text(message.content)
                                            .font(.system(.caption, design: .monospaced))
                                            .textSelection(.enabled)
                                            .frame(maxWidth: .infinity, alignment: .leading)
                                    }
                                    .padding(10)
                                    .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 7))
                                }
                            }
                        }
                        .frame(minHeight: 360)
                    }
                    Button("复制原始请求 JSON") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(String(decoding: snapshot.body, as: UTF8.self), forType: .string)
                    }
                }
                DisclosureGroup("查看原始 JSON") {
                    ScrollView {
                        Text(String(decoding: snapshot.body, as: UTF8.self))
                            .font(.system(.caption2, design: .monospaced)).textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 160)
                    Button("复制请求正文") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(String(decoding: snapshot.body, as: UTF8.self), forType: .string)
                    }
                }
            } else if let diagnostic {
                Text(diagnostic)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            } else {
                Text("此前没有留档的请求。旧请求不会被补记。")
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            Spacer()
        }
        .padding(24).frame(width: 900, height: 680)
    }
}
