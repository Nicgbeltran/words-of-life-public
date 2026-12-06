import hashlib
import json
import tempfile
import sqlite3
import unittest
from pathlib import Path
from server.store import (connect, import_source, chapter_data, save_note, highlight, export_study,
                          restore_study, Conflict, search, bible_query, parse_chapter, write_archive, utf16_length, utf16_slice)

# Synthetic text only. No licensed Bible text belongs in the source repository.
SOURCE = '''---
book: "Example"
chapter: 1
testament: OT
book_order: 1
verses: 4
translation: NASB95
type: scripture
---
# Example 1
Example 1:1 — First phrase, with “punctuation” and <script>literal</script>. ^v1
Example 1:2 — Another phrase of grace. ^v2
> [!missing] Example 1:3 — Not present in source. ^v3
Example 1:4 — Grace and gracious words. ^v4
'''


class StoreTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        self.source = self.root/'source'
        self.source.mkdir()
        self.file = self.source/'Example 01.md'
        self.file.write_text(SOURCE)
        self.db = connect(self.root/'data')
        import_source(self.db,self.source)
        self.anchor = dict(resource='NASB95',book='Example',chapter=1,start=1,end=2,
                           source_hash=hashlib.sha256(SOURCE.encode()).hexdigest())

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def test_bible_search_reads_its_query_as_the_app_does(self):
        # The same cases as native/Tests/BibleSearchTests.swift (lane search).
        cases = {'grace faith': '"grace" AND "faith"', '“of grace”': '"of grace"', 'graci*': '"graci"*',
                 'grace OR faith words': '("grace" OR "faith") AND "words"', 'grace -words': '"grace" NOT "words"',
                 'grace NOT words': '"grace" NOT "words"', 'grace AND NOT words': '"grace" NOT "words"',
                 'grace or faith': '("grace" OR "faith")', 'or': '"or"', '"life or death"': '"life or death"',
                 'well-being': '"well-being"', '-grace': ''}
        for text, expression in cases.items():
            self.assertEqual(bible_query(text)[0], expression, text)
        self.assertIn('NEAR', bible_query('grace NEAR faith')[2])
        self.assertIsNotNone(bible_query('(grace OR faith)')[2])
        self.assertIsNotNone(bible_query('-grace')[2])
        self.assertEqual(search(self.db, 'grace -gracious')['total'], 1)
        self.assertEqual(search(self.db, 'phrase OR gracious')['total'], 3)
        self.assertEqual(search(self.db, '“of grace”')['total'], 1)
        self.assertIn('problem', search(self.db, '-grace'))

    def test_source_fidelity_and_idempotency(self):
        self.assertEqual(import_source(self.db,self.source),0)
        row=self.db.execute('SELECT original FROM chapters').fetchone()
        self.assertEqual(row[0],SOURCE.encode())
        self.assertEqual(chapter_data(self.db,'NASB95','Example',1)['verses'][0]['text'],
                         'First phrase, with “punctuation” and <script>literal</script>.')

    def test_save_edit_restart_revisions(self):
        n=save_note(self.db,{**self.anchor,'body':'Original thought'})
        n2=save_note(self.db,{'id':n['id'],'base_revision':n['revision'],'body':'Revised thought'})
        self.db.close()
        self.db=connect(self.root/'data')
        notes=chapter_data(self.db,'NASB95','Example',1)['notes']
        self.assertEqual(notes[0]['body'],'Revised thought')
        self.assertEqual(notes[0]['start'],1)
        self.assertEqual(notes[0]['end'],2)
        self.assertNotEqual(n['revision'],n2['revision'])
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM revisions').fetchone()[0],2)

    def test_stale_editor_does_not_overwrite(self):
        n=save_note(self.db,{**self.anchor,'body':'one'})
        save_note(self.db,{'id':n['id'],'base_revision':n['revision'],'body':'two'})
        with self.assertRaises(Conflict):
            save_note(self.db,{'id':n['id'],'base_revision':n['revision'],'body':'stale'})
        self.assertEqual(chapter_data(self.db,'NASB95','Example',1)['notes'][0]['body'],'two')

    def test_highlight_range_change_and_remove(self):
        wide=highlight(self.db,{**self.anchor,'color':'gold'})
        narrow=highlight(self.db,{**self.anchor,'start':2,'color':'blue'})
        marks=chapter_data(self.db,'NASB95','Example',1)['highlights']
        self.assertEqual([(h['start'],h['end'],h['color']) for h in marks],[(1,2,'gold'),(2,2,'blue')])
        changed=highlight(self.db,{**self.anchor,'id':wide['id'],'color':'red','style':'box'})
        self.assertEqual(changed['id'],wide['id'])
        highlight(self.db,{**self.anchor,'id':wide['id'],'color':None})
        marks=chapter_data(self.db,'NASB95','Example',1)['highlights']
        self.assertEqual([h['id'] for h in marks],[narrow['id']])

    def test_exact_selection_note_link_and_remove(self):
        anchor={**self.anchor,'end':1,'start_offset':6,'end_offset':12,'quote':'phrase'}
        mark=highlight(self.db,{**anchor,'color':'orange','style':'double-underline'})
        same=highlight(self.db,{**anchor,'color':'purple','style':'wavy'})
        self.assertEqual(mark['id'],same['id'])
        note=save_note(self.db,{**anchor,'highlight_id':mark['id'],'body':'Thought about these words'})
        c=chapter_data(self.db,'NASB95','Example',1)
        self.assertEqual(c['notes'][0]['quote'],'phrase')
        self.assertEqual(c['notes'][0]['highlight_id'],mark['id'])
        self.assertEqual(c['notes'][0]['context_before'],'First ')
        with self.assertRaises(ValueError):
            save_note(self.db,{**self.anchor,'highlight_id':mark['id'],'body':'Wrong selection'})
        highlight(self.db,{**anchor,'id':mark['id'],'color':None})
        self.db.close()
        self.db=connect(self.root/'data')
        c=chapter_data(self.db,'NASB95','Example',1)
        self.assertEqual(c['notes'][0]['id'],note['id'])
        self.assertEqual(c['notes'][0]['body'],'Thought about these words')
        self.assertIsNone(c['notes'][0]['highlight_id'])
        self.assertEqual(c['highlights'],[])

    def test_cross_verse_selection_and_invalid_offsets(self):
        first=chapter_data(self.db,'NASB95','Example',1)['verses'][0]['text']
        anchor={**self.anchor,'start_offset':6,'end_offset':7,'quote':first[6:]+'\nAnother'}
        save_note(self.db,{**anchor,'body':'Cross-verse note'})
        self.assertEqual(chapter_data(self.db,'NASB95','Example',1)['notes'][0]['quote'],anchor['quote'])
        for patch in ({'start_offset':-1},{'end_offset':999},{'start_offset':True},
                      {'quote':'Changed scripture'},{'end':1,'start_offset':12,'end_offset':6}):
            with self.subTest(patch=patch), self.assertRaises(ValueError):
                highlight(self.db,{**anchor,**patch,'color':'blue'})
        for patch in ({'color':'unknown'},{'style':'unknown'}):
            with self.assertRaises(ValueError):
                highlight(self.db,{**anchor,'color':'gold',**patch})

    def test_unicode_offsets_match_browser(self):
        self.assertEqual(utf16_length('A😀B'),4)
        self.assertEqual(utf16_slice('A😀B',1,3),'😀')
        with self.assertRaises(ValueError):
            utf16_slice('A😀B',1,2)

    def test_version_one_migration_keeps_notes_revisions_and_originals(self):
        note=save_note(self.db,{**self.anchor,'body':'Original note'})
        save_note(self.db,{'id':note['id'],'base_revision':note['revision'],'body':'Second revision'})
        before=export_study(self.db)
        with self.db:
            self.db.execute('INSERT INTO highlights VALUES(?,?,?,?,?,?,?)',
                            ('NASB95','Example',1,1,'rose',self.anchor['source_hash'],'2026-10-01'))
            self.db.execute('DROP TABLE marks')
            for name in ['start_offset','end_offset','context_before','context_after','highlight_id']:
                self.db.execute(f'ALTER TABLE notes DROP COLUMN {name}')
            self.db.execute('PRAGMA user_version=1')
        self.db.close()
        self.db=connect(self.root/'data')
        after=export_study(self.db)
        self.assertEqual(after['revisions'],before['revisions'])
        self.assertEqual(after['notes'],before['notes'])
        self.assertEqual(after['highlights'][0]['color'],'rose')
        self.assertEqual(after['highlights'][0]['style'],'fill')
        self.assertEqual(after['highlights'][0]['end_offset'],len(after['highlights'][0]['quote']))
        self.assertEqual(self.db.execute('SELECT original FROM chapters').fetchone()[0],SOURCE.encode())
        with sqlite3.connect(self.root/'data/before-selection-upgrade.sqlite3') as backup:
            self.assertEqual(backup.execute('PRAGMA user_version').fetchone()[0],1)
            self.assertEqual(backup.execute('SELECT COUNT(*) FROM revisions').fetchone()[0],2)
        self.db.close()
        self.db=connect(self.root/'data')
        self.assertEqual(len(export_study(self.db)['highlights']),1)

    def test_version_one_archive_still_restores(self):
        save_note(self.db,{**self.anchor,'body':'Legacy note'})
        archive=export_study(self.db)
        archive['schema_version']=1
        for note in archive['notes']:
            for key in ['start_offset','end_offset','context_before','context_after','highlight_id']:
                note.pop(key)
        archive['highlights']=[dict(resource='NASB95',book='Example',chapter=1,verse=2,
            color='green',source_hash=self.anchor['source_hash'],updated_at='2026-10-01')]
        target=connect(self.root/'legacy-restored')
        try:
            import_source(target,self.source)
            restore_study(target,archive)
            restored=export_study(target)
            self.assertEqual(restored['notes'][0]['quote'],archive['notes'][0]['quote'])
            self.assertEqual(restored['highlights'][0]['quote'],'Another phrase of grace.')
            self.assertEqual(restored['highlights'][0]['style'],'fill')
        finally:
            target.close()

    def test_missing_verse_cannot_be_annotated(self):
        with self.assertRaises(ValueError):
            save_note(self.db,{**self.anchor,'end':3,'body':'no'})
        with self.assertRaises(ValueError):
            highlight(self.db,{**self.anchor,'end':3,'color':'gold'})
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM notes').fetchone()[0],0)

    def test_invalid_source_hash(self):
        with self.assertRaises(ValueError):
            save_note(self.db,{**self.anchor,'source_hash':'wrong','body':'test'})

    def test_import_changed_source_refused_and_rolled_back(self):
        self.file.write_text(SOURCE.replace('gracious','different'))
        with self.assertRaises(ValueError):
            import_source(self.db,self.source)
        self.assertEqual(self.db.execute('SELECT original FROM chapters').fetchone()[0],SOURCE.encode())

    def test_originals_and_gaps_are_distinct(self):
        self.file.write_text(SOURCE.replace('> [!missing] Example 1:3 — Not present in source. ^v3\n',''))
        parsed=parse_chapter(self.file)
        self.assertEqual(parsed['verses'][2],(3,'No verse text is present in this imported source.',1))
        self.assertNotIn(b'No verse text',parsed['original'])

    def test_fts_word_phrase_prefix_and_empty(self):
        self.assertEqual(search(self.db,'grace')['total'],2)
        self.assertEqual(search(self.db,'"of grace"')['total'],1)
        self.assertEqual(search(self.db,'grac*')['total'],2)
        self.assertEqual(search(self.db,'grace phrase')['total'],1)
        self.assertEqual(search(self.db,'" ; --')['total'],0)
        self.assertEqual(search(self.db,'')['total'],0)
        self.assertEqual(search(self.db,'Not present')['total'],0)

    def test_round_trip_archive(self):
        anchor={**self.anchor,'end':1,'start_offset':6,'end_offset':12,'quote':'phrase'}
        mark=highlight(self.db,{**anchor,'color':'blue','style':'dotted'})
        n=save_note(self.db,{**anchor,'highlight_id':mark['id'],'body':'My **note** and ==highlight==.'})
        save_note(self.db,{'id':n['id'],'base_revision':n['revision'],'body':'Revised'})
        highlight(self.db,{**self.anchor,'color':'purple'})
        backup=export_study(self.db)
        target=connect(self.root/'restored')
        try:
            import_source(target,self.source)
            restore_study(target,json.loads(json.dumps(backup)))
            restored=export_study(target)
            for key in ['notes','revisions','highlights']:
                self.assertEqual(restored[key],backup[key])
            with self.assertRaises(ValueError):
                restore_study(target,backup)
        finally:
            target.close()

    def test_archive_writes_readable_notes(self):
        n=save_note(self.db,{**self.anchor,'body':'A personal observation.'})
        write_archive(self.db,self.root/'archive')
        text=(self.root/'archive/Notes'/f"{n['id']}.md").read_text()
        self.assertIn('A personal observation.',text)
        self.assertIn(n['revision'],text)
        self.assertIn('> First phrase',text)
        self.assertIn('start_offset: 0',text)

    def test_invalid_archive_is_atomic(self):
        n=save_note(self.db,{**self.anchor,'body':'test'})
        backup=export_study(self.db)
        backup['revisions']=[]
        target=connect(self.root/'restore-failed')
        try:
            import_source(target,self.source)
            with self.assertRaises(ValueError):
                restore_study(target,backup)
            self.assertEqual(target.execute('SELECT COUNT(*) FROM notes').fetchone()[0],0)
        finally:
            target.close()


if __name__=='__main__':
    unittest.main()


def native_setUp(test):
    """The native golden archive includes a synthetic continuation into Example 2."""
    StoreTests.setUp(test)
    second = SOURCE.replace('chapter: 1', 'chapter: 2').replace('Example 1', 'Example 2')
    (test.source / 'Example 02.md').write_text(second)
    import_source(test.db, test.source)
