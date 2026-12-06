#!/bin/bash
# The Mac's button tour, timed (lane speed-audit): runs a debug-hooks build of the Mac app on a private
# copy of a study with a WOL_DEMO script of marks and pauses, and prints the longest freeze of the main
# thread after each step (SpeedMeter). Numbers only; nothing of the study is printed.
#
#   bash native/tools/speed-tour-mac.sh <Words of Life.app> <study copy folder> [seconds to run] [demo]
#
# The app must be a Debug build, or Release with SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG (SpeedMeter
# and DebugScene are DEBUG only). The study copy is made as the gate's speed step makes one
# (release-gate.sh copy_study, plus Handwriting and LaunchCache), never the real folder. The window
# shows on screen for the run; the app is quit by its pid afterwards.
#
# It runs only on a settled Mac: the fifteen-minute load under 15 and no xcodebuild running. After a
# gate the Mac is 3 to 4 times slower for a while (swap near 10 GB from the simulators), and the audit's
# comparisons taken then were false. It waits up to WOL_TOUR_SETTLE_MINUTES (60), then stops with exit 3
# and measures nothing. `speed-tour-mac.sh --settled` is the wait alone.
set -u
SETTLE_MINUTES="${WOL_TOUR_SETTLE_MINUTES:-60}"
settled() { [ "$(sysctl -n vm.loadavg | awk '{print int($4)}')" -lt 15 ] && ! pgrep -x xcodebuild > /dev/null; }
wait_until_settled() {
    local waited=0
    until settled; do
        if [ "$waited" -ge $((SETTLE_MINUTES * 60)) ]; then
            echo "SPEED-MAC the Mac didn't settle in $SETTLE_MINUTES minutes (load$(sysctl -n vm.loadavg | tr -d '{}'), xcodebuild running: $(pgrep -x xcodebuild > /dev/null && echo yes || echo no)): nothing measured" >&2
            exit 3
        fi
        sleep 20; waited=$((waited + 20))
    done
}
[ "${1:-}" = --settled ] && { wait_until_settled; exit 0; }
APP="$1"; STORE="$2"; SECONDS_TO_RUN="${3:-110}"
DEFAULT_DEMO='pause=10,mark=next-chapter,goto=Romans 9,pause=3,mark=next-chapter-2,goto=Romans 10,pause=3,mark=back-chapter,goto=Romans 8,pause=3,mark=select-verse,select=3,pause=2,mark=highlight,highlight=3:gold,pause=4,mark=highlight-2,highlight=5:blue,pause=4,mark=today,today,pause=3,mark=all-notes,allnotes,pause=3,mark=open-note,open,pause=3,mark=search,search=love,pause=3,mark=library,library=tab:commentaries,pause=4,mark=word-study,word=G1680,pause=3,mark=new-note,note,pause=2,mark=save-note,save,pause=5,mark=sermon,sermonbox,pause=5,mark=end,pause=2'
DEMO="${4:-$DEFAULT_DEMO}"
case "$STORE" in *"/Library/Application Support/Words of Life"*) echo "refusing the real study" >&2; exit 2;; esac
[ -x "$APP/Contents/MacOS/Words of Life" ] || { echo "no app at $APP" >&2; exit 2; }
[ -s "$STORE/Study.store" ] || { echo "no study copy at $STORE" >&2; exit 2; }
wait_until_settled
LOG="$STORE/speed.log"
rm -f "$LOG"
# NSAppSleepDisabled: a window nobody can see (a covered or sleeping screen) isn't put to App Nap,
# whose slowed timers would read as freezes.
WOL_STORE_DIR="$STORE" WOL_LOCAL_ONLY=1 WOL_REFERENCE_SYNC=0 WOL_SPEED_DUMP="$LOG" WOL_DEMO="$DEMO" WOL_DEMO_PLACE="Romans 8" \
    "$APP/Contents/MacOS/Words of Life" -ApplePersistenceIgnoreState YES -NSAppSleepDisabled YES -besideOpen NO > /dev/null 2>&1 &
PID=$!
waited=0
while [ $waited -lt "$SECONDS_TO_RUN" ] && kill -0 "$PID" 2>/dev/null; do
    grep -q "^mark end" "$LOG" 2>/dev/null && { sleep 2; break; }
    sleep 2; waited=$((waited + 2))
done
kill "$PID" 2>/dev/null; sleep 1; kill -9 "$PID" 2>/dev/null
python3 - "$LOG" <<'EOF'
import sys
lines = [l.split() for l in open(sys.argv[1]) if l.strip()]
marks = [(l[1], float(l[2])) for l in lines if l[0] == "mark"]
stalls = [(float(l[1]), float(l[2])) for l in lines if l[0] == "stall"]
first = [l[1] for l in lines if l[0] == "first-frame"]
content = [l[1] for l in lines if l[0] == "first-content"]
print("SPEED-MAC first frame", first[0] if first else "-", "s")
print("SPEED-MAC first content", content[0] if content else "-", "s")
if not marks:
    print("SPEED-MAC no marks: the tour didn't run (is the app a DEBUG build?)"); sys.exit(1)
t0 = min([a for a, b in stalls] + [marks[0][1]])
segments = [("launch and settle", t0, marks[0][1])] + [(marks[i][0], marks[i][1], marks[i + 1][1] if i + 1 < len(marks) else 1e18) for i in range(len(marks))]
# A stall belongs to the step whose mark it holds: the meter's last tick before a step's work is
# just before the step's mark, so by its start alone a step's freeze fell to the step before it (the
# head tour's Library and Save read as Search and New note, 2026-11-06). Otherwise to the step it starts in.
def step_of(s, e):
    holding = [i for i, (name, t) in enumerate(marks) if s <= t <= e]
    if holding: return holding[0] + 1
    before = [i for i, (name, t) in enumerate(marks) if t <= s]
    return before[-1] + 1 if before else 0
owned = {}
for s, e in stalls: owned.setdefault(step_of(s, e), []).append((s, e))
for index, (name, a, b) in enumerate(segments):
    inside = owned.get(index, [])
    felt = [(s, e) for s, e in inside if e - s >= 0.1]
    longest = max([e - s for s, e in inside], default=0)
    print(f"SPEED-MAC {name:18s} freeze {longest:6.3f} s  stalls over 0.1 s: {len(felt)} ({sum(e - s for s, e in felt):.3f} s)")
if marks[-1][0] != "end":
    print("SPEED-MAC the tour stopped at", marks[-1][0])
EOF
