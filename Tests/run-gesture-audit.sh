#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /tmp/tab-switch-audit.XXXXXX)"
trap 'rm -rf "$work"' EXIT
clang -O2 -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices Tests/GestureAudit.m Sources/WindowRestore.m -o "$work/gesture-audit"
"$work/gesture-audit"
