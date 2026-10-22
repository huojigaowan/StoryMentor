import SwiftUI

struct ProjectReviewPanel: View {
    @Bindable var session: ProjectReviewSession
    let onPrepare: () -> Void
    let onStart: () -> Void
    let onOpenReference: (String) -> Void
    var onRevise: (ProjectReviewResult) -> Void = { _ in }
    @State private var selected: ProjectReviewResult?
    @State private var readError = ""

    private var requirementsChanged: Bool {
        guard let job = session.job else { return false }
        return job.instruction != session.instruction.trimmingCharacters(in: .whitespacesAndNewlines)
            || job.form != session.form
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("全书审阅").interfaceFont(.headline)
                Text("逐段阅读当前项目的正文与资料，保留原文依据，再综合跨章节问题。结果供你判断，不会自动修改正文。")
                    .interfaceFont(.caption).foregroundStyle(.secondary)
                Picker("文体", selection: $session.form) {
                    ForEach(WritingForm.allCases) { Text($0.title).tag($0) }
                }
                .disabled(session.isSending)
                TextField("想检查哪些问题？", text: $session.instruction, axis: .vertical)
                    .lineLimit(3...6).textFieldStyle(.roundedBorder)
                    .disabled(session.isSending)
                Stepper("本轮最多 \(session.requestBudget) 次模型请求", value: $session.requestBudget, in: 1...500, step: 5)
                    .interfaceFont(.caption)
                    .disabled(session.isSending)
                if requirementsChanged {
                    Text("审阅要求或文体已改变。请先按当前正文更新任务，再开始。")
                        .interfaceFont(.caption).foregroundStyle(.orange)
                }
                HStack {
                    Button(session.job == nil ? "准备任务" : "按当前正文更新任务", action: onPrepare)
                        .disabled(session.isSending)
                    if session.isSending {
                        Button(session.pauseRequested ? "等待当前请求完成" : "暂停", action: session.pause)
                            .disabled(session.pauseRequested)
                    } else {
                        Button("开始 / 继续", action: onStart)
                            .buttonStyle(.borderedProminent)
                            .disabled(session.job == nil || session.job?.phase == .complete || requirementsChanged)
                    }
                }
                if let job = session.job {
                    ProgressView(value: Double(job.completedCount), total: Double(max(1, job.steps.count)))
                    Text("分块完成 \(job.completedCount)/\(job.steps.count)；综合会另外调用模型。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                    if !job.synthesis.isEmpty {
                        Text("综合建议").interfaceFont(.callout.weight(.semibold))
                        Text(job.synthesis).interfaceFont(.callout).textSelection(.enabled)
                        Text("综合建议经过分层归纳，仍需对照下方分块原文核实。")
                            .interfaceFont(.caption).foregroundStyle(.secondary)
                    }
                    DisclosureGroup("分块结果与依据") {
                        LazyVStack(alignment: .leading) {
                            ForEach(job.steps) { step in
                                Button {
                                    do { selected = try session.result(step.id); readError = "" }
                                    catch { readError = error.localizedDescription }
                                } label: {
                                    Label(step.title + " · \(step.range.location + 1)",
                                          systemImage: step.finished ? "checkmark.circle" : "circle")
                                        .lineLimit(2)
                                }
                                .buttonStyle(.borderless).disabled(!step.finished)
                            }
                        }
                    }
                }
                if !session.progress.isEmpty { Text(session.progress).interfaceFont(.caption) }
                if !session.error.isEmpty { Text(session.error).foregroundStyle(.red).textSelection(.enabled) }
                if !readError.isEmpty { Text(readError).foregroundStyle(.red) }
            }
            .padding(16)
        }
        .sheet(item: $selected) { report in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(report.title).interfaceFont(.headline)
                    Spacer()
                    Button("前往原文") { onOpenReference(report.referenceURL); selected = nil }
                    Button("加入修改清单") { onRevise(report); selected = nil }
                    Button("关闭") { selected = nil }
                }
                HSplitView {
                    CreativeManuscriptPreview(text: report.sourceText, accessibilityLabel: "本次审阅的原文快照")
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(report.reply).textSelection(.enabled)
                            Divider()
                            Text("已核对原文的引句").interfaceFont(.headline)
                            ForEach(Array(report.evidence.enumerated()), id: \.offset) { _, evidence in
                                Text("“\(evidence.quote)”\n\(evidence.note)").textSelection(.enabled)
                            }
                            if report.evidence.isEmpty {
                                Text("模型没有提供可验证的引句。上述内容须人工核对。")
                                    .foregroundStyle(.secondary)
                            }
                        }.padding()
                    }
                }
            }
            .padding().frame(minWidth: 800, minHeight: 520)
        }
    }
}

extension ProjectReviewResult: Identifiable { var id: String { stepID } }
