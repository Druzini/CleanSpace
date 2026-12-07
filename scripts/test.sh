#!/usr/bin/env bash
# Runs the Swift Testing suite. With only Command Line Tools installed (no Xcode),
# SwiftPM can't find Testing.framework by itself, so point it there.
set -euo pipefail
cd "$(dirname "$0")/.."

D=/Library/Developer/CommandLineTools/Library/Developer
if [ -d "$D/Frameworks/Testing.framework" ] && ! xcode-select -p | grep -q Xcode.app; then
  exec swift test \
    -Xswiftc -F -Xswiftc "$D/Frameworks" \
    -Xlinker -F -Xlinker "$D/Frameworks" \
    -Xlinker -rpath -Xlinker "$D/Frameworks" \
    -Xlinker -rpath -Xlinker "$D/usr/lib" "$@"
fi
exec swift test "$@"
