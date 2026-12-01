#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/kc-memory-snapshots.XXXXXX")"
xcrun swiftc -module-cache-path "$build_dir/modules" \
  "$source_dir/Sources/MemoryGraphCore.swift" "$source_dir/Sources/MemorySnapshot.swift" \
  "$source_dir/Sources/MemorySnapshotCapture.swift" "$source_dir/Tests/SnapshotTests.swift" -o "$build_dir/tests"
"$build_dir/tests"
