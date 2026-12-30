#!/bin/bash
# Run the tests. Works with Xcode or with only its command line tools.
# Usage: bash scripts/test.sh [swift test options]
set -euo pipefail
cd "$(dirname "$0")/.."

flags=()
tools=/Library/Developer/CommandLineTools
if [[ "$(xcode-select -p)" == "$tools" ]]; then
    # The command line tools keep the test framework outside the default search path.
    frameworks="$tools/Library/Developer/Frameworks"
    flags=(-Xswiftc -F -Xswiftc "$frameworks"
           -Xlinker -F -Xlinker "$frameworks"
           -Xlinker -rpath -Xlinker "$frameworks"
           -Xlinker -rpath -Xlinker "$tools/Library/Developer/usr/lib")
fi
swift test ${flags[@]+"${flags[@]}"} "$@"
