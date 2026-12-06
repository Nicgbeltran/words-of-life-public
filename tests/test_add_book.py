"""Adding a book in one command (scripts/add_book.py, server/localbooks.py, server/books.add_one; the author,
2026-11-21: "make it 100x faster to upload new books"): the title page, how a PDF's layout is found, the
local list's entries, and one book added to a built database without building the rest. Made-up text only."""
import io
import json
import sqlite3
import sys
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / 'tests'))
from server import books, localbooks  # noqa: E402
import sword_fixtures  # noqa: E402
from test_books import COUNTS, NODES  # noqa: E402

PROSE = 'A made-up line of running prose that is long enough to read as the body of a book, '
BOOK = '\n'.join([
    'PRAISE FOR A MADE-UP BOOK', '', 'A made-up endorsement that runs on long enough to look like prose to a reader here.', '',
    'Copyright © 2015 by A. Writer', 'All rights reserved.', '', 'CONTENTS', 'Title Page', 'Copyright',
    'Introduction: A Made-Up Opening', 'ONE', 'The First Chapter', 'TWO', 'The Second Chapter', 'Notes', '',
    '\fINTRODUCTION: A MADE-UP', 'OPENING', PROSE + 'one.', PROSE + 'two.', PROSE + 'three and a mark.1', '',
    '\fONE', '', 'THE FIRST CHAPTER', PROSE + 'four.', PROSE + 'five.', PROSE + 'six and another mark.1', '',
    '\fTWO', '', 'THE SECOND CHAPTER', PROSE + 'seven.', PROSE + 'eight.', PROSE + 'nine.', '',
    '\fNOTES', '', 'INTRODUCTION: A MADE-UP OPENING', '1. The opening note.', '', 'CHAPTER 1: THE FIRST CHAPTER',
    '1. The first chapter\'s note.', '', 'ABOUT THE AUTHOR', 'A made-up blurb.'])


class TitlePageTests(unittest.TestCase):
    def test_the_title_page_gives_the_year_and_the_rights_line(self):
        facts = localbooks.facts(BOOK, {'Title': 'A Made-Up Book', 'Author': 'A. Writer'})
        self.assertEqual((facts['year'], facts['rights']), ('2015', '© 2015 by A. Writer'))
        quoted = localbooks.facts('Scripture from a Made-Up Bible. © Copyright The\nMade-Up Foundation 1960.\nAnother Bible, copyright © 2001 by Made-Up Bibles.\nCopyright © 1991, 2012 by A. Writer\n', {})
        self.assertEqual(quoted['rights'], '© 1991, 2012 by A. Writer')
        self.assertEqual(localbooks.slug('A. Writer', 'The Made-Up Book: A Subtitle'), 'writer-made-up-book')


class LayoutTests(unittest.TestCase):
    def test_the_layout_is_found_past_the_praise_and_the_contents(self):
        with mock.patch('subprocess.run', return_value=mock.Mock(stdout=BOOK)):
            spec, nodes, report = localbooks.detect(Path('made-up.pdf'), log=lambda *a: None)
        self.assertEqual([t for _, t, _ in nodes],
                         ['Introduction: A Made-Up Opening', 'Chapter 1. The First Chapter', 'Chapter 2. The Second Chapter'])
        self.assertIn('<note>The opening note.</note>', nodes[0][2])
        self.assertIn("<note>The first chapter's note.</note>", nodes[1][2])
        self.assertNotIn('endorsement', ''.join(m for _, _, m in nodes))
        self.assertNotIn('blurb', ''.join(m for _, _, m in nodes))
        self.assertEqual((report['notes'], report['notes_expected']), (2, 2))
        self.assertEqual(spec['caps'], 'title')  # kept as JSON in local-books.json

    def test_the_local_list_reads_as_personal_books(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / 'Personal').mkdir()
            (root / 'Personal' / 'writer-book.pdf').write_bytes(b'%PDF')
            localbooks.save([{'id': 'writer-book', 'file': 'writer-book.pdf', 'title': 'A Book', 'author': 'A. Writer',
                              'written': '2015', 'licence': 'his own copy', 'spec': {'start': 'X', 'caps': 'title'}},
                             {'id': 'gone', 'file': 'gone.pdf', 'title': 'Gone', 'author': 'B', 'written': '', 'licence': 'x'}], root)
            entries = localbooks.entries(root)
            self.assertEqual([e[0] for e in entries], ['writer-book'])  # a file not there is left out
            self.assertEqual(entries[0][7]['caps']('A MADE-UP TITLE'), 'A Made-up Title')
            self.assertNotIn('refused', json.loads((root / 'local-books.json').read_text()))


class StampTests(unittest.TestCase):
    """Lines a PDF carries that aren't the book's are left out by every reader (the author, 2026-11-28: "remove
    all necessary watermarks like the pdfdrive one"). Made-up lines only."""

    def test_a_sharing_sites_stamp_and_a_printers_slug_are_left_out(self):
        from server.htmlbooks import unstamped
        text = '\n'.join([
            'The last line of a made-up chapter.', 'PDFDrive.com', '', '\f2', '', 'THE SECOND CHAPTER',
            'A made-up page ends here.', '\fMadeUpBook.12345.i04.qxd', '', '8/13/04', '', '3:02 PM', '', 'Page 8', '',
            'The next page starts here.', 'MadeUpBook.12345.i01.indd 2', '', '8/4/08 2:48:23 PM', '',
            'On 8/13/04 a made-up date stays in a sentence.', 'www.pdfdrive.com/'])
        out = unstamped(text)
        self.assertNotIn('pdfdrive', out.lower())
        self.assertNotIn('.qxd', out)
        self.assertNotIn('.indd', out)
        self.assertNotIn('3:02 PM', out)
        self.assertNotIn('Page 8', out)
        self.assertIn('On 8/13/04 a made-up date stays in a sentence.', out)
        # the page break on the slug's line moves to the page's first line of text
        self.assertIn('\fThe next page starts here.', out)
        self.assertIn('\f2', out)

    def test_a_typeset_run_that_is_a_stamp_or_a_slug_is_left_out(self):
        from server.htmlbooks import stamped_run
        for run in ('PDFDrive.com', ' PDFDrive.com ', 'MadeUpBook.05874.i01.indd 12', '8/4/08 2:48:31 PM'):
            self.assertTrue(stamped_run(run), run)
        for run in ('A made-up line of the text.', '8/4/08', 'Ocean of grace'):
            self.assertFalse(stamped_run(run), run)


class AddOneTests(unittest.TestCase):
    def test_one_book_is_added_without_building_the_rest(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            folder, home, modules = root / 'open', root / 'home', root / 'modules'
            sword_fixtures.genbook(modules / 'modules/genbook/rawgenbook/madeup/madeup', NODES)
            (folder / 'SWORD' / 'Books').mkdir(parents=True)
            with zipfile.ZipFile(folder / 'SWORD' / 'Books' / 'MadeUp.zip', 'w') as z:
                for f in modules.rglob('*'):
                    if f.is_file():
                        z.write(f, f.relative_to(modules))
            first = ('made-up', 'Books/MadeUp', 'A Made-up Treatise', 'An Author', '1650', 'Theology', 'Public domain')
            with mock.patch.object(books, 'BOOKS', [first]), mock.patch.object(books, 'counts_for', return_value=COUNTS), \
                    redirect_stdout(io.StringIO()):
                books.build(home, folder)
            (folder / 'Personal').mkdir()
            (folder / 'Personal' / 'writer-book.pdf').write_bytes(b'%PDF')
            with mock.patch('subprocess.run', return_value=mock.Mock(stdout=BOOK)):
                spec, _, _ = localbooks.detect(Path('made-up.pdf'), log=lambda *a: None)
            second = ('writer-book', 'Personal/writer-book.pdf', 'A Book', 'A. Writer', '2015', 'Theology', 'his own copy')
            with mock.patch.object(books, 'BOOKS', [first, second]), mock.patch.object(books, 'counts_for', return_value=COUNTS), \
                    mock.patch.dict(books.PDF_BOOKS, {'writer-book': localbooks.spec_of(spec)}), \
                    mock.patch('subprocess.run', return_value=mock.Mock(stdout=BOOK)), \
                    mock.patch.object(books, 'build', side_effect=AssertionError('built everything')), redirect_stdout(io.StringIO()):
                self.assertTrue(books.stale(home, folder))
                added = books.add_one(home, folder, 'writer-book')
                self.assertFalse(books.stale(home, folder))
            self.assertEqual(added['sections'], 3)
            db = sqlite3.connect(books.database(home))
            self.assertEqual([r[0] for r in db.execute('SELECT id FROM books ORDER BY ord')], ['made-up', 'writer-book'])
            self.assertEqual(db.execute("SELECT COUNT(*) FROM sections_fts WHERE sections_fts MATCH 'seven'").fetchone()[0], 1)
            self.assertEqual(json.loads(db.execute("SELECT value FROM meta WHERE key='counts'").fetchone()[0])['books'], 2)
            db.close()


if __name__ == '__main__':
    unittest.main()
