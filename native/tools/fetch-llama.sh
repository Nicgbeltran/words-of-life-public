#!/bin/bash
# Puts llama.cpp's prebuilt framework in native/Packages/Llama/llama.xcframework (not in git), checked
# against its SHA-256, for search by meaning in the app (Model/LlamaEmbedder.swift). Run once before
# building; run-mac.sh runs it. Does nothing when the pinned build is already there.
#
# Build b10456 (2026-08-17) is the newest whose xcframework still has the iOS simulator slice.
# A local copy rather than SwiftPM's url download: that download hangs in sandboxed shells.
set -euo pipefail
BUILD=b10456
SHA256=0223bedd0a01232399d943dcb72bc227882bc90df98e29d7a92343531a88cc02
URL="https://github.com/ggml-org/llama.cpp/releases/download/$BUILD/llama-$BUILD-xcframework.zip"
cd "$(dirname "$0")/../Packages/Llama"
[ "$(cat llama.xcframework/.build 2>/dev/null)" = "$BUILD" ] && exit 0
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
echo "Fetching llama.cpp $BUILD (286 MB)…"
curl -fsSL --retry 3 -o "$work/llama.zip" "$URL"
echo "$SHA256  $work/llama.zip" | shasum -a 256 -c - >/dev/null || { echo "llama.cpp download didn't match its SHA-256" >&2; exit 1; }
unzip -q "$work/llama.zip" "build-apple/llama.xcframework/*" -d "$work"
rm -rf llama.xcframework
mv "$work/build-apple/llama.xcframework" llama.xcframework
echo "$BUILD" > llama.xcframework/.build
echo "llama.cpp $BUILD is in Packages/Llama/llama.xcframework"
