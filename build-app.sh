#!/bin/bash
# Builds Lad.app and puts it into ~/Applications. Usage: ./build-app.sh [--open | --only-build]
set -euo pipefail
cd "$(dirname "$0")"
name="Lad"
# `ARCHS="arm64 x86_64"` makes an app for both kinds of Mac.
arch=()
for one in ${ARCHS:-}; do arch+=(--arch "$one"); done
swift build -c release -j "${JOBS:-2}" ${arch[@]+"${arch[@]}"}
products="$(swift build -c release ${arch[@]+"${arch[@]}"} --show-bin-path)"
app="build/$name.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$products/Lad" "$app/Contents/MacOS/Lad"
# Sparkle installs the updates. Its services for sandboxed apps are not needed here.
sparkle="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/Frameworks"
ditto "$products/Sparkle.framework" "$sparkle"
rm -rf "$sparkle/XPCServices" "$sparkle/Versions/B/XPCServices"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$app/Contents/MacOS/Lad"
cp -R Resources/icons "$app/Contents/Resources/icons"
cp NOTICE "$app/Contents/Resources/NOTICE"
cp Resources/AppIcon.icns "$app/Contents/Resources/AppIcon.icns"
# macOS learns the languages of the app from these folders. The texts themselves are in the code.
localized() {
  mkdir -p "$app/Contents/Resources/$1.lproj"
  printf 'CFBundleName = "%s";\nCFBundleDisplayName = "%s";\n' "$2" "$2" > "$app/Contents/Resources/$1.lproj/InfoPlist.strings"
}
localized en Lad
localized uk Лад
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.mikekorotych.lad</string>
<key>CFBundleName</key><string>Lad</string>
<key>CFBundleDisplayName</key><string>Lad</string>
<key>CFBundleExecutable</key><string>Lad</string>
<key>CFBundleIconFile</key><string>AppIcon</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1.1</string>
<key>CFBundleVersion</key><string>2</string>
<key>CFBundleDevelopmentRegion</key><string>en</string>
<key>LSHasLocalizedDisplayName</key><true/>
<key>LSMinimumSystemVersion</key><string>26.0</string>
<key>LSUIElement</key><true/>
<key>NSHighResolutionCapable</key><true/>
<key>NSAudioCaptureUsageDescription</key><string>Lad passes the sound of an app through itself to make it quieter. Nothing is recorded or sent.</string>
<key>NSAppleEventsUsageDescription</key><string>Lad controls YouTube Music in your Chrome.</string>
<key>NSBluetoothAlwaysUsageDescription</key><string>Lad shows your speakers and headphones and connects them.</string>
<key>SUFeedURL</key><string>https://github.com/MikeKorotych/lad/releases/latest/download/appcast.xml</string>
<key>SUPublicEDKey</key><string>d2bJ2ywC46zbBW0OXlBXaZVmezScIViOMEzckPeySGk=</string>
<key>SUEnableAutomaticChecks</key><false/>
<key>SUVerifyUpdateBeforeExtraction</key><true/>
<key>SURequireSignedFeed</key><true/>
<key>SURequireFeedBundleIdentifier</key><true/>
<key>LSApplicationCategoryType</key><string>public.app-category.utilities</string>
</dict></plist>
PLIST
# With a real certificate every build is the same app for the Keychain, so it does not ask about the keys again.
certificate() { security find-identity -v -p codesigning | grep "$1" | head -1 | sed -E 's/.*"([^"]+)".*/\1/' || true; }
identity="${SIGN_IDENTITY:-$(certificate 'Developer ID Application')}"
identity="${identity:-$(certificate 'Apple Development')}"
for part in "$sparkle/Versions/B/Autoupdate" "$sparkle/Versions/B/Updater.app" "$sparkle"; do
  codesign --force --options runtime "${TIMESTAMP:---timestamp=none}" --sign "${identity:--}" "$part"
done
codesign --force --options runtime --entitlements Resources/Lad.entitlements "${TIMESTAMP:---timestamp=none}" --sign "${identity:--}" "$app"
if [ "${1:-}" = "--only-build" ]; then exit 0; fi
installed="$HOME/Applications/$name.app"
mkdir -p "$HOME/Applications"
# Opened while the old copy is still quitting, the new one would not start.
# Asked to quit and not killed: it gives the music its volume back.
if pgrep -x Lad >/dev/null; then osascript -e 'tell application id "com.mikekorotych.lad" to quit' >/dev/null 2>&1 || pkill -x Lad || true; fi
for _ in 1 2 3 4 5 6 7 8 9 10; do pgrep -x Lad >/dev/null || break; sleep 0.3; done
rm -rf "$installed"
cp -R "$app" "$installed"
echo "$installed"
if [ "${1:-}" = "--open" ]; then open "$installed" || { sleep 1; open "$installed"; }; fi
