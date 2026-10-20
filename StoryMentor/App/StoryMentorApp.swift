import SwiftData
import SwiftUI

@main
struct StoryMentorApp: App {
  @State private var aiSettings: AISettingsStore

  init() {
    #if DEBUG
    if CommandLine.arguments.contains("--check-paragraph-index") {
      let ok = FountainParagraphIndexCheck.run()
      exit(ok ? 0 : 1)
    }
    if CommandLine.arguments.contains("--check-episode-split") {
      let ok = EpisodeMarkerSplitCheck.run()
      exit(ok ? 0 : 1)
    }
    if let flag = CommandLine.arguments.firstIndex(of: "--audit-element-format"),
       CommandLine.arguments.count > flag + 2 {
      let ok = ScriptElementFormatAuditCLI.write(
        directory: CommandLine.arguments[flag + 1],
        markdownPath: CommandLine.arguments[flag + 2],
        tidyBeforeAudit: CommandLine.arguments.contains("--tidy")
      )
      exit(ok ? 0 : 1)
    }
    #endif
    _aiSettings = State(initialValue: AISettingsStore())
  }

  private static var usesIsolatedPreview: Bool {
    #if DEBUG
    AppRuntime.usesIsolatedData
    #else
    false
    #endif
  }

  var body: some Scene {
    Window(ProductIdentity.windowTitle, id: "screenplay") {
      WorkspaceView()
        .environment(aiSettings)
        .writingToolsBehavior(.disabled)
        .defaultAppStorage(Self.usesIsolatedPreview
            ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview")!
            : .standard)
    }
    .modelContainer(
      for: [
        StoryProject.self,
        StoryEpisode.self,
        ScreenplayWorkspaceState.self,
      ],
      inMemory: Self.usesIsolatedPreview,
      // 必须关掉。开启时 SwiftData 会给上下文挂上 undoManager，删除一个「当前上下文
      // 从未修改过」的对象时，框架要为它补一张 undo 快照却找不到前置快照，直接
      // fatal: "A snapshot should exist before creating a new snapshot for undo"
      // （SwiftData/DataUtilities.swift:541）——删除项目时必崩。
      // 本应用的撤销功能由 FountainTextEditor 自带的 screenplayUndoManager 提供，
      // 与 SwiftData 的上下文 undo 是两套，关掉它不影响任何撤销能力。
      isUndoEnabled: false
    )
    .windowToolbarStyle(.unified)
    .defaultSize(width: 1280, height: 820)
    .windowResizability(.contentMinSize)
    .commands {
      ScreenplayCommands()
      AuthoringCommands()
      WorkspaceCommands()
    }

    Settings {
      AISettingsView()
        .environment(aiSettings)
        .writingToolsBehavior(.disabled)
    }
  }
}
