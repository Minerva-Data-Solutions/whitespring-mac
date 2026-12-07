#!/bin/sh
# Runs the tests. With Xcode installed, `swift test` is enough; with only the Command Line Tools, Swift Testing lives
# in their Frameworks folder and XCTest is not there, so this points at it and turns XCTest off.
set -e
cd "$(dirname "$0")/.."
F=/Library/Developer/CommandLineTools/Library/Developer/Frameworks
if xcode-select -p | grep -q CommandLineTools && [ -d "$F/Testing.framework" ]; then
  exec swift test --disable-xctest --enable-swift-testing -Xswiftc -F -Xswiftc "$F" -Xlinker -F -Xlinker "$F" -Xlinker -rpath -Xlinker "$F" "$@"
fi
exec swift test "$@"
