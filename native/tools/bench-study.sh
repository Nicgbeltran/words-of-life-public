#!/bin/bash
# A frozen, private copy of the study for benches (docs/verification.md › "Benches on a frozen study").
# Speed runs that copy his live study compare today's study with tomorrow's: his new notes and ink change
# the input between a baseline and a re-run. This takes one consistent copy, stamps what it holds and
# makes it read-only, so a bench run on it next week reads the same study, and says so if it doesn't.
#
#   bash native/tools/bench-study.sh                 freeze his Mac study now; prints the folder
#   bash native/tools/bench-study.sh --from <dir>    freeze another study folder (a scratch one)
#   bash native/tools/bench-study.sh --check <dir>   exit 0 if <dir> is unchanged since it was frozen
#   bash native/tools/bench-study.sh --clone <dir> <to>   a writable APFS clone of <dir> for one run
#
# The copies live in <main checkout>/.local/bench-study/<date>-<schema>/ (ignored by git, never pushed,
# never in a result bundle). Copying reads the study only (sqlite .backup through mode=ro or immutable=1),
# exactly as release-gate.sh's copy_study does; nothing is written to his folder.
set -u -o pipefail
umask 077

NATIVE="$(cd "$(dirname "$0")/.." && pwd)"
MAIN="$(cd "$NATIVE" && cd "$(git rev-parse --git-common-dir)/.." && pwd)"
HOME_DIR="${WOL_BENCH_STUDIES:-$MAIN/.local/bench-study}"
REAL="$HOME/Library/Application Support/Words of Life/Native"

die() { echo "bench-study: $*" >&2; exit 2; }

# What a frozen copy is checked by: the store's bytes, the schema the app recorded, and row counts that a
# reader can compare at a glance (written as `name<TAB>value`, one a line).
stamp_of() { # folder
    local d="$1" t
    printf 'store_sha256\t%s\n' "$(shasum -a 256 "$d/Study.store" | cut -c1-64)"
    printf 'library_sha256\t%s\n' "$(shasum -a 256 "$d/Library.sqlite" | cut -c1-64)"
    printf 'schema_sha256\t%s\n' "$( { [ -f "$d/Study.schema" ] && shasum -a 256 "$d/Study.schema" | cut -c1-64; } || echo none)"
    for t in ZNOTE ZWRITINGLEAF ZWRITINGPIECE ZQUESTIONFLAG ZMARK ZSCRIPTUREINK ZSERMONSESSION; do
        printf 'rows_%s\t%s\n' "$t" "$(sqlite3 "file:$d/Study.store?immutable=1" "select count(*) from $t" 2>/dev/null || echo none)"
    done
}

case "${1:-}" in
    --check)
        d="${2:-}"; [ -s "$d/STAMP" ] || die "no STAMP in '$d'"
        now="$(stamp_of "$d")"; was="$(grep -v -E '^(frozen|from)' "$d/STAMP")"
        if [ "$now" = "$was" ]; then echo "unchanged: $d"; exit 0; fi
        echo "CHANGED since it was frozen: $d" >&2
        diff <(echo "$was") <(echo "$now") >&2
        exit 1 ;;
    --clone)
        d="${2:-}" to="${3:-}"
        [ -s "$d/STAMP" ] || die "no STAMP in '$d'"
        [ -n "$to" ] && [ ! -e "$to" ] || die "the clone's folder must be new: '$to'"
        mkdir -p "$(dirname "$to")" && cp -cR "$d" "$to" && chmod -R u+w "$to" || die "couldn't clone $d"
        echo "$to"; exit 0 ;;
esac

FROM="$REAL"
if [ "${1:-}" = --from ]; then FROM="${2:-}"; fi
[ -s "$FROM/Study.store" ] || die "no Study.store in '$FROM'"
[ -s "$FROM/Library.sqlite" ] || die "no Library.sqlite in '$FROM'"
case "$(cd "$HOME_DIR" 2>/dev/null && pwd -P)/" in
    "$(cd "$FROM" && pwd -P)"/*) die "the copies can't go inside the study they copy" ;;
esac

schema="$( { [ -f "$FROM/Study.schema" ] && shasum -a 256 "$FROM/Study.schema" | cut -c1-8; } || echo noschema)"
OUT="$HOME_DIR/$(date +%Y-%m-%d)-$schema"
[ -e "$OUT" ] && OUT="$OUT-$(date +%H%M%S)"
mkdir -p "$OUT.part" || die "couldn't make $OUT.part"
trap 'rm -rf "$OUT.part"' EXIT

for db in Study.store Library.sqlite; do
    # With the app quit a store has no -wal, and mode=ro alone can't open it ("unable to open database file").
    open="mode=ro"; [ -e "$FROM/$db-wal" ] || open="immutable=1"
    sqlite3 "file:$FROM/$db?$open" ".backup '$OUT.part/$db'" || die "couldn't copy $db"
done
for dir in .Study_SUPPORT Handwriting LaunchCache; do
    [ -d "$FROM/$dir" ] && { cp -cR "$FROM/$dir" "$OUT.part/" || die "couldn't copy $dir"; }
done
[ -f "$FROM/Study.schema" ] && cp "$FROM/Study.schema" "$OUT.part/"
find "$FROM" -maxdepth 1 \( -name 'Study.n*-backup' -o -name 'VaultStamp.txt' \) -exec cp {} "$OUT.part/" \;

{
    printf 'frozen\t%s\n' "$(date '+%Y-%m-%d %H:%M:%S %z')"
    printf 'from\t%s\n' "$( [ "$FROM" = "$REAL" ] && echo "his Mac study" || echo "$FROM")"
    stamp_of "$OUT.part"
} > "$OUT.part/STAMP" || die "couldn't write the stamp"
mv "$OUT.part" "$OUT" || die "couldn't move the copy into place"
trap - EXIT
chmod -R a-w "$OUT"
echo "$OUT"
