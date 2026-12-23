#!/bin/bash
# Run against a Debug build using Xcode's ENABLE_DEBUG_DYLIB and ENABLE_TESTABILITY.
# Usage: Tests/run-checks.sh <DerivedData directory> [<SourcePackages directory>]
set -euo pipefail
derived="${1:?Pass the DerivedData directory}"
packages="${2:-$derived/SourcePackages}"
products="$derived/Build/Products/Debug"
library="$products/FlashWhisper.app/Contents/MacOS"
includes="$packages/checkouts/FluidAudio/Sources"
checks="$(mktemp -d "${TMPDIR:-/tmp}/FlashWhisperChecks.XXXXXX")"
swiftc -parse-as-library -module-cache-path "$derived/ModuleCache.noindex" \
    -I "$products" -I "$includes/MachTaskSelfWrapper/include" -I "$includes/FastClusterWrapper/include" \
    -Xlinker -rpath -Xlinker "$library" "$library/FlashWhisper.debug.dylib" \
    "$(dirname "$0")/FlashWhisperChecks.swift" "$(dirname "$0")/BenchmarkChecks.swift" -o "$checks/FlashWhisperChecks"
# The import pipeline and audio retention must never touch the user's Library.
HOME="$checks" CFFIXED_USER_HOME="$checks" "$checks/FlashWhisperChecks" "$checks"
