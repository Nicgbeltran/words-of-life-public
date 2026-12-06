#!/bin/bash
# tests-ran.sh RESULT [NAME]: fail when a test run executed no tests.
#
# RESULT is the run's .xcresult bundle or its xcodebuild log. A test class added after the last
# `xcodegen generate` isn't in the project, so `-only-testing:` it runs "Executed 0 tests" and
# xcodebuild exits 0: it reads as a pass (lane S1, 2026-10-24; SystemExtensionsUITests,
# 2026-11-01). So does a misspelt or renamed class or method. Run this after every xcodebuild test
# with -only-testing; release-gate.sh runs it on each of its runs.
#
# Exits 0 when at least one test ran, 1 when none did (with a line naming NAME), and 2 when RESULT
# can't be read (no bundle or log: the run itself failed, which its own check reports).
set -u
result="${1:?usage: tests-ran.sh RESULT.xcresult|RESULT.log [NAME]}"
name="${2:-$(basename "$result")}"

if [ -d "$result" ]; then
    ran="$(xcrun xcresulttool get test-results summary --path "$result" --compact 2>/dev/null | python3 -c '
import json, sys
try:
    s = json.load(sys.stdin)
except Exception:
    sys.exit(0)
print(sum(int(s.get(k) or 0) for k in ("passedTests", "failedTests", "skippedTests", "expectedFailures")))')"
elif [ -f "$result" ]; then
    # xcodebuild prints "Executed N tests" for each suite and for all of them; none, or only zeros,
    # means no test ran. A log with no such line at all is a run that never got to testing.
    counts="$(grep -o -E 'Executed [0-9]+ tests?' "$result" | grep -o -E '[0-9]+')"
    if [ -z "$counts" ]; then ran=""; else ran="$(sort -n <<< "$counts" | tail -1)"; fi
else
    ran=""
fi

if [ -z "$ran" ]; then
    echo "tests-ran: couldn't read how many tests $name ran from $result" >&2
    exit 2
fi
if [ "$ran" -eq 0 ]; then
    echo "NO TESTS RAN: $name executed 0 tests. Its class or method isn't in the built project: run \`xcodegen generate\` in native/ (and check the name), then build and run it again." >&2
    exit 1
fi
exit 0
