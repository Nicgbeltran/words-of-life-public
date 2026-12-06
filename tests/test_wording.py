import unittest
from types import SimpleNamespace
from server import cli, wording
import test_library

# Made-up sentences only, the same cases as the native TextComparisonTests, so the two ports agree.


def show(r):
    out = []
    for p in r['pieces']:
        if 'same' in p:
            out.append(p['same'])
        else:
            out.append((f"[-{p['nasb']}-]" if p['nasb'] else '') + (f"{{+{p['text']}+}}" if p['text'] else ''))
    return ' '.join(out)


class WordingTests(unittest.TestCase):
    def test_the_same_words_differ_in_nothing(self):
        r = wording.compare('The small lamp stood on the table.', 'The small lamp stood on the table.')
        self.assertEqual(r['difference'], 0)
        self.assertEqual(r['pieces'], [{'same': 'The small lamp stood on the table.'}])

    def test_a_word_for_another_and_words_added_or_left_out(self):
        r = wording.compare('the quick brown fox jumps', 'the slow brown fox leaps')
        self.assertEqual(show(r), 'the [-quick-]{+slow+} brown fox [-jumps-]{+leaps+}')
        self.assertEqual(r['difference'], 40)
        r = wording.compare('a b c d', 'a c d e')
        self.assertEqual(show(r), 'a [-b-] c d {+e+}')
        self.assertEqual(r['difference'], 25)
        self.assertEqual(wording.compare('one two', '')['difference'], 100)
        self.assertEqual(wording.compare('', '')['difference'], 0)

    def test_capitals_punctuation_and_marks(self):
        base, other = 'The Keeper said, “Come in.”', 'the KEEPER said come in'
        self.assertEqual(wording.compare(base, other)['difference'], 0)
        self.assertEqual(show(wording.compare(base, other, ignore_case=False)), '[-The Keeper-]{+the KEEPER+} said [-“Come-]{+come+} in')
        self.assertEqual(show(wording.compare(base, other, ignore_punctuation=False)), 'the KEEPER [-said, “Come in.”-]{+said come in+}')
        self.assertEqual(wording.compare('a naïve café', 'a naive cafe')['difference'], 0)
        self.assertEqual(wording.compare('a naïve café', 'a naive cafe', ignore_marks=False)['difference'], 67)
        self.assertEqual(wording.compare('don’t go', "don't go", ignore_punctuation=False)['difference'], 0)

    def test_a_mark_standing_alone_joins_the_word_before(self):
        self.assertEqual(wording.words('first — second ¶ third'), [('first —', 'first'), ('second ¶', 'second'), ('third', 'third')])
        self.assertEqual(wording.words('— first'), [('— first', 'first')])

    def test_half_rounds_up_as_swift_does(self):
        # 2 unmatched of 16 words is 12.5%: Swift's rounded() gives 13, Python's round() would give 12.
        self.assertEqual(wording.compare('a b c d e f g h', 'a b c d e f g x')['difference'], 13)
        self.assertEqual(wording.compare('a b c d', 'a b c d e f g')['difference'], 27)
        self.assertEqual(wording.compare('a', 'a b b b b b b b')['difference'], 78)


class CompareDifferencesTests(unittest.TestCase):
    """`wol compare --differences` (and MCP compare_translations differences=true) on the library fixture."""
    setUp = test_library.LibraryTests.setUp
    tearDown = test_library.LibraryTests.tearDown

    def args(self, **extra):
        return SimpleNamespace(passage='Romans 8:1-2', sources='BSB', **extra)

    def test_each_verse_has_its_difference_and_changes(self):
        plain = cli.cmd_compare(self.db, self.args(), self.home)
        self.assertNotIn('difference', plain['translations'][0]['verses'][0])
        r = cli.cmd_compare(self.db, self.args(differences=True), self.home)
        v = r['translations'][0]['verses'][0]
        self.assertEqual(v['difference'], 100)
        self.assertEqual(v['changes'], [{'text': 'Beta one', 'nasb': 'Synthetic romans 8:1 words.'}])
        self.assertIn('differences', r)
        self.assertIn('100% differs: “Synthetic romans 8:1 words.” → “Beta one”', cli.show_compare(r))


if __name__ == '__main__':
    unittest.main()
