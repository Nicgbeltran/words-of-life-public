#!/bin/bash
# Send the public edition to TestFlight: iPad, iPhone and Mac in one go (lanes public-edition and
# testflight-send, docs/testflight.md).
#
# A send reaches other people: testers get the build. So the bare command, which uploads, is run by
# an agent only on the author's yes for that send. It asks nothing itself.
#
#   bash native/tools/testflight.sh             # the checks before a send, free library, archive iOS +
#                                               #   Mac, check, upload both; then What to Test, the tag
#                                               #   that records the send, and what is left for a person
#   bash native/tools/testflight.sh --status    # what TestFlight has and how far main is ahead of it
#                                               #   (builds nothing, sends nothing; anyone may run it)
#   bash native/tools/testflight.sh --export    # the same as a send, but export the signed apps to
#                                               #   native/build/testflight/export instead of uploading
#   bash native/tools/testflight.sh --ios       # only iPad and iPhone (or --mac for the Mac)
#   bash native/tools/testflight.sh --keep-library   # reuse native/build/public-library as built
#   bash native/tools/testflight.sh --new-bible      # the BSB's chapter files changed on purpose (see below)
#   bash native/tools/testflight.sh --anyway "<why>" # go on although the checks before a send say no;
#                                               #   the check it went past and the why are kept in the
#                                               #   send's tag. Never past uncommitted changes on an
#                                               #   upload, and never past the kinds-of-record or
#                                               #   fields checks
#   bash native/tools/testflight.sh --models    # print StudySchema.models, for shared/public-cloudkit-models.txt
#   bash native/tools/testflight.sh --fields    # print their stored fields, for native/tools/public-cloudkit-fields.txt
#   bash native/tools/testflight.sh --unsigned  # a dry run with no Apple account: archive both apps
#                                               #   unsigned in Release and check what they carry
#
# The checks before a send: this checkout must be main on GitHub or behind it, with no uncommitted
# changes in what the apps are built from (nor in scripts/public_library.py, public_book_edits.py and bsb_chapters.py,
# which decide the text that ships), and a build that passed the gate must have been made from those
# same files (the main checkout's .local/green, as land.sh leaves). A dry run (--unsigned) skips them.
# The commit checked is the one built, tagged and written about, even if the checkout moves meanwhile.
# Needs, once (docs/testflight.md): Xcode signed in to the team's Apple account (Settings › Apple
# Accounts), the app record for the public bundle id (WOL_BUNDLE_ID_PUBLIC) in App Store Connect, and the
# public container's CloudKit schema deployed to Production. Uploads go through Xcode's account,
# so no API key is kept anywhere. Every signed app is exported and its entitlements checked before
# anything is uploaded, so a build signed for the wrong container or environment never reaches testers.
# After the upload it writes the testers' "What to Test" (and copies it), tags the commit
# testflight-<version>-b<build> and pushes the tag (the tag is the record of the send), and prints
# the clicks that only a person in App Store Connect can make.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
NATIVE="$ROOT/native"
OUT="$NATIVE/build/testflight"
DD="$NATIVE/build/testflight-dd"
NOTES="$ROOT/scripts/testflight_notes.py" # status, the checks before a send, What to Test, the tag
# Whose build this is (native/Identity.xcconfig, docs/identity.md).
. "$NATIVE/tools/identity.sh" || exit 1
TEAM="$WOL_TEAM_ID"
DESTINATION=upload
PLATFORMS=(ios mac)
KEEP_LIBRARY=0
NEW_BIBLE=0
UNSIGNED=0
ANYWAY=""
ANYWAY_NOTE="" # what the send's tag keeps when --anyway went past a check
UPLOADED=()   # the platforms already uploaded in this run

while [ $# -gt 0 ]; do
  case "$1" in
    --export) DESTINATION=export ;;
    --ios) PLATFORMS=(ios) ;;
    --mac) PLATFORMS=(mac) ;;
    --keep-library) KEEP_LIBRARY=1 ;;
    --new-bible) NEW_BIBLE=1 ;;
    --unsigned) UNSIGNED=1; DESTINATION=none ;;
    --models) MODELS_ONLY=1 ;;
    --fields) FIELDS_ONLY=1 ;;
    --status) STATUS_ONLY=1 ;;
    --anyway)
      [ $# -ge 2 ] && [ -n "$2" ] && [ "${2#--}" = "$2" ] || { echo '--anyway needs its reason: --anyway "<why>"' >&2; exit 2; }
      ANYWAY="$2"; shift ;;
    -h|--help) awk 'NR > 1 && /^set -euo/ { exit } NR > 1' "$0"; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 2 ;;
  esac
  shift
done

say() { printf '\n== %s\n' "$*"; }
if [ "${STATUS_ONLY:-0}" = 1 ]; then  # how far behind main TestFlight is; never a failure
  python3 "$NOTES" status
  exit 0
fi
if [ "${MODELS_ONLY:-0}" = 1 ]; then  # the deployed list's lines (after deploying the schema)
  awk '/static let models/{f=1} f{print} f&&/^ *\]/{exit}' "$NATIVE/WordsOfLife/Model/Models.swift" \
    | grep -oE '[A-Za-z0-9_]+\.self' | sed 's/\.self$//' | sort
  exit 0
fi
if [ "${FIELDS_ONLY:-0}" = 1 ]; then  # the deployed field list's lines (after deploying the schema)
  python3 "$NOTES" --repo "$ROOT" fields
  exit 0
fi

# One build number per upload: the project's build, then the time (UTC), so a second upload of the
# same version is still newer (CFBundleVersion takes up to three integers).
PROJECT_BUILD=$(sed -nE 's/^ *CURRENT_PROJECT_VERSION: *"?([0-9]+)"?.*/\1/p' "$NATIVE/project.yml" | head -1)
VERSION=$(sed -nE 's/^ *MARKETING_VERSION: *"?([0-9.]+)"?.*/\1/p' "$NATIVE/project.yml" | head -1)
BUILD="$PROJECT_BUILD.$(date -u +%y%m%d%H%M)"
say "Words of Life $VERSION ($BUILD), public edition → $DESTINATION"
mkdir -p "$OUT"
send_note() { printf '%s %s\n' "$(date '+%Y-%m-%d %H:%M:%S')" "$*" >> "$OUT/send.log"; } # what each run did, and why

# The checks before a send, before anything is built: what goes to testers is a commit of main the
# gate passed on, never a branch, a half-finished edit or apps nobody tested (testflight_notes.py
# preflight). Its exit is 3 when uncommitted changes are among the reasons: --anyway never passes
# those on an upload, since what was built would be no commit at all.
if [ "$UNSIGNED" = 0 ]; then
  say "The checks before a send"
  set +e
  python3 "$NOTES" preflight --failed-to "$OUT/preflight-failed.txt" > "$OUT/preflight.txt"
  checks=$?
  set -e
  cat "$OUT/preflight.txt"
  failed=$(tr '\n' ';' 2>/dev/null < "$OUT/preflight-failed.txt" | sed 's/;$//; s/;/; /g')
  if [ "$checks" = 0 ]; then
    send_note "$VERSION ($BUILD): the checks before a send passed"
  elif [ -n "$ANYWAY" ] && { [ "$checks" != 3 ] || [ "$DESTINATION" != upload ]; }; then
    echo "  going on anyway, past: $failed. Why: $ANYWAY"
    ANYWAY_NOTE="sent with --anyway past the checks before a send ($failed): $ANYWAY"
    send_note "$VERSION ($BUILD): going on --anyway past: $failed ($ANYWAY)"
  else
    if [ "$checks" = 3 ] && [ -n "$ANYWAY" ]; then
      echo "Not sent: uncommitted changes are never sent, even with --anyway. Commit and land them first." >&2
    else
      echo "Not sent: the checks before a send said no (above). Land the work first (bash native/tools/land.sh <branch>)." >&2
    fi
    send_note "$VERSION ($BUILD): refused by the checks before a send: $failed"
    exit 1
  fi
fi
# The commit that is built, once: a landing during the build may move this checkout, and the tag,
# What to Test and the log must name what was sent, not wherever the checkout is by then.
SENT_COMMIT=$(git -C "$ROOT" rev-parse HEAD 2>/dev/null || echo unknown)

# The public iCloud schema is deployed by hand (docs/testflight.md steps 2–3), and a build with kinds
# of record it hasn't got can't sync them. shared/public-cloudkit-models.txt is the list of
# StudySchema.models' names written when the schema was last deployed; a build with other names waits
# for the schema to be written and deployed again (lane own-books). Their fields are compared next,
# with native/tools/public-cloudkit-fields.txt (since 2026-12-06, when five fields had reached main after the
# 12-01 deploy and 0.170.0 had carried them unseen). A dry run only says so, and --anyway passes
# neither: Production's schema is permanent.
study_models() {
  awk '/static let models/{f=1} f{print} f&&/^ *\]/{exit}' "$NATIVE/WordsOfLife/Model/Models.swift" \
    | grep -oE '[A-Za-z0-9_]+\.self' | sed 's/\.self$//' | sort
}
deployed=$(sort "$ROOT/shared/public-cloudkit-models.txt" 2>/dev/null || true)
deploy_steps() {
  echo "A build with them couldn't sync them. The schema is deployed by hand and can't be taken back, so, in this order"
  echo "(docs/testflight.md › \"A model change after the first upload\"):"
  echo "  1. An agent builds a development copy of the public Mac app and runs it in front, on the unlocked Mac, with"
  echo "     WOL_INIT_CLOUDKIT_SCHEMA=1 and a scratch store (the exact open command is in docs/testflight.md, step 2),"
  echo "     again until it prints \"CloudKit schema written\". It takes the keyboard for a minute: ask the author first."
  echo "  2. The author: icloud.developer.apple.com › $WOL_ICLOUD_CONTAINER_PUBLIC › Deploy Schema Changes… › Deploy."
  echo "  3. bash native/tools/testflight.sh --models > shared/public-cloudkit-models.txt and"
  echo "     bash native/tools/testflight.sh --fields > native/tools/public-cloudkit-fields.txt, land both, and send again."
}
if [ "$(study_models)" != "$deployed" ]; then
  added=$(comm -23 <(study_models) <(echo "$deployed") | tr '\n' ' ')
  if [ "$UNSIGNED" = 1 ]; then
    echo "  note: the study's kinds of record differ by name from shared/public-cloudkit-models.txt (new: ${added:-none}); a new kind of record needs the public iCloud schema deployed first"
  else
    {
      echo "Not sent: the study's kinds of record differ by name from shared/public-cloudkit-models.txt,"
      echo "the list written when the public iCloud schema was last deployed."
      echo "A new kind of record needs the public iCloud schema deployed first."
      if [ -n "$added" ]; then
        echo "New in the study, and not on that list:"
        comm -23 <(study_models) <(echo "$deployed") | sed 's/^/    /'
      else
        echo "Nothing is new: a kind of record on that list has left the study, and the public iCloud schema only grows."
      fi
      deploy_steps
    } >&2
    send_note "$VERSION ($BUILD): refused, kinds of record not on the deployed list: ${added:-none new}"
    exit 1
  fi
fi

# The fields of each kind of record (stored properties; testflight_notes.py fields says how they are
# read) against the list written at the last deploy. A field Production hasn't got makes a tester's
# saves of that record fail there, so it waits for the same deploy as a new kind of record.
fields_now=$(python3 "$NOTES" --repo "$ROOT" fields) \
  || { echo "Not sent: the study's fields couldn't be read (python3 scripts/testflight_notes.py fields)." >&2; exit 1; }
fields_list="$ROOT/native/tools/public-cloudkit-fields.txt"
new_fields=$(LC_ALL=C comm -23 <(printf '%s\n' "$fields_now" | LC_ALL=C sort -u) \
  <(LC_ALL=C sort -u "$fields_list" 2>/dev/null || true) | grep -v '^$' || true)
if [ -n "$new_fields" ]; then
  if [ "$UNSIGNED" = 1 ]; then
    echo "  note: the study has fields not in native/tools/public-cloudkit-fields.txt ($(echo $new_fields | sed 's/ /, /g')); a new field needs the public iCloud schema deployed first"
  else
    {
      echo "Not sent: the study has fields not in native/tools/public-cloudkit-fields.txt,"
      echo "the list written when the public iCloud schema was last deployed."
      [ -f "$fields_list" ] || echo "(That list is missing from this checkout, so every field counts as new.)"
      echo "A new field on a kind of record needs the public iCloud schema deployed first. New in the study:"
      echo "$new_fields" | sed 's/^/    /'
      deploy_steps
    } >&2
    send_note "$VERSION ($BUILD): refused, fields not on the deployed list: $(echo $new_fields | tr '\n' ' ')"
    exit 1
  fi
fi

if [ "$KEEP_LIBRARY" = 1 ] && [ -f "$NATIVE/build/public-library/library.sqlite3" ]; then
  say "Reusing the free library in native/build/public-library"
  python3 "$ROOT/scripts/public_library.py" --check
else
  say "Building the free library"
  python3 "$ROOT/scripts/public_library.py"
fi
say "Writing the BSB as the study Bible's chapters"
python3 "$ROOT/scripts/bsb_chapters.py"
# The study text is frozen: testers' notes are anchored to these exact chapters, and a device that
# updates before another would put new words under notes made on the old ones (no chapter record
# syncs). shared/public-bible-manifest.txt is the text every build carries; a change goes only with
# --new-bible, and then into that file in the same commit.
made=$(cat "$NATIVE/build/public-bible/manifest.txt")
frozen=$(cat "$ROOT/shared/public-bible-manifest.txt")
if [ "$made" != "$frozen" ]; then
  if [ "$NEW_BIBLE" = 1 ]; then
    echo "  the BSB's chapters changed (--new-bible): commit shared/public-bible-manifest.txt with $made"
    echo "$made" > "$ROOT/shared/public-bible-manifest.txt"
  else
    echo "the BSB's chapters differ from shared/public-bible-manifest.txt; testers' notes rest on those." >&2
    echo "If the change is meant, run again with --new-bible." >&2
    exit 1
  fi
fi

# A failure after an upload leaves a half send: that platform's build is up, but nothing records it.
# Every stop from here on says so, and prints the line that records what went up.
stop() {
  echo "$1" >&2
  if [ "$DESTINATION" = upload ] && [ "${#UPLOADED[@]}" -gt 0 ]; then
    {
      echo "Half sent: ${UPLOADED[*]} of $VERSION ($BUILD) was uploaded from ${SENT_COMMIT:0:8} before this stopped."
      echo "Testers will get that build, and nothing records it yet. Record it:"
      echo "  python3 scripts/testflight_notes.py sent $VERSION $BUILD --commit $SENT_COMMIT --platforms ${UPLOADED[*]}"
      echo "  git push origin testflight-$VERSION-b$BUILD"
    } >&2
    send_note "$VERSION ($BUILD): half sent (${UPLOADED[*]} uploaded), then stopped: $1"
  fi
  exit 1
}

cd "$NATIVE"
[ -d Packages/Llama/llama.xcframework ] || bash tools/fetch-llama.sh
# The project names Phonon's package (lane read-aloud), so it must resolve even though the public apps don't link it.
bash tools/fetch-phonon.sh
xcodegen generate >/dev/null

export_options() { # $1: export (signed copies on disk) or upload (to App Store Connect)
  cat > "$OUT/ExportOptions-$1.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>method</key><string>app-store-connect</string>
  <key>destination</key><string>$1</string>
  <key>teamID</key><string>$TEAM</string>
  <key>signingStyle</key><string>automatic</string>
  <key>uploadSymbols</key><true/>
  <key>manageAppVersionAndBuildNumber</key><false/>
</dict>
</plist>
PLIST
}
export_options export
export_options upload

# What a signed public app must say: Production iCloud and pushes, the public container, and on
# the Mac the sandbox. Read from the signed binary, not from project.yml.
check_signed() {
  local app="$1" platform="$2" ents
  ents=$(codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - 2>/dev/null || true)
  python3 - "$platform" "$ents" "$WOL_ICLOUD_CONTAINER_PUBLIC" "$WOL_ICLOUD_CONTAINER" <<'PY'
import json, sys
platform, raw, public_container, own_container = sys.argv[1:5]
e = json.loads(raw) if raw.strip() else {}
problems = []
if public_container not in e.get('com.apple.developer.icloud-container-identifiers', []):
    problems.append('not signed for the public iCloud container')
if own_container in e.get('com.apple.developer.icloud-container-identifiers', []):
    problems.append("signed for the author's own container")
env = e.get('com.apple.developer.icloud-container-environment', 'Production')
if env != 'Production':
    problems.append(f'iCloud environment is {env}')
aps = e.get('aps-environment') or e.get('com.apple.developer.aps-environment')
if aps != 'production':
    problems.append(f'push environment is {aps}')
if platform == 'mac' and e.get('com.apple.security.app-sandbox') is not True:
    problems.append('the Mac app is not sandboxed')
if any('application-groups' in k for k in e):
    problems.append('signed with an app group (the public edition has none)')
print('  entitlements: ' + ('; '.join(problems) if problems else 'Production, public container' + (', sandboxed' if platform == 'mac' else '')))
sys.exit(1 if problems else 0)
PY
}

for platform in "${PLATFORMS[@]}"; do
  if [ "$platform" = ios ]; then
    scheme=WordsOfLifePublic; dest='generic/platform=iOS'
  else
    scheme=WordsOfLifePublicMac; dest='generic/platform=macOS'
  fi
  archive="$OUT/$scheme-$BUILD.xcarchive"
  signing=(-allowProvisioningUpdates)
  [ "$UNSIGNED" = 1 ] && signing=(CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO)
  say "Archiving $scheme$([ "$UNSIGNED" = 1 ] && echo ' (unsigned)')"
  /usr/bin/lockf /tmp/wol-xcodebuild.lock xcodebuild archive -project WordsOfLife.xcodeproj \
    -scheme "$scheme" -configuration Release -destination "$dest" -archivePath "$archive" \
    -derivedDataPath "$DD" "${signing[@]}" CURRENT_PROJECT_VERSION="$BUILD" \
    COMPILER_INDEX_STORE_ENABLE=NO > "$OUT/$scheme-archive.log" 2>&1 || {
      grep -E 'error:' "$OUT/$scheme-archive.log" | sort -u | head -20
      stop "archive failed: $OUT/$scheme-archive.log"; }

  app=$(find "$archive/Products/Applications" -maxdepth 1 -name '*.app' | head -1)
  library="$app/public-library"
  [ "$platform" = mac ] && library="$app/Contents/Resources/public-library"
  [ -f "$library/library.sqlite3" ] || stop "the archive has no bundled library"
  bible="${library%/public-library}/public-bible"
  [ "$(find "$bible" -name '*.md' | wc -l | tr -d ' ')" = 1189 ] || stop "the archive doesn't carry the 1,189 BSB chapters"
  python3 "$ROOT/scripts/public_library.py" --check --out "$library" >/dev/null || {
    stop "the bundled library failed its licence check"; }
  echo "  library: bundled and clean ($(du -sh "$library" | cut -f1))"
  plist="$app/Info.plist"; [ "$platform" = mac ] && plist="$app/Contents/Info.plist"
  echo "  app: $(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist") $(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$plist") ($(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$plist"))"
  [ "$UNSIGNED" = 1 ] && continue

  # Signed copies first, always: their entitlements are checked before anything goes up.
  say "Exporting $scheme"
  /usr/bin/lockf /tmp/wol-xcodebuild.lock xcodebuild -exportArchive -archivePath "$archive" \
    -exportOptionsPlist "$OUT/ExportOptions-export.plist" -exportPath "$OUT/export/$scheme-$BUILD" \
    -allowProvisioningUpdates > "$OUT/$scheme-export.log" 2>&1 || {
      grep -E 'error:|Error' "$OUT/$scheme-export.log" | sort -u | head -20
      stop "export failed: $OUT/$scheme-export.log"; }
  if [ "$platform" = ios ]; then
    ipa=$(find "$OUT/export/$scheme-$BUILD" -name '*.ipa' | head -1)
    tmp=$(mktemp -d); unzip -q "$ipa" -d "$tmp"
    signed_ok=0; check_signed "$(find "$tmp/Payload" -maxdepth 1 -name '*.app')" ios && signed_ok=1; rm -rf "$tmp"
  else
    pkg=$(find "$OUT/export/$scheme-$BUILD" -name '*.pkg' | head -1)
    tmp=$(mktemp -d); pkgutil --expand-full "$pkg" "$tmp/x" >/dev/null
    signed_ok=0; check_signed "$(find "$tmp/x" -maxdepth 4 -name '*.app' | head -1)" mac && signed_ok=1; rm -rf "$tmp"
  fi
  [ "$signed_ok" = 1 ] || stop "not uploaded: $scheme's signed app failed its entitlement check"

  if [ "$DESTINATION" = upload ]; then
    say "Uploading $scheme"
    /usr/bin/lockf /tmp/wol-xcodebuild.lock xcodebuild -exportArchive -archivePath "$archive" \
      -exportOptionsPlist "$OUT/ExportOptions-upload.plist" -exportPath "$OUT/upload/$scheme-$BUILD" \
      -allowProvisioningUpdates > "$OUT/$scheme-upload.log" 2>&1 || {
        grep -E 'error:|Error' "$OUT/$scheme-upload.log" | sort -u | head -20
        stop "upload failed: $OUT/$scheme-upload.log"; }
    UPLOADED+=("$platform")
    echo "  uploaded to App Store Connect"
  fi
done

say "Done: $VERSION ($BUILD)"
if [ "$UNSIGNED" = 1 ]; then
  echo "A dry run: both apps archived unsigned in Release and their bundles checked. Nothing was signed or uploaded."
  rm -rf "$OUT"/*-"$BUILD".xcarchive # 2 GB each, and unsigned: no use to keep
elif [ "$DESTINATION" = upload ]; then
  echo "Uploaded: ${PLATFORMS[*]}. App Store Connect processes each build for a few minutes, then it appears under TestFlight."
  send_note "$VERSION ($BUILD): uploaded (${PLATFORMS[*]}) from ${SENT_COMMIT:0:8}"
  # Everything from here is what a script can still do once every platform asked for is up. None
  # of it can take the upload back, so a step that fails says what to run by hand and the rest goes on.

  # The words for testers, from the decisions landed since the last send (so before this send's
  # tag exists), and onto the clipboard for App Store Connect.
  say "What to Test"
  if python3 "$NOTES" notes --ref "$SENT_COMMIT" --version "$VERSION"; then
    if command -v pbcopy >/dev/null 2>&1 && pbcopy < "$OUT/what-to-test.txt"; then
      echo "  (copied to the clipboard; also in $OUT/what-to-test.txt)"
    else
      echo "  (not copied to the clipboard; it is in $OUT/what-to-test.txt)"
    fi
  else
    echo "  What to Test wasn't written: python3 scripts/testflight_notes.py notes --ref $SENT_COMMIT --since <the last sent commit>" >&2
  fi

  # The record of the send: a tag on the commit that was built, pushed, which --status and
  # land.sh's line at every landing count from.
  say "Recording the send"
  tag="testflight-$VERSION-b$BUILD"
  if python3 "$NOTES" sent "$VERSION" "$BUILD" --commit "$SENT_COMMIT" --platforms "${PLATFORMS[@]}" \
      --note "$ANYWAY_NOTE" > "$OUT/tag.txt"; then
    sed -n 1p "$OUT/tag.txt" | sed 's/^/  /'
    if git -C "$ROOT" push -q origin "$tag"; then
      echo "  pushed $tag"
      send_note "$VERSION ($BUILD): tagged and pushed $tag"
    else
      echo "  the tag is made but didn't push: git push origin $tag" >&2
      send_note "$VERSION ($BUILD): tagged $tag, not pushed"
    fi
  else
    echo "  the send isn't recorded: python3 scripts/testflight_notes.py sent $VERSION $BUILD --commit $SENT_COMMIT --platforms ${PLATFORMS[*]}" >&2
    send_note "$VERSION ($BUILD): not tagged"
  fi

  say "Left for a person, in App Store Connect"
  python3 "$NOTES" left "$VERSION" "$BUILD" --platforms "${PLATFORMS[@]}" || true
fi
