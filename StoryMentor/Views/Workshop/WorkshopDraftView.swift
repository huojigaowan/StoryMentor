import SwiftUI

struct WorkshopDraftView: View {
    let session: WorkshopSession
    let card: WorkshopCard
    let discuss: () -> Void
    let confirm: () -> Void
    let unlock: () -> Void
    let adopt: () -> Void
    let showDetails: () -> Void
    let adopting: Bool
    private var state: WorkshopLockState { WorkshopPolicy.state(of: card, in: session.document) }
    private var missing: [WorkshopCard] { WorkshopPolicy.unresolvedBases(for: card, in: session.document) }

    var body: some View {
        VStack(spacing: 0) {
            if state == .needsReview {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                    Text("依据有变化，原文仍保持锁定。").font(.callout)
                    Spacer()
                    Button("查看依据", action: showDetails)
                }.padding(16).frame(maxWidth: 740).padding(.horizontal, 32).padding(.top, 16)
            }
            if card.activeLockID == nil {
                TextEditor(text: Binding(get: { session.card(card.id)?.draft ?? "" }, set: { text in
                    do { try session.edit(card.id, text: text); session.error = "" }
                    catch { session.error = error.localizedDescription }
                }))
                .font(.system(size: 16, weight: .regular)).lineSpacing(8).scrollContentBackground(.hidden)
                .accessibilityLabel("元素草案")
                .padding(.horizontal, 10).padding(.vertical, 16)
                .overlay(alignment: .topLeading) {
                    if card.draft.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("想清楚的部分，写在这里。").font(.system(size: 18, weight: .medium))
                            Text("也可以先与 AI 讨论，再整理成草案。").font(.system(size: 15, weight: .regular)).foregroundStyle(.secondary)
                        }.foregroundStyle(.tertiary).padding(.horizontal, 16).padding(.top, 24).allowsHitTesting(false)
                    }
                }
                .frame(maxWidth: 740).padding(.horizontal, 32).padding(.top, 12)
            } else {
                ScrollView {
                    WorkshopReadingText(text: card.lock?.text ?? "")
                        .frame(maxWidth: 720, alignment: .leading)
                        .padding(.horizontal, 36).padding(.vertical, 32).frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 12) {
                if !missing.isEmpty {
                    Button("\(missing.count) 项依据待确认", action: showDetails).font(.callout).foregroundStyle(.orange)
                } else {
                    Text(card.activeLockID == nil ? "自动保存" : "第\(card.lock?.number ?? 1)版 · 作者确认")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if card.activeLockID == nil {
                    Button("继续讨论", action: discuss)
                    Button(WorkshopGlobalPolicy.isGlobal(area: card.area) ? "全局定案并锁定…" : "确认并锁定", systemImage: "lock", action: confirm)
                        .buttonStyle(.borderedProminent)
                        .disabled(card.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !missing.isEmpty || session.busy)
                } else {
                    if WorkshopGlobalPolicy.isFinalized(card) {
                        Label("全局定案 · 不可修改", systemImage: "lock.shield").font(.callout).foregroundStyle(.secondary)
                    } else {
                        Button("解锁编辑", systemImage: "lock.open", action: unlock).disabled(session.busy)
                    }
                    if state == .needsReview && !WorkshopGlobalPolicy.isFinalized(card) {
                        Button("复核确认", action: confirm).buttonStyle(.borderedProminent).disabled(!missing.isEmpty || session.busy)
                    } else if card.area == .manuscript {
                        Button(adopting ? "正在保存…" : "采用到正文", action: adopt)
                            .buttonStyle(.borderedProminent).disabled(adopting || session.busy)
                    }
                }
            }
            .controlSize(.regular).padding(14).frame(maxWidth: 740)
            .studioGlassSurface(cornerRadius: 16)
            .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 16)
        }.frame(maxWidth: .infinity)
    }
}

struct WorkshopProposalView: View {
    let proposal: String
    let currentDraft: String
    let busy: Bool
    var applyTitle = "采用到草案"
    let apply: () -> Void
    let discuss: () -> Void
    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    Label("AI 候选 · 尚未采用", systemImage: "sparkle").font(.callout).foregroundStyle(.secondary)
                    WorkshopReadingText(text: proposal)
                    if !currentDraft.isEmpty {
                        Divider().padding(.top, 12)
                        DisclosureGroup("对照现有草案") {
                            WorkshopReadingText(text: currentDraft).padding(.top, 18)
                        }.font(.callout)
                    }
                }.frame(maxWidth: 720, alignment: .leading)
                    .padding(.horizontal, 36).padding(.vertical, 32).frame(maxWidth: .infinity)
            }
            HStack {
                Text("采用后仍可编辑，不会自动锁定。").font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("继续讨论", action: discuss)
                Button(applyTitle, systemImage: "arrow.down.doc", action: apply).buttonStyle(.borderedProminent).disabled(busy)
            }.controlSize(.regular).padding(14).frame(maxWidth: 740)
                .studioGlassSurface(cornerRadius: 16)
                .padding(.horizontal, 32).padding(.top, 12).padding(.bottom, 16)
        }
    }
}
