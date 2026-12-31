#!/bin/bash
# Build dist/TCG-Collector-<version>.dmg, and the same app beside it to run without installing.
# Usage: bash scripts/build-dmg.sh [version]
set -euo pipefail
cd "$(dirname "$0")/.."

version="${1:-0.0.0}"
name="TCG Collector"
dmg="dist/TCG-Collector-$version.dmg"

swift build -c release --product TCGCollector
bin="$(swift build -c release --show-bin-path)/TCGCollector"

# Put the app together outside the project. If the project is in a folder iCloud syncs, files
# there gain attributes that signing rejects.
staging="$(mktemp -d)"
trap 'rm -rf "$staging"' EXIT
app="$staging/$name.app"

# Today's card data goes inside the app, so it works offline from the first launch. So does the
# table that says which card a past price is for.
swift build -c release --product MakeCatalogue
"$(swift build -c release --show-bin-path)/MakeCatalogue" .build/catalogue

rm -rf dist
mkdir -p dist "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$bin" "$app/Contents/MacOS/TCGCollector"
cp Resources/AppIcon.icns Resources/Licences.txt .build/catalogue/catalogue.sqlite .build/catalogue/price-ids.bin "$app/Contents/Resources/"

cat > "$app/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key><string>TCGCollector</string>
    <key>CFBundleIconFile</key><string>AppIcon</string>
    <key>CFBundleIdentifier</key><string>io.github.diogofgm.tcg-collector</string>
    <key>CFBundleName</key><string>$name</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>$version</string>
    <key>CFBundleVersion</key><string>$version</string>
    <key>LSMinimumSystemVersion</key><string>15.0</string>
    <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST
plutil -lint "$app/Contents/Info.plist"

# Ad-hoc signature: enough to run on Apple silicon, but not notarized.
codesign --force --sign - "$app"
codesign --verify --strict "$app"

ditto "$app" "dist/$name.app"
ln -s /Applications "$staging/Applications"
hdiutil create -volname "$name" -srcfolder "$staging" -format ULFO -ov "$dmg"
echo "Built $dmg and dist/$name.app"
