import Foundation
import LocalAuthentication
import Security

enum KeychainService {
    nonisolated private static let service = "com.liuyicheng.StoryMentor.credentials"
    nonisolated private static let deepSeekAccount = "deepseek-api-key"

    static func saveAPIKey(_ value: String) throws {
        try save(value, account: deepSeekAccount)
    }

    nonisolated static func itemQuery(account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        if dataProtectionKeychainAvailable {
            query[kSecUseDataProtectionKeychain as String] = true
        }
        return query
    }

    /// Reads performed during launch must never open a macOS authorization
    /// sheet.  An ad-hoc build has no stable designated requirement, so the
    /// login keychain may consider a newly installed binary an untrusted
    /// client even when the item already exists.  Failing closed keeps launch
    /// non-interactive; an explicit save from Settings can still request the
    /// normal user-authorized write path.
    /// macOS 27 SDK: `kSecUseAuthenticationUIFail` is deprecated. A context with
    /// `interactionNotAllowed` fails the call instead of presenting UI.
    nonisolated static func nonInteractiveItemQuery(account: String) -> [String: Any] {
        var query = itemQuery(account: account)
        let context = LAContext()
        context.interactionNotAllowed = true
        query[kSecUseAuthenticationContext as String] = context
        return query
    }

    nonisolated static func saveCredential(
        _ value: String,
        account: String
    ) throws {
        let data = Data(value.utf8)
        let query = itemQuery(account: account)
        var update: [String: Any] = [kSecValueData as String: data]
        if dataProtectionKeychainAvailable {
            update[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        }

        let status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var item = query
            update.forEach { item[$0.key] = $0.value }
            let addStatus = SecItemAdd(item as CFDictionary, nil)
            guard addStatus == errSecSuccess else {
                throw KeychainError.status(addStatus)
            }
        } else if status != errSecSuccess {
            throw KeychainError.status(status)
        }
    }

    nonisolated static func loadAPIKey() throws -> APIKeyLoad {
        do {
            if let stored = try readCredential(account: deepSeekAccount) {
                let trimmed = stored.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return APIKeyLoad(value: trimmed, fromKeychain: true)
                }
            }
        } catch {
            #if DEBUG
            if let fallback = debugFallbackAPIKey() {
                return APIKeyLoad(value: fallback, fromKeychain: false)
            }
            #endif
            throw error
        }
        #if DEBUG
        if let fallback = debugFallbackAPIKey() {
            return APIKeyLoad(value: fallback, fromKeychain: false)
        }
        #endif
        return APIKeyLoad(value: nil, fromKeychain: false)
    }

    nonisolated static func readAPIKey() throws -> String? {
        try loadAPIKey().value
    }

    #if DEBUG
    /// Debug builds only. Release never compiles this path.
    nonisolated static func debugFallbackAPIKey(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        fileText: String? = nil
    ) -> String? {
        if let environmentValue = environment["DEEPSEEK_API_KEY"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !environmentValue.isEmpty {
            return environmentValue
        }
        let stored: String?
        if let fileText {
            stored = fileText
        } else {
            stored = try? String(contentsOf: debugAPIKeyFileURL(), encoding: .utf8)
        }
        let trimmed = stored?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? nil : trimmed
    }

    nonisolated static func debugAPIKeyFileURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory,
            in: .userDomainMask,
            appropriateFor: nil,
            create: true
        )
        return support.appendingPathComponent("\(ProductIdentity.applicationSupportFolder)/debug-api-key")
    }
    #endif

    nonisolated static func readCredential(account: String) throws -> String? {
        var query = nonInteractiveItemQuery(account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound {
            return nil
        }
        guard status == errSecSuccess else {
            throw KeychainError.status(status)
        }
        guard let data = item as? Data,
              let value = String(data: data, encoding: .utf8) else {
            throw KeychainError.invalidData
        }
        return value
    }

    static func deleteAPIKey() throws {
        try delete(account: deepSeekAccount)
    }

    nonisolated static func deleteCredential(account: String) throws {
        let query = itemQuery(account: account)
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.status(status)
        }
    }

    private static func save(_ value: String, account: String) throws {
        try saveCredential(value, account: account)
    }

    private static func delete(account: String) throws {
        try deleteCredential(account: account)
    }

    /// Data Protection Keychain queries require a real signed identity. Ad-hoc
    /// and unsigned debug builds commonly have no entitlements, so use the
    /// normal macOS login keychain in that case. Both paths still use SecItem.
    nonisolated static let dataProtectionKeychainAvailable: Bool = {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(Bundle.main.bundleURL as CFURL, SecCSFlags(rawValue: 0), &code) == errSecSuccess,
              let code else { return false }
        var signingInformation: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSRequirementInformation), &signingInformation) == errSecSuccess,
              let dictionary = signingInformation as? [String: Any],
              let entitlements = dictionary[kSecCodeInfoEntitlementsDict as String] as? [String: Any],
              let teamIdentifier = entitlements["com.apple.developer.team-identifier"] as? String,
              !teamIdentifier.isEmpty else { return false }
        let applicationIdentifier = entitlements["com.apple.application-identifier"] as? String
        let groups = entitlements["keychain-access-groups"] as? [String] ?? []
        let hasAuthorizedApplication = applicationIdentifier?.hasPrefix(teamIdentifier + ".") == true
        let hasAuthorizedGroup = groups.contains { $0.hasPrefix(teamIdentifier + ".") }
        return hasAuthorizedApplication || hasAuthorizedGroup
    }()
}

nonisolated struct APIKeyLoad: Sendable {
    var value: String?
    var fromKeychain: Bool
}

enum KeychainError: LocalizedError {
    case status(OSStatus)
    case invalidData

    var errorDescription: String? {
        switch self {
        case .status(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "未知错误"
            return "无法访问钥匙串：\(message)"
        case .invalidData:
            return "钥匙串中的 API Key 数据无法读取。"
        }
    }
}
