"""`wol writing --squashed`: margin writing that 0.77.0 to 0.80.0 kept at the lane's left edge.

Writing in the margin lane's empty space was moved left by the lane's x twice and clamped, so each
stroke was kept as a vertical tick at x 0 (the R2 review's finding 1, 2026-10-16). Its place was never
saved; the check only finds such sections, read only. Synthetic strokes only.
"""
import json
import tempfile
import unittest
from pathlib import Path

from server import cli, page_writing


def drawing(*strokes):
    return json.dumps({'v': 1, 'width': 1000, 'height': 400, 'paper': 'plain',
                       'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 2, 'points': s} for s in strokes]})


TICK = [[0, 12, 0.5], [0, 15, 0.5]]
DOT = [[0, 30, 0.5]]
WORDS = [[20, 12, 0.5], [170, 15, 0.5]]
EDGE = [[0, 40, 0.5], [60, 44, 0.5]]  # starts at the edge, but has width: written there


def row(ident, place, start, strokes, removed=None):
    return dict(id=ident, place=place, book='Example', chapter=1, start=start, end=start, title='', folded=False,
                height=3.04, keep=place == 'room', text=None, drawing=drawing(*strokes) if strokes else None,
                note_id=None, order=0, created_at='2026-10-16T10:00:00Z', updated_at='2026-10-16T10:00:00Z',
                removed_at=removed)


class SquashedMarginWritingTests(unittest.TestCase):
    def setUp(self):
        self.home = Path(tempfile.mkdtemp())
        rows = [
            row('aaaa1111', 'margin', 2, [WORDS, TICK, DOT]),   # two of three squashed
            row('bbbb2222', 'margin', 3, [WORDS, EDGE]),        # none
            row('cccc3333', 'room', 4, [TICK]),                 # room wasn't affected
            row('dddd4444', 'margin', 5, [TICK], removed='2026-10-16T11:00:00Z'),
            row('eeee5555', 'margin', 6, []),                   # typed or empty
        ]
        earlier = [dict(id=f'e{i}', writing_id='aaaa1111', drawing_id=f'd{i}', drawing=drawing(WORDS), kept_at='2026-10-17T08:00:00Z',
                        device='iPad') for i in range(2)]
        (self.home / page_writing.FILE).write_text(json.dumps({'version': 1, 'writing': rows, 'earlier': earlier}))

    def test_counts_strokes_with_every_point_at_the_left_edge(self):
        found = {w['id']: w['squashed'] for w in page_writing.writing(self.home)}
        self.assertEqual(found, {'aaaa1111': 2, 'bbbb2222': 0, 'cccc3333': 0, 'eeee5555': 0})
        only = page_writing.writing(self.home, squashed_only=True)
        self.assertEqual([w['id'] for w in only], ['aaaa1111'])
        self.assertEqual([w['id'] for w in page_writing.writing(self.home, removed=True, squashed_only=True)], ['dddd4444'])

    def test_earlier_versions_are_counted(self):
        # Earlier versions (Bring Back Earlier Writing, archives since 2026-10-17), by the piece they keep.
        found = {w['id']: w['earlier_versions'] for w in page_writing.writing(self.home)}
        self.assertEqual(found['aaaa1111'], 2)
        self.assertEqual(found['bbbb2222'], 0)
        text = cli.show_writing(dict(writing=page_writing.writing(self.home, squashed_only=True), squashed_only=True))
        self.assertIn('· 2 earlier versions kept', text)

    def test_reading_changes_nothing(self):
        path = self.home / page_writing.FILE
        before = path.read_bytes()
        page_writing.writing(self.home, squashed_only=True)
        self.assertEqual(path.read_bytes(), before)

    def test_the_listing_says_how_many(self):
        text = cli.show_writing(dict(writing=page_writing.writing(self.home, squashed_only=True), squashed_only=True))
        self.assertIn('✎ Example 1:2 margin · 3 strokes · 2 of them squashed to the left edge', text)
        self.assertEqual(cli.show_writing(dict(writing=[], squashed_only=True)), "No margin writing squashed to the lane's left edge.")
        clean = [w for w in page_writing.writing(self.home) if w['id'] == 'bbbb2222']
        self.assertNotIn('squashed', cli.show_writing(dict(writing=clean)))


if __name__ == '__main__':
    unittest.main()


class SideOfMarginWritingTests(unittest.TestCase):
    """Lane side-margins: a section in the left margin carries "side": "left" in the archive; every other
    row (all of them before) carries none and reads as the right margin."""

    def test_a_left_section_reads_as_left_and_others_as_right(self):
        home = Path(tempfile.mkdtemp())
        left = dict(row('ffff6666', 'margin', 2, [WORDS]), side='left')
        rows = [left, row('aaaa1111', 'margin', 2, [WORDS]), row('cccc3333', 'room', 4, [WORDS])]
        (home / page_writing.FILE).write_text(json.dumps({'version': 1, 'writing': rows}))
        found = {w['id']: w['side'] for w in page_writing.writing(home)}
        self.assertEqual(found, {'ffff6666': 'left', 'aaaa1111': 'right', 'cccc3333': 'right'})
