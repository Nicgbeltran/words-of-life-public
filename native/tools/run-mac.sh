#!/bin/bash
# Build the Mac app (Release), install it to ~/Applications/Words of Life.app and open it.
# Its data lives in ~/Library/Application Support/Words of Life/Native, apart from the web app's.
set -euo pipefail
# One toolchain everywhere: the gate builds with this Xcode (release-gate.sh), whatever xcode-select says.
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
cd "$(dirname "$0")/.."
bash tools/fetch-llama.sh  # llama.cpp's framework for search by meaning, once (not in git)
bash tools/fetch-phonon.sh  # Phonon's core and model, the voice that reads aloud, once (not in git)
xcodegen generate >/dev/null
xcodebuild -project WordsOfLife.xcodeproj -scheme WordsOfLifeMac -configuration Release \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build -allowProvisioningUpdates \
  COMPILER_INDEX_STORE_ENABLE=NO build | grep -E "error:|BUILD (SUCCEEDED|FAILED)"
mkdir -p "$HOME/Applications"
rm -rf "$HOME/Applications/Words of Life.app"
cp -R "build/Build/Products/Release/Words of Life.app" "$HOME/Applications/"
# Every build registers its copy, and with many under one bundle id macOS 27's Spotlight refuses
# the installed app's writes (194 copies on 2026-10-20): keep only the installed one.
main="$(cd "$(git rev-parse --git-common-dir)/.." 2>/dev/null && pwd)" || main="$(cd .. && pwd)"
python3 -I tools/prune-launch-services.py --keep "$HOME/Applications/Words of Life.app" --gone \
  --root "$(cd .. && pwd)" --root "$main" --root "${WOL_LANDING:-$(dirname "$main")/wol-landing}" \
  --root "$HOME/Library/Developer/Xcode/DerivedData" ||
  echo "warning: couldn't prune old copies from Launch Services; Spotlight may refuse the app" >&2
[ "${1:-}" = "--no-open" ] || open "$HOME/Applications/Words of Life.app"
