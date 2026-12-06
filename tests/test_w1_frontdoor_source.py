"""Source guards for lane w1-frontdoor's review fixes (docs/lanes/w1-frontdoor.md › Review).

Layout and presentation rules a logic test can't reach: the views aren't in the tests target.
"""

import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
VIEWS = ROOT / "native" / "WordsOfLife" / "Views"


def member(text, start):
    """The body of the member that starts at `start` (a line of source), braces balanced."""
    i = text.index(start)
    j = text.index("{", i)
    depth = 0
    for k in range(j, len(text)):
        if text[k] == "{":
            depth += 1
        elif text[k] == "}":
            depth -= 1
            if depth == 0:
                return text[i : k + 1]
    raise AssertionError(f"unbalanced: {start}")


class FrontDoorPanelHeightTests(unittest.TestCase):
    """Every arrangement of the six roles takes its own ideal height: the reader's tips sit in a
    column of fixed height, and a card's maxHeight stretched rows to fill it (the grid on the iPad,
    2026-11-28; the list, chosen in a slim tile, had the same hole)."""

    def test_grid_and_list_take_their_ideal_height(self):
        text = (VIEWS / "FrontDoorViews.swift").read_text()
        for start in ("private func grid(columns: Int)", "private var list: some View"):
            body = member(text, start)
            self.assertIn(".fixedSize(horizontal: false, vertical: true)", body, start)


class EndCardPrayerSheetTests(unittest.TestCase):
    """The iPhone end card leaves the view tree as the page scrolls: its Respond in prayer… sheet is
    presented by the reader, never by the card (a sheet on the card went with it)."""

    def test_the_reader_presents_the_prayer_sheet(self):
        card = (VIEWS / "ChapterEndCard.swift").read_text()
        self.assertNotIn(".sheet(", card)
        self.assertIn("@Binding var praying", card)
        reader = (VIEWS / "ReaderView.swift").read_text()
        self.assertIn("ChapterEndCard(card: card, praying: $endCardPrayer)", reader)
        self.assertIn(".sheet(item: $endCardPrayer)", reader)


class EmptySermonShelfTests(unittest.TestCase):
    """An empty Sermons I heard shows its sentence only: the head's New sermon is beside it (one
    button for one action on one screen, as Prayer)."""

    def test_the_empty_shelf_has_no_second_button(self):
        text = (VIEWS / "SermonPage.swift").read_text()
        self.assertIsNotNone(re.search(r"EmptyPageHint\(\.sermons\)\s*}", text))
        self.assertNotIn("EmptyPageHint(.sermons) {", text)


if __name__ == "__main__":
    unittest.main()
