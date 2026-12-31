#!/bin/bash
set -euo pipefail
# 使用当前 Xcode 随附的 SwiftSyntax，避免向 iOS Pod 引入主机依赖。
tool="$(cd "$(dirname "$0")" && pwd)"
swift="$(xcrun --find swift)"
host="$(dirname "$swift")/../lib/swift/host"
if [[ ! -d "$host/SwiftSyntax.swiftmodule" || ! -d "$host/SwiftParser.swiftmodule" ]]; then
    echo "当前 Xcode 缺少主机 SwiftSyntax / SwiftParser，请检查 DEVELOPER_DIR。" >&2
    exit 1
fi
export DYLD_LIBRARY_PATH="$host${DYLD_LIBRARY_PATH:+:$DYLD_LIBRARY_PATH}"
exec "$swift" -I "$host" -L "$host" -module-cache-path "${TMPDIR:-/tmp}/SwiftEvalGeneratorCache" "$tool/Generate.swift" "$@"
