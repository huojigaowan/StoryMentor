import AppKit
import SwiftUI

/// 节拍板右侧面板：主题设计（一句话前提 / 一句话故事）
/// 依据特鲁比、埃格里、救猫咪等经典编剧理论体系，研读节拍板所有卡片提炼 3 组方案
struct ScreenplayThemeDesignPanel: View {
    let controller: ScreenplayPlanningController
    @Environment(AISettingsStore.self) private var aiSettings
    @State private var copiedProposalID: UUID?

    private var session: ThemeDesignSession { controller.themeDesignSession }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    summaryBanner
                    if session.isGenerating {
                        loadingView
                    } else if let error = session.errorMessage {
                        errorView(error)
                    } else if session.proposals.isEmpty {
                        emptyView
                    } else {
                        proposalsList
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            bottomBar
        }
        .accessibilityIdentifier("screenplay.themeDesign")
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 8) {
            Label("主题设计", systemImage: "quote.bubble")
                .interfaceFont(.headline)
            Spacer(minLength: 8)
            Button {
                controller.closeThemeDesign()
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
            .help("收起主题设计")
            .accessibilityLabel("收起主题设计")
        }
        .padding(.horizontal, 14)
        .interfaceMinHeight(40)
    }

    // MARK: Summary / Guidance Banner

    private var summaryBanner: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("一句话前提（Premise / Logline）是整部剧作的“种子”与“蓝图”，预先规定故事的起点、冲突轨迹与最终宿命。")
                .interfaceFont(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            let validCount = controller.plan.beats.filter {
                !$0.isPremise && (!$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !$0.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.count
            let connectionCount = controller.plan.connections.count

            HStack(spacing: 8) {
                Label("已研读全板 \(validCount) 张卡片", systemImage: "rectangle.stack")
                if connectionCount > 0 {
                    Label("\(connectionCount) 条因果连线", systemImage: "arrow.triangle.swap")
                }
            }
            .interfaceFont(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.6))
        .cornerRadius(8)
    }

    // MARK: Loading View

    private var loadingView: some View {
        VStack(spacing: 12) {
            ProgressView()
                .controlSize(.regular)
            Text("AI 正在研读节拍板全部卡片与冲突轨迹...")
                .interfaceFont(.subheadline)
                .foregroundStyle(.secondary)
            Text("按经典编剧理论（特鲁比三要素、埃格里三段式、高概念两难）构思 3 组方案")
                .interfaceFont(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }

    // MARK: Error View

    private func errorView(_ error: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("提炼遇到问题")
                    .interfaceFont(.subheadline)
                    .fontWeight(.semibold)
            }
            Text(error)
                .interfaceFont(.footnote)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)

            Button("重新提炼") {
                controller.generateThemeDesign(settings: aiSettings)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.08))
        .cornerRadius(8)
    }

    // MARK: Empty View

    private var emptyView: some View {
        VStack(spacing: 10) {
            Image(systemName: "lightbulb.slash")
                .font(.system(size: 28))
                .foregroundStyle(.tertiary)
            Text("节拍板暂无方案")
                .interfaceFont(.subheadline)
                .foregroundStyle(.secondary)
            Button("开始提炼一句话故事") {
                controller.generateThemeDesign(settings: aiSettings)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    // MARK: Proposals List

    private var proposalsList: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(Array(session.proposals.enumerated()), id: \.element.id) { index, proposal in
                proposalCard(proposal, index: index + 1)
            }
        }
    }

    // MARK: Proposal Card

    private func proposalCard(_ proposal: ThemeDesignProposal, index: Int) -> some View {
        let isApplied = session.appliedProposalID == proposal.id
            || controller.plan.premiseText == proposal.premise

        return VStack(alignment: .leading, spacing: 10) {
            // 顶部类别与理论依据
            HStack(alignment: .center, spacing: 6) {
                Text("方案 \(index)")
                    .interfaceFont(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color(nsColor: .quaternaryLabelColor).opacity(0.5))
                    .cornerRadius(4)

                Text(proposal.genre)
                    .interfaceFont(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Color.accentColor)

                Spacer(minLength: 4)

                if isApplied {
                    Label("已采用为一句话", systemImage: "checkmark.circle.fill")
                        .interfaceFont(.caption2)
                        .foregroundStyle(.green)
                }
            }

            // 理论流派
            HStack(spacing: 4) {
                Image(systemName: "books.vertical")
                    .interfaceFont(.caption2)
                    .foregroundStyle(.secondary)
                Text(proposal.theoryBasis)
                    .interfaceFont(.caption2)
                    .foregroundStyle(.secondary)
            }

            // 核心一句话前提（大字高亮卡片）
            VStack(alignment: .leading, spacing: 4) {
                Text(proposal.premise)
                    .interfaceFont(.system(size: 14, weight: .medium))
                    .lineSpacing(4)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Color(nsColor: .controlBackgroundColor))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(isApplied ? Color.green.opacity(0.5) : Color(nsColor: .separatorColor), lineWidth: 1)
            )
            .cornerRadius(6)

            // 公式拆解
            VStack(alignment: .leading, spacing: 4) {
                Text("公式拆解")
                    .interfaceFont(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)
                Text(proposal.breakdown)
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)

            // 戏剧张力推演
            VStack(alignment: .leading, spacing: 4) {
                Text("戏剧推演与必写场景")
                    .interfaceFont(.caption2)
                    .fontWeight(.bold)
                    .foregroundStyle(.secondary)
                Text(proposal.analysis)
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 2)

            // 底部操作栏：采用与拷贝
            HStack(spacing: 8) {
                Button {
                    controller.applyThemeDesignProposal(proposal)
                } label: {
                    if isApplied {
                        Label("已在节拍板", systemImage: "checkmark")
                    } else {
                        Label("采用为一句话", systemImage: "arrow.down.right.and.arrow.up.left")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(isApplied ? .gray : Color.accentColor)
                .controlSize(.small)
                .help("将此前提写入节拍板左下角的「一句话」卡片，并自动定位高亮它")

                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(proposal.premise, forType: .string)
                    copiedProposalID = proposal.id
                    Task {
                        try? await Task.sleep(for: .seconds(2))
                        if copiedProposalID == proposal.id {
                            copiedProposalID = nil
                        }
                    }
                } label: {
                    if copiedProposalID == proposal.id {
                        Label("已拷贝", systemImage: "checkmark")
                    } else {
                        Label("拷贝", systemImage: "doc.on.doc")
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
                .foregroundStyle(.secondary)

                Spacer()
            }
            .padding(.top, 4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isApplied ? Color.green.opacity(0.8) : Color(nsColor: .separatorColor).opacity(0.8), lineWidth: isApplied ? 1.5 : 1)
        )
        .cornerRadius(10)
    }

    // MARK: Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button {
                controller.generateThemeDesign(settings: aiSettings)
            } label: {
                Label("重新设计", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(session.isGenerating)
            .help("基于节拍板当前所有卡片，重新生成 3 组一句话前提")

            Spacer()

            if let lastAt = session.lastGeneratedAt {
                Text("提炼于 \(lastAt.formatted(date: .omitted, time: .shortened))")
                    .interfaceFont(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 14)
        .interfaceMinHeight(40)
    }
}
