"""The Library's cover images (server/cover_images.py, lane library-covers) on made-up works, with a fake web:
no request leaves this Mac, and no real cover is read."""
import hashlib
import io
import json
import sqlite3
import struct
import tempfile
import unittest
import urllib.error
import zlib
from pathlib import Path
from unittest import mock

from server import cover_images as c


def png(width, height, seed=b'made-up'):
    """A made-up PNG of noise (so it doesn't compress below a real cover's size)."""
    raw = bytearray()
    stream = hashlib.shake_256(seed).digest(width * height * 3)
    for y in range(height):
        raw.append(0)
        raw += stream[y * width * 3:(y + 1) * width * 3]

    def chunk(kind, data):
        return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
    return (b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', width, height, 8, 2, 0, 0, 0))
            + chunk(b'IDAT', zlib.compress(bytes(raw))) + chunk(b'IEND', b''))


class FakeWeb:
    """Answers from a table of URL prefixes; records every URL asked."""

    def __init__(self, answers=None):
        self.answers = answers or {}
        self.asked = []

    def get(self, url, accept='*/*'):
        self.asked.append(url)
        for prefix, answer in self.answers.items():
            if url.startswith(prefix):
                return answer
        return None

    def json(self, url):
        raw = self.get(url)
        return json.loads(raw) if raw else None


WORKS = [
    dict(id='book:made-up-holiness', kind='Books', title='Made-up Holiness: Its Nature and Roots', author='J. C. Madeup'),
    dict(id='commentary:made-up-study', kind='Study Bibles', title='The Made-up Study Bible notes', author='A. Madeup'),
    dict(id='source:made-up-study-charts', kind='Reference', title='Made-up Study Bible charts', author=''),
    dict(id='source:made-up-dictionary', kind='Reference', title="Madeup's Bible Dictionary (1897)", author='M. G. Madeup',
         editions=['book:made-up-dictionary']),
    dict(id='vault:Made-up Private (Someone)', kind='Books', title='Made-up Private', author='Someone'),
    dict(id='mine:4', kind='Mine', title='My made-up note', author=''),
    dict(id='preached:vault:Made-up Church#a.md', kind='Sermons', title='A made-up sermon', author='Pastor Madeup',
         **{'from': 'Made-up Church'}),
    dict(id='preached:sermons:spurgeon#7', kind='Sermons', title='Made-up Grace', author='C. H. Spurgeon',
         **{'from': 'Spurgeon’s sermons'}),
]


class MatchingTests(unittest.TestCase):
    def test_isbns_from_a_copyright_page(self):
        page = ('Copyright © 2015 by A. Madeup\nISBN 978-0-306-40615-7 (hardcover)\nISBN: 0-8044-2957-X (e-book)\n'
                'ISBN 978-0-306-40615-8 (a misprint)\nISBN-13: 9780306406157')
        self.assertEqual(c.isbns(page), ['9780306406157', '080442957X'])
        self.assertEqual(c.isbns('no numbers here'), [])

    def test_surnames(self):
        self.assertEqual(c.surnames('C. F. Madeup and Franz Otherup'), ['madeup', 'otherup'])
        self.assertEqual(c.surnames('W. Robertson Madeup (ed.)'), ['madeup'])
        self.assertEqual(c.surnames('Thomas Madeup (compiler)'), ['madeup'])
        self.assertEqual(c.surnames(''), [])

    def test_titles_match_or_it_is_a_miss(self):
        work = dict(title='Made-up Holiness: Its Nature and Roots', author='J. C. Madeup')
        self.assertTrue(c.acceptable(work, 'Made-up Holiness', ['John Charles Madeup']))
        self.assertFalse(c.acceptable(work, 'Made-up Holiness', ['Somebody Else']), 'the right title by another writer')
        self.assertFalse(c.acceptable(work, 'The Pursuit of Something', ['J. C. Madeup']), 'the right writer, another book')
        no_author = dict(title="Madeup's Bible Dictionary (1897)", author='')
        self.assertTrue(c.acceptable(no_author, "Madeup's Bible Dictionary", []))
        self.assertFalse(c.acceptable(no_author, "Madeup's Bible Dictionary of Made-up Places and Every Last Name", []),
                         'without a writer to check, the titles must be nearly the same words')

    def test_the_writers_name_never_matches_by_itself(self):
        owen = dict(title='Of Temptation', author='John Madeup')
        self.assertFalse(c.acceptable(owen, 'Padre Something, or the Song of Temptation', ['Madeup Wister']),
                         'a first name that is our surname is another writer')
        self.assertTrue(c.acceptable(owen, 'Of Temptation', ['John Madeup']))
        acts = dict(title='Madeup on Acts', author='Joseph Addison Madeup')
        self.assertFalse(c.acceptable(acts, 'Manual of Emergency Legislation: Madeup Acts of 1914', ['Joseph Madeup']),
                         '"X on Acts" is about Acts, not any title holding his name and Acts')
        self.assertTrue(c.acceptable(acts, 'Acts', ['J. A. Madeup']))
        psalms = dict(title='Madeup: Christ and His Church in the Psalms', author='Andrew A. Madeup')
        self.assertEqual(c.own_title(psalms['title'], psalms['author']), 'Christ and His Church in the Psalms')
        self.assertFalse(c.acceptable(psalms, 'Andrew A. Madeup, D.D., Diary and Letters', ['Andrew A. Madeup']))
        self.assertTrue(c.acceptable(psalms, 'Christ and His Church in the Book of Psalms', ['Andrew Madeup']))
        one_name = dict(title='Expositions on the Book of Psalms', author='Augustinus')
        self.assertTrue(c.acceptable(one_name, 'Expositions on the Book of Psalms', ['Augustinus of Madeup']),
                        'a writer of one name, anywhere in theirs')

    def test_a_blank_page_is_no_cover(self):
        with tempfile.TemporaryDirectory() as tmp:
            noisy = Path(tmp) / "noisy.png"
            noisy.write_bytes(png(120, 180, b"noise"))
            self.assertGreater(c.spread(noisy), c.BLANK)
            flat = Path(tmp) / 'flat.png'
            raw = b''.join(b'\x00' + b'\xf0\xee\xe0' * 120 for _ in range(180))
            def chunk(kind, data):
                return struct.pack('>I', len(data)) + kind + data + struct.pack('>I', zlib.crc32(kind + data) & 0xffffffff)
            flat.write_bytes(b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', struct.pack('>IIBBBBB', 120, 180, 8, 2, 0, 0, 0))
                             + chunk(b'IDAT', zlib.compress(raw)) + chunk(b'IEND', b''))
            self.assertLess(c.spread(flat), c.BLANK)
            self.assertFalse(c.usable(flat), 'a blank page is a miss, not a cover')
            self.assertTrue(c.usable(noisy))
            self.assertTrue(c.usable(flat, dark=True), 'a hint can call a plain dark cover a cover')

    def test_user_agent_says_nothing_personal(self):
        agent = c.AGENT.casefold()
        for word in ('@', 'gmail'):
            self.assertNotIn(word, agent)


class TargetsTests(unittest.TestCase):
    def test_which_works_get_a_cover_image(self):
        listed = {t['id']: t for t in c.targets(WORKS)}
        self.assertNotIn('mine:4', listed, 'his own writing keeps its label')
        self.assertFalse([k for k in listed if k.startswith('preached:')], 'single sermons keep their labels')
        self.assertIn('from:Spurgeon’s sermons', listed)
        self.assertEqual(listed['from:Spurgeon’s sermons']['author'], 'C. H. Spurgeon')
        self.assertTrue(listed['from:Made-up Church']['private'], "a source of his vault's sermons is never searched by name")
        self.assertTrue(listed['vault:Made-up Private (Someone)']['private'])
        self.assertFalse(listed['from:Spurgeon’s sermons']['private'])
        self.assertEqual(listed['source:made-up-dictionary']['editions'], ['book:made-up-dictionary'])

    def test_a_vault_work_is_searched_only_by_a_hint(self):
        web = FakeWeb()
        private = dict(id='vault:Made-up Private (Someone)', kind='Books', title='Made-up Private', author='Someone',
                       editions=[], private=True)
        with tempfile.TemporaryDirectory() as tmp:
            entry, tried = c.fetch_target(web, private, {}, tmp)
        self.assertIsNone(entry)
        self.assertEqual(web.asked, [], 'no request carried its title')
        web = FakeWeb()
        with tempfile.TemporaryDirectory() as tmp:
            c.fetch_target(web, private, {'title': 'A Published Title', 'author': 'Pub Lisher'}, tmp)
        self.assertTrue(web.asked)
        self.assertFalse([u for u in web.asked if 'Private' in u or 'Someone' in u], 'only the hint went out')


class OwnPdfTests(unittest.TestCase):
    def test_his_own_pdf_is_tried_before_the_web(self):
        with tempfile.TemporaryDirectory() as tmp:
            base = Path(tmp)
            (base / 'Personal').mkdir()
            (base / 'Personal' / 'madeup-book.pdf').write_bytes(b'%PDF-1.4 made up')
            (base / 'Personal' / 'other-name.pdf').write_bytes(b'%PDF-1.4 made up')
            (base / 'local-books.json').write_text(json.dumps({'books': [{'id': 'madeup-listed', 'file': 'other-name.pdf'}]}))
            self.assertEqual(c.local_pdf({'id': 'book:madeup-book'}, {}, base).name, 'madeup-book.pdf')
            self.assertEqual(c.local_pdf({'id': 'book:madeup-listed'}, {}, base).name, 'other-name.pdf')
            self.assertEqual(c.local_pdf({'id': 'commentary:madeup'}, {'pdf': 'Personal/madeup-book.pdf'}, base).name,
                             'madeup-book.pdf')
            self.assertIsNone(c.local_pdf({'id': 'book:nothing-here'}, {}, base))
            self.assertIsNone(c.local_pdf({'id': 'commentary:madeup'}, {}, base), 'only a book, or a hint, has one')
        self.assertEqual([name for name, _ in c.PROVIDERS][:4], ['hint url', 'open library cover', 'commons file', 'own pdf'])


class FetchTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.folder = Path(self.tmp.name) / 'Covers'
        self.home = Path(self.tmp.name) / 'home'

    def tearDown(self):
        self.tmp.cleanup()

    def web(self):
        search = json.dumps({'docs': [
            {'key': '/works/OL1W', 'title': 'Made-up Holiness', 'author_name': ['J. C. Madeup'], 'cover_i': 11, 'edition_count': 9},
            {'key': '/works/OL2W', 'title': 'Made-up Holiness', 'author_name': ['Somebody Else'], 'cover_i': 12, 'edition_count': 99},
        ]}).encode()
        return FakeWeb({
            'https://openlibrary.org/search.json?title=Made-up+Holiness': search,
            'https://covers.openlibrary.org/b/id/11-L.jpg': png(120, 180, b'holiness'),
            'https://covers.openlibrary.org/b/isbn/9780306406157-L.jpg': png(120, 180, b'study'),
            'https://openlibrary.org/search.json': json.dumps({'docs': []}).encode(),
        })

    def test_fetch_follows_hints_records_sources_and_misses(self):
        hints = {'commentary:made-up-study': {'isbn': '9780306406157'},
                 'source:made-up-study-charts': {'same': 'commentary:made-up-study'},
                 'from:Made-up Church': {'none': 'kept as a label'}}
        web = self.web()
        found, missed = c.fetch(self.home, WORKS, cover_folder=self.folder, hints=hints, web=web, log=lambda *_: None)
        record = c.load_record(self.folder)
        self.assertEqual(record['works']['book:made-up-holiness']['provider'], 'openlibrary')
        self.assertIn('/b/id/11-', record['works']['book:made-up-holiness']['url'], "the right writer's, not the busier one")
        self.assertEqual(record['works']['commentary:made-up-study']['query'], 'isbn 9780306406157')
        self.assertNotIn('source:made-up-study-charts', record['works'], 'a set member is never searched')
        self.assertIn('source:made-up-dictionary', record['misses'])
        self.assertIn('open library', record['misses']['source:made-up-dictionary']['tried'])
        self.assertFalse([u for u in web.asked if 'Made-up+Church' in u or 'Made-up%20Church' in u])
        self.assertTrue((self.folder / record['works']['book:made-up-holiness']['file']).exists())
        self.assertEqual((found, missed), (2, 3))
        # Again: nothing fetched twice, and a miss isn't asked again until its hint changes.
        again = FakeWeb()
        self.assertEqual(c.fetch(self.home, WORKS, cover_folder=self.folder, hints=hints, web=again, log=lambda *_: None), (0, 0))
        self.assertEqual(again.asked, [])

    def test_build_writes_every_key_and_resized_images(self):
        hints = {'commentary:made-up-study': {'isbn': '9780306406157'},
                 'source:made-up-study-charts': {'same': 'commentary:made-up-study'}}
        c.fetch(self.home, WORKS, cover_folder=self.folder, hints=hints, web=self.web(), log=lambda *_: None)
        # A tall picture handed over by hand (a PDF's own cover page), for the dictionary's edition.
        tall = Path(self.tmp.name) / 'tall.png'
        tall.write_bytes(png(60, 900, b'tall'))
        c.add_picture('book:made-up-dictionary', tall, self.folder)
        made = c.build(self.home, WORKS, cover_folder=self.folder, hints=hints, log=lambda *_: None)
        db = sqlite3.connect(c.database(self.home))
        covers = dict(db.execute('SELECT work, image FROM covers'))
        self.assertEqual(covers['commentary:made-up-study'], covers['source:made-up-study-charts'], 'one image for the set')
        self.assertEqual(covers['source:made-up-dictionary'], covers['book:made-up-dictionary'], 'an edition finds the work')
        self.assertIn('book:made-up-holiness', covers)
        self.assertNotIn('mine:4', covers)
        heights = [h for (h,) in db.execute('SELECT height FROM images')]
        self.assertTrue(heights and max(heights) <= c.HEIGHT, heights)
        for (jpeg,) in db.execute('SELECT jpeg FROM images'):
            self.assertEqual(jpeg[:3], b'\xff\xd8\xff')
        self.assertEqual(made['pictures'], 3)
        gaps = {g['id'] for g in c.missing(WORKS, self.folder, hints)}
        self.assertIn('vault:Made-up Private (Someone)', gaps)
        self.assertNotIn('source:made-up-study-charts', gaps)

    def test_a_hint_outranks_a_picture_found_before_it_and_a_changed_hint_fetches_again(self):
        record = {'works': {'a': {'file': 'a.jpg'}, 'b': {'file': 'b.jpg'}}, 'misses': {}}
        self.assertEqual(c.resolve(['b'], record, {'b': {'same': 'a'}}), {'b': 'a'}, 'written after b was found')
        self.assertEqual(c.resolve(['b'], record, {'b': {'none': 'wrong book'}}), {})
        web = self.web()
        quiet = lambda *_: None
        c.fetch(self.home, WORKS, only={'book:made-up-holiness'}, cover_folder=self.folder, hints={}, web=web, log=quiet)
        first = c.load_record(self.folder)['works']['book:made-up-holiness']
        self.assertEqual(first['hint'], {})
        again = self.web()
        c.fetch(self.home, WORKS, cover_folder=self.folder, hints={}, web=again, log=quiet)
        self.assertFalse([u for u in again.asked if 'holiness' in u.casefold()], 'the same hint: not fetched again')
        changed = self.web()
        hint = {'book:made-up-holiness': {'isbn': '9780306406157'}}
        c.fetch(self.home, WORKS, cover_folder=self.folder, hints=hint, web=changed, log=quiet)
        self.assertIn('https://covers.openlibrary.org/b/isbn/9780306406157-L.jpg?default=false', changed.asked)
        self.assertEqual(c.load_record(self.folder)['works']['book:made-up-holiness']['hint'], hint['book:made-up-holiness'])

    def test_a_picture_keeps_its_id_across_rebuilds(self):
        quiet = lambda *_: None
        c.fetch(self.home, WORKS, only={'book:made-up-holiness'}, cover_folder=self.folder, hints={}, web=self.web(), log=quiet)
        c.build(self.home, WORKS, cover_folder=self.folder, hints={}, log=quiet)
        before = dict(sqlite3.connect(c.database(self.home)).execute('SELECT work, image FROM covers'))
        tall = Path(self.tmp.name) / 'tall.png'
        tall.write_bytes(png(60, 900, b'tall'))
        c.add_picture('book:made-up-dictionary', tall, self.folder)  # sorts first: row numbers would shift
        c.build(self.home, WORKS, cover_folder=self.folder, hints={}, log=quiet)
        after = dict(sqlite3.connect(c.database(self.home)).execute('SELECT work, image FROM covers'))
        self.assertEqual(after['book:made-up-holiness'], before['book:made-up-holiness'],
                         'an app holding the last build\'s pictures never shows one under another work')
        self.assertNotEqual(after['book:made-up-dictionary'], after['book:made-up-holiness'])

    def test_asked_again_and_nothing_found_drops_the_doubtful_picture(self):
        quiet = lambda *_: None
        c.fetch(self.home, WORKS, only={'book:made-up-holiness'}, cover_folder=self.folder, hints={}, web=self.web(), log=quiet)
        self.assertIn('book:made-up-holiness', c.load_record(self.folder)['works'])
        hint = {'book:made-up-holiness': {'title': 'Nothing Like It', 'author': 'Nobody Madeup'}}
        c.fetch(self.home, WORKS, cover_folder=self.folder, hints=hint, web=FakeWeb(), log=quiet)
        record = c.load_record(self.folder)
        self.assertNotIn('book:made-up-holiness', record['works'], 'the hint said the old picture was wrong')
        self.assertIn('book:made-up-holiness', record['misses'])

    def test_resolve_follows_same_and_stops_at_none(self):
        record = {'works': {'a': {'file': 'a.jpg'}}, 'misses': {}}
        hints = {'b': {'same': 'c'}, 'c': {'same': 'a'}, 'd': {'none': 'on purpose'}, 'e': {'same': 'e'}}
        self.assertEqual(c.resolve(['a', 'b', 'd', 'e', 'f'], record, hints, {'f': ['a']}), {'a': 'a', 'b': 'a', 'f': 'a'})


class WebTests(unittest.TestCase):
    def test_google_books_is_left_after_one_refusal(self):
        web = c.Web(spacing=0, log=lambda *_: None)
        refusal = urllib.error.HTTPError('https://www.googleapis.com/books', 429, 'Too Many', {}, io.BytesIO(b''))
        with mock.patch('urllib.request.urlopen', side_effect=refusal) as opened:
            self.assertIsNone(web.get('https://www.googleapis.com/books/v1/volumes?q=x'))
            self.assertIsNone(web.get('https://www.googleapis.com/books/v1/volumes?q=y'))
        self.assertEqual(opened.call_count, 1)

    def test_a_bad_url_or_a_cut_download_is_a_miss_not_a_crash(self):
        web = c.Web(spacing=0, log=lambda *_: None)
        self.assertIsNone(web.get('https://example.invalid/a cover with spaces.jpg'))
        import http.client
        with mock.patch('urllib.request.urlopen', side_effect=http.client.IncompleteRead(b'part')), mock.patch('time.sleep'):
            self.assertIsNone(web.get('https://covers.openlibrary.org/b/id/1-L.jpg'))

    def test_every_request_carries_the_generic_agent(self):
        web = c.Web(spacing=0, log=lambda *_: None)
        response = mock.MagicMock()
        response.__enter__.return_value.read.return_value = b'{}'
        with mock.patch('urllib.request.urlopen', return_value=response) as opened:
            web.get('https://openlibrary.org/search.json?title=x')
        request = opened.call_args[0][0]
        self.assertEqual(request.get_header('User-agent'), c.AGENT)


if __name__ == '__main__':
    unittest.main()
