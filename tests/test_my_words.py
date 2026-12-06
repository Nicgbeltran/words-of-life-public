"""My words (lane my-words): the archive's studied_words reach `wol my-words` and the MCP tool
`my_words`, the web app's restore leaves the section alone, and change_study lists the four ops.
Every word and place here is made up for the test except the Strong's numbers' shape."""
import io
import json
import unittest
from unittest import mock
import test_store as fixture
from server import cli, mcp, my_words
from server.native import native_home, write_book_study
from server.store import connect, import_source, restore_study
from test_native_export import NATIVE


def word(strong, lemma, verse, created, **extra):
    row = {'id': f'word/{strong}', 'strong': strong, 'lemma': lemma, 'book': 'Example', 'chapter': 1, 'verse': verse,
           'position': None, 'bible': None, 'created_at': created, 'updated_at': created, 'removed_at': None,
           'reviewing': False, 'reviewed_at': None, 'due_on': '', 'interval_days': 0, 'ease': 2.5, 'reps': 0,
           'lapses': 0, 'last_reviewed_on': None}
    row.update(extra)
    return row


STUDIED = [
    word('G0026', 'ἀγάπη', 1, '2026-10-20T15:00:00.000Z', reviewing=True, due_on='2026-10-28', reps=2,
         interval_days=6, last_reviewed_on='2026-10-22'),
    word('H2617', 'חֶסֶד', 2, '2026-10-21T15:00:00.000Z', position=3, bible='ESV', reviewing=True, due_on='2026-11-05'),
    word('G5485', 'χάρις', 1, '2026-10-22T15:00:00.000Z'),
    word('G4102', 'πίστις', 2, '2026-10-19T15:00:00.000Z', removed_at='2026-10-23T15:00:00.000Z',
         updated_at='2026-10-23T15:00:00.000Z', reviewing=True, due_on='2026-10-01'),
]


class MyWordsReadTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_native_fixture_sources_include_each_continuation(self):
        study = json.loads(NATIVE.read_text())
        crossings = [note for note in study['notes'] if note.get('end_chapter')]
        self.assertTrue(crossings, 'The regenerated native fixture exercises a continuation')
        for note in crossings:
            for part in note['tail_source_hashes']:
                source = self.db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?',
                                         (note['resource'], note['book'], part['chapter'])).fetchone()
                self.assertIsNotNone(source, f"The fixture needs {note['book']} {part['chapter']}")
                self.assertEqual(source['hash'], part['hash'])

    def test_listing_orders_flags_and_counts(self):
        write_book_study(self.root / 'data', {'studied_words': STUDIED})
        listed = my_words.listing(self.root / 'data', today='2026-10-29')
        self.assertEqual([w['strong'] for w in listed['words']], ['G5485', 'H2617', 'G0026'], 'newest kept first, removed apart')
        self.assertEqual((listed['total'], listed['reviewing'], listed['due']), (3, 2, 1))
        agape = listed['words'][2]
        self.assertEqual((agape['id'], agape['lemma'], agape['kept_from'], agape['due'], agape['due_on']),
                         ('word/G0026', 'ἀγάπη', 'Example 1:1', True, '2026-10-28'))
        self.assertEqual(listed['words'][1]['kept_from'], 'Example 1:2 (ESV)')
        self.assertIsNone(listed['words'][0]['due_on'])
        removed = my_words.listing(self.root / 'data', removed=True, today='2026-10-29')
        self.assertEqual([(w['strong'], w['removed'], w['due']) for w in removed['words']], [('G4102', True, False)],
                         'a removed word is never due')
        text = my_words.as_text(listed)
        self.assertIn('My words: 3 (2 in review, 1 due today)', text)
        self.assertIn('ἀγάπη (G0026), kept from Example 1:1 on ', text)
        self.assertIn('· review on, due now', text)
        self.assertIn('· review on, next 2026-11-05', text)
        self.assertIn('χάρις (G5485), kept from Example 1:1 on 2026-10-22 · review off', text)
        self.assertIn('πίστις (G4102)', my_words.as_text(removed))
        self.assertIn('· removed ', my_words.as_text(removed))

    def test_no_section_and_a_damaged_one_read_as_empty(self):
        write_book_study(self.root / 'data', {})
        self.assertEqual(json.loads((self.root / 'data' / my_words.FILE).read_text()), [])
        self.assertEqual(my_words.as_text(my_words.listing(self.root / 'data')), 'No words in My words yet.')
        self.assertEqual(my_words.as_text(my_words.listing(self.root / 'data', removed=True)), 'No removed words.')
        (self.root / 'data' / my_words.FILE).write_text('{"not": "a list"}')
        self.assertEqual(my_words.listing(self.root / 'data')['words'], [])
        (self.root / 'data' / my_words.FILE).write_text(json.dumps([{'id': 'word/G1'}, 'junk', STUDIED[2]]))
        self.assertEqual([w['strong'] for w in my_words.listing(self.root / 'data')['words']], ['G5485'])

    def test_two_rows_for_one_word_read_as_the_later_change(self):
        later = dict(STUDIED[2], removed_at='2026-10-25T15:00:00.000Z', updated_at='2026-10-25T15:00:00.000Z')
        write_book_study(self.root / 'data', {'studied_words': [later, STUDIED[2]]})
        self.assertEqual(my_words.listing(self.root / 'data')['words'], [])
        self.assertEqual(len(my_words.listing(self.root / 'data', removed=True)['words']), 1)

    def test_the_web_apps_restore_leaves_studied_words_alone(self):
        study = json.loads(NATIVE.read_text())
        study['studied_words'] = STUDIED
        db = connect(self.root / 'fresh')
        try:
            import_source(db, self.source)
            restore_study(db, study)  # an unknown section must not stop the restore
            self.assertEqual(db.execute('SELECT COUNT(*) FROM notes').fetchone()[0], len(study['notes']))
        finally:
            db.close()


class NativeMyWordsTests(unittest.TestCase):
    """The archive's studied_words reach wol and the MCP tools through the native copy."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def archive(self):
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True)
        study = json.loads(NATIVE.read_text())
        study['studied_words'] = STUDIED
        archive.write_text(json.dumps(study, ensure_ascii=False))
        return archive

    def test_wol_and_mcp_list_my_words(self):
        archive = self.archive()
        cache, inbox = self.root / 'cache', self.root / 'Native/Inbox'
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', cache),
                      mock.patch('server.native.INBOX', inbox), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)

        def wol(*argv):
            out, err = io.StringIO(), io.StringIO()
            self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
            return out.getvalue()

        listed = json.loads(wol('my-words', '--json'))
        self.assertEqual([w['id'] for w in listed['words']], ['word/G5485', 'word/H2617', 'word/G0026'])
        self.assertIn('χάρις (G5485), kept from Example 1:1', wol('my-words'))
        self.assertIn('πίστις (G4102)', wol('my_words', '--removed'))
        mcp.NATIVE = True
        try:
            got = mcp.call_tool(self.root / 'unused', 'my_words', {})
            self.assertFalse(got['isError'], got)
            self.assertEqual(got['structuredContent']['total'], 3)
            self.assertEqual({k for w in got['structuredContent']['words'] for k in w} & {'gloss', 'definition', 'entry'}, set(),
                             'ids and lemmas only, no lexicon words')
            got = mcp.call_tool(self.root / 'unused', 'my_words', {'removed': True})
            self.assertEqual([w['strong'] for w in got['structuredContent']['words']], ['G4102'])
            self.assertTrue(mcp.call_tool(self.root / 'unused', 'my_words', {'grade': 'good'})['isError'])
        finally:
            mcp.NATIVE = False

    def test_a_copy_made_before_my_words_gets_its_side_file(self):
        archive = self.archive()
        cache, inbox = self.root / 'cache', self.root / 'inbox'
        home = native_home(archive, cache, self.source, inbox, self.root / 'no-reference')
        stamp = (cache / 'built-from').read_text()
        (home / my_words.FILE).unlink()  # an older wol built every side file it knew, with this marker
        self.assertEqual(native_home(archive, cache, self.source, inbox, self.root / 'no-reference'), home)
        self.assertEqual((cache / 'built-from').read_text(), stamp)
        self.assertEqual(my_words.listing(home)['total'], 3)

    def test_the_tool_is_read_only_and_change_study_lists_the_ops(self):
        self.assertTrue(mcp.TOOLS['my_words'][3]['readOnlyHint'])
        for op in ('keepWord', 'removeWord', 'restoreWord', 'reviewWord'):
            self.assertIn(op, mcp.OPS_HELP)
        self.assertIn('never grade', mcp.OPS_HELP)
        self.assertIn('keepWord {strong', mcp.TOOLS['change_study'][1], "change_study's description is OPS_HELP")


if __name__ == '__main__':
    unittest.main()
