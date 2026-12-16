#!/bin/bash
# The release gate (docs/verification.md › "The release gate"): every reliability class and the
# pending-runtime classes, in Release with the iPad's 1 MB stack, on fresh simulators it makes and
# deletes, plus the Mac logic suite. A failed test fails the gate, and
# so does a skipped one: the gate turns every opt-in switch on (TEST_RUNNER_WOL_RELEASE_GATE=1),
# so a skip means a fixture or setting is missing, and a silent skip is how a regression ships.
#
#   bash native/tools/release-gate.sh [build] [mac] [release] [hooks]   (no steps: all four)
#   bash native/tools/release-gate.sh [build] timing                    (what he feels, by itself)
#
# Tiers (lane fast-lane, docs/verification.md › "The gate in tiers"): what a change risks decides
# how much of the iPad queue runs before it lands. land.sh picks the tier from the changed files
# (scripts/ask_track.py) and sets WOL_GATE_TIER:
#   smoke  every build, the Mac logic suite, and the iPad items in SMOKE below (launch, the sermon
#          box, a stroke written and kept, a page saved, a note, room made): a few minutes of UI
#   area   the smoke tier plus the classes named in WOL_GATE_AREA (the ones docs/code-map.md lists
#          for the changed files)
#   full   everything (the default, and what anything touching his writing or its storage gets)
# A pass at any tier keeps the commit's green build, with the tier in its manifest; the items a
# lighter tier left out run after the push, by themselves (land.sh's full step), and release.sh
# reads that verdict as it reads timing's.
# Both public apps are compiled too (WordsOfLifePublic and WordsOfLifePublicMac, Debug, unsigned):
# a change that breaks the public edition's build doesn't land (WOL_GATE_PUBLIC=0 leaves them out).
#
# Timing is its own step and no part of the gate that lets a landing through (lane gate-repair,
# docs/verification.md › "Timing, after the push"): PerformanceBaselineUITests, SpeedUITests and
# the Mac's timing baselines. land.sh runs it after it has pushed, on a Mac that has settled (load
# under WOL_TIMING_MAX_LOAD within WOL_TIMING_WAIT seconds, or nothing is measured), and
# release.sh reads its verdict (<results>/timing.verdict: PASSED, FAILED or NOT MEASURED). Up to
# 2026-12-02 timing classes were the only failure of 22 gates, the Mac's load over 20 in 21 of
# the 22 that gave it: a busy Mac, not a slow app.
#
# Two builds of the iPad app, both Release with the 1 MB stack (checked with otool), besides the
# Mac logic tests and the iPad's handwriting logic tests (WordsOfLifeHandwritingTests, Debug):
#   release  the shipping configuration. Runs the reliability classes (DrawingLaunch, Today,
#            SermonToolsLaunch, IPadReliability with Barnes and with Every work beside the text,
#            Responsiveness, EveryWork, BesideTabs) and ReleaseGateUITests.
#   hooks    the same optimized Release build with the DEBUG compilation condition added, so the
#            scratch-store and demo hooks (WOL_STORE_DIR, WOL_DEMO, the injected handwriting reader)
#            work. Runs the classes written against those hooks that the reliability doc lists as
#            pending runtime: MemoryPage, MemoryDrawing, MemoryWriting, LogosFeatures, Questions,
#            EditingStress. It differs from a shipping build only by the debug-only code.
# A full run also builds what ships (the signed Mac app and the iPad's device app) beside them, and
# when everything passes on a clean checkout it keeps those two apps as that commit's green build
# (<main checkout>/.local/green/<commit>), which native/tools/release.sh installs in minutes.
#
# Fast by design (docs/verification.md › "Fast releases"): every build at once inside one hold of
# the shared lock, the simulators booting while they build, then one queue of test items, longest
# first by the last run's times (.local/release-gate/durations.tsv), shared by as many simulators
# as memory allows, with the long classes split into their test methods, and the Mac suite beside
# them. Each item gets a fresh install and its own scratch study, as each class did before.
# An item that fails is run once more on its own (a fresh simulator copy) before it counts, as the
# simulator times UI tests out under load; the report shows both runs. Left out by name, not
# skipped: IPadReliabilityUITests' 20-minute sustained session, which needs a private copied study
# and verify-ipad-soak.py's paired check (docs/ipad-reliability.md › Sustained-session checks), and
# the handwriting calibration benchmark, which needs real calibration pages.
#
# Settings (environment):
#   WOL_GATE_OUT            results folder (default <main checkout>/.local/release-gate/<time>)
#   WOL_GATE_QA_STORE       scratch study with NASB95 and no personal notes
#                           (default <main checkout>/.local/native-qa/store)
#   WOL_GATE_NASB95         the vault's NASB95 folder, cloned into each install's Documents/Import
#   WOL_GATE_SIMULATORS     how many simulators to run at once (default: as many as free memory
#                           holds at about 5 GB each, 2 to 4; never more than 4, even if set higher)
#   WOL_GATE_DERIVED        derived data for the Release build (default native/build/gate; the
#                           others go beside it: -hooks, -mac, -handwriting, -ship-mac, -ship-ipad)
#   WOL_GATE_SHIP=0|1       build the shipping apps (default: on a gate run only)
#   WOL_GATE_TIER           smoke, area or full (default full): which iPad items a gate run takes
#   WOL_GATE_AREA           the area tier's classes beside the smoke set (space-separated)
#   WOL_GATE_PUBLIC=0|1     compile the public edition's two apps (default: on a gate run only)
#   WOL_GATE_KEEP=1         keep the simulators afterwards
#   WOL_GATE_ONLY           run only these iPad classes or Class/method items (space-separated, as
#                           in -only-testing; a class name takes its split methods too) — for a
#                           rerun; a gate that passes must run them all. SpeedUITests and
#                           PerformanceBaselineUITests are the timing step's: name them with `timing`
#   WOL_GATE_SPEED_STUDY    the study SpeedUITests copies (default the Mac app's real one, read only;
#                           the copy and everything recorded on it are deleted after each attempt)
#   WOL_GATE_SPEED_ONLY     only these SpeedUITests methods (space-separated), for a bench of one measure on
#                           the private copy (lane page-move): `WOL_GATE_ONLY=SpeedUITests WOL_GATE_SPEED_ONLY=
#                           testMovingThePageAfterWriting … release-gate.sh timing`. Not a timing verdict for a release
#   WOL_GATE_SPEED_ENV      more settings for that run, as TEST_RUNNER_NAME=value words (WOL_SPEED_RUNS, WOL_SPEED_FELT)
#   WOL_GREEN               where green builds are kept (default <main checkout>/.local/green)
#   WOL_GATE_RESUME         an earlier run's folder whose passes stand (land.sh sets it only when
#                           that run tested the same app inputs)
#   WOL_TIMING_MAX_LOAD     the one-minute load a timing step by itself waits to get under (default 25)
#   WOL_TIMING_WAIT         how long it waits for that, in seconds (default 600)
#   WOL_GATE_FLAKY          the ledger of second-try passes and failures (default
#                           <ledgers>/flaky.tsv; gate-flaky.py)
#   WOL_GATE_LEDGERS        the folder of durations.tsv and flaky.tsv (default <main checkout>/.local/release-gate;
#                           a WOL_GATE_ONLY run from another checkout: that checkout's .local/release-gate)
#   WOL_GATE_FAILURES       where each failed try says why (default <ledgers>/failures.tsv): when, run, commit,
#                           build, item, try, how it ended, the Mac's load, an error line. It quotes tests, so it
#                           stays out of Git, and nothing of SpeedUITests' (his real study) goes in
#   DEVELOPER_DIR           default /Applications/Xcode.app, whatever xcode-select says
#
# Never point it at the real study: the simulators get scratch copies only. Every compile runs in
# the shared lock (/tmp/wol-xcodebuild.lock); the test runs don't, one item per simulator at a time.
set -u -o pipefail

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
STAMP="$(date +%Y%m%d-%H%M%S)"
OUT="${WOL_GATE_OUT:-$MAIN/.local/release-gate/$STAMP}"
QA_STORE="${WOL_GATE_QA_STORE:-$MAIN/.local/native-qa/store}"
NASB95="${WOL_GATE_NASB95:-$HOME/40 Notes 3.0 (obsidian)/01 Bible/NASB95}"
DATA_HOME="$HOME/Library/Application Support/Words of Life"
REFERENCE_FILES=(nasb95-notes differ people crossrefs wordstudy nasb_align renderings variants facsimiles atlas linguistics sermons vault meaning books subjects library)
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
BUNDLE="$WOL_BUNDLE_ID"
DEVICE_TYPE="com.apple.CoreSimulator.SimDeviceType.iPad-Air-13-inch-M4"
RUNTIME="com.apple.CoreSimulator.SimRuntime.iOS-26-5"
DERIVED="${WOL_GATE_DERIVED:-$NATIVE/build/gate}"
RELEASE_DD="$DERIVED"
HOOKS_DD="$DERIVED-hooks"
MAC_DD="$DERIVED-mac"
INK_DD="$DERIVED-handwriting"
SHIP_MAC_DD="$DERIVED-ship-mac"
SHIP_IPAD_DD="$DERIVED-ship-ipad"
PUBLIC_IOS_DD="$DERIVED-public-ios"
PUBLIC_MAC_DD="$DERIVED-public-mac"
SHIP_MAC_APP="$SHIP_MAC_DD/Build/Products/Release/Words of Life.app"
SHIP_IPAD_APP="$SHIP_IPAD_DD/Build/Products/Release-iphoneos/WordsOfLife.app"
LOCK=/tmp/wol-xcodebuild.lock
GREEN="${WOL_GREEN:-$MAIN/.local/green}"
# The team's ledgers (each item's last time, which orders the queue; the second-try passes gate-flaky.py counts) take
# what landings and the gates run for them find. A run that picks its items by hand (WOL_GATE_ONLY) from a checkout
# other than the main one is someone's experiment on code that may be slower or broken: it keeps its own ledgers in
# its checkout's .local, so it can't reorder the real queue or skew the flake counts. WOL_GATE_LEDGERS says where.
HERE="$(cd "$NATIVE/.." && pwd)"
if [ -n "${WOL_GATE_ONLY:-}" ] && [ "$HERE" != "$MAIN" ]; then LEDGERS="${WOL_GATE_LEDGERS:-$HERE/.local/release-gate}"
else LEDGERS="${WOL_GATE_LEDGERS:-$MAIN/.local/release-gate}"; fi
DURATIONS="$LEDGERS/durations.tsv"
FLAKY="${WOL_GATE_FLAKY:-$LEDGERS/flaky.tsv}"
# Why each try failed (keep_failure), beside the ledgers because land.sh deletes all but the newest gate folders.
FAILURES="${WOL_GATE_FAILURES:-$LEDGERS/failures.tsv}"
TIMING_MAX_LOAD="${WOL_TIMING_MAX_LOAD:-25}"
TIMING_WAIT="${WOL_TIMING_WAIT:-600}"
LSREGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
# What the builds are made from, as one hash: the app's inputs (native/ but its tools and notes,
# shared/, and the files outside native/ its project names) at a clean commit; nothing for a
# checkout with changes git hasn't committed there. Builds stamped with the same hash are reused.
inputs_stamp() {
    local root="$NATIVE/.." files
    files="$(grep -o -E 'path: \.\./[^ ]+' "$NATIVE/project.yml" | sed 's|path: \.\./||' | sort -u)"
    # shellcheck disable=SC2086 # the project's own paths, one word each
    [ -z "$(git -C "$root" status --porcelain -- native shared $files)" ] || return 1
    # shellcheck disable=SC2086
    git -C "$root" ls-tree -r HEAD -- native shared $files | grep -v -E $'\tnative/tools/|\\.md$' | shasum | cut -c1-40
}
# `release-gate.sh __inputs`: that hash alone, for land.sh to tell whose builds the derived data
# holds. Answered here, before the run makes its folder or checks its stores.
if [ "${1:-}" = __inputs ]; then inputs_stamp; exit $?; fi

STEPS=("$@")
[ ${#STEPS[@]} -eq 0 ] && STEPS=(build mac release hooks)
mkdir -p "$OUT/results" "$OUT/stores" "$(dirname "$DURATIONS")"
REPORT="$OUT/report.tsv"
# passed/failed/skipped/seconds are the last attempt's; the note has every earlier one.
[ -f "$REPORT" ] || printf 'class\tbuild\tresult\tpassed\tfailed\tskipped\tseconds\tnote\n' > "$REPORT"

log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$OUT/gate.log"; }
want() { local s; for s in "${STEPS[@]}"; do [ "$s" = "$1" ] && return 0; done; return 1; }
die() { log "GATE STOPPED: $*"; exit 2; }
# A gate run: every step, nothing picked by hand. It passes at its tier; only the full tier is a full run.
gate_run() { want build && want mac && want release && want hooks && [ -z "${WOL_GATE_ONLY:-}" ]; }
simulators_wanted() { want release || want hooks || want timing; }
timing_alone() { want timing && ! want mac && ! want release && ! want hooks; }
load_now() { sysctl -n vm.loadavg | awk '{print $2}'; }
# A line quoted from a test or from simctl: short, in quotes, and without the capitals land.sh and
# team_metrics.py read as a verdict of the gate's own.
quoted() {
    LC_ALL=C sed -E $'s/[\t\r]/ /g; s/RELEASE GATE/Release gate/g; s/GATE STOPPED/Gate stopped/g; s/PARTIAL RUN/Partial run/g; s/FAIL/Fail/g; s/GREEN/Green/g' \
        | LC_ALL=C cut -c1-300 | LC_ALL=C sed 's/^/"/; s/$/"/'
}
TIER="${WOL_GATE_TIER:-full}"
timing_alone && TIER=full # the timing step's own items aren't a tier's
case "$TIER" in smoke|area|full) ;; *) die "WOL_GATE_TIER is '$TIER': smoke, area or full" ;; esac
full_run() { gate_run && [ "$TIER" = full ]; }
SHIP="${WOL_GATE_SHIP:-$(gate_run && echo 1 || echo 0)}"
PUBLIC="${WOL_GATE_PUBLIC:-$(gate_run && echo 1 || echo 0)}"

# WOL_GATE_QUEUE=1: the iPad items this tier would run, one a line, and nothing run.
QUEUE_ONLY="${WOL_GATE_QUEUE:-0}"
if [ "$QUEUE_ONLY" != 1 ]; then
    for path in "$QA_STORE/Study.store" "$QA_STORE/Library.sqlite"; do
        [ -s "$path" ] || die "no scratch study at $QA_STORE (set WOL_GATE_QA_STORE)"
    done
    [ -d "$NASB95" ] || die "no NASB95 folder at $NASB95 (set WOL_GATE_NASB95)"
fi

# MARK: Building

# One build, by name, into its log; the caller holds the shared lock.
build_one() {
    local name="$1"; shift
    (cd "$NATIVE" && xcodebuild -project WordsOfLife.xcodeproj COMPILER_INDEX_STORE_ENABLE=NO "$@") > "$OUT/build-$name.log" 2>&1
}

# Every build at once, run as `lockf <lock> release-gate.sh __builds`: one hold of the lock keeps
# other chats' compiles out while these share the machine, and each build has its own derived data.
build_all() {
    local pids=() names=() i status=0
    build_one release CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifeUITests -configuration Release \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$RELEASE_DD" ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
        build-for-testing & pids+=($!); names+=(release)
    build_one hooks CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifeUITests -configuration Release \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$HOOKS_DD" ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
        'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG CLOUD_SYNC' build-for-testing & pids+=($!); names+=(hooks)
    build_one handwriting CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifeHandwritingTests \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath "$INK_DD" ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
        build-for-testing & pids+=($!); names+=(handwriting)
    build_one mac CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifeTests -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$MAC_DD" build-for-testing & pids+=($!); names+=(mac)
    if [ "$SHIP" = 1 ]; then
        # What ships, signed as tools/run-mac.sh and the iPad installs build it.
        build_one ship-mac -scheme WordsOfLifeMac -configuration Release -destination 'platform=macOS,arch=arm64' \
            -derivedDataPath "$SHIP_MAC_DD" -allowProvisioningUpdates build & pids+=($!); names+=(ship-mac)
        build_one ship-ipad -scheme WordsOfLife -configuration Release -destination 'generic/platform=iOS' \
            -derivedDataPath "$SHIP_IPAD_DD" -allowProvisioningUpdates build & pids+=($!); names+=(ship-ipad)
    fi
    if [ "$PUBLIC" = 1 ]; then
        # The public edition (PUBLIC_EDITION, its own targets): compiled, never signed or kept.
        # The two folders it bundles (the free library, the BSB) are testflight.sh's to fill; here
        # they only have to be there, so empty ones are made when missing and nothing of his is read.
        mkdir -p "$NATIVE/build/public-library" "$NATIVE/build/public-bible"
        build_one public-ios CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifePublic -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath "$PUBLIC_IOS_DD" ONLY_ACTIVE_ARCH=YES ARCHS=arm64 \
            build & pids+=($!); names+=(public-ios)
        build_one public-mac CODE_SIGNING_ALLOWED=NO -scheme WordsOfLifePublicMac -configuration Debug \
            -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PUBLIC_MAC_DD" \
            build & pids+=($!); names+=(public-mac)
    fi
    for i in "${!pids[@]}"; do
        if wait "${pids[$i]}"; then echo "${names[$i]} ok"; else echo "${names[$i]} FAILED (build-${names[$i]}.log)"; status=1; fi
    done
    return $status
}

if [ "${1:-}" = __builds ]; then build_all; exit $?; fi


built_already() { # stamp: every build this run needs is there, made from these inputs
    [ -n "$1" ] && [ "$(cat "$DERIVED.inputs" 2>/dev/null)" = "$1" ] || return 1
    local dd
    for dd in "$RELEASE_DD" "$HOOKS_DD" "$INK_DD" "$MAC_DD"; do ls "$dd"/Build/Products/*.xctestrun >/dev/null 2>&1 || return 1; done
    [ "$PUBLIC" != 1 ] || [ "$(cat "$DERIVED.public" 2>/dev/null)" = "$1" ] || return 1
    [ "$SHIP" = 1 ] || return 0
    [ -d "$SHIP_MAC_APP" ] && [ -d "$SHIP_IPAD_APP" ] && [ "$(cat "$DERIVED.ship" 2>/dev/null)" = "$1" ]
}

stack_of() { otool -l "$1" | awk '/cmd LC_MAIN/{m=1} m && /stacksize/{print $2; exit}'; }

check_stack() { # the iPad's 1 MB main stack in a built app
    local app="$1/Build/Products/Release-iphonesimulator/WordsOfLife.app" size
    size="$(stack_of "$app/$(/usr/libexec/PlistBuddy -c 'Print :CFBundleExecutable' "$app/Info.plist")")"
    [ "$size" = "1048576" ] || die "$app has a main stack of '${size:-default}', not 1048576"
    log "stack ok (1048576) in $app"
}

# MARK: Simulators

# simctl, never waited on for longer than it is given; what it says on stderr is kept in simctl.log
# (stdout carries the UDID).
sim() { # seconds, then simctl's arguments
    local limit="$1"; shift
    printf '%s simctl %s\n' "$(date +%H:%M:%S)" "$*" >> "$OUT/simctl.log"
    timeout "$limit" xcrun simctl "$@" 2>> "$OUT/simctl.log"
}
simctl_said() { # simctl's own last words, quoted (nothing when it said nothing)
    grep -v -E '^[0-9:]{8} simctl ' "$OUT/simctl.log" 2>/dev/null | grep . | tail -1 | quoted
}

# Where the simulators are written down: sims/<letter> from the moment one exists (what cleanup
# deletes), ready/<letter> once it can run a test.
BOOT_LIMIT=300
SIM_FAILED=""  # what went wrong with the last simulator, in words
FRESH_UDID=""  # the simulator refresh_simulator left ready: the one it was given, or its replacement

# Booted, with WOL_LOCAL_ONLY set and read back as 1: a Release build would start CloudKit without it
# (apps XCUITest launches inherit it). Up to 2026-12-12 a boot that ran past its 300 s went on to its
# test anyway, with the setting never made, and the note said it "couldn't be erased".
ready_simulator() { # udid: or SIM_FAILED
    sim 120 boot "$1" >/dev/null # (one that is booted already says so and fails: bootstatus decides)
    if ! sim "$BOOT_LIMIT" bootstatus "$1" -b >/dev/null; then SIM_FAILED="it didn't finish booting in $BOOT_LIMIT s"; return 1; fi
    sim 60 spawn "$1" launchctl setenv WOL_LOCAL_ONLY 1 >/dev/null
    if [ "$(sim 60 spawn "$1" launchctl getenv WOL_LOCAL_ONLY)" != 1 ]; then SIM_FAILED="WOL_LOCAL_ONLY couldn't be set in it"; return 1; fi
    screen_up "$1"
}

# Its screen past the start-up logo. bootstatus can say "booted" while the display is stuck on it: on
# 2026-12-13 a test began 35 s after that, the logo stayed up to its end, and its tap found the tab
# "not hittable". Four booted at once were past it in 5 s at the most, at a load of 450. A screen that
# was never photographed is let through, and the log says so: only a picture of the logo is a fault.
SCREEN_LIMIT=60
screen_up() { # udid: or SIM_FAILED
    local shot="$OUT/screen-$1.bmp" dark="" seen="" until=$((SECONDS + SCREEN_LIMIT))
    while :; do
        rm -f "$shot"
        sim 20 io "$1" screenshot --type=bmp "$shot" >/dev/null
        dark="$(python3 "$NATIVE/tools/screen-dark.py" "$shot" 2>/dev/null)"
        if [ -n "$dark" ] && awk -v d="$dark" 'BEGIN { exit !(d < 0.5) }'; then rm -f "$shot"; return 0; fi
        [ -z "$dark" ] || seen=1
        [ "$SECONDS" -lt "$until" ] || break
        sleep 1
    done
    rm -f "$shot"
    if [ -z "$seen" ]; then log "[$1] its screen couldn't be photographed in $SCREEN_LIMIT s: going on"; return 0; fi
    SIM_FAILED="its screen still showed the start-up logo after $SCREEN_LIMIT s"
    return 1
}

delete_simulator() { # letter: its simulator gone, or still written down for cleanup to delete
    local udid
    udid="$(cat "$OUT/sims/$1" 2>/dev/null)"
    rm -f "$OUT/ready/$1"
    [ -n "$udid" ] || return 0
    mv "$OUT/sims/$1" "$OUT/sims/$1-$udid"
    sim 120 shutdown "$udid" >/dev/null
    if sim 120 delete "$udid" >/dev/null; then rm -f "$OUT/sims/$1-$udid"; fi
}

make_simulator() { # letter: made, written down before it boots, and ready; or SIM_FAILED
    local udid
    udid="$(sim 120 create "WOL gate $1 $STAMP" "$DEVICE_TYPE" "$RUNTIME")" && [ -n "$udid" ] || { SIM_FAILED="simctl couldn't create it"; return 1; }
    # No folder to write it in: the run ended meanwhile, and nothing would ever delete it.
    if ! printf '%s\n' "$udid" 2>/dev/null > "$OUT/sims/$1"; then sim 120 delete "$udid" >/dev/null; SIM_FAILED="the run ended"; return 1; fi
    if ! ready_simulator "$udid"; then delete_simulator "$1"; return 1; fi
    printf '%s\n' "$udid" > "$OUT/ready/.$1" && mv "$OUT/ready/.$1" "$OUT/ready/$1"
}

letter_of() { # udid
    local file
    for file in "$OUT"/sims/[A-H]; do [ "$(cat "$file" 2>/dev/null)" = "$1" ] && { basename "$file"; return; }; done
    return 1
}

# A failed item runs again on its simulator erased (its settings, Windowed Apps' remembered window
# sizes and every app gone) and booted afresh, so what earlier items left there can't fail it twice:
# on 2026-10-17 testMemoryAnswersInEachInputModeWideTurnedAndNarrow failed both tries on a simulator
# that had run window sweeps all afternoon, and passed on another.
# A boot that runs out of time is waited for once more (the erase is done); a simulator that still
# won't boot, or can't be erased, is deleted and another made in its place. FRESH_UDID says which one is
# ready. With none, SIM_FAILED says why, and nothing may run: 11 of the 21 reruns started on a
# simulator still booting failed (2026-11-28 to 12-12).
refresh_simulator() { # udid
    local letter why
    FRESH_UDID="$1"
    sim 120 shutdown "$1" >/dev/null
    if sim 120 erase "$1" >/dev/null; then
        ready_simulator "$1" && return 0
        log "[$1] erased, but $SIM_FAILED: waiting once more"
        ready_simulator "$1" && return 0
        why="$SIM_FAILED"
    else why="it couldn't be erased"; fi
    letter="$(letter_of "$1")" || { SIM_FAILED="$why"; return 1; }
    log "[$1] $why: making another simulator in its place"
    delete_simulator "$letter"
    boot_one "$letter" & wait $! # (its own process, as in boot_simulators: this worker stopped, it still deletes what it made)
    if [ -s "$OUT/ready/$letter" ]; then FRESH_UDID="$(cat "$OUT/ready/$letter")"; return 0; fi
    SIM_FAILED="$why, and another in its place didn't come up"
    return 1
}

simulator_count() { # as many as free memory holds at about 5 GB each, keeping 8 GB spare: 2 to 4
    # Never more than 4, a number set by hand included (the author, 2026-11-08): eight filled the swap, and
    # the Mac then ran everything 3 to 4 times slower for hours after a gate.
    local total free n
    if [ -n "${WOL_GATE_SIMULATORS:-}" ]; then
        n=$WOL_GATE_SIMULATORS
    else
        total=$(( $(sysctl -n hw.memsize) / 1073741824 ))
        free=$(memory_pressure 2>/dev/null | awk -F': ' '/free percentage/ {print $2 + 0}')
        n=$(( (total * ${free:-50} / 100 - 8) / 5 ))
        [ $n -lt 2 ] && n=2
    fi
    [ $n -gt 4 ] && n=4
    echo $n
}

# Boots the simulators, all together (while the builds run) or one at a time. It waits for the boots
# it started and nothing else: a bare `wait` in the main shell waited for the Mac suite as well, so
# the second go of 2026-12-08 sat 9 and 13 minutes with nothing to boot.
boot_simulators() { # how many, then `one` for one at a time
    local n="$1" how="${2:-together}" letters=(A B C D E F G H) i pids=()
    mkdir -p "$OUT/sims" "$OUT/ready"
    for ((i = 0; i < n; i++)); do
        if [ "$how" = one ] && [ "$i" -gt 0 ] && queue_done; then break; fi
        boot_one "${letters[$i]}" & pids+=($!) # (always its own process: stopped mid-boot, it still deletes what it made)
        if [ "$how" = one ]; then wait "${pids[$i]}"; fi
    done
    for i in ${pids[@]+"${pids[@]}"}; do wait "$i"; done
}
boot_one() { make_simulator "$1" || log "simulator $1: $SIM_FAILED; simctl said $(simctl_said)"; }

read_sims() { # SIMS: the simulators that are ready now, replacements included
    local file
    SIMS=()
    for file in "$OUT"/ready/*; do [ -s "$file" ] && SIMS+=("$(cat "$file")"); done
    return 0
}

container() { xcrun simctl get_app_container "$1" "$BUNDLE" data; }

fresh_install() { # udid derived-data: the app with an empty container (no study, no preferences)
    xcrun simctl terminate "$1" "$BUNDLE" >/dev/null 2>&1
    xcrun simctl uninstall "$1" "$BUNDLE" >/dev/null 2>&1
    xcrun simctl install "$1" "$2/Build/Products/Release-iphonesimulator/WordsOfLife.app" || return 1
}

add_reference() { # the reference files, by name (never *.sqlite3: the data home holds study backups too)
    local ref name
    ref="$(container "$1")/Documents/Reference"
    mkdir -p "$ref"
    for name in "${REFERENCE_FILES[@]}"; do
        [ -f "$DATA_HOME/$name.sqlite3" ] && cp -c "$DATA_HOME/$name.sqlite3" "$ref/"
    done
}

add_import() { # NASB95 for a study that starts empty
    local import
    import="$(container "$1")/Documents/Import"
    mkdir -p "$import"
    cp -cR "$NASB95" "$import/"
}

COPY_FAILED=75 # copy_study's own answer when sqlite couldn't copy a store: the one failure tried again for nothing

copy_study() { # destination folder, source (default the QA study's snapshot): a consistent scratch copy
    local from="${2:-$QA_SNAPSHOT}" db open
    mkdir -p "$1"
    for db in Study.store Library.sqlite; do
        # With the app quit a store has no -wal, and mode=ro alone can't open it ("unable to open database file").
        # (His real study comes this way too, from speed_attempt: never immutable while a -wal is there, even an
        # empty one, because the running app may be writing it.)
        open="mode=ro"; [ -e "$from/$db-wal" ] || open="immutable=1"
        sqlite3 "file:$from/$db?$open" ".backup '$1/$db'" || return "$COPY_FAILED"
    done
    if [ -d "$from/.Study_SUPPORT" ]; then cp -cR "$from/.Study_SUPPORT" "$1/" || return 1; fi
    if [ -f "$from/Study.schema" ]; then cp "$from/Study.schema" "$1/" || return 1; fi
    return 0
}

# The QA study is copied once, before any item runs, and the items copy that: plain files with no
# -wal, which copy_study opens without a lock. The store itself keeps empty -wal files, and four
# copies opening it in the same moment fought over its recovery lock: "database is locked" spent the
# first try of 24 items between 2026-11-28 and 12-12 (tests/test_gate_tools.py does it with real stores).
# Only the QA study is ever opened this way.
QA_SNAPSHOT="$OUT/qa-study"
snapshot_study() {
    local try db open good
    for try in 1 2 3; do
        [ "$try" = 1 ] || sleep 5
        rm -rf "$QA_SNAPSHOT"
        mkdir -p "$QA_SNAPSHOT"
        good=1
        for db in Study.store Library.sqlite; do
            open="immutable=1"; [ ! -s "$QA_STORE/$db-wal" ] || open="mode=ro" # something in its -wal: read with it, and wait for the lock
            sqlite3 -cmd '.timeout 30000' "file:$QA_STORE/$db?$open" ".backup '$QA_SNAPSHOT/$db'" || { good=0; break; }
            [ "$(sqlite3 "file:$QA_SNAPSHOT/$db?immutable=1" 'PRAGMA quick_check' 2>&1)" = ok ] || { good=0; break; }
        done
        [ "$good" = 1 ] || { log "the QA study's copy failed or isn't sound (try $try of 3)"; continue; }
        if [ -d "$QA_STORE/.Study_SUPPORT" ]; then cp -cR "$QA_STORE/.Study_SUPPORT" "$QA_SNAPSHOT/" || continue; fi
        if [ -f "$QA_STORE/Study.schema" ]; then cp "$QA_STORE/Study.schema" "$QA_SNAPSHOT/" || continue; fi
        return 0
    done
    return 1
}

# An item's copy of the QA study. sqlite failing to copy it says nothing about the app, so it is tried
# three times and costs the item none of its own tries; the half-made copy goes before each one.
# (Only for an item's scratch folder or a simulator's fresh container: it deletes the destination, so it
# refuses his own data folder, and a container simctl couldn't name.)
copy_qa_study() { # destination folder
    local try rc=0
    case "$1" in "$HOME/Library/Application Support"*|"/Library/"*|"") log "not a scratch folder: '$1'"; return 1 ;; esac
    for try in 1 2 3; do
        [ "$try" = 1 ] || { log "the QA study's copy failed (try $((try - 1)) of 3): again"; sleep 2; }
        rm -rf "$1"
        copy_study "$1"; rc=$?
        if [ "$rc" = 0 ]; then [ "$try" = 1 ] || note+="the study's copy took $try tries; "; return 0; fi
        [ "$rc" = "$COPY_FAILED" ] || return "$rc"
    done
    return "$rc"
}

populate() { # udid: the scratch study in the app's own Native folder, opened once (migrated)
    local native waited=0
    native="$(container "$1")/Library/Application Support/Words of Life/Native"
    copy_qa_study "$native" || return $?
    rm -f "$native/Study.schema"
    xcrun simctl launch "$1" "$BUNDLE" >/dev/null 2>&1
    # The app records the store's schema once it has opened (and migrated) it.
    while [ ! -s "$native/Study.schema" ] && [ $waited -lt 180 ]; do sleep 1; waited=$((waited + 1)); done
    sleep 5
    xcrun simctl terminate "$1" "$BUNDLE" >/dev/null 2>&1
    [ -s "$native/Study.schema" ] || { log "[$1] the scratch study didn't open within 180 s"; return 1; }
}

# prepare kind udid derived-data: a fresh install set up as the item needs. When it can't, SETUP_FAILED
# says what failed, and it returns COPY_FAILED only for sqlite's copy of the study.
SETUP_FAILED=""
prepare() {
    local rc=0
    SETUP_FAILED="the app wasn't installed"
    fresh_install "$2" "$3" || return 1
    SETUP_FAILED="its files weren't put in place"
    case "$1" in
        populated) add_reference "$2"
                   populate "$2" || { rc=$?
                       if [ "$rc" = "$COPY_FAILED" ]; then SETUP_FAILED="the study's copy failed"; else SETUP_FAILED="the app didn't open the study"; fi
                       return "$rc"; } ;;
        empty) add_import "$2"; add_reference "$2" ;;
        responsiveness) add_import "$2"; mkdir -p "$(container "$2")/Documents/Reference"
                        cp -c "$DATA_HOME/library.sqlite3" "$(container "$2")/Documents/Reference/" ;;
        seeded) SETUP_FAILED="the drawing seed failed"
                (cd "$NATIVE" && python3 tools/seed-drawing-launch.py "$2") >/dev/null || return 1 ;;
    esac
}

# MARK: Recording a run

summary() { # passed failed skipped of a result bundle
    xcrun xcresulttool get test-results summary --path "$1" --compact 2>/dev/null | python3 -c '
import json, sys
try:
    s = json.load(sys.stdin)
    print(s.get("passedTests", 0), s.get("failedTests", 0), s.get("skippedTests", 0))
except Exception:
    print("0 1 0")'
}

limit_for() { # key: seconds a run may take before it counts as stalled
    local last
    last="$(awk -F'\t' -v k="$1" '$1 == k {t = $2} END {print t + 0}' "$DURATIONS" 2>/dev/null)"
    [ $((3 * ${last:-0})) -gt 600 ] && echo $((3 * last)) || echo 600
}

# A class added after the last `xcodegen generate`, or a misspelt or renamed one, runs "Executed 0
# tests" and xcodebuild exits 0 (SystemExtensionsUITests, 2026-11-01). tests-ran.sh reads the log;
# a run that never got to testing (no "Executed" line) isn't this, and fails on its own counts.
none_ran() { # log name: true, and says so, when the run executed no tests
    local said status
    said="$(bash "$NATIVE/tools/tests-ran.sh" "$1" "$2" 2>&1)"; status=$?
    [ "$status" = 1 ] || return 1
    log "$said"
}
NONE_RAN="no tests ran: run xcodegen generate in native/ (or check the name)"

# key seconds: an item's own test run, for the next run's order and its stall limit (limit_for). Never
# the erasing, booting and copying before it: a slow set-up would raise the limit for a test that stalls.
took() {
    printf '%s\t%s\n' "$1" "$2" >> "$OUT/durations.tsv"
}

# xcodebuild killed from outside before any test began (SIGKILL within seconds of starting: 2026-12-02
# the Mac suite, 2026-12-08 ReaderTypeUITests; who sent it isn't known) is started once more, as
# nothing was tested. All of it must hold: killed, soon, no test begun in its log, no results, and that
# xcodebuild really gone. Its log is written as it goes (NSUnbufferedIO=YES), or a kill in mid-test could
# leave a log as short. The gate's own stall limit (124), a crash, a bootstrap failure, or a kill after
# a test began is a failure like any other.
KILLED_WITHIN=30
killed_before_a_test() { # status seconds results-name
    [ "$1" = 137 ] && [ "$2" -le "$KILLED_WITHIN" ] || return 1
    local file="$OUT/results/$3"
    [ -f "$file.log" ] || return 1
    if grep -q -E "Test Suite|Test Case|Testing started" "$file.log"; then return 1; fi
    if has_results "$file.xcresult"; then return 1; fi
    if pgrep -f -- "-resultBundlePath $file.xcresult" >/dev/null 2>&1; then return 1; fi
}
has_results() { # a result bundle that was finished, or that can be read
    [ -e "$1" ] || return 1
    [ ! -e "$1/Info.plist" ] || return 0
    xcrun xcresulttool get test-results summary --path "$1" --compact 2>/dev/null | python3 -c 'import json, sys; json.load(sys.stdin)' 2>/dev/null
}
KILLED_NOTE="xcodebuild was killed before any test began, and started once more; "
set_killed_aside() { # results-name: the killed run's log kept, its half-made results gone
    mv "$OUT/results/$1.log" "$OUT/results/$1-killed.log"
    rm -rf "$OUT/results/$1.xcresult"
}

how_it_ended() { # status seconds limit results-name
    case "$1" in
        124) echo "stopped at its $3 s limit" ;;
        137) echo "xcodebuild was killed (status 137) after $2 s" ;;
        *) if grep -q -E 'Restarting after unexpected exit|crashed with signal' "$OUT/results/$4.log" 2>/dev/null; then echo "a crash (status $1) after $2 s"
           elif ! grep -q -E 'Test Suite|Test Case' "$OUT/results/$4.log" 2>/dev/null; then echo "no test began (status $1) after $2 s"
           else echo "its tests ended (status $1) after $2 s"; fi ;;
    esac
}

result_failures() { # bundle: Class/test<TAB>what it said, for each failure in a result bundle
    xcrun xcresulttool get test-results summary --path "$1" --compact 2>/dev/null | python3 -c '
import json, sys
try:
    failures = json.load(sys.stdin).get("testFailures", [])
except Exception:
    failures = []
for failure in failures:
    name = str(failure.get("testIdentifierString") or failure.get("testName") or "?").split("(")[0]
    print(name + "\t" + " ".join(str(failure.get("failureText") or "").split()))'
}

error_lines() { # results-name [mac]: what its tests said as they failed, twelve lines at most
    local file="$OUT/results/$1" said="" what='error: -\[|-\[[^]]*\] : Test skipped' # (the gate fails an iPad item's skip)
    if [ "${2:-}" = mac ]; then # its results first: a crash is named nowhere else; its skips are optional
        said="$(result_failures "$file.xcresult" | tr '\t' ' ' | sort -u)" what='error: -\['
    fi
    [ -n "$said" ] || said="$(LC_ALL=C grep -h -E "$what" "$file.log" 2>/dev/null | LC_ALL=C sed -E 's/^.*(error: |: )-\[[A-Za-z0-9_]+\.([^]]*)\] : /\2: /' | LC_ALL=C sort -u)"
    [ -n "$said" ] || said="$(result_failures "$file.xcresult" | tr '\t' ' ' | sort -u)"
    # Nothing from a test: the log's last words (a run that never got to one).
    [ -n "$said" ] || said="$(LC_ALL=C grep . "$file.log" 2>/dev/null | tail -2)"
    LC_ALL=C grep . <<< "$said" | head -12 | quoted
}

# Why a try failed: how it ended, the Mac's load and the tests' own lines, in gate.log and in
# $FAILURES, which outlives the gate's folder (up to 2026-12-12 most causes were lost with it). Never
# in report.tsv: landing_record.py commits its notes, and an assertion can quote a study. Never for SpeedUITests.
keep_failure() { # item build try how [results-name [mac]]
    local item="$1" build="$2" try="$3" how="$4" load line
    load="$(load_now)"
    log "why: $build $item, try $try: $how; load $load"
    while IFS= read -r line; do
        [ -z "$line" ] || log "why:     $line"
        printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$(date +%Y-%m-%dT%H:%M:%S%z)" "$(basename "$(dirname "$OUT")")/$(basename "$OUT")" \
            "$(cut -c1-7 "$OUT/commit" 2>/dev/null)" "$build" "$item" "$try" "$how" "$load" "$line" >> "$FAILURES"
    done <<< "$([ -z "${5:-}" ] || error_lines "$5" "${6:-}")"
}

# MARK: The Mac

mac_test() { # name, then -only-testing/-skip-testing: one run of the Mac logic suite
    local name="$1"; shift
    (cd "$NATIVE" && NSUnbufferedIO=YES TEST_RUNNER_WOL_RELEASE_GATE=1 xcodebuild test-without-building -collect-test-diagnostics never -project WordsOfLife.xcodeproj \
        -scheme WordsOfLifeTests -destination 'platform=macOS,arch=arm64' -derivedDataPath "$MAC_DD" "$@" \
        -resultBundlePath "$OUT/results/$name.xcresult" > "$OUT/results/$name.log" 2>&1)
}

# The Mac logic suite runs beside the simulators, all but its timing baselines: under that load the
# launch baseline measured 609 ms against a 458 ms limit (2026-10-17), and the work wasn't slower.
# The suite keeps its private-fixture probes (export samples, real chapters, the copied-study audit,
# the mark and handwriting benchmarks) optional.
mac_suite() {
    local began=$SECONDS passed failed skipped result note killed="" ran_at rc
    if resumed "Mac logic suite"; then return 0; fi
    log "Mac logic suite with the gate on (its timing baselines are the timing step's), load $(load_now)"
    touch "$OUT/results/mac.began"
    ran_at=$SECONDS
    mac_test mac -skip-testing:WordsOfLifeTests/PerformanceBaselineTests; rc=$?
    if killed_before_a_test "$rc" $((SECONDS - ran_at)) mac; then
        log "Mac: $KILLED_NOTE"
        killed="$KILLED_NOTE"
        set_killed_aside mac
        ran_at=$SECONDS
        mac_test mac -skip-testing:WordsOfLifeTests/PerformanceBaselineTests; rc=$?
    fi
    read -r passed failed skipped <<< "$(summary "$OUT/results/mac.xcresult")"
    result=$([ "$failed" = 0 ] && [ "$passed" -gt 0 ] && echo PASS || echo FAIL)
    note=""; none_ran "$OUT/results/mac.log" "Mac logic suite" && result=FAIL note="$NONE_RAN"
    if [ "$result" = FAIL ] && [ -z "$note" ]; then
        keep_failure "Mac logic suite" Debug 1 "$(how_it_ended "$rc" $((SECONDS - ran_at)) - mac)" mac mac
        if [ "$failed" -gt 0 ]; then mac_rerun; fi
    fi
    printf 'Mac logic suite\tDebug\t%s\t%s\t%s\t%s\t%s\t%s\n' "$result" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$killed$note" >> "$REPORT"
    log "Mac: $result ($passed passed, $failed failed, $skipped optional skips)"
    [ "$result" != FAIL ]
}

mac_failed_tests() { # log: Class/test for each test xcodebuild said failed, one a line
    grep -o -E "Test Case '-\[WordsOfLifeTests\.[A-Za-z0-9_]+ [A-Za-z0-9_]+\]' failed" "$1" \
        | sed -E "s/.*WordsOfLifeTests\.([A-Za-z0-9_]+) ([A-Za-z0-9_]+)\].*/\1\/\2/" | sort -u
}

# The failed tests by the suite's results, or by the list its log ends with: a crash is named in both
# and in none of the "Test Case … failed" lines mac_failed_tests reads.
mac_named_failures() {
    local names
    names="$(result_failures "$OUT/results/mac.xcresult" | cut -f1 | grep -E '^[A-Za-z0-9_]+/[A-Za-z0-9_]+$' | sort -u)"
    [ -n "$names" ] || names="$(sed -n '/^Failing tests:/,/^$/p' "$OUT/results/mac.log" | sed -n -E 's/^[[:space:]]+(WordsOfLifeTests[.\/])?([A-Za-z0-9_]+)[.\/]([A-Za-z0-9_]+)(\(\))?$/\2\/\3/p' | sort -u)"
    [ -z "$names" ] || printf '%s\n' "$names"
}

# A suite that isn't run again says which tests failed, and a crash's report is named while it is
# still where macOS wrote it. Four crashes up to 2026-12-08 read only "4056 passed, 2 failed".
mac_failure_note() { # why it isn't run again; sets note
    local names report
    names="$(mac_named_failures)"
    note="first run: $failed failed"
    [ -z "$names" ] || note+=" ($(head -"$MAC_RERUN_MOST" <<< "$names" | tr '\n' ' ' | sed 's/ $//'))"
    note+=", $1: not run again; "
    log "Mac: $note"
    # Written while this suite ran; another checkout's tests can crash in those minutes too, so it says no more.
    while IFS= read -r report; do
        [ -z "$report" ] || log "Mac: a crash report written while the suite ran: $report"
    done < <(find "$HOME/Library/Logs/DiagnosticReports" -maxdepth 1 -name 'xctest-*.ips' -newer "$OUT/results/mac.began" 2>/dev/null | sort | tail -3)
}

# The Mac suite's failed tests, once more and alone, as an iPad item gets a second try. It runs
# beside the simulators, and up to 2026-12-02 it failed 50 gates on one to three tests of about
# 3,700, different ones each time, the same branch passing on its next landing (26 of those gates
# failed on nothing else). More than MAC_RERUN_MOST failures, or a count the log's names don't
# match (a crash), is no flake: it stays failed, with its tests named. Sets mac_suite's result, counts and note.
MAC_RERUN_MOST=10
mac_rerun() {
    local names count only=() name rp rf rs
    names="$(mac_failed_tests "$OUT/results/mac.log")"
    count="$(grep -c . <<< "$names")"
    if [ "$count" != "$failed" ]; then mac_failure_note "the log names $count of them as ordinary failures (a crash, or a run cut short)"; return; fi
    if [ "$count" -gt "$MAC_RERUN_MOST" ]; then mac_failure_note "more than $MAC_RERUN_MOST"; return; fi
    while IFS= read -r name; do only+=("-only-testing:WordsOfLifeTests/$name"); done <<< "$names"
    note="first run: $failed failed ($(tr '\n' ' ' <<< "$names" | sed 's/ $//')); "
    log "Mac: $failed failed of $((passed + failed)); once more, alone: $(tr '\n' ' ' <<< "$names")"
    mac_test mac-rerun "${only[@]}"
    read -r rp rf rs <<< "$(summary "$OUT/results/mac-rerun.xcresult")"
    if none_ran "$OUT/results/mac-rerun.log" "Mac logic suite (the rerun)"; then note+="$NONE_RAN"; return; fi
    if [ "$rf" = 0 ] && [ "$rp" -ge "$count" ]; then
        result="PASS on rerun"; passed=$((passed + rp)); failed=0
    else
        note+="rerun: $rp passed, $rf failed; "
        keep_failure "Mac logic suite" Debug 2 "the failed tests alone" mac-rerun mac
    fi
}

# The Mac's timing baselines, part of the timing step: once the simulators are done; all must run.
mac_baselines() {
    local began=$SECONDS passed failed skipped baselines result
    log "Mac timing baselines"
    mac_test mac-baselines -only-testing:WordsOfLifeTests/PerformanceBaselineTests
    read -r passed failed skipped <<< "$(summary "$OUT/results/mac-baselines.xcresult")"
    grep '^BASELINE ' "$OUT/results/mac-baselines.log" | tee -a "$OUT/gate.log"
    baselines=$(grep -c "^Test Case .*PerformanceBaselineTests.* passed" "$OUT/results/mac-baselines.log")
    result=$([ "$failed" = 0 ] && [ "$baselines" -ge 3 ] && echo PASS || echo FAIL)
    none_ran "$OUT/results/mac-baselines.log" PerformanceBaselineTests && result=FAIL
    printf 'Mac baselines\tDebug\t%s\t%s\t%s\t%s\t%s\t%s baseline tests passed\n' "$result" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$baselines" >> "$REPORT"
    log "Mac baselines: $result"
    [ "$result" = PASS ]
}

# MARK: The iPad

# WOL_GATE_RESUME=<an earlier run's folder>, given by land.sh only when that run tested the same app
# inputs: an item it passed isn't run again; its row is copied with a note.
passed_row() { # shown [build]: that run's row, only read
    [ -n "${WOL_GATE_RESUME:-}" ] && [ -f "$WOL_GATE_RESUME/report.tsv" ] || return 1
    awk -F'\t' -v c="$1" -v b="${2:-}" '$1 == c && (b == "" || $2 == b) && $3 ~ /^PASS/ {print; found = 1; exit} END {exit !found}' "$WOL_GATE_RESUME/report.tsv"
}
resumed() { # shown [build]: its row copied into this report
    local row
    row="$(passed_row "$@")" || return 1
    printf '%s passed in %s\n' "$row" "$(basename "$WOL_GATE_RESUME")" >> "$REPORT"
    log "passed before (same app inputs): $1"
}

# run build kind udid class [extra TEST_RUNNER_ assignments...]
# Two tries at most, and each runs its tests once. What isn't a try: sqlite failing to copy the study
# (copy_qa_study), and one xcodebuild killed before a test began. What is: an install, a seed or a study
# that doesn't open (that can be the app), a stall, a crash, a kill in mid-test. A second try needs a
# simulator that is ready; with none, the item fails and its worker stops (WORKER_UDID empty).
run_class() {
    local build="$1" kind="$2" udid="$3" class="$4"; shift 4
    local dd="$RELEASE_DD"; [ "$build" = hooks ] && dd="$HOOKS_DD"
    local attempt name store began passed=0 failed=1 skipped=0 note="" shown="$class" tag="" ran=0 killed=0 limit rc ran_at test_took=""
    if [ $# -gt 0 ]; then # the same class with other settings gets its own row and results
        shown="$class ($*)"
        tag="-$(printf '%s' "$*" | sed 's/TEST_RUNNER_WOL_//g' | tr -c 'A-Za-z0-9' '-' | cut -c1-40)"
    fi
    if resumed "$shown" "$build"; then return 0; fi
    began=$SECONDS
    for attempt in 1 2; do
        if [ "$attempt" = 2 ]; then
            began=$SECONDS
            if ! refresh_simulator "$udid"; then
                note+="attempt 2: never started (no simulator: $SIM_FAILED); "
                WORKER_UDID=""
                keep_failure "$shown" "$build" 2 "never started, no simulator: $SIM_FAILED"
                break
            fi
            if [ "$FRESH_UDID" = "$udid" ]; then log "[$udid] erased and booted afresh for the rerun"
            else log "[$FRESH_UDID] takes over from $udid for the rerun"; fi
            udid="$FRESH_UDID" WORKER_UDID="$FRESH_UDID"
        fi
        name="$build-${class//\//-}$tag-$attempt"
        store="$OUT/stores/$name"
        while :; do # once, and once more for an xcodebuild killed before any test began
            rm -rf "$store" "$OUT/results/$name.xcresult"
            rc=0
            if [ "$build" = hooks ]; then copy_qa_study "$store" || { rc=$?; SETUP_FAILED="the study's copy failed"; }; fi
            if [ "$rc" != 0 ] || ! prepare "$kind" "$udid" "$dd"; then
                note+="attempt $attempt: never started ($SETUP_FAILED); "
                log "[$udid] not started: $build $shown: $SETUP_FAILED"
                keep_failure "$shown" "$build" "$attempt" "never started: $SETUP_FAILED"
                continue 2
            fi
            limit="$(limit_for "$build|$class|$*")"
            log "[$udid] $build $shown (attempt $attempt), load $(load_now)"
            ran_at=$SECONDS
            # A run that stalls (the 2026-10-17 landing: XCUITest stopped mid-test for 26 minutes while
            # the app sat idle) is stopped at three times its last time, ten minutes at least, and
            # counts as a failed attempt.
            (cd "$NATIVE" && env NSUnbufferedIO=YES TEST_RUNNER_WOL_RELEASE_GATE=1 TEST_RUNNER_WOL_QA_STORE="$store" \
                TEST_RUNNER_WOL_BASELINE_REPORT="$OUT/baselines" "$@" \
                timeout "$limit" xcodebuild test-without-building -collect-test-diagnostics never -project WordsOfLife.xcodeproj -scheme WordsOfLifeUITests -configuration Release \
                -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$dd" -parallel-testing-enabled NO \
                -resultBundlePath "$OUT/results/$name.xcresult" -only-testing:"WordsOfLifeUITests/$class" \
                > "$OUT/results/$name.log" 2>&1); rc=$?
            test_took=$((SECONDS - ran_at))
            [ "$killed" = 0 ] && killed_before_a_test "$rc" "$test_took" "$name" || break
            killed=1 test_took=""
            note+="$KILLED_NOTE"
            log "[$udid] $build $shown: $KILLED_NOTE"
            set_killed_aside "$name"
        done
        ran=1
        read -r passed failed skipped <<< "$(summary "$OUT/results/$name.xcresult")"
        grep -E '^(BASELINE|RELEASE GATE|RELIABILITY)' "$OUT/results/$name.log" >> "$OUT/gate.log"
        if none_ran "$OUT/results/$name.log" "$shown"; then # no rerun: a second run finds nothing either
            printf '%s\t%s\tFAIL\t0\t0\t0\t%s\t%s\n' "$shown" "$build" $((SECONDS - began)) "$note$NONE_RAN" >> "$REPORT"
            took "$build|$class|$*" "$test_took"
            return 1
        fi
        if [ "$failed" = 0 ] && [ "$skipped" = 0 ] && [ "$passed" -gt 0 ]; then
            printf '%s\t%s\t%s\t%s\t%s\t%s\t%s\t%s\n' "$shown" "$build" "$([ "$attempt" = 1 ] && echo PASS || echo 'PASS on rerun')" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$note" >> "$REPORT"
            log "[$udid] PASS $build $shown ($passed passed, $((SECONDS - began)) s)"
            took "$build|$class|$*" "$test_took"
            return 0
        fi
        note+="attempt $attempt: $passed passed, $failed failed, $skipped skipped; "
        log "[$udid] not passed: $build $shown: $passed passed, $failed failed, $skipped skipped"
        keep_failure "$shown" "$build" "$attempt" "$(how_it_ended "$rc" "$test_took" "$limit" "$name")" "$name"
    done
    # The words the timing verdict reads as "measured nothing" (the end of this script), so only when no try
    # ever ran: beside a try that did, they would hide its miss from release.sh.
    [ "$ran" = 1 ] || note+="the simulator copy couldn't be prepared; "
    printf '%s\t%s\tFAIL\t%s\t%s\t%s\t%s\t%s\n' "$shown" "$build" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$note" >> "$REPORT"
    [ -z "$test_took" ] || took "$build|$class|$*" "$test_took"
    return 1
}

# The iPad's own handwriting logic tests (Vision on iOS, the Memory canvas's worker hand-off), with
# no app host. The calibration benchmark needs a private folder of real pages: left out by name.
handwriting_tests() {
    local udid="$1" began passed failed skipped result ran_at rc killed="" try
    resumed WordsOfLifeHandwritingTests && return 0
    began=$SECONDS
    log "[$udid] WordsOfLifeHandwritingTests, load $(load_now)"
    for try in 1 2; do # the second only for an xcodebuild killed before any test began
        rm -rf "$OUT/results/handwriting.xcresult"
        ran_at=$SECONDS
        (cd "$NATIVE" && NSUnbufferedIO=YES xcodebuild test-without-building -collect-test-diagnostics never -project WordsOfLife.xcodeproj -scheme WordsOfLifeHandwritingTests \
            -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$INK_DD" \
            -skip-testing:WordsOfLifeHandwritingTests/HandwritingBenchmarkTests \
            -resultBundlePath "$OUT/results/handwriting.xcresult" > "$OUT/results/handwriting.log" 2>&1); rc=$?
        [ "$try" = 1 ] && killed_before_a_test "$rc" $((SECONDS - ran_at)) handwriting || break
        killed="$KILLED_NOTE"
        log "[$udid] WordsOfLifeHandwritingTests: $KILLED_NOTE"
        set_killed_aside handwriting
    done
    read -r passed failed skipped <<< "$(summary "$OUT/results/handwriting.xcresult")"
    result=$([ "$failed" = 0 ] && [ "$skipped" = 0 ] && [ "$passed" -gt 0 ] && echo PASS || echo FAIL)
    none_ran "$OUT/results/handwriting.log" WordsOfLifeHandwritingTests && result=FAIL
    printf 'WordsOfLifeHandwritingTests\tDebug\t%s\t%s\t%s\t%s\t%s\t%sthe private benchmark left out by name\n' "$result" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$killed" >> "$REPORT"
    log "[$udid] $result WordsOfLifeHandwritingTests ($passed passed)"
    [ "$result" = PASS ] || keep_failure WordsOfLifeHandwritingTests Debug 1 "$(how_it_ended "$rc" $((SECONDS - ran_at)) - handwriting)" handwriting
    took "hooks|WordsOfLifeHandwritingTests|" $((SECONDS - ran_at))
    [ "$result" = PASS ]
}

# MARK: What he feels

# SpeedUITests: fixed limits on a private copy of his real study (docs/verification.md › "Speed limits").
# Part of the timing step, alone after the queue, on a Mac under the load that step settled at (under 40 inside a
# gate) if that comes within 10 minutes: the
# limits are fixed, so a swamped Mac would fail them for nothing (run by itself, the step has already waited to
# get under WOL_TIMING_MAX_LOAD). docs/verification.md promises nothing from the real study stays in
# the results, so the copy, the result bundle (its recordings show his notes) and the full log live in
# their own ignored folder, deleted after each attempt, by cleanup, and for a run killed outright by the next
# gate; the simulator is erased with them, runner included. What's kept is the numbers and the failure's message.
SPEED_STUDY="${WOL_GATE_SPEED_STUDY:-$HOME/Library/Application Support/Words of Life/Native}"
SPEED_PRIVATE="$MAIN/.local/private-study"
SPEED_HOME=""
SPEED_RUN=""
SPEED_UDID=""
# What one SpeedUITests attempt may take. Its six tests took 800-820 s on the gates that passed them; lane w1-ink added
# two full-page ones (testInkOnAFullPage, testChangingToolOnAFullPage), and at the old 900 s every attempt of the
# w1-wave gates was stopped during the seventh, after the measures it had passed (2026-11-28); all eight then took
# 1392 s at load 33. Stopped at the limit, it now says so in the report. Lane journal added two more
# (testJournalFiveYearsLaunchPagesAndAChapterTurn, testJournalWritingOnAFullDay), which first seed five years of
# journal into a copy of the study and then launch six times: by their own waits about 700-900 s more, not yet
# measured when this was written (2026-12-05), so all ten are given 3000 s.
SPEED_TIMEOUT=3000

speed_wipe() { # the running test stopped, then everything of his it could touch gone
    if [ -n "$SPEED_RUN" ]; then
        local waited=0
        kill "$SPEED_RUN" 2>/dev/null
        while kill -0 "$SPEED_RUN" 2>/dev/null && [ $waited -lt 30 ]; do sleep 1; waited=$((waited + 1)); done
        kill -9 "$SPEED_RUN" 2>/dev/null
        wait "$SPEED_RUN" 2>/dev/null
        SPEED_RUN=""
    fi
    if [ -n "$SPEED_UDID" ]; then
        xcrun simctl shutdown "$SPEED_UDID" >/dev/null 2>&1
        xcrun simctl erase "$SPEED_UDID" >/dev/null 2>&1
    fi
    [ -z "$SPEED_HOME" ] || rm -rf "$SPEED_HOME"
    SPEED_HOME=""
}

sweep_private_studies() { # what a gate killed outright left: its pid is gone, so nothing is using it
    local dir
    for dir in "$SPEED_PRIVATE"/*; do
        [ -d "$dir" ] || continue
        kill -0 "$(basename "$dir")" 2>/dev/null && continue
        [ -s "$dir/udid" ] && xcrun simctl delete "$(cat "$dir/udid")" >/dev/null 2>&1
        rm -rf "$dir"
        log "deleted a killed run's copy of the study: $dir"
    done
}

speed_attempt() { # attempt udid: fills passed failed skipped, and ran or kept_out; returns nothing of his
    local attempt="$1" udid="$2" store name="speed-$attempt"
    passed=0 failed=1 skipped=0
    SPEED_HOME="$SPEED_PRIVATE/$$"
    store="$SPEED_HOME/study"
    mkdir -p "$SPEED_HOME"
    printf '%s\n' "$udid" > "$SPEED_HOME/udid"
    SPEED_UDID="$udid"
    if ! copy_study "$store" "$SPEED_STUDY" \
        || { [ -d "$SPEED_STUDY/Handwriting" ] && ! cp -cR "$SPEED_STUDY/Handwriting" "$store/"; } \
        || { [ -d "$SPEED_STUDY/LaunchCache" ] && ! cp -cR "$SPEED_STUDY/LaunchCache" "$store/"; }; then
        note+="attempt $attempt: never started (the study's copy failed); "
        kept_out="the study couldn't be copied; "
        return
    fi
    # What says a launch's one-time work is done, so a copy doesn't time it as if new.
    find "$SPEED_STUDY" -maxdepth 1 \( -name 'Study.n*-backup' -o -name 'VaultStamp.txt' \) -exec cp {} "$store/" \;
    if ! prepare empty "$udid" "$HOOKS_DD"; then
        note+="attempt $attempt: never started ($SETUP_FAILED); "
        kept_out="the simulator couldn't be prepared; "
        return
    fi
    # The whole class, or a bench's methods (WOL_GATE_SPEED_ONLY) with its own settings (WOL_GATE_SPEED_ENV).
    local only=() method
    for method in ${WOL_GATE_SPEED_ONLY:-}; do only+=("-only-testing:WordsOfLifeUITests/SpeedUITests/$method"); done
    [ ${#only[@]} -gt 0 ] || only=(-only-testing:WordsOfLifeUITests/SpeedUITests)
    log "[$udid] SpeedUITests on a private copy of the study (attempt $attempt${WOL_GATE_SPEED_ONLY:+, only $WOL_GATE_SPEED_ONLY})"
    # shellcheck disable=SC2086 # WOL_GATE_SPEED_ENV is separate NAME=value words
    (cd "$NATIVE" && exec env TEST_RUNNER_WOL_RELEASE_GATE=1 TEST_RUNNER_WOL_SPEED=1 ${WOL_GATE_SPEED_RECORD:+TEST_RUNNER_WOL_SPEED_RECORD=1} \
        TEST_RUNNER_WOL_QA_STORE="$store" TEST_RUNNER_WOL_BASELINE_REPORT="$OUT/baselines" ${WOL_GATE_SPEED_ENV:-} \
        timeout "$SPEED_TIMEOUT" xcodebuild test-without-building -collect-test-diagnostics never -project WordsOfLife.xcodeproj -scheme WordsOfLifeUITests -configuration Release \
        -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$HOOKS_DD" -parallel-testing-enabled NO \
        -resultBundlePath "$SPEED_HOME/$name.xcresult" "${only[@]}") > "$SPEED_HOME/$name.log" 2>&1 &
    SPEED_RUN=$!
    ran=1
    local rc=0
    wait "$SPEED_RUN" || rc=$?
    SPEED_RUN=""
    [ "$rc" -eq 124 ] && note+="attempt $attempt: stopped at its ${SPEED_TIMEOUT} s limit; "
    read -r passed failed skipped <<< "$(summary "$SPEED_HOME/$name.xcresult")"
    grep -E '^SPEED ' "$SPEED_HOME/$name.log" | tee -a "$OUT/gate.log"
    none_ran "$SPEED_HOME/$name.log" SpeedUITests && { passed=0; failed=1; note+="$NONE_RAN; "; }
    grep -E 'error: -\[' "$SPEED_HOME/$name.log" | sed -E 's/.*: error: -\[[^]]*\] : //' | cut -c1-160 | sort -u >> "$OUT/results/speed.failures"
}

speed_checks() {
    local udid="$1" began attempt passed failed skipped note="" waited=0 most=40 patience=600 load ran=0 kept_out=""
    resumed SpeedUITests hooks && return 0
    began=$SECONDS
    if [ -z "$udid" ]; then # every simulator the queue had is gone
        printf 'SpeedUITests\thooks\tFAIL\t0\t0\t0\t0\tnot measured: no simulator was left to run it\n' >> "$REPORT"
        log "SpeedUITests not run: no simulator was left"
        return 1
    fi
    if [ ! -s "$SPEED_STUDY/Study.store" ]; then
        printf 'SpeedUITests\thooks\tFAIL\t0\t1\t0\t0\tno study at %s (set WOL_GATE_SPEED_STUDY)\n' "$SPEED_STUDY" >> "$REPORT"
        log "FAIL SpeedUITests: no study at $SPEED_STUDY"
        return 1
    fi
    # In the timing step it measures under the load that step settled at, or not at all. On 2026-12-02
    # and 12-05 the step settled at 24, its own simulator and the baselines class took the load over 40,
    # this point waited only for "under 40" (39.36, 35.70), and the misses measured there were
    # written FAILED and accepted by hand.
    timing_alone && { most="$TIMING_MAX_LOAD"; patience="$TIMING_WAIT"; }
    load="$(load_now)"
    # awk reads the whole number whatever the locale wrote ("38,20"), and an empty reading as 0.
    while [ "$(awk '{print int($1)}' <<< "$load")" -ge "$most" ] && [ $waited -lt "$patience" ]; do sleep 15; waited=$((waited + 15)); load="$(load_now)"; done
    if timing_alone && [ "$(awk '{print int($1)}' <<< "$load")" -ge "$most" ]; then
        # No test counted, so the verdict reads the row as a class that couldn't run, not as a miss.
        printf 'SpeedUITests\thooks\tFAIL\t0\t0\t0\t%s\tnot measured: the Mac'"'"'s load was %s after waiting %s s (it measures under %s)\n' \
            $((SECONDS - began)) "$load" "$waited" "$most" >> "$REPORT"
        log "SpeedUITests not run: the Mac's load was $load after waiting $waited s"
        return 1
    fi
    note="load $load after waiting $waited s; "
    for attempt in 1 2; do
        if [ "$attempt" = 2 ]; then
            if ! refresh_simulator "$udid"; then
                note+="attempt 2: never started (no simulator: $SIM_FAILED); "
                log "SpeedUITests not run again: no simulator: $SIM_FAILED"
                break
            fi
            udid="$FRESH_UDID"
        fi
        speed_attempt "$attempt" "$udid"
        speed_wipe
        if [ "$failed" = 0 ] && [ "$skipped" = 0 ] && [ "$passed" -gt 0 ]; then
            printf 'SpeedUITests\thooks\t%s\t%s\t%s\t%s\t%s\t%s\n' "$([ "$attempt" = 1 ] && echo PASS || echo 'PASS on rerun')" "$passed" "$failed" "$skipped" $((SECONDS - began)) "$note" >> "$REPORT"
            log "[$udid] PASS SpeedUITests ($((SECONDS - began)) s)"
            return 0
        fi
        note+="attempt $attempt: $passed passed, $failed failed, $skipped skipped; "
        log "[$udid] not passed: SpeedUITests: $passed passed, $failed failed, $skipped skipped"
    done
    # The verdict reads these words as "measured nothing": only when neither try ran (run_class says the same).
    [ "$ran" = 1 ] || note+="$kept_out"
    printf 'SpeedUITests\thooks\tFAIL\t%s\t%s\t%s\t%s\t%s\n' "$passed" "$failed" "$skipped" $((SECONDS - began)) "$note" >> "$REPORT"
    return 1
}

# MARK: The queue

# Classes long enough to split: each test method becomes its own item on its own simulator.
SPLIT=" EditingStressUITests LogosFeaturesUITests MemoryWritingUITests ReleaseGateUITests PageWritingUITests "

methods_of() { # a class's test methods, as written in UITests
    grep -h -o 'func test[A-Za-z0-9_]*' "$NATIVE/UITests/$1.swift" 2>/dev/null | sed 's/^func //'
}

# The smoke tier's iPad items, by class or Class/method: what must hold for any change to land. The
# iPad's stack and handwriting logic, a launch into drawing, the sermon box (his iPad's job), tabs
# beside the text, a stroke written and kept through a page turn and a turned iPad, a page saved,
# ink on the words, a note, room made, a drawing left unfinished keeping its words and ink, writing
# kept in the left margin, a leaf removed and restored, the eraser, and a stroke on a study board.
SMOKE="WordsOfLifeHandwritingTests ReleaseGateUITests/testTheAppUnderTestHasTheIPadsStack DrawingLaunchUITests \
SermonToolsLaunchUITests BesideTabsUITests PageSaveUITests ScriptureInkUITests NoteLayerUITests MakeRoomUITests \
PageWritingUITests/testWritingNotYetKeptIsKeptWhenThePageTurns PageWritingUITests/testLaneWritingIsKeptWhenTheIPadTurns \
ReleaseGateUITests/testMemoryBesideAnUnfinishedDrawingKeepsItsWordsAndInk SideMarginsUITests LeavesUITests \
PageWritingUITests/testTheEraserTakesWritingOffTheRoomAndTheMargin \
StudyBoardZonesUITests/testTheFirstStrokeInAnotherZoneIsKeptThere"

ITEMS=() # build|kind|class or Class/method|extra settings
LEFT_BY_TIER=0 # items a lighter tier didn't take: they run after the push (land.sh's full step)
selected() { # WOL_GATE_ONLY names an item by itself or by its class
    [ -z "${WOL_GATE_ONLY:-}" ] && return 0
    [[ " $WOL_GATE_ONLY " == *" $1 "* ]] || [[ " $WOL_GATE_ONLY " == *" ${1%%/*} "* ]]
}
in_tier() { # an item, by itself or by its class: every item at the full tier
    [ "$TIER" = full ] && return 0
    local list=" $SMOKE "
    [ "$TIER" = area ] && list=" $SMOKE ${WOL_GATE_AREA:-} "
    [[ "$list" == *" $1 "* ]] || [[ "$list" == *" ${1%%/*} "* ]]
}
take() { # item build|kind|class|settings: queued when it is selected and in the tier
    local class
    IFS='|' read -r _ _ class _ <<< "$1"
    selected "$class" || return 0
    if in_tier "$class"; then ITEMS+=("$1"); else LEFT_BY_TIER=$((LEFT_BY_TIER + 1)); fi
}
add() { # build kind class [settings]
    local m methods
    if [[ "$3" != */* ]] && [[ "$SPLIT" == *" $3 "* ]] && methods="$(methods_of "$3")" && [ -n "$methods" ]; then
        for m in $methods; do take "$1|$2|$3/$m|${4:-}"; done
    else
        take "$1|$2|$3|${4:-}"
    fi
}

if want release; then
    add release seeded DrawingLaunchUITests
    add release populated TodayNavigationUITests
    add release populated SermonToolsLaunchUITests
    add release populated IPadReliabilityUITests/testPopulatedNavigationAcrossWindowSizes
    add release populated IPadReliabilityUITests/testPopulatedNavigationAcrossWindowSizes TEST_RUNNER_WOL_RELIABILITY_BESIDE=every-work
    add release populated IPadReliabilityUITests/testStageManagerNavigationAndResize
    add release responsiveness ResponsivenessUITests
    add release empty EveryWorkUITests
    add release populated ReleaseGateUITests
    # The column beside the text's things as tabs in the tiles (lane Every tab, E3): ⌥⌘C, the
    # commentary's +, two compared side by side, turned (below the Bible upright) and relaunched.
    add release populated BesideTabsUITests
    # The Library as a tab and books in full-size tabs (docs/lanes/library.md): More › Library,
    # a kind filter, a commentary picked in its place, +, the tab overview, turned and relaunched.
    add release populated LibraryTabUITests
    # The library's subjects (docs/lanes/library-topics.md): "prayer" in the Library names it, its
    # Topic Guide's In the library opens a section in its book's tab; the areas, turned upright.
    add release populated SubjectsUITests
    # The window's tiles (docs/lanes/tiles.md): a tab dragged to a tile's edge and onto a strip, a
    # starting point from the sidebar's Layouts, turned and relaunched.
    add release populated TilesUITests
    # Lane Tab drop zones: a strip of ten tabs scrolls sideways and lifts a tab pulled down.
    add release populated TileDropUITests
    # Lane Tidy strips: three tiles of four or five tabs, and nine in one strip, keep a readable
    # width and scroll, the front tab whole and in view; turned upright and back.
    add release populated TidyStripsUITests
fi
if want hooks; then
    add hooks - WordsOfLifeHandwritingTests
    add hooks empty ReleaseGateUITests/testTheAppUnderTestHasTheIPadsStack
    # Lane Tab drag: a held tab rides in its strip, a neighbour gives way after half a tab, a hold then
    # a move lifts it in a strip that scrolls (its tabs from the debug step `opentab=`).
    add hooks empty TabDragUITests
    # Lane tiles-slim: stacked tiles give their room to the text, with every tool still there.
    add hooks empty TilesSlimUITests
    # The sidebar's + on Notebooks and Topic studies (2026-11-27): made in a click and opened.
    add hooks empty SidebarNewUITests
    # Lane w1-lesson: a group lesson's tap-a-verse on the iPad (the target shown, a tap away or Done leaves it).
    add hooks empty LessonUITests
    # w1-library: a new study's Library starts with Start here, and No thanks puts it away (a Debug
    # build on a scratch copy of the QA study, WOL_HINTS=startHere).
    add hooks empty LibraryStartHereUITests
    for class in MemoryPageUITests MemoryDrawingUITests MemoryWritingUITests LogosFeaturesUITests QuestionsUITests EditingStressUITests WordCardUITests GreekSentenceUITests BackgroundTreasuryUITests WordStudyUITests; do
        add hooks empty "$class"
    done
    # Written on the Page (decision 95): the note layer, the Pencil on the Bible, writing on the page
    # and verse cards. VerseCardsUITests' Release test needs a store seeded by its Debug run, so
    # only the Debug-path test runs here, by name. LeavesUITests: leaves and the existing drawing box (N3).
    # Make room (lane 5) on purpose, sized by its handle and menu.
    for class in NoteLayerUITests LeavesUITests PencilOnBibleUITests PageWritingUITests MakeRoomUITests VerseCardsUITests/testVerseCardsFoldAndTheMapTab; do
        add hooks empty "$class"
    done
    # Lane N1 (docs/lanes/n1-verse-blocks.md): a stroke kept on a well-used page lays out nothing,
    # by the reader's own counters; and ink on the words by a finger with the ink bar showing.
    for class in PageSaveUITests ScriptureInkUITests; do
        add hooks empty "$class"
    done
    # Lane side-margins: the page moves sideways under a finger to a margin each side, Lock to the Text
    # holds it, and writing in the left margin is kept there.
    add hooks empty SideMarginsUITests
    # Lane Study board zones (decision 237): writing in a zone and past its edge, the first stroke in
    # another zone, the corner handle, overlaps, the box's tools on a zone, the massive board's zone 27
    # and its opening. Its pan-and-zoom timing stays a lane test: one 0.17 s zoom stall under load.
    for m in testSetUpAZoneThenWriteInItAndPastItsEdge testTheFirstStrokeInAnotherZoneIsKeptThere \
        testAZonesCornerHandleSizesIt testAStrokeInAnOverlapIsTheTopZones testTheBoardFitsItsTileUprightBesideNotes \
        testTheBoxsToolsOnAZone testAStrokeDraggedPastTheBoardsBottomEdgeIsKept \
        testAStrokeDraggedPastTheBoardsBottomEdgeIsKeptInLandscape testAddRoomAboveOnAZoneAtTheBoardsTopKeepsItsInk \
        testAddRoomAboveOnAZonesSecondPageLeavesTheFirstPagesInk \
        testATapInSetUpZonesMakesTheLeastZoneForTheNextChapter testASideHandleSizesOneSideAndAnInkedZonesTopLeftStays \
        testTheBarsPinPutsTheVerseInItsChaptersZone testTheBarsPinOnAChapterWithNoZoneMakesItsZone; do
        add hooks empty "StudyBoardZonesUITests/$m"
    done
    # Lane board-finger-cards (decision 265): with the Pen on, a finger moves and sizes cards under Book notes and
    # in another zone; beside a card it still pans and a tap still lands; a finger that writes never takes a card;
    # and the board's finger pan, grip, card shape and landing point it builds on. Its massive-board card drag
    # (testTheMassiveBoardMovesACardWithoutAStall) stays a lane test, like the massive pan.
    for m in testAFingerMovesACardUnderBookNotes testAFingerSizesACardWithThePenOn \
        testAFingerBesideACardStillPansAndATapOnItStillLands testAFingerMovesACardInAnotherZone \
        testAFingerThatWritesNeverTakesACard testAFingerPansTheBoardWithThePenOn \
        testACardsCornerGripSizesItAndItStaysThatSize testACardKeepsItsShapeWhenZoomed testATypedPassageLandsWhereHeTapped; do
        add hooks empty "StudyBoardZonesUITests/$m"
    done
    # The massive board's tests skip without WOL_MASSIVE=1 (a skip isn't a pass here).
    for m in testTheMassiveBoardWritesAndResizesZone27 testOpeningTheMassiveBoardOnTheIPad; do
        add hooks empty "StudyBoardZonesUITests/$m" TEST_RUNNER_WOL_MASSIVE=1
    done
    # Lane Pen on books: the Pencil on a book's words, its Pen and bar, the highlighter, the eraser
    # and Undo, turned (books.sqlite3 among the reference files).
    add hooks empty ListeningMomentUITests
    # Lane read-aloud: Listen reads the chapter aloud at once in the voice on the device (its CPU path on
    # the simulator), the bar says what's heard, its time moves, the chapter after, turned.
    add hooks empty ReadAloudUITests
    add hooks empty BookPenUITests
    # Lane Smaller type: a book's Aa down to 8 points with the typeface; Reader options text first.
    add hooks empty ReaderTypeUITests
    # W1-63: each outside-the-66 text opens in the reader, the second through Open in a New Tile.
    add hooks empty OtherBooksUITests
    # Lane S1: the whole app beside the iPad's drawing box (sidebar, word study, Search, a tab's x, a
    # passage typed in the box's row with Notes in front), its ink unmoved; and a narrow window.
    add hooks empty WholeAppBesideBoxUITests
    # Lane S2 writing-room: Page only and the folded typed words, and the lasso taking the ink on a
    # passage's verse boxes, quickly and safely (its debug bench and safety checks).
    add hooks empty HandwritingFindingUITests
    add hooks empty WritingRoomUITests
    # Lane sermon-passages (decision 132; his sermon of 2026-10-23): Back to writing on yesterday's
    # sermon from the bar and the sermon page, upright and turned, and the passage editor, wide and
    # in a narrow window (DebugScene's sermon-demo on the scratch copy).
    # Lane sermon-search: the Sermons scope, a topic, a sermon found opening; Search's group; turned.
    add hooks empty SermonSearchUITests
    add hooks empty SermonWayBackUITests
    add hooks empty SermonBoxUITests
    # Lane leaf-tabs: a leaf he writes on is its own tab (Write by hand in a tab with the app around it, wide
    # and narrow, turned and upright; behind and back with its ink; a second page parks the first; Close Tab
    # is Done; a relaunch keeps the tab).
    add hooks empty LeafTabsUITests
    # Lane journal: Today's line opens today's page in the sermon's box (a journal day's head, the SWORD
    # headings, a tap on the blank page leaving the pen in hand), its ink back from the Journal page and
    # after a relaunch at its latest writing, the Sermon button still starting a sermon, Trash and Restore.
    add hooks empty JournalUITests
    add hooks empty SermonCaptureUITests
    add hooks empty SermonExtrasUITests
    # The next chapter opens at its top (the new-user walk's READING-1, 2026-10-20). Only this test of
    # its class: testKeysWorkWhileTheChapterHasTheKeyboard fails on main too (logged).
    add hooks empty "ReaderKeysUITests/testTheNextChapterOpensAtItsTop"
    # Learned from Logos (decisions 96 and 100): references previewed and followed in a commentary
    # and a note, and the Translations tab's comparison with the keys stepping the page's Bible.
    for class in PassageLinksUITests TextComparisonUITests; do
        add hooks empty "$class"
    done
    # Lane Cross refs in the column (decision 178): no cross references beside the verses; the bar's
    # Cross refs opens them in the commentary tab's band, folded and open, upright and turned.
    add hooks empty ColumnCrossRefsUITests
    # Lane Plan reading days: a plan's ⋯ skips today (Not a reading day, Skipped days, Undo), and
    # Reading days… shows both ways of fitting the weekdays before saving.
    add hooks empty HistoryUITests
    add hooks empty PlanReadingDaysUITests
fi

# Timing's one queued item (SpeedUITests and the Mac's baselines follow the queue).
if want timing; then
    add release populated PerformanceBaselineUITests
fi

if [ "$QUEUE_ONLY" = 1 ]; then
    for item in ${ITEMS[@]+"${ITEMS[@]}"}; do IFS='|' read -r b _ c s <<< "$item"; printf '%s\t%s\t%s\n' "$b" "$c" "$s"; done
    printf 'left\t%s\n' "$LEFT_BY_TIER"
    exit 0
fi

# Longest first, by the last run's times; an item never timed goes first (it may be long).
ordered_items() {
    local item key
    for item in ${ITEMS[@]+"${ITEMS[@]}"}; do
        IFS='|' read -r b k c s <<< "$item"
        key="$b|$c|$s"
        printf '%s\t%s\n' "$(awk -F'\t' -v k="$key" '$1 == k {t = $2} END {print (t == "" ? 100000 : t)}' "$DURATIONS" 2>/dev/null || echo 100000)" "$item"
    done | sort -t $'\t' -k1,1 -n -r -s | cut -f2-
}

next_index() { # the queue's next item, taken under its own lock
    /usr/bin/lockf -k "$OUT/queue.lock" bash -c 'n=$(cat "$0"); echo $((n + 1)) > "$0"; echo "$n"' "$OUT/queue.next"
}

run_item() { # udid item
    local b k c s
    IFS='|' read -r b k c s <<< "$2"
    if [ "$c" = WordsOfLifeHandwritingTests ]; then handwriting_tests "$1"; return; fi
    # shellcheck disable=SC2086 # the settings are separate NAME=value words
    run_class "$b" "$k" "$1" "$c" $s
}

worker() { # udid: takes items until the queue is empty, or it has no simulator left to run them on
    local WORKER_UDID="$1" i status=0 # run_class changes it: a replacement's UDID, or none
    while :; do
        i="$(next_index)"
        [ "$i" -lt "${#ORDERED[@]}" ] || break
        run_item "$WORKER_UDID" "${ORDERED[$i]}" || status=1
        [ -n "$WORKER_UDID" ] || { log "this worker has no simulator left: the others take the rest"; status=1; break; }
    done
    return $status
}

# An item as its row names it: ITEM_ROW (its class, its settings in brackets) and ITEM_BUILD.
name_item() {
    local b k c s
    IFS='|' read -r b k c s <<< "$1"
    ITEM_ROW="$c${s:+ ($s)}" ITEM_BUILD="$b"
    [ "$c" != WordsOfLifeHandwritingTests ] || ITEM_BUILD=Debug
}
items_left() { # how many items have no pass to carry over from the resumed run (it only looks)
    local item left=0
    for item in ${ITEMS[@]+"${ITEMS[@]}"}; do name_item "$item"; passed_row "$ITEM_ROW" "$ITEM_BUILD" >/dev/null || left=$((left + 1)); done
    echo "$left"
}
# Never more simulators than there are items left to run (a resumed gate with three left booted four,
# on 2026-12-08 on a Mac that could boot none); SpeedUITests isn't in the queue and needs one.
simulators_needed() { # at most
    local n="$1" left
    left="$(items_left)"
    if [ "$left" = 0 ] && want timing && selected SpeedUITests; then left=1; fi
    [ "$n" -gt "$left" ] && n="$left"
    echo "$n"
}
queue_done() { # every item taken
    local next
    next="$(cat "$OUT/queue.next" 2>/dev/null)"
    [ "${next:-0}" -ge "${#ORDERED[@]}" ]
}

# The queue begins with the first simulator up, and each later one joins it: a worker for each, all
# of them waited for and their exits counted.
workers=()
WORKING=" " # the letters that have a worker
start_workers() {
    local file letter
    for file in "$OUT"/ready/*; do
        [ -s "$file" ] || continue
        letter="$(basename "$file")"
        [[ "$WORKING" != *" $letter "* ]] || continue
        WORKING+="$letter "
        worker "$(cat "$file")" & workers+=($!)
    done
}
while_booting() { # starts the workers as simulators come up, until the boots have ended or there is nothing left to take
    while kill -0 "$booting" 2>/dev/null; do
        start_workers
        if [ ${#workers[@]} -gt 0 ] && queue_done; then return; fi
        sleep 1
    done
    start_workers
}
run_queue() { # true when every item its workers took passed
    local pid status=0
    while_booting
    if [ ${#workers[@]} -eq 0 ]; then
        # Clones booting while every configuration compiles can each miss bootstatus's 300 s: six
        # landings stopped here, right after their builds (2026-11-28 to 12-07), and two more on
        # 12-08 that booted them all at once again. Once more, now free, one at a time.
        log "no simulator came up while building: booting again, one at a time"
        boot_simulators "$N" one & booting=$!
        while_booting
    fi
    if [ ${#workers[@]} -eq 0 ]; then
        log "simctl said $(simctl_said); load $(load_now)"
        die "couldn't create and boot a simulator"
    fi
    log "${#ORDERED[@]} items on ${#workers[@]} simulators (of $N asked for), longest first"
    for pid in "${workers[@]}"; do wait "$pid" || status=1; done
    return $status
}

# Each item asked for has exactly one row in the report, and the Mac suite has its own: a pass rested only
# on exit codes and on no row saying FAIL, so an item nobody ran could have passed unseen.
check_rows() {
    local item rows status=0
    for item in ${ITEMS[@]+"${ITEMS[@]}"}; do
        name_item "$item"
        rows="$(awk -F'\t' -v c="$ITEM_ROW" -v b="$ITEM_BUILD" '$1 == c && $2 == b' "$REPORT" | wc -l | tr -d ' ')"
        [ "$rows" != 1 ] || continue
        status=1
        log "$ITEM_BUILD $ITEM_ROW has $rows rows in the report, not one"
        [ "$rows" != 0 ] || printf '%s\t%s\tFAIL\t0\t0\t0\t0\tnot measured: it never ran\n' "$ITEM_ROW" "$ITEM_BUILD" >> "$REPORT"
    done
    if want mac; then
        rows="$(grep -c $'^Mac logic suite\t' "$REPORT")"
        [ "$rows" = 1 ] || { status=1; log "the Mac logic suite has $rows rows in the report, not one"; }
    fi
    return $status
}

SIMS=()
booting=""
cleanup() { # every simulator this run made, the ones still booting included
    trap - EXIT INT TERM HUP
    local jobs_left
    jobs_left="$(jobs -p)"
    [ -n "$jobs_left" ] && kill $jobs_left 2>/dev/null # workers and boots still running after a signal
    speed_wipe # before anything keeps a simulator: a killed run's copy of his study
    [ "${WOL_GATE_KEEP:-0}" = 1 ] && return
    local udid file made=()
    [ -n "$booting" ] && wait "$booting" 2>/dev/null
    # Renamed before it is read: a create that ends after this finds no folder to write its simulator in
    # and deletes it itself (make_simulator). Read in place, one written down meanwhile was left booted.
    mv "$OUT/sims" "$OUT/sims-ended" 2>/dev/null
    for file in "$OUT"/sims-ended/*; do [ -s "$file" ] && made+=("$(cat "$file")"); done
    for udid in ${made[@]+"${made[@]}"}; do # (bash 3.2: an empty array is unbound under set -u)
        xcrun simctl shutdown "$udid" >/dev/null 2>&1
        xcrun simctl delete "$udid" >/dev/null 2>&1 && log "deleted simulator $udid"
    done
    rm -rf "$OUT/sims-ended" "$OUT/ready"
}
# A signal alone skips bash's EXIT trap: on 2026-11-01 16 clones from four stopped or killed runs
# were still booted, and 21 simulators swamped batch 18's gate. So a signal exits, and exiting cleans.
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
trap 'exit 129' HUP

sweep_stale_simulators() { # clones of runs over 4 hours old that a kill -9 or a crash left behind
    local line stamp udid made now
    now="$(date +%s)"
    while IFS= read -r line; do
        stamp="$(sed -E 's/.*WOL gate [A-H] ([0-9]{8}-[0-9]{6}) .*/\1/' <<< "$line")"
        udid="$(grep -o -E '[0-9A-F]{8}-([0-9A-F]{4}-){3}[0-9A-F]{12}' <<< "$line" | head -1)"
        [ -n "$udid" ] && [ "$stamp" != "$STAMP" ] || continue
        made="$(date -j -f %Y%m%d-%H%M%S "$stamp" +%s 2>/dev/null)" || continue
        [ $((now - made)) -gt 14400 ] || continue
        xcrun simctl shutdown "$udid" >/dev/null 2>&1
        xcrun simctl delete "$udid" >/dev/null 2>&1 && log "deleted a stale simulator of run $stamp ($udid)"
    done < <(xcrun simctl list devices | grep -E 'WOL gate [A-H] [0-9]{8}-[0-9]{6} \(')
}

# MARK: Keeping a green build

record_green() { # the shipping apps of a commit whose full gate passed on a clean checkout
    local sha dest version build
    sha="$(git -C "$NATIVE" rev-parse HEAD)"
    if [ -n "$(git -C "$NATIVE" status --porcelain)" ]; then
        log "not kept as green: the checkout has changes git hasn't committed (git status)"
        return
    fi
    [ -d "$SHIP_MAC_APP" ] && [ -d "$SHIP_IPAD_APP" ] || { log "not kept as green: a shipping app is missing"; return; }
    dest="$GREEN/$sha"
    rm -rf "$dest" "$dest.part"
    mkdir -p "$dest.part"
    cp -cR "$SHIP_MAC_APP" "$SHIP_IPAD_APP" "$dest.part/"
    cp "$REPORT" "$dest.part/report.tsv"
    version="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$SHIP_MAC_APP/Contents/Info.plist")"
    build="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$SHIP_MAC_APP/Contents/Info.plist")"
    python3 -c 'import json, sys; json.dump(dict(zip(["commit", "version", "build", "gated", "gate", "tier"], sys.argv[1:])), open(sys.argv[7], "w"), indent=1)' \
        "$sha" "$version" "$build" "$(date +%Y-%m-%dT%H:%M:%S%z)" "$OUT" "$TIER" "$dest.part/manifest.json"
    mv "$dest.part" "$dest"
    printf '%s\n' "$sha" > "$GREEN/latest.part" && mv "$GREEN/latest.part" "$GREEN/latest"
    # Keep the eight newest green builds.
    ls -1t "$GREEN" | grep -E '^[0-9a-f]{40}$' | tail -n +9 | while read -r old; do rm -rf "${GREEN:?}/$old"; done
    log "GREEN $sha: $version ($build) kept in $dest (tier $TIER)"
}

# MARK: The run

# A second run by hand into one folder keeps its own report: check_rows counts each item's rows, and an
# earlier run's FAIL row would fail this one. The earlier report stays beside it.
fresh_report() {
    [ "$(wc -l < "$REPORT")" -gt 1 ] || return 0
    mv "$REPORT" "$OUT/report-before-$STAMP.tsv"
    head -1 "$OUT/report-before-$STAMP.tsv" > "$REPORT"
}

status=0
began=$SECONDS
fresh_report
git -C "$NATIVE" rev-parse HEAD > "$OUT/commit" 2>/dev/null
[ -n "${WOL_GATE_RESUME:-}" ] && log "resuming: items that passed in $WOL_GATE_RESUME aren't run again"

# The timing step by itself measures only on a settled Mac: its limits are fixed, and a busy Mac
# fails them for nothing. Not settled in time, it measures nothing and says so; that isn't a miss.
# It waits after its own builds (four configurations at once are the load it would be timing) and
# before any simulator is made.
timing_verdict() { # verdict load note: one line for land.sh and release.sh
    printf '%s\t%s\t%s\n' "$1" "$2" "$(tr '\t\n' '  ' <<< "$3" | sed 's/ *$//')" > "$OUT/timing.verdict"
    log "TIMING $1${3:+: $3}"
}
settle_for_timing() {
    local waited=0
    while [ "$(load_now | awk '{print int($1)}')" -ge "$TIMING_MAX_LOAD" ] && [ $waited -lt "$TIMING_WAIT" ]; do sleep 15; waited=$((waited + 15)); done
    TIMING_START_LOAD="$(load_now)"
    if [ "$(awk '{print int($1)}' <<< "$TIMING_START_LOAD")" -ge "$TIMING_MAX_LOAD" ]; then
        timing_verdict "NOT MEASURED" "$TIMING_START_LOAD" "the Mac's load was $TIMING_START_LOAD after $waited s (it measures under $TIMING_MAX_LOAD)"
        exit 0
    fi
    log "timing on a settled Mac: load $TIMING_START_LOAD after waiting $waited s"
}

N="$(simulator_count)"
timing_alone && N=1 # one simulator: nothing beside what is being timed
N="$(simulators_needed "$N")"
if simulators_wanted && ! timing_alone; then
    sweep_private_studies
    sweep_stale_simulators
    boot_simulators "$N" & booting=$!
fi
if want build; then
    inputs="$(inputs_stamp || true)"
    if built_already "$inputs"; then
        # A landing again after a flaky step, say: Release builds optimize the whole module, so
        # building the same inputs again takes the full 10 minutes for nothing.
        log "built already from these app inputs (${inputs:0:7}): no build"
    else
        (cd "$NATIVE" && bash tools/fetch-llama.sh >/dev/null && bash tools/fetch-phonon.sh >/dev/null && xcodegen generate >/dev/null) || die "fetch-llama, fetch-phonon or xcodegen failed"
        log "building every configuration at once$([ "$SHIP" = 1 ] && echo ', the shipping apps too')$([ "$PUBLIC" = 1 ] && echo ', and the public edition') (waiting for the shared lock)"
        export WOL_GATE_OUT="$OUT" WOL_GATE_DERIVED="$DERIVED" WOL_GATE_SHIP="$SHIP" WOL_GATE_PUBLIC="$PUBLIC" WOL_GATE_QA_STORE="$QA_STORE" WOL_GATE_NASB95="$NASB95"
        rm -f "$DERIVED.inputs" "$DERIVED.public"
        /usr/bin/lockf "$LOCK" bash "$NATIVE/tools/release-gate.sh" __builds > "$OUT/builds.txt" 2>&1
        sed 's/^/    /' "$OUT/builds.txt" | tee -a "$OUT/gate.log"
        grep -q FAILED "$OUT/builds.txt" && die "a build failed: $(grep FAILED "$OUT/builds.txt" | tr '\n' ' ')"
        [ "$SHIP" = 1 ] && [ -d "$SHIP_MAC_APP" ] && "$LSREGISTER" -u "$SHIP_MAC_APP" >/dev/null 2>&1 # a build isn't a link handler
        if [ -n "$inputs" ]; then
            printf '%s\n' "$inputs" > "$DERIVED.inputs"
            [ "$SHIP" = 1 ] && printf '%s\n' "$inputs" > "$DERIVED.ship"
            [ "$PUBLIC" = 1 ] && printf '%s\n' "$inputs" > "$DERIVED.public"
        fi
        log "built in $((SECONDS - began)) s"
    fi
fi
if timing_alone; then
    settle_for_timing
    sweep_private_studies
    sweep_stale_simulators
    boot_simulators "$N" & booting=$!
fi
if simulators_wanted; then
    # The shipping-configuration build only where something runs on it (a bench of SpeedUITests alone is the hooks build's).
    { want release || { want timing && selected PerformanceBaselineUITests; }; } && check_stack "$RELEASE_DD"
    { want hooks || want timing; } && check_stack "$HOOKS_DD"
fi

if want mac; then mac_suite & mac=$!; fi
if simulators_wanted; then
    ORDERED=()
    while IFS= read -r line; do ORDERED+=("$line"); done < <(ordered_items)
    echo 0 > "$OUT/queue.next"
    if [ "$N" -gt 0 ]; then
        snapshot_study || die "the QA study at $QA_STORE couldn't be copied whole (sqlite's quick_check)"
        run_queue || status=1
    else # every item passed in the run this one resumes: their rows, and no simulator
        for item in ${ORDERED[@]+"${ORDERED[@]}"}; do name_item "$item"; resumed "$ITEM_ROW" "$ITEM_BUILD" || status=1; done
    fi
    read_sims
    [ ${#SIMS[@]} -gt 0 ] || SIMS=("")
    if want timing && selected SpeedUITests; then speed_checks "${SIMS[0]}" || status=1; ran_speed=1; fi
    # WOL_GATE_ONLY matching nothing used to end in "PARTIAL RUN PASSED", with nothing run.
    [ ${#ORDERED[@]} -gt 0 ] || [ -n "${ran_speed:-}" ] || die "WOL_GATE_ONLY matched nothing: ${WOL_GATE_ONLY:-}"
fi
if want mac; then wait $mac || status=1; fi
check_rows || status=1
if want timing && [ -z "${WOL_GATE_ONLY:-}" ]; then mac_baselines || status=1; fi

# This run's times become the next run's order (the latest time of each item wins).
if [ -s "$OUT/durations.tsv" ]; then
    cat "$DURATIONS" "$OUT/durations.tsv" 2>/dev/null | awk -F'\t' '{t[$1] = $2} END {for (k in t) print k "\t" t[k]}' | sort > "$DURATIONS.part" \
        && mv "$DURATIONS.part" "$DURATIONS"
fi

grep -q $'\tFAIL\t' "$REPORT" && status=1
column -t -s $'\t' "$REPORT" | tee -a "$OUT/gate.log"
log "results in $OUT ($(( (SECONDS - began) / 60 )) min)"

# Second-try passes and failures, counted, and the items that keep at it named (gate-flaky.py).
python3 "$NATIVE/tools/gate-flaky.py" record "$FLAKY" "$REPORT" --commit "$(cat "$OUT/commit" 2>/dev/null)" 2>/dev/null
while IFS= read -r line; do log "flaky: $line"; done < <(python3 "$NATIVE/tools/gate-flaky.py" report "$FLAKY" 2>/dev/null)

if want timing; then
    # The timing rows' verdict: a miss on a Mac swamped by the end says nothing about the app.
    timing_failed="$(awk -F'\t' '($1 ~ /^(PerformanceBaselineUITests|SpeedUITests|Mac baselines)/) && $3 == "FAIL"' "$REPORT" | wc -l | tr -d ' ')"
    timing_note="$(awk -F'\t' '($1 ~ /^(PerformanceBaselineUITests|SpeedUITests|Mac baselines)/) && $3 == "FAIL" {printf "%s: %s; ", $1, $8}' "$REPORT")"
    [ -s "$OUT/results/speed.failures" ] && timing_note+="$(sort -u "$OUT/results/speed.failures" | head -6 | tr '\n' ';' | cut -c1-600)"
    # A class that couldn't run at all (no tests ran, a simulator or the study's copy not prepared)
    # measured nothing: that is the harness's fault to fix, not a slow app to hold a release for.
    timing_broken="$(awk -F'\t' '($1 ~ /^(PerformanceBaselineUITests|SpeedUITests|Mac baselines)/) && $3 == "FAIL" && ($8 ~ /no tests ran|couldn.t be prepared|couldn.t be copied|no study at/ || ($4 + $5 + $6) == 0)' "$REPORT" | wc -l | tr -d ' ')"
    if [ "$timing_broken" != 0 ] && [ "$timing_failed" = "$timing_broken" ]; then
        timing_verdict "NOT MEASURED" "${TIMING_START_LOAD:-$(load_now)} to $(load_now)" "the timing step couldn't run: $timing_note"
    else
        # Only the misses that were measured are judged: a class that couldn't run beside one that
        # missed on a settled Mac doesn't make that miss go away.
        timing_verdict "$(python3 "$NATIVE/tools/timing-verdict.py" judge --failed "$((timing_failed - timing_broken))" --end-load "$(load_now)")" \
            "${TIMING_START_LOAD:-$(load_now)} to $(load_now)" "$timing_note"
    fi
fi
if timing_alone; then
    # Not a gate: only a miss that was measured ends it non-zero.
    grep -q '^FAILED' "$OUT/timing.verdict" && exit 1
    exit 0
fi
if [ $status != 0 ]; then log "RELEASE GATE FAILED"
elif ! gate_run; then log "PARTIAL RUN PASSED (not a gate pass: steps ${STEPS[*]}${WOL_GATE_ONLY:+, only $WOL_GATE_ONLY})"
else
    if full_run; then log "RELEASE GATE PASSED"
    else log "RELEASE GATE PASSED at the $TIER tier: ${#ORDERED[@]} iPad items run, $LEFT_BY_TIER left for the full step after the push"; fi
    [ "$SHIP" = 1 ] && record_green
fi
exit $status
