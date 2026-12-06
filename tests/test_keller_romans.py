"""Keller's Romans For You read as the commentary keller-romans (server/keller_romans.py), on
made-up text: never the book's own words."""
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

from server import keller_romans  # noqa: E402

VOLUME = '\n'.join([
    'Romans 1 – 7 For You', '© A made-up notice', '', 'Series Preface', 'A made-up preface that is long enough to fill most of a printed line too.', '',
    'Introduction to Romans', 'A made-up introduction that is long enough to fill most of a printed line.', '',
    '\fROMANS CHAPTER 1 VERSES 1-17', '', '1. A Made-Up Chapter',
    'A made-up opening about the gospel[1] that runs on to the margin of the page so it carries',
    'on to its end here.', '', 'A Made-Up Heading', '',
    'Under the heading (v 1).', '', 'Questions for reflection', '1. A made-up question?', '2. Another one?', '',
    'PART TWO', 'A Second Half', 'Its made-up words.', '',
    '\fROMANS 6 VERSE 15 TO 7 VERSE 6', '', '2. A Long Made-Up Title Running Over', 'Two Lines', '',
    'Across the chapters.', '',
    '\fGlossary', 'Gospel: made-up good news (Romans 1:16).', '', 'Bibliography', 'A made-up book.'])


class KellerRomansTests(unittest.TestCase):
    def test_a_volume_read_by_its_passages(self):
        with tempfile.TemporaryDirectory() as tmp:
            folder = Path(tmp)
            (folder / 'Personal').mkdir()
            (folder / keller_romans.VOLUMES[0]).write_bytes(b'%PDF made up')
            with mock.patch('subprocess.run', return_value=mock.Mock(stdout=VOLUME)):
                rows, intro, articles = keller_romans.commentary(folder)
        self.assertEqual([r[:5] for r in rows], [('keller-romans', 'Romans', 1, 1, 17), ('keller-romans', 'Romans', 6, 15, 23),
                                                 ('keller-romans', 'Romans', 7, 1, 6)])
        self.assertEqual(rows[0][5].split('\n\n'), [
            '1. A Made-Up Chapter',
            'A made-up opening about the gospel that runs on to the margin of the page so it carries on to its end here.',
            'A Made-Up Heading', 'Under the heading (v 1).', 'Questions for reflection', '1. A made-up question?',
            '2. Another one?', 'Part Two: A Second Half', 'Its made-up words.'])
        self.assertEqual(rows[1][5], rows[2][5])  # a passage across two chapters is on both
        self.assertTrue(rows[1][5].startswith('2. A Long Made-Up Title Running Over Two Lines\n\nAcross the chapters.'))
        self.assertEqual(intro, 'Series Preface\n\nA made-up preface that is long enough to fill most of a printed line too.\n\nIntroduction to Romans\n\n'
                                'A made-up introduction that is long enough to fill most of a printed line.')
        self.assertEqual(articles, [('keller-romans-1-7/Glossary', 'Glossary (Romans 1–7)', 'Gospel: made-up good news (Romans 1:16).')])

    def test_nothing_without_the_pdfs(self):
        with tempfile.TemporaryDirectory() as tmp:
            self.assertIsNone(keller_romans.commentary(Path(tmp)))

    def test_his_own_copies_never_fetched(self):
        self.assertIn('never shared', keller_romans.LICENCE)
        self.assertTrue(all(v.startswith('Personal/') for v in keller_romans.VOLUMES))


if __name__ == '__main__':
    unittest.main()
