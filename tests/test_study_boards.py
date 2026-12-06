import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

from server import cli


class StudyBoardsCLITests(unittest.TestCase):
    def test_cmd_boards_lists_and_renders_markdown(self):
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            cards = [
                {"id": "c1", "kind": "passage", "title": "Genesis 15:6", "body": "He believed in the LORD"},
                {"id": "c2", "kind": "passage", "title": "Romans 4:3", "body": "Abraham believed God"},
                {"id": "c3", "kind": "text", "title": "Removed card", "body": "Hidden", "deletedAt": 1700000000},
            ]
            arrows = [
                {"id": "a1", "fromCardID": "c1", "toCardID": "c2", "label": "Quoted by Paul"},
                {"id": "a2", "fromCardID": "c1", "toCardID": "c3", "label": "Stale link", "deletedAt": 1700000000},
            ]
            rows = [
                {
                    "id": "board-1111-2222",
                    "title": "Justification Thread",
                    "summary": "OT promise to NT fulfillment",
                    "cards_json": json.dumps(cards),
                    "arrows_json": json.dumps(arrows),
                    "created_at": "2026-11-27T00:00:00Z",
                    "updated_at": "2026-11-27T00:00:00Z",
                    "deleted_at": None,
                },
                {
                    "id": "board-deleted",
                    "title": "Old Draft",
                    "summary": "",
                    "cards_json": "[]",
                    "arrows_json": "[]",
                    "deleted_at": "2026-11-27T00:01:00Z",
                },
            ]
            (home / "study_boards.json").write_text(json.dumps(rows))

            listed = cli.cmd_boards(None, SimpleNamespace(board=None, include_removed=False), home)
            self.assertEqual(len(listed["boards"]), 1)
            self.assertEqual(listed["boards"][0]["title"], "Justification Thread")
            self.assertEqual(listed["boards"][0]["cards"], 2)
            self.assertEqual(listed["boards"][0]["arrows"], 1)
            self.assertEqual(len(listed["removed"]), 1)

            detail = cli.cmd_boards(None, SimpleNamespace(board="Justification", include_removed=False), home)
            self.assertIn("# Justification Thread", detail["markdown"])
            self.assertIn("Genesis 15:6 -> Romans 4:3 — Quoted by Paul", detail["markdown"])
            self.assertNotIn("Removed card", detail["markdown"])

            detail_all = cli.cmd_boards(None, SimpleNamespace(board="Justification", include_removed=True), home)
            self.assertIn("Removed card", detail_all["markdown"])


    def test_cmd_boards_shows_a_books_zones_and_book_notes(self):
        # Lane study-board-zones: the book, the zones (name, chapters, place, pages, strokes still showing)
        # and the open area, from the archive's study_boards and board_writing.
        with tempfile.TemporaryDirectory() as tmp:
            home = Path(tmp)
            zones = [{"id": "z1", "x": 100, "y": 200, "width": 1200, "height": 900, "z": 0},
                     {"id": "z2", "x": 1400, "y": 200, "width": 800, "height": 600, "z": 1}]
            cards = [{"id": "c1", "kind": "passage", "title": "Isaiah 7:14", "body": ""}]
            arrows = [{"id": "a1", "fromCardID": "c1", "toCardID": "z1", "label": "fulfilled"},
                      {"id": "a2", "fromCardID": "c1", "toCardID": "z2", "label": "to a removed zone"}]
            (home / "study_boards.json").write_text(json.dumps([{
                "id": "b1", "title": "The King Has Come", "book": "Matthew", "summary": "", "cards_json": json.dumps(cards),
                "arrows_json": json.dumps(arrows), "zones_json": json.dumps(zones), "deleted_at": None}]))
            stroke = lambda i: {"id": i, "kind": "stroke", "body": "{}"}
            (home / "board_writing.json").write_text(json.dumps({
                "leaves": [{"id": "z1", "kind": "zone", "board_id": "b1", "title": "Sermon on the Mount", "chapters": [5, 6, 7], "removed_at": None},
                           {"id": "z2", "kind": "zone", "board_id": "b1", "title": "Old zone", "chapters": [9], "removed_at": "2026-11-30T00:00:00Z"},
                           {"id": "open-b1", "kind": "board", "board_id": "b1", "title": "", "chapters": [], "removed_at": None}],
                "pieces": [{"id": "p1", "place_id": "z1", "page_id": "pg1", "elements": [stroke("s1"), stroke("s2"), stroke("s3")]},
                           {"id": "p2", "place_id": "open-b1", "page_id": "pg2", "elements": [stroke("s4")]}],
                "piece_changes": [{"id": "r1", "place_id": "z1", "action": "remove", "element_ids": ["s3"]}]}))
            listed = cli.cmd_boards(None, SimpleNamespace(board=None, include_removed=False), home)
            self.assertEqual(listed["boards"][0]["book"], "Matthew")
            self.assertEqual(listed["boards"][0]["zones"], 1)
            self.assertEqual(listed["boards"][0]["arrows"], 1, "an arrow to a removed zone isn't live")
            detail = cli.cmd_boards(None, SimpleNamespace(board="The King", include_removed=False), home)
            md = detail["markdown"]
            self.assertIn("*Matthew*", md)
            self.assertIn("- **Sermon on the Mount** (Matthew 5–7): 2 strokes on 1 pages, 1200 by 900 at 100, 200", md)
            self.assertIn("## Matthew · Book notes", md)
            self.assertIn("Isaiah 7:14 -> Sermon on the Mount — fulfilled", md)
            self.assertNotIn("Old zone", md)
            self.assertIn("Old zone", cli.cmd_boards(None, SimpleNamespace(board="The King", include_removed=True), home)["markdown"])
            self.assertEqual(cli.chapters_label([13, 15, 18]), "13, 15, 18")


if __name__ == "__main__":
    unittest.main()
