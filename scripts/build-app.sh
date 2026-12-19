#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin_dir="$(swift build -c release --show-bin-path)"
build_id="$(date -u +%Y%m%dT%H%M%SZ)"
revision="$(git rev-parse --short=12 HEAD 2>/dev/null || printf 'unversioned')"
source_fingerprint="$(
  {
    shasum -a 256 Package.swift scripts/build-app.sh
    if command -v rg >/dev/null 2>&1; then
      rg --files macOS/PromptInjector macOS/CSQLite -g '*.swift' -g '*.json' -g '*.h' -g '*.modulemap' -g '*.svg' -g '*.png'
    else
      find macOS/PromptInjector macOS/CSQLite -type f \( -name '*.swift' -o -name '*.json' -o -name '*.h' -o -name '*.modulemap' -o -name '*.svg' -o -name '*.png' \)
    fi | LC_ALL=C sort | while IFS= read -r source_file; do shasum -a 256 "$source_file"; done
  } | shasum -a 256 | awk '{print $1}'
)"
# Keep the signed bundle outside File Provider managed Documents folders, which
# can attach FinderInfo to .app directories after signing and invalidate them.
app_dir="${PROMPT_INJECTOR_APP_OUTPUT:-$HOME/Library/Application Support/Prompt Injector/Build/Prompt Injector.app}"
if [ "${PROMPT_INJECTOR_REVIEW:-0}" = 1 ] && { [ -z "${PROMPT_INJECTOR_BUILD_DIR:-}" ] || [ -z "${PROMPT_INJECTOR_APP_OUTPUT:-}" ] || [ -e "$app_dir" ]; }; then
  echo 'A review build needs a separate build directory and a new app path.' >&2
  exit 1
fi
mkdir -p "$app_dir/Contents/MacOS" "$app_dir/Contents/Resources"
cp "$bin_dir/PromptInjector" "$app_dir/Contents/MacOS/PromptInjector"
rm -rf "$app_dir/Contents/Resources/PromptInjector_PromptInjector.bundle" "$app_dir/Contents/MacOS/PromptInjector_PromptInjector.bundle"
resources="$bin_dir/PromptInjector_PromptInjector.bundle"
if [ -d "$resources/Contents/Resources" ]; then
  resources="$resources/Contents/Resources"
fi
cp "$resources/prompts.json" "$app_dir/Contents/Resources/"
rm -rf "$app_dir/Contents/Resources/Design"
cp -R "$resources/Design" "$app_dir/Contents/Resources/Design"
build_dir="${PROMPT_INJECTOR_BUILD_DIR:-$PWD/build}"
iconset="$build_dir/AppIcon.iconset"
mkdir -p "$iconset"
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" "$app_dir/Contents/Resources/Design/AppIcon.png" --out "$iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size * 2))
  sips -z "$double" "$double" "$app_dir/Contents/Resources/Design/AppIcon.png" --out "$iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$iconset" -o "$app_dir/Contents/Resources/AppIcon.icns"
cat > "$app_dir/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.promptinjector.local</string>
<key>CFBundleName</key><string>Prompt Injector</string>
<key>CFBundleDisplayName</key><string>Prompt Injector</string>
<key>CFBundleExecutable</key><string>PromptInjector</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.8.1</string>
<key>CFBundleVersion</key><string>13</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
<key>NSMicrophoneUsageDescription</key><string>点击麦克风后，录音会实时传给阿里云百炼转写。实时识别失败时，确认后会上传完整录音重试。</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
/usr/libexec/PlistBuddy -c "Add :PIBuildID string $build_id" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :PISourceFingerprint string $source_fingerprint" "$app_dir/Contents/Info.plist"
/usr/libexec/PlistBuddy -c "Add :PIRevision string $revision" "$app_dir/Contents/Info.plist"
xattr -dr com.apple.FinderInfo "$app_dir" 2>/dev/null || true
xattr -dr com.apple.ResourceFork "$app_dir" 2>/dev/null || true
if [ "${PROMPT_INJECTOR_REVIEW:-0}" = 1 ]; then
  /usr/libexec/PlistBuddy -c 'Add :PIReview bool true' "$app_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIdentifier com.promptinjector.local.review.$build_id" "$app_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleDisplayName Prompt Injector Review · UI' "$app_dir/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c 'Set :CFBundleName Prompt Injector Review · UI' "$app_dir/Contents/Info.plist"
fi
signing_identity="${PROMPT_INJECTOR_SIGN_IDENTITY:-}"
if [ -z "$signing_identity" ]; then
  identities=($(security find-identity -v -p codesigning | awk 'length($2) == 40 && $2 ~ /^[0-9A-F]+$/ { print $2 }'))
  if [ "${#identities[@]}" -eq 1 ]; then
    signing_identity="${identities[0]}"
  else
    printf 'Set PROMPT_INJECTOR_SIGN_IDENTITY to a valid signing identity; ad-hoc signing requires renewed Accessibility permission after builds.\n' >&2
    signing_identity="-"
  fi
fi
codesign --force --sign "$signing_identity" "$app_dir"
codesign --verify --strict "$app_dir"
project_app="$PWD/build/Prompt Injector.app"
cat > "$build_dir/build-info.json" <<META
{"version":"0.8.1","buildID":"$build_id","sourceFingerprint":"$source_fingerprint","revision":"$revision"}
META
if [ "${PROMPT_INJECTOR_REVIEW:-0}" != 1 ] && [ -z "${PROMPT_INJECTOR_BUILD_DIR:-}" ] && [ "$app_dir" != "$project_app" ]; then
  if [ -d "$project_app" ] && [ ! -L "$project_app" ]; then
    bundle_id=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$project_app/Contents/Info.plist")
    if [ "$bundle_id" != "com.promptinjector.local" ]; then
      printf 'Refusing to replace an unrelated app: %s\n' "$project_app" >&2
      exit 1
    fi
    rm -rf "$project_app"
  fi
  ln -sfn "$app_dir" "$project_app"
fi
printf '%s\n' "$app_dir"
