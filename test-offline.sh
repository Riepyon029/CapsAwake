#!/bin/bash
set -euo pipefail
PROJECT_DIR="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$PROJECT_DIR/.build"
xcrun swiftc -swift-version 5 -parse-as-library \
  "$PROJECT_DIR/Sources/Shared/Protocol.swift" "$PROJECT_DIR/Tests/OfflineTests.swift" \
  -o "$PROJECT_DIR/.build/offline-tests"
# Deny only IP traffic for this test process; the Mac's Wi-Fi stays unchanged.
# Local Unix-domain communication with the installed helper remains available.
/usr/bin/sandbox-exec \
  -p '(version 1) (allow default) (deny network-outbound (remote ip "*:*"))' \
  "$PROJECT_DIR/.build/offline-tests"
