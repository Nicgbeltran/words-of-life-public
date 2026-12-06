#!/bin/bash
# Puts a green build (one whose full release gate passed, kept by native/tools/release-gate.sh) on
# the Mac and the author's iPad at the same time, each after backing up its study: minutes, no build.
#
#   bash native/tools/release.sh [latest|<commit>] [--mac|--ipad] [--wait MINUTES] [--force]
#                                [--off-main "<why>"] [--timing-accepted "<why>"] [--full-accepted "<why>"]
#
# Mac: quits the app normally, backs up the study and preferences into the data home
# (before-<version>-<time>, counted), swaps the green app into ~/Applications, registers it with
# Launch Services (and unregisters the build copies, prune-launch-services.py), checks its
# signature, opens it in the background and counts the study again.
# iPad: waits (10 minutes by default) until it's paired with its tunnel up (devicectl's JSON, not
# the device list's wording), copies its study off file by file and checks it, installs over the
# old app (its data container kept), lists the installed version and opens it.
# A build older than the one installed is refused unless --force, and a build whose commit isn't
# on origin/main is refused unless --off-main says why (2026-10-17: three releases cut from an old
# release branch missed four ink-loss fixes already on main). A build on or after a commit whose
# timing step missed a limit (land.sh measures after the push; native/tools/timing-verdict.py) is
# refused until the miss is fixed, measured again or accepted with --timing-accepted "<why>":
# timing no longer holds a landing back, so this is where a slow build stops (lane gate-repair).
# The same for the full step (lane fast-lane): a build that landed at the gate's smoke or area tier
# has the rest of the gate run after the push, and a failure there holds every release from that
# build on until it is fixed, the full gate passes on main (land.sh --full) or it is accepted with
# --full-accepted "<why>". A build whose full step hasn't run yet installs, and this says so.
# Each side's log goes in the green
# build's folder (install-<time>-mac.log, -ipad.log), and an install that went through tags its
# commit v<version>-b<build> (pushed). Settings: WOL_GREEN (where green builds are), WOL_IPAD (the
# iPad's devicectl identifier).
set -u -o pipefail

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
GREEN="${WOL_GREEN:-$MAIN/.local/green}"
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
IPAD="${WOL_IPAD:-$WOL_DEVICE_IPAD}"
IPHONE="${WOL_IPHONE:-$WOL_DEVICE_IPHONE}"
DH="$HOME/Library/Application Support/Words of Life"
N="$DH/Native"
APP="$HOME/Applications/Words of Life.app"
BUNDLE="$WOL_BUNDLE_ID"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
STAMP="$(date +%Y%m%d-%H%M%S)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/wol-release.XXXXXX")"
chmod 700 "$TMP"
trap 'rm -rf "$TMP"' EXIT

WHICH=latest SIDES="mac ipad" WAIT=10 FORCE=0 OFFMAIN="" TIMING_OK="" FULL_OK=""
TIMING_LEDGER="${WOL_TIMING_LEDGER:-$MAIN/.local/timing/verdicts.tsv}"
FULL_LEDGER="${WOL_FULL_LEDGER:-$MAIN/.local/gate/full.tsv}"
while [ $# -gt 0 ]; do
    case "$1" in
        --mac) SIDES=mac ;;
        --ipad) SIDES=ipad ;;
        --iphone) SIDES=iphone ;;
        --all) SIDES="mac ipad iphone" ;;
        --wait) WAIT="$2"; shift ;;
        --force) FORCE=1 ;;
        --off-main) OFFMAIN="${2:-}"; [ -n "$OFFMAIN" ] || { echo "--off-main needs the reason"; exit 2; }; shift ;;
        --timing-accepted) TIMING_OK="${2:-}"; [ -n "$TIMING_OK" ] || { echo "--timing-accepted needs the reason"; exit 2; }; shift ;;
        --full-accepted) FULL_OK="${2:-}"; [ -n "$FULL_OK" ] || { echo "--full-accepted needs the reason"; exit 2; }; shift ;;
        -*) echo "unknown option $1"; exit 2 ;;
        *) WHICH="$1" ;;
    esac
    shift
done

[ "$WHICH" = latest ] && { WHICH="$(cat "$GREEN/latest" 2>/dev/null)" || { echo "no green build yet ($GREEN/latest)"; exit 2; }; }
DIR="$(ls -d "$GREEN/$WHICH"* 2>/dev/null | head -1)"
[ -n "$DIR" ] && [ -f "$DIR/manifest.json" ] || { echo "no green build for $WHICH in $GREEN"; exit 2; }
field() { python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[sys.argv[2]])' "$DIR/manifest.json" "$1"; }
COMMIT="$(field commit)" VERSION="$(field version)" BUILD="$(field build)"
echo "green build $VERSION ($BUILD), ${COMMIT:0:7}, gated $(field gated)"
git -C "$MAIN" fetch -q origin 2>/dev/null || echo "note: couldn't fetch origin; checking against the origin/main fetched last"
if ! git -C "$MAIN" merge-base --is-ancestor "$COMMIT" origin/main 2>/dev/null; then
    [ -n "$OFFMAIN" ] || { echo "${COMMIT:0:7} isn't on origin/main: the author's devices get green builds of main (land.sh, then this). To install it anyway, say why with --off-main \"<why>\" and tell him."; exit 2; }
    echo "note: ${COMMIT:0:7} isn't on origin/main; installing anyway: $OFFMAIN"
fi
# Timing: the newest verdict that measured something, on this commit or one before it.
if [ -n "$TIMING_OK" ]; then
    python3 -I "$NATIVE/tools/timing-verdict.py" accept "$TIMING_LEDGER" "$COMMIT" "$TIMING_OK" --repo "$MAIN" || exit 2
fi
python3 -I "$NATIVE/tools/timing-verdict.py" check "$TIMING_LEDGER" "$COMMIT" --repo "$MAIN" || exit 2
# The full step: the rest of the gate for a build that landed at a lighter tier.
TIER="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("tier", "full"))' "$DIR/manifest.json")"
GATED_FULL=""; [ "$TIER" != full ] || GATED_FULL=1 # the whole gate passed when it landed
if [ "$TIER" != full ]; then
    # The rest of the gate runs after the push; its verdict is kept beside the build it tested
    # (a build carried over to a later landing reads the folder it was carried from).
    FROM="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("carried_from", ""))' "$DIR/manifest.json" 2>/dev/null)"
    if [ -s "$DIR/full.verdict" ] || { [ -n "$FROM" ] && [ -s "$GREEN/$FROM/full.verdict" ]; }; then
        echo "this build landed at the gate's $TIER tier; the rest of the gate ran after the push:"
    else
        echo "this build landed at the gate's $TIER tier, and the rest of the gate has NOT run for it yet (it runs after the push; bash native/tools/land.sh --full runs it now). What follows is the last full pass, on an earlier build:"
    fi
fi
if [ -n "$FULL_OK" ]; then
    python3 -I "$NATIVE/tools/timing-verdict.py" accept "$FULL_LEDGER" "$COMMIT" "$FULL_OK" --repo "$MAIN" --kind full || exit 2
fi
python3 -I "$NATIVE/tools/timing-verdict.py" check "$FULL_LEDGER" "$COMMIT" --repo "$MAIN" --kind full ${GATED_FULL:+--gated-full} || exit 2

# The live study opens read-only beside its -wal and -shm; a backup (a WAL database copied without
# its -shm) won't, so it's read as an immutable copy.
Q="pragma quick_check; select 'notes', count(*) from ZNOTE; select 'revisions', count(*) from ZNOTEREVISION; select 'marks', count(*) from ZMARK; select 'ink', count(*) from ZSCRIPTUREINK; select 'page writing', count(*) from ZPAGEWRITING; select 'drawings', count(*) from ZDRAWING;"
counts() {
    if [ -e "$1-shm" ]; then sqlite3 -readonly "$1" "$Q" 2>&1 | tr '\n' ' '
    else cp "$1" "$TMP/count.store"; sqlite3 "file:$TMP/count.store?immutable=1" "$Q" 2>&1 | tr '\n' ' '; rm -f "$TMP/count.store"; fi
    echo
}

mac() {
    local pid installed b
    installed="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" 2>/dev/null || echo 0)"
    if [ "$installed" -gt "$BUILD" ] && [ $FORCE = 0 ]; then echo "the Mac has build $installed, newer than $BUILD; --force to go back"; return 1; fi
    pid=$(pgrep -f "^$APP/Contents/MacOS/Words of Life$" || true)
    if [ -n "$pid" ]; then
        echo "quitting $pid"
        osascript -e "tell application id \"$BUNDLE\" to quit" >/dev/null 2>&1 || true
        for _ in $(seq 1 30); do kill -0 "$pid" 2>/dev/null || break; sleep 1; done
        # The app can decline (it answers "User cancelled" while it holds something unsaved): never
        # force it; wait for the author to quit it himself (⌘Q), up to --wait minutes.
        if kill -0 "$pid" 2>/dev/null; then
            echo "Words of Life on the Mac declined to quit (something unsaved?): quit it yourself (⌘Q); waiting up to $WAIT minutes"
            for _ in $(seq 1 $((WAIT * 12))); do kill -0 "$pid" 2>/dev/null || break; sleep 5; done
            kill -0 "$pid" 2>/dev/null && { echo "the app is still open; nothing installed on the Mac (run release.sh --mac when it's quit)"; return 2; }
        fi
        echo "quit"
    fi
    b="$DH/before-$VERSION-$STAMP"
    mkdir -p "$b"
    sqlite3 "$N/Study.store" ".backup '$b/Study.store'" || { echo "backup failed"; return 2; }
    sqlite3 "$N/Library.sqlite" ".backup '$b/Library.sqlite'" || { echo "backup failed"; return 2; }
    cp "$N/Study.schema" "$b/"
    cp -R "$N/.Study_SUPPORT" "$b/"
    defaults export "$BUNDLE" "$b/prefs.plist"
    echo "backup $b: $(counts "$b/Study.store")"
    rm -rf "$APP.new" "$APP.old"
    mkdir -p "$HOME/Applications"
    cp -cR "$DIR/Words of Life.app" "$APP.new" 2>/dev/null || cp -R "$DIR/Words of Life.app" "$APP.new" || { echo "copy failed"; return 2; }
    [ -d "$APP" ] && mv "$APP" "$APP.old"
    mv "$APP.new" "$APP" && rm -rf "$APP.old"
    "$LSREGISTER" -f "$APP"
    # Every build registers its copy, and with many under one bundle id macOS 27's Spotlight refuses
    # the installed app's writes (194 copies on 2026-10-20): keep only this one.
    python3 -I "$NATIVE/tools/prune-launch-services.py" --keep "$APP" --gone --root "$MAIN" \
        --root "${WOL_LANDING:-$(dirname "$MAIN")/wol-landing}" --root "$HOME/Library/Developer/Xcode/DerivedData" \
        || echo "warning: couldn't prune old copies from Launch Services; Spotlight may refuse the app"
    codesign --verify --strict --deep "$APP" && echo "signature ok" || { echo "SIGNATURE CHECK FAILED"; return 1; }
    echo "installed $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' "$APP/Contents/Info.plist" | tr '\n' ' ')"
    open -g "$APP"
    sleep 12
    pgrep -f "^$APP/Contents/MacOS/Words of Life$" >/dev/null && echo "running" || { echo "NOT running"; return 1; }
    find "$HOME/Library/Logs/DiagnosticReports" -name 'Words of Life*' -newer "$b/prefs.plist" 2>/dev/null | head -2 | sed 's/^/crash report: /'
    echo "after: $(counts "$N/Study.store")"
}

reachable_device() {
    local dev="$1" out="$2"
    timeout 60 xcrun devicectl device info details --device "$dev" --json-output "$out" >/dev/null 2>&1 || return 1
    python3 -c '
import json, sys
p = json.load(open(sys.argv[1])).get("result", {}).get("connectionProperties", {})
sys.exit(0 if p.get("pairingState") == "paired" and p.get("tunnelState") == "connected" else 1)' "$out"
}

ios_device() {
    local label="$1" dev="$2" flag="$3" b f got t installed waited=0 ok
    until reachable_device "$dev" "$TMP/$label.json"; do
        [ $waited -ge $((WAIT * 60)) ] && { echo "the $label wasn't reachable within $WAIT minutes (unlock it, or plug it in); run release.sh $flag again"; return 1; }
        [ $waited = 0 ] && echo "waiting for the $label (paired, tunnel up)…"
        sleep 15; waited=$((waited + 15))
    done
    installed="$(timeout 60 xcrun devicectl device info apps --device "$dev" --bundle-id "$BUNDLE" 2>/dev/null | awk -v b="$BUNDLE" '$0 ~ b {print $NF}' | tail -1)"
    if [ -n "$installed" ] && [ "$installed" -gt "$BUILD" ] 2>/dev/null && [ $FORCE = 0 ]; then echo "the $label has build $installed, newer than $BUILD; --force to go back"; return 1; fi
    b="$DH/before-$VERSION-$label-$STAMP"
    mkdir -p "$b"; chmod 700 "$b"; ok=1
    for f in Study.store Study.store-wal Study.store-shm Study.schema; do
        got=no
        for t in 1 2 3; do
            timeout 120 xcrun devicectl device copy from --device "$dev" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
                --source "Library/Application Support/Words of Life/Native/$f" --destination "$b/$f" >/dev/null 2>&1 && { got=yes; break; }
            sleep 5
        done
        echo "backup $f: $got"; [ $got = yes ] || ok=0
    done
    # Copy external-storage drawings & photos alongside Study.store so the backup is complete.
    local support_list="" support_present="unknown"
    if support_list="$(timeout 60 xcrun devicectl device info files --device "$dev" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
        --subdirectory "Library/Application Support/Words of Life/Native" 2>/dev/null)"; then
        if grep -q '\.Study_SUPPORT' <<<"$support_list"; then support_present="yes"; else support_present="no"; fi
    fi
    if [ "$support_present" = "no" ]; then
        echo "backup .Study_SUPPORT: none"
    else
        got=no
        for t in 1 2 3; do
            timeout 180 xcrun devicectl device copy from --device "$dev" --domain-type appDataContainer --domain-identifier "$BUNDLE" \
                --source "Library/Application Support/Words of Life/Native/.Study_SUPPORT" --destination "$b/.Study_SUPPORT" >/dev/null 2>&1 && { got=yes; break; }
            sleep 5
        done
        echo "backup .Study_SUPPORT: $got"
        if [ "$got" != "yes" ]; then
            echo "error: .Study_SUPPORT exists on $label (or could not be probed) and failed to copy"
            ok=0
        fi
    fi
    [ $ok = 1 ] && sqlite3 "file:$b/Study.store?mode=ro" "pragma quick_check" 2>/dev/null | grep -q '^ok$' \
        || { echo "the $label's study didn't copy off whole; nothing installed"; return 1; }
    echo "backup $b: $(sqlite3 "file:$b/Study.store?mode=ro" "select count(*) || ' notes, ' from ZNOTE; select count(*) || ' drawings, ' from ZDRAWING; select count(*) || ' ink, ' from ZSCRIPTUREINK; select count(*) || ' page writing' from ZPAGEWRITING" | tr -d '\n')"
    for t in 1 2 3 4; do
        timeout 300 xcrun devicectl device install app --device "$dev" "$DIR/WordsOfLife.app" > "$TMP/$label-install.log" 2>&1 && { echo "installed (try $t)"; break; }
        tail -2 "$TMP/$label-install.log"; [ $t = 4 ] && return 1; sleep 10
    done
    timeout 60 xcrun devicectl device info apps --device "$dev" --bundle-id "$BUNDLE" 2>&1 | grep -i "$BUNDLE"
    launch_device "$label" "$dev"
}

ipad() { ios_device "ipad" "$IPAD" "--ipad"; }
iphone() { ios_device "iphone" "$IPHONE" "--iphone"; }

# The launch right after an install can fail (CoreDevice 10002) while the old copy is still going
# away, and work a few seconds later (0.89.0, 2026-10-18: it failed twice at once, then launched).
# A locked iPad can't launch an app at all: the install stands, and its first open waits for him.
launch_device() {
    local label="$1" dev="$2" out t
    for t in 1 2 3 4 5; do
        out="$(timeout 90 xcrun devicectl device process launch --device "$dev" "$BUNDLE" 2>&1)"
        if grep -qi "launched" <<<"$out"; then echo "launched (try $t)"; return 0; fi
        if grep -qi "locked" <<<"$out"; then echo "installed; the $label is locked, so its first open waits for it to be unlocked"; return 0; fi
        grep -i -m1 "error" <<<"$out"
        [ $t = 5 ] || sleep $((t * 5))
    done
    echo "installed, but it wouldn't launch after 5 tries"
    return 1
}

prefix() { while IFS= read -r line; do printf '%s %-4s %s\n' "$(date +%H:%M:%S)" "$1" "$line"; done; }

began=$SECONDS
pids=() names=()
for side in $SIDES; do
    ( "$side" 2>&1 | prefix "$side" | tee "$DIR/install-$STAMP-$side.log"; exit "${PIPESTATUS[0]}" ) &
    pids+=($!); names+=("$side")
done
status=0
for i in "${!pids[@]}"; do
    if wait "${pids[$i]}"; then echo "${names[$i]}: done"; else echo "${names[$i]}: NOT DONE (see install-$STAMP-${names[$i]}.log)"; status=1; fi
done
echo "$VERSION ($BUILD) from ${COMMIT:0:7}: $( [ $status = 0 ] && echo installed || echo 'not everywhere') in $((SECONDS - began)) s"
# Each installed build gets a tag (v0.85.0-b97) on the commit it was built from, pushed.
tag="v$VERSION-b$BUILD"
if [ $status = 0 ]; then
    if git -C "$MAIN" rev-parse -q --verify "refs/tags/$tag" >/dev/null; then
        [ "$(git -C "$MAIN" rev-parse "$tag^{commit}")" = "$COMMIT" ] || echo "note: tag $tag is already on another commit; left as it is"
    else
        git -C "$MAIN" tag -a "$tag" -m "Words of Life $VERSION ($BUILD), installed $(date +%Y-%m-%d) on: $SIDES${OFFMAIN:+; not on main: $OFFMAIN}" "$COMMIT" \
            && git -C "$MAIN" push -q origin "refs/tags/$tag" && echo "tagged $tag"
    fi
fi
rm -rf "$TMP"
exit $status
