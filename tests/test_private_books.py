"""His copyrighted books: the rule stays in AGENTS.md, and every such work in the code has its line in the list."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
LIST = ROOT / '.claude/skills/add-library-content/copyrighted-works.md'


def personal_ids(source):
    """The ids of PERSONAL_BOOKS as the code writes them (not what local-books.json adds on this Mac)."""
    block = source.split('PERSONAL_BOOKS = [', 1)[1].split('\n]\n', 1)[0]
    return re.findall(r"^    \('([a-z0-9-]+)', '[^']+'", block, re.M)


class PrivateBooksTests(unittest.TestCase):
    def test_every_personal_book_in_the_code_has_its_line(self):
        listed = LIST.read_text(encoding='utf-8')
        ids = personal_ids((ROOT / 'server/books.py').read_text(encoding='utf-8'))
        self.assertGreaterEqual(len(ids), 8, 'PERSONAL_BOOKS was not read')
        self.assertEqual([each for each in ids if f'`{each}' not in listed], [],
                         'add a line for each to .claude/skills/add-library-content/copyrighted-works.md')

    def test_the_rule_every_agent_loads_still_names_each_family(self):
        rules = (ROOT / 'AGENTS.md').read_text(encoding='utf-8').split('## Rules for the data', 1)[1].split('\n## ', 1)[0]
        for name in ('MacArthur Study Bible', 'IVP Bible Background Commentary', 'Reformation Heritage KJV Study Bible',
                     '`Personal/`', 'Poythress', 'BibleProject', 'out of Git, exports, tests and anything published',
                     'never downloaded', 'copyrighted-works.md'):
            self.assertIn(name, rules)
        listed = LIST.read_text(encoding='utf-8')
        for prefix in ('`macarthur*`', '`ivp*`', '`rhb*`', '`nkjv*`', '`macdonald-bbc`', '`poythress-*`', '`bibleproject-*`',
                       'PERSONAL_BOOKS'):
            self.assertIn(prefix, listed)

    def test_the_ids_are_read_from_the_code(self):
        source = "X = 1\nPERSONAL_BOOKS = [\n    ('a-book', 'a-book.pdf', 'A',\n     'B'),\n    # note\n    ('c-2', 'c.pdf', 'C'),\n]\nY = [\n    ('no', 'no.pdf')]\n"
        self.assertEqual(personal_ids(source), ['a-book', 'c-2'])


if __name__ == '__main__':
    unittest.main()
