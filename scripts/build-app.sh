#!/bin/zsh
# Builds FilmSim.app (release) into ./build/
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release --product FilmSim
swift build -c release --product filmsim-cli
BIN=$(swift build -c release --show-bin-path)

APP=build/FilmSim.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/FilmSim" "$APP/Contents/MacOS/FilmSim"
cp "$BIN/filmsim-cli" build/filmsim-cli

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>FilmSim</string>
  <key>CFBundleDisplayName</key><string>FilmSim</string>
  <key>CFBundleIdentifier</key><string>local.filmsim.FilmSim</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>CFBundleShortVersionString</key><string>0.1</string>
  <key>CFBundleExecutable</key><string>FilmSim</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>CFBundleDocumentTypes</key>
  <array>
    <dict>
      <key>CFBundleTypeName</key><string>Camera RAW</string>
      <key>CFBundleTypeRole</key><string>Viewer</string>
      <key>LSHandlerRank</key><string>Alternate</string>
      <key>LSItemContentTypes</key><array><string>public.camera-raw-image</string><string>public.image</string></array>
    </dict>
  </array>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP" >/dev/null
echo "Built $APP and build/filmsim-cli"
