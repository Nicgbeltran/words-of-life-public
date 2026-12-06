"""Repairing the vault's NASB95 from Lockman's e-book (scripts/nasb95_ebook.py) and taking the
repaired chapters into the study (store.refresh_source). The verse text here is made up."""
import contextlib
import importlib.util
import io
import sqlite3
import sys
import unittest
from pathlib import Path

import test_store as fixture
from server.store import import_source, parse_chapter, refresh_source, save_note, search

spec = importlib.util.spec_from_file_location('nasb95_ebook', Path(__file__).resolve().parents[1] / 'scripts/nasb95_ebook.py')
ebook = importlib.util.module_from_spec(spec)
sys.modules['nasb95_ebook'] = ebook
spec.loader.exec_module(ebook)

# Lines of (size, bold, text) spans, laid out as the calibre PDF lays them out.
SPANS = [
    [(16.6, True, 'RUTH 1 '), (10.8, True, '[Books]')],
    [(14.4, True, 'A Section Title')],
    [(10.8, True, '1'), (14.4, False, ' The L'), (10.8, False, 'ORD'), (14.4, False, ' is my '), (8.6, False, 'a'),
     (14.4, False, 'shepherd, the well-')],
    [(14.4, False, 'pleased one. '), (8.6, False, '2'), (14.4, False, 'He *said, “Go.” ['), (10.8, False, '1'),
     (14.4, False, ' '), (8.6, False, 'a'), (14.4, False, 'Lit '), (14.4, False, 'guards me]')],
    [(8.6, False, '3'), (14.4, False, '['), (8.6, False, 'b'), (14.4, False, 'But this is bracketed.] ['), (10.8, False, '3'),
     (14.4, False, ' '), (8.6, False, 'b'), (14.4, False, 'Early mss do not contain this v]')],
    [(8.6, False, '4a'), (14.4, False, 'A verse whose number came with a letter. ['), (8.6, False, 'a'),
     (14.4, False, 'Or '), (14.4, False, 'something]')],
    [(16.6, True, 'Ruth 2 ')],
    [(10.8, True, '1'), (14.4, False, ' Next chapter.')],
]


class EbookReadingTests(unittest.TestCase):
    def test_spans_become_verses_without_notes_or_footnote_letters(self):
        chapters = ebook.chapters_from_spans(SPANS)
        self.assertEqual(set(chapters), {('Ruth', 1), ('Ruth', 2)})
        self.assertEqual(ebook.verses(chapters[('Ruth', 1)]), {
            1: 'The LORD is my shepherd, the well-pleased one.',  # small capitals; a compound across a line
            2: 'He said, “Go.”',  # historic-present asterisk and the note left out
            3: '[But this is bracketed.]',  # NASB's brackets kept, its note not
            4: 'A verse whose number came with a letter.',
        })
        self.assertEqual(ebook.verses(chapters[('Ruth', 2)]), {1: 'Next chapter.'})

    def test_notes_and_bracketed_scripture_are_told_apart(self):
        self.assertTrue(ebook.is_note('\x0411 \x06a\x07Early mss do not contain this v'))
        self.assertTrue(ebook.is_note('\x06a\x07The verb is plural'))
        self.assertFalse(ebook.is_note('\x06a\x07The grace of our Lord Jesus Christ be with you all. Amen.'))
        self.assertFalse(ebook.is_note('\x06a\x07For the Son of Man has come to save that which was lost.'))
        # A note holding brackets of its own goes as a whole.
        self.assertEqual(ebook.verses('\x0222\x03 x [\x0422 \x06c\x07I.e. O [our] Lord come!] y'), {22: 'x y'})

    def test_footnote_letters_find_their_notes_and_italics_their_words(self):
        spans = [
            [(16.6, True, 'RUTH 3 ')],
            [(10.8, True, '1'), (14.4, False, ' He '), (14.4, False, 'was', True), (14.4, False, ' a '), (8.6, False, 'a'),
             (14.4, False, 'servant;')],
            [(8.6, False, '2'), (14.4, False, 'the '), (8.6, False, 'a'), (14.4, False, 'servant came. ['), (10.8, False, '1'),
             (14.4, False, ' '), (8.6, False, 'a'), (14.4, False, 'Lit '), (14.4, False, 'boy', True), (14.4, False, ']')],
            [(8.6, False, '3'), (14.4, False, 'Then '), (8.6, False, 'b'), (14.4, False, 'Shaddai spoke. ['), (10.8, False, '2'),
             (14.4, False, ' '), (8.6, False, 'b'), (14.4, False, 'Heb '), (14.4, False, 'having;', True), (14.4, False, ' Gr]')],
        ]
        text, mask = ebook.chapters_from_spans(spans, italics=True)[('Ruth', 3)]
        found = ebook.annotated(text, mask)
        self.assertEqual(found[1], {'text': 'He was a servant;', 'italics': [[3, 6]],
                                    'notes': [{'offset': 9, 'letter': 'a', 'text': 'Lit *boy*'}], 'lines': []})
        # A letter used twice in a paragraph shares its note.
        self.assertEqual(found[2]['notes'], [{'offset': 4, 'letter': 'a', 'text': 'Lit *boy*'}])
        # The note names verse 2 (the numbers lag), yet belongs to the letter in verse 3; its punctuation sits outside the italics.
        self.assertEqual(found[3]['notes'], [{'offset': 5, 'letter': 'b', 'text': 'Heb *having*; Gr'}])
        self.assertEqual(ebook.verses(text), {v: a['text'] for v, a in found.items()})

    def test_italic_phrases_broken_across_lines_keep_their_spaces(self):
        # The e-book breaks lines inside a note's italic phrases, and the line-break space the reader
        # adds is roman. Joining the italics again must keep that space (until 2026-10-08 it ran
        # 1,371 notes' words together: "itwas", "inMara’s", "theLORD").
        spans = [
            [(16.6, True, 'RUTH 4 ')],
            [(10.8, True, '1'), (14.4, False, ' The '), (8.6, False, 'a'), (14.4, False, 'word stood '), (8.6, False, 'b'),
             (14.4, False, 'there, and '), (8.6, False, 'c'), (14.4, False, 'it rained. '), (8.6, False, '2'),
             (14.4, False, 'Then '), (8.6, False, 'd'), (14.4, False, 'stones fell. [')],
            # An italic span ending in its own space, then the line's end.
            [(10.8, False, '1'), (14.4, False, ' '), (8.6, False, 'a'), (14.4, False, 'Lit '), (14.4, False, 'it ', True)],
            [(14.4, False, 'was heavy in', True)],  # a lower-case word, then a capital one, after the line's end
            [(14.4, False, 'Mara’s sight', True), (14.4, False, ' '), (8.6, False, 'b'), (14.4, False, 'Or '),
             (14.4, False, 'stood fast before the', True)],
            # Small capitals after the line's end; a transliteration after a roman word at a line's end.
            [(14.4, False, 'L', True), (10.8, False, 'ORD', True), (14.4, False, ' '), (8.6, False, 'c'), (14.4, False, 'Heb')],
            [(14.4, False, 'ruach', True), (14.4, False, '; or '), (14.4, False, 'well-', True)],  # a compound split at a hyphen
            [(14.4, False, 'watered', True), (14.4, False, ' '), (10.8, False, '2'), (14.4, False, ' '), (8.6, False, 'd'),
             (14.4, False, 'Or '), (14.4, False, 'stones,', True)],
            # An italic word followed straight by a roman one, as the e-book once prints it: no space is added.
            [(14.4, False, 'or '), (14.4, False, 'dry of heart', True), (14.4, False, 'spirit]')],
        ]
        text, mask = ebook.chapters_from_spans(spans, italics=True)[('Ruth', 4)]
        found = ebook.annotated(text, mask)
        self.assertEqual(found[1]['text'], 'The word stood there, and it rained.')
        self.assertEqual(found[1]['notes'], [
            {'offset': 4, 'letter': 'a', 'text': 'Lit *it was heavy in Mara’s sight*'},
            {'offset': 15, 'letter': 'b', 'text': 'Or *stood fast before the LORD*'},
            {'offset': 26, 'letter': 'c', 'text': 'Heb *ruach*; or *well-watered*'},
        ])
        self.assertEqual(found[2], {'text': 'Then stones fell.', 'italics': [],
                                    'notes': [{'offset': 5, 'letter': 'd', 'text': 'Or *stones*, or *dry of heart*spirit'}], 'lines': []})

    def test_note_text_joins_italics_without_losing_or_adding_spaces(self):
        def chars(*runs):
            return [(c, italic) for words, italic in runs for c in words]

        self.assertEqual(ebook.note_text(chars(('Lit ', False), ('in', True), (' ', False), ('Mara’s sight', True))),
                         'Lit *in Mara’s sight*')
        self.assertEqual(ebook.note_text(chars(('Or ', False), ('so ', True), ('  ', False), ('it was', True))), 'Or *so it was*')
        self.assertEqual(ebook.note_text(chars(('Or ', False), ('dry', True), ('spirit', False))), 'Or *dry*spirit')
        self.assertEqual(ebook.note_text(chars(('Heb ', False), ('having;', True), (' Gr', False))), 'Heb *having*; Gr')

    def test_headings_titles_stanzas_and_books_are_their_own(self):
        spans = [
            [(16.6, True, 'Psalm 41 ')],
            [(10.8, True, '1'), (14.4, False, ' Last words.')],
            [(14.4, True, 'Book 2')],  # printed before the next psalm's heading
            [(16.6, True, 'Psalm 42 '), (10.8, True, '[Books]')],
            [(14.4, True, 'Thirsting for God', True)],
            [(14.4, True, 'For the choir director. A '), (14.4, True, 'Maskil', True), (14.4, True, ' of the L'), (10.8, True, 'ORD'),
             (14.4, True, ' sons of '), (8.6, True, 'a'), (14.4, True, 'Korah.')],
            [(14.4, False, '['), (8.6, False, 'a'), (14.4, False, 'Or '), (14.4, False, 'the Korahites', True), (14.4, False, ']')],
            [(10.8, True, '1'), (14.4, False, ' As the deer pants.')],
            [(14.4, True, 'Aleph.')],
            [(10.8, True, '2'), (14.4, False, ' My soul thirsts, and')],
            [(14.4, True, 'A New Section', True)],
            [(14.4, False, 'the verse goes on.')],
        ]
        chapters = ebook.chapters_from_spans(spans, italics=True)
        heads = []
        found = ebook.annotated(*chapters[('Psalms', 42)], headings=heads)
        self.assertEqual(ebook.verses(chapters[('Psalms', 41)][0]), {1: 'Last words.'})  # "Book 2" isn't Psalm 41's
        self.assertEqual({v: a['text'] for v, a in found.items()},
                         {1: 'As the deer pants.', 2: 'My soul thirsts, and the verse goes on.'})
        self.assertEqual([(h['kind'], h['before'], h['at'], h['text']) for h in heads], [
            ('book', 1, 0, 'Book 2'),
            ('section', 1, 0, 'Thirsting for God'),
            ('title', 1, 0, 'For the choir director. A Maskil of the LORD sons of Korah.'),
            ('stanza', 2, 0, 'Aleph.'),
            ('section', 2, 21, 'A New Section'),  # begun mid-verse, at "the"
        ])
        title = heads[2]
        self.assertEqual([title['text'][a:b] for a, b in title['italics']], ['Maskil'])
        self.assertEqual(title['notes'], [{'offset': title['text'].index('Korah'), 'letter': 'a', 'text': 'Or *the Korahites*'}])
        self.assertEqual(found[1]['notes'], [])

    def test_poetry_lines_are_read_from_where_lines_begin(self):
        def at(x, *spans):
            line = ebook.Line(spans)
            line.x = x
            return line
        # Made-up words laid out as the e-book lays them out: prose at 72, a poetry line at 100.8 and
        # its wrapped remainder at 115.2; a centred heading elsewhere.
        spans = [
            at(254.3, (16.6, True, 'Psalm 9 '), (10.8, True, '[Books]')),
            at(200.4, (14.4, True, 'A Made-Up Song', True)),
            at(100.8, (10.8, True, '1'), (14.4, False, ' First line of one,')),
            at(100.8, (14.4, False, 'second line of one, which runs')),
            at(115.2, (14.4, False, 'on past the margin.')),
            at(100.8, (8.6, False, '2'), (14.4, False, 'Two in one line. ['), (8.6, False, 'a'), (14.4, False, 'Lit '),
               (14.4, False, 'a note]')),
            at(254.3, (16.6, True, 'Psalm 10 ')),
            at(72.0, (10.8, True, '1'), (14.4, False, ' Prose that wraps')),
            at(72.0, (14.4, False, 'onto the next line.')),
        ]
        chapters = ebook.chapters_from_spans(spans, italics=True)
        nine = ebook.annotated(*chapters[('Psalms', 9)])
        self.assertEqual(nine[1]['text'], 'First line of one, second line of one, which runs on past the margin.')
        self.assertEqual(nine[1]['lines'], [0, len('First line of one, ')])  # the remainder at 115.2 is no line
        self.assertEqual((nine[2]['text'], nine[2]['lines']), ('Two in one line.', [0]))
        # A note whose words begin a new line is still a note (the data-safety review's case).
        noted = ebook.chapters_from_spans([
            at(254.3, (16.6, True, 'Psalm 9 ')),
            at(100.8, (10.8, True, '1'), (14.4, False, ' First line of one [')),
            at(100.8, (8.6, False, 'a'), (14.4, False, 'Lit '), (14.4, False, 'a note]')),
            at(100.8, (14.4, False, 'second line.')),
        ], italics=True)
        self.assertEqual(ebook.annotated(*noted[('Psalms', 9)])[1]['text'], 'First line of one second line.')
        ten = ebook.annotated(*chapters[('Psalms', 10)])
        self.assertEqual(ten[1]['lines'], [])  # prose
        # Spans without a place (older callers) read exactly as before.
        plain = ebook.chapters_from_spans([list(s) for s in spans], italics=True)
        self.assertEqual(ebook.annotated(*plain[('Psalms', 9)])[1]['lines'], [])
        self.assertEqual(ebook.verses(plain[('Psalms', 9)][0]), ebook.verses(chapters[('Psalms', 9)][0]))

    def test_unexpected_text_stops_the_reading(self):
        with self.assertRaises(ValueError):
            ebook.chapters_from_spans([[(16.6, True, 'RUTH 1')], [(12.0, False, 'odd')]])

    def test_kinds_of_fault(self):
        self.assertEqual(ebook.kind('He said, “Go', 'He said, “Go home.”'), 'end lost')
        self.assertEqual(ebook.kind('A B D', 'A B C D'), 'line lost inside')
        self.assertEqual(ebook.kind('Done. The Glory of the LORD', 'Done.'), 'heading or note caught at the end')
        self.assertEqual(ebook.kind('his father- in- law', 'his father-in-law'), 'compound split by a space')
        self.assertEqual(ebook.kind('Text.', '[Text.]'), "NASB's brackets")
        self.assertEqual(ebook.kind(None, 'Text.'), 'missing')


class RepairTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def repaired(self):
        text = self.file.read_text()
        # 1:2 corrected, the missing 1:3 written in, and 1:5 (no line at all) added after 1:4.
        return ebook.rewrite(text, 'Example', 1, {2: 'Another phrase of grace and peace.', 3: 'Found again.', 5: 'Added.'})

    def test_rewrite_changes_only_verse_lines_and_the_count(self):
        before, after = self.file.read_text(), self.repaired()
        self.assertIn('Example 1:2 — Another phrase of grace and peace. ^v2', after)
        self.assertIn('Example 1:3 — Found again. ^v3', after)
        self.assertNotIn('[!missing]', after)
        self.assertIn('Example 1:4 — Grace and gracious words. ^v4\n\nExample 1:5 — Added. ^v5', after)
        self.assertIn('verses: 5', after)
        kept = [line for line in before.split('\n') if not line.startswith(('Example 1:2', '> [!missing]', 'verses:'))]
        self.assertTrue(all(line in after.split('\n') for line in kept))
        self.file.write_text(after)
        parsed = parse_chapter(self.file)
        self.assertEqual([(v, m) for v, _, m in parsed['verses']], [(1, 0), (2, 0), (3, 0), (4, 0), (5, 0)])

    def test_refresh_takes_in_a_repaired_chapter(self):
        self.file.write_text(self.repaired())
        with self.assertRaisesRegex(ValueError, 'Source changed'):
            import_source(self.db, self.source)  # importing still refuses a changed chapter
        result = refresh_source(self.db, self.source)
        self.assertEqual(result, {'refreshed': [('Example', 1, [2, 3, 5])], 'kept': []})
        rows = self.db.execute("SELECT verse,text,missing FROM verses WHERE book='Example' ORDER BY verse").fetchall()
        self.assertEqual([tuple(r) for r in rows][1:], [(2, 'Another phrase of grace and peace.', 0), (3, 'Found again.', 0),
                                                        (4, 'Grace and gracious words.', 0), (5, 'Added.', 0)])
        self.assertEqual(search(self.db, 'peace')['total'], 1)  # the search index follows
        self.assertEqual(search(self.db, 'found')['total'], 1)
        self.assertEqual(refresh_source(self.db, self.source), {'refreshed': [], 'kept': []})  # nothing left to do
        self.assertEqual(import_source(self.db, self.source), 0)

    def test_translators_notes_are_served_for_the_text_they_were_read_against(self):
        from server import nasbnotes
        home = self.root / 'data'
        self.assertEqual(nasbnotes.chapter_notes(self.db, home, {'book': 'Example', 'chapter': 1}), {'installed': False, 'verses': []})
        text = '\x021\x03 First \x06a\x07phrase, with “punctuation” and <script>literal</script>. [\x041 \x06a\x07Lit words]'
        italic = [(text.index('phrase'), text.index('phrase') + 6), (text.index('words'), text.index('words') + 5)]
        mask = ''.join('1' if any(a <= i < b for a, b in italic) else '0' for i in range(len(text)))
        counts = ebook.build_notes({('Example', 1): (text, mask)}, self.source, nasbnotes.database(home))
        self.assertEqual((counts['verses'], counts['notes'], counts['italics']), (1, 1, 1))
        found = nasbnotes.chapter_notes(self.db, home, {'book': 'Example', 'chapter': 1})
        self.assertEqual(found['verses'], [{'verse': 1, 'italics': [[6, 12]],
                                            'notes': [{'offset': 6, 'letter': 'a', 'text': 'Lit *words*'}]}])
        self.assertTrue(found['current'])
        self.assertEqual(found['headings'], [])
        # The chapter repaired since: its offsets may no longer hold, so nothing is served.
        self.file.write_text(self.repaired())
        refresh_source(self.db, self.source)
        stale = nasbnotes.chapter_notes(self.db, home, {'book': 'Example', 'chapter': 1})
        self.assertEqual((stale['current'], stale['verses']), (False, []))

    def test_notes_can_be_built_into_a_scratch_file(self):
        text = '\x021\x03 First \x06a\x07phrase, with “punctuation” and <script>literal</script>. [\x041 \x06a\x07Lit words]'
        home, out = self.root / 'data', self.root / 'scratch' / 'nasb95-notes.sqlite3'
        original = ebook.read_ebook
        ebook.read_ebook = lambda pdf, italics=False: {('Example', 1): (text, '0' * len(text))}
        try:
            with contextlib.redirect_stdout(io.StringIO()) as printed:
                ebook.main(['notes', 'e-book.pdf', '--vault', str(self.source), '--home', str(home), '--out', str(out)])
        finally:
            ebook.read_ebook = original
        self.assertIn(str(out), printed.getvalue())
        self.assertFalse((home / 'nasb95-notes.sqlite3').exists())  # the app's own file is left alone
        db = sqlite3.connect(out)
        try:
            self.assertEqual(db.execute('SELECT verse, letter, text FROM notes').fetchall(), [(1, 'a', 'Lit words')])
            self.assertEqual(db.execute('SELECT COUNT(*) FROM lines').fetchone()[0], 0)  # prose: no lines
        finally:
            db.close()

    def test_a_chapter_with_notes_on_it_is_kept(self):
        save_note(self.db, {**self.anchor, 'body': 'A note on these words'})
        self.file.write_text(self.repaired())
        result = refresh_source(self.db, self.source)
        self.assertEqual(result, {'refreshed': [], 'kept': [('Example', 1, [2, 3, 5])]})
        self.assertEqual(self.db.execute("SELECT text FROM verses WHERE book='Example' AND verse=2").fetchone()[0],
                         'Another phrase of grace.')


if __name__ == '__main__':
    unittest.main()
