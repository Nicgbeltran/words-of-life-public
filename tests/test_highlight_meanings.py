"""N5's native archive reads. Synthetic data only; never open the default data home."""
import json
import tempfile
import unittest
from pathlib import Path
from types import SimpleNamespace
from server import cli, native
from server.filters import select, check_definition
from server.store import connect


def archive():
    seed = dict(id='meaning/holy@1', meaning_id='meaning/holy', base=None, merges=[], name='Holy', color='gold', style='fill',
                order=0, removed=False, from_preset_id='preset', created_at='2000-01-01T00:00:00Z', device='')
    rename = dict(seed, id='rename', base=seed['id'], name='Set apart', created_at='2026-10-29T12:00:00Z')
    snapshot = dict(uid='mark', meaningUID='meaning/holy', updatedAt=1760000000000)
    first = dict(id='first', mark_id='mark', base=None, merges=[], snapshot=json.dumps(snapshot),
                 created_at='2026-10-28T12:00:00Z', removed=False)
    legacy = dict(first, id='filed', base='first', snapshot=json.dumps(dict(uid='mark')), created_at='2026-10-30T12:00:00Z')
    return dict(meaning_versions=[seed, rename, seed], highlights=[dict(id='mark', meaning='meaning/holy')],
                mark_versions=[first, legacy], style_presets=[dict(id='preset', palette='Old palette')], book_study={})


class HighlightMeaningReadsTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.addCleanup(self.tmp.cleanup)
        self.home = Path(self.tmp.name)
        self.db = connect(self.home)
        self.addCleanup(self.db.close)

    def test_native_cache_retains_immutable_meanings_bible_and_book_versions(self):
        value = archive()
        value['book_study'] = dict(highlights=[dict(id='book-mark', meaning='meaning/holy')], mark_versions=[])
        native.write_book_study(self.home, value)
        path = self.home / 'highlight_meanings.json'
        self.assertTrue(path.exists(), 'native cache dropped the meanings needed for Bible highlight reads')
        self.assertEqual(json.loads(path.read_text())['meaning_versions'], value['meaning_versions'])
        self.assertIn('book-mark', [m['id'] for m in json.loads(path.read_text())['highlights']])

    def test_meanings_command_deduplicates_seeds_and_keeps_heads(self):
        native.write_book_study(self.home, archive())
        parsed = cli.parser().parse_args(['meanings', '--removed'])
        self.assertTrue(parsed.removed)
        command = cli.COMMANDS.get('meanings')
        self.assertIsNotNone(command, 'wol meanings and the MCP read must exist')
        result = command[0](self.db, SimpleNamespace(removed=False), self.home)
        self.assertEqual([m['name'] for m in result['meanings']], ['Set apart'])
        self.assertEqual(len(result['meaning_versions']), 2)
        from server.mcp import TOOLS
        self.assertIn('meanings', TOOLS)

    def test_search_highlight_qualifier_and_meaning_filter_survive_rename(self):
        from server import highlight_meanings
        value = archive(); native.write_book_study(self.home, value)
        mark = dict(id='mark', resource='NASB95', book='Example', chapter=1, start=1, end=1, start_offset=0, end_offset=3,
                    quote='Synthetic words', notebook_id=None, tag_ids=[], color='gold', style='fill', preset_palette='',
                    created_at='2026-10-28T12:00:00Z', updated_at='2026-10-30T12:00:00Z')
        payload = dict(notes=[], highlights=[mark], notebooks=[], tags=[])
        payload = highlight_meanings.add_to(payload, self.home)
        self.assertEqual(payload['highlights'][0]['meaning_name'], 'Holy', 'filing after a rename must retain the original name')
        for query in ['highlight: Holy', 'highlight: "Set apart"']:
            self.assertEqual([r['id'] for r in select(self.db, payload, dict(query=query))], ['mark'])
        definition = check_definition(self.db, dict(view='Highlights', meaning='meaning/holy'))
        self.assertEqual([r['id'] for r in select(self.db, payload, definition)], ['mark'])
        self.assertEqual([r['id'] for r in select(self.db, payload, dict(view='Highlights', palette='Old palette'))], ['mark'])

    def test_explicit_null_is_just_colour_but_missing_inherits_ancestry(self):
        from server import highlight_meanings
        value = archive()
        versions = value['mark_versions']
        self.assertEqual(highlight_meanings.assigned_at('mark', 'meaning/holy', versions), '2026-10-28T12:00:00Z')
        versions[-1]['snapshot'] = json.dumps(dict(uid='mark', meaningUID=None))
        self.assertIsNone(highlight_meanings.assigned_at('mark', 'meaning/holy', versions))

    def test_plain_text_highlight_read_shows_the_name_at_assignment(self):
        result = dict(kind='highlight', id='mark', reference='Example 1:2', changed='2026-10-28T12:00:00Z',
                      notebook=None, tags=[], quote='Synthetic words', body=None,
                      meaning='meaning/holy', meaning_name='Holy')
        self.assertIn('Holy (meaning/holy)', cli.show_search(dict(total=1, results=[result])))

    def test_unknown_concurrent_sibling_resolves_without_mark_cache(self):
        from server import highlight_meanings
        value = archive()
        first = value['mark_versions'][0]
        base = dict(first, id='base', base=None, snapshot=json.dumps(dict(uid='mark')), created_at='2026-10-27T12:00:00Z')
        first['base'] = 'base'
        sibling = dict(first, id='legacy', base='base', snapshot=json.dumps(dict(uid='mark')), created_at='2026-10-30T12:00:00Z')
        value['mark_versions'] = [base, first, sibling]
        value['highlights'][0]['meaning'] = None
        native.write_book_study(self.home, value)
        result = highlight_meanings.add_to(dict(highlights=[dict(id='mark', updated_at=sibling['created_at'])]), self.home)
        self.assertEqual(result['highlights'][0]['meaning'], 'meaning/holy')
        self.assertEqual(result['highlights'][0]['meaning_name'], 'Holy')

    def test_undo_uses_retained_original_assignment_time(self):
        from server import highlight_meanings
        value = archive()
        first = value['mark_versions'][0]
        clear = dict(first, id='clear', base='first', snapshot=json.dumps(dict(uid='mark', meaningUID=None)), created_at='2026-10-30T12:00:00Z')
        undo = dict(first, id='undo', base='clear', created_at='2026-10-31T12:00:00Z', meaning_assigned_at=first['created_at'])
        value['mark_versions'] = [first, clear, undo]
        native.write_book_study(self.home, value)
        result = highlight_meanings.add_to(dict(highlights=[dict(id='mark', updated_at=undo['created_at'])]), self.home)
        self.assertEqual(result['highlights'][0]['meaning_name'], 'Holy')

    def test_undo_source_resolves_when_older_assignment_arrives_later(self):
        from server import highlight_meanings
        value = archive()
        first = value['mark_versions'][0]
        child = dict(first, id='child', base='first', created_at='2026-10-30T12:00:00Z')
        clear = dict(first, id='clear', base='child', snapshot=json.dumps(dict(uid='mark', meaningUID=None)), created_at='2026-10-31T12:00:00Z')
        undo = dict(first, id='undo', base='clear', meaning_source_id='child', created_at='2026-11-01T12:00:00Z')
        value['mark_versions'] = [child, clear, undo]
        native.write_book_study(self.home, value)
        payload = dict(highlights=[dict(id='mark')])
        self.assertEqual(highlight_meanings.add_to(payload, self.home)['highlights'][0]['meaning_name'], 'Set apart')
        value['mark_versions'].append(first)
        native.write_book_study(self.home, value)
        self.assertEqual(highlight_meanings.add_to(payload, self.home)['highlights'][0]['meaning_name'], 'Holy')

    def test_just_colour_and_superseded_answers_do_not_expand_palettes(self):
        from server import highlight_meanings
        value = archive()
        value['meaning_versions'] = [dict(v, from_preset_id=None) for v in value['meaning_versions']]
        def answer(uid, identity, at):
            return dict(id=uid, kind='meaning-review-answer', item_id='preset/preset', detail=json.dumps(dict(meaning=identity, marks=[])), created_at=at)
        value['retained_study_context'] = dict(version=1, events=[answer('old', 'meaning/holy', '2026-10-28T12:00:00Z'), answer('new', None, '2026-10-30T12:00:00Z')])
        native.write_book_study(self.home, value)
        payload = dict(highlights=[dict(id='unrelated', meaning=None), dict(id='mark', meaning='meaning/holy')])
        enriched = highlight_meanings.add_to(payload, self.home)['highlights']
        self.assertEqual(enriched[0]['meaning_palettes'], [])
        self.assertEqual(enriched[1]['meaning_palettes'], [], 'superseded meaning answer no longer maps this preset')
        value['retained_study_context']['events'].append(answer('newest', 'meaning/holy', '2026-10-31T12:00:00Z'))
        native.write_book_study(self.home, value)
        self.assertEqual(highlight_meanings.add_to(payload, self.home)['highlights'][1]['meaning_palettes'], ['Old palette'])

    def test_later_sibling_does_not_move_an_earlier_known_assignment(self):
        from server import highlight_meanings
        def version(uid, parent, day, known):
            snap = dict(uid='m')
            if known:
                snap['meaningUID'] = 'meaning/holy'
            return dict(id=uid, mark_id='m', base=parent, merges=[], snapshot=json.dumps(snap), created_at=f'2026-10-{day}T12:00:00Z')
        versions = [version('root', None, 25, False), version('old-parent', 'root', 26, False),
                    version('first', 'old-parent', 27, True), version('other', 'root', 29, True), version('restyle', 'first', 30, True)]
        self.assertEqual(highlight_meanings.assigned_at('m', 'meaning/holy', versions), '2026-10-27T12:00:00Z')

    def test_restyle_source_keeps_pending_concurrent_assignment_on_late_arrival(self):
        from server import highlight_meanings
        value = archive()
        value['meaning_versions'][1]['created_at'] = '2026-10-27T12:00:00Z'
        parent = dict(value['mark_versions'][0], base='base', created_at='2026-10-26T12:00:00Z')
        base = dict(parent, id='base', base=None, snapshot=json.dumps(dict(uid='mark')), created_at='2026-10-25T12:00:00Z')
        child = dict(parent, id='child', base='first', created_at='2026-10-28T12:00:00Z')
        legacy = dict(base, id='legacy', base='base', created_at='2026-10-29T12:00:00Z')
        restyle = dict(parent, id='restyle', base='legacy', merges=['child'], meaning_source_id='child', created_at='2026-10-30T12:00:00Z')
        for siblings in [[child, legacy], [legacy, child]]:
            value['mark_versions'] = [base, *siblings, restyle]
            native.write_book_study(self.home, value)
            self.assertEqual(highlight_meanings.add_to(dict(highlights=[dict(id='mark')]), self.home)['highlights'][0]['meaning_name'], 'Set apart')
            value['mark_versions'].append(parent)
            native.write_book_study(self.home, value)
            self.assertEqual(highlight_meanings.assigned_at('mark', 'meaning/holy', value['mark_versions']), parent['created_at'])
            self.assertEqual(highlight_meanings.add_to(dict(highlights=[dict(id='mark')]), self.home)['highlights'][0]['meaning_name'], 'Holy')
