"""Group lessons read from the native archive (lane w1-lesson, server/lessons.py): the listing, the
heads, Trash and removed questions, the handout without leader's notes, the CLI and the MCP tool."""
import copy
import json
import unittest
from pathlib import Path
from types import SimpleNamespace
from server import cli, lessons, mcp, native
from server.store import restore_study
from tests import test_store as fixture


class LessonReadTests(unittest.TestCase):
    def setUp(self):
        fixture.native_setUp(self)
        self.home = self.root / "data"
    tearDown = fixture.StoreTests.tearDown

    def populate(self, change=None):
        archive = json.loads((Path(__file__).parent / 'fixtures/native-export.json').read_text())
        if change:
            change(archive)
        restore_study(self.db, archive)
        native.write_book_study(self.home, archive)
        return archive

    def test_listing_reads_heads_kinds_verses_and_the_hint(self):
        self.populate()
        result = lessons.listing(self.home)
        self.assertEqual([l['id'] for l in result['lessons']], ['fixture-lesson'])
        lesson = result['lessons'][0]
        self.assertEqual((lesson['title'], lesson['passage'], lesson['point']), ('Invented lesson', 'Example 1:1–4', 'A made-up main point.'))
        self.assertEqual([q['id'] for q in lesson['questions']], ['fixture-q1', 'fixture-q2'])
        first = lesson['questions'][0]
        self.assertEqual((first['text'], first['verse'], first['leader']), ('Which words come first?', 'v. 2', 'Invented leader note'))
        self.assertEqual([h['id'] for h in first['heads']], ['fixture-w-q1b'])
        self.assertTrue(lesson['questions'][1]['tell'])
        self.assertEqual(lesson['balance'], {'observation': 1, 'interpretation': 0, 'application': 1})
        self.assertEqual(lesson['hint'], lessons.HINT)

    def test_trash_and_removed_questions_only_with_removed(self):
        self.populate()
        result = lessons.listing(self.home, removed=True)
        self.assertEqual({l['id'] for l in result['lessons']}, {'fixture-lesson', 'fixture-lesson-trashed'})
        live = next(l for l in result['lessons'] if l['id'] == 'fixture-lesson')
        self.assertIn('fixture-q3', [q['id'] for q in live['questions']])
        with self.assertRaises(ValueError):
            lessons.listing(self.home, lesson='fixture-lesson-trashed')
        self.assertEqual(lessons.listing(self.home, lesson='fixture-lesson-trashed', removed=True)['lessons'][0]['passage'], 'Example 1')
        with self.assertRaises(ValueError):
            lessons.listing(self.home, lesson='absent')

    def test_two_heads_both_show_and_a_settling_version_closes_them(self):
        def branch(archive):
            archive['lessons']['writing'].append({'id': 'fixture-w-q1c', 'owner_id': 'fixture-q1', 'field': 'question', 'parent_id': 'fixture-w-q1a',
                                                  'also_from': [], 'text': 'Other device words', 'made_by': '', 'device': 'iPad',
                                                  'created_at': '2026-11-27T10:01:20Z'})
        self.populate(branch)
        first = lessons.listing(self.home)['lessons'][0]['questions'][0]
        self.assertEqual([h['id'] for h in first['heads']], ['fixture-w-q1b', 'fixture-w-q1c'])
        self.assertIn('[two versions]', lessons.handout(lessons.listing(self.home)['lessons'][0], leader=True))
        rows = [{'id': 'a', 'parent_id': None, 'created_at': '1'}, {'id': 'b', 'parent_id': 'a', 'created_at': '2'},
                {'id': 'c', 'parent_id': 'a', 'created_at': '3'}, {'id': 'd', 'parent_id': 'c', 'also_from': ['b'], 'created_at': '4'}]
        self.assertEqual([r['id'] for r in lessons.heads(rows)], ['d'])

    def test_the_handout_never_has_the_leaders_notes(self):
        self.populate()
        lesson = lessons.listing(self.home, removed=True)['lessons']
        lesson = next(l for l in lesson if l['id'] == 'fixture-lesson')
        handout = lessons.handout(lesson)
        for words in ('Invented leader note', 'Tell them', 'Let them find', 'A made-up main point', 'A removed question', 'Leader'):
            self.assertNotIn(words, handout)
        self.assertIn('1. (v. 2) Which words come first?', handout)
        self.assertIn('\nWe tell this one.', handout)
        leader = lessons.handout(lesson, leader=True)
        for words in ('Invented leader note', 'Tell them', 'Let them find', 'Main point: A made-up main point.', 'Leader’s copy'):
            self.assertIn(words, leader)
        self.assertNotIn('A removed question', leader)
        lesson = dict(lesson, print_main_point=True)
        self.assertIn('Main point:', lessons.handout(lesson))

    def test_labels_match_the_app(self):
        self.assertEqual(lessons.label({'book': 'John', 'chapter': 3, 'start': 1, 'end_chapter': 3, 'end': 8}), 'John 3:1–8')
        self.assertEqual(lessons.label({'book': 'John', 'chapter': 3, 'start': 1, 'end_chapter': 3, 'end': 0}), 'John 3')
        self.assertEqual(lessons.label({'book': 'John', 'chapter': 3, 'start': 16, 'end_chapter': 4, 'end': 2}), 'John 3:16–4:2')
        self.assertEqual(lessons.verse_label({'chapter': 3, 'end_chapter': 4}, 4, 2), '4:2')

    def test_cli_and_mcp(self):
        self.populate()
        args = SimpleNamespace(lesson=None, removed=False, handout=False, leader=False)
        run, show = cli.COMMANDS['lessons']
        text = show(run(self.db, args, self.home), args)
        self.assertIn('Invented lesson · Example 1:1–4 [fixture-lesson]', text)
        self.assertIn('heads fixture-w-q1b', text)
        args = SimpleNamespace(lesson='fixture-lesson', removed=False, handout=True, leader=False)
        handout = show(run(self.db, args, self.home), args)
        self.assertTrue(handout.startswith('# Invented lesson'))
        self.assertNotIn('Invented leader note', handout)
        self.assertIn('lessons', mcp.TOOLS)
        self.assertIn('lessonQuestion', mcp.OPS_HELP)
        _, _, spec, hints, command, translate = mcp.TOOLS['lessons']
        self.assertEqual(command, 'lessons')
        self.assertTrue(hints['readOnlyHint'])
        self.assertEqual(translate({'handout': True}), {'lesson': None, 'removed': False, 'handout': True, 'leader': False})
        result = run(self.db, SimpleNamespace(**translate({'lesson': 'fixture-lesson', 'leader': True})), self.home)
        self.assertIn('Invented leader note', result['markdown'])

    def test_an_archive_without_lessons_reads_as_none(self):
        self.populate(lambda a: a.pop('lessons'))
        self.assertEqual(lessons.listing(self.home), {'lessons': []})
        self.assertEqual(lessons.as_text({'lessons': []}), 'No group lessons yet.')


if __name__ == '__main__':
    unittest.main()
