import Foundation

nonisolated enum AppRuntime {
    static var usesIsolatedData: Bool {
        let env = ProcessInfo.processInfo.environment
        // Release benchmark hosts must stay away from the author's database.
        if env["XCTestConfigurationFilePath"] != nil
            || env["XCTestBundlePath"] != nil
            || env["XCTestSessionIdentifier"] != nil { return true }
        #if DEBUG
        return CommandLine.arguments.contains("--ui-preview-data")
            || Bundle.main.bundleIdentifier == "com.liuyicheng.StoryMentor.preview"
        #else
        return false
        #endif
    }
}
