#!/usr/bin/env bash
set -euo pipefail

# Focused native regression gate. Does not install an app, change xcode-select,
# send an AI request, or alter the author's project data.
TASK_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Creative workbench checks require macOS and Xcode 27. No native tests were run." >&2
  exit 2
fi
if [[ -z "${DEVELOPER_DIR:-}" && -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
fi
if ! /usr/bin/xcrun --find xcodebuild >/dev/null 2>&1; then
  echo "Set DEVELOPER_DIR to the Contents/Developer directory of your full Xcode 27 installation." >&2
  exit 2
fi

/usr/bin/xcodebuild -version
/usr/bin/xcrun --sdk macosx --show-sdk-version
/usr/bin/xcodebuild \
  -project "$TASK_ROOT/剧本工作室.xcodeproj" \
  -scheme StoryMentor \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$TASK_ROOT/.build/CreativeWorkbenchChecks" \
  -parallel-testing-enabled NO \
  -only-testing:StoryMentorTests/CreativeRevisionPolicyTests \
  -only-testing:StoryMentorTests/CreativeRevisionStoreTests \
  -only-testing:StoryMentorTests/CreativeAuthorDecisionStoreTests \
  -only-testing:StoryMentorTests/CreativeWritingServiceTests \
  -only-testing:StoryMentorTests/CreativeWritingFlowTests \
  -only-testing:StoryMentorTests/CreativeStoryMemoryTests \
  -only-testing:StoryMentorTests/CreativeScopeCaptureTests \
  -only-testing:StoryMentorTests/CreativeCandidateNormalizerTests \
  -only-testing:StoryMentorTests/CreativeEditorCommitTests \
  -only-testing:StoryMentorTests/CreativeRevisionSessionTests \
  -only-testing:StoryMentorTests/CreativeManuscriptPreviewTests \
  -only-testing:StoryMentorTests/ScreenplayPlanningDirectoryTests \
  -only-testing:StoryMentorTests/ScreenplayTextKit2Tests \
  -only-testing:StoryMentorTests/ScreenplayElementEditingTests \
  -only-testing:StoryMentorTests/ScreenplaySelectionAssistantTests \
  -only-testing:StoryMentorTests/ScreenplayScrollStabilityTests \
  -only-testing:StoryMentorTests/ProposalProjectionTests \
  -only-testing:StoryMentorTests/AuthoringPaperFlowTests \
  -only-testing:StoryMentorTests/ScreenplayPaperDrawingTests \
  -only-testing:StoryMentorTests/StoryMaterialTests \
  -only-testing:StoryMentorTests/StoryDigestTests \
  -only-testing:StoryMentorTests/StoryDigestAutomaticTests \
  -only-testing:StoryMentorTests/ScreenplayToolsTests \
  -only-testing:StoryMentorTests/ProjectDeliveryExportTests \
  -only-testing:StoryMentorTests/ScreenplayTypewriterTests \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= \
  test "$@"
