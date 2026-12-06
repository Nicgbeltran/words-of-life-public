"""The facsimiles' index and the recording's list (server/facsimiles.py), on made-up pages: none of
the text here is any book's."""
import io
import json
import os
import re
import sqlite3
import tempfile
import time
import unittest
import zlib
from pathlib import Path
from unittest import mock

from server import cli, facsimiles as F, mcp


def png(width, height, shade=200):
    """A grey PNG: each row a filter byte (none) and its pixels."""
    raw = b''.join(b'\x00' + bytes([shade]) * width for _ in range(height))

    def chunk(kind, body):
        return len(body).to_bytes(4, 'big') + kind + body + zlib.crc32(kind + body).to_bytes(4, 'big')
    header = width.to_bytes(4, 'big') + height.to_bytes(4, 'big') + bytes([8, 0, 0, 0, 0])
    return b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')


def mp3(frames, xing=True):
    """An MPEG-1 layer III file at 32 kHz, 32 kbit/s, mono: an Info frame counting `frames`, then silence."""
    header = bytes([0xff, 0xfb, 0x18, 0xc0])  # 32 kbit/s, 32 kHz, mono
    size = 144 * 32000 // 32000  # bytes per frame
    first = bytearray(header + bytes(17))
    if xing:
        first += b'Info' + (1).to_bytes(4, 'big') + frames.to_bytes(4, 'big')
    first += bytes(size - len(first))
    return bytes(first) + (header + bytes(size - 4)) * frames


class GreekTests(unittest.TestCase):
    def test_plain_spelling_and_order(self):
        self.assertEqual(F.plain_greek('Ἀγάπη'), 'αγαπη')
        self.assertEqual(F.plain_greek('λόγος'), 'λογοσ')
        words = sorted(['λόγος', 'ἀγάπη', 'ὦ', 'βίος'], key=F.greek_key)
        self.assertEqual(words, ['ἀγάπη', 'βίος', 'λόγος', 'ὦ'])

    def test_a_misread_headword_matches_its_word(self):
        reading = F.ocr_letters('a[eew.')  # αἱρέω, as the scan's text layer has it
        self.assertEqual(F.letters_distance('αιρεω', reading), 0)
        self.assertGreater(F.letters_distance('λογοσ', reading), 2)

    def test_cited_chapters(self):
        found = F.cited_chapters('as in Rev 105, cf. Col 214 and 2 Pet 21; Jude 3')
        self.assertIn(('Revelation', 10), found)
        self.assertIn(('Colossians', 2), found)
        self.assertIn(('2 Peter', 2), found)
        self.assertIn(('Jude', 1), found)

    def test_words_are_placed_on_the_pages_of_their_headwords(self):
        texts = ['front matter',
                 'alpha 1\nalµa.\nmade up\na[eew.\nmade-up entry citing Rev 105',
                 'beta 2\nloyo,.\nmade up\nvernacular.\nmade up',
                 'gamma 3\nxapis,\nmade up']
        lemmas = [{'key': F.plain_greek(w), 'lemma': w, 'strongs': {s}, 'chapters': {('Revelation', 10)} if w == 'αἱρέω' else set(),
                   'count': 1} for w, s in [('αἱρέω', 'G0138'), ('αἷμα', 'G0129'), ('βάρος', 'G0922'), ('λόγος', 'G3056'), ('χάρις', 'G5485')]]
        lemmas.sort(key=lambda e: F.greek_key(e['key']))
        rows = {r['strong']: r for r in F.align_lemmas(texts, lemmas, first_page=1)}
        self.assertEqual((rows['G0138']['page'], rows['G0138']['certain']), (1, 1))
        self.assertEqual((rows['G0129']['page'], rows['G0129']['certain']), (1, 1))
        self.assertEqual((rows['G3056']['page'], rows['G3056']['certain']), (2, 1))
        self.assertEqual((rows['G5485']['page'], rows['G5485']['certain']), (3, 1))
        # βάρος has no headword: it lies between its neighbours' pages, not certain.
        self.assertEqual((rows['G0922']['page'], rows['G0922']['last'], rows['G0922']['certain']), (1, 2, 0))


class PageTests(unittest.TestCase):
    def test_roman_numbers(self):
        self.assertEqual(F.roman(18), 'xviii')
        self.assertEqual(F.unroman('xiv'), 14)
        self.assertIsNone(F.unroman('iiii'))
        self.assertIsNone(F.unroman('22'))

    def test_page_numbers_read_from_running_heads(self):
        # Page 1 is the scan's third; an unnumbered plate is put in after page 5; one head is misread.
        texts = ['cover', 'title'] + [f'word {n}\ntext' for n in range(1, 6)] + ['a plate'] + \
                [f'{n} word\ntext' for n in range(6, 12)] + ['word 1O\ntext']
        texts[9] = 'word 7)\ntext'.replace('7', 'T')
        labels = F.detected_labels(texts, 2, len(texts) - 1)
        self.assertEqual(labels[2], '1')
        self.assertEqual(labels[6], '5')
        self.assertEqual(labels[7], '')  # the plate
        self.assertEqual(labels[8], '6')
        self.assertEqual(labels[9], '7')  # misread head, numbered on from its neighbours
        self.assertEqual(F.page_of(labels, 7), 9)
        self.assertEqual(F.page_of(labels, '5'), 6)

    def test_fixed_labels(self):
        labels = F.fixed_labels(10, (1, 3, 1), 4, 8)
        self.assertEqual(labels, ['', 'i', 'ii', 'iii', '1', '2', '3', '4', '5', ''])


class ChapterTests(unittest.TestCase):
    def test_chapters_from_running_heads(self):
        found = [(10, '1. 1-20'), (11, '1. 21—2. 9'), (12, '2. 10—3. 4'), (13, '83. 5-12'),  # 3 misread as 8
                 (14, '3. 13—5. 2'), (16, '6. 5-9')]
        rows = {key: (page, last, certain) for kind, key, title, page, last, certain in F.chapter_entries('w', 'W', found, 8, end=18)}
        self.assertEqual(rows['w 1'], (10, 10, 1))
        self.assertEqual(rows['w 2'], (11, 11, 1))
        self.assertEqual(rows['w 3'], (12, 12, 1))
        self.assertEqual(rows['w 5'], (14, 14, 1))
        self.assertEqual(rows['w 6'], (15, 15, 0))  # no head shows its start: page 15 or, at the latest, 15
        self.assertEqual(rows['w 8'], (17, 18, 0))  # after the last head: up to the work's end
        self.assertEqual(F.parse_range('20. 9—21. 8'), (20, 9, 21))
        self.assertEqual(F.parse_range('6. i-8'), (6, 1, 6))

    def test_charles_names(self):
        self.assertEqual(F.chapter_key('1 Enoch 6'), ('1-enoch 6', True))
        self.assertEqual(F.chapter_key('Jubilees 21:3'), ('jubilees 21', True))
        self.assertEqual(F.chapter_key('Testament of Levi 3'), ('testament-levi 3', True))
        self.assertEqual(F.chapter_key('The Book of Jubilees'), ('jubilees', False))
        with self.assertRaises(ValueError):
            F.chapter_key('Hezekiah 4')


class PdfTests(unittest.TestCase):
    def test_page_images_make_a_pdf_with_its_labels(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for name in ['0001=i.png', '0002=ii.png', '0003=1.png']:
                (root / name).write_bytes(png(30, 40))
            images, labels = F.strong_pages(root)
            self.assertEqual(labels, ['i', 'ii', '1'])
            out = F.images_pdf(images, root / 'out.pdf', labels, 'A (made-up) title', 'Someone')
            data = out.read_bytes()
            self.assertTrue(data.startswith(b'%PDF-1.4'))
            self.assertIn(b'/Count 3', data)
            self.assertIn(b'/PageLabels << /Nums [0 << /S /r >> 2 << /S /D >>] >>', data)
            self.assertIn(b'/Predictor 15 /Colors 1 /BitsPerComponent 8 /Columns 30', data)
            self.assertIn(b'(A \\(made-up\\) title)', data)
            # The cross-reference table points at each object.
            start = int(data.rsplit(b'startxref\n', 1)[1].split(b'\n')[0])
            self.assertTrue(data[start:].startswith(b'xref'))
            first = int(data[start:].split(b'\n')[3][:10])
            self.assertTrue(data[first:].startswith(b'1 0 obj'))


    def test_recognised_words_lie_under_the_image_as_invisible_text(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '0001=1.png').write_bytes(png(100, 200))
            images, labels = F.strong_pages(root)
            words = [[{'text': 'Theology', 'confidence': 1.0, 'x': 0.1, 'y': 0.1, 'w': 0.4, 'h': 0.05},
                      {'text': 'man’s', 'confidence': 1.0, 'x': 0.6, 'y': 0.1, 'w': 0.2, 'h': 0.05},
                      {'text': 'λόγος', 'confidence': 1.0, 'x': 0.1, 'y': 0.3, 'w': 0.2, 'h': 0.05},
                      {'text': 'Unsure', 'confidence': 0.3, 'x': 0.1, 'y': 0.5, 'w': 0.2, 'h': 0.05},
                      {'text': 'a(b)c\\', 'confidence': 1.0, 'x': 0.1, 'y': 0.7, 'w': 0.2, 'h': 0.05}]]
            raw = F.images_pdf(images, root / 'out.pdf', labels, words=words).read_bytes()
            self.assertIn(b'/Filter /FlateDecode >>', raw)  # the page's text is compressed
            # The PDF with its compressed page contents opened up, to read what they hold.
            data = raw + b''.join(zlib.decompressobj().decompress(raw[m.end():]) for m in re.finditer(rb'/FlateDecode >>\nstream\n', raw))
            self.assertIn(b'/BaseFont /Helvetica /Encoding /WinAnsiEncoding', data)
            self.assertIn(b'3 Tr', data)  # invisible: the image is what's read
            self.assertIn(b'(Theology) Tj', data)
            self.assertIn(b'(man\x92s) Tj', data)  # its ’ in the font's own encoding
            self.assertIn(b'(a\\(b\\)c\\\\) Tj', data)
            self.assertNotIn(b'Unsure', data)  # not sure: left out, never guessed
            self.assertEqual(data.count(b' Tj'), 3)  # the Greek has no place in the font: left out
            # Placed over its own letters: 0.1 of the page across, from the top.
            page_w = 100 * 72 / 100
            self.assertIn(f'1 0 0 1 {0.1 * page_w:.2f} '.encode(), data)
            # No words: the PDF as before, with no font.
            plain = F.images_pdf(images, root / 'plain.pdf', labels).read_bytes()
            self.assertNotIn(b'/Font', plain)

    def test_a_page_with_transparency_is_laid_on_white(self):
        def chunk(kind, body):
            return len(body).to_bytes(4, 'big') + kind + body + zlib.crc32(kind + body).to_bytes(4, 'big')
        # Two pixels a row, grey and alpha: black opaque, then black see-through; the second row
        # filtered "up" (2), as encoders do.
        raw = bytes([0, 0, 255, 0, 0]) + bytes([2, 0, 0, 0, 0])
        header = (2).to_bytes(4, 'big') + (2).to_bytes(4, 'big') + bytes([8, 4, 0, 0, 0])
        data = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', header) + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b'')
        info = F.png_info(data)
        self.assertEqual((info['colour'], info['predictor']), (0, 1))
        self.assertEqual(zlib.decompress(info['data']), bytes([0, 255, 0, 255]))


class AudioTests(unittest.TestCase):
    def test_lengths_and_names(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / '43_John_01.mp3').write_bytes(mp3(1000))
            (root / '25_Lam5.mp3').write_bytes(mp3(10, xing=False))
            (root / '31_Obadiah.mp3').write_bytes(mp3(500))
            (root / '62_1John_02.mp3').write_bytes(mp3(20))
            chapters = F.audio_chapters(root)
            self.assertEqual([(c['book'], c['chapter']) for c in chapters],
                             [('Lamentations', 5), ('Obadiah', 1), ('John', 1), ('1 John', 2)])
            john = chapters[2]
            self.assertEqual(john['seconds'], 36.0)  # 1000 frames of 1152 samples at 32 kHz
            self.assertEqual(len(john['sha256']), 64)
            self.assertAlmostEqual(chapters[0]['seconds'], 0.36, places=1)  # no Info frame: from the bit rate


class BuildTests(unittest.TestCase):
    """The whole build on made-up downloads: Trench's contents, Strong's pages, a lexicon, the recording."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        self.folder, self.home = root / 'downloads', root / 'home'
        (self.folder / 'Facsimiles').mkdir(parents=True)
        self.home.mkdir()
        # Trench: a made-up PDF and what PDFKit read in it (288 pages, as the 1857 scan has).
        pdf = self.folder / 'Facsimiles' / 'trench-synonyms-1857.pdf'
        pdf.write_bytes(b'%PDF-1.4 made up')
        pages = self.folder / 'Facsimiles' / 'trench-synonyms-1857.pages.json'
        pages.write_text(json.dumps({'pages': 288, 'outline': [], 'labels': [''] * 288, 'text': [''] * 288}))
        later = time.time() + 5
        os.utime(pages, (later, later))
        # Strong: all its page images.
        strong = self.folder / 'Facsimiles' / 'strong-theology-1'
        strong.mkdir()
        for n, label in enumerate(F.STRONG_PAGES, 1):
            (strong / f'{n:04}={label}.png').write_bytes(png(8, 12))
        (strong / '.complete').write_text(f'{len(F.STRONG_PAGES)} pages\n')
        # A lexicon with two of Trench's words.
        ws = sqlite3.connect(self.home / 'wordstudy.sqlite3')
        ws.executescript("CREATE TABLE lexicon(strong TEXT PRIMARY KEY, lemma TEXT, translit TEXT, morph TEXT, gloss TEXT, definition TEXT);"
                         "CREATE TABLE words(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, language TEXT, original TEXT,"
                         " translit TEXT, gloss TEXT, strong TEXT, grammar TEXT);"
                         "INSERT INTO lexicon VALUES ('G0025', 'ἀγαπάω', '', '', '', ''), ('G5368', 'φιλέω', '', '', '', '');")
        ws.commit()
        ws.close()
        # The recording: two chapters.
        audio = self.folder / 'Audio' / 'WEB'
        audio.mkdir(parents=True)
        (audio / '43_John_01.mp3').write_bytes(mp3(100))
        (audio / '43_John_02.mp3').write_bytes(mp3(50))
        (audio / '.complete').write_text('{}')
        self.log = []
        # Vision isn't run in tests: each made-up page "has" one recognised word.
        word = {'text': 'Prolegomena', 'confidence': 1.0, 'x': 0.1, 'y': 0.1, 'w': 0.5, 'h': 0.05}
        with mock.patch.object(F, 'recognised_words', lambda images, cache, log=print: [[word] for _ in images]):
            F.build(self.home, self.folder, self.log.append)

    def tearDown(self):
        self.temp.cleanup()

    def test_strongs_still_builds_when_its_words_cant_be_read(self):
        def fails(images, cache, log=print):
            raise RuntimeError('no Vision here')
        (self.home / 'facsimile-strong-theology-1.pdf').unlink()
        with mock.patch.object(F, 'recognised_words', fails):
            F.build(self.home, self.folder, self.log.append)
        listed = {f['id']: f for f in F.listing(self.home)}
        self.assertEqual(listed['strong-theology-1']['searchable'], 0)  # page images, as before
        self.assertNotIn(b' Tj', (self.home / 'facsimile-strong-theology-1.pdf').read_bytes())
        self.assertTrue(any('couldn' in line for line in self.log))

    def test_index(self):
        listed = {f['id']: f for f in F.listing(self.home)}
        self.assertEqual(set(listed), {'trench-synonyms', 'strong-theology-1'})
        self.assertEqual(listed['strong-theology-1']['searchable'], 1)  # its recognised words lie under the images
        pdf = (self.home / 'facsimile-strong-theology-1.pdf').read_bytes()
        streams = b''.join(zlib.decompressobj().decompress(pdf[m.end():]) for m in re.finditer(rb'/FlateDecode >>\nstream\n', pdf))
        self.assertIn(b'(Prolegomena) Tj', streams)
        self.assertEqual(listed['strong-theology-1']['pages'], 388)
        self.assertTrue((self.home / 'facsimile-strong-theology-1.pdf').read_bytes().startswith(b'%PDF'))
        self.assertTrue((self.home / 'facsimile-trench-synonyms.pdf').exists())
        # Trench by word and by §: § xii is printed p. 65, the scan's page 70.
        places = F.lookup(self.home, lemma='φιλέω')
        self.assertEqual([(p['facsimile'], p['printed'], p['page']) for p in places], [('trench-synonyms', '65', 70)])
        self.assertEqual(F.lookup(self.home, 'trench', section='xii')[0]['title'], '§ xii. ἀγαπάω, φιλέω')
        self.assertEqual(F.lookup(self.home, 'trench', page=65)[0]['page'], 70)
        # Strong by printed page and by a section's words.
        self.assertEqual(F.lookup(self.home, 'strong', page=117)[0]['page'], 134)
        self.assertEqual(F.lookup(self.home, 'strong', page='xiii')[0]['page'], 12)
        self.assertEqual(F.lookup(self.home, 'strong', section='definition of miracle')[0]['printed'], '117')
        with self.assertRaises(ValueError):
            F.lookup(self.home, 'trench', page=999)
        # The recording.
        heard = F.audio(self.home, 'John', 2)
        self.assertEqual([(c['book'], c['chapter'], c['seconds']) for c in heard['chapters']], [('John', 2, 1.8)])
        self.assertTrue(heard['chapters'][0]['path'].endswith('43_John_02.mp3'))
        self.assertEqual(heard['chapters'][0]['url'], F.AUDIO_BASE + '43_John_02.mp3')
        self.assertIn('not NASB95', heard['info']['audio_licence'])

    def test_wol_and_mcp(self):
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'facsimile', '--lemma', 'ἀγαπάω'], out, io.StringIO()), 0)
        self.assertIn('Trench, Synonyms: ἀγαπάω — p. 65, scan page 71', out.getvalue())
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', str(self.home), 'audio', 'John 1', '--json'], out, io.StringIO()), 0)
        self.assertEqual(json.loads(out.getvalue())['chapters'][0]['file'], '43_John_01.mp3')
        result = mcp.call_tool(self.home, 'facsimile_page', {'facsimile': 'strong-theology-1', 'page': '1'})
        self.assertFalse(result['isError'])
        self.assertEqual(result['structuredContent']['places'][0]['page'], 18)
        result = mcp.call_tool(self.home, 'facsimiles', {})
        self.assertEqual(len(result['structuredContent']['facsimiles']), 2)


if __name__ == '__main__':
    unittest.main()
