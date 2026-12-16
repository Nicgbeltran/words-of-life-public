#!/bin/bash
# A paired A/B bench of one Mac logic probe (docs/verification.md › "Benches on a frozen study"): a base commit
# against a head (a commit, or a checkout as it stands, uncommitted edits included), alternating which goes
# first, each run in a fresh process on a fresh APFS clone of a frozen study (bench-study.sh). It reads the
# probe's `PROBE <name> = <n> ms` lines, and their `(cpu <n> ms)` when the probe gives the thread's CPU time,
# which a busy Mac moves far less than wall time. Nothing is written to the main checkout's gate ledgers.
#
#   bash native/tools/bench-probe.sh --test SermonMarksSpeedProbeTests/testOneAutosaveOfASermonPageWithAndWithoutMarks \
#        --study <frozen folder> --study-env WOL_SERMON_SPEED_COPY \
#        [--base origin/main] [--head <ref>|<checkout folder>] [--runs 5] [--env NAME=value]... \
#        [--max-load 40] [--wait 600] [--onone] [--probe-file native/Tests/<File>.swift]... [--out <folder>]
#
#   --base / --head  default origin/main and this checkout (as it stands)
#   --env            more settings for the probe, given to it as TEST_RUNNER_NAME=value
#   --max-load       a run waits (up to --wait seconds) for the one-minute load to fall under this; the bench
#                    refuses to start when the five-minute load is over twice it. Every run records its load.
#   --probe-file     the head's copy of this file is built into the base too, so both sides time the same probe
#                    (a probe that learned to print CPU time on the head's branch measures main's code as well)
#   --onone          build without optimization (the Debug default); by default both sides build with -O, as
#                    the app ships, so a probe times what he runs rather than unoptimized code
#
# Results go in <this checkout>/.local/bench/<time>/ (runs.tsv, summary.txt, summary.json), or --out.
set -u -o pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
HERE="$(cd "$NATIVE/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
# One toolchain for both sides and for the gate (release-gate.sh pins the same default).
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
LOCK=/tmp/wol-xcodebuild.lock

PROBE_FILES=()
TEST="" STUDY="" STUDY_ENV="" BASE_REF="origin/main" HEAD_REF="$HERE" RUNS=5 MAX_LOAD=40 WAIT=600 OPT=1 OUT=""
EXTRA=()
while [ $# -gt 0 ]; do
    case "$1" in
        --test) TEST="$2"; shift ;;
        --study) STUDY="$2"; shift ;;
        --study-env) STUDY_ENV="$2"; shift ;;
        --base) BASE_REF="$2"; shift ;;
        --head) HEAD_REF="$2"; shift ;;
        --runs) RUNS="$2"; shift ;;
        --env) EXTRA+=("TEST_RUNNER_$2"); shift ;;
        --max-load) MAX_LOAD="$2"; shift ;;
        --wait) WAIT="$2"; shift ;;
        --onone) OPT=0 ;;
        --probe-file) PROBE_FILES+=("$2"); shift ;;
        --out) OUT="$2"; shift ;;
        *) echo "bench-probe: unknown option $1" >&2; exit 2 ;;
    esac
    shift
done
die() { echo "bench-probe: $*" >&2; exit 2; }
[ -n "$TEST" ] || die "--test Class/method is needed"
[ -n "$STUDY_ENV" ] || die "--study-env (the probe's variable for its study folder, without TEST_RUNNER_) is needed"
bash "$NATIVE/tools/bench-study.sh" --check "$STUDY" >/dev/null || die "the study at '$STUDY' isn't a frozen copy, or it changed (bench-study.sh --check)"
case "$(cd "$STUDY" && pwd -P | tr '[:upper:]' '[:lower:]')" in
    *"/application support/words of life"*) die "never his real study: freeze a copy with bench-study.sh" ;;
esac

OUT="${OUT:-$HERE/.local/bench/$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$OUT/clones" || die "couldn't make $OUT"
# Absolute: the test runner's own folder isn't this one, and a relative study path there opens a new, empty study.
OUT="$(cd "$OUT" && pwd)"
trap 'rm -rf "$OUT/clones"' EXIT
log() { printf '%s %s\n' "$(date +%H:%M:%S)" "$*" | tee -a "$OUT/bench.log"; }
load1() { sysctl -n vm.loadavg | awk '{print $2}'; }
load5() { sysctl -n vm.loadavg | awk '{print $3}'; }
over() { awk -v a="$1" -v b="$2" 'BEGIN {exit !(a > b)}'; }

if over "$(load5)" "$(awk -v m="$MAX_LOAD" 'BEGIN {print m * 2}')"; then
    die "the Mac is too busy to bench: five-minute load $(load5), more than twice --max-load $MAX_LOAD"
fi

# MARK: The two builds

# A side's checkout: a folder is used as it stands; a ref gets a detached worktree of its own under .local/bench.
tree_of() { # ref-or-folder name
    local ref="$1" name="$2" tree sha
    if [ -d "$ref/native" ]; then (cd "$ref" && pwd); return 0; fi
    sha="$(git -C "$HERE" rev-parse --verify "$ref^{commit}" 2>/dev/null)" || die "no commit '$ref'"
    tree="$HERE/.local/bench/trees/${sha:0:12}"
    if [ ! -f "$tree/.git" ]; then
        rm -rf "$tree"; git -C "$HERE" worktree prune
        git -C "$HERE" worktree add -q --detach "$tree" "$sha" >&2 || die "couldn't check out $ref"
    fi
    # As the commit has it (a probe file copied in by an earlier bench put back); ignored files, builds included, stay.
    git -C "$tree" checkout -q -f --detach "$sha" && git -C "$tree" clean -fdq || die "couldn't reset $tree"
    echo "$tree"
}
build_side() { # name tree
    local name="$1" tree="$2" flags=(CODE_SIGNING_ALLOWED=NO COMPILER_INDEX_STORE_ENABLE=NO)
    [ "$OPT" = 1 ] && flags+=(SWIFT_OPTIMIZATION_LEVEL=-O)
    # The packages kept out of git, cloned from the main checkout rather than fetched again (147 MB for Phonon).
    local llama=native/Packages/Llama/llama.xcframework kept
    [ -d "$tree/$llama" ] || cp -cR "$MAIN/$llama" "$tree/native/Packages/Llama/" || die "no llama.xcframework for $name"
    for kept in PhononCore.xcframework PhononModels; do
        [ -d "$tree/native/Packages/Phonon/$kept" ] || [ ! -d "$MAIN/native/Packages/Phonon/$kept" ] \
            || cp -cR "$MAIN/native/Packages/Phonon/$kept" "$tree/native/Packages/Phonon/" || die "no Phonon $kept for $name"
    done
    (cd "$tree/native" && bash tools/fetch-phonon.sh >/dev/null && xcodegen generate --quiet) || die "fetch-phonon or xcodegen failed for $name"
    log "building $name ($(git -C "$tree" rev-parse --short HEAD)$( [ -n "$(git -C "$tree" status --porcelain -- native)" ] && echo ", with uncommitted edits"))"
    local began=$SECONDS
    (cd "$tree/native" && /usr/bin/lockf -k -t 3600 "$LOCK" xcodebuild build-for-testing -project WordsOfLife.xcodeproj \
        -scheme WordsOfLifeTests -destination 'platform=macOS,arch=arm64' -derivedDataPath "$tree/native/build/bench" "${flags[@]}") \
        > "$OUT/build-$name.log" 2>&1 || die "the $name build failed ($OUT/build-$name.log)"
    log "built $name in $((SECONDS - began)) s"
}
BASE_TREE="$(tree_of "$BASE_REF" base)"
HEAD_TREE="$(tree_of "$HEAD_REF" head)"
[ "$BASE_TREE" != "$HEAD_TREE" ] || die "base and head are the same checkout"
for file in ${PROBE_FILES[@]+"${PROBE_FILES[@]}"}; do
    case "$file" in native/Tests/*.swift) ;; *) die "--probe-file takes a test file under native/Tests: '$file'" ;; esac
    [ -f "$HEAD_TREE/$file" ] || die "no $file in the head"
    case "$BASE_TREE" in "$HERE/.local/bench/trees/"*) ;; *) die "the base must be a commit (its own bench tree) to take a probe file" ;; esac
    cp "$HEAD_TREE/$file" "$BASE_TREE/$file" || die "couldn't copy $file into the base"
done
{
    printf 'test\t%s\nbase\t%s %s\nhead\t%s %s\nstudy\t%s\nruns\t%s\noptimized\t%s\ndeveloper_dir\t%s\nprobe_files\t%s\n' "$TEST" \
        "$BASE_REF" "$(git -C "$BASE_TREE" rev-parse --short HEAD)" "$HEAD_REF" "$(git -C "$HEAD_TREE" rev-parse --short HEAD)" \
        "$STUDY" "$RUNS" "$OPT" "$DEVELOPER_DIR" "${PROBE_FILES[*]:-}"
} > "$OUT/meta.tsv"
build_side base "$BASE_TREE"
build_side head "$HEAD_TREE"

# MARK: The runs

printf 'round\tside\tload\tmetric\twall_ms\tcpu_ms\n' > "$OUT/runs.tsv"
run_side() { # round side tree
    local round="$1" side="$2" tree="$3" clone="$OUT/clones/$1-$2" waited=0 load
    while over "$(load1)" "$MAX_LOAD" && [ $waited -lt "$WAIT" ]; do sleep 15; waited=$((waited + 15)); done
    load="$(load1)"
    bash "$NATIVE/tools/bench-study.sh" --clone "$STUDY" "$clone" >/dev/null || die "couldn't clone the study"
    (cd "$tree/native" && env "TEST_RUNNER_$STUDY_ENV=$clone" ${EXTRA[@]+"${EXTRA[@]}"} xcodebuild test-without-building \
        -collect-test-diagnostics never -project WordsOfLife.xcodeproj -scheme WordsOfLifeTests -destination 'platform=macOS,arch=arm64' \
        -derivedDataPath "$tree/native/build/bench" "-only-testing:WordsOfLifeTests/$TEST") > "$OUT/run-$round-$side.log" 2>&1
    local status=$?
    rm -rf "$clone"
    bash "$NATIVE/tools/tests-ran.sh" "$OUT/run-$round-$side.log" "$TEST" >/dev/null 2>&1 || die "no test ran in round $round ($side): $OUT/run-$round-$side.log"
    [ "$status" = 0 ] || log "round $round $side: the test failed (exit $status); its PROBE lines are kept"
    grep -q '^PROBE .* ms' "$OUT/run-$round-$side.log" || die "round $round ($side) printed no PROBE timing: $OUT/run-$round-$side.log"
    python3 "$NATIVE/tools/bench-probe.py" lines "$round" "$side" "$load" < "$OUT/run-$round-$side.log" >> "$OUT/runs.tsv"
    log "round $round $side at load $load: $(grep -c '^PROBE ' "$OUT/run-$round-$side.log") PROBE lines"
}
for round in $(seq 1 "$RUNS"); do
    if [ $((round % 2)) = 1 ]; then run_side "$round" base "$BASE_TREE"; run_side "$round" head "$HEAD_TREE"
    else run_side "$round" head "$HEAD_TREE"; run_side "$round" base "$BASE_TREE"; fi
done

python3 "$NATIVE/tools/bench-probe.py" summary "$OUT/runs.tsv" --json "$OUT/summary.json" | tee "$OUT/summary.txt"
log "results in $OUT"
