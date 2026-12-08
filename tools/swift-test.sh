#!/bin/bash
# Runs `swift test` for one package with Command Line Tools only (no Xcode), one build at a time.
# The Swift Testing framework lives outside the default search path there.
# Usage: tools/swift-test.sh Packages/WEKit [extra swift test arguments]
#
# Cross-import overlays are switched off because the Command Line Tools ship
# _Testing_Foundation.framework without its Modules folder (a dangling symbolic link), so a test
# file that imports both Testing and Foundation fails with "no such module '_Testing_Foundation'".
# Without the overlay only the Foundation conveniences of Testing are missing (for example
# attaching Data to a test); #expect, #require and Foundation itself work as usual.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PKG="${1:?usage: tools/swift-test.sh <package dir> [args]}"
shift || true
FW="$(xcode-select -p)/Library/Developer/Frameworks"
cd "$ROOT/$PKG" 2>/dev/null || cd "$PKG"
exec "$ROOT/tools/with-build-lock.sh" swift test -j 2 \
  -Xswiftc -F -Xswiftc "$FW" \
  -Xlinker -F -Xlinker "$FW" \
  -Xlinker -rpath -Xlinker "$FW" \
  -Xswiftc -Xfrontend -Xswiftc -disable-cross-import-overlays \
  "$@"
