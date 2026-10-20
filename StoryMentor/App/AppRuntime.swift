import Foundation

nonisolated enum AppRuntime {
    static var usesIsolatedData: Bool {
        #if DEBUG
        let env = ProcessInfo.processInfo.environment
        return CommandLine.arguments.contains("--ui-preview-data")
            || env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil
        #else
        return false
        #endif
    }
}
