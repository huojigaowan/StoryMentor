import Foundation

/// Manages the user's installed web-session adapter without changing App Sandbox.
@MainActor
enum GeminiWebBridge {
    static let baseURL = URL(string: "http://127.0.0.1:4984/v1")!
    private static var starting: Task<String, Error>?

    static func prepare() async throws -> String {
        if let starting { return try await starting.value }
        let operation = Task { try await launch() }
        starting = operation
        defer { starting = nil }
        return try await operation.value
    }

    private static func launch() async throws -> String {
        let scripts = try FileManager.default.url(for: .applicationScriptsDirectory,
            in: .userDomainMask, appropriateFor: nil, create: false)
        let executable = scripts.appending(path: "StoryMentor-GeminiWeb.sh")
        guard FileManager.default.fileExists(atPath: executable.path) else {
            throw WorkbenchError.message("Gemini 网页连接组件尚未安装，请重新安装最新版应用。")
        }
        let output = FileManager.default.temporaryDirectory.appending(path: "gemini-\(UUID().uuidString).json")
        FileManager.default.createFile(atPath: output.path, contents: nil,
            attributes: [.posixPermissions: 0o600])
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }
        // NSUserUnixTask executes the user-installed adapter from Application Scripts.
        let task = try NSUserUnixTask(url: executable)
        task.standardOutput = handle
        let message: String? = await withCheckedContinuation { continuation in
            task.execute(withArguments: [String(ProcessInfo.processInfo.processIdentifier)]) { error in
                continuation.resume(returning: error?.localizedDescription)
            }
        }
        try Task.checkCancellation()
        struct Reply: Decodable { let apiKey: String?; let baseURL: String?; let error: String? }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(contentsOf: output)) else {
            throw WorkbenchError.message("无法启动 Gemini 网页连接，请重新安装本机组件。")
        }
        guard message == nil, let key = reply.apiKey, !key.isEmpty,
              reply.baseURL == baseURL.absoluteString else {
            throw WorkbenchError.message(reply.error ?? "Gemini 网页连接启动失败。")
        }
        return key
    }

    /// Gemini renders a code block's language badge as a separate visible line.
    /// Accept that exact UI label while keeping whole-document JSON validation.
    nonisolated static func normalizedSafariJSON(_ content: String) throws -> String {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if let newline = text.firstIndex(of: "\n"), text[..<newline].trimmingCharacters(in: .whitespaces).lowercased() == "json" {
            text = String(text[text.index(after: newline)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if text.hasPrefix("```") && text.hasSuffix("```"), let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...].dropLast(3))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        do {
            return try normalizedJSON(text)
        } catch {
            guard let repaired = repairSinglePrematureObjectClose(text) else { throw error }
            return try normalizedJSON(repaired)
        }
    }

    /// Repairs only the web UI failure where one object is closed before its
    /// remaining fields, e.g. {"reply":"..."},"proposal":null}.
    /// Everything is validated as two complete objects before the one extra
    /// closing brace is removed.
    private nonisolated static func repairSinglePrematureObjectClose(_ text: String) -> String? {
        let bytes = Array(text.utf8)
        guard let close = firstTopLevelObjectClose(bytes), close > 0 else { return nil }
        let prefix = String(decoding: bytes[...close], as: UTF8.self)
        let tail = String(decoding: bytes[(close + 1)...], as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        guard tail.first == ",", tail.last == "}" else { return nil }
        let tailObject = "{" + String(tail.dropFirst())
        guard let prefixValue = try? JSONSerialization.jsonObject(with: Data(prefix.utf8)),
              prefixValue is [String: Any],
              let tailValue = try? JSONSerialization.jsonObject(with: Data(tailObject.utf8)),
              tailValue is [String: Any],
              let prefixKeys = topLevelObjectKeys(prefix),
              let tailKeys = topLevelObjectKeys(tailObject),
              prefixKeys.isDisjoint(with: tailKeys) else { return nil }
        return String(decoding: bytes[..<close], as: UTF8.self) + tail
    }

    private nonisolated static func firstTopLevelObjectClose(_ bytes: [UInt8]) -> Int? {
        guard bytes.first == 123 else { return nil } // {
        var stack: [UInt8] = [123]
        var index = 1
        var escaped = false
        var inString = false
        while index < bytes.count {
            let byte = bytes[index]
            if inString {
                if escaped { escaped = false }
                else if byte == 92 { escaped = true }
                else if byte == 34 { inString = false }
            } else if byte == 34 { inString = true }
            else if byte == 123 || byte == 91 { stack.append(byte) }
            else if byte == 125 || byte == 93 {
                guard let open = stack.popLast(), (open == 123 && byte == 125) || (open == 91 && byte == 93) else { return nil }
                if stack.isEmpty { return byte == 125 ? index : nil }
            }
            index += 1
        }
        return nil
    }

    private nonisolated static func topLevelObjectKeys(_ text: String) -> Set<String>? {
        let bytes = Array(text.utf8)
        guard bytes.first == 123, bytes.last == 125 else { return nil }
        var index = 1
        var keys = Set<String>()
        skipJSONWhitespace(bytes, &index)
        if index == bytes.count - 1 { return keys }
        while index < bytes.count - 1 {
            guard bytes[index] == 34, let end = scanJSONString(bytes, from: index) else { return nil }
            let keyData = Data(bytes[index..<end])
            guard let keyObject = try? JSONSerialization.jsonObject(with: keyData, options: [.fragmentsAllowed]),
                  let key = keyObject as? String,
                  keys.insert(key).inserted else { return nil }
            index = end
            skipJSONWhitespace(bytes, &index)
            guard index < bytes.count, bytes[index] == 58 else { return nil } // :
            index += 1
            skipJSONWhitespace(bytes, &index)
            guard let valueEnd = scanJSONValue(bytes, from: index) else { return nil }
            index = valueEnd
            skipJSONWhitespace(bytes, &index)
            if index == bytes.count - 1 { return keys }
            guard bytes[index] == 44 else { return nil } // ,
            index += 1
            skipJSONWhitespace(bytes, &index)
        }
        return nil
    }

    private nonisolated static func skipJSONWhitespace(_ bytes: [UInt8], _ index: inout Int) {
        while index < bytes.count && (bytes[index] == 9 || bytes[index] == 10 || bytes[index] == 13 || bytes[index] == 32) { index += 1 }
    }

    private nonisolated static func scanJSONString(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count, bytes[start] == 34 else { return nil }
        var index = start + 1
        var escaped = false
        while index < bytes.count {
            let byte = bytes[index]
            if escaped { escaped = false }
            else if byte == 92 { escaped = true }
            else if byte == 34 { return index + 1 }
            index += 1
        }
        return nil
    }

    private nonisolated static func scanJSONValue(_ bytes: [UInt8], from start: Int) -> Int? {
        guard start < bytes.count else { return nil }
        if bytes[start] == 34 { return scanJSONString(bytes, from: start) }
        if bytes[start] == 123 || bytes[start] == 91 {
            var stack: [UInt8] = [bytes[start]]
            var index = start + 1
            var escaped = false
            var inString = false
            while index < bytes.count {
                let byte = bytes[index]
                if inString {
                    if escaped { escaped = false }
                    else if byte == 92 { escaped = true }
                    else if byte == 34 { inString = false }
                } else if byte == 34 { inString = true }
                else if byte == 123 || byte == 91 { stack.append(byte) }
                else if byte == 125 || byte == 93 {
                    guard let open = stack.popLast(), (open == 123 && byte == 125) || (open == 91 && byte == 93) else { return nil }
                    if stack.isEmpty { return index + 1 }
                }
                index += 1
            }
            return nil
        }
        var index = start
        while index < bytes.count && bytes[index] != 44 && bytes[index] != 125 { index += 1 }
        return index == start ? nil : index
    }

    nonisolated static func normalizedJSON(_ content: String) throws -> String {
        var text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```"), text.hasSuffix("```"), let newline = text.firstIndex(of: "\n") {
            text = String(text[text.index(after: newline)...].dropLast(3))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let value = try? JSONSerialization.jsonObject(with: Data(text.utf8)),
              value is [String: Any] || value is [Any] else {
            throw DeepSeekError.invalidResponse
        }
        return text
    }
}
