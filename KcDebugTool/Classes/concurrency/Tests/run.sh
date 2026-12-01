#!/bin/bash
set -euo pipefail
source_dir="$(cd "$(dirname "$0")/.." && pwd)"
build_dir="$(mktemp -d "${TMPDIR:-/tmp}/kc-concurrency-tests.XXXXXX")"
repo_dir="$(cd "$source_dir/../../.." && pwd)"
fishhook_dir="$repo_dir/Example/Pods/fishhook"
xcrun clang -c "$fishhook_dir/fishhook.c" -o "$build_dir/fishhook.o"
xcrun clang -DDEBUG=1 -fobjc-arc -fmodules -fmodules-cache-path="$build_dir/modules" \
  -I "$fishhook_dir" -Wall -Wextra -Werror -c "$source_dir/KcConcurrencyMonitor.m" -o "$build_dir/monitor.o"
xcrun clang -fobjc-arc -fmodules -fmodules-cache-path="$build_dir/modules" \
  -Wall -Wextra -Werror -c "$source_dir/Tests/HookSmoke.m" -o "$build_dir/smoke.o"
xcrun swiftc -parse-as-library -module-cache-path "$build_dir/swift-modules" \
  -import-objc-header "$source_dir/Tests/Bridge.h" \
  "$source_dir/Tests/RuntimeTests.swift" "$build_dir/monitor.o" "$build_dir/smoke.o" "$build_dir/fishhook.o" -o "$build_dir/tests"
"$build_dir/tests"
for mode in conflict release; do
  defines=(-DDEBUG=0)
  if [[ "$mode" == conflict ]]; then defines=(-DDEBUG=1 -DKC_CONCURRENCY_DISABLE_AUTOSTART=1); fi
  xcrun clang "${defines[@]}" -fobjc-arc -fmodules -fmodules-cache-path="$build_dir/modules" \
    -I "$fishhook_dir" -Wall -Wextra -Werror -Wno-unused-function -framework Foundation \
    "$source_dir/KcConcurrencyMonitor.m" "$source_dir/Tests/StartupTests.m" "$build_dir/fishhook.o" -o "$build_dir/$mode"
  "$build_dir/$mode"
done
