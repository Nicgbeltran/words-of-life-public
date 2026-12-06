#!/bin/bash
# What a save of writing costs on the iPad, under Time Profiler (lane N1, docs/lanes/n1-verse-blocks.md).
# On a fresh iPad Air 13-inch simulator: the hooks build (Release, the 1 MB stack, the debug hooks)
# opens Romans 8 on a scratch study, seeds it (WOL_DEMO=seed-page: highlights, ink, room, margin
# sections, notes), and a finger standing in for the Pencil (WOL_FINGER_IS_PENCIL) writes strokes on
# the words, in a room and in a margin section, a few seconds apart so each one is saved, while
# xctrace records the app. Writes the trace, the main thread's time by frame (profile-summary.txt)
# and the reader's own counters (ReaderWork, from the writing layer's dump).
#
#   bash native/tools/profile-save.sh <derived data of a hooks build> <out dir> [strokes per place]
#
# The hooks build is the release gate's: xcodebuild -configuration Release
# 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG CLOUD_SYNC' build-for-testing (release-gate.sh). Never
# the real study: the store is a new folder under <out dir>. The simulator is deleted afterwards
# unless WOL_PROFILE_KEEP=1.
set -u -o pipefail

DERIVED="${1:?derived data of a hooks build}"
OUT="${2:?out dir}"
EACH="${3:-5}"
APP="$DERIVED/Build/Products/Release-iphonesimulator/WordsOfLife.app"
NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
BUNDLE="$WOL_BUNDLE_ID"
NASB95="${WOL_GATE_NASB95:-$HOME/40 Notes 3.0 (obsidian)/01 Bible/NASB95}"
DATA_HOME="$HOME/Library/Application Support/Words of Life"
REFERENCE_FILES=(nasb95-notes crossrefs wordstudy nasb_align people)
AXE="${AXE:-$HOME/.local/bin/axe}"
mkdir -p "$OUT"
OUT="$(cd "$OUT" && pwd)"
STORE="$OUT/store"
DUMP="$OUT/page-writing.json"
log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$OUT/profile.log"; }
die() { log "STOPPED: $*"; exit 1; }

[ -d "$APP" ] || die "no app at $APP"
size="$(otool -l "$APP/WordsOfLife" | awk '/cmd LC_MAIN/{m=1} m && /stacksize/{print $2; exit}')"
[ "$size" = "1048576" ] || die "$APP has a main stack of '${size:-default}', not 1048576"
[ -d "$NASB95" ] || die "no NASB95 folder at $NASB95"
rm -rf "$STORE" && mkdir -p "$STORE"

udid="$(xcrun simctl create "WOL profile $(date +%H%M%S)" com.apple.CoreSimulator.SimDeviceType.iPad-Air-13-inch-M4 \
    com.apple.CoreSimulator.SimRuntime.iOS-26-5)" || die "no simulator"
cleanup() { [ "${WOL_PROFILE_KEEP:-}" = 1 ] || { xcrun simctl shutdown "$udid" >/dev/null 2>&1; xcrun simctl delete "$udid" >/dev/null 2>&1; }; }
trap cleanup EXIT
log "simulator $udid"
xcrun simctl boot "$udid" >/dev/null 2>&1
timeout 300 xcrun simctl bootstatus "$udid" -b >/dev/null 2>&1 || die "simulator didn't boot"
xcrun simctl spawn "$udid" launchctl setenv WOL_LOCAL_ONLY 1
xcrun simctl install "$udid" "$APP" || die "install failed"
container="$(xcrun simctl get_app_container "$udid" "$BUNDLE" data)"
mkdir -p "$container/Documents/Reference" "$container/Documents/Import"
for name in "${REFERENCE_FILES[@]}"; do
    [ -f "$DATA_HOME/$name.sqlite3" ] && cp -c "$DATA_HOME/$name.sqlite3" "$container/Documents/Reference/"
done
cp -cR "$NASB95" "$container/Documents/Import/"
xcrun devicectl device orientation set --device "$udid" landscapeLeft >/dev/null 2>&1 || log "couldn't turn the simulator (portrait)"

launch() {
    SIMCTL_CHILD_WOL_STORE_DIR="$STORE" SIMCTL_CHILD_WOL_DEMO_PLACE="Romans 8" SIMCTL_CHILD_WOL_DEMO="$1" \
    SIMCTL_CHILD_WOL_REFERENCE_SYNC=0 SIMCTL_CHILD_WOL_FINGER_IS_PENCIL=1 SIMCTL_CHILD_WOL_WRITING_MARGIN=note \
    SIMCTL_CHILD_WOL_PAGE_WRITING_DUMP="$DUMP" SIMCTL_CHILD_WOL_TYPEFACE=charter SIMCTL_CHILD_WOL_SPACING=book \
    SIMCTL_CHILD_WOL_MEASURE=book SIMCTL_CHILD_WOL_APPEARANCE=white \
    xcrun simctl launch --terminate-running-process "$udid" "$BUNDLE" -besideOpen NO -fontSize 20 | awk '{print $NF}'
}
# First launch: NASB95 is read in and the chapter seeded; the second opens the seeded chapter as he
# would find it.
pid="$(launch seed-page)"
log "seeding (pid $pid)"
python3 - "$DUMP" <<'EOF' || die "the seeded chapter never showed (no rooms in the dump)"
import json, sys, time
end = time.time() + 240
while time.time() < end:
    try:
        d = json.load(open(sys.argv[1]))
        if len(d.get("rooms", [])) >= 2 and len(d.get("sections", [])) >= 2: sys.exit(0)
    except Exception:
        pass
    time.sleep(2)
sys.exit(1)
EOF
sleep 4
rm -f "$DUMP"
pid="$(launch wait)"
log "the seeded chapter opened (pid $pid)"
python3 - "$DUMP" <<'EOF' || die "the reopened chapter never showed"
import json, sys, time
end = time.time() + 120
while time.time() < end:
    try:
        d = json.load(open(sys.argv[1]))
        if d.get("rooms"): sys.exit(0)
    except Exception:
        pass
    time.sleep(1)
sys.exit(1)
EOF
sleep 6
cp "$DUMP" "$OUT/dump-before.json"

# Where to write, from the dump (screen points): a room, a margin section and a verse's words.
python3 - "$DUMP" > "$OUT/coords.txt" <<'EOF'
import json, sys
d = json.load(open(sys.argv[1]))
vis = d.get("visible", [0, 0, 1366, 1024])
top, bottom = vis[1] + 80, vis[1] + vis[3] - 60
def shown(f): return f[1] + f[3] * 0.3 > top and f[1] + f[3] * 0.6 < bottom
room = next((r["frame"] for r in d["rooms"] if shown(r["frame"])), d["rooms"][0]["frame"])
sec = next((s["frame"] for s in d["sections"] if shown(s["frame"]) and not s.get("folded")), d["sections"][0]["frame"])
verses = {int(k): v for k, v in d.get("verses", {}).items()}
# A verse on screen past the first: its first line's middle.
v = next((n for n in sorted(verses) if top < verses[n] < bottom and n != 1), min(verses))
print(room[0] + room[2] * 0.15, room[0] + room[2] * 0.55, room[1] + room[3] * 0.5,
      sec[0] + sec[2] * 0.12, sec[0] + sec[2] * 0.7, sec[1] + sec[3] * 0.5,
      room[0] + room[2] * 0.25, room[0] + room[2] * 0.5, verses[v] + 12)
EOF
read -r room_x0 room_x1 room_y sec_x0 sec_x1 sec_y word_x0 word_x1 word_y < "$OUT/coords.txt" || die "no places to write"
log "room y $room_y, section y $sec_y, words y $word_y"

# Attached, with a few tries: on a simulator made moments ago xctrace has answered "Cannot find
# process for provided pid" for the app it launched (2026-10-17), then found it a little later.
for attempt in 1 2 3 4; do
    xcrun xctrace record --template 'Time Profiler' --device "$udid" --attach "$pid" --time-limit "$((EACH * 3 * 15 + 20))s" --output "$OUT/save.trace" --no-prompt \
        > "$OUT/xctrace.log" 2>&1 &
    trace=$!
    sleep 6
    grep -q "Cannot find process" "$OUT/xctrace.log" || break
    log "xctrace didn't find pid $pid (try $attempt); again"
    found="$(pgrep -f "Devices/$udid/data/Containers/Bundle/Application/.*/WordsOfLife.app/WordsOfLife" | head -1)"
    [ -n "$found" ] && pid="$found"
    sleep 4
done
stroke() { "$AXE" swipe --udid "$udid" --start-x "$1" --start-y "$3" --end-x "$2" --end-y "$(python3 -c "print($3 + 4)")" --duration 0.5 >/dev/null 2>&1; }
for ((i = 0; i < EACH; i++)); do
    dy=$(python3 -c "print(($i % 3 - 1) * 9)")
    stroke "$word_x0" "$word_x1" "$(python3 -c "print($word_y + $dy * 0.3)")"; sleep 3
    stroke "$room_x0" "$room_x1" "$(python3 -c "print($room_y + $dy)")"; sleep 3
    stroke "$sec_x0" "$sec_x1" "$(python3 -c "print($sec_y + $dy)")"; sleep 3
done
log "wrote $((EACH * 3)) strokes; waiting for the trace"
wait "$trace"
cp "$DUMP" "$OUT/dump-after.json"
xcrun simctl io "$udid" screenshot "$OUT/after.png" >/dev/null 2>&1

xcrun xctrace export --input "$OUT/save.trace" --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]' \
    > "$OUT/time-profile.xml" 2>> "$OUT/xctrace.log" || log "couldn't export the trace (xctrace.log); counters only"
python3 "$NATIVE/tools/profile-summary.py" "$OUT/time-profile.xml" "$OUT/dump-before.json" "$OUT/dump-after.json" \
    | tee "$OUT/profile-summary.txt"
log "done: $OUT"
