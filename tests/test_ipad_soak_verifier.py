"""Synthetic regression cases for the read-only iPad soak evidence checker."""
import importlib.util
from pathlib import Path
import sqlite3
import unittest

spec = importlib.util.spec_from_file_location(
    "ipad_soak_verifier", Path(__file__).parents[1] / "native/tools/verify-ipad-soak.py")
verifier = importlib.util.module_from_spec(spec)
spec.loader.exec_module(verifier)


class IPadSoakVerifierTests(unittest.TestCase):
    def test_same_vertices_do_not_hide_changed_segment_interiors(self):
        square = [[0, 0, .5], [2, 0, .5], [2, 2, .5], [0, 2, .5], [0, 0, .5]]
        crossed = [[0, 0, .5], [2, 2, .5], [2, 0, .5], [0, 2, .5], [0, 0, .5]]
        self.assertFalse(verifier.same_path(square, crossed))
        line = [[0, 0, .5], [1, 0, .5], [2, 0, .5]]
        resampled = [[0, 0, .5], [.7, 0, .5], [1.3, 0, .5], [2, 0, .5]]
        self.assertTrue(verifier.same_path(line, resampled))
        self.assertFalse(verifier.same_path(line, [[0, 0, .5], [1, 1, .5], [2, 0, .5]]))
        self.assertFalse(verifier.same_path(line, [[0, 0, .5], [1, 0, .8], [2, 0, .5]]))

    def test_missing_cycle_five_cannot_match_cycle_fifty(self):
        db = sqlite3.connect(":memory:")
        self.addCleanup(db.close)
        db.execute("CREATE TABLE ZNOTEREVISION(Z_PK INTEGER, ZNOTEUID TEXT, ZBODY TEXT, ZCREATEDAT REAL)")
        words = "Synthetic soak run-unique cycle 5"
        db.execute("INSERT INTO ZNOTEREVISION VALUES(2,'fifty',?,2)", (words + "0\n\n![Handwritten note](drawing:fixture)",))
        self.assertIsNone(verifier.latest_note(db, words))
        db.execute("INSERT INTO ZNOTEREVISION VALUES(1,'five',?,1)", (words + "\n\n![Handwritten note](drawing:fixture)",))
        self.assertEqual(verifier.latest_note(db, words)[0], "five")
