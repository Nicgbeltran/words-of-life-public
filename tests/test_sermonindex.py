"""SermonIndex's chosen preachers' sermons (lane content-sermonindex), on made-up files only: none of
it is a preacher's words or Scripture."""
import json
import sqlite3
import tempfile
import unittest
import zlib
from pathlib import Path

from server import sermonindex as si

RULE = '=' * 72
DASH = '-' * 72


def made_up_file(title, by, content, audio=True):
    """A file in SermonIndex's .txt shape: a head, a machine-written summary and description, then the content."""
    tail = (['Audio: https://example.invalid/a.mp3'] if audio else []) + ['Source: https://example.invalid/s/']
    return '\n'.join([RULE, f'  {title.upper()}', f'  by {by}', RULE, '',
                      'Summary: A machine-written summary that must not be kept.', '',
                      'Duration: 1:00 Topics: "Made Up"', 'Scripture References: Romans 8:28', '',
                      DASH, 'DESCRIPTION', DASH, '', 'In this sermon, the speaker says a machine-written thing.', '',
                      DASH, 'CONTENT', DASH, '', *content, '', RULE, *tail, RULE, ''])


# A printed sermon long enough not to be a poem: made-up words only.
SERMON_WORDS = ' '.join(f'madeup{i}' for i in range(600))
VERSES = {'Romans': [32, 29, 31, 25, 21, 23, 25, 39], 'John': [51, 25, 36], 'Psalms': [6, 12, 8]}
COUNTS = [('Romans', 16), ('John', 21), ('Psalms', 150), ('1 John', 5)]


class ReadingAFile(unittest.TestCase):
    def test_only_the_content_is_kept(self):
        raw = made_up_file('A Made-Up Talk', 'Some Preacher',
                           ['The first made-up paragraph runs', 'over two lines.', '', 'A second made-up paragraph.'])
        read = si.read_text(raw)
        self.assertEqual(read['content'], ['The first made-up paragraph runs over two lines.', 'A second made-up paragraph.'])
        self.assertTrue(read['audio'])
        self.assertEqual(read['source'], 'https://example.invalid/s/')
        joined = ' '.join(read['content'])
        self.assertNotIn('machine-written', joined)
        self.assertNotIn('Scripture References', joined)

    def test_a_printed_piece_has_no_audio(self):
        read = si.read_text(made_up_file('Printed', 'Someone', ['Only words.'], audio=False))
        self.assertFalse(read['audio'])
        self.assertEqual(read['content'], ['Only words.'])


class Ids(unittest.TestCase):
    def test_fixed_and_above_spurgeons(self):
        a = si.fixed_id('Cu_Aa392Fn2V5vli')
        self.assertEqual(a, si.fixed_id('Cu_Aa392Fn2V5vli'))
        self.assertNotEqual(a, si.fixed_id('OTX132bdeef6014'))
        for sid in ('a', 'b', 'xyz', 'OTX0'):
            self.assertTrue(si.FIRST_ID <= si.fixed_id(sid) < 2**31)


class References(unittest.TestCase):
    def test_written_references_are_checked_against_the_verse_counts(self):
        found = si.refs_in('As Romans 8:28 says, and Romans 8:99 does not, and John 3:16.', COUNTS, VERSES)
        self.assertIn(('Romans', 8028, 8028), found)
        self.assertIn(('John', 3016, 3016), found)
        self.assertFalse(any(r[1] == 8099 for r in found))

    def test_the_titles_passage(self):
        self.assertEqual(si.title_passage('John 3', COUNTS, VERSES), [('John', 3001, 3999)])
        self.assertEqual(si.title_passage('A Talk Without One', COUNTS, VERSES), [])

    def test_the_index_is_kept_only_where_the_text_bears_it_out(self):
        index = [('Romans', 8028, 8028), ('Psalms', 2001, 2001)]
        cited = [('Romans', 8026, 8030)]
        self.assertEqual(si.borne_out(index, cited), [('Romans', 8028, 8028)])


class Held(unittest.TestCase):
    def test_a_piece_the_library_holds_is_found_by_its_words(self):
        words = ' '.join(f'word{i}' for i in range(60))
        held = si.shingles(si.words_of(words))
        self.assertGreaterEqual(si.held_share([words], held), 0.99)
        self.assertEqual(si.held_share(['other made up words entirely here and there again and once more'], held), 0)


class Building(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = Path(self.tmp.name)
        self.folder, self.home = root / 'data', root / 'home'
        (self.folder / si.FOLDER).mkdir(parents=True)
        self.home.mkdir()
        db = sqlite3.connect(self.folder / si.FOLDER / 'sermonindex.db')
        db.executescript('''CREATE TABLE sermon(id TEXT PRIMARY KEY, slug TEXT, title TEXT, speaker_slug TEXT, speaker TEXT,
            summary TEXT, description TEXT, sermon_type TEXT, media_type TEXT, duration TEXT, has_audio INTEGER,
            has_transcript INTEGER, mp3_url TEXT, mp4_url TEXT, archive_audio_url TEXT, cdn_mp3_url TEXT, cdn_mp4_url TEXT,
            archive_video_url TEXT, srt_url TEXT, vtt_url TEXT, pdf_url TEXT, txt_url TEXT, image TEXT, url TEXT);
            CREATE TABLE sermon_scripture(sermon_id TEXT, book_id TEXT, book TEXT, chapter INTEGER, verse INTEGER, reference TEXT);''')
        rows = [
            ('talk1', 'william-macdonald', 'John 3', 'AUDIO', 'expository'),
            ('page1', 'william-macdonald', 'A Devotional Page', 'TEXT', 'devotional'),
            ('print1', "robert-murray-m'cheyne", 'A Printed Made-Up Sermon', 'TEXT', 'evangelistic'),
            ('held1', "robert-murray-m'cheyne", 'One Already Held', 'TEXT', 'expository'),
            ('reading1', "robert-murray-m'cheyne", 'A Modern Reading', 'AUDIO', 'evangelistic'),
            ('other1', 'someone-else', 'Not Chosen', 'TEXT', 'expository'),
            ('kept1', 'harry-ironside', 'Restricted One', 'AUDIO', 'teaching'),
            ('poem1', "robert-murray-m'cheyne", 'A Made-Up Poem', 'TEXT', 'devotional-not'),
            ('book1', 'harry-ironside', '(Audio Book) A Made-Up Book', 'VIDEO', 'teaching'),
        ]
        for sid, slug, title, media, kind in rows:
            db.execute('INSERT INTO sermon(id, speaker_slug, title, media_type, sermon_type, txt_url, url) VALUES(?,?,?,?,?,?,?)',
                       (sid, slug, title, media, kind, f'https://example.invalid/{sid}.txt', f'https://example.invalid/{sid}/'))
        db.execute("INSERT INTO sermon_scripture VALUES('talk1','ROM','Romans',8,28,'Romans 8:28')")
        db.execute("INSERT INTO sermon_scripture VALUES('talk1','PSA','Psalms',2,1,'Psalm 2:1')")
        db.commit()
        db.close()
        held_words = ' '.join(f'heldword{i}' for i in range(600))
        files = {
            ('william-macdonald', 'talk1'): made_up_file('John 3', 'William MacDonald',
                                                        ['A made-up opening.', '', 'As Romans 8:28 says, a made-up point.']),
            ('william-macdonald', 'page1'): made_up_file('Page', 'William MacDonald', ['A made-up page.'], audio=False),
            ("robert-murray-m'cheyne", 'print1'): made_up_file('Printed', 'M', [SERMON_WORDS], audio=False),
            ("robert-murray-m'cheyne", 'poem1'): made_up_file('Poem', 'M', ['A short made-up line.'], audio=False),
            ('harry-ironside', 'book1'): made_up_file('Book', 'H', ['Someone reads a made-up book.']),
            ("robert-murray-m'cheyne", 'held1'): made_up_file('Held', 'M', [held_words], audio=False),
            ("robert-murray-m'cheyne", 'reading1'): made_up_file('Reading', 'M', ['A modern reading.']),
            ('harry-ironside', 'kept1'): made_up_file('R', 'H', ['Copyright 1999. All rights reserved.']),
        }
        for (slug, sid), text in files.items():
            path = si.text_file(self.folder, slug, sid)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(text, encoding='utf-8')
        # The library's copy of the "held" piece, as books.sqlite3 keeps a section.
        books = sqlite3.connect(self.home / 'books.sqlite3')
        books.executescript('CREATE TABLE books(id TEXT PRIMARY KEY, author TEXT); '
                            'CREATE TABLE sections(id INTEGER PRIMARY KEY, book TEXT, body BLOB);')
        body = zlib.compress(json.dumps([{'t': 'p', 's': [held_words]}]).encode())
        books.execute("INSERT INTO sections(book, body) VALUES('biography-of-mcheyne', ?)", (body,))
        books.commit()
        books.close()

    def tearDown(self):
        self.tmp.cleanup()

    def built(self):
        si.build(self.home, self.folder, log=lambda line: None)
        con = sqlite3.connect(si.database(self.home))
        con.row_factory = sqlite3.Row
        return con

    def test_only_preached_sermons_of_the_chosen_come_in(self):
        con = self.built()
        rows = {r['sid']: r for r in con.execute('SELECT * FROM sermons')}
        self.assertEqual(set(rows), {'talk1', 'print1'})
        talk = rows['talk1']
        self.assertEqual(talk['id'], si.fixed_id('talk1'))
        self.assertEqual(talk['preacher'], 'William MacDonald')
        self.assertEqual(talk['transcript'], 1)
        self.assertEqual(talk['occasion'], si.TRANSCRIBED)
        self.assertEqual(rows['print1']['transcript'], 0)
        self.assertEqual(rows['print1']['preacher'], 'Robert Murray M‘Cheyne')
        blocks = json.loads(zlib.decompress(talk['body']))
        self.assertEqual([b['s'][0] for b in blocks], ['A made-up opening.', 'As Romans 8:28 says, a made-up point.'])
        left = dict((sid, why) for _, sid, _, why in json.loads(con.execute("SELECT value FROM meta WHERE key='left_out'").fetchone()[0]))
        self.assertEqual(left, {'held1': 'held', 'kept1': 'restricted', 'poem1': 'a poem or hymn', 'book1': 'a reading of a book'})

    def test_references_by_paragraph_and_the_borne_out_text(self):
        con = self.built()
        sid = si.fixed_id('talk1')
        refs = con.execute('SELECT book, start, finish, para FROM sermon_refs WHERE sermon=?', (sid,)).fetchall()
        self.assertIn(('Romans', 8028, 8028, 1), [tuple(r) for r in refs])
        texts = [tuple(r) for r in con.execute('SELECT book, start, finish FROM sermon_texts WHERE sermon=?', (sid,))]
        # The title's chapter, and the index's Romans 8:28 (cited), never its Psalm 2:1 (not cited).
        self.assertIn(('Romans', 8028, 8028), texts)
        self.assertFalse(any(t[0] == 'Psalms' for t in texts))
        hits = con.execute("SELECT rowid FROM sermons_fts WHERE sermons_fts MATCH 'opening'").fetchall()
        self.assertEqual([h[0] for h in hits], [sid])

    def test_a_rebuild_that_would_drop_a_sermon_is_refused(self):
        self.built().close()
        si.text_file(self.folder, "robert-murray-m'cheyne", 'print1').unlink()
        with self.assertRaises(si.IdsMoved):
            si.build(self.home, self.folder, log=lambda line: None)
        con = sqlite3.connect(si.database(self.home))
        self.assertEqual(con.execute('SELECT COUNT(*) FROM sermons').fetchone()[0], 2)

    def test_the_read_for_wol(self):
        self.built().close()
        one = si.sermon(self.home, si.fixed_id('talk1'))
        self.assertEqual(one['preacher'], 'William MacDonald')
        self.assertTrue(one['transcript'])
        self.assertEqual(len(one['paragraphs']), 2)
        self.assertTrue(si.is_ours(one['id']))
        self.assertFalse(si.is_ours(3541))


if __name__ == '__main__':
    unittest.main()
