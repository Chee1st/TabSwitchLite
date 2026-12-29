#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p Build/WindowHarness.app/Contents/MacOS
cat > Build/WindowHarness.app/Contents/Info.plist <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>org.tabswitchlite.TabSwitchLite.WindowHarness</string>
<key>CFBundleExecutable</key><string>WindowHarness</string>
<key>CFBundleName</key><string>TabSwitch Test Windows</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string>
</dict></plist>
PLIST
clang -O2 -fobjc-arc -Wall -Wextra -Werror -framework Cocoa Tests/WindowHarness.m -o Build/WindowHarness.app/Contents/MacOS/WindowHarness
codesign --force --sign - Build/WindowHarness.app
clang -O2 -DTSL_TEST_DEBUG -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices Tests/WindowRestoreProbe.m Sources/WindowRestore.m -o Build/WindowRestoreProbe
harness="$PWD/Build/WindowHarness.app"; probe="$PWD/Build/WindowRestoreProbe"
pid=""
trap 'if [ -n "$pid" ]; then kill "$pid" 2>/dev/null || :; fi' EXIT
for fixture in all mixed none closed all:closed-only mixed:closed-only none:closed-only closed:closed-only; do
 mode="${fixture%%:*}"
 open -n -g "$harness" --args "$mode"
 for i in $(seq 1 30); do pid=$(pgrep -f "^$harness/Contents/MacOS/WindowHarness $mode$" | head -1 || true); [ -n "$pid" ] && break; sleep .1; done
 [ -n "$pid" ]
 case "$mode" in all) n=2;m=2;; mixed) n=2;m=1;; none|closed) n=0;m=0;; esac
 echo "case=$fixture"
 if [[ "$fixture" == *:closed-only ]]; then
   "$probe" "$pid" "$n" "$m" closed-only
 else
   "$probe" "$pid" "$n" "$m"
 fi
 kill "$pid" 2>/dev/null || :
 pid=""; sleep .25
done
