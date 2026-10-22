import SwiftData
import SwiftUI

@main
struct StoryMentorApp: App {
  @NSApplicationDelegateAdaptor(WritingApplicationDelegate.self) private var applicationDelegate
  @State private var aiSettings: AISettingsStore
  @State private var backup = ICloudBackupController()
  /// The screenplay store and the 文库's own store, side by side.
  private let container: ModelContainer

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
    // The chosen 标记 decides how every sheet is read and counted; load it first.
    container = LibraryStore.appContainer(inMemory: Self.usesIsolatedPreview)
    _ = LibraryMarkupStore.shared
    // 必须关掉 SwiftData 的上下文撤销（原因见 body 里的说明）；容器自建时默认就没有，这里明确一次。
    container.mainContext.undoManager = nil
    WritingTerminationStore.context = container.mainContext
  }

  private static var usesIsolatedPreview: Bool {
    AppRuntime.usesIsolatedData
  }

  var body: some Scene {
    Window(ProductIdentity.windowTitle, id: "screenplay") {
      Group {
        if LibraryStore.screenplayOpenProblem != nil {
          ICloudBackupSettings()
        } else {
          WorkspaceView()
        }
      }
        .environment(backup)
        .environment(aiSettings)
        .interfaceTypographyPreferences()
        .writingToolsBehavior(.disabled)
        .background { WritingWindowCloseGate().frame(width: 0, height: 0) }
        .background { WritingKeyboardShortcuts().frame(width: 0, height: 0) }
        .defaultAppStorage(Self.usesIsolatedPreview
            ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview")!
            : .standard)
    }
    // 剧本仍在 default.store，结构与旧版完全相同；文库另存 library.store（LibraryStore）。
    // SwiftData 的上下文 undo 必须保持关闭。开启时 SwiftData 会给上下文挂上 undoManager，
    // 删除一个「当前上下文从未修改过」的对象时，框架要为它补一张 undo 快照却找不到前置快照，
    // 直接 fatal: "A snapshot should exist before creating a new snapshot for undo"
    // （SwiftData/DataUtilities.swift:541）——删除项目时必崩。
    // 本应用的撤销功能由各编辑器自带的 UndoManager 提供，与 SwiftData 的上下文 undo
    // 是两套，关掉它不影响任何撤销能力。
    .modelContainer(container)
    .windowToolbarStyle(.unified)
    .defaultSize(width: 1280, height: 820)
    .windowResizability(.contentMinSize)
    .commands {
      WritingCommands()
    }

    Settings {
      StudioSettingsView()
        .environment(backup)
        .environment(aiSettings)
        .interfaceTypographyPreferences()
        .writingToolsBehavior(.disabled)
        .defaultAppStorage(Self.usesIsolatedPreview
            ? UserDefaults(suiteName: "com.liuyicheng.StoryMentor.menu-preview")!
            : .standard)
    }
    .modelContainer(container)
  }
}
