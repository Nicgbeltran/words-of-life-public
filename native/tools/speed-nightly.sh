#!/bin/bash
# The nightly tour: origin/main's head against the release that was newest at the last finished tour, on the Mac,
# on private clones of a read-only copy of his study (lane speed-nightly, docs/lanes/speed-nightly.md).
# Run by the launchd job beside it (native/tools/*.wol-speed-nightly.plist), which the author installs.
#
#   bash native/tools/speed-nightly.sh [--now] [--base <ref>] [--runs N] [--settle-minutes N]
#
# It skips the night, adding nothing, outside 01:00–05:00 on the Mac's clock (launchd fires a run missed in sleep
# at the next wake), when the Mac was touched in the last 15 minutes, when a landing runs, when the Mac
# doesn't settle, or when main's app inputs haven't changed; a week of skipped nights in a row files one task.
# Input while it works stops the night: the build or tour under way is ended and the Mac is his. --now is for
# running it by hand: no hours, no input check, and its skips don't count. Everything goes in the main
# checkout's .local/speed-nightly (reports/latest.md is the last report).
# Nothing of the study leaves the copies, and the copies are deleted when it ends.
set -u -o pipefail
umask 077
export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
W="$MAIN/.local/speed-nightly"
TOUR="$NATIVE/tools/speed-tour-mac.sh"
PY="$NATIVE/tools/speed-nightly.py"
REAL="$HOME/Library/Application Support/Words of Life/Native"
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
BUNDLE="$WOL_BUNDLE_ID"
mkdir -p "$W/reports" "$W/nights" "$W/apps"

if [ "${WOL_NIGHTLY_LOCKED:-}" != 1 ]; then # one at a time; a second one simply doesn't run
    WOL_NIGHTLY_LOCKED=1 exec /usr/bin/lockf -k -t 0 "$W/lock" bash "$0" "$@"
fi

NOW=0 BASE_REF="" RUNS=7 SETTLE=30
while [ $# -gt 0 ]; do
    case "$1" in
        --now) NOW=1 ;;
        --base) BASE_REF="$2"; shift ;;
        --runs) RUNS="$2"; shift ;;
        --settle-minutes) SETTLE="$2"; shift ;;
        *) echo "unknown option $1"; exit 2 ;;
    esac
    shift
done
export WOL_TOUR_SETTLE_MINUTES="$SETTLE"

STAMP="$(date +%Y-%m-%d-%H%M)"
NIGHT="$W/nights/$STAMP"
STUDY="$W/study"
TREE="$W/tree"
DD="$W/dd"
PREFS="$W/prefs-before.plist"
PREFS_SAVED=0
mkdir -p "$NIGHT"
log() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" | tee -a "$W/nightly.log"; }

idle_seconds() { local i; i="$(ioreg -c IOHIDSystem | awk '/HIDIdleTime/ {print int($NF/1000000000); exit}')"; echo "${i:-0}"; } # unread counts as just touched
touched() { [ "$NOW" = 0 ] && [ "$(idle_seconds)" -lt 30 ]; }

# A command run in the background and watched: if he touches the Mac it is ended, with its children
# (the app under the tour, xcodebuild under lockf), and this returns 4.
guarded() {
    "$@" & local job=$!
    while kill -0 "$job" 2>/dev/null; do
        if touched; then
            pkill -TERM -P "$job"; kill -TERM "$job" 2>/dev/null
            sleep 2; pkill -KILL -P "$job"; kill -KILL "$job" 2>/dev/null
            wait "$job" 2>/dev/null
            return 4
        fi
        sleep 3
    done
    wait "$job"
}

mac_state() {
    local locked
    case "$(ioreg -n Root -d1 -a | plutil -extract IOConsoleLocked raw - 2>/dev/null)" in
        true) locked=locked ;; false) locked=unlocked ;; *) locked=unknown ;;
    esac
    printf 'load%s, swap %s, screen %s' "$(sysctl -n vm.loadavg | tr -d '{}')" "$(sysctl -n vm.swapusage | awk '{print $6}')" "$locked"
}

write_report() { # the report of a night with no comparison, and the latest pointer
    { printf '# Nightly speed tour, %s\n\n%s\n\nMac: %s\n' "$STAMP" "$1" "$(mac_state)"; } > "$NIGHT/report.md"
    publish
}
publish() { cp "$NIGHT/report.md" "$W/reports/$STAMP.md" && cp "$NIGHT/report.md" "$W/reports/latest.md"; }

skip() { # a night that didn't tour: a week of them in a row, unattended, files one task, so a job that never gets to run can't hide
    log "skipped: $1"; write_report "**Skipped:** $1"
    if [ "$NOW" = 0 ]; then
        local n; n=$(( $(cat "$W/skipped" 2>/dev/null || echo 0) + 1 ))
        echo "$n" > "$W/skipped"
        [ $((n % 7)) = 0 ] && log "task: $(python3 "$PY" skipped "$n nights in a row. The last, $STAMP: $1. Each night's reason is in $W/nightly.log.")"
    fi
    exit 0
}
nothing_new() { log "nothing new: $1"; write_report "**Nothing to check:** $1"; echo 0 > "$W/skipped"; exit 0; }
broken() { # the tour itself failed: three nights of that in a row become one task
    local n; n=$(( $(cat "$W/failures" 2>/dev/null || echo 0) + 1 ))
    echo "$n" > "$W/failures"
    log "broken ($n in a row): $1"
    write_report "**Couldn't run:** $1"
    [ "$n" -ge 3 ] && log "task: $(python3 "$PY" broken "The last run: $STAMP: $1. Its log: $W/nightly.log.")"
    exit 1
}
stopped() { # 3: the Mac stopped being settled; 4: he came back; 75: lockf gave up on the build lock; else the caller's failure
    case "$1" in
        3) skip "the Mac stopped being settled partway ($2)" ;;
        4) skip "you came back to the Mac partway ($2)" ;;
        75) skip "another build held the build lock for 15 minutes ($2)" ;;
    esac
}

# MARK: Afterwards, however it ends

cleanup() {
    rm -rf "$STUDY"
    if [ "$PREFS_SAVED" = 1 ]; then
        if restore_prefs; then rm -f "$PREFS"; else log "couldn't put his preferences back: the saved copy stays in $PREFS"; fi
    fi
    python3 -I "$NATIVE/tools/prune-launch-services.py" --keep "$HOME/Applications/Words of Life.app" --root "$W" > /dev/null 2>&1 \
        || log "couldn't prune the build copies from Launch Services"
    find "$W/nights" -mindepth 1 -maxdepth 1 -type d -mtime +14 -exec rm -rf {} + 2>/dev/null
    ls -1t "$W/apps" | tail -n +5 | while IFS= read -r old; do rm -rf "${W:?}/apps/$old"; done
}
# wol-sim-scratch's step 4: a debug copy shares the installed app's preferences. A scratch store keeps
# view settings to itself; anything else the tour wrote goes back here. The whole file is imported, then what
# was added deleted (defaults import merges), so an interrupted restore leaves his values. Only unattended:
# by hand (--now) he may be changing settings in his own app, so the keys are logged and left.
restore_prefs() {
    local now added
    now="$W/prefs-after.plist"
    defaults export "$BUNDLE" "$now" || return 1
    added="$(python3 - "$PREFS" "$now" <<'EOF'
import plistlib, sys
before, after = (plistlib.load(open(p, "rb")) for p in sys.argv[1:3])
changed = [k for k in before if after.get(k) != before[k]]
added = [k for k in after if k not in before]
print("\n".join(["CHANGED " + k for k in changed] + ["ADDED " + k for k in added]))
EOF
)" || { rm -f "$now"; return 1; }
    rm -f "$now"
    [ -n "$added" ] || { log "preferences: unchanged"; return 0; }
    if [ "$NOW" = 1 ]; then # his values before the run stay, the only copy of them
        mv "$PREFS" "$W/prefs-before-$STAMP.plist" || return 1
        log "preferences changed during a run by hand, left as they are: $(tr '\n' ';' <<< "$added") (before: prefs-before-$STAMP.plist)"
        return 0
    fi
    defaults import "$BUNDLE" "$PREFS" || return 1
    grep '^ADDED ' <<< "$added" | sed 's/^ADDED //' | while IFS= read -r key; do defaults delete "$BUNDLE" "$key"; done
    log "preferences put back: $(tr '\n' ';' <<< "$added")"
}

# MARK: Tonight or not

if [ "$NOW" = 0 ]; then
    hour=$((10#$(date +%H)))
    { [ "$hour" -ge 1 ] && [ "$hour" -lt 5 ]; } || skip "it's outside 01:00–05:00 (a run missed in sleep, at the next wake)"
    pmset -g batt 2>/dev/null | grep -q 'Battery Power' && skip "the Mac is on battery power"
    [ "$(idle_seconds)" -ge 900 ] || skip "the Mac was in use in the last 15 minutes"
fi
rm -rf "$STUDY" # what a run killed outright left
# Its saved preferences are days old by now: putting them back would undo his changes since.
[ ! -f "$PREFS" ] || { mv "$PREFS" "$W/prefs-left-by-a-killed-run.plist"; log "a killed run left its saved preferences: kept as prefs-left-by-a-killed-run.plist, not put back"; }
/usr/bin/lockf -k -t 0 /tmp/wol-land.lock true || skip "a landing is running"
bash "$TOUR" --settled || skip "the Mac didn't settle in $SETTLE minutes: $(mac_state)"
[ "$NOW" = 1 ] || [ "$(idle_seconds)" -ge 900 ] || skip "the Mac was in use while it settled" # the wait can take half an hour

# MARK: What's compared

git -C "$MAIN" fetch -q origin || log "couldn't fetch origin: using origin/main as last fetched"
MAIN_SHA="$(git -C "$MAIN" rev-parse origin/main)"
APP_PATHS=(native/ shared/ $(git -C "$MAIN" show "$MAIN_SHA:native/project.yml" | grep -o -E 'path: \.\./[^ ]+' | sed 's|path: \.\./||' | sort -u))
SAME_APPS=("${APP_PATHS[@]}" ':(exclude)native/tools/' ':(exclude)*.md') # land.sh's: what's built into the apps
same_apps() { git -C "$MAIN" diff --quiet "$1" "$2" -- "${SAME_APPS[@]}"; }

LAST="$(cat "$W/last-toured" 2>/dev/null || true)"
if [ -n "$LAST" ] && [ -z "$BASE_REF" ] && same_apps "$LAST" "$MAIN_SHA"; then
    nothing_new "main's app inputs are ${LAST:0:7}'s, the last tour's"
fi
if [ -n "$BASE_REF" ]; then
    BASE_SHA="$(git -C "$MAIN" rev-parse "$BASE_REF^{commit}")" || skip "no $BASE_REF"
    BASE_WHY="chosen by hand (--base)"
else
    BASE_SHA="$(python3 "$PY" baseline "$MAIN" "$MAIN_SHA" "${LAST:--}" "${SAME_APPS[@]}")" || skip "no release to compare main with"
    if [ -n "$LAST" ]; then BASE_WHY="the newest release at the last finished tour ($(stat -f %Sm -t %Y-%m-%d "$W/last-toured"))"
    else BASE_WHY="the newest release that differs from main (the first tour)"; fi
fi
log "main ${MAIN_SHA:0:7} against ${BASE_SHA:0:7}"
caffeinate -i -d -w $$ &
trap cleanup EXIT
trap 'exit 1' TERM INT HUP

# MARK: The builds

app_of() { echo "$W/apps/$1/Words of Life.app"; }
built_as() { # a kept build of the same app inputs
    local kept
    for kept in $(ls -1t "$W/apps"); do
        [ -x "$(app_of "$kept")/Contents/MacOS/Words of Life" ] && same_apps "$kept" "$1" && { echo "$kept"; return 0; }
    done
    return 1
}
BUILT=0
build() { # the commit: its hooks build, kept in apps/<commit>/
    local s
    # A folder that isn't its own worktree would send git to the main checkout, which it's inside.
    if [ "$(git -C "$TREE" rev-parse --show-toplevel 2>/dev/null)" != "$(cd "$TREE" 2>/dev/null && pwd -P)" ] || [ ! -f "$TREE/.git" ]; then
        rm -rf "$TREE"; git -C "$MAIN" worktree prune
        git -C "$MAIN" worktree add -q --detach "$TREE" "$1" || return 1
    fi
    git -C "$TREE" checkout -q -f --detach "$1" && git -C "$TREE" clean -fdq || return 1
    local llama=native/Packages/Llama/llama.xcframework
    [ -d "$TREE/$llama" ] || cp -cR "$MAIN/$llama" "$TREE/native/Packages/Llama/" || return 1
    (cd "$TREE/native" && xcodegen generate --quiet) || return 1
    (cd "$TREE/native" && guarded /usr/bin/lockf -k -t 900 /tmp/wol-xcodebuild.lock xcodebuild build -project WordsOfLife.xcodeproj \
        -scheme WordsOfLifeMac -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath "$DD" \
        -allowProvisioningUpdates "SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG CLOUD_SYNC") > "$NIGHT/build-${1:0:7}.log" 2>&1
    s=$?; [ "$s" = 0 ] || return "$s"
    rm -rf "$W/apps/$1"; mkdir -p "$W/apps/$1"
    cp -cR "$DD/Build/Products/Release/Words of Life.app" "$W/apps/$1/" || return 1
    BUILT=1
}
for role in BASE MAIN; do
    eval "sha=\$${role}_SHA"
    if kept="$(built_as "$sha")"; then eval "${role}_APP=\$(app_of \$kept)"; continue; fi
    log "building ${sha:0:7}"
    build "$sha"; s=$?
    [ "$s" = 0 ] || { stopped "$s" "building"; broken "the build of ${sha:0:7} failed (exit $s; ${NIGHT}/build-${sha:0:7}.log)"; }
    eval "${role}_APP=\$(app_of \$sha)"
done
if [ "$BUILT" = 1 ]; then
    sleep 300; bash "$TOUR" --settled || skip "the Mac didn't settle after the builds"
    [ "$NOW" = 1 ] || [ "$(idle_seconds)" -ge 900 ] || skip "the Mac was in use after the builds"
fi

# MARK: The tours

defaults export "$BUNDLE" "$PREFS" || broken "couldn't save his preferences first"
PREFS_SAVED=1
copy_study() { # a consistent copy of his study (release-gate.sh copy_study, and what its speed step adds)
    local db open
    [ -s "$REAL/Study.store" ] || return 1
    mkdir -p "$1"
    for db in Study.store Library.sqlite; do
        # With the app quit a store has no -wal, and mode=ro alone can't open it ("unable to open database file").
        open="mode=ro"; [ -e "$REAL/$db-wal" ] || open="immutable=1"
        sqlite3 "file:$REAL/$db?$open" ".backup '$1/$db'" || return 1
    done
    if [ -d "$REAL/.Study_SUPPORT" ]; then cp -cR "$REAL/.Study_SUPPORT" "$1/" || return 1; fi
    if [ -f "$REAL/Study.schema" ]; then cp "$REAL/Study.schema" "$1/" || return 1; fi
    if [ -d "$REAL/Handwriting" ]; then cp -cR "$REAL/Handwriting" "$1/" || return 1; fi
    if [ -d "$REAL/LaunchCache" ]; then cp -cR "$REAL/LaunchCache" "$1/" || return 1; fi
    find "$REAL" -maxdepth 1 \( -name 'Study.n*-backup' -o -name 'VaultStamp.txt' \) -exec cp {} "$1/" \;
}
# A build that can't open the study sets it aside, starts a blank one and carries on (Store.makeContainer), and a
# tour of a blank study would read as fast.
study_opened() { # the folder a tour just ran on
    local rows
    [ -z "$(find "$1" -maxdepth 1 -name 'Study-unopened-*' -print -quit)" ] || return 1
    rows="$(sqlite3 "file:$1/Study.store?mode=ro" 'select count(*) from ZNOTE' 2>/dev/null)"
    [ "${rows:-0}" -gt 0 ]
}
release_cant_open() { [ "$1" = BASE ] && ! study_opened "$2"; } # role, the folder its warm run used
copy_study "$STUDY/seed" || broken "couldn't copy the study"
for role in BASE MAIN; do
    cp -cR "$STUDY/seed" "$STUDY/warm-$role" || broken "couldn't clone the study"
    eval "app=\$${role}_APP"
    guarded bash "$TOUR" "$app" "$STUDY/warm-$role" 180 > "$NIGHT/warm-$role.out" 2>&1; s=$?
    stopped "$s" "warming"
    if [ "$s" = 0 ] && study_opened "$STUDY/warm-$role"; then continue; fi
    # The release can't open today's study, as after a schema change (it set it aside, or tours a blank one): there's nothing
    # to compare tonight, and it never will open it, so the next tour starts from this main. Anything else (a crash or a slow
    # launch on an opened study, or main failing) is the tour being broken, and the baseline stays.
    release_cant_open "$role" "$STUDY/warm-$role" || broken "the $role build's warm run failed (exit $s; ${NIGHT}/warm-$role.out)"
    printf '%s\n' "$MAIN_SHA" > "$W/last-toured"
    skip "${BASE_SHA:0:7} can't open today's study, so there's no comparison tonight; the next tour starts from main"
done
rm -rf "$STUDY/seed"

tour_once() { # role lowercase, ROLE, run number: one run on a new clone of that build's warmed study
    local d="$STUDY/run" s app
    rm -rf "$d"; cp -cR "$STUDY/warm-$2" "$d" || return 1
    eval "app=\$${2}_APP"
    guarded bash "$TOUR" "$app" "$d" 180 > "$NIGHT/$1-$3.out" 2>&1; s=$?
    rm -rf "$d"
    return "$s"
}
round() { # from, to: alternating, the order turned each run so neither build always goes first
    local i first s
    for i in $(seq "$1" "$2"); do
        if [ $((i % 2)) = 1 ]; then first="base:BASE main:MAIN"; else first="main:MAIN base:BASE"; fi
        for pair in $first; do
            tour_once "${pair%:*}" "${pair#*:}" "$i"; s=$?
            case "$s" in 3|4) stopped "$s" "the tours" ;; esac
            [ "$s" = 0 ] || log "run $i of $pair failed (exit $s)"
        done
    done
}

export NIGHTLY_WHEN="$STAMP (the Mac's clock)"
export NIGHTLY_MAIN="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' "$MAIN_APP/Contents/Info.plist" | tr '\n' ' ')${MAIN_SHA:0:7}"
export NIGHTLY_BASE="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' "$BASE_APP/Contents/Info.plist" | tr '\n' ' ')${BASE_SHA:0:7}"
export NIGHTLY_BASE_WHY="$BASE_WHY"
export NIGHTLY_MAC="$(mac_state)"
log "tours: $RUNS each ($NIGHTLY_MAC)"
round 1 "$RUNS"
python3 "$PY" compare "$NIGHT"; verdict=$?
if [ "$verdict" = 10 ]; then # a suspect gets as many runs again, and has to hold on all of them
    log "something looks slower: a second round"
    round "$((RUNS + 1))" "$((RUNS * 2))"
fi
python3 "$PY" compare "$NIGHT" --final; verdict=$?
case "$verdict" in
    0|10) ;;
    11) publish; log "a slowdown couldn't be filed in the task tracker: the next tour stays on this baseline"; exit 1 ;;
    2) broken "too few tours finished (${NIGHT})" ;;
    *) broken "the comparison failed (exit $verdict)" ;;
esac
publish
log "done: $(sed -n '/^\*\*/{p;q;}' "$NIGHT/report.md")"
printf '%s\n' "$MAIN_SHA" > "$W/last-toured"
echo 0 > "$W/failures"
echo 0 > "$W/skipped"
