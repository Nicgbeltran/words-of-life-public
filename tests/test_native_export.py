import base64
import hashlib
import json
import unittest
from pathlib import Path
from unittest import mock
if __package__:
    from . import test_store as fixture
else:
    import test_store as fixture
from server.store import export_study, restore_study, write_archive

NATIVE = Path(__file__).parent / 'fixtures/native-export.json'


class NativeExportTests(unittest.TestCase):
    """The native app's export (native/Tests: testExportIsTheWebArchiveFormat writes the fixture)
    restores into the web app: anchors match the source, drawings match the server's own JSON."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_native_fixture_has_a_book_board_and_the_web_restore_still_takes_it(self):
        # Lane study-board-zones (data-safety S4): the native export carries the board's writing in its own
        # board_writing section and the board's row with its book and zones; the web restore takes the whole
        # archive, ignoring both, and every Bible and book row comes through as before.
        study = json.loads(NATIVE.read_text())
        boards = study['study_boards']
        board = next(b for b in boards if b['book'] == 'Matthew')
        zones = json.loads(board['zones_json'])
        self.assertEqual([z['id'] for z in zones], ['fixture-zone'])
        # Lane board-text-boxes: a text card, with its least height and when its words were typed.
        card = json.loads(board['cards_json'])[0]
        self.assertEqual((card['id'], card['body'], card['height']), ('fixture-text-card', 'Blessed are **the poor**', 220))
        self.assertGreater(card['wordsAt'], card['wordsPast'][0])
        writing = study['board_writing']
        self.assertEqual({l['kind'] for l in writing['leaves']}, {'zone', 'board'})
        zone = next(l for l in writing['leaves'] if l['id'] == 'fixture-zone')
        self.assertEqual((zone['resource'], zone['chapters'], zone['after_verse']), ('board:' + board['id'], [5], 0))
        self.assertEqual(len(writing['pieces']), 2)
        self.assertTrue(all(p['resource'].startswith('board:') for p in writing['pieces']))
        self.assertFalse(any(p.get('resource', '').startswith('board:') for p in study['book_study'].get('pieces', [])))
        restore_study(self.db, study)
        back = export_study(self.db)
        self.assertNotIn('board_writing', back)
        self.assertEqual(len(back['notes']), len(study['notes']))

    def test_native_fixture_carries_own_books_pages_but_never_their_files(self):
        # Lane own-books: a book the person added goes out as its own_books row (its pages), its file
        # beside the archive, never inside; the web restore leaves the section alone.
        study = json.loads(NATIVE.read_text())
        rows = study.get('own_books') or []
        self.assertEqual([r['id'] for r in rows], ['own-0123456789abcdef'])
        self.assertTrue(rows[0]['content'])
        self.assertNotIn('own_book_files', study)
        restore_study(self.db, study)

    def test_native_fixture_keeps_piece_corrections_and_both_reference_answers(self):
        study = json.loads(NATIVE.read_text())
        choices = {c['id']: c for c in study['reference_choices']}
        self.assertEqual(choices['fixture-reference-choice']['piece_id'], 'fixture-leaf-piece')
        self.assertEqual(choices['fixture-reference-choice']['element_ids'], ['fixture-leaf-element'])
        self.assertEqual(choices['fixture-reference-takeback']['undoes'], 'fixture-reference-choice')
        fixed = next(c for c in study['handwriting']['corrections'] if c.get('piece_id') == 'fixture-leaf-piece')
        self.assertEqual(fixed['drawing_id'], '')
        self.assertEqual(fixed['text'], 'Synthetic corrected words')
        restore_study(self.db, study)
        self.assertNotIn('reference_choices', export_study(self.db))

    def test_handwriting_index_reads_live_pieces_and_its_generation_without_archive_changes(self):
        import sqlite3
        from server import handwriting, native
        home = self.root / 'n6-reader'
        home.mkdir()
        study = json.loads(NATIVE.read_text())
        source = dict(id='piece', place_kind='margin', place_id='margin', resource='NASB95', book='Example', chapter=1,
                      start=2, elements=[dict(id='element', kind='stroke', body=dict(points=[[0, 0, 0.5], [20, 20, 0.5]], size=3))])
        study['writing_pieces'] = [source]
        study['writing_changes'] = []
        study['writing_leaves'] = []
        study['page_writing'] = dict(writing=[dict(id='margin', removed_at=None)])
        native.write_book_study(home, study)
        self.assertEqual(handwriting.read(home)['state'], 'unavailable')
        self.assertFalse((home / 'Handwriting/pieces.sqlite3').exists(), 'reading must not create a database')
        folder = home / 'Handwriting'; folder.mkdir()
        db = sqlite3.connect(folder / 'pieces.sqlite3')
        db.executescript('CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT); CREATE TABLE place_reads(place_uid TEXT); CREATE TABLE place_elements(place_uid TEXT,element_id TEXT); CREATE TABLE lines(place_uid TEXT,line_number INTEGER,payload TEXT);')
        db.execute("INSERT INTO place_reads VALUES('margin|')")
        db.execute("INSERT INTO meta VALUES('generation','first')")
        db.execute("INSERT INTO place_elements VALUES('margin|','element')")
        line = dict(id='line', reading=dict(text='Synthetic lantern', x=0, y=0, width=20, height=20), elementIDs=['element'], pieceUIDs=['piece'])
        db.execute('INSERT INTO lines VALUES(?,?,?)', ('margin|', 0, json.dumps(line))); db.commit()
        first = handwriting.read(home, 'lantern', where='Example', facet='Margins')
        self.assertEqual(first['total'], 1)
        self.assertEqual(first['generation'], 'first')
        db.execute("UPDATE meta SET value='second' WHERE key='generation'"); db.commit(); db.close()
        self.assertEqual(handwriting.read(home)['generation'], 'second')
        study['writing_changes'] = [dict(id='erase', action='remove', element_ids=['element'])]
        native.write_book_study(home, study)
        erased = handwriting.read(home, 'lantern')
        self.assertEqual(erased['total'], 0)
        self.assertEqual(erased['state'], 'incomplete')
        (home / 'writing_leaves.json').unlink()
        self.assertEqual(handwriting.read(home)['state'], 'unavailable', 'missing study metadata is not proof of zero handwriting')

    def test_handwriting_respects_ink_and_margin_room_parent_tombstones(self):
        import sqlite3
        from server import handwriting, native
        for kind in ('words', 'margin', 'room'):
            with self.subTest(kind=kind):
                home = self.root / ('n6-parent-' + kind); home.mkdir()
                study = json.loads(NATIVE.read_text())
                study['writing_pieces'] = [dict(id='p', place_kind=kind, place_id='parent', resource='NASB95', book='Example', chapter=1,
                    start=2, elements=[dict(id='element', kind='stroke', body=dict(points=[[0, 0, 0.5], [20, 20, 0.5]], size=3))])]
                study['writing_changes'] = []; study['writing_leaves'] = []
                parent = dict(id='parent', book='Example', chapter=1, start=2, removed_at=None)
                study['scripture_ink'] = dict(inks=[parent] if kind == 'words' else [])
                study['page_writing'] = dict(writing=[parent] if kind != 'words' else [])
                native.write_book_study(home, study)
                folder = home / 'Handwriting'; folder.mkdir()
                db = sqlite3.connect(folder / 'pieces.sqlite3')
                db.executescript('CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT); CREATE TABLE place_reads(place_uid TEXT); CREATE TABLE place_elements(place_uid TEXT,element_id TEXT); CREATE TABLE lines(place_uid TEXT,line_number INTEGER,payload TEXT);')
                place = 'words|NASB95|Example|1|2' if kind == 'words' else 'parent|'
                db.execute('INSERT INTO place_reads VALUES(?)', (place,)); db.execute('INSERT INTO place_elements VALUES(?,?)', (place, 'element'))
                line = dict(id='line', reading=dict(text='Synthetic lantern', x=0,y=0,width=20,height=20), elementIDs=['element'], pieceUIDs=['p'])
                db.execute('INSERT INTO lines VALUES(?,?,?)', (place, 0, json.dumps(line))); db.commit(); db.close()
                self.assertEqual(handwriting.read(home, 'lantern')['total'], 1)
                parent['removed_at'] = '2026-10-30T00:00:00Z'; native.write_book_study(home, study)
                self.assertEqual(handwriting.read(home, 'lantern')['total'], 0, 'cached words cannot outlive their parent')
                parent['removed_at'] = None; native.write_book_study(home, study)
                self.assertEqual(handwriting.read(home, 'lantern')['total'], 1)

    def test_handwriting_reads_a_moved_sermon_page_and_hides_it_in_the_trash(self):
        import sqlite3
        from server import booknotes, handwriting, leaves, native
        drawing, note_id, session = '0a0a0a0a-0000-4000-8000-00000000000d', 'n6-sermon-page', 'n6-sermon'
        page = leaves._stored_page(note_id, drawing, True)
        variants = {'live': (None, None), 'page in the Trash': ('2026-10-30T00:00:00Z', None), 'sermon in the Trash': (None, '2026-10-30T00:00:00Z')}
        for name, (page_trashed, sermon_trashed) in variants.items():
            with self.subTest(name):
                home = self.root / ('n6-sermon-' + name.replace(' ', '-')); home.mkdir()
                study = json.loads(NATIVE.read_text())
                leaf = dict(id='leaf/' + leaves._uid([session]), kind='sermon', session_id=session, resource='NASB95', book='Example', chapter=1, after_verse=2, removed_at=None)
                study['writing_leaves'] = [leaf]
                study['writing_pieces'] = [dict(id='p', place_kind='sermon', place_id=leaf['id'], page_id=page, session_id=session, note_id=note_id,
                    space='drawing-1000', resource='NASB95', book='Example', chapter=1, start=2,
                    elements=[dict(id='element', kind='stroke', body=dict(points=[[0, 0, 0.5], [20, 20, 0.5]], size=3))])]
                study['writing_changes'] = []
                study['drawings'] = [dict(id=drawing, data=json.dumps(dict(v=1, height=300, paper='plain', strokes=[])))]
                study['sermon_study'] = dict(sermons=[dict(id=session, deleted_at=sermon_trashed)],
                    notes=[dict(id=note_id, resource='session:' + session, deleted_at=page_trashed)],
                    revisions=[dict(id='r', note_id=note_id, body='![Drawing](drawing:%s)' % drawing, created_at='2026-10-29T00:00:00Z')])
                native.write_book_study(home, study)
                (home / booknotes.HANDWRITING).write_text(json.dumps(dict(read={}, corrections=[
                    dict(id='c', drawing_id=drawing, text='Synthetic lantern', created_at='2026-10-29T00:00:00Z')])))
                folder = home / 'Handwriting'; folder.mkdir()
                db = sqlite3.connect(folder / 'pieces.sqlite3')
                db.executescript('CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT); CREATE TABLE place_reads(place_uid TEXT); CREATE TABLE place_elements(place_uid TEXT,element_id TEXT); CREATE TABLE lines(place_uid TEXT,line_number INTEGER,payload TEXT);')
                place = leaf['id'] + '|' + page
                db.execute('INSERT INTO place_reads VALUES(?)', (place,)); db.execute('INSERT INTO place_elements VALUES(?,?)', (place, 'element'))
                line = dict(id='line', reading=dict(text='Recognized telescope', x=0, y=0, width=20, height=20), elementIDs=['element'], pieceUIDs=['p'])
                db.execute('INSERT INTO lines VALUES(?,?,?)', (place, 0, json.dumps(line))); db.commit(); db.close()
                found = handwriting.read(home, 'lantern')
                if name == 'live':
                    self.assertEqual(found['total'], 1, 'the page keeps its correction at the page it became')
                    self.assertTrue(found['hits'][0]['corrected'])
                    self.assertEqual(found['hits'][0]['kind'], 'Sermons')
                else:
                    self.assertEqual(handwriting.read(home)['total'], 0)

    def test_piece_corrections_do_not_become_empty_drawing_corrections(self):
        from server import booknotes
        home = self.root / 'n6-corrections'; home.mkdir()
        (home / booknotes.HANDWRITING).write_text(json.dumps(dict(read={'old': 'Recognized'}, corrections=[
            dict(id='p', piece_id='piece', drawing_id='', text='Piece words', created_at='2026-10-30T00:00:00Z'),
            dict(id='d', drawing_id='old', text='Drawing words', created_at='2026-10-30T00:00:00Z')])))
        self.assertEqual(booknotes.handwriting(home), {'old': ('Drawing words', True)})

    def test_web_restore_ignores_native_reference_answers(self):
        study = json.loads(NATIVE.read_text())
        study['reference_choices'] = [dict(id='answer', piece_id='fixture-leaf-piece', reference='Leviticus 11:44', element_ids=['element'], action='notReference')]
        restore_study(self.db, study)
        self.assertNotIn('reference_choices', export_study(self.db))

    def test_book_outline_survives_the_web_restore_and_reaches_wol(self):
        """Lane w1-bookpage: the archive's `book_outline` (every version of a book's outline) is left alone by
        the web restore, and native.write_book_study hands it to `wol book-outline` unchanged."""
        import tempfile
        from server import book_outline, native
        archive = json.loads(NATIVE.read_text())
        rows = archive['book_outline']
        self.assertTrue(any(r['removed'] for r in rows) and any(r['by_claude'] for r in rows))
        restore_study(self.db, archive)
        self.assertNotIn('book_outline', export_study(self.db))
        self.assertEqual(json.loads(NATIVE.read_text())['book_outline'], rows, 'the restore changed nothing in it')
        with tempfile.TemporaryDirectory() as tmp:
            native.write_book_study(Path(tmp), archive)
            self.assertEqual(book_outline.load(tmp), rows)
            o = book_outline.outline(book_outline.load(tmp), 'Example')
            self.assertEqual(o['removed'], ['Example|paragraph|1|2'])
            self.assertEqual([d['title'] for d in o['divisions']], ['A made-up division'])

    def test_writing_rows_keep_nine_fractional_digits_in_the_native_fixture(self):
        archive = json.loads(NATIVE.read_text())
        book = archive.get('book_study') or {}
        rows = archive['writing_pieces'] + archive['writing_changes'] + book.get('pieces', []) + book.get('piece_changes', [])
        self.assertTrue(rows)
        for row in rows:
            self.assertRegex(row['created_at'], r'\.\d{9}Z$', row['id'])

    def test_n4_scroll_occurrences_session_pages_and_leaf_identity_roundtrip_contract(self):
        archive = json.loads(NATIVE.read_text())
        drop = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-sermon-drop')
        piece = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-sermon-leaf-piece')
        leaf = next(l for l in archive['writing_leaves'] if l['id'] == piece['place_id'])
        expected = hashlib.sha256(chr(1).join([drop['session_id'], 'NASB95', 'Example', '1', '2']).encode()).hexdigest()
        self.assertEqual(leaf['id'], 'leaf/' + expected)
        self.assertEqual(drop['place_kind'], 'scroll')
        self.assertEqual(drop['elements'][0]['kind'], 'verse')
        self.assertEqual(piece['session_id'], drop['session_id'])
        self.assertEqual(piece['page_id'], drop['id'])
        self.assertEqual(piece['page_geometry'], dict(width=1000, height=300, paper='plain'))
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('writing_leaves', restored)
        self.assertNotIn('writing_pieces', restored)

    def test_web_restore_ignores_recordings_and_immutable_listening_spans(self):
        archive = json.loads(NATIVE.read_text())
        # StudyExportTests generates both families in the native fixture, including removals.
        self.assertTrue(archive['sermon_recordings'])
        self.assertEqual(len(archive['listening_spans']), 2)
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('sermon_recordings', restored)
        self.assertNotIn('listening_spans', restored)

    def test_combined_main_and_leaf_archive_keeps_meanings_schema_and_all_leaf_fields(self):
        archive = json.loads(NATIVE.read_text())
        self.assertEqual(len(archive['meaning_versions']), 2)
        self.assertTrue(archive['feature_use']); self.assertTrue(archive['feature_use_started'])
        self.assertTrue(any(n.get('end_chapter') for n in archive['notes']))
        self.assertTrue(any(n['resource'].startswith('thought:') for n in archive['book_study']['notes']))
        for section in (archive, archive['book_study'], archive['sermon_study']):
            for note in section['notes']:
                for key in ('state_version','state_changed_at','state_change_id','state_deleted'):
                    self.assertIn(key,note)
        for flag in archive['question_study']['questions']:
            for key in ('leaf_id','page_id','element_ids_json'):
                self.assertIn(key,flag)
        rows = archive['question_study']['questions']
        self.assertEqual(rows, sorted(rows, key=lambda r:(r['created_at'],r['id'])))
        # (A journal day's own page, lane journal, is JournalFixtureTests' below.)
        from server import journal
        self.assertEqual({p['page_id'] for p in archive['writing_pieces'] if p['place_kind']=='leaf' and not journal.is_journal(p.get('session_id'))},
                         {'fixture-leaf-page','fixture-leaf-continuation','fixture-leaf-tall-page','fixture-sermon-drop'})

    def test_question_fixture_keeps_legacy_ink_before_unowned_leaf_flags(self):
        archive = json.loads(NATIVE.read_text())
        flags = archive['question_study']['questions']
        ink = next(q for q in flags if q['kind'] == 'ink')
        self.assertEqual(ink['drawing_id'], archive['drawings'][0]['id'])
        self.assertEqual(ink['note_id'], archive['notes'][0]['id'])
        leaf = next(q for q in flags if q['id'] == 'fixture-leaf-question')
        self.assertEqual(leaf['leaf_id'], 'fixture-leaf')
        self.assertEqual(leaf['page_id'], 'fixture-leaf-page')
        self.assertGreater(leaf['created_at'], max(q['created_at'] for q in flags if not q.get('leaf_id')))

    def test_fixture_keeps_n2_sections_and_n3_leaf_rows_together(self):
        archive = json.loads(NATIVE.read_text())
        self.assertEqual(len(archive['studied_words']), 1)
        self.assertEqual(len(archive['reading_plan_skips']), 1)
        self.assertIn('page_photos', archive)
        self.assertIn('removed_highlight_items', archive['book_study'])
        # A journal day's own leaf and pieces (lane journal, JournalFixtureTests below) are counted there, not here.
        from server import journal
        self.assertEqual(len([l for l in archive['writing_leaves'] if not journal.is_journal(l.get('session_id'))]), 2)
        self.assertEqual(len([p for p in archive['writing_pieces'] if p['place_kind'] == 'leaf' and not journal.is_journal(p.get('session_id'))]),
                         4)  # with lane tall-pages' tall page
        note = archive['notes'][0]['id']; drawing = archive['drawings'][0]['id']
        for flag in archive['question_study']['questions']:
            for field in ('leaf_id', 'page_id', 'element_ids_json'): self.assertIn(field, flag)
            if not flag.get('leaf_id'):
                self.assertEqual(flag['note_id'], note)
                if flag['kind'] == 'ink': self.assertEqual(flag['drawing_id'], drawing)
        restore_study(self.db, archive)

    def test_cropped_photos_in_drawings_and_leaves_restore(self):
        # Lane photo-crop: a photo's crop (a Rectangle's four corners, a Freehand loop) on the
        # drawing's boxes and on an N3 leaf's element, after the photo's uid.
        archive = json.loads(NATIVE.read_text())
        texts = json.loads(archive['drawings'][0]['data'])['texts']
        self.assertEqual([t['crop'] for t in texts], [[0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.8],
                                                       [0.2, 0.2, 0.8, 0.25, 0.85, 0.7, 0.5, 0.9, 0.15, 0.6]])
        self.assertTrue(all(list(t)[-2:] == ['photo', 'crop'] for t in texts))
        self.assertEqual(len(archive['page_photos']), 1)
        piece = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-leaf-piece')
        photo = next(e for e in piece['elements'] if e['id'] == 'fixture-leaf-photo')
        self.assertEqual(photo['body']['crop'][:4], [0.2, 0.2, 0.8, 0.25])
        restore_study(self.db, archive)

    def test_leaf_sections_pages_and_flag_pointers_survive_native_archive(self):
        study = json.loads(NATIVE.read_text())
        self.assertEqual(study['writing_leaves'][0]['id'], 'fixture-leaf')
        self.assertIn('leaves', study['book_study'])
        piece = next(p for p in study['writing_pieces'] if p['id'] == 'fixture-leaf-piece')
        self.assertEqual(piece['page_id'], 'fixture-leaf-page')
        self.assertEqual(piece['space'], 'drawing-1000')
        self.assertEqual(piece['page_geometry'], dict(width=1300, height=700, paper='grid'))
        flag = next(q for q in study['question_study']['questions'] if q.get('leaf_id'))
        self.assertEqual(flag['page_id'], piece['page_id'])
        self.assertEqual(json.loads(flag['element_ids_json']), [piece['elements'][0]['id']])
        self.assertEqual(piece['elements'][0]['body']['points'][-1][0], 1250)
        # The Python restore ignores the extra native keys, preserving frozen drawing links.
        restore_study(self.db, study)

    def test_native_fixture_carries_continuation_geometry_and_web_restore_ignores_it(self):
        archive = json.loads(NATIVE.read_text())
        piece = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-leaf-continuation-piece')
        self.assertEqual(piece['page_geometry'], dict(width=1300, height=150, paper='grid', continuationOf='fixture-leaf-page'))
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('page_geometry', json.dumps(restored))
        self.assertNotIn('continuationOf', json.dumps(restored))
        self.assertEqual(restored['drawings'][0]['data'], archive['drawings'][0]['data'])

    def test_native_fixture_carries_a_page_grown_past_the_old_height_and_web_restore_takes_it(self):
        # Lane tall-pages: a leaf page 12000 units tall with a stroke at y 8000 (the tallest page was
        # 6000 before). The archive carries its geometry as stored; the Python reader takes it as a
        # tall page; the web app's restore takes the archive.
        from server import leaves, native
        archive = json.loads(NATIVE.read_text())
        piece = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-leaf-tall-piece')
        self.assertEqual(piece['page_id'], 'fixture-leaf-tall-page')
        self.assertEqual(piece['page_geometry'], dict(width=1300, height=12000, paper='grid'))
        self.assertEqual(piece['elements'][0]['body']['points'], [[100, 8000, 0.5], [200, 8040, 0.5]])
        self.assertTrue(leaves._geometry_supported(piece))
        home = self.root / 'tall-reader'
        home.mkdir()
        native.write_book_study(home, dict(writing_leaves=[l for l in archive['writing_leaves'] if l['id'] == piece['place_id']],
                                           writing_pieces=[piece]))
        page = leaves.read(home)[0]['pages'][0]
        self.assertEqual((page['id'], page['height'], page['width']), ('fixture-leaf-tall-page', 12000, 1300))
        self.assertEqual(page['bounds'][3], 8042)
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('page_geometry', json.dumps(restored))
        self.assertEqual(restored['drawings'][0]['data'], archive['drawings'][0]['data'])

    def test_web_restore_ignores_native_page_geometry_and_keeps_frozen_drawings(self):
        archive = json.loads(NATIVE.read_text())
        piece = next(p for p in archive['writing_pieces'] if p['id'] == 'fixture-leaf-piece')
        self.assertEqual(piece['page_geometry'], dict(width=1300, height=700, paper='grid'))
        restore_study(self.db, archive)
        before = export_study(self.db)
        # This native-only section is not parsed as web drawing geometry, even when a newer
        # native build adds a geometry shape this web restore could not understand.
        piece['page_geometry'] = dict(width='future', height=None, paper='future-paper', opaque=[1, 2])
        other = fixture.connect(self.root / 'geometry-ignored')
        try:
            fixture.import_source(other, self.source)
            restore_study(other, archive)
            after = export_study(other)
        finally:
            other.close()
        before.pop('exported_at'); after.pop('exported_at')
        self.assertEqual(after, before)
        self.assertEqual(after['drawings'][0]['data'], archive['drawings'][0]['data'])
        self.assertNotIn('writing_pieces', after)
        self.assertNotIn('page_geometry', json.dumps(after))

    def test_sermon_citation_time_reaches_python_reader_and_legacy_stays_unknown(self):
        from server import sermon_record
        archive = json.loads(NATIVE.read_text())
        data = archive['sermon_study']
        sermon = data['sermons'][0]
        self.assertEqual(sermon_record.summary(data, sermon)['citations'][0]['cited_at'], '2026-10-04T10:42:00.000Z')
        del data['passages'][0]['cited_at']
        self.assertIsNone(sermon_record.summary(data, sermon)['citations'][0]['cited_at'])
        restore_study(self.db, archive)  # additional optional sermon metadata is accepted

    def test_schema_wave_cross_chapter_archive_is_accepted_by_web_restore(self):
        from tests.schema_wave_fixture import cross_chapter
        from server.store import import_source
        archive = cross_chapter(self)
        import_source(self.db, self.source)
        restore_study(self.db, archive)
        note = export_study(self.db)['notes'][0]
        self.assertEqual((note['chapter'], note['start'], note['end']), (1, 4, 4))
        self.assertEqual(note['quote'], 'Grace and gracious words.')

    def test_schema_wave_no_passage_filing_review_and_drafts_stay_out_of_bible_restore(self):
        from tests.schema_wave_fixture import no_passage, cached
        from server import cli
        archive = no_passage(self)
        restore_study(self.db, archive)
        self.assertEqual(export_study(self.db)['notes'], [])
        home = cached(self, archive)
        from server.store import connect
        with connect(home) as db:
            payload = cli.with_books(db, home)
        capture = next(n for n in payload['notes'] if n['id'] == 'capture')
        self.assertEqual(capture['resource'], 'thought:capture')
        self.assertEqual(capture['body'], 'Patience while waiting')
        self.assertTrue(capture['tag_ids'])
        books = json.loads((home / 'book_study.json').read_text())
        self.assertEqual({d['status'] for d in books['drafts']}, {'pending', 'accepted'})
        self.assertEqual(books['review_items'][0]['item_id'], 'capture')

    def test_schema_wave_feature_use_is_ignored_by_web_restore(self):
        archive = json.loads(NATIVE.read_text())
        archive['feature_use'] = [{'id': 'compare.translations|d|2026-W44', 'feature_id': 'compare.translations',
                                   'device_id': 'd', 'device_kind': 'mac', 'bucket': '2026-W44', 'count': 3,
                                   'updated_at': '2026-10-29T12:00:00Z'}]
        restore_study(self.db, archive)
        self.assertEqual(len(export_study(self.db)['notes']), len(archive['notes']))

    def test_ordered_note_restore_metadata_is_accepted_without_reviving_a_removal(self):
        from tests.schema_wave_fixture import cached
        archive = json.loads(NATIVE.read_text())
        for section in (archive, archive['book_study'], archive['sermon_study']):
            for note in section['notes']:
                note.update(state_version=2, state_changed_at='2026-10-29T12:02:00Z', state_change_id='restore', state_deleted=False)
        archive['notes'][0]['deleted_at'] = None
        restore_study(self.db, archive)
        restored = next(n for n in export_study(self.db)['notes'] if n['id'] == archive['notes'][0]['id'])
        self.assertIsNone(restored['deleted_at'])
        home = cached(self, archive)
        books = json.loads((home / 'book_study.json').read_text())
        self.assertTrue(all(n['state_version'] == 2 and n['state_change_id'] == 'restore'
                            and n['state_deleted'] is False for n in books['notes']))

    def test_golden_native_export_includes_all_three_schema_wave_shapes(self):
        archive = json.loads(NATIVE.read_text())
        self.assertTrue(any(n.get('end_chapter') for n in archive['notes']))
        books = archive['book_study']
        self.assertTrue(any(n['resource'].startswith('thought:') for n in books['notes']))
        self.assertEqual({d['status'] for d in books.get('drafts', []) if d['resource'].startswith('thought:')}, {'pending', 'accepted'})
        self.assertTrue(archive.get('feature_use'))

    def test_commentary_templates_ride_in_the_native_fixture_and_web_restore_takes_it(self):
        # Lane Commentary templates (decision 263): Your order with the other works in his order, and a
        # removed template, one row per uid; the web store has no place for them and passes over them.
        archive = json.loads(NATIVE.read_text())
        orders = {row['id']: row for row in archive['commentary_order']['orders']}
        self.assertEqual(orders['mine']['works'], ['fixture-work-a'])
        self.assertEqual(orders['mine']['others'], ['fixture-work-c', 'fixture-work-b'])
        self.assertIsNone(orders['mine']['deleted_at'])
        self.assertEqual(orders['fixture-template']['name'], 'Gospels')
        self.assertIsNotNone(orders['fixture-template']['deleted_at'], 'a removed template goes out removed')
        restore_study(self.db, archive)
        self.assertEqual(len(export_study(self.db)['notes']), len(archive['notes']))

    def test_native_export_restores_into_the_web_store(self):
        archive = json.loads(NATIVE.read_text())
        # The note's title (the Mac app's, idea 6) is in the archive; the web store has no place for
        # it, and its restore passes over the key rather than refusing the archive.
        self.assertEqual(archive['notes'][0]['title'], 'Named natively')
        self.assertEqual(len(archive['note_attachments']), 1)
        self.assertEqual((archive['note_attachments'][0]['note_id'], archive['note_attachments'][0]['resource'],
                          archive['note_attachments'][0]['start']), (archive['notes'][0]['id'], 'NASB95', 4))
        self.assertEqual((archive['note_attachments'][0]['context_before'], archive['note_attachments'][0]['context_after']), ('', ''))
        self.assertEqual(archive['note_attachments'][0]['state_version'], 0)
        # The highlight went into the note as its title (the Mac app's note layer); the web store
        # has no place for either key, and its restore passes over them.
        self.assertEqual((archive['highlights'][0]['note_uid'], archive['highlights'][0]['role']), (archive['notes'][0]['id'], 'title'))
        workflows = archive['study_workflows']
        self.assertEqual(workflows['runs'][0]['title'], 'Reading natively')
        self.assertEqual(workflows['runs'][0]['current_step_id'], 'first-readers')
        self.assertEqual(workflows['answers'][0]['note_id'], archive['notes'][0]['id'])
        self.assertTrue(workflows['answers'][1]['skipped'])
        self.assertEqual(archive['clippings']['collections'][0]['title'], 'Invented research')
        self.assertEqual(archive['clippings']['cards'][0]['source']['resource'], 'library:invented')
        self.assertEqual(archive['clippings']['comments'][0]['comment'], 'My comment')
        card_id = archive['clippings']['cards'][0]['id']
        self.assertEqual(card_id, 'native-clipping~b2c9e9daa1bb8b957ac79a1bacb1f055677613ba1f0f98ab51333b1310c8ac11')
        self.assertEqual(archive['clippings']['comments'][0]['clipping_id'], card_id)
        from server.native import write_book_study
        from server import clippings
        write_book_study(self.root / 'data', archive)
        self.assertEqual(clippings.listing(self.root / 'data', 'native-clippings')['cards'][0]['excerpt'], 'Made-up research excerpt')
        # A made-up book read and marked Finished (lane Lib): its place carries finished_at and
        # reopened_at, and `wol` (status, library) reads it as Finished.
        # A plan read on Mon, Wed and Fri with Monday 5 October skipped (lane Plan reading days): the
        # schedule beside the copy, as `wol plans` reads it.
        schedule = json.loads((self.root / 'data' / 'reading_schedule.json').read_text())
        weekday = next(p for p in archive['reading_plans'] if p.get('reading_days'))
        self.assertEqual(schedule['plans'][weekday['id']], {'reading_days': 'mon,wed,fri', 'reading_days_from': '2026-10-04'})
        self.assertEqual([(s['plan_id'], s['day'], s['removed_at']) for s in schedule['skips']], [(weekday['id'], '2026-10-05', None)])
        from server import daily
        from server.store import connect
        self.assertEqual(daily.schedules(connect(self.root / 'data'))[weekday['id']].skipped, {'2026-10-05'})
        from server import booknotes
        # A made-up scanned book's page rides along as its reading place (lane BOOK, W1-29).
        self.assertEqual([(p['book'], p['reopened_at'], booknotes.is_finished(p)) for p in archive['book_study']['places']],
                         [('book:made-up', None, True), ('facsimile:made-up-scan', None, False)])
        self.assertEqual([(p['resource'], p['finished']) for p in booknotes.places(self.root / 'data')],
                         [('book:made-up', True), ('facsimile:made-up-scan', False)])
        self.assertEqual(booknotes.places(self.root / 'data')[1]['page'], 'p. 40')
        # ModelTests makes this fixture after inserting physical duplicates of all three models.
        for key in ('collections', 'cards', 'comments'):
            self.assertEqual(len(archive['clippings'][key]), 1)
        self.assertEqual({v['introduction'] for v in archive['clippings']['collections'][0]['versions']}, {'My introduction', 'My earlier introduction'})
        from server import cli
        from types import SimpleNamespace
        result = cli.cmd_clippings(self.db, SimpleNamespace(collection='native-clippings', include_removed=False, limit=100, offset=0), self.root / 'data')
        self.assertEqual(result['total'], 1)
        self.assertEqual(result['cards'][0]['comment_versions'][0]['comment'], 'My comment')
        self.assertEqual(len(result['collection']['versions']), 2)
        restore_study(self.db, archive)
        study = export_study(self.db)
        self.assertNotIn("clippings", study)  # the web restore accepts this private native section
        self.assertEqual(len(study['notes']), 2)
        note = study['notes'][0]
        self.assertEqual((note['quote'], note['start_offset'], note['end_offset']), ('phrase', 6, 12))
        current = next(r for r in study['revisions'] if r['id'] == note['revision'])
        self.assertTrue(current['body'].startswith('Written natively, then edited'))
        self.assertEqual(study['drawings'][0]['data'], archive['drawings'][0]['data'])
        self.assertEqual(study['highlights'][0]['style'], 'box')
        # Made with a saved style: the style restores, and the mark keeps its name.
        self.assertEqual([(s['name'], s['palette'], s['color'], s['style']) for s in study['style_presets']], [('Promise', 'Native', 'blue', 'box')])
        self.assertEqual((study['highlights'][0]['preset_id'], study['highlights'][0]['preset_name']), (study['style_presets'][0]['id'], 'Promise'))
        self.assertEqual([n['name'] for n in study['notebooks']], ['Native study'])
        self.assertEqual([t['name'] for t in study['tags']], ['native'])
        self.assertEqual(study['bookmarks'][0]['label'], 'Grace')
        # Daily study written natively (archive 8) restores too, checked against the source.
        self.assertEqual(study['notebooks'][0]['description'], 'Written natively')
        self.assertEqual((study['review_items'][0]['item_id'], study['review_items'][0]['interval_days']), (note['id'], 14))
        self.assertEqual([(r['book'], r['chapter'], r['read_on']) for r in study['reading_log']], [('Example', 1, '2026-10-04')])
        plans = {p['kind']: p for p in study['reading_plans']}
        self.assertEqual((plans['custom']['name'], json.loads(plans['custom']['tracks'])), ('Example in 7 days', [['Example']]))
        self.assertEqual(json.loads(plans['mcheyne']['tracks']), [['Example 1'], [], ['Example 1:2-4']])  # a calendar's days
        self.assertEqual((study['memory_verses'][0]['start'], study['memory_verses'][0]['end']), (1, 2))
        self.assertEqual(study['passage_links'][0]['note'], 'Grace again')
        # Drafts from Claude kept in the native study: one waiting (its words checked against the
        # source), one dismissed edit of the note.
        drafts = {d['id']: d for d in study['drafts']}
        self.assertEqual((drafts['draft-waiting']['status'], drafts['draft-waiting']['quote']), ('pending', 'grace'))
        self.assertEqual((drafts['draft-dismissed']['kind'], drafts['draft-dismissed']['note_id']), ('note-edit', note['id']))
        # A topic study made natively: its passage and note, in order.
        self.assertEqual([s['title'] for s in study['topic_studies']], ['Grace natively'])
        self.assertEqual([(i['kind'], i['position']) for i in study['topic_study_items']], [('passage', 0), ('note', 1)])
        self.assertEqual(json.loads(study['topic_study_items'][1]['locator'])['note_id'], note['id'])
        # Its summary and headings (lane w1-doctrine) ride in the study's own row; the web restore passes over them.
        self.assertEqual(archive['topic_studies'][0]['summary'], 'Written last, natively.')
        self.assertNotIn('summary', study['topic_studies'][0])
        self.assertEqual([(h['title'], h['items'], h['removed_at'] is None) for h in archive['topic_studies'][0]['headings']],
                         [('Given natively', ['passage:Example|1|2|2'], True), ('Removed natively', [], False)])
        # A saved filter made natively, its definition accepted by the web app's check.
        self.assertEqual([f['name'] for f in study['saved_filters']], ['Written natively'])
        self.assertEqual(json.loads(study['saved_filters'][0]['definition']),
                         {'book': 'Example', 'content': 'mixed', 'dates': {'field': 'edited', 'preset': '7d'}, 'query': 'natively', 'sort': 'canon',
                          'view': 'Notes'})
        # A sermon heard (decision 51) travels in sermon_study, which the web app's restore leaves alone:
        # its page (no Scripture words) is not among the Bible's notes, and nothing was refused.
        # (A journal day is a row of sermon_study.sermons too, lane journal: never one of the sermons heard.)
        from server import journal, sermon_record
        sermons = archive['sermon_study']
        heard = sermon_record.rows(sermons)
        self.assertEqual([s['title'] for s in heard], ['Grace heard'])
        self.assertEqual([n['resource'] for n in sermons['notes']], ['session:' + heard[0]['id']])
        self.assertNotIn(sermons['notes'][0]['id'], {n['id'] for n in study['notes']})
        self.assertEqual({(e['part'], e['note_id'] == note['id']) for e in sermons['entries']}, {('capture', False), ('study', True)})
        self.assertEqual([p['reference'] for p in sermons['passages'] if not journal.is_journal(p['sermon_id'])], ['Example 1:4'])
        # The church's outlines kept with it (lane H: pasted words, and a made-up PDF as base64) and a
        # page template he changed travel there too; nothing of them is in the web app's study.
        self.assertEqual([(o['kind'], o['name']) for o in sermons['outlines']], [('text', 'Bulletin outline'), ('file', 'Made-up handout')])
        self.assertEqual(sermons['outlines'][0]['text'], 'I. The Shepherd seeks\nII. The sheep is found')
        pdf = base64.b64decode(sermons['outlines'][1]['data'])
        self.assertTrue(pdf.startswith(b'%PDF'))
        self.assertEqual(hashlib.sha256(pdf).hexdigest(), sermons['outlines'][1]['sha256'])
        self.assertEqual([(t['name'], t['built_in'], t['headings']) for t in sermons['templates']], [('Outline', 'outline', ['Text', 'Points'])])
        self.assertNotIn('outlines', study)
        # Pen sets and study arrangements (lane E) travel in study_setups, which the web app's restore
        # leaves alone: each with its contents as JSON, removed ones kept with deleted_at.
        setups = archive['study_setups']
        self.assertEqual(setups['version'], 1)
        self.assertEqual([s['name'] for s in setups['pen_sets']], ['Sermon pens'])
        self.assertEqual(json.loads(setups['pen_sets'][0]['pens'])['pen']['colors'], ['ink', '#1e40af'])
        self.assertEqual([a['name'] for a in setups['arrangements']], ['Henry beside'])
        self.assertEqual(json.loads(setups['arrangements'][0]['setup'])['beside'], ['matthew-henry'])
        self.assertNotIn('study_setups', study)
        # Questions (decision 59) and prayers travel in question_study, which the restore leaves
        # alone too: a question flagged on the note's handwriting and a typed "?" line answered; a
        # prayer marked on the handwriting and a typed "Prayer:" line answered, each with its purpose.
        questions = [q for q in archive['question_study']['questions'] if not q.get('leaf_id')]
        self.assertEqual(sorted((q['purpose'], q['kind']) for q in questions),
                         [('prayer', 'ink'), ('prayer', 'typed'), ('question', 'ink'), ('question', 'typed')])
        self.assertEqual({q['note_id'] for q in questions}, {note['id']})
        self.assertEqual({q['drawing_id'] for q in questions if q['kind'] == 'ink'}, {archive['drawings'][0]['id']})
        self.assertIn('Prayer: That Sam would trust Him', current['body'])
        # Ink on the words (decision 59) in scripture_ink: anchored as a highlight is, never one of them.
        self.assertEqual([(i['book'], i['start'], i['quote']) for i in archive['scripture_ink']['inks']], [('Example', 1, 'phrase')])
        # Writing on the page (lane 4) in page_writing, which the web restore passes over.
        self.assertEqual([(w['place'], w['start'], w['keep'], w['text']) for w in archive['page_writing']['writing']],
                         [('room', 1, True, None), ('margin', 2, False, 'Grace upon grace')])
        # Every earlier version of the writing goes with it (decision 111; lane ni-fixes, W1-01): the
        # room's, from a line written and erased, which `wol writing` counts.
        room = archive['page_writing']['writing'][0]
        self.assertEqual([(e['writing_id'], len(json.loads(e['drawing'])['strokes'])) for e in archive['page_writing']['earlier']],
                         [(room['id'], 2)])
        self.assertTrue(all(e['id'] and e['drawing_id'] and e['kept_at'] for e in archive['page_writing']['earlier']))
        from server import page_writing
        (self.root / 'data').mkdir(exist_ok=True)
        (self.root / 'data' / page_writing.FILE).write_text(json.dumps(archive['page_writing']))
        self.assertEqual({w['id']: w['earlier_versions'] for w in page_writing.writing(self.root / 'data')}[room['id']], 1)
        self.assertNotIn('page_writing', study)
        self.assertEqual(len(study['highlights']), 1)
        write_archive(self.db, self.root / 'data/Archive')
        self.assertEqual(len(list((self.root / 'data/Archive/Drawings').glob('*.svg'))), 1)

    def test_revisions_carry_their_merges_and_the_web_restore_passes_over_them(self):
        """The Mac app's archive says which heads each revision merged (a conflict resolved,
        wol-1005-export-merges); the web store keeps no merges and takes the archive anyway."""
        archive = json.loads(NATIVE.read_text())
        self.assertTrue(archive['revisions'])
        self.assertTrue(all(r['merges'] == [] for r in archive['revisions'] + archive['sermon_study']['revisions']))
        current = archive['notes'][0]['revision']
        other = dict(next(r for r in archive['revisions'] if r['id'] == current), id='merged-away', body='Written on the iPad')
        archive['revisions'].append(other)
        merged = next(r for r in archive['revisions'] if r['id'] == current)
        merged['merges'] = ['merged-away']
        restore_study(self.db, archive)
        study = export_study(self.db)
        self.assertEqual(next(n['revision'] for n in study['notes']), current)
        self.assertNotIn('merges', study['revisions'][0])

    def test_topic_study_summary_and_headings_reach_wol(self):
        """The native app's summary and headings of a topic study (lane w1-doctrine) go beside the copy, and
        `wol studies` shows them: summary first, items under their headings, or in Bible order."""
        from server import studies
        from server.native import write_book_study
        archive = json.loads(NATIVE.read_text())
        home = self.root / 'outlines'
        home.mkdir()
        write_book_study(home, archive)
        study_id = archive['topic_studies'][0]['id']
        outline = studies.read_outline(home, study_id)
        self.assertEqual(outline['summary'], 'Written last, natively.')
        self.assertEqual([h['title'] for h in outline['headings']], ['Given natively', 'Removed natively'])
        self.assertEqual(studies.read_outline(home, 'not-a-study'), {'summary': '', 'headings': []})
        items = [{'kind': 'passage', 'locator': {'book': 'Example', 'chapter': 1, 'start': 2, 'end': 2}, 'snapshot': {},
                  'passage': {'label': 'Example 1:2', 'verses': [{'verse': 2, 'text': 'Made-up words.'}]}},
                 {'kind': 'note', 'locator': {'note_id': 'n'}, 'snapshot': {'label': 'Example 1:1', 'body': 'Mine'}}]
        markdown = studies.markdown({'title': 'Grace natively', 'query': 'grace', 'introduction': 'Made natively.', 'items': items, **outline})
        self.assertLess(markdown.index('**Summary.** Written last, natively.'), markdown.index('Made natively.'))
        self.assertLess(markdown.index('### Your note on Example 1:1'), markdown.index('## Given natively'), 'loose items first')
        self.assertLess(markdown.index('## Given natively'), markdown.index('### Example 1:2'))
        self.assertNotIn('Removed natively', markdown)

    def test_native_cache_keeps_the_mac_apps_text_after_a_repair(self):
        """A repair of the vault's NASB95 touching a chapter the Mac app's notes are on (Codex's
        health review, 2026-10-04): the Mac app keeps that chapter as its notes found it, so `wol
        --native`'s copy takes it from the Mac app's library, and the repair everywhere else."""
        import sqlite3
        from server.native import native_home
        from server.store import parse_chapter
        native = self.root / 'Native'
        (native / 'Archive').mkdir(parents=True)
        archive = native / 'Archive/study.json'
        data = json.loads(NATIVE.read_text())
        data['notes'] = [n for n in data['notes'] if n['id'] != 'native-cross-chapter']
        data['revisions'] = [r for r in data['revisions'] if r['note_id'] != 'native-cross-chapter']
        archive.write_text(json.dumps(data))
        second = fixture.SOURCE.replace('chapter: 1', 'chapter: 2').replace('Example 1', 'Example 2')
        (self.source / 'Example 02.md').write_text(second)
        # The Mac app's library (Library.swift's tables), as it read the vault before the repair.
        library = sqlite3.connect(native / 'Library.sqlite')
        library.executescript('''CREATE TABLE chapters(resource TEXT, book TEXT, chapter INTEGER, book_order INTEGER,
                                   testament TEXT, hash TEXT, PRIMARY KEY(resource, book, chapter));
                                 CREATE TABLE verses(resource TEXT, book TEXT, chapter INTEGER, verse INTEGER, text TEXT,
                                   missing INTEGER, PRIMARY KEY(resource, book, chapter, verse));''')
        for path in sorted(self.source.glob('*.md')):
            c = parse_chapter(path)
            library.execute('INSERT INTO chapters VALUES(?,?,?,?,?,?)', ('NASB95', c['book'], c['chapter'], c['book_order'], c['testament'], c['hash']))
            library.executemany('INSERT INTO verses VALUES(?,?,?,?,?,?)', [('NASB95', c['book'], c['chapter'], v, t, m) for v, t, m in c['verses']])
        library.commit()
        library.close()
        cache, args = self.root / 'cache', dict(inbox=self.root / 'Native/Inbox', reference=self.root / 'no-reference')

        def verse(home, chapter, number):
            with sqlite3.connect(home / 'study.sqlite3') as db:
                return db.execute('SELECT c.hash, v.text FROM verses v JOIN chapters c USING(resource, book, chapter) '
                                  'WHERE v.book=? AND v.chapter=? AND v.verse=?', ('Example', chapter, number)).fetchone()

        home = native_home(archive, cache, self.source, **args)
        before = verse(home, 1, 2)
        self.assertEqual(before[0], json.loads(archive.read_text())['notes'][0]['source_hash'])
        # The repair: a verse of each chapter corrected. Chapter 1 has the Mac app's notes; chapter 2 has none.
        self.file.write_text(fixture.SOURCE.replace('Another phrase of grace.', 'Another phrase of grace, repaired.'))
        (self.source / 'Example 02.md').write_text(second.replace('Another phrase of grace.', 'Another phrase of grace, repaired.'))
        home = native_home(archive, cache, self.source, **args)  # restore_study refused the old hash here before
        self.assertEqual(verse(home, 1, 2), before, 'the chapter the notes are on, as the Mac app has it')
        self.assertEqual(verse(home, 2, 2)[1], 'Another phrase of grace, repaired.', 'the repair, where nothing is anchored')
        with sqlite3.connect(home / 'study.sqlite3') as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 1)
            self.assertEqual(db.execute("SELECT COUNT(*) FROM verse_search WHERE verse_search MATCH 'repaired' AND chapter=1").fetchone()[0], 0)
        # A foreign-text highlight stays apart from the strict SQL copy, with its original fields.
        good = archive.read_text()
        mixed = json.loads(good)
        mixed['highlights'][0]['source_hash'] = 'f' * 64
        archive.write_text(json.dumps(mixed))
        home = native_home(archive, cache, self.source, **args)
        with sqlite3.connect(home / 'study.sqlite3') as db:
            self.assertEqual(db.execute('SELECT COUNT(*) FROM marks').fetchone()[0], 0)
            self.assertEqual(db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 1)
        separate = json.loads((home / 'native_marks.json').read_text())
        self.assertEqual(separate['outside_copy'], [mixed['highlights'][0]['id']])
        self.assertEqual(separate['highlights'], mixed['highlights'])
        self.assertEqual(json.loads(archive.read_text()), mixed)
        archive.write_text(good)
        # Without the Mac app's text the copy can't be made, and says why, rather than reading other words.
        (native / 'Library.sqlite').unlink()
        archive.write_text(archive.read_text() + '\n')  # a new archive: rebuilt
        with self.assertRaisesRegex(ValueError, 'vault no longer has.*Example 1'):
            native_home(archive, cache, self.source, **args)


class UpNextArchiveTests(unittest.TestCase):
    """Up next (lane reshelving): the native archive's `up_next` rows, one per (uid, device). The web
    app's restore passes over them; the MCP/`wol` read resolves them as UpNext.swift does."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    @staticmethod
    def row(uid, device, generation, on, at='2026-11-05T12:00:00Z'):
        return dict(uid=uid, device=device, generation=generation, on_list=on, title=f'Synthetic {uid}', changed_at=at)

    def test_fixture_up_next_is_one_row_per_device_and_the_web_restore_ignores_it(self):
        archive = json.loads(NATIVE.read_text())
        rows = archive['up_next']
        self.assertTrue(rows)
        self.assertEqual(len({(r['uid'], r['device']) for r in rows}), len(rows), 'one row per (uid, device)')
        self.assertEqual({tuple(sorted(r)) for r in rows}, {('changed_at', 'device', 'generation', 'on_list', 'title', 'uid')})
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('up_next', restored)
        self.assertEqual(len(restored['notes']), len(archive['notes']))

    def test_the_read_resolves_by_generation_with_on_winning_a_tie_and_no_clock(self):
        from server import mcp
        rows = [self.row('book:x', 'mac', 2, True, '2026-11-05T13:00:00Z'), self.row('book:x', 'ipad', 3, False, '2026-11-05T11:00:00Z'),
                self.row('book:tie', 'mac', 2, True), self.row('book:tie', 'ipad', 2, False),
                self.row('book:readd', 'mac', 1, True), self.row('book:readd', 'ipad', 2, False),
                self.row('book:readd', 'mac', 3, True, '2026-11-04T00:00:00Z'),
                # Clock skewed either way: the generation still decides.
                self.row('book:skew', 'mac', 2, False, '2027-01-01T00:00:00Z'), self.row('book:skew', 'ipad', 1, True, '2020-01-01T00:00:00Z')]
        for order in (rows, list(reversed(rows))):
            result = mcp.up_next({'up_next': order})
            self.assertEqual(sorted(w['work'] for w in result['works']), ['book:readd', 'book:tie'])
            self.assertEqual(result['count'], 2)
        self.assertEqual(mcp.up_next({})['works'], [], 'an archive from before Up next')
        with self.assertRaises(ValueError):
            mcp.up_next({'up_next': [self.row('book:x', 'mac', 'two', True)]})

    def test_the_mcp_tool_and_wol_read_the_native_archive_read_only(self):
        from server import mcp, native
        archive = self.root / 'native/study.json'
        archive.parent.mkdir(parents=True, exist_ok=True)
        study = json.loads(NATIVE.read_text())
        archive.write_text(json.dumps(study))
        before = archive.read_text()
        tool = next(t for t in mcp.tool_list() if t['name'] == 'up_next')
        self.assertTrue(tool['annotations']['readOnlyHint'])
        self.assertIn('upNext {work', mcp.TOOLS['change_study'][1])
        saved_native, saved_archive = mcp.NATIVE, native.ARCHIVE
        try:
            mcp.NATIVE, native.ARCHIVE = True, archive
            result = mcp.call_tool(self.root, 'up_next', {})
        finally:
            mcp.NATIVE, native.ARCHIVE = saved_native, saved_archive
        self.assertFalse(result['isError'], result)
        self.assertEqual(result['structuredContent'], mcp.up_next(study))
        self.assertEqual(archive.read_text(), before)
        import os
        import subprocess
        env = dict(os.environ, WORDS_OF_LIFE_NATIVE_ARCHIVE=str(archive))
        env.pop('WORDS_OF_LIFE_HOME', None)
        wol = Path(__file__).parents[1] / 'scripts/wol'
        out = subprocess.run(['sh', str(wol), 'upnext', '--json'], env=env, capture_output=True, text=True, check=True).stdout
        self.assertEqual(json.loads(out), mcp.up_next(study))



class MarkedWordsFixtureTests(unittest.TestCase):
    """Words highlighted through a book (lane w1-inductive): the shared fixture carries a synthetic
    `marked_words` row (ModelTests.testExportIsTheWebArchiveFormat keeps one); the web app's restore
    passes over it and the meanings read lists it."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_fixture_marked_words_are_ignored_by_the_web_restore_and_listed_by_the_read(self):
        from server import highlight_meanings, native
        archive = json.loads(NATIVE.read_text())
        rows = archive['marked_words']
        self.assertEqual([r['id'] for r in rows], ['fixture-marked-word'])
        self.assertTrue(all(r['resource'] == 'NASB95' and r['strong'] == 'G9001' for r in rows), 'a made-up word only')
        restore_study(self.db, archive)
        restored = export_study(self.db)
        self.assertNotIn('marked_words', restored)
        self.assertEqual(len(restored['notes']), len(archive['notes']))
        home = self.root / 'meanings-home'
        home.mkdir(parents=True, exist_ok=True)
        native.write_book_study(home, archive)
        listed = highlight_meanings.listing(home)['marked_words']
        self.assertEqual([(w['id'], w['book'], w['word']) for w in listed], [('fixture-marked-word', 'Example', 'Wind')])

class JournalFixtureTests(unittest.TestCase):
    """A journal day in the shared fixture (lane journal, docs/lanes/journal.md): a row of `sermon_study.sermons`
    whose id is `journal-<day>`, its leaf in `writing_leaves`, and in `writing_pieces` the printed SWORD section
    and a stroke. ModelTests.testExportIsTheWebArchiveFormat seeds one and writes the fixture
    (TEST_RUNNER_WOL_WRITE_FIXTURE); the file is never edited by hand, so until the native suite has written it
    again the day's own test is skipped. What holds either way runs either way: the sermons heard are the
    sermons, and the web app's restore takes the archive."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def native(self, archive):
        """`wol` and the MCP tools' copy of the Mac app's archive (as tests/test_journal.py's)."""
        path = self.root / 'Native/Archive/study.json'
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(json.dumps(archive))
        for patch in [mock.patch('server.native.ARCHIVE', path), mock.patch('server.native.CACHE', self.root / 'cache'),
                      mock.patch('server.native.INBOX', self.root / 'Native/Inbox'), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)
        from server import native
        return native.native_home()

    def tool(self, name, arguments):
        from server import mcp
        mcp.NATIVE = True
        try:
            return mcp.call_tool(self.root / 'unused', name, arguments)
        finally:
            mcp.NATIVE = False

    @staticmethod
    def journal_rows(archive):
        from server import journal
        return [s for s in archive['sermon_study']['sermons'] if journal.is_journal(s['id'])]

    def test_my_sermons_lists_the_sermon_heard_and_nothing_of_a_journal(self):
        from server import journal, sermon_record
        archive = json.loads(NATIVE.read_text())
        made = [s['id'] for s in self.journal_rows(archive)]
        home = self.native(archive)
        listed = sermon_record.listing(home)
        self.assertEqual([s['title'] for s in listed], ['Grace heard'])
        self.assertFalse(any(journal.is_journal(s['id']) for s in listed + sermon_record.listing(home, trash=True)))
        self.assertEqual(sermon_record.listing(home, query='journal'), [])
        got = self.tool('my_sermons', {})
        self.assertFalse(got['isError'], got)
        self.assertEqual([s['title'] for s in got['structuredContent']['sermons']], ['Grace heard'])
        self.assertNotIn('journal-', json.dumps(got['structuredContent']), 'my_sermons names a journal day')
        # The journal's own read holds exactly the fixture's days (none, until the fixture has one), from the
        # archive and from the copy alike, and no sermon.
        days = journal.days(home)
        self.assertEqual([d['id'] for d in days], [d['id'] for d in journal.days(archive)])
        self.assertEqual(sorted(d['id'] for d in days), sorted(made))
        self.assertEqual([d['id'] for d in self.tool('journal', {})['structuredContent']['days']], [d['id'] for d in days])
        self.assertNotIn('Grace heard', json.dumps(days))
        # And the web app's restore takes the archive whatever journal it carries: sermon_study is left alone.
        restore_study(self.db, archive)
        back = export_study(self.db)
        self.assertNotIn('sermon_study', back)
        self.assertEqual(len(back['notes']), len(archive['notes']))

    def test_the_fixtures_journal_day_is_read_by_the_journal_and_is_on_no_chapter(self):
        from server import journal, leaves, sermon_record
        archive = json.loads(NATIVE.read_text())
        made = self.journal_rows(archive)
        if not made:
            self.skipTest('the fixture has no journal day yet: ModelTests.testExportIsTheWebArchiveFormat writes it '
                          '(TEST_RUNNER_WOL_WRITE_FIXTURE=tests/fixtures/native-export.json); it is never added by hand')
        self.assertEqual(len(made), 1, 'one journal day, one row for it')
        row = made[0]
        uid, day = row['id'], journal.journal_day(row['id'])
        self.assertIsNotNone(day, uid)
        # As the app keeps a day: no title, speaker, day held or main passage; begun by its first writing.
        self.assertEqual((row['title'], row['speaker'], row['held_on'], row['passage'], row['passage_book']), ('', '', None, None, ''))
        self.assertTrue(row['started_at'])
        self.assertIsNone(row['deleted_at'])

        # Read through server/journal.py: the day, its passage, its one page as the leaf reader gives it.
        found = journal.days(archive, pages=True)
        self.assertEqual([d['id'] for d in found], [uid])
        got = found[0]
        self.assertEqual((got['day'], got['title'], got['written'], got['in_trash'], got['cited']),
                         (day, journal.title(day), True, False, ['Example 1:3']))
        self.assertEqual(len(got['pages']), 1)
        page = got['pages'][0]
        self.assertEqual((page['width'], page['height'], page['paper'], page['strokes']), (1900, 6000, 'plain', 1))
        # The SWORD headings, then the FASTER Scale check-in (his own edition's page), top to bottom, each once.
        self.assertEqual(page['texts'][:5], ['Scripture', 'Wait', 'Observe', 'Request', 'Dedicate'])
        self.assertEqual(page['texts'][5:], ['FASTER Scale', 'Restoration', 'Forgetting Priorities (F)', 'Anxiety (A)', 'Speeding Up (S)',
                                             'Ticked Off (T)', 'Exhausted (E)', 'Relapsed / Moral Failure (R)', 'Today\u2019s Summary',
                                             'Double Bind I\u2019m facing', 'Commitment to Change for tomorrow', 'Who I\u2019ll reach out to'])
        self.assertEqual(page['leaf_id'], 'leaf/' + leaves._uid([uid]), "the record's own leaf")

        # Its rows: the printed section as one piece under ids made from the day, and the stroke where it was written.
        pieces = [p for p in archive['writing_pieces'] if p.get('session_id') == uid]
        self.assertEqual(len(pieces), 2)
        self.assertEqual({p['page_id'] for p in pieces}, {page['id']})
        self.assertTrue(all((p['place_kind'], p['place_id'], p['space'], p['note_id']) == ('leaf', page['leaf_id'], 'drawing-1000', None)
                            for p in pieces))
        section = next(p for p in pieces if p['id'].startswith('journal-section/'))
        self.assertEqual(section['source_record_id'], section['id'])
        self.assertEqual([(e['kind'], e['body']['text'], e['body'].get('locked', False)) for e in section['elements']],
                         [('text', word, False) for word in (
                             'Scripture', 'Wait', 'Observe', 'Request', 'Dedicate', 'FASTER Scale', 'Restoration',
                             'Forgetting Priorities (F)', 'Anxiety (A)', 'Speeding Up (S)', 'Ticked Off (T)', 'Exhausted (E)',
                             'Relapsed / Moral Failure (R)', 'Today\u2019s Summary', 'Double Bind I\u2019m facing',
                             'Commitment to Change for tomorrow', 'Who I\u2019ll reach out to')])
        self.assertTrue(all(e['id'].startswith('journal-heading/') for e in section['elements']))
        self.assertEqual(section['page_geometry'], dict(width=1900, height=6000, paper='plain'))
        written = next(p for p in pieces if p is not section)
        self.assertEqual([(e['kind'], e['body']['points']) for e in written['elements']], [('stroke', [[100, 700, 0.5], [220, 760, 0.5]])])
        for piece in pieces:
            self.assertRegex(piece['created_at'], r'\.\d{9}Z$', piece['id'])

        # On no chapter of the Bible: its leaf's row has no place, and a chapter's leaves never hold it.
        leaf = next(l for l in archive['writing_leaves'] if l['id'] == page['leaf_id'])
        self.assertEqual((leaf['kind'], leaf['session_id'], leaf['note_id'], leaf['book'], leaf['chapter'], leaf['after_verse']),
                         ('sermon', uid, None, '', 0, 0))
        self.assertIsNone(leaf['removed_at'])
        chapter = dict(resource='NASB95', book='Example', chapter=1, start=1, end=999)
        self.assertNotIn(leaf['id'], [r['id'] for r in leaves.project(archive, ref=chapter)])
        self.assertEqual([(r['book'], r['chapter'], r['after_verse']) for r in leaves.project(archive, session=uid)], [('', 0, 0)])

        # Never a sermon: not in the rows of the sermons heard, not found by its id, its day, its passage or its name.
        self.assertNotIn(uid, [s['id'] for s in sermon_record.rows(archive['sermon_study'])])
        home = self.native(archive)
        self.assertNotIn(uid, [s['id'] for s in sermon_record.listing(home)])
        self.assertEqual(sermon_record.listing(home, query='example 1:3'), [], 'a passage only the day cited finds no sermon')
        for ref in (uid, journal.title(day)):
            with self.assertRaises(ValueError, msg=ref):
                sermon_record.find(home, ref)
        self.assertTrue(self.tool('my_sermons', {'sermon': uid})['isError'])
        read = self.tool('journal', {'day': day, 'pages': True})
        self.assertFalse(read['isError'], read)
        self.assertEqual([(d['id'], d['cited'], [p['strokes'] for p in d['pages']]) for d in read['structuredContent']['days']],
                         [(uid, ['Example 1:3'], [1])])
        # The web app's restore takes it, and makes nothing of the day in the Bible's study.
        restore_study(self.db, archive)
        back = export_study(self.db)
        self.assertNotIn(uid, json.dumps(back))


if __name__ == '__main__':
    unittest.main()

    def test_web_restore_ignores_meaning_fields_and_native_reads_keep_them(self):
        # Synthetic metadata over the Swift fixture; the checked-in fixture is regenerated only by
        # StudyExportTests. This also runs before that regenerated file is available.
        from server import native, highlight_meanings
        archive = json.loads(NATIVE.read_text())
        identity = 'meaning/fixture-synthetic'
        seed = dict(id=identity + '@1', meaning_id=identity, base=None, merges=[], name='Holy', color='gold', style='fill',
                    order=0, removed=False, from_preset_id=None, created_at='2000-01-01T00:00:00Z', device='')
        archive['meaning_versions'] = [seed]
        for mark in archive['highlights'] + archive.get('book_study', {}).get('highlights', []):
            mark['meaning'] = identity
        restore_study(self.db, archive)
        native.write_book_study(self.root / 'data', archive)
        self.assertEqual(highlight_meanings.listing(self.root / 'data')['meanings'][0]['name'], 'Holy')
        # The web store's public highlight shape still ignores unknown native fields.
        restored = export_study(self.db)
        self.assertNotIn('meaning_versions', restored)
        self.assertNotIn('meaning', restored['highlights'][0])
