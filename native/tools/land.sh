#!/bin/bash
# Lands a branch on main the fast way (docs/verification.md › "Fast releases"): merges it onto the
# current origin/main in the landing worktree, runs what its changes need, and pushes main only when
# that passes, so main's head always has a green build that native/tools/release.sh installs on the
# Mac and the iPad in minutes. One landing at a time (/tmp/wol-land.lock); the landing worktree
# stays between landings, so its builds are incremental.
#
#   bash native/tools/land.sh <branch> [--version X.Y.Z] [--no-push] [--track standard|deep]
#   bash native/tools/land.sh --main     # origin/main's head as it is (a commit pushed some other
#                                        # way), so it has a green build too
#   bash native/tools/land.sh --timing   # only measure timing for origin/main's head, on a quiet Mac
#   bash native/tools/land.sh --full     # the full gate on origin/main's head, and its verdict
#
# What runs is read from the files the branch changes (scripts/ask_track.py; lane fast-lane,
# docs/verification.md › "The gate in tiers"):
#   light     nothing the apps are built from (docs, Python, the tools, skills): no gate. The
#             Python suite when Python or the tools changed; the last green build carries over.
#             It doesn't wait behind a landing that is gating: it has its own worktree
#             (wol-landing-light, WOL_LANDING_LIGHT) and lock (/tmp/wol-land-light.lock).
#   quick     app code that is neither a screen nor his data: the gate's smoke tier
#   standard  something he sees: the area tier (smoke, plus the UI classes docs/code-map.md
#             lists for the changed files)
#   deep      what he wrote or drew, or how it is kept: the full gate
# --track raises the track, never lowers it. A landing gated below the full tier has the rest of
# the gate run after the push, by itself (the full step): it is stopped when the next landing needs
# the builds, its verdict goes in .local/gate/full.tsv, release.sh won't install past a failure,
# and once WOL_FULL_EVERY landings (default 6) have gone by without it running to the end, the
# next landing is gated in full itself.
# A branch that deletes, turns off or weakens a test that was on main is refused before any gate
# until each has its reason (scripts/changed_tests.py, lane lane-checks): a line
# "Test changed: <test>: <why>" in the lane's pitch or in a commit message on the branch.
# Timing is measured after the push and never holds a landing back (lane gate-repair,
# docs/verification.md › "Timing, after the push"): once main has the work this script ends, and
# the gate's timing step runs on by itself when the Mac has settled, from its own worktree
# (wol-timing beside the main checkout, WOL_TIMING_TREE) on the builds the landing left
# (/tmp/wol-timing.lock; a landing that builds waits for it, one that changes only docs or Python
# doesn't). Its verdict goes in .local/timing/verdicts.tsv and the green build's folder, and
# release.sh won't install past a measured miss.
# A quick, standard or deep landing's record is written here, from this log, and lands with it
# (scripts/landing_record.py, lane paper; docs/verification.md › "The landing's record"): one docs
# commit on the merged tree once every check has passed. A lane with its own record keeps it, a
# light landing has none, and a record that can't be written stops nothing.
# Every landing ends, landed or not, with the triggers that are true (scripts/team_metrics.py
# --triggers; docs/team.md › "Triggers"): five seconds at most, and never the landing's problem.
# The apps' inputs are native/, shared/ and the files outside native/ its project names. When they
# match a green build's (main gained only docs while this landed), that build's apps carry over.
# A landing that changes native/ also gives the build a new number (one more than main's, or the
# branch's own if higher), so every green build installs over the one before; --version sets the
# version name (MARKETING_VERSION) too. Settings: WOL_LANDING (the landing worktree, default
# wol-landing beside the main checkout), WOL_GREEN, and the gate's own (WOL_GATE_SIMULATORS…).
set -u -o pipefail

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
LANDING="${WOL_LANDING:-$(dirname "$MAIN")/wol-landing}"
GREEN="${WOL_GREEN:-$MAIN/.local/green}"
SELF="$NATIVE/tools/land.sh"

SORTER="$NATIVE/../scripts/ask_track.py"
LAND_LOCK="${WOL_LAND_LOCK:-/tmp/wol-land.lock}" # (the locks can be set apart only so the tests don't wait on a real landing)
TIMING_LOCK="${WOL_TIMING_LOCK:-/tmp/wol-timing.lock}"
LIGHT_LOCK="${WOL_LAND_LIGHT_LOCK:-/tmp/wol-land-light.lock}"
NOT_LIGHT=75 # a light landing's exit when the merge shows it isn't one: on to the gate's queue
FULL_PID="${WOL_FULL_PID:-/tmp/wol-full.pid}" # the full step's gate, while one runs

FORCE_GATE=0
REF="" VERSION="" PUSH=1 MAINONLY=0 TIMINGONLY=0 TIMING_OF="" TIMING_STAMP="" FULLONLY=0 FULL_OF="" FULL_FROM="" THEN_FULL="" TRACK_ASKED="" HEAVY=0
ARGS=("$@")
while [ $# -gt 0 ]; do
    case "$1" in
        --version) VERSION="$2"; shift ;;
        --no-push) PUSH=0 ;;
        --main) MAINONLY=1 ;;
        --timing) TIMINGONLY=1 ;;
        --full) FULLONLY=1 ;;
        --track) TRACK_ASKED="$2"; shift ;;
        --heavy) HEAVY=1 ;;                   # the gate's queue even for a light landing
        --timing-of) TIMING_OF="$2"; shift ;; # this script's own: the step it leaves running after a landing
        --stamp) TIMING_STAMP="$2"; shift ;;  # with it: the hash of the app inputs its builds were made from
        --then-full) THEN_FULL="$2"; shift ;; # with --timing-of: the full step follows, resuming from this gate's folder
        --full-of) FULL_OF="$2"; shift ;;     # this script's own: the full step for a commit landed at a lighter tier
        --full-from) FULL_FROM="$2"; shift ;; # with it: the landing's gate folder, whose passes stand
        -*) echo "unknown option $1"; exit 2 ;;
        *) REF="$1" ;;
    esac
    shift
done
[ $MAINONLY = 1 ] || [ $TIMINGONLY = 1 ] || [ $FULLONLY = 1 ] || [ -n "$TIMING_OF" ] || [ -n "$FULL_OF" ] || [ -n "$REF" ] || { sed -n 2,48p "$SELF"; exit 2; }
case "$TRACK_ASKED" in ""|quick|standard|deep) ;; *) echo "--track is quick, standard or deep (it raises the track the files give)"; exit 2 ;; esac

# A light landing (nothing the apps are built from) doesn't queue behind a gate: its own lock and
# worktree. Decided before any lock from the branch's own files; checked again after the merge.
is_light() {
    [ -n "$REF" ] && [ $HEAVY = 0 ] && [ -z "$VERSION" ] && [ -z "$TRACK_ASKED" ] && [ -f "$SORTER" ] || return 1
    git -C "$MAIN" fetch -q origin 2>/dev/null || return 1
    local ref="$REF" sorted
    git -C "$MAIN" rev-parse -q --verify "$ref^{commit}" >/dev/null || ref="origin/$REF"
    git -C "$MAIN" rev-parse -q --verify "$ref^{commit}" >/dev/null || return 1
    sorted="$(python3 "$SORTER" tier --repo "$MAIN" --base origin/main --head "$ref" 2>/dev/null)" || return 1
    [ "${sorted%%$'\t'*}" = light ]
}
if [ "${WOL_LAND_LOCKED:-}" != 1 ]; then
    if is_light; then
        echo "$(date +%H:%M:%S) a light landing (nothing the apps are built from): its own queue ($LIGHT_LOCK)"
        WOL_LAND_LOCKED=1 WOL_LAND_LIGHT=1 /usr/bin/lockf -k "$LIGHT_LOCK" bash "$SELF" "${ARGS[@]}"
        code=$?
        [ $code = $NOT_LIGHT ] || exit $code
        ARGS=(--heavy "${ARGS[@]}")
    fi
    if [ -n "$FULL_OF" ]; then # the full step holds no landing lock: the next landing stops it
        WOL_LAND_LOCKED=1 exec bash "$SELF" "${ARGS[@]}"
    fi
    echo "$(date +%H:%M:%S) waiting for any other landing to finish ($LAND_LOCK)"
    WOL_LAND_LOCKED=1 WOL_LAND_LIGHT= exec /usr/bin/lockf -k "$LAND_LOCK" bash "$SELF" "${ARGS[@]}"
fi
LIGHT=0
[ "${WOL_LAND_LIGHT:-}" = 1 ] && [ -n "$REF" ] && { LIGHT=1; LANDING="${WOL_LANDING_LIGHT:-$(dirname "$MAIN")/wol-landing-light}"; }

STAMP="$(date +%Y%m%d-%H%M%S)"
LOGS="${WOL_LAND_LOGS:-$MAIN/.local/land/$STAMP-$(printf '%s' "${REF:-main}" | tr -c 'A-Za-z0-9._-' '-')}"
mkdir -p "$LOGS"
log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$LOGS/land.log"; }
# The numbers to watch, at the end of every landing: the triggers that are true, as
# scripts/team_metrics.py --triggers prints them (the main checkout's copy, which reads main).
# Never the landing's problem: NUMBERS_LIMIT seconds at most, and anything that goes wrong is one
# "not measured" line.
NUMBERS_LIMIT=5
numbers() {
    local script="$MAIN/scripts/team_metrics.py" out="$LOGS/numbers.txt" pid waited=0
    [ -n "$REF" ] || [ $MAINONLY = 1 ] || return 0 # a landing, not a step one left running
    [ -f "$script" ] || script="$NATIVE/../scripts/team_metrics.py"
    [ -f "$script" ] || return 0
    (exec python3 "$script" --triggers > "$out" 2> /dev/null) &
    pid=$!
    while kill -0 "$pid" 2>/dev/null && [ $waited -lt $((NUMBERS_LIMIT * 10)) ]; do sleep 0.1; waited=$((waited + 1)); done
    if kill -0 "$pid" 2>/dev/null; then
        kill "$pid" 2>/dev/null
        echo "not measured: the numbers didn't come in $NUMBERS_LIMIT s (python3 scripts/team_metrics.py --triggers)" > "$out"
    elif ! wait "$pid" 2>/dev/null; then
        echo "not measured: the numbers couldn't be read (python3 scripts/team_metrics.py --triggers)" > "$out"
    fi
    if [ -s "$out" ]; then
        log "the numbers to watch (the triggers that are true; python3 scripts/team_metrics.py for all):"
        sed 's/^/    /' "$out" | tee -a "$LOGS/land.log"
    else
        log "the numbers to watch: no trigger is true (python3 scripts/team_metrics.py for all)"
    fi
    return 0
}
# A build this landing's gate kept below the full tier, for a commit that then didn't reach main,
# would be carried over as main's own at the next docs landing, with the rest of its gate never
# run and no timing verdict (found 2026-12-05, this lane's own second try). It is set aside with
# the landing's logs, and "latest" goes back to what it was.
set_aside_partial_green() {
    [ -n "${GATED:-}" ] && [ "$GATED" != full ] && [ -n "${HEAD_SHA:-}" ] && [ -d "$GREEN/$HEAD_SHA" ] || return 0
    mv "$GREEN/$HEAD_SHA" "$LOGS/green-not-landed" 2>/dev/null || return 0
    if [ "$(cat "$GREEN/latest" 2>/dev/null)" = "$HEAD_SHA" ]; then
        if [ -n "${LATEST_BEFORE:-}" ] && [ -d "$GREEN/$LATEST_BEFORE" ]; then
            printf '%s\n' "$LATEST_BEFORE" > "$GREEN/latest.part" && mv "$GREEN/latest.part" "$GREEN/latest"
        else
            rm -f "$GREEN/latest"
        fi
    fi
    log "the $GATED-tier build this gate kept is set aside ($LOGS/green-not-landed): its commit didn't reach main"
}
die() { set_aside_partial_green; log "NOT LANDED: $*"; numbers; exit 1; }
began=$SECONDS

# Every gate leaves 3-5 GB of result bundles and store copies, and 190 of them had filled the disk
# (2026-11-09). Only the newest few stay, the ones a landing can resume from; the text logs beside
# them stay for good.
GATES_KEPT=8
while IFS= read -r old; do # (the paths have spaces)
    rm -rf "$old"
done < <(ls -1dt "$MAIN"/.local/land/*/gate 2>/dev/null | tail -n +$((GATES_KEPT + 1)))
while IFS= read -r old; do # the timing step's folders, the same way
    rm -rf "$old"
done < <(ls -1dt "$MAIN"/.local/land/*/timing 2>/dev/null | tail -n +$((GATES_KEPT + 1)))

# MARK: Timing, after the push

# The gate's timing step for a commit: measured on a settled Mac or not at all, and written down
# either way. It never fails a landing; release.sh reads the ledger (native/tools/timing-verdict.py).
TIMING_LEDGER="${WOL_TIMING_LEDGER:-$MAIN/.local/timing/verdicts.tsv}"
TIMING_TREE="${WOL_TIMING_TREE:-$(dirname "$MAIN")/wol-timing}"
BUILDS="$LANDING/native/build/gate" # the gate's derived data; its .inputs names the app inputs it was built from

record_timing() { # commit verdict load note: the ledger, the green build's folder, the log
    local sha="$1" verdict="$2" load="$3" note="$4"
    python3 "$NATIVE/tools/timing-verdict.py" record "$TIMING_LEDGER" "$sha" "$verdict" --load "$load" --note "$note" \
        || log "the timing verdict couldn't be written to $TIMING_LEDGER"
    [ -d "$GREEN/$sha" ] && printf '%s\t%s\t%s\n' "$verdict" "$load" "$note" > "$GREEN/$sha/timing.verdict"
    log "timing: $verdict${note:+ ($note)}"
    [ "$verdict" != FAILED ] || log "a release after this one waits for the miss to be fixed, measured again (land.sh --timing) or accepted (release.sh --timing-accepted)"
}

# run_timing commit tree stamp steps…: the gate's steps run from <tree> on the landing worktree's
# builds. With a stamp, those builds must be that stamp's before and after: a land.sh from before
# the timing lock doesn't wait for it, and would build another commit under the measurement.
run_timing() {
    local sha="$1" tree="$2" stamp="$3" verdict load note
    shift 3
    if [ -n "$stamp" ] && [ "$(cat "$BUILDS.inputs" 2>/dev/null)" != "$stamp" ]; then
        record_timing "$sha" "NOT MEASURED" "" "the landing worktree's builds aren't this commit's any more"
        return
    fi
    log "timing for ${sha:0:7}, once the Mac has settled (log: $LOGS/timing)"
    (cd "$tree" && WOL_GATE_DERIVED="$BUILDS" WOL_GATE_OUT="$LOGS/timing" bash native/tools/release-gate.sh "$@") > "$LOGS/timing-run.log" 2>&1
    if [ -s "$LOGS/timing/timing.verdict" ]; then
        IFS=$'\t' read -r verdict load note < "$LOGS/timing/timing.verdict"
    else
        verdict="NOT MEASURED" load="" note="the timing step ended without a verdict ($(tail -1 "$LOGS/timing-run.log" 2>/dev/null | cut -c1-120))"
    fi
    if [ -n "$stamp" ] && [ "$(cat "$BUILDS.inputs" 2>/dev/null)" != "$stamp" ]; then
        verdict="NOT MEASURED" note="another landing built over these builds while they were being timed"
    fi
    record_timing "$sha" "$verdict" "$load" "$note"
}

# The timing step's own checkout of a commit: always a detached HEAD, never one anyone works in, so
# a landing can reset the landing worktree while the step it left behind is still measuring.
timing_tree() { # commit [tree]
    local sha="$1" tree="${2:-$TIMING_TREE}" f from
    if [ ! -d "$tree" ]; then
        git -C "$MAIN" worktree prune >/dev/null 2>&1 # a folder deleted by hand is still registered
        git -C "$MAIN" worktree add -q --detach "$tree" "$sha" || return 1
    fi
    (
        cd "$tree" || exit 1
        [ "$(pwd -P)" != "$(cd "$MAIN" && pwd -P)" ] && ! git symbolic-ref -q HEAD >/dev/null || exit 1
        git checkout -q -f --detach "$sha" && git reset -q --hard "$sha" && git clean -fdq || exit 1
        for f in native/Packages/Llama/llama.xcframework native/Packages/Phonon/PhononCore.xcframework native/Packages/Phonon/PhononModels; do
            [ -d "$f" ] && continue
            for from in "$LANDING" "$MAIN"; do # the tree that built these apps first
                [ -d "$from/$f" ] && mkdir -p "$(dirname "$f")" && cp -cR "$from/$f" "$(dirname "$f")/" && break
            done
        done
        cd native && xcodegen generate >/dev/null
    )
}

# Before anything builds or tests in the landing worktree's derived data.
wait_for_timing() {
    /usr/bin/lockf -k -t 0 "$TIMING_LOCK" true 2>/dev/null && return
    log "waiting for the last landing's timing step, which is measuring the builds this would replace ($TIMING_LOCK)"
    /usr/bin/lockf -k "$TIMING_LOCK" true 2>/dev/null || log "couldn't wait on $TIMING_LOCK; going on"
}

# MARK: The full step, after the push

# A landing gated at the smoke or area tier leaves the rest of the gate to run by itself: the same
# builds, the items its tier left out. One line in the ledger either way; release.sh reads it
# (timing-verdict.py --kind full). The next landing that builds stops it, so it never holds one up.
FULL_LEDGER="${WOL_FULL_LEDGER:-$MAIN/.local/gate/full.tsv}"
FULL_TREE="${WOL_FULL_TREE:-$(dirname "$MAIN")/wol-full}"
FULL_EVERY="${WOL_FULL_EVERY:-6}"

record_full() { # commit verdict note
    local sha="$1" verdict="$2" note="$3"
    python3 "$NATIVE/tools/timing-verdict.py" record "$FULL_LEDGER" "$sha" "$verdict" --note "$note" \
        || log "the full gate's verdict couldn't be written to $FULL_LEDGER"
    [ -d "$GREEN/$sha" ] && printf '%s\t%s\n' "$verdict" "$note" > "$GREEN/$sha/full.verdict"
    log "the full gate for ${sha:0:7}: $verdict${note:+ ($note)}"
    [ "$verdict" != FAILED ] || log "a release after this one waits for the failure to be fixed, the full gate to pass (land.sh --full) or the failure to be accepted (release.sh --full-accepted)"
}

# The classes a gate run's report says failed (at most six).
failed_classes() { # folder
    awk -F'\t' 'NR > 1 && $3 ~ /^FAIL/ {print $1}' "$1/report.tsv" 2>/dev/null | sort -u | head -6 | tr '\n' ' '
}
# What a gate run's end says of the commit: its exit code, its folder.
full_verdict() { # code folder -> verdict<TAB>note
    local code="$1" out="$2" failed
    if [ "$code" = 0 ]; then printf 'PASSED\t\n'; return; fi
    if grep -q 'GATE STOPPED' "$out/gate.log" 2>/dev/null; then
        printf 'NOT MEASURED\t%s\n' "$(grep 'GATE STOPPED' "$out/gate.log" | tail -1 | cut -d' ' -f2- | cut -c1-160)"; return
    fi
    failed="$(failed_classes "$out")"
    if [ -n "$failed" ] || grep -q 'RELEASE GATE FAILED' "$out/gate.log" 2>/dev/null; then
        printf 'FAILED\t%s\n' "${failed:-see $out/gate.log}"
    else
        printf 'NOT MEASURED\tthe gate ended without a verdict (exit %s)\n' "$code"
    fi
}

# Before anything builds over the landing worktree's builds: the full step is using them.
stop_full() {
    local pid waited=0
    pid="$(cat "$FULL_PID" 2>/dev/null || true)"
    [ -n "$pid" ] || return 0
    if ! kill -0 "$pid" 2>/dev/null || ! ps -o command= -p "$pid" 2>/dev/null | grep -q -- '--full-of'; then
        rm -f "$FULL_PID"; return 0 # a file left by a step that is gone
    fi
    log "stopping the last landing's full step (pid $pid): this needs its builds. Its verdict is NOT MEASURED"
    kill -TERM "$pid" 2>/dev/null
    while kill -0 "$pid" 2>/dev/null && [ $waited -lt 240 ]; do sleep 1; waited=$((waited + 1)); done
    kill -0 "$pid" 2>/dev/null && log "it hadn't stopped after 4 minutes; going on"
    return 0
}

# The full step: started by the timing step when that is done, holding no lock.
if [ -n "$FULL_OF" ]; then
    printf '%s\n' "$$" > "$FULL_PID"
    stopped=0 gate="" seen=""
    # What had already failed is read before the gate is told to stop: a failure it saw is kept,
    # one the stop itself causes isn't counted.
    trap 'stopped=1; seen="$(failed_classes "$LOGS/full")"; [ -n "$gate" ] && kill -TERM "$gate" 2>/dev/null' TERM INT HUP
    verdict="" note=""
    if ! /usr/bin/lockf -k -t 60 "$LAND_LOCK" true 2>/dev/null; then
        verdict="NOT MEASURED" note="another landing was already running"
    elif [ -n "$TIMING_STAMP" ] && [ "$(cat "$BUILDS.inputs" 2>/dev/null)" != "$TIMING_STAMP" ]; then
        verdict="NOT MEASURED" note="the landing worktree's builds aren't this commit's any more"
    elif ! timing_tree "$FULL_OF" "$FULL_TREE"; then
        verdict="NOT MEASURED" note="the full step's worktree couldn't be set up at $FULL_TREE"
    elif [ $stopped = 0 ]; then
        log "the rest of the gate for ${FULL_OF:0:7}: what its landing's tier left out (log: $LOGS/full)"
        (cd "$FULL_TREE" && WOL_GATE_DERIVED="$BUILDS" WOL_GATE_OUT="$LOGS/full" WOL_GATE_RESUME="$FULL_FROM" WOL_GATE_TIER=full \
            exec bash native/tools/release-gate.sh release hooks) > "$LOGS/full-run.log" 2>&1 &
        gate=$!
        code=0
        wait "$gate" || code=$?
        while kill -0 "$gate" 2>/dev/null; do sleep 1; done # a stopped gate is still deleting its simulators
        IFS=$'\t' read -r verdict note < <(full_verdict "$code" "$LOGS/full")
        if [ -n "$TIMING_STAMP" ] && [ "$(cat "$BUILDS.inputs" 2>/dev/null)" != "$TIMING_STAMP" ]; then
            verdict="NOT MEASURED" note="another landing built over these builds while they were being tested"
        fi
    fi
    if [ $stopped = 1 ]; then
        if [ -n "$seen" ]; then verdict="FAILED" note="${seen}(seen before it was stopped for the next landing)"
        else verdict="NOT MEASURED" note="stopped for the next landing"; fi
    fi
    record_full "$FULL_OF" "$verdict" "$note"
    [ "$(cat "$FULL_PID" 2>/dev/null)" = "$$" ] && rm -f "$FULL_PID"
    exit 0
fi

# The step a landing leaves running, under the timing lock.
if [ -n "$TIMING_OF" ]; then
    touch "$LOGS/timing.started"
    if timing_tree "$TIMING_OF"; then run_timing "$TIMING_OF" "$TIMING_TREE" "$TIMING_STAMP" timing
    else record_timing "$TIMING_OF" "NOT MEASURED" "" "the timing worktree couldn't be set up at $TIMING_TREE"; fi
    if [ -n "$THEN_FULL" ]; then
        WOL_LAND_LOCKED=1 WOL_LAND_LOGS="$LOGS" nohup bash "$SELF" --full-of "$TIMING_OF" --full-from "$THEN_FULL" --stamp "$TIMING_STAMP" \
            > "$LOGS/full-land.log" 2>&1 < /dev/null &
    fi
    exit 0
fi

# MARK: The merge

git -C "$MAIN" fetch -q origin || die "couldn't fetch origin"
if [ ! -d "$LANDING" ]; then
    git -C "$MAIN" worktree add -q --detach "$LANDING" origin/main || die "couldn't make the landing worktree at $LANDING"
fi
cd "$LANDING" || die "no landing worktree"
# It's land.sh's own: always a detached HEAD, never a checkout anyone works in.
[ "$(pwd -P)" != "$(cd "$MAIN" && pwd -P)" ] && ! git symbolic-ref -q HEAD >/dev/null \
    || die "$LANDING has a branch checked out; it isn't the landing worktree (set WOL_LANDING)"
git checkout -q -f --detach origin/main && git reset -q --hard origin/main && git clean -fdq \
    || die "couldn't reset the landing worktree to origin/main"
# llama.cpp's framework is kept out of git; a clone of the main checkout's saves its download.
llama=native/Packages/Llama/llama.xcframework
[ -d "$llama" ] || { [ -d "$MAIN/$llama" ] && cp -cR "$MAIN/$llama" native/Packages/Llama/; }
# So are Phonon's core and model (lane read-aloud); the gate fetches them if neither copy is there.
for phonon in native/Packages/Phonon/PhononCore.xcframework native/Packages/Phonon/PhononModels; do
    [ -d "$phonon" ] || { [ -d "$MAIN/$phonon" ] && mkdir -p native/Packages/Phonon && cp -cR "$MAIN/$phonon" native/Packages/Phonon/; }
done
BASE="$(git rev-parse HEAD)"

# An earlier gate that tested these same app inputs: what passed there isn't run again.
same_inputs_gate() {
    local prev c
    while IFS= read -r prev; do # (the paths have spaces)
        c="$(cat "$prev/commit" 2>/dev/null)" || continue
        if git cat-file -e "$c^{commit}" 2>/dev/null && git diff --quiet "$c" HEAD -- "${SAME_APPS[@]}"; then printf '%s\n' "$prev"; return; fi
    done < <(ls -1dt "$MAIN"/.local/land/*/gate 2>/dev/null | head -"$GATES_KEPT")
}
# The green build whose apps were built from what HEAD builds them from: the newest that passed
# the whole gate, and only when there is none, the newest that passed a lighter tier. (A rebuild
# gated at the smoke tier must not replace, at the next docs landing, a build that passed it all.)
same_inputs_green() {
    local g tier lighter=""
    for g in $(ls -1t "$GREEN" 2>/dev/null | grep -E '^[0-9a-f]{40}$'); do
        if git cat-file -e "$g^{commit}" 2>/dev/null && git diff --quiet "$g" HEAD -- "${SAME_APPS[@]}"; then
            tier="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("tier") or "full")' "$GREEN/$g/manifest.json" 2>/dev/null)" || tier=unread
            if [ "$tier" = full ]; then printf '%s\n' "$g"; return; fi
            [ -n "$lighter" ] || lighter="$g"
        fi
    done
    [ -z "$lighter" ] || printf '%s\n' "$lighter"
}
# What the apps are built from: native/, shared/ and every file outside native/ its project names
# (../server/prayer_import.py, ../tests/fixtures/…).
app_paths() {
    APP_PATHS=(native/ shared/ $(grep -o -E 'path: \.\./[^ ]+' native/project.yml | sed 's|path: \.\./||' | sort -u))
    # For "same apps" checks: native/'s tools and notes aren't built into them.
    SAME_APPS=("${APP_PATHS[@]}" ':(exclude)native/tools/' ':(exclude)*.md')
}

if [ $TIMINGONLY = 1 ]; then
    wait_for_timing
    stop_full
    run_timing "$BASE" "$LANDING" "" build timing
    log "done in $(( (SECONDS - began) / 60 )) min"
    exit 0
fi

# --full: every item of the gate on main's head as it is, and its verdict. What clears a failed
# full step once the fix has landed, and what to run when the step keeps being stopped.
if [ $FULLONLY = 1 ]; then
    app_paths
    wait_for_timing
    stop_full
    RESUME="$(same_inputs_gate)"
    log "the full gate on origin/main (${BASE:0:7})${RESUME:+, resuming from $(basename "$(dirname "$RESUME")")} (log: $LOGS/gate)"
    code=0
    WOL_GATE_OUT="$LOGS/gate" WOL_GATE_RESUME="$RESUME" WOL_GATE_TIER=full WOL_GATE_SHIP=0 bash native/tools/release-gate.sh > "$LOGS/gate-run.log" 2>&1 || code=$?
    grep -E 'RELEASE GATE|GATE STOPPED|FAIL|min\)$' "$LOGS/gate/gate.log" 2>/dev/null | tail -6 | tee -a "$LOGS/land.log"
    IFS=$'\t' read -r verdict note < <(full_verdict "$code" "$LOGS/gate")
    record_full "$BASE" "$verdict" "${note:-land.sh --full}"
    log "done in $(( (SECONDS - began) / 60 )) min"
    [ "$verdict" = PASSED ]; exit $?
fi

if [ $MAINONLY = 0 ]; then
    git rev-parse -q --verify "$REF^{commit}" >/dev/null || REF="origin/$REF"
    git rev-parse -q --verify "$REF^{commit}" >/dev/null || die "no branch or commit $REF"
    git merge-base --is-ancestor "$REF" HEAD && { log "$REF is already on main"; exit 0; }
    if ! git merge -q --no-ff --no-edit -m "Land ${REF#origin/} on main" "$REF" > "$LOGS/merge.log" 2>&1; then
        git merge --abort 2>/dev/null
        die "${REF#origin/} doesn't merge cleanly onto main: merge origin/main into it, then land again ($(grep CONFLICT "$LOGS/merge.log" | sed 's/.*in //' | tr '\n' ' '))"
    fi
    CHANGED="$(git diff --name-only "$BASE" HEAD)"
else
    last="$(cat "$GREEN/latest" 2>/dev/null || true)"
    [ -d "$GREEN/$BASE" ] && { log "origin/main (${BASE:0:7}) already has a green build"; exit 0; }
    CHANGED="$( [ -n "$last" ] && git cat-file -e "$last^{commit}" 2>/dev/null && git diff --name-only "$last" HEAD || echo native/)"
fi

app_paths
app_pattern="^($(printf '%s|' "${APP_PATHS[@]}" | sed 's/[.]/\\./g; s/|$//'))"
NATIVE_CHANGED="$(grep -E "$app_pattern" <<< "$CHANGED" | grep -v -E '\.md$' || true)"
PYTHON_CHANGED="$(grep -E '^(server|scripts|tests)/|^package(-lock)?\.json$' <<< "$CHANGED" || true)"
log "landing ${REF:-origin/main}: $(wc -l <<< "$CHANGED" | tr -d ' ') files changed; native: $([ -n "$NATIVE_CHANGED" ] && echo yes || echo no), Python: $([ -n "$PYTHON_CHANGED" ] && echo yes || echo no)"

# MARK: The track

# The change's size, read from its files (scripts/ask_track.py): which tier of the gate it gets.
# Anything the sorter can't read is gated in full.
TRACK=deep TIER=full AREA=""
# Main's sorter, not the branch's: a change can't sort itself. (The branch's own only when main has none yet.)
sorter="$LOGS/ask_track.py"
git show "$BASE:scripts/ask_track.py" > "$sorter" 2>/dev/null && [ -s "$sorter" ] || sorter=scripts/ask_track.py
if [ $MAINONLY = 0 ] && [ -f "$sorter" ]; then
    if sorted="$(python3 "$sorter" tier --repo . --base "$BASE" --head HEAD 2>> "$LOGS/land.log")" && [ -n "$sorted" ]; then
        IFS=$'\t' read -r TRACK TIER AREA <<< "$sorted"
        python3 "$sorter" sort --repo . --base "$BASE" --head HEAD 2>/dev/null | sed 's/^/    /' | tee -a "$LOGS/land.log"
    else
        log "the sorter couldn't read this change: the full gate"
    fi
fi
# A change the sorter gives a gate though nothing the apps are built from changed (the gate's own
# script): the last green build would carry over with no gate, so the gate is asked for.
if [ $MAINONLY = 0 ] && [ "$TRACK" != light ] && git diff --quiet "$BASE" HEAD -- "${SAME_APPS[@]}"; then
    FORCE_GATE=1
fi
rank() { case "$1" in light) echo 0 ;; quick) echo 1 ;; standard) echo 2 ;; *) echo 3 ;; esac; }
if [ -n "$TRACK_ASKED" ] && [ "$(rank "$TRACK_ASKED")" -gt "$(rank "$TRACK")" ]; then
    log "track raised from $TRACK to $TRACK_ASKED (--track)"
    [ "$TRACK" != light ] || FORCE_GATE=1 # a change to the tools, say, gated because it was asked
    TRACK="$TRACK_ASKED"
    case "$TRACK" in quick) TIER=smoke ;; standard) TIER=area ;; *) TIER=full ;; esac
fi
case "$TIER" in smoke|area|full) ;; *) TIER=full ;; esac # (a light change that does need the gate gets all of it)
if [ $LIGHT = 1 ] && [ "$TRACK" != light ]; then
    log "not a light landing once merged ($TRACK): on to the gate's queue"
    exit $NOT_LIGHT
fi

# MARK: The tests it changed

# Each test the branch deleted, turned off or weakened needs its reason (scripts/changed_tests.py).
# Refused here, before any gate. Main's checker, not the branch's, as with the sorter; and because
# it is main's, a checker that can't run stops nothing, or its own fix could never land.
checker="$LOGS/changed_tests.py"
git show "$BASE:scripts/changed_tests.py" > "$checker" 2>/dev/null && [ -s "$checker" ] || checker=scripts/changed_tests.py
if [ $MAINONLY = 0 ] && [ -f "$checker" ]; then
    code=0
    python3 "$checker" "$BASE" HEAD --repo . > "$LOGS/changed-tests.log" 2>&1 || code=$?
    if [ $code = 1 ]; then
        sed 's/^/    /' "$LOGS/changed-tests.log" | tee -a "$LOGS/land.log"
        die "the branch changes tests that were on main without saying why (above); main is unchanged"
    elif [ $code != 0 ]; then
        log "the changed-tests check couldn't read this change (exit $code, $LOGS/changed-tests.log): not checked"
    fi
fi

# MARK: The build number

# The number goes up only when what's built into the apps changed (not native/tools or notes):
# a new number is a new app, which would need the gate again.
APP_CHANGED="$( [ $MAINONLY = 0 ] && git diff --name-only "$BASE" HEAD -- "${SAME_APPS[@]}" || true)"
if [ $MAINONLY = 0 ] && { [ -n "$APP_CHANGED" ] || [ -n "$VERSION" ]; }; then
    numbers="$(python3 - "$BASE" "$VERSION" <<'EOF'
import re, subprocess, sys
from pathlib import Path
base, version = sys.argv[1], sys.argv[2]
key = 'CURRENT_PROJECT_VERSION'
main = subprocess.run(['git', 'show', f'{base}:native/project.yml'], capture_output=True, text=True).stdout
path = Path('native/project.yml')
text = path.read_text()
def build(t):
    m = re.search(rf'{key}: "(\d+)"', t)
    return int(m.group(1)) if m else 0
new = max(build(text), build(main) + 1)
text = re.sub(rf'{key}: "\d+"', f'{key}: "{new}"', text)
if version:
    text = re.sub(r'MARKETING_VERSION: "[^"]*"', f'MARKETING_VERSION: "{version}"', text)
path.write_text(text)
print(re.search(r'MARKETING_VERSION: "([^"]*)"', text).group(1), new)
EOF
)" || die "couldn't set the build number"
    read -r name number <<< "$numbers"
    if ! git diff --quiet native/project.yml; then
        git commit -q -m "$name ($number)" native/project.yml || die "couldn't commit the build number"
        NATIVE_CHANGED="${NATIVE_CHANGED:-native/project.yml}" # the number is built into the apps
    fi
    log "version $name ($number)"
fi
HEAD_SHA="$(git rev-parse HEAD)"

# A green build of the same app inputs (say this branch, gated a moment ago, before main gained a
# docs or settings commit) needs no gate again: its apps are what this commit builds.
REUSE=""
[ $FORCE_GATE = 0 ] || NATIVE_CHANGED="${NATIVE_CHANGED:-(gated with no app input changed)}"
if [ -n "$NATIVE_CHANGED" ] && [ $FORCE_GATE = 0 ]; then
    REUSE="$(same_inputs_green)"
    [ -n "$REUSE" ] && log "the apps' inputs are as green build ${REUSE:0:7}'s: no gate, its apps carry over"
fi
if [ $LIGHT = 1 ] && [ -n "$NATIVE_CHANGED" ] && [ -z "$REUSE" ]; then
    log "no green build has these app inputs, so this needs the gate: on to its queue"
    exit $NOT_LIGHT
fi

# MARK: The checks

status=0
GATED="" # the tier, when this landing ran the gate itself
if [ -n "$PYTHON_CHANGED" ] || [ -n "$NATIVE_CHANGED" ]; then
    # Native changes run it too: tests/fixtures/native-export.json is shared with the Swift suite.
    (python3 -m unittest discover -s tests -p 'test_*.py' > "$LOGS/python.log" 2>&1) & python=$!
fi
if [ -n "$NATIVE_CHANGED" ] && [ -z "$REUSE" ]; then
    # An earlier landing's gate that tested these same app inputs (it failed on something since
    # fixed outside them, in the tools or a flaky step): what passed there isn't run again.
    RESUME="$(same_inputs_gate)"
    [ -n "$RESUME" ] && log "resuming from $(basename "$(dirname "$RESUME")"): what passed there, on these app inputs, isn't run again"
    # Lighter tiers lean on the full step after the push. When it has been stopped or never started
    # for FULL_EVERY landings in a row, this landing runs the whole gate itself.
    if [ "$TIER" != full ]; then
        behind="$(python3 "$NATIVE/tools/timing-verdict.py" unmeasured "$FULL_LEDGER" 2>/dev/null || echo 0)"
        if [ "${behind:-0}" -ge "$FULL_EVERY" ]; then
            log "the full gate hasn't run to the end for the last $behind landings: this one is gated in full"
            TIER=full
        fi
    fi
    wait_for_timing
    stop_full
    LATEST_BEFORE="$(cat "$GREEN/latest" 2>/dev/null || true)"
    log "release gate, the $TIER tier ($TRACK track${AREA:+; area: $AREA}) (log: $LOGS/gate)"
    WOL_GATE_OUT="$LOGS/gate" WOL_GATE_RESUME="$RESUME" WOL_GATE_TIER="$TIER" WOL_GATE_AREA="$AREA" bash native/tools/release-gate.sh > "$LOGS/gate-run.log" 2>&1 || status=1
    grep -E 'RELEASE GATE|GATE STOPPED|GREEN|FAIL|min\)$' "$LOGS/gate/gate.log" 2>/dev/null | tail -6 | tee -a "$LOGS/land.log"
    GATED="$TIER"
fi
if [ -n "${python:-}" ]; then
    if wait $python; then log "Python suite: $(grep -E '^(Ran|OK)' "$LOGS/python.log" | tr '\n' ' ')"
    else log "Python suite FAILED: $(grep -E '^(FAIL|ERROR):' "$LOGS/python.log" | head -5 | tr '\n' ' ')"; status=1; fi
fi
if grep -q '^docs/decisions/' <<< "$CHANGED" && [ -f scripts/decisions.py ]; then
    # Two lanes can take one decision number; docs alone run no suite, so check them here.
    if out="$(python3 scripts/decisions.py check 2>&1)"; then log "decisions: $out"
    else log "decisions FAILED: $(tr '\n' ' ' <<< "$out")"; status=1; fi
fi
[ $status = 0 ] || die "checks failed (logs in $LOGS); main is unchanged"
if [ -n "$NATIVE_CHANGED" ] && [ -z "$REUSE" ] && [ -f scripts/screen_inventory.py ]; then
    # Every screen the gate's UI tests saw, on one private page (.local/inventory/index.html).
    python3 scripts/screen_inventory.py "$LOGS/gate" >> "$LOGS/land.log" 2>&1 || log "no screen inventory this time (see above)"
fi

# MARK: The record

# The landing's record, written from this log and committed on the merged tree, so it lands with
# the lane and nobody lands it by hand afterwards (scripts/landing_record.py). It comes after every
# check has passed and adds one file under docs/verification/: nothing that was gated changes, and
# the gate's green build is carried to the new commit below, as it is when main gains docs under a
# landing. The merged tree's own writer runs (the suite above has just tested it); it gates
# nothing, so it needn't be main's. Whatever goes wrong here, the landing goes on as it was gated.
GATED_SHA="$HEAD_SHA"
write_record() {
    local gate="$LOGS/gate" file="" code=0
    [ -f scripts/landing_record.py ] || return 0
    [ -f "$gate/report.tsv" ] || gate="$(same_inputs_gate)"
    file="$(python3 scripts/landing_record.py write --repo . --base "$BASE" --head "$HEAD_SHA" --logs "$LOGS" \
        --branch "${REF#origin/}" --track "$TRACK" --tier "$TIER" ${gate:+--gate "$gate"} --green "$GREEN/${REUSE:-$HEAD_SHA}" 2> "$LOGS/record.log")" || code=$?
    if [ $code != 0 ] || [ -z "$file" ] || [ ! -f "$file" ]; then
        # No record to write (the lane brought its own), or it couldn't be written: its last line says which.
        log "$(tail -1 "$LOGS/record.log" 2>/dev/null | cut -c1-200 | grep . || echo "no record written (exit $code)"); landing goes on"
    elif ! [[ "$file" =~ ^docs/verification/[A-Za-z0-9._-]+\.md$ ]]; then
        # The writer is the branch's own, and what it prints is committed after every check has
        # passed: one record under docs/verification/ and nothing else, whatever it names.
        log "the record's writer named a file that isn't a record (${file:0:80}): landing goes on without one"
        git reset -q --hard HEAD 2>/dev/null
        git clean -fdq 2>/dev/null
        return 0
    elif git add -- "$file" 2>> "$LOGS/record.log" && git commit -q -m "Record: ${REF#origin/} ($TRACK track)" -- "$file" >> "$LOGS/record.log" 2>&1; then
        HEAD_SHA="$(git rev-parse HEAD)"
        log "the landing's record: $file (written from this log; it lands with the lane)"
        return 0
    else
        log "the landing's record couldn't be committed (see $LOGS/record.log); landing goes on without one"
    fi
    # Nothing of a record that didn't make it stays in the tree that is pushed.
    git reset -q -- docs/verification 2>/dev/null
    git clean -fdq -- docs/verification 2>/dev/null
    return 0
}
if [ $MAINONLY = 0 ] && [ $PUSH = 1 ] && [ "$TRACK" != light ]; then
    write_record
fi

# A landing that left native/ as it was keeps the last green build's apps, which were built from
# the same native/ tree.
carry() { # [green commit]: the latest by default
    local last="${1:-}"
    [ -n "$last" ] || last="$(cat "$GREEN/latest" 2>/dev/null)" || return 1
    [ -d "$GREEN/$last" ] && git cat-file -e "$last^{commit}" 2>/dev/null && git diff --quiet "$last" HEAD -- "${SAME_APPS[@]}" || return 1
    rm -rf "$GREEN/$HEAD_SHA.part"
    cp -cR "$GREEN/$last" "$GREEN/$HEAD_SHA.part"
    python3 -c 'import json, sys; p = sys.argv[1]; m = json.load(open(p)); m.update(carried_from=m["commit"], commit=sys.argv[2]); json.dump(m, open(p, "w"), indent=1)' \
        "$GREEN/$HEAD_SHA.part/manifest.json" "$HEAD_SHA"
    rm -f "$GREEN/$HEAD_SHA.part"/install-*.log
    mv "$GREEN/$HEAD_SHA.part" "$GREEN/$HEAD_SHA"
    printf '%s\n' "$HEAD_SHA" > "$GREEN/latest.part" && mv "$GREEN/latest.part" "$GREEN/latest"
    log "green build carried over from ${last:0:7} (the apps' inputs unchanged)"
}
if [ -n "$REUSE" ]; then
    carry "$REUSE" || die "couldn't carry green build ${REUSE:0:7} over"
elif [ -z "$NATIVE_CHANGED" ]; then
    # Not always the latest: a landing still in its gate may have kept a newer one that isn't on main yet.
    carry "$(same_inputs_green)" || log "no green build to carry over: run land.sh --main to gate main's head"
elif [ "$HEAD_SHA" != "$GATED_SHA" ]; then
    # The gate kept its build under the commit it tested; the record is one docs commit on top.
    # carry says no only when it can't start; a copy that failed halfway leaves no manifest, and a
    # head with no green build must never be what lands.
    if ! carry "$GATED_SHA" || [ ! -f "$GREEN/$HEAD_SHA/manifest.json" ]; then
        log "the green build couldn't be carried to the record's commit: landing without the record"
        rm -rf "$GREEN/$HEAD_SHA.part"
        git reset -q --hard "$GATED_SHA" || die "couldn't go back to the commit the gate passed (${GATED_SHA:0:7})"
        HEAD_SHA="$GATED_SHA"
        [ -f "$GREEN/$HEAD_SHA/manifest.json" ] || die "the gate passed but kept no green build (see $LOGS/gate/gate.log)"
        printf '%s\n' "$HEAD_SHA" > "$GREEN/latest.part" 2>/dev/null && mv "$GREEN/latest.part" "$GREEN/latest" 2>/dev/null
    else
        # One green build a landing, not two: the gate keeps the eight newest folders.
        rm -rf "$GREEN/$GATED_SHA"
    fi
elif [ ! -d "$GREEN/$HEAD_SHA" ]; then
    die "the gate passed but kept no green build (see $LOGS/gate/gate.log)"
fi

# MARK: Main

if [ $MAINONLY = 1 ] || [ $PUSH = 0 ]; then
    [ $MAINONLY = 0 ] || [ "$GATED" != full ] || record_full "$HEAD_SHA" PASSED "gated in full (land.sh --main)"
    log "done in $(( (SECONDS - began) / 60 )) min, nothing pushed (${HEAD_SHA:0:7})"
    numbers
    exit 0
fi
if ! git push -q origin HEAD:main 2> "$LOGS/push.log"; then
    # main moved while this ran (a push that didn't come through land.sh): land again on top of it.
    tries=$(( ${WOL_LAND_TRIES:-0} + 1 ))
    [ $tries -lt 4 ] || die "main kept moving; pushed nothing ($(tail -1 "$LOGS/push.log"))"
    log "main moved while landing; landing again on the new main"
    export WOL_LAND_TRIES=$tries
    # A landing that waited for the gate lands again with light landings held back, so one of them
    # can't move main under it a second time. (Its gated build carries over: the same app inputs.)
    if [ $LIGHT = 0 ] && [ "${WOL_LAND_HOLDS_LIGHT:-}" != 1 ]; then
        WOL_LAND_HOLDS_LIGHT=1 exec /usr/bin/lockf -k "$LIGHT_LOCK" bash "$SELF" "${ARGS[@]}"
    fi
    exec bash "$SELF" "${ARGS[@]}"
fi
log "LANDED ${REF#origin/} as ${HEAD_SHA:0:7} on main in $(( (SECONDS - began) / 60 )) min; release with: bash native/tools/release.sh"
# What was sent to TestFlight against what main now holds (lane testflight-send), in one line.
[ -f scripts/testflight_notes.py ] && python3 scripts/testflight_notes.py status --short --ref HEAD 2>/dev/null | sed 's/^/    /' | tee -a "$LOGS/land.log"
# Chats started in the project folder read the main checkout's AGENTS.md, CLAUDE.md, skills and
# hooks, so keep it on main's head: fast-forward only, and only when it is on main with nothing
# uncommitted (untracked files are left alone), so no one's work there is touched.
if [ "$(git -C "$MAIN" symbolic-ref -q --short HEAD 2>/dev/null)" = main ]; then
    if [ -n "$(git -C "$MAIN" status --porcelain --untracked-files=no 2>/dev/null)" ]; then
        log "the main checkout has uncommitted changes, so it wasn't updated: git merge --ff-only origin/main there once they're committed"
    elif git -C "$MAIN" merge -q --ff-only "$HEAD_SHA" > /dev/null 2>&1; then
        log "the main checkout is now at ${HEAD_SHA:0:7}, so new chats in the project folder read what just landed"
    else
        log "the main checkout couldn't fast-forward (it has commits of its own): look at git log origin/main..main there"
    fi
else
    log "(a checkout on main: git merge --ff-only origin/main)"
fi

# Timing for what just landed, when it has built apps no verdict covers yet (a build carried over
# from a landing that was timed brings its verdict with it; one carried from a gate that never
# reached main has none).
# The full step follows it when this landing's gate ran at a lighter tier; a landing gated in full
# is its own full gate.
# The tier is the build's own (its manifest), not whether this run gated: a landing that gated,
# found main moved and landed again carries its build over, and still owes the rest of the gate.
# (A manifest with no tier is from before the tiers, so it was gated in full; one that can't be read vouches for nothing.)
BUILD_TIER="$(python3 -c 'import json, sys; print(json.load(open(sys.argv[1])).get("tier", "full"))' "$GREEN/$HEAD_SHA/manifest.json" 2>/dev/null || echo unread)"
then_full=()
if [ $LIGHT = 0 ] && [ -n "$NATIVE_CHANGED" ] && [ ! -s "$GREEN/$HEAD_SHA/full.verdict" ]; then
    if [ "$BUILD_TIER" = full ]; then
        record_full "$HEAD_SHA" PASSED "gated in full when it landed"
    elif [ "$BUILD_TIER" = unread ]; then
        record_full "$HEAD_SHA" "NOT MEASURED" "its green build's manifest couldn't be read: bash native/tools/land.sh --full"
    else
        from="$LOGS/gate"
        [ -f "$from/report.tsv" ] || from="$(same_inputs_gate)" # the gate that passed it, on an earlier try
        then_full=(--then-full "${from:-$LOGS/gate}")
    fi
fi
if [ $LIGHT = 0 ] && [ -n "$NATIVE_CHANGED" ] && { [ ! -s "$GREEN/$HEAD_SHA/timing.verdict" ] || [ ${#then_full[@]} -gt 0 ]; }; then
    stamp="$(WOL_GATE_OUT="$LOGS/timing" bash native/tools/release-gate.sh __inputs 2>/dev/null)"
    if [ -n "$stamp" ] && [ "$(cat "$BUILDS.inputs" 2>/dev/null)" = "$stamp" ]; then
        # Left running by itself, so whoever landed can release now. It takes the timing lock before
        # this script lets go of the landing lock (the marker says it has).
        WOL_LAND_LOCKED=1 WOL_LAND_LOGS="$LOGS" nohup /usr/bin/lockf -k "$TIMING_LOCK" bash "$SELF" --timing-of "$HEAD_SHA" --stamp "$stamp" \
            ${then_full[@]+"${then_full[@]}"} > "$LOGS/timing-land.log" 2>&1 < /dev/null &
        for _ in $(seq 1 20); do [ -e "$LOGS/timing.started" ] && break; sleep 0.5; done
        log "timing for ${HEAD_SHA:0:7} is being measured by itself (log: $LOGS/timing-land.log; verdicts: $TIMING_LEDGER)"
        [ ${#then_full[@]} = 0 ] || log "the rest of the gate (this landed at the $BUILD_TIER tier) runs after it, until the next landing needs the builds (verdicts: $FULL_LEDGER)"
    else
        [ -s "$GREEN/$HEAD_SHA/timing.verdict" ] || record_timing "$HEAD_SHA" "NOT MEASURED" "" "its builds aren't in the landing worktree (a carried-over build): bash native/tools/land.sh --timing"
        [ ${#then_full[@]} = 0 ] || record_full "$HEAD_SHA" "NOT MEASURED" "its builds aren't in the landing worktree: bash native/tools/land.sh --full"
    fi
fi
numbers
