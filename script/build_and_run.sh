#!/usr/bin/env bash
set -euo pipefail

usage() {
  cat <<'USAGE'
usage: build_and_run.sh [--dry-run] [run|--debug|--release|--install|--logs|--telemetry|--verify]
  run (default)  Debug incremental build and launch from .build; no installation
  --debug        Debug incremental build, then LLDB
  --release      Release clean build, install to /Applications, then launch
  --install      Release clean build and install, without launching
  --logs         Debug incremental build and launch, then stream process logs
  --telemetry    Debug incremental build and launch, then stream subsystem logs
  --verify       Debug incremental build, launch and verify the executable path
  --dry-run      Print the selected workflow without building or changing anything
USAGE
}

MODE=run
MODE_SET=0
DRY_RUN=0
for arg in "$@"; do
  case "$arg" in
    --help|-h) usage; exit 0 ;;
    --dry-run) DRY_RUN=1 ;;
    run|--debug|debug|--release|release|--install|install|--logs|logs|--telemetry|telemetry|--verify|verify)
      if [[ "$MODE_SET" -eq 1 ]]; then
        echo "choose only one run mode" >&2; usage >&2; exit 2
      fi
      MODE="${arg#--}"
      MODE_SET=1
      ;;
    *) echo "unknown argument: $arg" >&2; usage >&2; exit 2 ;;
  esac
done
APP_NAME="剧本工作室"
BUNDLE_ID="com.liuyicheng.StoryMentor"
PROJECT_NAME="剧本工作室.xcodeproj"
SCHEME_NAME="StoryMentor"
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION=Debug
INSTALL_TO_APPLICATIONS=0
BUILD_ACTIONS=(build)
case "$MODE" in
  release|install)
    CONFIGURATION=Release
    INSTALL_TO_APPLICATIONS=1
    BUILD_ACTIONS=(clean build)
    ;;
esac
DERIVED_DATA="$ROOT_DIR/.build/StoryMentorRun-$CONFIGURATION"
BUILT_APP="$DERIVED_DATA/Build/Products/$CONFIGURATION/$APP_NAME.app"
INSTALLED_APP="/Applications/$APP_NAME.app"
RUN_APP="$BUILT_APP"
if [[ "$INSTALL_TO_APPLICATIONS" -eq 1 ]]; then RUN_APP="$INSTALLED_APP"; fi
APP_BINARY="$RUN_APP/Contents/MacOS/$APP_NAME"
if [[ "$DRY_RUN" -eq 1 ]]; then
  printf 'mode=%s\nconfiguration=%s\nactions=%s\nderived_data=%s\ninstall=%s\napp=%s\n' \
    "$MODE" "$CONFIGURATION" "${BUILD_ACTIONS[*]}" "$DERIVED_DATA" "$INSTALL_TO_APPLICATIONS" "$RUN_APP"
  exit 0
fi

# This host may have CommandLineTools selected globally even though the project
# requires the current macOS SDK from full Xcode. Keep the fix project-local
# instead of changing the user's system-wide xcode-select setting.
# Respect an explicit toolchain; otherwise use the installed Xcode.
if [[ -n "${DEVELOPER_DIR:-}" ]]; then
  if [[ -x "$DEVELOPER_DIR/Contents/Developer/usr/bin/xcodebuild" ]]; then
    export DEVELOPER_DIR="$DEVELOPER_DIR/Contents/Developer"
  fi
  if [[ ! -x "$DEVELOPER_DIR/usr/bin/xcodebuild" ]]; then
    echo "DEVELOPER_DIR does not point to a full Xcode installation: $DEVELOPER_DIR" >&2
    exit 1
  fi
elif [[ -d "/Applications/Xcode.app/Contents/Developer" ]]; then
  export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
elif ! /usr/bin/xcrun --find xcodebuild >/dev/null 2>&1; then
  echo "full Xcode is required to build $APP_NAME" >&2
  exit 1
fi
STAGED_APP="/Applications/.$APP_NAME.installing.app"
BACKUP_APP="/Applications/.$APP_NAME.previous.app"

# Ad-hoc signing ("Sign to Run Locally") changes the designated requirement on
# every rebuild, so the login keychain treats the new binary as a different
# app and asks for the API key again. Always sign with one stable identity.
# This Mac has no Apple Development certificate or Team ID. The identity below
# is a local code-signing certificate created once and reused.
# When an Apple Developer team is available, export both before running:
#   STORYMENTOR_SIGN_IDENTITY="Apple Development: Name (TEAMID)"
#   STORYMENTOR_DEVELOPMENT_TEAM="TEAMID"
SIGN_IDENTITY="${STORYMENTOR_SIGN_IDENTITY:-StoryMentor Development}"
DEVELOPMENT_TEAM="${STORYMENTOR_DEVELOPMENT_TEAM:-}"
SIGNING_DIR="$HOME/Library/Application Support/剧核/signing"
SIGNING_P12="$SIGNING_DIR/StoryMentor-Development.p12"
SIGNING_KEYCHAIN="$SIGNING_DIR/signing.keychain-db"
SIGNING_PASSWORD_FILE="$SIGNING_DIR/password"
SIGNING_KEYCHAIN_LINK="$HOME/Library/StoryMentor/signing.keychain-db"
SIGNING_HASH=""

# codesign still consults the user search list while it builds a certificate
# chain, even when --keychain names one file. The login keychain holds a
# private key labeled a.p12. Leave that item alone. Hide the login keychain
# from codesign for the duration of the build, then put the saved list back.
SAVED_KEYCHAINS=()
SEARCH_LIST_SAVED=0

read_keychain_search_list() {
  local current line
  local -a chains=()
  current="$(/usr/bin/security list-keychains -d user)"
  while IFS= read -r line; do
    line="${line#"${line%%[![:space:]]*}"}"
    line="${line%"${line##*[![:space:]]}"}"
    line="${line#\"}"
    line="${line%\"}"
    [[ -z "$line" ]] && continue
    [[ "$line" == /* && "$line" != *\"* ]] || return 1
    chains+=("$line")
  done <<<"$current"
  SAVED_KEYCHAINS=("${chains[@]}")
}

use_only_signing_keychain() {
  read_keychain_search_list || {
    echo "refusing to change the keychain search list because it could not be read" >&2
    exit 1
  }
  SEARCH_LIST_SAVED=1
  /usr/bin/security list-keychains -d user -s "$SIGNING_KEYCHAIN"
}

restore_keychain_search_list() {
  if [[ "$SEARCH_LIST_SAVED" -eq 1 ]]; then
    /usr/bin/security list-keychains -d user -s "${SAVED_KEYCHAINS[@]}"
    SEARCH_LIST_SAVED=0
  fi
}
trap restore_keychain_search_list EXIT

ensure_stable_identity() {
  if [[ -n "$DEVELOPMENT_TEAM" ]]; then
    if ! /usr/bin/security find-identity -v -p codesigning | /usr/bin/grep -F "\"${SIGN_IDENTITY}\"" >/dev/null; then
      echo "code signing identity not found: ${SIGN_IDENTITY}" >&2
      exit 1
    fi
    return 0
  fi
  /bin/mkdir -p "$SIGNING_DIR"
  /bin/chmod 700 "$SIGNING_DIR"
  if [[ ! -f "$SIGNING_PASSWORD_FILE" ]]; then
    /usr/bin/openssl rand -base64 24 >"$SIGNING_PASSWORD_FILE"
    /bin/chmod 600 "$SIGNING_PASSWORD_FILE"
  fi
  local pass
  pass="$(<"$SIGNING_PASSWORD_FILE")"
  if [[ ! -f "$SIGNING_P12" ]]; then
    local tmp
    tmp="$(/usr/bin/mktemp -d)"
    /usr/bin/openssl req -new -newkey rsa:2048 -nodes \
      -keyout "$tmp/key.pem" -out "$tmp/csr.pem" \
      -subj "/CN=${SIGN_IDENTITY}/O=StoryMentor"
    /usr/bin/openssl x509 -req -days 3650 -in "$tmp/csr.pem" -signkey "$tmp/key.pem" \
      -out "$tmp/cert.pem" \
      -extfile <(printf 'basicConstraints=CA:FALSE\nkeyUsage=digitalSignature\nextendedKeyUsage=codeSigning\n')
    /usr/bin/openssl pkcs12 -export -inkey "$tmp/key.pem" -in "$tmp/cert.pem" \
      -out "$SIGNING_P12" -passout "pass:${pass}" -name "$SIGN_IDENTITY" \
      -keypbe PBE-SHA1-3DES -certpbe PBE-SHA1-3DES -macalg sha1
    /bin/rm -rf "$tmp"
    /bin/chmod 600 "$SIGNING_P12"
  fi
  if [[ ! -f "$SIGNING_KEYCHAIN" ]]; then
    /usr/bin/security create-keychain -p "$pass" "$SIGNING_KEYCHAIN"
    /usr/bin/security set-keychain-settings "$SIGNING_KEYCHAIN"
  fi
  /usr/bin/security unlock-keychain -p "$pass" "$SIGNING_KEYCHAIN"
  /usr/bin/security set-keychain-settings -t 3600 "$SIGNING_KEYCHAIN"
  if ! /usr/bin/security find-identity "$SIGNING_KEYCHAIN" | /usr/bin/grep -F "\"${SIGN_IDENTITY}\"" >/dev/null; then
    /usr/bin/security import "$SIGNING_P12" -k "$SIGNING_KEYCHAIN" -P "$pass" -A \
      -T /usr/bin/codesign -T /usr/bin/security
  fi
  # Authorize codesign for this keychain only. Do not touch the login keychain.
  /usr/bin/security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$pass" "$SIGNING_KEYCHAIN" >/dev/null
  if ! /usr/bin/security find-identity "$SIGNING_KEYCHAIN" | /usr/bin/grep -F "\"${SIGN_IDENTITY}\"" >/dev/null; then
    echo "failed to install stable signing identity: ${SIGN_IDENTITY}" >&2
    exit 1
  fi
  SIGNING_HASH="$(/usr/bin/security find-certificate -c "$SIGN_IDENTITY" -Z "$SIGNING_KEYCHAIN" | /usr/bin/awk '/SHA-1 hash:/{print $3; exit}')"
  if [[ -z "$SIGNING_HASH" ]]; then
    echo "stable signing certificate hash missing" >&2
    exit 1
  fi
  # xcodebuild splits OTHER_CODE_SIGN_FLAGS on spaces. This symlink is the same file.
  /bin/mkdir -p "$HOME/Library/StoryMentor"
  /bin/ln -sfn "$SIGNING_KEYCHAIN" "$SIGNING_KEYCHAIN_LINK"
}

ensure_stable_identity

SIGN_SETTINGS=(
  CODE_SIGNING_ALLOWED=YES
  CODE_SIGNING_REQUIRED=YES
)
if [[ -n "$DEVELOPMENT_TEAM" ]]; then
  SIGN_SETTINGS+=(
    CODE_SIGN_STYLE=Automatic
    "DEVELOPMENT_TEAM=${DEVELOPMENT_TEAM}"
    "CODE_SIGN_IDENTITY=${SIGN_IDENTITY}"
  )
else
  # Xcode only signs with identities that Security marks valid. This Mac has
  # no Apple Development certificate, so the local identity stays untrusted
  # and Xcode will not use it. The build is ad-hoc; resign_built_app replaces
  # that signature with the stable certificate before anything is installed.
  SIGN_SETTINGS+=(
    CODE_SIGN_STYLE=Manual
    "CODE_SIGN_IDENTITY=-"
    "OTHER_CODE_SIGN_FLAGS=--keychain ${SIGNING_KEYCHAIN_LINK}"
  )
fi

resign_built_app() {
  local pass ents
  pass="$(<"$SIGNING_PASSWORD_FILE")"
  /usr/bin/security unlock-keychain -p "$pass" "$SIGNING_KEYCHAIN"
  ents="$(/usr/bin/mktemp)"
  if ! /usr/bin/codesign -d --entitlements :- "$BUILT_APP" >"$ents" 2>/dev/null \
      || ! /usr/bin/grep -q "<plist" "$ents"; then
    /bin/cp "$ROOT_DIR/StoryMentor/编剧台.entitlements" "$ents"
  fi
  /usr/bin/codesign --force --sign "$SIGNING_HASH" \
    --keychain "$SIGNING_KEYCHAIN" \
    --options runtime \
    --timestamp=none \
    --entitlements "$ents" \
    "$BUILT_APP"
  /bin/rm -f "$ents"
}

if [[ -z "$DEVELOPMENT_TEAM" ]]; then
  use_only_signing_keychain
fi
xcodebuild \
  -project "$ROOT_DIR/$PROJECT_NAME" \
  -scheme "$SCHEME_NAME" \
  -configuration "$CONFIGURATION" \
  -derivedDataPath "$DERIVED_DATA" \
  "${SIGN_SETTINGS[@]}" \
  "${BUILD_ACTIONS[@]}"

if [[ ! -d "$BUILT_APP" ]]; then
  echo "build succeeded but app bundle is missing: $BUILT_APP" >&2
  exit 1
fi

BUILT_BUNDLE_ID="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$BUILT_APP/Contents/Info.plist")"
if [[ "$BUILT_BUNDLE_ID" != "$BUNDLE_ID" ]]; then
  echo "refusing to install unexpected bundle id: $BUILT_BUNDLE_ID" >&2
  exit 1
fi

if [[ -z "$DEVELOPMENT_TEAM" ]]; then
  resign_built_app
else
  /usr/bin/codesign --force --sign "$SIGN_IDENTITY" --options runtime --timestamp=none \
    --entitlements "$ROOT_DIR/StoryMentor/编剧台.entitlements" "$BUILT_APP"
fi

SIGNATURE_INFO="$(/usr/bin/codesign -dv --verbose=4 "$BUILT_APP" 2>&1 || true)"
if /usr/bin/grep -q "Signature=adhoc" <<<"$SIGNATURE_INFO"; then
  echo "refusing to install an ad-hoc signature" >&2
  exit 1
fi
SIGNED_AUTHORITY="$(/usr/bin/awk -F= '/^Authority=/{print $2; exit}' <<<"$SIGNATURE_INFO")"
if [[ "$SIGNED_AUTHORITY" != "$SIGN_IDENTITY" ]]; then
  echo "refusing to install unexpected signing identity: ${SIGNED_AUTHORITY:-missing}" >&2
  exit 1
fi
if [[ -n "$DEVELOPMENT_TEAM" ]]; then
  SIGNED_TEAM="$(/usr/bin/awk -F= '/^TeamIdentifier=/{print $2; exit}' <<<"$SIGNATURE_INFO")"
  if [[ "$SIGNED_TEAM" != "$DEVELOPMENT_TEAM" ]]; then
    echo "refusing to install unexpected Team ID: ${SIGNED_TEAM:-missing}" >&2
    exit 1
  fi
fi
echo "signed ${APP_NAME} with ${SIGNED_AUTHORITY}"
restore_keychain_search_list

quit_existing_app() {
  # Bundle ID is unchanged, so a renamed executable is still the same app.
  /usr/bin/osascript -e "tell application id \"$BUNDLE_ID\" to quit" >/dev/null 2>&1 || true
  /usr/bin/osascript -e "tell application \"$APP_NAME\" to quit" >/dev/null 2>&1 || true
  if ! pgrep -x "$APP_NAME" >/dev/null 2>&1 && ! pgrep -x StoryMentor >/dev/null 2>&1; then return 0; fi
  for _ in {1..20}; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || pgrep -x StoryMentor >/dev/null 2>&1 || return 0
    sleep 0.25
  done
  while read -r pid; do
    [[ -n "$pid" ]] && kill -TERM "$pid" >/dev/null 2>&1 || true
  done < <(pgrep -x "$APP_NAME"; pgrep -x StoryMentor || true)
  for _ in {1..20}; do
    pgrep -x "$APP_NAME" >/dev/null 2>&1 || pgrep -x StoryMentor >/dev/null 2>&1 || return 0
    sleep 0.25
  done
  while read -r pid; do
    [[ -n "$pid" ]] && kill -KILL "$pid" >/dev/null 2>&1 || true
  done < <(pgrep -x "$APP_NAME"; pgrep -x StoryMentor || true)
}

open_app() {
  /usr/bin/open -n "$RUN_APP"
}

verify_process() {
  for _ in {1..80}; do
    while read -r pid; do
      [[ -n "$pid" ]] || continue
      binary="$(/usr/sbin/lsof -a -p "$pid" -d txt -Fn 2>/dev/null | sed -n 's/^n//p' | head -1)"
      # lsof octal-escapes non-ASCII path bytes (e.g. \xe5\x89...), so decode
      # before comparing with the UTF-8 app path.
      binary="$(printf '%b' "$binary")"
      [[ "$binary" == "$APP_BINARY" ]] && return 0
    done < <(pgrep -x "$APP_NAME" || true)
    sleep 0.25
  done
  echo "$APP_NAME did not launch" >&2
  return 1
}

if [[ "$INSTALL_TO_APPLICATIONS" -eq 0 ]]; then
  /usr/bin/codesign --verify --deep --strict "$BUILT_APP"
  echo "built $CONFIGURATION app at $BUILT_APP (incremental development build; no installation)"
  quit_existing_app
  if [[ "$MODE" == debug ]]; then
    exec lldb -- "$APP_BINARY"
  fi
  open_app
  verify_process
  case "$MODE" in
    logs) /usr/bin/log stream --info --style compact --predicate "process == \"$APP_NAME\"" ;;
    telemetry) /usr/bin/log stream --info --style compact --predicate "subsystem == \"$BUNDLE_ID\"" ;;
  esac
  exit 0
fi

# Build and codesign before touching the running or installed application.
if [[ ! -d "$INSTALLED_APP" && -d "$BACKUP_APP" ]]; then
  /bin/mv "$BACKUP_APP" "$INSTALLED_APP"
fi
/bin/rm -rf "$STAGED_APP"
/usr/bin/ditto "$BUILT_APP" "$STAGED_APP"
/usr/bin/codesign --verify --deep --strict "$STAGED_APP"

# The method library (RAG) was removed. Drop the adapters older builds
# installed here; the app no longer runs them.
APP_SCRIPTS_DIR="$HOME/Library/Application Scripts/$BUNDLE_ID"
/bin/rm -f "$APP_SCRIPTS_DIR/ScriptCore-RAG.sh" "$APP_SCRIPTS_DIR/ScriptCore-Library.sh"
/bin/rm -rf "$APP_SCRIPTS_DIR/ScriptCore-Library"

# Install the user-owned Gemini web adapter alongside the app.
"$ROOT_DIR/script/install_gemini_web.sh"
"$ROOT_DIR/script/install_browser_web.sh"

# Give this app a chance to save, then terminate only this app if it does not
# exit promptly.  This runs after a successful build so a failed build leaves
# the user's currently installed version untouched.
quit_existing_app
/bin/rm -rf "$BACKUP_APP"
if [[ -d "$INSTALLED_APP" ]]; then
  /bin/mv "$INSTALLED_APP" "$BACKUP_APP"
fi
if ! /bin/mv "$STAGED_APP" "$INSTALLED_APP"; then
  if [[ -d "$BACKUP_APP" && ! -d "$INSTALLED_APP" ]]; then
    /bin/mv "$BACKUP_APP" "$INSTALLED_APP"
  fi
  exit 1
fi

INSTALLED_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$INSTALLED_APP/Contents/Info.plist")"
INSTALLED_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$INSTALLED_APP/Contents/Info.plist")"
echo "installed $APP_NAME $INSTALLED_VERSION ($INSTALLED_BUILD) at $INSTALLED_APP"

restore_previous() {
  echo "launch verification failed; restoring $BACKUP_APP" >&2
  /bin/rm -rf "$INSTALLED_APP"
  if [[ -d "$BACKUP_APP" ]]; then /bin/mv "$BACKUP_APP" "$INSTALLED_APP"; fi
}

finalize_install() {
  /bin/rm -rf "$BACKUP_APP" "$STAGED_APP"
  while IFS= read -r -d '' app; do
    [[ "$app" == "$BUILT_APP" || "$app" == "$ROOT_DIR/.build/StoryMentorRun-Debug/Build/Products/Debug/$APP_NAME.app" ]] && continue
    /bin/rm -rf "$app"
  done < <(/usr/bin/find "$ROOT_DIR/.build" -name "$APP_NAME.app" -type d -print0 2>/dev/null || true)
  if [[ -d "$HOME/Applications/$APP_NAME.app" && "$HOME/Applications/$APP_NAME.app" != "$INSTALLED_APP" ]]; then
    /bin/rm -rf "$HOME/Applications/$APP_NAME.app"
  fi
}

case "$MODE" in
  release)
    open_app
    if ! verify_process; then restore_previous; exit 1; fi
    finalize_install
    ;;
  install)
    finalize_install
    ;;
esac
