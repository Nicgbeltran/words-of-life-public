#!/bin/bash
# Syntax-checks every Swift file in native/ with `swiftc -parse` (no SDK needed), for sessions
# without Xcode, such as a Linux cloud container (decision 80: the redesign was written there).
# It catches what a slip of the keyboard breaks (braces, quotes, a stray token), not types or
# APIs: SwiftUI, SwiftData and AppKit aren't on Linux, so only a Mac build checks those.
#
#   bash native/tools/parse-check.sh            # every file
#   bash native/tools/parse-check.sh FILE...    # just these
#
# Swift for Linux: https://www.swift.org/install/linux/ (a release's tarball, unpacked anywhere);
# set SWIFTC to its usr/bin/swiftc if it isn't on the PATH.
set -euo pipefail
cd "$(dirname "$0")/.."
SWIFTC="${SWIFTC:-$(command -v swiftc || true)}"
if [ -z "$SWIFTC" ]; then
    echo "No swiftc: install Swift (https://www.swift.org/install/) or set SWIFTC" >&2
    exit 2
fi
if [ $# -gt 0 ]; then
    files=("$@")
else
    files=()
    while IFS= read -r f; do files+=("$f"); done < <(find WordsOfLife Tests UITests -name '*.swift' | sort)
fi
status=0
for ((i = 0; i < ${#files[@]}; i += 40)); do
    "$SWIFTC" -parse "${files[@]:i:40}" || status=1
done
[ $status -eq 0 ] && echo "parse-check: ${#files[@]} files parse"
exit $status
