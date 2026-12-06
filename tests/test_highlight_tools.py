import json
import unittest
import test_store as fixture
from server.store import SCHEMA_VERSION
from server.store import (connect, import_source, save_note, highlight, export_study, restore_study,
                          erase_highlights, undo_highlight, save_style, remove_style, latest_highlight_action,
                          STYLE_CATALOG, COLORS, Conflict)

class HighlightToolTests(unittest.TestCase):
    setUp=fixture.StoreTests.setUp
    tearDown=fixture.StoreTests.tearDown
    # Reuse the isolated synthetic source fixture, not the existing test cases.
    def mark(self, start=0, end=12, **extra):
        return highlight(self.db,{**self.anchor,'end':1,'start_offset':start,'end_offset':end,'color':'gold',**extra})

    def test_v2_upgrade_preserves_existing_marks_and_note_links(self):
        mark=self.mark()
        note=save_note(self.db,{**self.anchor,'end':1,'start_offset':0,'end_offset':12,'highlight_id':mark['id'],'body':'Saved before upgrade'})
        before=export_study(self.db)
        with self.db:
            self.db.execute('DROP TABLE style_presets')
            self.db.execute('DROP TABLE highlight_actions')
            for field in ['preset_id','preset_name','preset_palette']:
                self.db.execute(f'ALTER TABLE marks DROP COLUMN {field}')
            self.db.execute('PRAGMA user_version=2')
        self.db.close();self.db=connect(self.root/'data')
        after=export_study(self.db)
        self.assertEqual(after['highlights'],before['highlights'])
        self.assertEqual(after['notes'],before['notes'])
        self.assertEqual(after['revisions'],before['revisions'])
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0],SCHEMA_VERSION)
        self.assertTrue((self.root/'data/before-palette-upgrade.sqlite3').exists())

    def test_every_catalog_style_and_color_persists(self):
        for style in STYLE_CATALOG:
            for color in COLORS:
                with self.subTest(style=style['id'],color=color):
                    mark=self.mark(style=style['id'],color=color)
                    row=self.db.execute('SELECT * FROM marks WHERE id=?',(mark['id'],)).fetchone()
                    self.assertEqual((row['style'],row['color']),(style['id'],color))
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM marks').fetchone()[0],1)

    def test_erase_middle_splits_only_marked_text_and_undo_relinks_note(self):
        mark=self.mark()
        note=save_note(self.db,{**self.anchor,'end':1,'start_offset':0,'end_offset':12,'highlight_id':mark['id'],'body':'Keep the whole selection'})
        action=erase_highlights(self.db,{**self.anchor,'end':1,'start_offset':3,'end_offset':8})
        marks=export_study(self.db)['highlights']
        self.assertEqual([(m['start_offset'],m['end_offset'],m['quote']) for m in marks],[(0,3,'Fir'),(8,12,'rase')])
        self.assertIsNone(self.db.execute('SELECT highlight_id FROM notes').fetchone()[0])
        undo_highlight(self.db,{'id':action['action_id']})
        self.assertEqual(len(export_study(self.db)['highlights']),1)
        self.assertEqual(self.db.execute('SELECT highlight_id FROM notes').fetchone()[0],mark['id'])
        self.assertEqual(self.db.execute('SELECT id FROM notes').fetchone()[0],note['id'])

    def test_erase_does_not_leave_invisible_whitespace_marks(self):
        self.mark(0,6)
        erase_highlights(self.db,{**self.anchor,'end':1,'start_offset':0,'end_offset':5})
        self.assertEqual(export_study(self.db)['highlights'],[])

    def test_erase_across_verses_and_undo_after_restart(self):
        whole=highlight(self.db,{**self.anchor,'color':'green','style':'brackets'})
        action=erase_highlights(self.db,{**self.anchor,'start_offset':6,'end_offset':7})
        marks=export_study(self.db)['highlights']
        self.assertEqual([(m['start'],m['end'],m['quote']) for m in marks],[(1,1,'First '),(2,2,' phrase of grace.')])
        self.db.close();self.db=connect(self.root/'data')
        self.assertEqual(latest_highlight_action(self.db),action['action_id'])
        undo_highlight(self.db,{'id':action['action_id']})
        self.assertEqual(export_study(self.db)['highlights'][0]['id'],whole['id'])

    def test_erase_all_overlaps_keeps_unrelated_marks_and_notes(self):
        a=self.mark(0,12);b=self.mark(6,12,style='box');c=self.mark(20,25)
        note=save_note(self.db,{**self.anchor,'end':1,'start_offset':6,'end_offset':12,'highlight_id':b['id'],'body':'Keep me'})
        result=erase_highlights(self.db,{**self.anchor,'end':1,'start_offset':0,'end_offset':12})
        self.assertEqual(result['changed'],2)
        self.assertEqual([m['id'] for m in export_study(self.db)['highlights']],[c['id']])
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM notes WHERE id=?',(note['id'],)).fetchone()[0],1)

    def test_same_selection_can_keep_two_styles_and_undo_is_conflict_safe(self):
        a=self.mark();b=self.mark(style='underline',color='red',additive=True)
        self.assertNotEqual(a['id'],b['id'])
        self.assertEqual(len(export_study(self.db)['highlights']),2)
        changed=self.mark(id=b['id'],style='double-box')
        with self.assertRaises(Conflict):undo_highlight(self.db,{'id':b['action_id']})
        undo_highlight(self.db,{'id':changed['action_id']})
        undo_highlight(self.db,{'id':b['action_id']})
        self.assertEqual([m['id'] for m in export_study(self.db)['highlights']],[a['id']])
        with self.assertRaises(ValueError):undo_highlight(self.db,{'id':b['action_id']})

    def test_named_styles_keep_applied_snapshot_and_round_trip(self):
        preset=save_style(self.db,dict(name='Promises',palette='My study',color='blue',style='study-covenant'))
        mark=self.mark(preset_id=preset['id'])
        save_style(self.db,dict(id=preset['id'],name='Covenants',palette='My study',color='brown',style='double-box'))
        applied=export_study(self.db)['highlights'][0]
        self.assertEqual((applied['preset_name'],applied['color'],applied['style']),('Promises','blue','study-covenant'))
        archive=export_study(self.db)
        target=connect(self.root/'styles-restored')
        try:
            import_source(target,self.source);restore_study(target,json.loads(json.dumps(archive)))
            restored=export_study(target)
            for key in ['highlights','notes','revisions','style_presets']:self.assertEqual(restored[key],archive[key])
        finally:target.close()
        remove_style(self.db,{'id':preset['id']})
        self.assertEqual(export_study(self.db)['highlights'][0],applied)
        with self.assertRaises(ValueError):self.mark(preset_id=preset['id'])

    def test_bad_saved_style_and_empty_erase_do_not_change_marks(self):
        for values in [dict(name='',palette='p',style='fill',color='gold'),dict(name='n',palette='p',style='not-a-style',color='gold')]:
            with self.assertRaises(ValueError):save_style(self.db,values)
        result=erase_highlights(self.db,{**self.anchor,'end':1,'start_offset':0,'end_offset':12})
        self.assertEqual(result['changed'],0)
        self.assertIsNone(latest_highlight_action(self.db))

