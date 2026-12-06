"""Where the commentators differ (server/differ.py, decision 90): every quote must be in that
work's own words on the verses before anything is kept. Made-up texts only."""
import io
import json
import sqlite3
import tempfile
import unittest
from contextlib import redirect_stderr
from pathlib import Path
from unittest import mock

from server import differ

TEXTS = {'alpha': 'Paul  speaks only of “troubles” here, as he says.',
         'beta': 'Beta’s own words, nothing else.',
         'gamma': 'Not affliction only, but even sin,\nSatan, all.'}
QUESTIONS = [
    {'question': 'What does all things take in?',
     'answers': [{'answer': 'Troubles only', 'works': [{'source': 'alpha', 'quote': 'speaks only of "TROUBLES" here'}]},
                 {'answer': 'Even sin', 'works': [{'source': 'gamma', 'quote': 'even sin, Satan, all'}]}]},
]


class DifferTest(unittest.TestCase):
    def test_normalized_matches_swift(self):
        self.assertEqual(differ.normalized('“Quoted”  — and ‘so’\n on'), '"quoted" - and \'so\' on')

    def test_accents_in_either_unicode_form_match(self):
        # The library keeps some Greek decomposed; a quote copied composed must still be found
        # (Swift's search already treats the forms as equal).
        import unicodedata
        word = 'πάντα'
        decomposed, composed = unicodedata.normalize('NFD', word), unicodedata.normalize('NFC', word)
        self.assertNotEqual(decomposed, composed)
        texts = {'alpha': f'the elements included in {decomposed} all things.'}
        questions = [{'question': 'q', 'answers': [
            {'answer': 'a', 'works': [{'source': 'alpha', 'quote': f'the elements included in {composed} all things.'}]},
            {'answer': 'b', 'works': [{'source': 'alpha', 'quote': 'the elements included in'}]}]}]
        kept, problems = differ.check(questions, texts)
        self.assertEqual(problems, [])
        self.assertEqual(len(kept), 1)

    def test_check_keeps_only_quotes_in_the_works_words(self):
        kept, problems = differ.check(QUESTIONS, TEXTS)
        self.assertEqual(kept, QUESTIONS)
        self.assertEqual(problems, [])
        wrong = json.loads(json.dumps(QUESTIONS))
        wrong[0]['answers'][0]['works'].append({'source': 'beta', 'quote': 'a sentence beta never wrote'})
        wrong[0]['answers'][1]['works'][0]['source'] = 'missing'
        kept, problems = differ.check(wrong, TEXTS)
        self.assertEqual(kept, [], 'the question has one answer left')
        self.assertIn('missing has nothing on these verses', problems)
        self.assertTrue(any('beta' in p and 'isn\'t in its words' in p for p in problems))
        short = [{'question': 'q', 'answers': [{'answer': 'a', 'works': [{'source': 'alpha', 'quote': 'only'}]},
                                               {'answer': 'b', 'works': [{'source': 'gamma', 'quote': 'sin'}]}]}]
        self.assertEqual(differ.check(short, TEXTS)[0], [])
        with self.assertRaises(ValueError):
            differ.check({'question': 'not a list'}, TEXTS)
        with self.assertRaises(ValueError):
            differ.check([{'question': 'no answers'}], TEXTS)

    def test_add_refuses_any_problem_unless_asked_and_read_checks_again(self):
        with tempfile.TemporaryDirectory() as home, mock.patch.object(differ, 'texts', return_value=TEXTS):
            self.assertIsNone(differ.read(home, 'Romans', 8, 28, 28))
            bad = json.loads(json.dumps(QUESTIONS))
            bad[0]['answers'][1]['works'].append({'source': 'beta', 'quote': 'a sentence beta never wrote'})
            with self.assertRaisesRegex(ValueError, 'Not kept'):
                differ.add(home, 'Romans', 8, 28, 28, bad, made_by='claude-opus-5-5')
            self.assertFalse((Path(home) / differ.FILE).exists(), 'nothing written when refused')
            result = differ.add(home, 'Romans', 8, 28, 28, bad, made_by='claude-opus-5-5', strict=False, today='2026-10-15')
            self.assertEqual(result['kept'], QUESTIONS)
            self.assertEqual(len(result['problems']), 1)
            found = differ.read(home, 'Romans', 8, 28, 28)
            self.assertEqual((found['questions'], found['made_by'], found['made_on']), (QUESTIONS, 'claude-opus-5-5', '2026-10-15'))
            self.assertIsNone(differ.read(home, 'Romans', 8, 28, 30), 'only exactly these verses')
            self.assertEqual(differ.prepared(home), [('Romans', 8, 28, 28, 'claude-opus-5-5', '2026-10-15')])
            # The library rebuilt since: what no longer checks out is left out when read.
            with mock.patch.object(differ, 'texts', return_value={'alpha': TEXTS['alpha']}):
                again = differ.read(home, 'Romans', 8, 28, 28)
            self.assertEqual(again['questions'], [])
            # The app's table: the columns Swift's Differences reads.
            db = sqlite3.connect(Path(home) / differ.FILE)
            columns = [r[1] for r in db.execute('PRAGMA table_info(differences)')]
            db.close()
            self.assertEqual(columns, ['book', 'chapter', 'start', 'end', 'questions', 'made_by', 'made_on'])

    def test_a_quote_across_two_notes_is_refused(self):
        notes = {'alpha': ['It begins with the human', 'nature alone is not enough'], 'gamma': ['even sin, Satan, all']}
        questions = [{'question': 'q', 'answers': [{'answer': 'across', 'works': [{'source': 'alpha', 'quote': 'human nature alone'}]},
                                                   {'answer': 'inside', 'works': [{'source': 'gamma', 'quote': 'even sin, Satan'}]}]}]
        kept, problems = differ.check(questions, notes)
        self.assertEqual(kept, [])
        self.assertTrue(any('alpha' in p for p in problems))

    def test_texts_are_what_the_cards_show(self):
        """Only a work's closest notes (its passage note left out when it has one on the verse alone,
        as the app's card does), never a nearest earlier note (Codex review rounds 1 and 2)."""
        found = {'installed': True, 'commentaries': [
            dict(id='alpha', overview=None, entries=[dict(verse=13, last=15, text='A passage note.'),
                                                      dict(verse=15, last=15, text='On the verse.')]),
            dict(id='beta', overview='Its overview.', entries=[dict(verse=10, last=12, text='Earlier.', earlier=True)]),
            dict(id='delta', overview=None, entries=[dict(verse=12, last=12, text='An earlier note.', earlier=True)]),
            dict(id='epsilon', overview='The chapter as a whole.', entries=[]),
        ]}
        with mock.patch('server.library.commentary', return_value=found), \
                mock.patch('server.sermons.add_to_commentary', side_effect=lambda result, home, q: result):
            self.assertEqual(differ.texts('/nowhere', 'Romans', 8, 15, 15),
                             {'alpha': ['On the verse.'], 'epsilon': ['The chapter as a whole.']})

    def test_written_beside_the_library_it_links_to(self):
        with tempfile.TemporaryDirectory() as real, tempfile.TemporaryDirectory() as linked:
            (Path(real) / 'library.sqlite3').write_bytes(b'')
            (Path(linked) / 'library.sqlite3').symlink_to(Path(real) / 'library.sqlite3')
            self.assertEqual(differ.path(linked), Path(real).resolve() / differ.FILE)


if __name__ == '__main__':
    unittest.main()
