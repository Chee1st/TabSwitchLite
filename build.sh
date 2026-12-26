#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p Build/TabSwitchLite.app/Contents/MacOS Build/TabSwitchLite.app/Contents/Resources Build/TabSwitchLite.iconset
# Preserve the approved icon natively in future bundles, rather than modifying Finder metadata after signing.
swift Assets/render-icon.swift Build/TabSwitchLite-icon.png
for size in 16 32 128 256 512; do
  sips -z "$size" "$size" Build/TabSwitchLite-icon.png --out "Build/TabSwitchLite.iconset/icon_${size}x${size}.png" >/dev/null
  double=$((size*2))
  sips -z "$double" "$double" Build/TabSwitchLite-icon.png --out "Build/TabSwitchLite.iconset/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns Build/TabSwitchLite.iconset -o Build/TabSwitchLite.app/Contents/Resources/TabSwitchLite.icns
clang -O2 -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices Sources/main.m Sources/WindowRestore.m -o Build/TabSwitchLite.app/Contents/MacOS/TabSwitchLite
cat > Build/TabSwitchLite.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.tabswitchlite.TabSwitchLite</string>
<key>CFBundleExecutable</key><string>TabSwitchLite</string>
<key>CFBundleName</key><string>TabSwitch Lite</string>
<key>CFBundleDisplayName</key><string>TabSwitch Lite</string>
<key>CFBundleIconFile</key><string>TabSwitchLite.icns</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4.0</string>
<key>CFBundleVersion</key><string>15</string>
<key>LSUIElement</key><true/>
<key>LSMinimumSystemVersion</key><string>13.0</string>
</dict></plist>
PLIST
# Contributors may specify a local signing identity explicitly. By default,
# the public source build uses ad-hoc signing and never reads private config.
signing_identity="${TABSWITCH_SIGN_IDENTITY:--}"
codesign --force --sign "$signing_identity" --identifier org.tabswitchlite.TabSwitchLite Build/TabSwitchLite.app
codesign --verify --strict Build/TabSwitchLite.app
Build/TabSwitchLite.app/Contents/MacOS/TabSwitchLite --self-test
