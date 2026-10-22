import SwiftUI

struct AISettingsView: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(AISettingsStore.self) private var settings
    @State private var draftAPIKey = ""
    @State private var statusMessage = ""
    @State private var isTesting = false
    @State private var errorMessage = ""
    @State private var showingError = false
    @State private var modelLists: [AIProvider: [String]] = [:]
    @State private var modelListGenerations: [AIProvider: Int] = [:]
    @State private var isFetchingModels = false
    @State private var modelFetchProvider: AIProvider?

    var body: some View {
        // Connection settings stay separate from the read-only AI 用量 page.
        connectionSettings
            .frame(minWidth: 640, idealWidth: 680, minHeight: 560, idealHeight: 760)
            .task {
                draftAPIKey = settings.apiKey
            }
            .onChange(of: settings.apiKey) { _, newValue in
                // 钥匙串异步读回后同步草稿，避免保存按钮误判为空。
                if draftAPIKey.isEmpty { draftAPIKey = newValue }
                modelLists[.deepSeek] = nil
                modelListGenerations[.deepSeek, default: 0] += 1
            }
            .onChange(of: settings.baseURLString) { _, _ in
                modelLists[.deepSeek] = nil
                modelListGenerations[.deepSeek, default: 0] += 1
            }
            .alert("设置失败", isPresented: $showingError) {
                Button("好", role: .cancel) {}
            } message: {
                Text(errorMessage)
            }
    }

    private var connectionSettings: some View {
        @Bindable var settings = settings
        return Form {
            Section {
                Button("返回正文", systemImage: "doc.text") { openWindow(id: "screenplay") }
                    .buttonStyle(.glass)
                HStack {
                    Label("模型连接", systemImage: "network")
                        .interfaceFont(.headline)
                    Spacer()
                    credentialStateLabel
                }

                Text("讨论、生成与审核都跟随当前服务商。已锁元素由作者管理。")
                    .interfaceFont(.callout).foregroundStyle(.secondary)
            } header: {
                Text("模型连接")
            } footer: {
                Text("API Key 仅保存在 macOS 钥匙串。远程请求必须使用 HTTPS；仅本机 localhost、127.0.0.1 或 ::1 允许 HTTP。")
            }

            Section("模型服务商") {
                Picker("服务商", selection: $settings.provider) {
                    ForEach(AIProvider.selectable(current: settings.provider)) { provider in
                        Text(provider.displayName).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(isTesting || isFetchingModels)
                .onChange(of: settings.provider) { _, _ in
                    statusMessage = ""
                }
                if settings.provider == .geminiSafari {
                    Text("Gemini 网页版不再提供新的选择。当前设置继续可用；切换到其他连接后，这里不再列出它。已有请求记录仍可查看。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }

                if settings.provider == .deepSeekWeb || settings.provider == .geminiSafari {
                    DeepSeekWebConnectionView(provider: settings.provider)
                } else if settings.provider == .geminiWeb {
                    Label("使用本机保存的 Google 网页会话", systemImage: "checkmark.shield")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                } else {
                    SecureField("粘贴 \(settings.provider.displayName) API Key", text: selectedDraftKey)
                        .onSubmit(saveSelectedKey)

                    HStack {
                        keychainStatus
                        Spacer()
                        if settings.hasSelectedAPIKey {
                            Button("移除", role: .destructive, action: removeSelectedKey)
                                .controlSize(.small)
                        }
                        Button("保存 Key", action: saveSelectedKey)
                            .buttonStyle(.glassProminent)
                            .controlSize(.small)
                    }
                }

                if settings.provider == .deepSeek {
                    modelPicker(label: "模型", provider: .deepSeek, selection: $settings.model)
                    Toggle("启用深度推理", isOn: $settings.thinkingEnabled)
                    Text("关闭后响应更快；复杂人物和结构诊断建议开启。")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                    DisclosureGroup("连接地址") {
                        TextField("https://api.deepseek.com", text: $settings.baseURLString)
                        Text("默认：https://api.deepseek.com")
                            .interfaceFont(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else if settings.provider == .deepSeekWeb || settings.provider == .geminiSafari {
                    LabeledContent("网页模式", value: DeepSeekWebBridge.shared.selectedTransport.displayName)
                        .foregroundStyle(.secondary)
                    Text("请在当前网页会话中选择模型与思考模式；应用不会为节省用量自动切换到低档模式。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                } else if settings.provider == .geminiWeb {
                    modelPicker(label: "模型", provider: .geminiWeb, selection: $settings.geminiModel)
                    Text("旧 Gemini 网页连接由应用自动管理。默认 gemini-argon；实际可用模型以网页账号返回为准。登录过期后需更新本机网页会话。")
                        .interfaceFont(.caption).foregroundStyle(.secondary)
                }

                if settings.provider != .deepSeekWeb && settings.provider != .geminiSafari {
                    Button(isFetchingModels ? "正在获取模型列表…" : "获取模型列表") {
                        fetchModels()
                    }
                    .disabled(!settings.hasSelectedAPIKey || isFetchingModels || isTesting)
                }

                if let models = modelLists[settings.provider] {
                    Text(models.isEmpty ? "接口未返回模型，可手动填写模型 ID。" : "已从 \(settings.provider.displayName) 获取 \(models.count) 个模型")
                        .interfaceFont(.caption)
                        .foregroundStyle(.secondary)
                }

                Text("本次请求：\(selectedConfigurationSummary)")
                    .interfaceFont(.caption)
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
            }

            Section {
                HStack {
                    if !statusMessage.isEmpty {
                        Text(statusMessage)
                            .interfaceFont(.callout)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    Spacer()
                    Button {
                        testConnection()
                    } label: {
                        if isTesting {
                            ProgressView()
                        } else {
                            Label("测试连接", systemImage: "network")
                        }
                    }
                    .buttonStyle(.glass)
                    .controlSize(.regular)
                    .disabled(!settings.hasSelectedAPIKey || !settings.hasSelectedModel || isTesting)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var credentialStateLabel: some View {
        let title: String
        let symbol: String
        let color: Color

        if settings.provider == .deepSeekWeb || settings.provider == .geminiSafari {
            let transport = DeepSeekWebBridge.shared.selectedTransport
            title = settings.selectedCredentialState == .available ? "\(transport.displayName)已连接" : "等待\(transport.displayName)连接"
            symbol = settings.selectedCredentialState == .available ? "checkmark.circle.fill" : "globe"
            color = settings.selectedCredentialState == .available ? .green : .secondary
        } else if settings.provider == .geminiWeb {
            title = "网页连接 · 按需启动"
            symbol = "globe"
            color = .secondary
        } else {
            switch settings.selectedCredentialState {
        case .loading:
            title = "读取钥匙串…"
            symbol = "hourglass"
            color = .secondary
        case .available:
            title = "API Key 已载入"
            symbol = "checkmark.shield.fill"
            color = .green
        case .missing:
            title = "需要 API Key"
            symbol = "key.slash"
            color = .orange
            case .error:
                title = "钥匙串读取失败"
                symbol = "exclamationmark.triangle.fill"
                color = .red
            }
        }

        return Label(title, systemImage: symbol)
            .interfaceFont(.caption.weight(.medium))
            .foregroundStyle(color)
    }

    @ViewBuilder
    private var keychainStatus: some View {
        if settings.selectedCredentialState == .loading {
            Label("正在读取已有 Key…", systemImage: "hourglass")
                .interfaceFont(.caption).foregroundStyle(.secondary)
        } else if settings.hasSelectedAPIKey && settings.selectedKeyFromKeychain {
            Label("已安全保存在钥匙串", systemImage: "checkmark.shield.fill")
                .interfaceFont(.caption)
                .foregroundStyle(.green)
        } else if settings.hasSelectedAPIKey && showsDebugCredential {
            Label("这次从开发配置读取，尚未写入钥匙串", systemImage: "key")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
        } else {
            Label("尚未保存到钥匙串", systemImage: "key.slash")
                .interfaceFont(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var showsDebugCredential: Bool {
        #if DEBUG
        true
        #else
        false
        #endif
    }

    private var selectedDraftKey: Binding<String> {
        Binding(
            get: {
                switch settings.provider {
                case .deepSeek: draftAPIKey
                case .deepSeekWeb: ""
                case .geminiSafari: ""
                case .geminiWeb: ""
                }
            },
            set: { newValue in
                switch settings.provider {
                case .deepSeek:
                    draftAPIKey = newValue
                case .deepSeekWeb:
                    break
                case .geminiSafari:
                    break
                case .geminiWeb:
                    break
                }
            }
        )
    }

    @ViewBuilder
    private func modelPicker(label: String, provider: AIProvider, selection: Binding<String>) -> some View {
        let options = modelOptions(for: provider)
        if options.isEmpty {
            TextField(label, text: selection)
        } else {
            Picker(label, selection: selection) {
                if selection.wrappedValue.isEmpty {
                    Text("请选择模型").tag("")
                }
                ForEach(options, id: \.self) { modelID in
                    Text(modelID).tag(modelID)
                }
            }
        }
        DisclosureGroup("自定义模型 ID") {
            TextField("模型 ID", text: selection)
        }
    }

    private func modelOptions(for provider: AIProvider) -> [String] {
        var options = modelLists[provider] ?? {
            switch provider {
            case .deepSeek: ["deepseek-v4-pro", "deepseek-v4-flash"]
                case .deepSeekWeb, .geminiSafari: []
            case .geminiWeb: []
            }
        }()
        let current: String
        switch provider {
        case .deepSeek: current = settings.model
        case .deepSeekWeb, .geminiSafari: current = "safari-current"
        case .geminiWeb: current = settings.geminiModel
        }
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !options.contains(current) {
            options.insert(current, at: 0)
        }
        return options
    }

    private func modelListSummary(for provider: AIProvider) -> String {
        let fallback: String
        let rawBaseURLString: String
        let model: String
        switch provider {
        case .deepSeek:
            fallback = "https://api.deepseek.com"
            rawBaseURLString = settings.baseURLString
            model = settings.model
        case .geminiWeb:
            fallback = GeminiWebBridge.baseURL.absoluteString
            rawBaseURLString = fallback
            model = settings.geminiModel
        case .deepSeekWeb:
            fallback = DeepSeekWebBridge.chatURL.absoluteString
            rawBaseURLString = fallback
            model = "safari-current"
        case .geminiSafari:
            fallback = "https://gemini.google.com"
            rawBaseURLString = fallback
            model = "safari-current"
        }
        let rawBaseURL = rawBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = URL(string: rawBaseURL.isEmpty ? fallback : rawBaseURL) ?? URL(string: fallback)!
        return AIConfiguration(
            apiKey: "",
            baseURL: baseURL,
            model: model,
            thinkingEnabled: settings.thinkingEnabled,
            provider: provider
        ).modelListRequestSummary
    }

    private func fetchModels() {
        let requestedProvider = settings.provider
        let requestedGeneration = modelListGenerations[requestedProvider, default: 0]
        modelFetchProvider = requestedProvider
        isFetchingModels = true
        statusMessage = ""
        Task {
            defer {
                isFetchingModels = false
                modelFetchProvider = nil
            }
            do {
                let configuration = try await settings.readyModelListConfiguration()
                let models = try await AIModelCatalog.fetch(configuration: configuration)
                guard modelFetchProvider == requestedProvider,
                      settings.provider == requestedProvider,
                      modelListGenerations[requestedProvider, default: 0] == requestedGeneration else { return }
                modelLists[requestedProvider] = models
                if models.isEmpty {
                    statusMessage = "\(requestedProvider.displayName) 未返回模型 ID；可在“自定义模型 ID”中手动填写。"
                } else {
                    statusMessage = "已获取 \(models.count) 个 \(requestedProvider.displayName) 模型"
                }
            } catch {
                guard modelListGenerations[requestedProvider, default: 0] == requestedGeneration else { return }
                presentModelListError(error, summary: modelListSummary(for: requestedProvider))
            }
        }
    }

    private var selectedConfigurationSummary: String {
        if let configuration = try? settings.configuration() {
            return configuration.requestSummary
        }

        let fallback: String
        switch settings.provider {
        case .deepSeek: fallback = "https://api.deepseek.com"
        case .deepSeekWeb: fallback = DeepSeekWebBridge.chatURL.absoluteString
        case .geminiSafari: fallback = "https://gemini.google.com"
        case .geminiWeb: fallback = GeminiWebBridge.baseURL.absoluteString
        }
        let rawBaseURL = settings.selectedBaseURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseURL = URL(string: rawBaseURL.isEmpty ? fallback : rawBaseURL) ?? URL(string: fallback)!
        return AIConfiguration(
            apiKey: "",
            baseURL: baseURL,
            model: settings.selectedModel,
            thinkingEnabled: settings.thinkingEnabled,
            provider: settings.provider
        ).requestSummary
    }

    private func saveSelectedKey() {
        do {
            switch settings.provider {
            case .deepSeek:
                try settings.saveAPIKey(draftAPIKey)
                statusMessage = "DeepSeek API Key 已保存"
            case .deepSeekWeb:
                statusMessage = "使用\(DeepSeekWebBridge.shared.selectedTransport.displayName)会话，不保存 API Key"
            case .geminiSafari:
                statusMessage = "使用\(DeepSeekWebBridge.shared.selectedTransport.displayName)会话，不保存 API Key"
            case .geminiWeb:
                statusMessage = "使用本机保存的网页会话"
            }
        } catch {
            present(error)
        }
    }

    private func removeSelectedKey() {
        do {
            switch settings.provider {
            case .deepSeek:
                try settings.removeAPIKey()
                draftAPIKey = ""
                statusMessage = "DeepSeek API Key 已移除"
            case .deepSeekWeb:
                statusMessage = "使用\(DeepSeekWebBridge.shared.selectedTransport.displayName)会话，不保存 API Key"
            case .geminiSafari:
                statusMessage = "使用\(DeepSeekWebBridge.shared.selectedTransport.displayName)会话，不保存 API Key"
            case .geminiWeb:
                statusMessage = "使用本机保存的网页会话"
            }
        } catch {
            present(error)
        }
    }

    private func testConnection() {
        let fallbackSummary = selectedConfigurationSummary
        Task {
            isTesting = true
            defer { isTesting = false }
            var requestSummary = fallbackSummary
            do {
                let configuration = try await settings.readyConfiguration().withThinkingEnabled(false)
                requestSummary = configuration.requestSummary
                let model = try await DeepSeekClient(configuration: configuration).testConnection()
                statusMessage = "连接成功 · \(model)\n\(requestSummary)"
            } catch {
                present(error, configurationSummary: requestSummary)
            }
        }
    }

    private func present(_ error: Error) {
        errorMessage = error.localizedDescription
        showingError = true
    }

    private func present(_ error: Error, configurationSummary: String) {
        errorMessage = "\(error.localizedDescription)\n\n本次请求：\(configurationSummary)"
        showingError = true
    }

    private func presentModelListError(_ error: Error, summary: String) {
        if error is AIModelCatalogError {
            errorMessage = error.localizedDescription
        } else {
            errorMessage = "\(error.localizedDescription)\n\n模型列表请求：\(summary)"
        }
        showingError = true
    }
}
