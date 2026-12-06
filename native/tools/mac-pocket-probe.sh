#!/bin/bash
# Whether anything of the title bar's can blur the tiles' strips in the Mac window (the task tracker's view tabs
# were a blur under its toolbar's scroll pocket, 2026-11-18; native/AGENTS.md › The Mac window). Runs a
# Debug build on a private copy of the QA study, in the background, through the Bible's page, Today
# and the Library scrolled, the sidebar closed, and the banner over the tiles; at each stage the app's
# own probe (DebugScene+ToolbarPocket.swift, `macpocket`) says where every scroll pocket and title bar
# backing is, what of it nothing clips, and CLEAR or EXPOSED. Prints PASS when every stage is CLEAR.
#
#   bash native/tools/mac-pocket-probe.sh <Words of Life.app> [--unclipped] [--pushed] [--front] [--store <study folder>]
#
#   --unclipped  the tiles' pages not cut to their frames (WOL_POCKET_UNCLIPPED=1): must FAIL.
#   --pushed     one more stage, a page pushed in a tab's own stack (the Topic Guide, then Hymns). It
#                FAILS since at least 2026-11-19: the pushed page takes the whole tiles column, the
#                strips go, and the window gets a toolbar row with the system's Back. Here for
#                whoever repairs that, as the check that fails first.
#   --front      the copy opened in front, then into full screen and back, with a picture of its
#                window (by window number, never the screen) at each stage: the only way to see a blur,
#                since a pocket's parts are hidden while the app isn't active. It takes the screen and
#                the keyboard for about 40 seconds: only with the author's OK, never during a call. It
#                says how many stages the copy was active for; none means nothing was seen.
#
# The app must be a Debug build (DebugScene is DEBUG only). The study is copied as the gate copies one
# and never the real folder. The window prefs a debug copy shares with the installed app are put back,
# and the build is taken off Launch Services again.
set -u
APP="${1:-}"; shift || true
UNCLIPPED=0; FRONT=0; PUSHED=0; SOURCE=""
while [ $# -gt 0 ]; do
    case "$1" in
        --unclipped) UNCLIPPED=1;;
        --front) FRONT=1;;
        --pushed) PUSHED=1;;
        --store) shift; SOURCE="${1:-}";;
        *) echo "unknown option $1" >&2; exit 2;;
    esac
    shift
done
BIN="$APP/Contents/MacOS/Words of Life"
[ -n "$APP" ] && [ -x "$BIN" ] || { echo "no app at '$APP'" >&2; exit 2; }
HERE="$(cd "$(dirname "$0")" && pwd)"
# The app's preferences domain is its bundle id (native/Identity.xcconfig, docs/identity.md).
. "$HERE/identity.sh" || exit 1
MAIN="$(cd "$(git -C "$HERE" rev-parse --git-common-dir)/.." && pwd)"
[ -n "$SOURCE" ] || SOURCE="$MAIN/.local/native-qa/store"
case "$SOURCE" in *"/Library/Application Support/Words of Life"*) echo "refusing the real study" >&2; exit 2;; esac
[ -s "$SOURCE/Study.store" ] || { echo "no study to copy at $SOURCE" >&2; exit 2; }

WORK="$(mktemp -d "${TMPDIR:-/tmp}/wol-pocket.XXXXXX")"
STORE="$WORK/store"; OUT="$WORK/out"; mkdir -p "$STORE" "$OUT"
for db in Study.store Library.sqlite; do
    open="mode=ro"; [ -e "$SOURCE/$db-wal" ] || open="immutable=1"
    sqlite3 "file:$SOURCE/$db?$open" ".backup '$STORE/$db'" || { echo "couldn't copy $db" >&2; exit 2; }
done
[ -d "$SOURCE/.Study_SUPPORT" ] && cp -cR "$SOURCE/.Study_SUPPORT" "$STORE/"
[ -f "$SOURCE/Study.schema" ] && cp "$SOURCE/Study.schema" "$STORE/"
defaults export "$WOL_BUNDLE_ID" "$WORK/prefs-before.plist"

if [ $FRONT = 1 ]; then
    DEMO='pause=5,macfront,today,pause=3,macpocketscroll=300,macpocket=front-today,pause=3,library=tab:commentaries,pause=4,macpocketscroll=300,macpocket=front-library,pause=3,macfull,macpocket=full-library,pause=3,today,pause=3,macpocketscroll=300,macpocket=full-today,pause=3,macfull,macpocket=windowed-again,pause=3,macquit'
else
    DEMO='pause=5,macpocket=bible,today,pause=3,macpocketscroll=300,macpocket=today,pause=1,library=tab:commentaries,pause=4,macpocketscroll=300,macpocket=library,pause=1,sidebar,pause=2,macpocket=sidebar-closed,pause=1,sidebar,pause=2,away-place=John 3,pause=3,macpocket=banner,pause=1,macquit'
fi
[ $PUSHED = 1 ] && DEMO="${DEMO%,macquit},library=guide:prayer,pause=4,macpocket=guide,library=hymns,pause=4,macpocket=pushed,pause=1,macquit"
STAGES="$(echo "$DEMO" | tr ',' '\n' | grep -c '^macpocket=')"
args=(--env "WOL_STORE_DIR=$STORE" --env WOL_LOCAL_ONLY=1 --env WOL_REFERENCE_SYNC=0 --env "WOL_DRAG_OUT=$OUT"
      --env "WOL_DEMO_PLACE=Romans 8" --env "WOL_DEMO=$DEMO")
[ $UNCLIPPED = 1 ] && args+=(--env WOL_POCKET_UNCLIPPED=1)
[ $FRONT = 1 ] && args+=(--env WOL_POCKET_FRONT=1)
# In the background, always, but for --front: a copy opened with -g can't bring itself forward
# (NSApp.activate from a background launch left it inactive through every stage, 2026-11-19).
back=-g; [ $FRONT = 1 ] && back=-n
open "$back" -n "${args[@]}" "$APP" --args -ApplePersistenceIgnoreState YES -NSAppSleepDisabled YES

seen=0; waited=0
while [ $waited -lt 180 ]; do
    sleep 1; waited=$((waited + 1))
    if [ $FRONT = 1 ]; then
        n="$(grep -c '^POCKETPROBE [^ ]*: window #' "$OUT/pocket.txt" 2>/dev/null)"; n="${n:-0}"
        if [ "$n" -gt "$seen" ]; then
            line="$(grep '^POCKETPROBE [^ ]*: window #' "$OUT/pocket.txt" | tail -1)"
            label="$(echo "$line" | sed -E 's/^POCKETPROBE ([^:]*):.*/\1/')"
            number="$(echo "$line" | grep -o 'window #[0-9]*' | tr -dc 0-9)"
            [ -n "$number" ] && screencapture -x -o -l "$number" "$OUT/$label-screen.png" 2>/dev/null
            seen="$n"
        fi
    fi
    [ $waited -gt 5 ] && ! pgrep -f "$BIN" > /dev/null && break
done
pids="$(pgrep -f "$BIN")"
[ -n "$pids" ] && { echo "POCKET-MAC the copy was still running after $waited s: ending it ($pids)"; kill $pids; }

# The window's frame and split a debug copy shares with the installed app: as they were.
python3 -I - "$WORK/prefs-before.plist" "$WOL_BUNDLE_ID" <<'EOF'
import plistlib, subprocess, sys, tempfile, os
domain = sys.argv[2]
before = plistlib.load(open(sys.argv[1], 'rb'))
after = plistlib.loads(subprocess.run(['defaults', 'export', domain, '-'], capture_output=True).stdout)
changed = {k: v for k, v in before.items() if after.get(k) != v}
if changed:
    with tempfile.NamedTemporaryFile(suffix='.plist', delete=False) as f: plistlib.dump(changed, f)
    subprocess.run(['defaults', 'import', domain, f.name], check=True); os.unlink(f.name)
for key in [k for k in after if k not in before]:
    subprocess.run(['defaults', 'delete', domain, key], check=True)
EOF
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -u "$APP" > /dev/null 2>&1
rm -rf "$STORE"

[ -s "$OUT/pocket.txt" ] || { echo "POCKET-MAC FAIL: the probe wrote nothing (is the app a Debug build?)"; exit 1; }
grep -E "^POCKETPROBE [^ ]*: window|^  (contentLayoutRect|strips|pocket [0-9]|backing|in a page|POCKETPROBE)" "$OUT/pocket.txt" | cut -c1-300
clear="$(grep -c 'POCKETPROBE .* CLEAR' "$OUT/pocket.txt")"
exposed="$(grep -c 'POCKETPROBE .* EXPOSED' "$OUT/pocket.txt")"
echo "POCKET-MAC report and pictures: $OUT"
if [ $FRONT = 1 ]; then
    echo "POCKET-MAC stages with the copy active: $(grep -c '^POCKETPROBE [^ ]*: window .* active true' "$OUT/pocket.txt") of $STAGES"
fi
if [ "$exposed" = 0 ] && [ "$clear" = "$STAGES" ]; then
    echo "POCKET-MAC PASS: $clear of $STAGES stages clear"
    exit 0
fi
echo "POCKET-MAC FAIL: $clear of $STAGES stages clear, $exposed exposed"
exit 1
