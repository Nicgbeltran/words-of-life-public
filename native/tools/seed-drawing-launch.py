#!/usr/bin/env python3
"""Seed a fresh simulator for DrawingLaunchUITests, using only synthetic writing.

Build WordsOfLifeUITests for testing in Release, install WordsOfLife.app on a new
iPad simulator, then run this script with that simulator's UDID. Run the test
with TEST_RUNNER_WOL_LAUNCH_REGRESSION=1 and xcodebuild test-without-building.
Never use a simulator holding a study you want to keep. Real devices are refused
by simctl, and an existing native store is refused here.
"""

import json
from pathlib import Path
import plistlib
import subprocess
import sys

# Whose build this is (native/Identity.xcconfig, docs/identity.md).
sys.path.append(str(Path(__file__).resolve().parents[2]))
from server import identity  # noqa: E402


def seed(udid):
    bundle = identity.BUNDLE_ID
    container = Path(subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", udid, bundle, "data"], text=True
    ).strip())
    folder = container / "Library/Application Support/Words of Life/Native"
    if folder.exists() and any(folder.iterdir()):
        raise SystemExit("Refusing an existing study. Install on a fresh simulator first.")
    folder.mkdir(parents=True, exist_ok=True)
    anchor = dict(resource="NASB95", book="Romans", chapter=8, start=1, end=1,
                  sourceHash="0" * 64, quote="Fixture", startOffset=0, endOffset=7,
                  contextBefore="", contextAfter="")
    # Deliberately no Scripture or real note: restoration must open the drawing even
    # when its chapter has not arrived. There is no save into the study in this test.
    checkpoint = dict(
        editing=dict(anchor=anchor, otherHeads=[], body="Launch regression fixture",
                     original="", tags=[], title="Launch regression fixture", savedTitle=""),
        drawing=dict(v=1, width=1000, height=1400, paper="plain", strokes=[
            dict(tool="pen", color="ink", size=3, points=[[100, 200, 0.5], [200, 250, 0.5]])
        ]),
        savedAt="2026-10-12T17:00:00Z",
    )
    (folder / "DrawingInProgress.json").write_text(json.dumps(checkpoint))
    preferences = container / "Library/Preferences" / (bundle + ".plist")
    preferences.parent.mkdir(parents=True, exist_ok=True)
    prefs = plistlib.loads(preferences.read_bytes()) if preferences.exists() else {}
    prefs.update(drawingTools=json.dumps(dict(mode="lasso", previous="pen", fingerDraws=True)).encode(),
                 drawingBesideShare=1 / 3, drawingTypedWordsOpen=True)
    preferences.write_bytes(plistlib.dumps(prefs))
    print("Synthetic drawing and saved lasso prepared in", folder)


if __name__ == "__main__":
    if len(sys.argv) != 2:
        raise SystemExit("Usage: seed-drawing-launch.py <fresh simulator UDID>")
    seed(sys.argv[1])
