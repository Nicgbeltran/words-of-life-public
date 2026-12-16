#!/bin/bash
# Try the iPad app by hand on a simulator, as the gate's hooks classes see it (docs/ipad-testing.md):
# an iPad Air 13-inch (M4) on iOS 26.5, the debug-hooks Release build (native/build/gate-hooks),
# NASB95 imported, a fresh scratch study on the Mac, the page-writing dump on, landscape.
#
#   native/tools/sim-try.sh up [demo]   make (or reuse) the simulator, install, launch; prints UDID and store
#   native/tools/sim-try.sh relaunch [demo]   a fresh study and launch on the same simulator
#   native/tools/sim-try.sh down        delete the simulator
#
# Then drive it with AXe (`axe describe-ui|tap|swipe --udid "$UDID"`), read "$STORE/page-writing.json"
# and the study (`sqlite3 "file:$STORE/Study.store?mode=ro"`). Build the app first:
#   xcodebuild -scheme WordsOfLifeUITests -configuration Release -destination 'generic/platform=iOS Simulator'
#     -derivedDataPath native/build/gate-hooks ONLY_ACTIVE_ARCH=YES ARCHS=arm64
#     'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG CLOUD_SYNC' build-for-testing   (under the shared lock)
set -euo pipefail
# One toolchain everywhere: the gate builds with this Xcode (release-gate.sh), whatever xcode-select says.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
STATE="$NATIVE/../.local/sim-try"
APP="$NATIVE/build/gate-hooks/Build/Products/Release-iphonesimulator/WordsOfLife.app"
NASB95="${WOL_GATE_NASB95:-$HOME/40 Notes 3.0 (obsidian)/01 Bible/NASB95}"
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
BUNDLE="$WOL_BUNDLE_ID"
mkdir -p "$STATE"
cmd="${1:-up}"; demo="${2:-wait}"

if [ "$cmd" = down ]; then
    [ -f "$STATE/udid" ] && xcrun simctl delete "$(cat "$STATE/udid")" && rm -f "$STATE/udid" && echo deleted
    exit 0
fi
[ -d "$APP" ] || { echo "no build at $APP (build it first)" >&2; exit 2; }

if [ "$cmd" = up ]; then
    if [ -f "$STATE/udid" ] && xcrun simctl list devices | grep -q "$(cat "$STATE/udid")"; then
        udid="$(cat "$STATE/udid")"
    else
        udid="$(xcrun simctl create "WOL try" com.apple.CoreSimulator.SimDeviceType.iPad-Air-13-inch-M4 com.apple.CoreSimulator.SimRuntime.iOS-26-5)"
        echo "$udid" > "$STATE/udid"
    fi
    xcrun simctl boot "$udid" 2>/dev/null || true
    timeout 300 xcrun simctl bootstatus "$udid" -b >/dev/null
    xcrun simctl spawn "$udid" launchctl setenv WOL_LOCAL_ONLY 1
fi
udid="$(cat "$STATE/udid")"
xcrun simctl terminate "$udid" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl uninstall "$udid" "$BUNDLE" >/dev/null 2>&1 || true
xcrun simctl install "$udid" "$APP"
container="$(xcrun simctl get_app_container "$udid" "$BUNDLE" data)"
mkdir -p "$container/Documents/Import"
cp -cR "$NASB95" "$container/Documents/Import/"
store="$STATE/store"
rm -rf "$store"; mkdir -p "$store"
xcrun devicectl device orientation set --device "$udid" landscapeLeft >/dev/null
SIMCTL_CHILD_WOL_STORE_DIR="$store" SIMCTL_CHILD_WOL_DEMO_PLACE="Romans 8" SIMCTL_CHILD_WOL_DEMO="$demo" \
SIMCTL_CHILD_WOL_REFERENCE_SYNC=0 SIMCTL_CHILD_WOL_PAGE_WRITING_DUMP="$store/page-writing.json" \
SIMCTL_CHILD_WOL_WRITING_MARGIN=note SIMCTL_CHILD_WOL_TYPEFACE=charter SIMCTL_CHILD_WOL_SPACING=book \
SIMCTL_CHILD_WOL_MEASURE=book SIMCTL_CHILD_WOL_APPEARANCE=white SIMCTL_CHILD_WOL_LOCAL_ONLY=1 \
    xcrun simctl launch "$udid" "$BUNDLE" -besideOpen NO -fontSize 20 "-unsavedNote:$store" "" >/dev/null
# Ready once the dump shows the lane.
for _ in $(seq 1 90); do
    python3 -c "import json,sys; sys.exit(0 if json.load(open('$store/page-writing.json')).get('lane') else 1)" 2>/dev/null && break
    sleep 2
done
echo "UDID=$udid"
echo "STORE=$store"
