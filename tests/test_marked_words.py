"""Lane w1-inductive: words highlighted through a book (the native archive's marked_words), and
the source rules for Observe first. Synthetic data only; never open the default data home."""
import json
import re
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace

if __package__:
    from . import test_store as fixture
else:
    import test_store as fixture
from server import cli, highlight_meanings, native
from server.store import export_study, restore_study

ROOT = Path(__file__).resolve().parent.parent
VIEWS = ROOT / 'native/WordsOfLife/Views'
NATIVE = Path(__file__).parent / 'fixtures/native-export.json'


def word(uid, updated, removed=None, **extra):
    return dict(dict(id=uid, resource='NASB95', book='Exemplar', word='Wind', strong='G9001', original='', match='original',
                     meaning=None, color='purple', style='fill', created_at='2026-11-27T10:00:00Z', updated_at=updated,
                     removed_at=removed, device=''), **extra)


class MarkedWordsReadTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)

    def test_meanings_read_lists_kept_words_newest_copy_and_not_put_away(self):
        study = dict(meaning_versions=[], highlights=[], book_study={}, marked_words=[
            word('kept', '2026-11-27T10:00:00Z', color='blue'),
            word('kept', '2026-11-27T11:00:00Z', color='purple'),  # a newer copy from another device
            word('gone', '2026-11-27T10:00:00Z', removed='2026-11-27T12:00:00Z', word='Spirit'),
        ])
        native.write_book_study(self.home, study)
        listing = highlight_meanings.listing(self.home)
        self.assertEqual([(w['id'], w['color']) for w in listing['marked_words']], [('kept', 'purple')])
        result = cli.COMMANDS['meanings'][0](None, SimpleNamespace(removed=False), self.home)
        self.assertEqual([w['word'] for w in result['marked_words']], ['Wind'])

    def test_an_older_archive_without_the_section_reads_empty(self):
        native.write_book_study(self.home, dict(meaning_versions=[], highlights=[], book_study={}))
        self.assertEqual(highlight_meanings.listing(self.home)['marked_words'], [])

    def test_the_mcp_tools_describe_the_ops_and_the_read(self):
        from server import mcp
        help_text = json.dumps(mcp.TOOLS['change_study'][1]) + mcp.OPS_HELP
        self.assertIn('highlightEveryOccurrence', help_text)
        self.assertIn('highlightThroughBook', help_text)
        self.assertIn('marked_words', mcp.TOOLS['meanings'][1])


class MarkedWordsWebRestoreTests(unittest.TestCase):
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def test_web_restore_ignores_marked_words(self):
        archive = json.loads(NATIVE.read_text())
        archive['marked_words'] = [word('kept', '2026-11-27T10:00:00Z')]
        restore_study(self.db, archive)
        self.assertNotIn('marked_words', export_study(self.db))


class ObserveFirstSourceRules(unittest.TestCase):
    """The gate stands only around other writers' commentary, inside the cross references' band."""

    def test_research_tabs_gate_only_the_commentary_tab(self):
        text = (VIEWS / 'ResearchTabs.swift').read_text()
        self.assertIn('case .commentary: ObserveFirstGate { CommentaryInFull(place: place) }', text)
        for tab in ('WordsResearch', 'CrossRefsResearch', 'ContextResearch'):
            line = next(l for l in text.splitlines() if f'{tab}(place: place)' in l and 'case .' in l)
            self.assertNotIn('ObserveFirstGate', line, f'{tab} never waits')

    def test_column_tab_gates_sit_inside_the_cross_references(self):
        text = (VIEWS / 'TabPageViews.swift').read_text()
        body = text[text.index('struct ColumnTabPage'):text.index('struct WordTabPage')]
        self.assertEqual(body.count('ObserveFirstGate'), 3)
        for match in re.finditer(r'WithColumnCrossRefs\(place:[^\n]*\{\n\s*ObserveFirstGate', body):
            self.assertTrue(match)
        self.assertEqual(len(re.findall(r'WithColumnCrossRefs\(place:[^\n]*\{\n\s*ObserveFirstGate', body)), 2,
                         'Every work and the commentary keep their cross references outside the gate')
        beside = (VIEWS / 'BesideViews.swift').read_text()
        gate, band = beside.index('ObserveFirstGate { inner }'), beside.index('WithColumnCrossRefs(place: model.crossRefsPlace')
        self.assertLess(gate, band, 'beside the drawing box the band wraps the gate, so cross references stay')

    def test_the_gate_replaces_its_content_rather_than_hiding_it(self):
        text = (VIEWS / 'KeyWordsObserveFirstViews.swift').read_text()
        self.assertIn('@ViewBuilder var content: () -> Content', text)
        self.assertNotIn('.opacity(', text, 'a hidden commentary would still be read')


if __name__ == '__main__':
    unittest.main()
