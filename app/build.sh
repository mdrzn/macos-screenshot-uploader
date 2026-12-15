#!/bin/bash
# Compila "Screenshot Uploader.app" (versione nativa). Serve solo Xcode Command Line Tools.
#   ./build.sh               per questo Mac
#   ./build.sh --universal   Apple Silicon + Intel, e crea ScreenshotUploader.zip
set -e
cd "$(dirname "$0")"
sdk=$(../sparkle.sh)
APP="Screenshot Uploader.app"
VERSION=$(cat ../VERSION)
rm -rf "$APP" build; mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build
BIN="$APP/Contents/MacOS/ScreenshotUploader"
compile() { xcrun swiftc -F "$sdk" -framework Sparkle -Xlinker -rpath -Xlinker '@executable_path/../Frameworks' -O -swift-version 5 -module-name ScreenshotUploader -target $1-apple-macos14.0 Sources/*.swift -o build/bin-$1; }
if [ "$1" = "--universal" ]; then
  compile arm64; compile x86_64
  lipo -create build/bin-arm64 build/bin-x86_64 -output "$BIN"
else
  compile "$(uname -m)"; cp "build/bin-$(uname -m)" "$BIN"
fi
[ -f Resources/AppIcon.icns ] && cp Resources/AppIcon.icns "$APP/Contents/Resources/"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>com.mdrzn.screenshot-uploader</string>
  <key>CFBundleName</key><string>Screenshot Uploader</string>
  <key>CFBundleExecutable</key><string>ScreenshotUploader</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>LSUIElement</key><true/>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHumanReadableCopyright</key><string>Made by mdrzn</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>SUFeedURL</key><string>https://github.com/mdrzn/macos-screenshot-uploader/releases/latest/download/appcast.xml</string>
  <key>SUPublicEDKey</key><string>DQkFYBgOyDL32nGQEVqGhqR9nk8CxBV7FGuYHUfiYNk=</string>
  <key>SURequireSignedFeed</key><true/>
  <key>SUVerifyUpdateBeforeExtraction</key><true/>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>SUAutomaticallyUpdate</key><true/>
  <key>SUScheduledCheckInterval</key><integer>86400</integer>
</dict></plist>
PLIST
mkdir -p "$APP/Contents/Frameworks"
ditto --noextattr --noqtn "$sdk/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
cp "$sdk/LICENSE" "$APP/Contents/Resources/Sparkle-LICENSE.txt"
codesign --force -s - "$APP"
codesign --verify --deep --strict "$APP"
rm -rf build
if [ "$1" = "--universal" ]; then
  rm -f ScreenshotUploader.zip; zip -qryX ScreenshotUploader.zip "$APP"
  echo "ok: $PWD/ScreenshotUploader.zip ($(lipo -archs "$BIN"))"
else
  echo "ok: $PWD/$APP"
fi
