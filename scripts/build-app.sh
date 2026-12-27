#!/bin/zsh
# Builds FilmSim.app (release) into ./build/
set -euo pipefail
cd "$(dirname "$0")/.."

# Version comes from the release tag in CI (VERSION=0.2 BUILD=14); local builds are 0.0 (dev).
VERSION="${VERSION:-0.0}"
BUILD="${BUILD:-1}"

swift build -c release --product FilmSim
swift build -c release --product filmsim-cli
BIN=$(swift build -c release --show-bin-path)

APP=build/FilmSim.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$APP/Contents/Frameworks"
cp "$BIN/FilmSim" "$APP/Contents/MacOS/FilmSim"
# Sparkle (auto-update) framework, found next to the executable via the rpath.
ditto "$BIN/Sparkle.framework" "$APP/Contents/Frameworks/Sparkle.framework"
install_name_tool -add_rpath "@executable_path/../Frameworks" "$APP/Contents/MacOS/FilmSim" 2>/dev/null || true
cp "$BIN/filmsim-cli" build/filmsim-cli
# RGB → spectrum table: slow to calculate, so it's done here instead of at every launch.
"$BIN/filmsim-cli" spectrum-table "$APP/Contents/Resources/SpectralUpsampler.table"
cp "$APP/Contents/Resources/SpectralUpsampler.table" build/SpectralUpsampler.table

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>FilmSim</string>
  <key>CFBundleDisplayName</key><string>FilmSim</string>
  <key>CFBundleIdentifier</key><string>local.filmsim.FilmSim</string>
  <key>CFBundleVersion</key><string>$BUILD</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>SUFeedURL</key><string>https://raw.githubusercontent.com/Salopian15/FilmSimMac/main/appcast.xml</string>
  <key>SUPublicEDKey</key><string>3Vo6TvYn5nvppatBFHovHvHi/OjE/H7oFB+vseCQrnM=</string>
  <key>SUEnableAutomaticChecks</key><true/>
  <key>CFBundleExecutable</key><string>FilmSim</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>UIDesignRequiresCompatibility</key><true/>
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

# Ad-hoc signature (no Apple Developer ID). Updates are verified with the Sparkle EdDSA key instead.
xattr -cr "$APP"
# Hardened runtime blocks code injection into the app. An ad-hoc signature has no team ID, so library
# validation has to be off or the app can't load Sparkle.framework.
codesign --force --deep --options runtime --sign - "$APP/Contents/Frameworks/Sparkle.framework"
codesign --force --options runtime --entitlements scripts/FilmSim.entitlements --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP and build/filmsim-cli"
