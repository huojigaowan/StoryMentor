import SwiftUI

struct DeepSeekWebConnectionView: View {
    var provider: AIProvider = .deepSeekWeb
    @State private var bridge = DeepSeekWebBridge.shared
    @State private var pastedResponse = ""
    @State private var showingManualFallback = false
    @State private var isChecking = false
    @State private var connectionError = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(provider == .geminiSafari ? "Gemini 网页连接" : "DeepSeek 网页连接").interfaceFont(.headline)
                Spacer()
                Text(bridge.connectionStatus).foregroundStyle(bridge.needsLogin ? Color.secondary : Color.green)
            }
            Text("独立浏览器只使用一个页面，任务顺序执行，每次开启新对话。DeepSeek 智能搜索默认关闭，思考模式保持网页设置。应用和独立会话需保持运行。")
                .interfaceFont(.callout).foregroundStyle(.secondary)
            Text(bridge.observedModels[provider] ?? "模型与思考模式以当前网页为准，请在网页中选择需要的模式。")
                .interfaceFont(.caption).foregroundStyle(.secondary)
            HStack {
                Button("打开网页登录") {
                    isChecking = true
                    Task {
                        defer { isChecking = false }
                        do {
                            try await IndependentWebBrowserBridge.shared.showSession(provider: provider)
                            connectionError = ""
                        } catch { connectionError = error.localizedDescription }
                    }
                }
                Button("重新检查连接") {
                    isChecking = true
                    Task {
                        defer { isChecking = false }
                        do { try await bridge.prepare(provider: provider); connectionError = "" }
                        catch { connectionError = error.localizedDescription }
                    }
                }
                if isChecking { ProgressView().controlSize(.small) }
            }
            if let request = bridge.pendingRequests.last(where: { $0.status != .completed && $0.webProvider == provider }) {
                GroupBox("待处理请求") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("来源：\((request.transport ?? .safariExtension).displayName)")
                            .interfaceFont(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Text(request.prompt).textSelection(.enabled).lineLimit(5)
                        if let response = request.response, !response.isEmpty {
                            Text("已收到 \(response.count) 字，完整回复通过检查后才会成为候选。")
                                .interfaceFont(.caption).foregroundStyle(.secondary)
                        }
                        HStack {
                            if request.status == .submitted || request.status == .submitting || request.status == .interrupted {
                                Button("继续读取已提交请求") {
                                    Task {
                                        do { _ = try await bridge.complete(prompt: request.prompt, requestID: request.id, provider: provider); connectionError = "" }
                                        catch { connectionError = error.localizedDescription }
                                    }
                                }
                            }
                        }
                        DisclosureGroup("手动粘贴备用", isExpanded: $showingManualFallback) {
                            TextField("粘贴网页中的完整回答", text: $pastedResponse, axis: .vertical)
                            Button("保存粘贴的回答") {
                                do { try bridge.completeManualResponse(pastedResponse, requestID: request.id); pastedResponse = ""; connectionError = "" }
                                catch { connectionError = error.localizedDescription }
                            }
                        }
                    }
                }
            }
            if !connectionError.isEmpty { Text(connectionError).interfaceFont(.caption).foregroundStyle(.orange).textSelection(.enabled) }
        }
        .padding()
        .task(id: provider.rawValue) {
            connectionError = ""
            do { try await bridge.prepare(provider: provider); connectionError = "" }
            catch { connectionError = error.localizedDescription }
        }
    }
}
