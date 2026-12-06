#!/bin/bash
# Puts Phonon's compiled core in native/Packages/Phonon/PhononCore.xcframework and the Core ML model
# of Phonon 31m (the voice that reads aloud, voice Easton; lane read-aloud) in
# native/Packages/Phonon/PhononModels, both from xn-ptts's v0.8.0 release, checked against their
# SHA-256 and kept out of git. Run once before building; the release gate, run-mac.sh and
# testflight.sh run it. Does nothing when the pinned release is already there.
#
# A local copy rather than SwiftPM's url download: that download hangs in sandboxed shells.
set -euo pipefail
VERSION=v0.8.0
CORE_SHA256=6b3a4f53cc932a70000c69734e3cf8bdf141a6e5b88535a72d3054c1e8c14639   # the release's SHA256SUMS
MODEL_SHA256=843f9b39bed2068861777b121f12b9a233c2595d0175317ed2f12c55ea78217f  # taken 2026-11-29
BASE="https://github.com/gradium-ai/xn-ptts/releases/download/$VERSION"
cd "$(dirname "$0")/../Packages/Phonon"
if [ "$(cat PhononCore.xcframework/.build 2>/dev/null)" = "$VERSION" ] && [ "$(cat PhononModels/.build 2>/dev/null)" = "$VERSION" ]; then exit 0; fi
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "Fetching Phonon $VERSION (53 MB core, 94 MB model)…"
curl -fsSL --retry 3 -o "$work/core.zip" "$BASE/PhononCore.xcframework.zip"
curl -fsSL --retry 3 -o "$work/model.zip" "$BASE/phonon-31m-en-coreml.zip"
echo "$CORE_SHA256  $work/core.zip" | shasum -a 256 -c - >/dev/null || { echo "Phonon's core didn't match its SHA-256" >&2; exit 1; }
echo "$MODEL_SHA256  $work/model.zip" | shasum -a 256 -c - >/dev/null || { echo "Phonon's model didn't match its SHA-256" >&2; exit 1; }
unzip -q "$work/core.zip" -d "$work/core"
unzip -q "$work/model.zip" -d "$work/model"
rm -rf PhononCore.xcframework PhononModels
mv "$work/core/PhononCore.xcframework" PhononCore.xcframework
mv "$work/model/phonon-31m-en" PhononModels
echo "$VERSION" > PhononCore.xcframework/.build
echo "$VERSION" > PhononModels/.build
echo "Phonon $VERSION is in Packages/Phonon (PhononCore.xcframework, PhononModels)"
