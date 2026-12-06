import tempfile
import unittest
import zlib
from pathlib import Path
from unittest import mock
from server import meaning
from server.store import connect, import_source, save_note
from test_crossrefs import chapter_file

# A stand-in for the embedding model: words hashed into a small vector, with a few synonyms
# folded together, so "worry" finds a note about being anxious without the model.
SYNONYMS = {'worry': 'anxious', 'worried': 'anxious', 'afraid': 'fear', 'family': 'adoption', 'children': 'adoption'}


def fake_embed(texts, dim=None):
    """Like the real model, the leading 256 numbers hold the meaning on their own (verses keep only
    those): each word counts once in them and once in the rest, so the full vector rarely ties."""
    out = []
    for t in texts:
        v = [0.0] * 4096
        for w in t.split('Query:')[-1].lower().split():  # the model's instruction isn't part of the meaning
            w = SYNONYMS.get(w.strip('.,:;?!()'), w.strip('.,:;?!()'))
            if len(w) > 3:
                h = zlib.crc32(w.encode())
                v[h % 256] += 1.0
                v[256 + (h // 256) % 3840] += 1.0
        out.append(meaning.unit(v, dim))
    return out


class MeaningTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        source = root / 'source'
        source.mkdir()
        (source / 'Phil 4.md').write_text(chapter_file('Philippians', 4, 23, 'NT', 50))
        (source / 'Rom 8.md').write_text(chapter_file('Romans', 8, 39, 'NT', 45))
        self.home = root / 'data'
        self.db = connect(self.home)
        import_source(self.db, source)

        def note(book, chapter, verse, body):
            text = self.db.execute("SELECT text FROM verses WHERE book=? AND chapter=? AND verse=?", (book, chapter, verse)).fetchone()[0]
            hash_ = self.db.execute('SELECT hash FROM chapters WHERE book=? AND chapter=?', (book, chapter)).fetchone()[0]
            return save_note(self.db, {'resource': 'NASB95', 'book': book, 'chapter': chapter, 'start': verse, 'end': verse,
                                       'source_hash': hash_, 'start_offset': 0, 'end_offset': len(text), 'body': body})
        self.anxious = note('Philippians', 4, 6, 'Be anxious for nothing; bring every request to God in prayer.')
        self.adoption = note('Romans', 8, 15, 'Adoption: we are sons who cry Abba, Father.')
        self.patch = mock.patch.object(meaning, 'embed', side_effect=fake_embed)
        self.patch.start()

    def tearDown(self):
        self.patch.stop()
        self.db.close()
        self.temp.cleanup()

    def test_finds_notes_by_meaning_not_words(self):
        r = meaning.search(self.db, self.home, {'q': 'worry'})
        self.assertTrue(r['available'])
        self.assertEqual(r['notes'][0]['id'], self.anxious['id'])
        self.assertGreater(r['notes'][0]['score'], r['notes'][1]['score'])
        family = meaning.search(self.db, self.home, {'q': 'being part of the family'})
        self.assertEqual(family['notes'][0]['id'], self.adoption['id'])
        self.assertEqual(r['verses'], [])

    def test_vectors_follow_revisions_and_trash(self):
        meaning.search(self.db, self.home, {'q': 'worry'})
        db = meaning.connect(self.home)
        self.assertEqual(meaning.refresh_notes(self.db, db), 0)  # nothing changed since
        current = self.db.execute('SELECT revision FROM notes WHERE id=?', (self.adoption['id'],)).fetchone()[0]
        save_note(self.db, {'id': self.adoption['id'], 'base_revision': current, 'body': 'Now about worry instead.'})
        self.assertEqual(meaning.refresh_notes(self.db, db), 1)  # only the note with a new revision
        self.db.execute("UPDATE notes SET deleted_at='2026-10-04' WHERE id=?", (self.anxious['id'],))
        self.db.commit()
        meaning.refresh_notes(self.db, db)
        self.assertEqual([r[0] for r in db.execute("SELECT ident FROM vectors WHERE kind='note'")], [self.adoption['id']])
        db.close()

    def test_verses_by_meaning_once_indexed(self):
        self.assertEqual(meaning.index_verses(self.db, self.home, log=lambda line: None), 23 + 39)
        r = meaning.search(self.db, self.home, {'q': 'synthetic philippians 4:6 words', 'verses': '1'})
        self.assertEqual(r['verses_indexed'], 62)
        self.assertEqual(r['verses'][0]['book'], 'Philippians')
        self.assertEqual(meaning.index_verses(self.db, self.home, log=lambda line: None), 0)  # all done already

    def test_without_ollama_it_says_so(self):
        with mock.patch.object(meaning, 'embed', side_effect=meaning.Unavailable('Ollama isn’t running on this Mac')):
            r = meaning.search(self.db, self.home, {'q': 'worry'})
        self.assertEqual((r['available'], r['reason']), (False, 'Ollama isn’t running on this Mac'))
        with self.assertRaises(ValueError):
            meaning.search(self.db, self.home, {'q': '  '})

    def test_another_model_starts_afresh(self):
        meaning.search(self.db, self.home, {'q': 'worry'})
        with mock.patch.object(meaning, 'MODEL', 'another-model'):
            db = meaning.connect(self.home)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM vectors').fetchone()[0], 0)
            db.close()


if __name__ == '__main__':
    unittest.main()
