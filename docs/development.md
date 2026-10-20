# 剧本工作室 · 开发与测试

## 运行环境与构建

- macOS 27.2，Xcode 27.2（`/Applications/Xcode.app`），Swift 6，严格并发 `complete`，默认 MainActor。工程文件是 `剧本工作室.xcodeproj`（JSON 格式的 `project.xcproj`），源码按文件夹加入目标，新增 Swift 文件无需改工程。
- 开发前先用 `xcrun --show-sdk-path` 定位本机 SDK，再核对对应框架的 `.swiftinterface`，不要凭记忆使用 Apple API。
- 默认开发：`script/build_and_run.sh`（Debug 增量 `build`，运行 `.build/StoryMentorRun-Debug/` 下的应用，不安装）。`--logs`、`--telemetry`、`--verify` 也使用此开发流程；`--debug` 进入 LLDB。
- 发布安装：`script/build_and_run.sh --release`（Release `clean build`，安装到 `/Applications` 并启动）；`--install` 只安装不启动。这是本机发布安装流程，不代表完成 Developer ID 公证。
- 只查看执行计划：`script/build_and_run.sh --dry-run [run|--debug|--release|--install|--logs|--telemetry|--verify]`。`--help` 查看用法。
- Debug 与 Release 使用不同 DerivedData 目录。开发保持增量缓存；安装后清理不会移除另一配置的应用产物。
- 签名仍使用已有稳定身份；开发版与发布版共享 bundle ID 和作者数据。运行前会请求现有应用退出，确保已保存工作。网页运行时安装仍只发生在发布安装流程。
- 聚焦回归（不安装、不联网、不改作者数据）：`script/check_creative_workbench.sh`。
- 完整测试（真实模型专项关闭）：

```bash
STORYMENTOR_LIVE_REVIEW=0 xcodebuild \
  -project 剧本工作室.xcodeproj -scheme StoryMentor -configuration Debug \
  -destination 'platform=macOS' -derivedDataPath "$PWD/.build/CreativeWorkbenchChecks" \
  -parallel-testing-enabled NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= test
```

- 工作区上方不要固定插入提示行：macOS 26 起工具栏的滚动边缘效果会把它变成一条盖住各页顶部的模糊横条（节拍板的集数行曾因此看不清）。提示用底部浮层或对话框。
- macOS 颜色面板和焦点所在的文字是双向连着的，给面板设 target/action 也断不开：选中的颜色照样发给焦点文字（`changeColor`，纯文本视图会把整段染色），富文本视图移动光标或打字时又把光标处的字色写回面板（`updateFontPanel`，纸会变成字的颜色）。正文纸面（`ScreenplayPaperTextView`）两处都截断了，资料纸面截断了前一处（纯文本不会写回面板）；新增文字视图时也要这样做，否则打开纸色面板就会出这两种错。纸色面板设为不随应用恢复（`isRestorable = false`），否则从 Xcode 停掉再运行时它会自己打开，却不再管纸。
- 测试读取的是本机应用的偏好设置。真实视图测试会临时固定所在页面（正文／资料／节拍板）并在结束后还原；新增这类测试时也要这样做。

