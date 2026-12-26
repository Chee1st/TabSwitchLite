#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d /tmp/tab-switch-extra.XXXXXX)"
trap 'rm -rf "$work"' EXIT
clang -O2 -fobjc-arc -Wall -Wextra -Werror -framework Cocoa -framework ApplicationServices Tests/ShortcutAudit.m Sources/WindowRestore.m -o "$work/shortcut-audit"
"$work/shortcut-audit"
