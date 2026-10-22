import Foundation

/// 节拍板主题设计扩展：连接 UI、数据模型与 AI 服务
extension ScreenplayPlanningController {
    /// 打开主题设计面板；如果尚无方案且未在生成中，自动触发生成
    func openThemeDesign(settings: AISettingsStore) {
        materialPanel = .themeDesign
        if themeDesignSession.proposals.isEmpty && !themeDesignSession.isGenerating {
            generateThemeDesign(settings: settings)
        }
    }

    /// 关闭主题设计面板
    func closeThemeDesign() {
        if materialPanel == .themeDesign {
            materialPanel = nil
        }
    }

    /// 触发 AI 依据全板卡片生成 3 组一句话前提方案
    func generateThemeDesign(settings: AISettingsStore) {
        guard !themeDesignSession.isGenerating else { return }
        themeDesignSession.isGenerating = true
        themeDesignSession.errorMessage = nil

        let projectID = session.project.id
        let planSnapshot = plan
        let frameText = frame.materialText

        Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                let store = try LockedBundleStore.project(projectID)
                let client: any StoryAICompleting
                #if DEBUG
                if CreativePreviewClient.isEnabled {
                    client = CreativePreviewClient()
                } else {
                    client = DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
                }
                #else
                client = DeepSeekClient(configuration: try await settings.readyConfiguration(for: .draft))
                #endif

                let proposals = try await ScreenplayThemeDesignService.generate(
                    plan: planSnapshot,
                    frame: frameText,
                    store: store,
                    client: client
                )

                self.themeDesignSession.proposals = proposals
                self.themeDesignSession.lastGeneratedAt = Date()
                self.themeDesignSession.isGenerating = false
            } catch {
                self.themeDesignSession.errorMessage = error.localizedDescription
                self.themeDesignSession.isGenerating = false
            }
        }
    }

    /// 采用指定的主题前提方案为节拍板上的“一句话”卡片
    func applyThemeDesignProposal(_ proposal: ThemeDesignProposal) {
        if writePremise(proposal.premise) {
            themeDesignSession.appliedProposalID = proposal.id
            revealPremise()
        }
    }
}
