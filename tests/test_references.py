import json
import unittest
from pathlib import Path
from server.references import parse_reference, format_passage, passage_contains

# The same cases run against src/references.ts in tests/references.test.ts.
CASES = json.loads((Path(__file__).parent / 'reference-cases.json').read_text())
BOOKS = [tuple(b) for b in CASES['books']]


class ReferenceTests(unittest.TestCase):
    def test_shared_cases_match_the_app_parser(self):
        for text, expected in CASES['cases']:
            with self.subTest(text=text):
                parsed = parse_reference(text, BOOKS)
                if expected is None or isinstance(expected, dict):
                    self.assertEqual(parsed, expected)
                else:
                    self.assertEqual(format_passage(parsed['ref']), expected)

    def test_cross_chapter_shape_and_overlap(self):
        ref = parse_reference('Rom 8:38–9:2', BOOKS)['ref']
        self.assertEqual(ref, {'book': 'Romans', 'chapter': 8, 'verse': 38, 'endChapter': 9, 'endVerse': 2})
        span = lambda chapter, start, end=None: dict(book='Romans', chapter=chapter, start=start, end=end or start)
        self.assertTrue(passage_contains(ref, span(9, 1)))
        self.assertFalse(passage_contains(ref, span(9, 3)))
        self.assertTrue(passage_contains(parse_reference('Rom 8:1-4', BOOKS)['ref'], span(8, 4, 6)))
        self.assertFalse(passage_contains(parse_reference('Rom 8:28', BOOKS)['ref'], span(8, 29)))


if __name__ == '__main__':
    unittest.main()
