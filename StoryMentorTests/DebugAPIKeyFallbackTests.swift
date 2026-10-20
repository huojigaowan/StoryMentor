import Foundation
import Testing
@testable import StoryMentor

#if DEBUG
struct DebugAPIKeyFallbackTests {
    @Test func environmentOverridesTheSandboxFile() {
        let key = KeychainService.debugFallbackAPIKey(
            environment: ["DEEPSEEK_API_KEY": " env-key "],
            fileText: "file-key"
        )
        #expect(key == "env-key")
    }

    @Test func blankEnvironmentUsesTheSandboxFile() {
        let key = KeychainService.debugFallbackAPIKey(
            environment: ["DEEPSEEK_API_KEY": "  "],
            fileText: " file-key\n"
        )
        #expect(key == "file-key")
        let missing = KeychainService.debugFallbackAPIKey(environment: [:], fileText: " \n")
        #expect(missing == nil)
    }

    @Test func debugFileLivesInTheSandboxApplicationSupport() throws {
        let url = try KeychainService.debugAPIKeyFileURL()
        #expect(url.lastPathComponent == "debug-api-key")
        #expect(url.path.contains("剧核"))
        #expect(url.path.contains("Application Support") || url.path.contains("Application%20Support"))
    }
}
#endif
