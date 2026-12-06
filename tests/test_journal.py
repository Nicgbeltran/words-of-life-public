"""The journal's Python side (lane journal, docs/lanes/journal.md): a journal day is a sermon record
whose id is `journal-<day>`, and no reader of sermon rows may show, count, place or name it as a sermon.
Synthetic data only, in temporary folders."""
import copy
import io
import json
import sqlite3
import unittest
from datetime import datetime
from unittest import mock
import test_store as fixture
from server import booknotes, cli, handwriting, history, journal, leaves, mcp, sermon_record
from test_native_export import NATIVE

DAY = '2026-12-02'
UID = 'journal-' + DAY
LEAF = 'leaf/' + leaves._uid([UID])
PAGE = '0a0a0a0a-0000-4000-8000-0000000000aa'


def row(uid, **values):
    """A sermon record as the archive writes one for a journal day: nothing but its id and dates."""
    base = dict(id=uid, title='', speaker='', speaker_reads='', held_on=None, passage=None, passage_book='', passage_chapter=0,
                passage_verse=None, passage_end_chapter=None, passage_end_verse=None, started_at='2026-12-02T15:00:00.000Z',
                deleted_at=None, created_at='2026-12-02T14:59:00.000Z', updated_at='2026-12-02T15:00:00.000Z')
    return dict(base, **values)


def cite(uid, ident, reference, verse, position, **values):
    return dict(dict(id=ident, sermon_id=uid, book='Example', chapter=1, verse=verse, end_chapter=None, end_verse=None,
                     reference=reference, position=position, note_id=None, removed_at=None, cited_at='2026-12-02T15:05:00.000Z',
                     created_at='2026-12-02T15:05:00.000Z', updated_at='2026-12-02T15:05:00.000Z'), **values)


def journal_study():
    """The golden native archive with a journal: a written day (a page, two cited passages, a typed
    page and a Bible note put in it), a day only opened, a day in Trash, and a day two devices each
    made, one copy of it since moved to Trash."""
    study = json.loads(NATIVE.read_text())
    sermons = study['sermon_study']
    # The fixture's own journal day (the native tests write one in) is taken out first: these tests build theirs.
    sermons['sermons'] = [r for r in sermons['sermons'] if not str(r.get('id', '')).startswith('journal-')]
    sermons['passages'] = [r for r in sermons['passages'] if not str(r.get('sermon_id', '')).startswith('journal-')]
    for key in ('writing_leaves', 'writing_pieces'):
        study[key] = [r for r in study.get(key, []) if not str(r.get('session_id') or '').startswith('journal-')]
    bible_note = study['notes'][0]
    sermons['sermons'] += [
        # A stray main passage on the written day's row: it must place nothing.
        row(UID, passage='Example 1:2', passage_book='Example', passage_chapter=1, passage_verse=2),
        row('journal-2026-12-01', started_at=None),
        row('journal-2026-11-30', deleted_at='2026-12-01T09:00:00.000Z', updated_at='2026-12-01T09:00:00.000Z'),
        row('journal-2026-11-29', updated_at='2026-11-29T08:00:00.000Z'),
        row('journal-2026-11-29', deleted_at='2026-11-30T08:00:00.000Z', updated_at='2026-11-30T08:00:00.000Z'),
        row('journal-not-a-day'),
    ]
    sermons['passages'] += [
        cite(UID, 'cite-b', 'Example 1:4', 4, 1),
        cite(UID, 'cite-a', 'Example 1:2', 2, 0),
        cite(UID, 'cite-again', 'Example 1:4', 4, 2),
        cite(UID, 'cite-gone', 'Example 1:1', 1, 3, removed_at='2026-12-02T16:00:00.000Z'),
    ]
    typed = copy.deepcopy(sermons['notes'][0])
    typed.update(id='journal-typed-page', resource='session:' + UID, revision='journal-typed-revision', created_at='2026-12-02T15:10:00.000Z')
    revision = copy.deepcopy(next(r for r in sermons['revisions'] if r['note_id'] == sermons['notes'][0]['id']))
    revision.update(id='journal-typed-revision', note_id=typed['id'], body='Waiting on the Lord this morning', parent=None,
                    created_at='2026-12-02T15:10:00.000Z')
    sermons['notes'].append(typed); sermons['revisions'].append(revision)
    entry = copy.deepcopy(sermons['entries'][0])
    sermons['entries'] += [dict(entry, id=UID + '/' + typed['id'], sermon_id=UID, note_id=typed['id'], created_at='2026-12-02T15:10:00.000Z'),
                           dict(entry, id=UID + '/' + bible_note['id'], sermon_id=UID, note_id=bible_note['id'], part='study',
                                created_at='2026-12-02T15:11:00.000Z')]
    # Its page, on the record's own leaf. The leaf's row claims a verse (as a stray sync might): ignored.
    study['writing_leaves'].append(dict(id=LEAF, kind='sermon', session_id=UID, note_id=None, resource='NASB95', book='Example', chapter=1,
                                        after_verse=2, order=0, min_height=0, title='', removed_at=None, quote='', context_before='',
                                        context_after='', device='', source_hash='', created_at='2026-12-02T15:00:00.000Z',
                                        updated_at='2026-12-02T15:00:00.000Z'))
    stroke = dict(id='journal-stroke', kind='stroke', body=dict(tool='pen', color='ink', size=4, points=[[100, 700, .5], [220, 760, .5]]))
    heading = dict(id='journal-heading/0', kind='text', body=dict(x=60, y=24, width=232, size=30, color='ink', text='Scripture', bold=True, padding=4))
    study['writing_pieces'].append(dict(id='journal-piece', place_id=LEAF, place_kind='leaf', space='drawing-1000', session_id=UID, note_id=None,
                                        page_id=PAGE, elements=[heading, stroke], replaces={}, source_record_id=None, resource='NASB95',
                                        book='Example', chapter=1, start=2, end=2, page_geometry=dict(width=1900, height=6000, paper='plain'),
                                        created_at='2026-12-02T15:00:01.000Z'))
    return study


class JournalRuleTests(unittest.TestCase):
    def test_the_id_names_a_checked_day_and_nothing_else_is_a_journal_day(self):
        self.assertTrue(journal.is_journal(UID))
        self.assertEqual(journal.journal_day(UID), DAY)
        self.assertEqual(journal.uid(DAY), UID)
        for other in ('6a292687-bf4a-4d83-83b8-1be9b8226c0f', 'Journal-2026-12-02', '', None, 7):
            self.assertFalse(journal.is_journal(other), other)
            self.assertIsNone(journal.journal_day(other), other)
        # A journal id whose day isn't one is still never a sermon, and names no day.
        for bad in ('journal-2026-13-01', 'journal-2026-02-30', 'journal-2026-12-2', 'journal-20261202', 'journal-not-a-day'):
            self.assertTrue(journal.is_journal(bad), bad)
            self.assertIsNone(journal.journal_day(bad), bad)
        self.assertIsNone(journal.uid('2 December 2026'))

    def test_the_title_reads_as_the_apps(self):
        self.assertEqual(journal.title(DAY), 'Journal, 2 December 2026')
        self.assertEqual(journal.title('2027-01-09'), 'Journal, 9 January 2027')
        self.assertEqual(journal.title(None), 'Journal')
        self.assertEqual(journal.title('someday'), 'Journal')
        self.assertEqual(journal.label(UID), 'Journal · 2 December 2026')

    def test_the_day_turns_at_three_in_the_morning(self):
        self.assertEqual(journal.today(datetime(2026, 12, 3, 0, 30)), '2026-12-02')
        self.assertEqual(journal.today(datetime(2026, 12, 3, 2, 59, 59)), '2026-12-02')
        self.assertEqual(journal.today(datetime(2026, 12, 3, 3, 0)), '2026-12-03')
        self.assertEqual(journal.today(datetime(2026, 12, 3, 23, 59)), '2026-12-03')
        self.assertEqual(journal.today(datetime(2027, 1, 1, 1, 0)), '2026-12-31')

    def test_two_rows_of_one_id_have_one_winner(self):
        live = row(UID, updated_at='2026-12-02T15:00:00.000Z')
        gone = row(UID, updated_at='2026-12-02T16:00:00Z', deleted_at='2026-12-02T16:00:00Z')
        # The newest change wins, whichever comes first in the store: here the day is in Trash.
        for rows in ([live, gone], [gone, live]):
            self.assertEqual(journal.resolve(rows), [gone])
        # Restored later on the other device: the live copy is the newer one.
        restored = row(UID, updated_at='2026-12-02T17:00:00.250Z')
        for rows in ([restored, gone], [gone, restored]):
            self.assertEqual(journal.resolve(rows), [restored])
        # The same change time in two spellings: then the earliest made.
        first = row(UID, updated_at='2026-12-02T15:00:00Z', created_at='2026-12-02T14:00:00.000Z', title='first')
        second = row(UID, updated_at='2026-12-02T15:00:00.000Z', created_at='2026-12-02T14:30:00.000Z', title='second')
        for rows in ([first, second], [second, first]):
            self.assertEqual(journal.resolve(rows), [first])
        # Made and changed at the same moments: the one with the later deleted_at.
        kept, binned = row(UID), row(UID, deleted_at='2026-12-02T18:00:00.000Z')
        later = row(UID, deleted_at='2026-12-02T19:00:00.000Z')
        for rows in ([kept, binned, later], [later, binned, kept], [binned, later, kept]):
            self.assertEqual(journal.resolve(rows), [later])

    def test_resolve_keeps_one_row_for_each_id_in_their_order(self):
        a, b = row('sermon-a'), row('sermon-b')
        rows = [a, row(UID, updated_at='2026-12-01T00:00:00Z'), b, row(UID, updated_at='2026-12-02T00:00:00Z', title='newer')]
        self.assertEqual([(r['id'], r['title']) for r in journal.resolve(rows)], [('sermon-a', ''), (UID, 'newer'), ('sermon-b', '')])
        self.assertEqual(journal.resolve([]), [])
        self.assertEqual(journal.resolve(None), [])


class JournalArchiveTests(unittest.TestCase):
    """The readers that take the archive itself (no data home)."""

    def test_days_are_listed_newest_first_with_their_passages(self):
        study = journal_study()
        days = journal.days(study)
        self.assertEqual([d['id'] for d in days], [UID])
        day = days[0]
        self.assertEqual((day['day'], day['title'], day['written'], day['in_trash']), (DAY, 'Journal, 2 December 2026', True, False))
        # In order, the removed one left out, the same passage once.
        self.assertEqual(day['cited'], ['Example 1:2', 'Example 1:4'])
        self.assertEqual((day['started_at'], day['deleted_at']), ('2026-12-02T15:00:00.000Z', None))
        self.assertNotIn('passage', day, 'a journal day has no main passage, whatever a row says')
        self.assertNotIn('pages', day)
        # A day only opened comes when asked for; so do the days in Trash, the twice-made one resolved.
        self.assertEqual([d['id'] for d in journal.days(study, unwritten=True)], [UID, 'journal-2026-12-01'])
        self.assertEqual([d['id'] for d in journal.days(study, trash=True)], ['journal-2026-11-30', 'journal-2026-11-29'])
        self.assertEqual([d['id'] for d in journal.days(study, limit=0)], [])
        self.assertEqual(journal.days(study['sermon_study']), days, 'the section alone reads the same')

    def test_one_day_by_its_date_or_today(self):
        study = journal_study()
        self.assertEqual([d['id'] for d in journal.days(study, day=DAY)], [UID])
        opened = journal.days(study, day='2026-12-01')
        self.assertEqual([(d['id'], d['written'], d['started_at']) for d in opened], [('journal-2026-12-01', False, None)])
        self.assertEqual(journal.days(study, day='2026-11-30'), [], 'a day in Trash only when asked')
        self.assertEqual([d['id'] for d in journal.days(study, day='2026-11-30', trash=True)], ['journal-2026-11-30'])
        self.assertEqual(journal.days(study, day='2026-11-29'), [], 'the newer copy of the twice-made day is in Trash')
        self.assertEqual(journal.days(study, day='2026-10-04'), [])
        # 00:30 on the 3rd is still the 2nd's page.
        self.assertEqual([d['id'] for d in journal.days(study, day='today', now=datetime(2026, 12, 3, 0, 30))], [UID])
        self.assertEqual(journal.days(study, day='today', now=datetime(2026, 12, 3, 3, 0)), [])
        for bad in ('yesterday', '2026-12-2', 'journal-2026-12-02'):
            with self.assertRaises(ValueError):
                journal.days(study, day=bad)

    def test_pages_come_from_the_leaf_reader(self):
        study = journal_study()
        day = journal.days(study, day=DAY, pages=True)[0]
        self.assertEqual([(p['id'], p['leaf_id'], p['width'], p['height'], p['paper'], p['strokes'], p['texts']) for p in day['pages']],
                         [(PAGE, LEAF, 1900, 6000, 'plain', 1, ['Scripture'])])
        expected = leaves.project(study, session=UID)[0]['pages'][0]
        self.assertEqual({k: day['pages'][0][k] for k in expected}, expected, 'the page as the leaf read gives it')
        self.assertEqual([e['id'] for e in day['pages'][0]['elements']], ['journal-heading/0', 'journal-stroke'])

    def test_the_leaf_is_on_no_chapter_of_the_bible(self):
        study = journal_study()
        mine = [r for r in leaves.project(study) if r.get('session_id') == UID]
        self.assertEqual([(r['id'], r['book'], r['chapter'], r['after_verse']) for r in mine], [(LEAF, '', 0, 0)])
        chapter = dict(resource='NASB95', book='Example', chapter=1, start=1, end=999)
        # A sermon's own leaf is still placed by its main passage (Example 1:1), though its row has no place.
        sermon = study['sermon_study']['sermons'][0]
        sermon_leaf = 'leaf/' + leaves._uid([sermon['id']])
        study['writing_leaves'].append(dict(id=sermon_leaf, kind='sermon', session_id=sermon['id'], note_id=None, resource='NASB95',
                                            book='', chapter=0, after_verse=0, order=0, removed_at=None))
        on_chapter = [r['id'] for r in leaves.project(study, ref=chapter)]
        self.assertNotIn(LEAF, on_chapter)
        self.assertIn(sermon_leaf, on_chapter)
        self.assertEqual([(r['book'], r['chapter'], r['after_verse']) for r in leaves.project(study, session=sermon['id']) if r['id'] == sermon_leaf],
                         [('Example', 1, 1)])
        # The same from the unplaced row a journal day's leaf really has.
        for leaf in study['writing_leaves']:
            if leaf['id'] == LEAF:
                leaf.update(book='', chapter=0, after_verse=0)
        self.assertEqual([(r['book'], r['chapter']) for r in leaves.project(study, session=UID)], [('', 0)])
        self.assertNotIn(LEAF, [r['id'] for r in leaves.project(study, ref=chapter)])

    def test_two_rows_of_one_sermon_id_resolve_for_the_leaf_reader(self):
        study = journal_study()
        rows = study['sermon_study']['sermons']
        live = next(r for r in rows if r['id'] == UID)
        gone = dict(live, deleted_at='2026-12-02T20:00:00.000Z', updated_at='2026-12-02T20:00:00.000Z')
        # The newer copy is in Trash: no page, whichever row comes last in the store.
        for order in ([live, gone], [gone, live]):
            study['sermon_study']['sermons'] = [r for r in rows if r['id'] != UID] + order
            self.assertEqual(leaves.project(study, session=UID), [])
            self.assertEqual(journal.days(study, day=DAY), [])
            self.assertEqual([d['id'] for d in journal.days(study, day=DAY, trash=True)], [UID])
        # The newer copy is live: the page shows.
        older = dict(gone, updated_at='2026-12-02T14:59:30.000Z')
        for order in ([live, older], [older, live]):
            study['sermon_study']['sermons'] = [r for r in rows if r['id'] != UID] + order
            self.assertEqual([r['id'] for r in leaves.project(study, session=UID)], [LEAF])

    def test_verse_story_never_lists_a_journal_day(self):
        study = journal_study()
        sermon = study['sermon_study']['sermons'][0]['id']
        data = {key: study.get(key) for key in history.KEYS if study.get(key) is not None}
        for verses in ((1, 1), (2, 2), (4, 4), (1, 999)):
            reference = dict(resource='NASB95', book='Example', chapter=1, start=verses[0], end=verses[1])
            story = history.verse_story(data, reference)
            self.assertFalse([r for r in story if UID in json.dumps(r)], verses)
            self.assertFalse([r for r in story if r.get('item') in (LEAF, 'journal-piece')], verses)
        # The sermon's own citation of 1:4 is still an event there; the journal cited 1:4 too.
        story = history.verse_story(data, dict(resource='NASB95', book='Example', chapter=1, start=4, end=4))
        self.assertEqual([r['item'] for r in story if r['kind'] == 'sermon'], [sermon])
        # And the day's page isn't on the chapter as it was on any date.
        state = history.page_state(data, history.cutoff('2026-12-31'), dict(resource='NASB95', book='Example', chapter=1, start=1, end=999))
        self.assertNotIn(LEAF, [r['id'] for r in state['leaves']])


class JournalNativeTests(unittest.TestCase):
    """`wol` and the MCP tools over the copy server.native keeps of the Mac app's archive."""
    setUp = fixture.native_setUp
    tearDown = fixture.StoreTests.tearDown

    def start(self, study=None):
        self.study = study or journal_study()
        archive = self.root / 'Native/Archive/study.json'
        archive.parent.mkdir(parents=True, exist_ok=True)
        archive.write_text(json.dumps(self.study))
        for patch in [mock.patch('server.native.ARCHIVE', archive), mock.patch('server.native.CACHE', self.root / 'cache'),
                      mock.patch('server.native.INBOX', self.root / 'Native/Inbox'), mock.patch('server.native.DEFAULT_SOURCE', self.source),
                      mock.patch('server.native.REFERENCE', self.root / 'no-reference')]:
            patch.start()
            self.addCleanup(patch.stop)
        from server import native
        self.home = native.native_home()

    def wol(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        self.assertEqual(cli.main(['--native', *argv], out, err), 0, err.getvalue())
        return out.getvalue()

    def tool(self, name, arguments):
        mcp.NATIVE = True
        try:
            return mcp.call_tool(self.root / 'unused', name, arguments)
        finally:
            mcp.NATIVE = False

    def index(self, lines):
        """The device's handwriting index beside the archive, holding these (place, element, piece, words)."""
        folder = self.root / 'Native/Handwriting'
        folder.mkdir()
        db = sqlite3.connect(folder / 'pieces.sqlite3')
        db.executescript('CREATE TABLE meta(key TEXT PRIMARY KEY,value TEXT); CREATE TABLE place_reads(place_uid TEXT); '
                         'CREATE TABLE place_elements(place_uid TEXT,element_id TEXT); CREATE TABLE lines(place_uid TEXT,line_number INTEGER,payload TEXT);')
        for number, (place, elements, piece, words) in enumerate(lines):
            db.execute('INSERT INTO place_reads VALUES(?)', (place,))
            db.executemany('INSERT INTO place_elements VALUES(?,?)', [(place, e) for e in elements])
            line = dict(id='line-%d' % number, reading=dict(text=words, x=0, y=0, width=20, height=20), elementIDs=elements[-1:], pieceUIDs=[piece])
            db.execute('INSERT INTO lines VALUES(?,?,?)', (place, 0, json.dumps(line)))
        db.commit(); db.close()

    def test_my_sermons_leaves_journal_days_out(self):
        self.start()
        listed = json.loads(self.wol('my-sermons', '--json'))['sermons']
        self.assertEqual([s['title'] for s in listed], ['Grace heard'])
        self.assertEqual(json.loads(self.wol('my-sermons', '--trash', '--json'))['sermons'], [])
        self.assertEqual(json.loads(self.wol('my-sermons', '--search', 'journal', '--json'))['sermons'], [])
        # A passage only the journal day cited finds no sermon; one the sermon cited finds the sermon alone.
        self.assertEqual(json.loads(self.wol('my-sermons', '--search', 'example 1:2', '--json'))['sermons'], [])
        self.assertEqual([s['title'] for s in json.loads(self.wol('my-sermons', '--search', 'example 1:4', '--json'))['sermons']], ['Grace heard'])
        self.assertNotIn('Journal', self.wol('my-sermons'))
        self.assertEqual([s['id'] for s in sermon_record.listing(self.home)], [listed[0]['id']])
        # Not by its ID, a start of it, or its title either.
        for ref in (UID, 'journal-2026', 'Journal, 2 December 2026', 'Sermon'):
            out, err = io.StringIO(), io.StringIO()
            self.assertNotEqual(cli.main(['--native', 'my-sermons', ref], out, err), 0, ref)
            self.assertIn('No sermon', err.getvalue() + out.getvalue())
            with self.assertRaises(ValueError):
                sermon_record.find(self.home, ref)
        got = self.tool('my_sermons', {})
        self.assertEqual([s['title'] for s in got['structuredContent']['sermons']], ['Grace heard'])
        self.assertTrue(self.tool('my_sermons', {'sermon': UID})['isError'])
        # Counted as journal days, never as sermons or sermon pages.
        status = json.loads(self.wol('status', '--json'))
        self.assertEqual((status['sermons'], status['sermon_pages'], status['journal_days'], status['notes_on_books']), (1, 1, 1, 1))
        text = self.wol('status')
        self.assertIn('Sermons heard: 1 (1 pages written in them)', text)
        self.assertIn('Journal: 1 day written', text)

    def test_two_rows_of_one_sermon_resolve_in_my_sermons(self):
        study = journal_study()
        sermon = study['sermon_study']['sermons'][0]
        study['sermon_study']['sermons'].append(dict(sermon, title='Grace heard again', updated_at='2026-11-23T00:00:00.000Z'))
        self.start(study)
        self.assertEqual([s['title'] for s in json.loads(self.wol('my-sermons', '--json'))['sermons']], ['Grace heard again'])
        self.assertEqual(json.loads(self.wol('my-sermons', sermon['id'], '--json'))['sermon']['title'], 'Grace heard again')
        self.assertEqual(json.loads(self.wol('status', '--json'))['sermons'], 1)

    def test_wol_journal_and_the_tool_return_the_day_with_its_passages(self):
        self.start()
        listed = json.loads(self.wol('journal', '--json'))
        self.assertEqual([(d['id'], d['day'], d['title'], d['cited']) for d in listed['days']],
                         [(UID, DAY, 'Journal, 2 December 2026', ['Example 1:2', 'Example 1:4'])])
        self.assertEqual((listed['total'], listed['trash'], listed['day']), (1, False, None))
        self.assertNotIn('Grace heard', json.dumps(listed), 'the journal read holds no sermon')
        text = self.wol('journal')
        self.assertEqual(text.strip().split('\n'), ['Journal, 2 December 2026', '  Cited: Example 1:2, Example 1:4'])
        one = json.loads(self.wol('journal', DAY, '--pages', '--json'))
        self.assertEqual(one['day'], DAY)
        self.assertEqual([(p['id'], p['strokes'], p['texts']) for p in one['days'][0]['pages']], [(PAGE, 1, ['Scripture'])])
        self.assertIn('Page 1: 1 strokes, 1900 × 6000 (plain; leaf ' + LEAF + ')', self.wol('journal', DAY, '--pages'))
        self.assertIn('Typed: Scripture', self.wol('journal', DAY, '--pages'))
        self.assertEqual([d['id'] for d in json.loads(self.wol('journal', '--trash', '--json'))['days']], ['journal-2026-11-30', 'journal-2026-11-29'])
        self.assertIn('[in Trash]', self.wol('journal', '--trash'))
        self.assertEqual(json.loads(self.wol('journal', '--limit', '0', '--json'))['days'], [])
        self.assertIn('opened, nothing written', self.wol('journal', '2026-12-01'))
        self.assertEqual(self.wol('journal', '2026-10-04').strip(), 'No journal page for 4 October 2026.')
        out, err = io.StringIO(), io.StringIO()
        self.assertNotEqual(cli.main(['--native', 'journal', 'last tuesday'], out, err), 0)
        self.assertIn('yyyy-MM-dd', err.getvalue() + out.getvalue())
        # "today" is the journal's day, which turns at 3 a.m.
        with mock.patch('server.journal.time.time', return_value=datetime(2026, 12, 3, 0, 30).timestamp()):
            today = json.loads(self.wol('journal', 'today', '--json'))
            self.assertEqual((today['today'], today['day'], [d['id'] for d in today['days']]), (DAY, DAY, [UID]))
            got = self.tool('journal', {'day': 'today', 'pages': True})
        self.assertFalse(got['isError'], got)
        day = got['structuredContent']['days'][0]
        self.assertEqual((day['id'], day['cited'], day['pages'][0]['leaf_id']), (UID, ['Example 1:2', 'Example 1:4'], LEAF))
        # The tool, as registered: a read, with the four arguments.
        title, description, spec, hints, command, _ = mcp.TOOLS['journal']
        self.assertEqual((command, hints, sorted(spec['properties'])), ('journal', mcp.READ, ['day', 'limit', 'pages', 'trash']))
        self.assertTrue(description.startswith("The author's journal: a page for every day"))
        self.assertIn('journal', cli.COMMANDS)
        self.assertIn('journal', [t['name'] for t in mcp.tool_list()])
        got = self.tool('journal', {})
        self.assertEqual([d['id'] for d in got['structuredContent']['days']], [UID])
        self.assertNotIn('pages', got['structuredContent']['days'][0])
        self.assertEqual([d['id'] for d in self.tool('journal', {'trash': True, 'limit': 1})['structuredContent']['days']], ['journal-2026-11-30'])
        self.assertTrue(self.tool('journal', {'day': 'soon'})['isError'])
        self.assertTrue(self.tool('journal', {'sermon': UID})['isError'], 'no argument of a sermon read')

    def test_history_and_leaves_keep_the_day_off_the_chapter(self):
        self.start()
        sermon = self.study['sermon_study']['sermons'][0]['id']
        for reference in ('Example 1:2', 'Example 1:4', 'Example 1'):
            story = json.loads(self.wol('history', reference, '--json'))['story']
            self.assertNotIn(UID, json.dumps(story), reference)
        story = json.loads(self.wol('history', 'Example 1:4', '--json'))['story']
        self.assertEqual([r['item'] for r in story if r['kind'] == 'sermon'], [sermon])
        got = self.tool('verse_history', {'reference': 'Example 1:2'})
        self.assertFalse(got['isError'], got)
        self.assertNotIn(UID, json.dumps(got['structuredContent']))
        self.assertNotIn(UID, self.wol('leaves', 'Example 1', '--json'))
        self.assertNotIn(UID, self.wol('asof', '2026-12-31', '--passage', 'Example 1', '--json'))
        every = json.loads(self.wol('leaves', '--json'))['leaves']
        self.assertEqual([(r['book'], r['chapter'], r['after_verse']) for r in every if r.get('session_id') == UID], [('', 0, 0)])

    def test_handwriting_labels_the_day_journal(self):
        self.start()
        sermon = self.study['sermon_study']['sermons'][0]['id']
        sermon_leaf = next(p['place_id'] for p in self.study['writing_pieces'] if p['id'] == 'fixture-sermon-leaf-piece')
        self.index([(LEAF + '|' + PAGE, ['journal-heading/0', 'journal-stroke'], 'journal-piece', 'Morning lantern'),
                    (sermon_leaf + '|fixture-sermon-drop', [e['id'] for p in self.study['writing_pieces'] if p['id'] == 'fixture-sermon-leaf-piece'
                                                             for e in p['elements']], 'fixture-sermon-leaf-piece', 'Sunday lantern')])
        found = handwriting.read(self.home, 'lantern')
        kinds = {h['text']: (h['kind'], h['session_id'], h['book'], h['chapter'], h['verse']) for h in found['hits']}
        self.assertEqual(kinds['Morning lantern'], ('Journal', UID, '', 0, 0))
        self.assertEqual(kinds['Sunday lantern'][:2], ('Sermons', sermon))
        self.assertEqual([h['text'] for h in handwriting.read(self.home, facet='Journal')['hits']], ['Morning lantern'])
        self.assertEqual([h['text'] for h in handwriting.read(self.home, 'lantern', facet='Sermons')['hits']], ['Sunday lantern'])
        self.assertEqual(handwriting.read(self.home, 'lantern', where='Example')['total'], 1, 'a journal page is in no book of the Bible')
        self.assertEqual(self.wol('handwriting', 'morning').strip(), 'Journal, 2 December 2026 · Journal — Morning lantern')
        self.assertEqual(json.loads(self.wol('handwriting', '--kind', 'Journal', '--json'))['total'], 1)
        got = self.tool('handwriting', {'kind': 'Journal'})
        self.assertEqual([h['kind'] for h in got['structuredContent']['hits']], ['Journal'])
        # The journal read gives the day its lines.
        day = json.loads(self.wol('journal', DAY, '--pages', '--json'))['days'][0]
        self.assertEqual((day['handwriting_state'], [h['text'] for h in day['handwriting']]), (found['state'], ['Morning lantern']))
        self.assertIn('Handwriting: Morning lantern', self.wol('journal', DAY, '--pages'))
        # A day in Trash takes its handwriting with it, by the winner of its rows.
        rows = self.study['sermon_study']['sermons']
        live = next(r for r in rows if r['id'] == UID)
        rows.append(dict(live, deleted_at='2026-12-02T20:00:00.000Z', updated_at='2026-12-02T20:00:00.000Z'))
        self.start(self.study)
        self.assertEqual([h['text'] for h in handwriting.read(self.home, 'lantern')['hits']], ['Sunday lantern'])

    def test_a_typed_page_of_a_journal_day_reads_as_journal(self):
        self.start()
        found = json.loads(self.wol('search', 'waiting', '--json'))['results']
        self.assertEqual([(r['id'], r['reference']) for r in found], [('journal-typed-page', 'Journal · 2 December 2026')])
        note = json.loads(self.wol('note', 'journal-typed-page', '--json'))
        self.assertEqual((note['journal'], note['reference'], note['on_a_book']), (DAY, 'Journal · 2 December 2026', False))
        self.assertNotIn('sermon', note)
        self.assertNotIn('Sermon', self.wol('note', 'journal-typed-page'))
        places = booknotes.Places(self.home)
        try:
            self.assertEqual(places.book('session:' + UID), 'Journal · 2 December 2026')
            self.assertEqual(places.book('session:journal-2026-12-09'), 'Journal · 9 December 2026', 'a day whose row has not come yet')
            self.assertTrue(places.book('session:' + self.study['sermon_study']['sermons'][0]['id']).startswith('Sermon · Grace heard'))
        finally:
            places.close()
        self.assertEqual(booknotes.sermon_label(dict(id=UID, title='', speaker='', held_on=None)), 'Journal · 2 December 2026')


if __name__ == '__main__':
    unittest.main()
