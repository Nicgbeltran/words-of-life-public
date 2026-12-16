import hashlib
import math
import json
import tempfile
import threading
import unittest
import urllib.request
from datetime import date, datetime, timedelta, timezone
from http.server import HTTPServer
from pathlib import Path
from server import daily
from server.app import Handler
from server.store import SCHEMA_VERSION, connect, export_study, highlight, import_source, restore_study, save_note
from test_store import SOURCE

# Two more synthetic chapters, so plans and links have somewhere to go.
MORE = '''---
book: "Example"
chapter: {n}
testament: OT
book_order: 1
verses: 2
translation: NASB95
type: scripture
---
# Example {n}
Example {n}:1 — Chapter {n} opening words. ^v1
Example {n}:2 — Chapter {n} closing words. ^v2
'''
DAY = date(2026, 10, 4)


def day(offset=0):
    return (DAY + timedelta(days=offset)).isoformat()


class DailyTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        self.root = Path(self.temp.name)
        source = self.root / 'source'
        source.mkdir()
        (source / 'Example 01.md').write_text(SOURCE)
        for n in (2, 3):
            (source / f'Example 0{n}.md').write_text(MORE.format(n=n))
        self.db = connect(self.root / 'data')
        import_source(self.db, source)
        self.hash = hashlib.sha256(SOURCE.encode()).hexdigest()
        self.anchor = dict(resource='NASB95', book='Example', chapter=1, start=1, end=1, source_hash=self.hash)

    def tearDown(self):
        self.db.close()
        self.temp.cleanup()

    def note(self, body, start=1, start_offset=0, end_offset=5):
        return save_note(self.db, {**self.anchor, 'start': start, 'end': start, 'start_offset': start_offset,
                                   'end_offset': end_offset, 'body': body})

    def test_schema_8_upgrade_backs_up_and_keeps_everything(self):
        self.note('Before the upgrade')
        self.db.executescript('''DROP TABLE review_items; DROP TABLE reading_log; DROP TABLE reading_plans;
            DROP TABLE memory_verses; DROP TABLE passage_links; ALTER TABLE notebooks DROP COLUMN description;
            ALTER TABLE tags DROP COLUMN description; DROP TABLE topic_study_items; DROP TABLE topic_studies;
            PRAGMA user_version=7;''')
        self.db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], SCHEMA_VERSION)
        self.assertTrue((self.root / 'data/before-daily-study-upgrade.sqlite3').exists())
        self.assertEqual(daily.review_today(self.db, {'today': day()})['cards'][0]['body'], 'Before the upgrade')
        self.assertIn('description', [c[1] for c in self.db.execute('PRAGMA table_info(notebooks)')])

    def test_daily_review_schedules_and_undoes(self):
        notes = [self.note(f'Thought {i}', start_offset=i, end_offset=i + 3) for i in range(7)]
        first = daily.review_today(self.db, {'today': day()})
        self.assertEqual(len(first['cards']), daily.DAILY_CARDS)
        self.assertEqual(first['waiting'], 7)
        # A different, stable order each day.
        self.assertEqual([c['id'] for c in first['cards']], [c['id'] for c in daily.review_today(self.db, {'today': day()})['cards']])
        card = first['cards'][0]
        result = daily.review_action(self.db, {'type': 'note', 'id': card['id'], 'action': 'keep', 'today': day()})
        self.assertEqual((result['interval_days'], result['due_on']), (14, day(14)))
        after = daily.review_today(self.db, {'today': day()})
        self.assertEqual((after['reviewed_today'], len(after['cards'])), (1, daily.DAILY_CARDS - 1))
        self.assertNotIn(card['id'], [c['id'] for c in after['cards']])
        self.assertEqual(len(daily.review_today(self.db, {'today': day(), 'more': 1})['cards']), 6)
        # Due again in two weeks, then spaced further each time it is kept.
        self.assertIn(card['id'], [c['id'] for c in daily.review_today(self.db, {'today': day(14)})['cards'][:1]])
        self.assertEqual(daily.review_action(self.db, {'type': 'note', 'id': card['id'], 'action': 'keep', 'today': day(14)})['interval_days'], 35)
        self.assertEqual(daily.review_action(self.db, {'type': 'note', 'id': card['id'], 'action': 'sooner', 'today': day(49)})['interval_days'], 18)
        # Never again, then undone back to the state the card showed.
        other = notes[1]['id']
        before = daily.review_today(self.db, {'today': day()})
        shown = next(c for c in before['cards'] + [{'id': other, 'review': None}] if c['id'] == other)
        daily.review_action(self.db, {'type': 'note', 'id': other, 'action': 'retire', 'today': day()})
        self.assertNotIn(other, [c['id'] for c in daily.review_today(self.db, {'today': day(400), 'more': 5})['cards']])
        daily.review_action(self.db, {'type': 'note', 'id': other, 'action': 'undo', 'previous': shown['review']})
        self.assertIsNone(self.db.execute('SELECT 1 FROM review_items WHERE item_id=?', (other,)).fetchone())
        with self.assertRaises(ValueError):
            daily.review_action(self.db, {'type': 'note', 'id': 'missing', 'action': 'keep'})

    def test_highlights_with_notes_come_back_once(self):
        mark = highlight(self.db, {**self.anchor, 'start_offset': 0, 'end_offset': 5, 'color': 'gold'})
        alone = highlight(self.db, {**self.anchor, 'start': 2, 'end': 2, 'start_offset': 0, 'end_offset': 7, 'color': 'blue'})
        save_note(self.db, {**self.anchor, 'start_offset': 0, 'end_offset': 5, 'highlight_id': mark['id'], 'body': 'On the mark'})
        cards = daily.review_today(self.db, {'today': day(), 'more': 1})['cards']
        self.assertEqual(sorted(c['item_type'] for c in cards), ['highlight', 'note'])
        self.assertEqual(next(c for c in cards if c['item_type'] == 'highlight')['id'], alone['id'])

    def test_on_this_day(self):
        old = self.note('Written a year ago')
        self.note('Written today')
        last_year = datetime(2025, 10, 5, 15, tzinfo=timezone.utc).isoformat()
        self.db.execute('UPDATE notes SET created_at=? WHERE id=?', (last_year, old['id']))
        self.db.commit()
        found = daily.on_this_day(self.db, {'today': day()})
        self.assertEqual([(f['body'], f['years_ago']) for f in found], [('Written a year ago', 1)])
        self.assertEqual(daily.on_this_day(self.db, {'today': day(30)}), [])

    def test_reading_log_map_and_streak(self):
        for offset in (-2, -1, 0):
            daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'today': day(offset)})
        same = daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'today': day()})
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM reading_log').fetchone()[0], 3)
        self.note('A note')
        summary = daily.reading_summary(self.db, {'today': day()})
        self.assertEqual(summary['chapters']['Example|2'], {'reads': 3, 'notes': 0, 'highlights': 0, 'last_read': day()})
        self.assertEqual(summary['chapters']['Example|1']['notes'], 1)
        self.assertEqual((summary['chapters_read'], summary['total_chapters'], summary['streak']), (1, 3, 3))
        # Days read (lane w1-frontdoor): counted, never a run; a missed day takes nothing away.
        self.assertEqual(summary['days_read'], 3)
        self.assertEqual(daily.reading_summary(self.db, {'today': day(5)})['days_read'], 3)
        # Yesterday's streak still counts during today until today is over.
        self.assertEqual(daily.reading_summary(self.db, {'today': day(1)})['streak'], 3)
        self.assertEqual(daily.reading_summary(self.db, {'today': day(2)})['streak'], 0)
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'unread': True, 'today': day(-2)})
        self.assertEqual(daily.reading_summary(self.db, {'today': day()})['chapters']['Example|2']['reads'], 2)
        daily.log_reading(self.db, {'remove': same['id']})
        # Today's reading removed: yesterday still makes a streak until today is over.
        self.assertEqual(daily.reading_summary(self.db, {'today': day()})['streak'], 1)
        with self.assertRaises(ValueError):
            daily.log_reading(self.db, {'book': 'Example', 'chapter': 9})

    def test_plans_spread_what_is_left_over_the_days_left(self):
        plan = daily.create_plan(self.db, {'kind': 'custom', 'books': ['Example'], 'days': 3, 'today': day()})
        self.assertEqual(plan['name'], 'Example in 3 days')
        status = daily.plans(self.db, {'today': day()})[0]
        self.assertEqual([p['chapter'] for p in status['tracks'][0]['portion']], [1])
        self.assertEqual(status['ahead'], 0)  # the first morning is on pace, not behind
        # Day two with nothing read: the three chapters left are spread over two days.
        status = daily.plans(self.db, {'today': day(1)})[0]
        self.assertEqual([p['chapter'] for p in status['tracks'][0]['portion']], [1, 2])
        self.assertEqual(status['ahead'], -1)  # yesterday's chapter
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 1, 'today': day(1)})
        # Ticking a chapter keeps the day's portion as it was, with that chapter marked read.
        status = daily.plans(self.db, {'today': day(1)})[0]
        self.assertEqual([(p['chapter'], p['read']) for p in status['tracks'][0]['portion']], [(1, True), (2, False)])
        # A chapter read out of order counts towards the plan but doesn't take today's place.
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 3, 'today': day(1)})
        status = daily.plans(self.db, {'today': day(1)})[0]
        self.assertEqual([(p['chapter'], p['read']) for p in status['tracks'][0]['portion']], [(1, True), (2, False)])
        self.assertEqual(status['done'], 2)
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 3, 'today': day(1), 'unread': True})
        # After the end, the plan keeps going at its pace and can be extended.
        status = daily.plans(self.db, {'today': day(5)})[0]
        self.assertEqual((status['days_left'], len(status['tracks'][0]['portion'])), (0, 1))
        daily.change_plan(self.db, {'id': plan['id'], 'action': 'extend', 'days': 7, 'today': day(5)})
        self.assertEqual(daily.plans(self.db, {'today': day(5)})[0]['days_left'], 7)
        for n in (2, 3):
            daily.log_reading(self.db, {'book': 'Example', 'chapter': n, 'today': day(5)})
        self.assertTrue(daily.plans(self.db, {'today': day(5)})[0]['finished'])
        self.assertIsNotNone(self.db.execute('SELECT finished_at FROM reading_plans').fetchone()[0])
        # Reading before a plan starts doesn't count towards it.
        later = daily.create_plan(self.db, {'kind': 'custom', 'books': ['Example'], 'days': 3, 'today': day(6)})
        self.assertEqual(next(p for p in daily.plans(self.db, {'today': day(6)}) if p['id'] == later['id'])['done'], 0)
        with self.assertRaises(ValueError):
            daily.create_plan(self.db, {'kind': 'custom', 'books': ['Nowhere'], 'days': 3})
        with self.assertRaises(ValueError):
            daily.create_plan(self.db, {'kind': 'nt-90'})  # no New Testament in the test library

    def test_a_plan_reads_on_its_weekdays_and_skips_a_day(self):
        # Lane Plan reading days (Model/PlanSkips.swift ReadingSchedule, the same cases in DailyTests).
        start = date.fromisoformat(day())
        weekday = daily.WEEKDAYS[start.weekday()]
        only = daily.Schedule(weekday)
        self.assertEqual(only.count(start, start + timedelta(days=13)), 2)
        self.assertFalse(only.reads(start + timedelta(days=1)))
        self.assertEqual(only.next_after(start), (start + timedelta(days=7)).isoformat())
        self.assertEqual(daily.Schedule('mon,tue,wed,thu,fri,sat,sun').count(start, start + timedelta(days=6)), 7, 'all seven: every day')
        self.assertTrue(daily.Schedule(weekday, (start + timedelta(days=3)).isoformat()).reads(start + timedelta(days=1)),
                        'before the weekdays took effect, every day')
        plan = daily.create_plan(self.db, {'kind': 'custom', 'books': ['Example'], 'days': 14, 'today': day()})
        row = next(r for r in daily.rows(self.db, 'SELECT * FROM reading_plans') if r['id'] == plan['id'])
        chapters = {b['book']: b['chapters'] for b in daily.book_chapters(self.db)}
        on = daily.plan_status(self.db, row, start, {}, chapters, only)
        self.assertEqual((on['reading_today'], on['total_days'], on['days_left']), (True, 2, 2))
        self.assertEqual(len(on['tracks'][0]['portion']), math.ceil(chapters['Example'] / 2), 'what there is over two reading days')
        # The first reading day's portion read: the day off after it has nothing to read and isn't behind.
        reads = {('Example', p['chapter']): {day()} for p in on['tracks'][0]['portion']}
        off = daily.plan_status(self.db, row, start + timedelta(days=1), reads, chapters, only)
        self.assertEqual((off['reading_today'], off['tracks'][0]['portion'], off['ahead']), (False, [], 0), 'a day off is not behind')
        self.assertEqual(off['next_reading_day'], (start + timedelta(days=7)).isoformat())
        # The Mac app's schedule beside the study (server/native.py writes it): a skipped day, the
        # newest copy of it deciding.
        home = Path(self.db.execute('PRAGMA database_list').fetchone()[2]).parent
        (home / daily.SCHEDULE_FILE).write_text(json.dumps({
            'plans': {plan['id']: {'reading_days': '', 'reading_days_from': ''}},
            'skips': [{'id': f"{plan['id']}/{day()}", 'plan_id': plan['id'], 'day': day(), 'updated_at': '2026-10-29T10:00:00Z',
                       'created_at': '2026-10-29T10:00:00Z', 'device': 'a', 'removed_at': None},
                      {'id': f"{plan['id']}/{day(1)}", 'plan_id': plan['id'], 'day': day(1), 'updated_at': '2026-10-29T11:00:00Z',
                       'created_at': '2026-10-29T10:00:00Z', 'device': 'b', 'removed_at': '2026-10-29T11:00:00Z'}]}))
        status = next(p for p in daily.plans(self.db, {'today': day()}) if p['id'] == plan['id'])
        self.assertFalse(status['reading_today'], 'its first day skipped')
        self.assertEqual(status['next_reading_day'], day(1), 'the undone skip is a reading day again')
        self.assertEqual(status['days_left'], 13)

    def test_changing_weekdays_mid_plan_keeps_an_on_pace_reader_on_pace(self):
        # The data-safety review's case (PlanReadingDaysTests has the same): 101 of 1,189 chapters by
        # 1 February is on pace; Monday to Friday from then, Monday 2 February is still on pace.
        plan = {'id': 'big', 'kind': 'custom', 'name': 'Big in 365 days', 'tracks': json.dumps([['Big']]),
                'start_on': '2026-01-01', 'end_on': '2026-12-31', 'finished_at': None}
        reads = {('Big', c): {'2026-01-20'} for c in range(1, 102)}
        status = daily.plan_status(self.db, plan, date(2026, 2, 2), reads, {'Big': 1189},
                                   daily.Schedule('mon,tue,wed,thu,fri', '2026-02-01'))
        self.assertEqual(status['ahead'], 0)

    def test_calendar_plans_follow_their_days(self):
        # A made-up calendar in M'Cheyne's form: a chapter split over two days, a day with no
        # readings, and a chapter read again further on.
        days = [['Example 1', 'Example 2:1-1'], ['Example 2:2'], [], ['Example 3']] + [[]] * 40 + [['Example 1']]
        with self.db:
            self.db.execute('INSERT INTO reading_plans VALUES(?,?,?,?,?,?,?,?,?)',
                            ('cal', 'mcheyne', 'M‘Cheyne’s calendar', json.dumps(days), day(), day(len(days) - 1),
                             '2026-10-04T00:00:00Z', None, None))
        status = lambda offset: next(p for p in daily.plans(self.db, {'today': day(offset)}) if p['id'] == 'cal')
        first = status(0)
        self.assertEqual([r['reading'] for r in first['tracks'][0]['portion']], ['Example 1', 'Example 2:1-1'])
        # Days left are its reading days: a day with no readings isn't one (lane content-plans).
        self.assertEqual((first['done'], first['total'], first['ahead'], first['days_left'], first['days_off']), (0, 5, 0, 4, True))
        empty = status(2)
        self.assertEqual((empty['reading_today'], empty['next_reading_day'], empty['tracks'][0]['portion']), (False, day(3), []))
        # The whole of chapter 2 read on the first day: the second part counts only from its own day.
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'today': day()})
        second = status(1)
        self.assertEqual([(r['reading'], r['read']) for r in second['tracks'][0]['portion']], [('Example 2:2', False)])
        self.assertEqual([r['reading'] for r in second['tracks'][0]['catch_up']], ['Example 1'])
        self.assertEqual(second['ahead'], -1)
        # `wol reading --json` says which day the oldest unread reading belongs to, and the plan's
        # dates, so a reader of the CLI can say "caught up through" a day (Daily Macbook Message's
        # Advent line). A plan with nothing behind has none.
        from server.cli import reading_plan_json
        shown = reading_plan_json(second)
        self.assertEqual((shown['behind_since'], shown['start_on'], shown['end_on'], shown['catch_up']),
                         (day(0), day(0), day(len(days) - 1), ['Example 1']))
        self.assertIsNone(reading_plan_json(first)['behind_since'])
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'today': day(1)})
        self.assertTrue(status(1)['tracks'][0]['portion'][0]['read'])
        # Chapter 1 read late counts for its first day, the nearer of its two; read again a month
        # on, for the second, ahead of it.
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 1, 'today': day(2)})
        self.assertEqual((status(2)['done'], status(2)['tracks'][0]['catch_up']), (3, []))
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 1, 'today': day(30)})
        self.assertEqual((status(30)['done'], status(30)['ahead']), (4, 0))  # day 4's chapter 3 is behind, the last day's ahead
        self.assertEqual(daily.calendar_reading('Example 12:1-21'), ('Example', 12, 1, 21))
        with self.assertRaises(ValueError):
            daily.create_plan(self.db, {'kind': 'mcheyne'})  # started in the Mac app, which copies its calendar in
        # It survives the archive (the Mac app's study reaches `wol` that way); a reading of a book
        # the library hasn't is refused.
        archive = json.loads(json.dumps(export_study(self.db)))
        fresh = connect(self.root / 'fresh')
        try:
            import_source(fresh, self.root / 'source')
            restore_study(fresh, archive)
            self.assertEqual(export_study(fresh)['reading_plans'], archive['reading_plans'])
        finally:
            fresh.close()
        bad = json.loads(json.dumps(archive))
        bad['reading_plans'][0]['tracks'] = json.dumps([['Nowhere 1']])
        other = connect(self.root / 'other')
        try:
            import_source(other, self.root / 'source')
            with self.assertRaises(ValueError):
                restore_study(other, bad)
        finally:
            other.close()

    def test_whole_chapters_never_join_a_pass(self):
        # Horner's Acts comes round every 28 days: each time is its own reading (lane content-plans).
        acts = [['Example 1'] if i % 28 == 0 else [] for i in range(57)]
        with self.db:
            self.db.execute('INSERT INTO reading_plans VALUES(?,?,?,?,?,?,?,?,?)',
                            ('horner', 'horner', 'Horner’s ten lists', json.dumps(acts), day(), day(len(acts) - 1),
                             '2026-10-04T00:00:00Z', None, None))
        status = lambda offset: next(p for p in daily.plans(self.db, {'today': day(offset)}) if p['id'] == 'horner')
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 1, 'today': day(28)})
        # Missed on day 0 and read on day 28: that counts for day 28 only, and day 0's waits (as one
        # pass, the day-28 log counted for both).
        self.assertEqual((status(29)['done'], [r['day'] for r in status(29)['tracks'][0]['catch_up']]), (1, [0]))
        # A part of a chapter still joins its neighbour's pass (M'Cheyne's split chapters).
        self.assertEqual(daily.calendar_reading('Example 2:1-5')[2:], (1, 5))

    def test_the_new_calendar_kinds(self):
        self.assertLessEqual({'fiveday', 'horner'}, daily.CALENDARS)
        for kind in ('fiveday', 'horner'):
            with self.assertRaises(ValueError):
                daily.create_plan(self.db, {'kind': kind})  # started in the Mac app

    def test_memory_verses_follow_sm2(self):
        added = daily.add_memory(self.db, {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2, 'today': day()})
        self.assertEqual(daily.add_memory(self.db, {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2})['id'], added['id'])
        with self.assertRaises(ValueError):
            daily.add_memory(self.db, {'book': 'Example', 'chapter': 1, 'start': 2, 'end': 4})  # verse 3 is missing
        listed = daily.memory_list(self.db, {'today': day()})
        self.assertEqual((listed['due'], [v['verse'] for v in listed['verses'][0]['verses']]), (1, [1, 2]))
        intervals = [daily.memory_review(self.db, {'id': added['id'], 'grade': 'good', 'today': day(i)})['interval_days']
                     for i in range(3)]
        self.assertEqual(intervals, [1, 3, 8])
        self.assertEqual(daily.memory_review(self.db, {'id': added['id'], 'grade': 'again', 'today': day(3)})['interval_days'], 1)
        self.assertEqual(daily.memory_list(self.db, {'today': day(3)})['due'], 0)
        daily.memory_state(self.db, {'id': added['id']})
        self.assertEqual(daily.memory_list(self.db, {'today': day(30)})['due'], 0)
        with self.assertRaises(ValueError):
            daily.memory_review(self.db, {'id': added['id'], 'grade': 'good'})
        daily.memory_state(self.db, {'id': added['id'], 'restore': True})
        self.assertEqual(daily.memory_list(self.db, {'today': day(30)})['due'], 1)

    def test_links_between_passages(self):
        a = {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2}
        b = {'book': 'Example', 'chapter': 3, 'start': 2, 'end': 2}
        link = daily.save_link(self.db, {'from': a, 'to': b, 'note': 'Same promise'})
        self.assertEqual(daily.save_link(self.db, {'from': b, 'to': a})['id'], link['id'])
        here = daily.chapter_links(self.db, {'book': 'Example', 'chapter': 3})
        self.assertEqual((here[0]['here']['start'], here[0]['there']['chapter'], here[0]['note']), (2, 1, 'Same promise'))
        self.assertEqual([v['verse'] for v in here[0]['there']['verses']], [1, 2])
        self.assertEqual(daily.chapter_links(self.db, {'book': 'Example', 'chapter': 1})[0]['there']['chapter'], 3)
        with self.assertRaises(ValueError):
            daily.save_link(self.db, {'from': a, 'to': {'book': 'Example', 'chapter': 3}})
        with self.assertRaises(ValueError):
            daily.save_link(self.db, {'from': a, 'to': a})
        daily.remove_link(self.db, {'id': link['id']})
        self.assertEqual(daily.chapter_links(self.db, {'book': 'Example', 'chapter': 3}), [])
        daily.remove_link(self.db, {'id': link['id'], 'restore': True})
        self.assertEqual(len(daily.chapter_links(self.db, {'book': 'Example', 'chapter': 1})), 1)

    def test_everything_survives_export_and_restore(self):
        note = self.note('Kept')
        daily.review_action(self.db, {'type': 'note', 'id': note['id'], 'action': 'later', 'today': day()})
        daily.log_reading(self.db, {'book': 'Example', 'chapter': 2, 'today': day()})
        daily.create_plan(self.db, {'kind': 'custom', 'books': ['Example'], 'days': 10, 'today': day()})
        daily.add_memory(self.db, {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 1, 'today': day()})
        daily.save_link(self.db, {'from': {'book': 'Example', 'chapter': 1, 'start': 1}, 'to': {'book': 'Example', 'chapter': 2, 'start': 1}})
        from server.organization import save_container
        book = save_container(self.db, 'notebook', {'name': 'Promises'})
        daily.save_description(self.db, {'kind': 'notebook', 'id': book['id'], 'description': 'What God has promised'})
        archive = json.loads(json.dumps(export_study(self.db)))
        self.assertEqual(archive['schema_version'], 8)
        fresh = connect(self.root / 'fresh')
        try:
            import_source(fresh, self.root / 'source')
            restore_study(fresh, archive)
            again = export_study(fresh)
            for key in ['review_items', 'reading_log', 'reading_plans', 'memory_verses', 'passage_links', 'notebooks']:
                self.assertEqual(again[key], archive[key], key)
            # A tampered memory verse is refused, and nothing is half-restored.
            other = connect(self.root / 'other')
            import_source(other, self.root / 'source')
            bad = json.loads(json.dumps(archive))
            bad['memory_verses'][0]['source_hash'] = 'changed'
            with self.assertRaises(ValueError):
                restore_study(other, bad)
            self.assertEqual(other.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)
            other.close()
        finally:
            fresh.close()


class DailyCliTests(unittest.TestCase):
    """`wol questions`, `links`, `reading` and `memory`, and the MCP tools that call them."""
    setUp = DailyTests.setUp
    tearDown = DailyTests.tearDown

    def wol(self, *argv):
        import io
        from server import cli
        out, err = io.StringIO(), io.StringIO()
        code = cli.main(['--data-home', str(self.root / 'data'), *argv, '--json'], out, err)
        self.assertEqual(code, 0, err.getvalue())
        return json.loads(out.getvalue())

    def test_daily_study_on_the_command_line(self):
        self.db.close()
        db = connect(self.root / 'data')
        save_note(db, {**self.anchor, 'body': 'Plain line\n? Why now?\n- ? And why here'})
        daily.save_link(db, {'from': {'book': 'Example', 'chapter': 1, 'start': 1}, 'to': {'book': 'Example', 'chapter': 3, 'start': 2},
                             'note': 'Echo'})
        daily.log_reading(db, {'book': 'Example', 'chapter': 2})
        daily.create_plan(db, {'kind': 'custom', 'books': ['Example'], 'days': 3})
        daily.add_memory(db, {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2})
        db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual([q['question'] for q in self.wol('questions')['questions']], ['Why now?', 'And why here'])
        # Prayers read the same way from the web app's study ("Prayer:" lines; "Answered:" ones when asked).
        self.db.close()
        db = connect(self.root / 'data')
        save_note(db, {**self.anchor, 'start': 2, 'end': 2, 'body': '**Prayer:** Rain\nAnswered: Sun\nPlain line'})
        db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual([p['prayer'] for p in self.wol('prayers')['prayers']], ['Rain'])
        self.assertEqual([(p['prayer'], p.get('answered_line', False)) for p in self.wol('prayers', '--answered')['prayers']],
                         [('Rain', False), ('Sun', True)])
        self.assertEqual(self.wol('links', 'Example 3')['links'][0]['to'], 'Example 3:2')
        self.assertEqual(self.wol('links', 'Example 2')['links'], [])
        self.assertFalse(self.wol('links', 'Example 1:1', '--crossrefs')['crossrefs']['installed'])
        reading = self.wol('reading')
        self.assertEqual((reading['chapters_read'], reading['plans'][0]['done']), (1, 1))
        self.assertEqual(self.wol('memory')['verses'][0]['reference'], 'Example 1:1–2')
        from server import mcp
        result = mcp.call_tool(self.root / 'data', 'open_questions', {})
        self.assertFalse(result['isError'])
        self.assertEqual(len(result['structuredContent']['questions']), 2)
        self.assertTrue(mcp.call_tool(self.root / 'data', 'passage_links', {'reference': 'Example 1', 'limit': 99})['isError'])

    def test_topical_calendar_plan_archive_round_trip(self):
        archive = export_study(self.db)
        archive['reading_plans'] = [
            {
                'id': 'plan-topical-1',
                'kind': 'topical',
                'name': 'Faith & Grace (2 days)',
                'tracks': json.dumps([['Example 1'], ['Example 2', 'Example 3']]),
                'start_on': day(0),
                'end_on': day(1),
                'created_at': '2026-10-04T08:00:00Z',
                'finished_at': None,
                'removed_at': None,
            }
        ]
        restore_study(self.db, archive)
        found = daily.plans(self.db, {'today': day(0)})
        self.assertEqual(len(found), 1)
        self.assertEqual(found[0]['kind'], 'topical')
        self.assertEqual(found[0]['total'], 3)
        self.assertEqual(len(found[0]['tracks'][0]['portion']), 1)


class DailyApiTests(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        root = Path(self.temp.name)
        (root / 'source').mkdir()
        (root / 'source/Example.md').write_text(SOURCE)
        db = connect(root / 'data')
        import_source(db, root / 'source')
        save_note(db, dict(resource='NASB95', book='Example', chapter=1, start=1, end=1,
                           source_hash=hashlib.sha256(SOURCE.encode()).hexdigest(), body='Through the API'))
        db.close()
        self.server = HTTPServer(('127.0.0.1', 0), Handler)
        self.server.data_home = root / 'data'
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        self.url = f'http://127.0.0.1:{self.server.server_port}/api/'

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        self.temp.cleanup()

    def call(self, path, data=None):
        request = urllib.request.Request(self.url + path, data=None if data is None else json.dumps(data).encode(),
                                         headers={'Content-Type': 'application/json', 'X-Words-Of-Life': '1'})
        with urllib.request.urlopen(request) as response:
            return json.load(response)

    def test_today_review_reading_and_memory_over_http(self):
        today = self.call('today?today=2026-10-04')
        self.assertEqual(today['cards'][0]['body'], 'Through the API')
        self.call('review', {'type': 'note', 'id': today['cards'][0]['id'], 'action': 'keep', 'today': '2026-10-04'})
        self.assertEqual(self.call('today?today=2026-10-04')['reviewed_today'], 1)
        self.call('reading', {'book': 'Example', 'chapter': 1, 'today': '2026-10-04'})
        self.assertEqual(self.call('reading?today=2026-10-04')['chapters_read'], 1)
        self.call('memory', {'book': 'Example', 'chapter': 1, 'start': 1, 'end': 2, 'today': '2026-10-04'})
        self.assertEqual(self.call('today?today=2026-10-04')['memory_due'], 1)
        self.assertEqual(self.call('links?book=Example&chapter=1'), [])


if __name__ == '__main__':
    unittest.main()
