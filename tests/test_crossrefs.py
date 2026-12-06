import io
import tempfile
import unittest
import zipfile
from contextlib import redirect_stdout
from pathlib import Path
from server import crossrefs
from server.store import connect, import_source

# Synthetic chapters under real book names (OpenBible's references use them); not Scripture.
CHAPTER = '''---
book: "{book}"
chapter: {chapter}
testament: {testament}
book_order: {order}
verses: {verses}
translation: NASB95
type: scripture
---
# {book} {chapter}
''' 
FILE = '''From Verse\tTo Verse\tVotes\t#www.openbible.info CC-BY 2026-09-28
Rom.8.28\tEph.1.11\t52
Rom.8.28\tEph.1.3-Eph.1.4\t20
Rom.8.29\tEph.1.11\t60
Rom.8.29\tEph.1.5-Eph.2.1\t9
Rom.8.28\tEph.1.40\t30
Rom.8.30\tEph.1.3\t99
Nonsense line
Rom.8.28\tUnknown.1.1\t5
'''


def chapter_file(book, chapter, verses, testament='NT', order=45):
    lines = [f'{book} {chapter}:{n} — Synthetic {book.lower()} {chapter}:{n} words. ^v{n}' for n in range(1, verses + 1)]
    return CHAPTER.format(book=book, chapter=chapter, testament=testament, order=order, verses=verses) + '\n'.join(lines) + '\n'


class CrossReferenceTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        (source / 'Romans 08.md').write_text(chapter_file('Romans', 8, 30))
        (source / 'Ephesians 01.md').write_text(chapter_file('Ephesians', 1, 14, order=49))
        self.home = self.root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)
        (self.root / 'cross_references.txt').write_text(FILE)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_parsing(self):
        self.assertEqual(crossrefs.parse_osis('1John.4.8'), ('1 John', 4, 8))
        self.assertIsNone(crossrefs.parse_osis('Gen.1'))
        self.assertEqual(crossrefs.parse_line('Ps.23.1\tJohn.10.11-John.10.14\t7'), ('Psalms', 23, 1, 'John', 10, 11, 10, 14, 7))
        # Into the next book: kept from its first verse, continuing past the chapter.
        self.assertEqual(crossrefs.parse_line('Isa.44.28\t2Chr.36.22-Ezra.1.3\t13'), ('Isaiah', 44, 28, '2 Chronicles', 36, 22, 37, 0, 13))
        self.assertIsNone(crossrefs.parse_line('Ps.23.1\tJohn.10.14-John.10.11\t7'))

    def test_not_installed_until_loaded(self):
        self.assertEqual(crossrefs.for_verses(self.db, self.home, {'book': 'Romans', 'chapter': 8, 'start': 28}),
                         {'installed': False, 'references': []})

    def test_strongest_first_with_your_library_text(self):
        with redirect_stdout(io.StringIO()) as out:
            crossrefs.main(['--data-home', str(self.home), str(self.root / 'cross_references.txt')])
        self.assertIn('Loaded 6 cross-references (2 lines skipped)', out.getvalue())
        one = crossrefs.for_verses(self.db, self.home, {'book': 'Romans', 'chapter': 8, 'start': 28})
        # Eph 1:40 doesn't exist in this library, so it is left out.
        self.assertEqual([(r['start'], r['end'], r['votes']) for r in one['references']], [(11, 11, 52), (3, 4, 20)])
        self.assertEqual(one['references'][0]['verses'][0]['text'], 'Synthetic ephesians 1:11 words.')
        self.assertEqual(one['attribution'], 'Cross-references from OpenBible.info, CC BY')
        # Over a range, a passage reached from two verses counts once, with its best votes.
        both = crossrefs.for_verses(self.db, self.home, {'book': 'Romans', 'chapter': 8, 'start': 28, 'end': 29})
        self.assertEqual([(r['start'], r['votes']) for r in both['references']], [(11, 60), (3, 20), (5, 9)])
        # A span into the next chapter shows to this chapter's end and says it continues.
        span = both['references'][2]
        self.assertEqual((span['end'], span['continues']), (14, True))

    def test_zip_and_reloading_replace_the_set(self):
        with zipfile.ZipFile(self.root / 'cross-references.zip', 'w') as z:
            z.writestr('cross_references.txt', FILE)
        self.assertEqual(crossrefs.load(self.home, self.root / 'cross-references.zip'), (6, 2))
        (self.root / 'small.txt').write_text('From Verse\tTo Verse\tVotes\nRom.8.30\tEph.1.3\t1\n')
        crossrefs.load(self.home, self.root / 'small.txt')
        refs = crossrefs.for_verses(self.db, self.home, {'book': 'Romans', 'chapter': 8, 'start': 28, 'end': 30})
        self.assertEqual([(r['start'], r['votes']) for r in refs['references']], [(3, 1)])
        (self.root / 'empty.txt').write_text('From Verse\tTo Verse\tVotes\n')
        with self.assertRaises(ValueError):
            crossrefs.load(self.home, self.root / 'empty.txt')


if __name__ == '__main__':
    unittest.main()
