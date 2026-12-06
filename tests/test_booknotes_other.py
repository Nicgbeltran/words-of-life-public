import copy
import json
import sqlite3
import unittest
from pathlib import Path
if __package__:
    from . import test_store as fixture
else:
    import test_store as fixture
from server import booknotes
from server.native import write_book_study
from server.store import export_study, restore_study

NATIVE = Path(__file__).parent / 'fixtures/native-export.json'


class OtherBookNotesTests(unittest.TestCase):
    """Notes on a book outside the 66 in one text (lane notes-outside-the-66): `other:<text>/<book>`
    travels in book_study, `wol` names it like a verse ("Tobit 3:2 · Douay"), and the web restore
    takes the archive and keeps it out of the Bible's notes. The library is made up here."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def library(self):
        home = self.root / 'data'
        home.mkdir(parents=True, exist_ok=True)
        db = sqlite3.connect(home / 'library.sqlite3')
        db.executescript("""
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE extra_books(id TEXT PRIMARY KEY, name TEXT, grp TEXT, ord INTEGER, chapters INTEGER, status TEXT);
            INSERT INTO sources VALUES('DRA','translation','Made-up Douay','Douay','Public domain',3,24),
              ('KJVA','apocrypha','Made-up Apocrypha','KJV','Public domain',3,30);
            INSERT INTO extra_books VALUES('TOB','Tobit','Apocrypha',2,14,'Made-up status'),('SUS','Susanna','Apocrypha',8,1,'Made-up'),
              ('SIR','Sirach (Ecclesiasticus)','Apocrypha',6,51,'Made-up');
            """)
        db.commit()
        db.close()
        return home

    @staticmethod
    def item(resource, book, chapter, start, end=None):
        return dict(id=f'{resource}-{chapter}-{start}', resource=resource, book=book, chapter=chapter, start=start, end=end or start)

    def test_a_verse_outside_the_66_is_named_like_the_bibles(self):
        places = booknotes.Places(self.library())
        try:
            self.assertEqual(places.describe(self.item('other:DRA/TOB', 'TOB', 3, 2)), 'Tobit 3:2 · Douay')
            self.assertEqual(places.describe(self.item('other:KJVA/TOB', 'TOB', 3, 2, 4)), 'Tobit 3:2–4 · KJV')
            self.assertEqual(places.describe(self.item('other:KJVA/SUS', 'SUS', 1, 5)), 'Susanna 5 · KJV')
            # Sirach's prologue is a page of its own, its paragraphs counted as a book's.
            self.assertEqual(places.describe(self.item('other:KJVA/SIR', 'SIR.prologue', 1, 2)), 'Sirach · KJV · Prologue ¶2')
            self.assertEqual(places.book('other:DRA/SIR'), 'Sirach · Douay')
            self.assertEqual(places.page('other:DRA/SIR', 'SIR', 3), 'Sirach 3')
            self.assertEqual(places.describe(self.item('other:DRA/SIR', 'SIR', 3, 5)), 'Sirach 3:5 · Douay')
            # A text the library doesn't have reads by its id rather than failing.
            self.assertEqual(places.describe(self.item('other:XYZ/TOB', 'TOB', 1, 1)), 'Tobit 1:1 · XYZ')
        finally:
            places.close()

    def test_the_web_restore_takes_an_archive_with_one_and_keeps_it_apart(self):
        home = self.library()
        archive = copy.deepcopy(json.loads(NATIVE.read_text()))
        anchor = dict(resource='other:DRA/TOB', book='TOB', chapter=3, start=2, end=2, source_hash='0' * 64, quote='made-up',
                      start_offset=0, end_offset=7, context_before='', context_after='')
        archive['book_study']['notes'] = [dict(anchor, id='note-tobit', revision='rev-tobit', created_at='2026-10-29T10:00:00+00:00',
                                               deleted_at=None)]
        archive['book_study']['revisions'] = [dict(id='rev-tobit', note_id='note-tobit', body='On a made-up verse',
                                                   created_at='2026-10-29T10:00:00+00:00')]
        restore_study(self.db, archive)
        study = export_study(self.db)
        self.assertNotIn('note-tobit', [n['id'] for n in study['notes']], 'never among the Bible’s notes')
        write_book_study(home, archive)
        notes, _ = booknotes.items(self.db, home)
        self.assertEqual([(n['id'], n['resource'], n['place'], n['body']) for n in notes if n['resource'].startswith('other:')],
                         [('note-tobit', 'other:DRA/TOB', 'Tobit 3:2 · Douay', 'On a made-up verse')])


    def test_restore_accepts_a_saved_books_outside_the_66_filter(self):
        archive = copy.deepcopy(json.loads(NATIVE.read_text()))
        definition = json.dumps(dict(view='All', book='other', sort='recent'))
        archive['saved_filters'] = [dict(id='outside-filter', name='Books outside the 66', definition=definition,
                                        created_at='2026-10-29T10:00:00+00:00', updated_at='2026-10-29T10:00:00+00:00', deleted_at=None)]
        restore_study(self.db, archive)
        row = next(f for f in export_study(self.db)['saved_filters'] if f['id'] == 'outside-filter')
        self.assertEqual(json.loads(row['definition'])['book'], 'other')

    def test_other_filter_matches_resources_and_live_attachments(self):
        from server.filters import select
        stamp = '2026-10-29T10:00:00+00:00'
        def item(ident, resource):
            return dict(id=ident, resource=resource, book='Example', chapter=1, start=1, end=1,
                        start_offset=0, quote='Made-up', body='Made-up note', created_at=stamp,
                        modified_at=stamp, updated_at=stamp, deleted_at=None, notebook_id=None, tag_ids=[])
        direct = item('direct', 'other:DRA/TOB')
        attached = item('attached', 'NASB95')
        attached['note_attachments'] = [dict(resource='other:KJVA/SIR', book='SIR', deleted_at=None)]
        removed = item('removed-attachment', 'NASB95')
        removed['note_attachments'] = [dict(resource='other:DRA/TOB', book='TOB', deleted_at=stamp)]
        payload = dict(notes=[direct, attached, removed, item('bible', 'NASB95'), item('commentary', 'commentary:x')],
                       highlights=[item('mark-other', 'other:DRA/TOB'), item('mark-bible', 'NASB95')], notebooks=[], tags=[])
        found = select(self.db, payload, dict(book='other', view='All'))
        self.assertEqual({i['id'] for i in found}, {'direct', 'attached', 'mark-other'})
        scripture = select(self.db, payload, dict(book='Example', view='All'))
        self.assertEqual({i['id'] for i in scripture}, {'attached', 'removed-attachment', 'bible', 'mark-bible'})

if __name__ == '__main__':
    unittest.main()
