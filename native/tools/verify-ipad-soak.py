#!/usr/bin/env python3
"""Read-only durability checks for IPadReliabilityUITests' private simulator soak."""

import argparse
import json
import math
from pathlib import Path
import re
import sqlite3
import subprocess
import sys
from urllib.parse import quote

# Whose build this is (native/Identity.xcconfig, docs/identity.md).
sys.path.append(str(Path(__file__).resolve().parents[2]))
from server import identity  # noqa: E402


def equivalent(left, right, contour_tolerance=0.05):
    if isinstance(left, dict) and isinstance(right, dict):
        return left.keys() == right.keys() and all(
            same_path(left[k], right[k], contour_tolerance) if k == "points" and all(len(p) == 3 for p in left[k] + right[k])
            else equivalent(left[k], right[k], contour_tolerance) for k in left)
    if isinstance(left, list) and isinstance(right, list):
        return len(left) == len(right) and all(equivalent(a, b, contour_tolerance) for a, b in zip(left, right))
    if type(left) in (int, float) and type(right) in (int, float):
        return math.isclose(left, right, rel_tol=0, abs_tol=0.0001)
    return left == right


def same_path(left, right, tolerance=0.05):
    if len(left) < 2 or len(right) < 2:
        return left == right

    def directed(source, target):
        samples = []
        for a, b in zip(source, source[1:]):
            count = max(1, math.ceil(math.hypot(b[0] - a[0], b[1] - a[1]) / 0.025))
            samples.extend([[x + i / count * (y - x) for x, y in zip(a, b)] for i in range(count)])
        samples.append(source[-1])
        for point in samples:
            nearest, pressure = math.inf, 0
            for a, b in zip(target, target[1:]):
                dx, dy = b[0] - a[0], b[1] - a[1]
                squared = dx * dx + dy * dy
                t = max(0, min(1, ((point[0] - a[0]) * dx + (point[1] - a[1]) * dy) / squared)) if squared else 0
                distance = math.hypot(point[0] - a[0] - t * dx, point[1] - a[1] - t * dy)
                if distance < nearest:
                    nearest, pressure = distance, a[2] + t * (b[2] - a[2])
            if nearest > tolerance or abs(point[2] - pressure) > 0.0001:
                return False
        return True

    return directed(left, right) and directed(right, left)


def open_readonly(path):
    assert path.is_file() and path.stat().st_size > 0, "Missing or empty fixture store"
    return sqlite3.connect("file:" + quote(str(path.resolve())) + "?mode=ro", uri=True)


def latest_note(db, words):
    return db.execute(
        "SELECT ZNOTEUID,ZBODY FROM ZNOTEREVISION WHERE ZBODY=? OR substr(ZBODY,1,length(?)+1)=?||char(10) "
        "ORDER BY ZCREATEDAT DESC,Z_PK DESC LIMIT 1", (words, words, words)).fetchone()


def verify(simulator, report_file, baseline):
    assert "/.local/" in str(report_file.resolve()), "Use a private .local report"
    report = json.loads(report_file.read_text())
    assert report["completed"], "The UI run did not complete"
    assert report["elapsedSeconds"] >= report["requestedSeconds"]
    if report["requestedSeconds"] >= 300:
        assert report["cycles"] >= 24 and report["backgroundReturns"] > 0
        assert report["coldRelaunches"] > 0 and report["commentaryOffLaunches"] > 0
    assert len(report["inkEvidence"]) == report["recoveredDrawings"] > 0
    container = Path(subprocess.check_output(
        ["xcrun", "simctl", "get_app_container", simulator, identity.BUNDLE_ID, "data"],
        text=True).strip()).resolve()
    assert "/CoreSimulator/Devices/" in str(container) and simulator in str(container), "Simulator fixtures only"
    folder = container / "Library/Application Support/Words of Life/Native"
    with open_readonly(folder / "Study.store") as db, open_readonly(baseline) as original:
        assert db.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
        counts = {}
        for table in ["ZNOTE", "ZNOTEREVISION", "ZDRAWING"]:
            before = {r[0] for r in original.execute("SELECT ZUID FROM " + table)}
            after = {r[0] for r in db.execute("SELECT ZUID FROM " + table)}
            assert before <= after, "Original fixture records disappeared: " + table
            counts[table] = len(after)
        for evidence in report["inkEvidence"]:
            words = evidence["words"]
            assert report["runID"] in words and words.startswith("Synthetic soak "), "Only this run's synthetic notes"
            row = latest_note(db, words)
            assert row, "Synthetic note was not durably saved"
            assert db.execute("SELECT 1 FROM ZNOTE WHERE ZUID=? AND ZDELETEDAT IS NULL", (row[0],)).fetchone()
            references = re.findall(r"(?:\[✎ drawing |\(drawing:)([0-9a-fA-F-]{36})", row[1])
            assert len(references) == 1, "Saved note must retain its drawing link"
            stored = db.execute("SELECT ZDATA FROM ZDRAWING WHERE ZUID=?", (references[0],)).fetchone()
            assert stored and stored[0], "Linked drawing was not saved"
            blob = stored[0]
            if blob[0] == 1:
                payload = blob[1:]
            elif blob[0] == 2:
                name = blob[1:].split(b"\0", 1)[0].decode()
                assert "/" not in name and name not in (".", "..")
                payload = (folder / ".Study_SUPPORT/_EXTERNAL_DATA" / name).read_bytes()
            else:
                raise AssertionError("Unexpected drawing storage encoding")
            saved = json.loads(payload)
            expected = evidence["drawing"]
            # Stored drawings follow the shared format's 0.1-point coordinate rounding.
            # Resampling (0.05) plus rounding (sqrt(2)*0.05) gives a 0.125-point bound.
            assert equivalent(saved, expected, 0.125), "Saved ink differs from the confirmed recovery copy"
    return {"integrity": "ok", "originalRecordsPreserved": True,
            "verifiedSavedDrawings": len(report["inkEvidence"]), "counts": counts}


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("simulator")
    parser.add_argument("report", type=Path)
    parser.add_argument("baseline", type=Path)
    args = parser.parse_args()
    print(json.dumps(verify(args.simulator, args.report, args.baseline), indent=2))
