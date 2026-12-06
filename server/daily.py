"""Daily study (schema 8): Daily Review and On this day, the reading log and plans, Scripture
memory, links between passages, and introductions for notebooks and tags.

Nothing here rewrites a note, revision or highlight. Days are local calendar days (`today` in a
request, from the browser, or this Mac's date), stored as YYYY-MM-DD.
"""
import hashlib
import json
import math
import uuid
from pathlib import Path
from datetime import date, datetime, timedelta
from server.store import ITEM_TABLES, check_passage, insert_dict, now, rows

# ---- Days ----


def local_day(data=None):
    value = (data or {}).get('today')
    if value is None:
        return date.today()
    try:
        return date.fromisoformat(value)
    except (TypeError, ValueError):
        raise ValueError('Give the day as YYYY-MM-DD') from None


def local_date_of(stamp):
    """The local calendar day of a stored UTC timestamp."""
    return datetime.fromisoformat(stamp).astimezone().date()


def check_day(value, label='day'):
    try:
        return date.fromisoformat(value).isoformat()
    except (TypeError, ValueError):
        raise ValueError(f'Invalid {label}') from None


def daily_order(day, kind, ident):
    # A different, stable order each day, so new cards are not always the oldest or newest.
    return hashlib.sha1(f'{day}|{kind}|{ident}'.encode()).hexdigest()


# ---- Daily Review and On this day ----

DAILY_CARDS = 5
FIRST_INTERVAL = {'keep': 14, 'sooner': 3, 'later': 60}
FACTOR = {'keep': 2.5, 'sooner': 0.5, 'later': 5}
MAX_INTERVAL = 730


def review_items(db):
    """Live notes (with their current text) and highlights no live note is attached to."""
    notes = rows(db, '''SELECT n.*,r.body,r.created_at AS modified_at,'note' AS item_type FROM notes n
                        JOIN revisions r ON r.id=n.revision WHERE n.deleted_at IS NULL''')
    marks = rows(db, '''SELECT m.*,'highlight' AS item_type FROM marks m WHERE NOT EXISTS
                        (SELECT 1 FROM notes n WHERE n.highlight_id=m.id AND n.deleted_at IS NULL)''')
    return notes + marks


def review_today(db, data=None):
    data = data or {}
    today = local_day(data).isoformat()
    more = data.get('more', 0)
    if type(more) is not int or not 0 <= more <= 50:
        raise ValueError('Invalid number of extra cards')
    state = {(r['item_type'], r['item_id']): r for r in rows(db, 'SELECT * FROM review_items')}
    reviewed = sum(1 for r in state.values() if r['last_reviewed_on'] == today)
    due, fresh = [], []
    for item in review_items(db):
        row = state.get((item['item_type'], item['id']))
        item['review'] = row
        if row is None:
            fresh.append(item)
        elif row['retired_at'] is None and row['due_on'] <= today:
            due.append(item)
    due.sort(key=lambda i: (i['review']['due_on'], daily_order(today, i['item_type'], i['id'])))
    fresh.sort(key=lambda i: daily_order(today, i['item_type'], i['id']))
    queue = due + fresh
    room = max(0, DAILY_CARDS - reviewed) + DAILY_CARDS * more
    return {'today': today, 'cards': queue[:room], 'waiting': len(queue), 'reviewed_today': reviewed,
            'daily': DAILY_CARDS, 'retired': sum(1 for r in state.values() if r['retired_at'])}


def review_action(db, data):
    kind, ident, action = data.get('type'), data.get('id'), data.get('action')
    if kind not in ITEM_TABLES or not isinstance(ident, str):
        raise ValueError('Unknown study item')
    if action not in ('keep', 'sooner', 'later', 'retire', 'undo'):
        raise ValueError('Unknown review action')
    today = local_day(data)
    with db:
        db.execute('BEGIN IMMEDIATE')
        if not db.execute(f'SELECT 1 FROM {ITEM_TABLES[kind]} WHERE id=?', (ident,)).fetchone():
            raise ValueError('This note or highlight no longer exists')
        row = db.execute('SELECT * FROM review_items WHERE item_type=? AND item_id=?', (kind, ident)).fetchone()
        if action == 'undo':
            # Puts back the state the card showed before the last action (none: never reviewed).
            previous = data.get('previous')
            db.execute('DELETE FROM review_items WHERE item_type=? AND item_id=?', (kind, ident))
            if previous is not None:
                db.execute('INSERT INTO review_items VALUES(?,?,?,?,?,?,?,?)', check_review_row(
                    {**previous, 'item_type': kind, 'item_id': ident}))
            return {'saved': True}
        interval = row['interval_days'] if row else 0
        reviews = (row['reviews'] if row else 0) + 1
        stamp = now()
        if action == 'retire':
            values = (kind, ident, row['due_on'] if row else today.isoformat(), interval, reviews,
                      today.isoformat(), stamp, stamp)
        else:
            interval = FIRST_INTERVAL[action] if not interval else round(interval * FACTOR[action])
            interval = max(1, min(MAX_INTERVAL, interval))
            values = (kind, ident, (today + timedelta(days=interval)).isoformat(), interval, reviews,
                      today.isoformat(), stamp, None)
        db.execute('INSERT OR REPLACE INTO review_items VALUES(?,?,?,?,?,?,?,?)', values)
    return {'saved': True, 'due_on': values[2], 'interval_days': values[3]}


def check_review_row(r):
    if r.get('item_type') not in ITEM_TABLES or not isinstance(r.get('item_id'), str):
        raise ValueError('Invalid review state')
    for key in ['interval_days', 'reviews']:
        if type(r.get(key)) is not int or r[key] < 0:
            raise ValueError('Invalid review state')
    for key in ['last_reviewed_at', 'retired_at']:
        if r.get(key) is not None and not isinstance(r[key], str):
            raise ValueError('Invalid review state')
    last = r.get('last_reviewed_on')
    return (r['item_type'], r['item_id'], check_day(r.get('due_on'), 'review day'), r['interval_days'], r['reviews'],
            None if last is None else check_day(last, 'review day'), r.get('last_reviewed_at'), r.get('retired_at'))


def on_this_day(db, data=None, window=3):
    """Notes and highlights written in earlier years within `window` days of today's date."""
    today = local_day(data)
    found = []
    for item in review_items(db):
        made = local_date_of(item['created_at'])
        if made.year >= today.year:
            continue
        try:
            anniversary = made.replace(year=today.year)
        except ValueError:  # 29 February
            anniversary = date(today.year, 3, 1)
        off = (anniversary - today).days
        if abs(off) <= window:
            found.append({**item, 'years_ago': today.year - made.year, 'days_off': off, 'made_on': made.isoformat()})
    found.sort(key=lambda i: (abs(i['days_off']), -i['years_ago'], i['created_at']))
    return found[:12]


# ---- Reading log ----


def book_chapters(db, resource='NASB95'):
    return [dict(r) for r in db.execute('''SELECT book,MAX(chapter) AS chapters,MIN(book_order) AS book_order,
        MIN(testament) AS testament FROM chapters WHERE resource=? GROUP BY book ORDER BY MIN(book_order)''', (resource,))]


def log_reading(db, data):
    """Marks a chapter read on a day (once a day). `unread` takes back that day's mark;
    `remove` (an entry's id) removes one entry."""
    if data.get('unread'):
        passage = check_passage(db, {**data, 'start': None, 'end': None})
        with db:
            db.execute('DELETE FROM reading_log WHERE resource=? AND book=? AND chapter=? AND read_on=?',
                       (passage['resource'], passage['book'], passage['chapter'], local_day(data).isoformat()))
        return {'saved': True}
    if data.get('remove'):
        with db:
            if not db.execute('DELETE FROM reading_log WHERE id=?', (data['remove'],)).rowcount:
                raise ValueError('This reading was already removed')
        return {'saved': True}
    passage = check_passage(db, {**data, 'start': None, 'end': None})
    day = local_day(data).isoformat()
    with db:
        db.execute('BEGIN IMMEDIATE')
        same = db.execute('SELECT id FROM reading_log WHERE resource=? AND book=? AND chapter=? AND read_on=?',
                          (passage['resource'], passage['book'], passage['chapter'], day)).fetchone()
        if same:
            return {'id': same['id'], 'read_on': day}
        ident = str(uuid.uuid4())
        db.execute('INSERT INTO reading_log VALUES(?,?,?,?,?,?)',
                   (ident, passage['resource'], passage['book'], passage['chapter'], day, now()))
    return {'id': ident, 'read_on': day}


def reading_summary(db, data=None):
    """Every chapter's reads, notes and highlights, for the whole-Bible map, with totals."""
    today = local_day(data)
    log = rows(db, 'SELECT * FROM reading_log ORDER BY read_on DESC,created_at DESC')
    counts = {}
    for r in log:
        c = counts.setdefault(f"{r['book']}|{r['chapter']}", {'reads': 0, 'notes': 0, 'highlights': 0, 'last_read': None})
        c['reads'] += 1
        c['last_read'] = max(c['last_read'] or '', r['read_on'])
    for table, key in [('notes', 'notes'), ('marks', 'highlights')]:
        where = ' WHERE deleted_at IS NULL' if table == 'notes' else ''
        for r in db.execute(f'SELECT book,chapter,COUNT(*) FROM {table}{where} GROUP BY book,chapter'):
            counts.setdefault(f'{r[0]}|{r[1]}', {'reads': 0, 'notes': 0, 'highlights': 0, 'last_read': None})[key] = r[2]
    year = str(today.year)
    days = sorted({r['read_on'] for r in log}, reverse=True)
    streak, day = 0, today
    if days and days[0] != today.isoformat():
        day = today - timedelta(days=1)  # a streak still counts until today is over
    read_days = set(days)
    while day.isoformat() in read_days:
        streak += 1
        day -= timedelta(days=1)
    total = sum(b['chapters'] for b in book_chapters(db))
    return {'today': today.isoformat(), 'books': book_chapters(db), 'chapters': counts,
            'recent': log[:30], 'total_chapters': total,
            'chapters_read': sum(1 for c in counts.values() if c['reads']),
            'reads_this_year': sum(1 for r in log if r['read_on'].startswith(year)),
            'days_this_year': len({r['read_on'] for r in log if r['read_on'].startswith(year)}),
            # Days read, never a run of days (lane w1-frontdoor): what `wol reading` and the native
            # Today say. `streak` stays only for the retired browser UI, which still reads it.
            'days_this_month': len({d for d in read_days if d.startswith(today.isoformat()[:7])}),
            'days_read': len(read_days),
            'streak': streak}


# ---- Reading plans ----

PLANS = {
    'bible-year': ('The whole Bible in a year', 365),
    'two-track-year': ('Old and New Testament side by side, in a year', 365),
    'nt-90': ('The New Testament in 90 days', 90),
    'gospels-30': ('The four Gospels in 30 days', 30),
    'psalms-proverbs-60': ('Psalms and Proverbs in 60 days', 60),
    'mcheyne': ('M‘Cheyne’s calendar', 365),
    'koechlin': ('Day by Day (Koechlin): the Bible in five years', 1825),
    'fiveday': ('Five Day Bible Reading Schedule', 364),
    'horner': ('Horner’s ten lists', 365),
    'topical': ('Topical reading plan', None),
    'custom': ('', None),
}
# Plans that follow a calendar: their tracks are each day's readings ("Exodus 12:1-21"), copied
# in from the calendar (library.sqlite3's reading_calendar) when the plan starts in the Mac app.
# Koechlin's Day by Day is one such, five years long (server/devotionals.py); so are the Five Day
# schedule (its readings Monday to Friday, server/fiveday.py), Horner's ten lists (made in the app
# from book lists, Model/Daily.swift hornerLists) (lane content-plans), and dynamic topical plans
# (Wave 5, Decision 213).
CALENDARS = {'mcheyne', 'koechlin', 'fiveday', 'horner', 'topical'}
# A part of a chapter read within this many days of another part is the same pass through it (a long
# chapter split over days in a row); further apart, it's read again (M'Cheyne reads the New Testament
# twice). Whole chapters never join a pass: Horner's Acts comes round every 28 days (lane content-plans).
PASS_GAP = 30


def plan_tracks(db, kind, books=None):
    library = book_chapters(db)
    names = [b['book'] for b in library]
    ot = [b['book'] for b in library if b['testament'] == 'OT']
    nt = [b['book'] for b in library if b['testament'] == 'NT']
    tracks = {
        'bible-year': [names],
        'two-track-year': [ot, nt],
        'nt-90': [nt],
        'gospels-30': [[b for b in ['Matthew', 'Mark', 'Luke', 'John'] if b in names]],
        'psalms-proverbs-60': [[b] for b in ['Psalms', 'Proverbs'] if b in names],
    }.get(kind)
    if kind in CALENDARS:
        raise ValueError('Start this calendar in the Mac app')
    if kind == 'custom':
        if not isinstance(books, list) or not books or any(b not in names for b in books) or len(set(books)) != len(books):
            raise ValueError('Choose one or more books for the plan')
        tracks = [sorted(books, key=names.index)]
    tracks = [t for t in (tracks or []) if t]
    if not tracks:
        raise ValueError('Unknown reading plan')
    return tracks


def create_plan(db, data):
    kind = data.get('kind')
    if kind not in PLANS:
        raise ValueError('Unknown reading plan')
    tracks = plan_tracks(db, kind, data.get('books'))
    title, days = PLANS[kind]
    if kind == 'custom':
        days = data.get('days')
        if type(days) is not int or not 1 <= days <= 1000:
            raise ValueError('Choose between 1 and 1,000 days')
        title = ', '.join(tracks[0]) if len(tracks[0]) <= 3 else f'{tracks[0][0]} to {tracks[0][-1]}'
        title = f'{title} in {days} day' + ('' if days == 1 else 's')
    start = local_day(data)
    ident = str(uuid.uuid4())
    with db:
        db.execute('INSERT INTO reading_plans VALUES(?,?,?,?,?,?,?,?,?)',
                   (ident, kind, title, json.dumps(tracks), start.isoformat(),
                    (start + timedelta(days=days - 1)).isoformat(), now(), None, None))
    return {'id': ident, 'name': title}


def change_plan(db, data):
    """`extend` (by `days`), `remove` (recoverable) or `restore` a plan."""
    action, ident = data.get('action'), data.get('id')
    plan = db.execute('SELECT * FROM reading_plans WHERE id=?', (ident,)).fetchone()
    if not plan:
        raise ValueError('This reading plan no longer exists')
    with db:
        if action == 'extend':
            days = data.get('days')
            if type(days) is not int or not 1 <= days <= 365:
                raise ValueError('Extend by 1 to 365 days')
            end = max(date.fromisoformat(plan['end_on']), local_day(data) - timedelta(days=1))
            db.execute('UPDATE reading_plans SET end_on=? WHERE id=?', ((end + timedelta(days=days)).isoformat(), ident))
        elif action == 'remove':
            db.execute('UPDATE reading_plans SET removed_at=? WHERE id=?', (now(), ident))
        elif action == 'restore':
            db.execute('UPDATE reading_plans SET removed_at=NULL WHERE id=?', (ident,))
        else:
            raise ValueError('Unknown plan change')
    return {'saved': True}


def calendar_reading(code):
    """A calendar's reading: "Exodus 12:1-21" is ('Exodus', 12, 1, 21), "Genesis 1" ('Genesis', 1, None, None)."""
    book, _, place = code.rpartition(' ')
    chapter, _, verses = place.partition(':')
    first, _, last = verses.partition('-')
    if not book or not chapter.isdigit() or not all(x.isdigit() for x in (first, last) if x):
        raise ValueError(f'Invalid reading {code!r}')
    return book, int(chapter), int(first) if first else None, int(last or first) if first else None


# ---- Reading days and skipped days (lane Plan reading days; Model/PlanSkips.swift ReadingSchedule) ----

WEEKDAYS = ['mon', 'tue', 'wed', 'thu', 'fri', 'sat', 'sun']
SCHEDULE_FILE = 'reading_schedule.json'


class Schedule:
    """A plan's reading days: its weekdays ('' every day) from `start_from` (days before it are every
    day), less the days skipped. The Mac app's ReadingSchedule, case for case."""

    def __init__(self, weekdays='', start_from='', skipped=()):
        days = {d.strip().lower() for d in (weekdays or '').split(',')} & set(WEEKDAYS)
        self.weekdays = set() if len(days) == 7 else days
        self.start_from = start_from or ''
        self.skipped = set(skipped)

    def reads(self, day):
        iso = day.isoformat()
        if iso in self.skipped:
            return False
        if not self.weekdays or (self.start_from and iso < self.start_from):
            return True
        return WEEKDAYS[day.weekday()] in self.weekdays

    def count(self, start, end):
        if start > end:
            return 0
        n = (end - start).days
        if not self.weekdays and not self.skipped:
            return n + 1
        return sum(self.reads(start + timedelta(days=i)) for i in range(n + 1))

    def next_after(self, day):
        for i in range(1, 367):
            if self.reads(day + timedelta(days=i)):
                return (day + timedelta(days=i)).isoformat()
        return None


def schedules(db):
    """Each plan's Schedule, from reading_schedule.json beside the study (server/native.py writes it
    from the archive); none there, every plan reads every day. One skip row per day, the newest."""
    path = None
    for row in db.execute('PRAGMA database_list'):
        if row[1] == 'main' and row[2]:
            path = Path(row[2]).parent / SCHEDULE_FILE
    try:
        data = json.loads(path.read_text()) if path and path.exists() else {}
    except (OSError, ValueError):
        data = {}
    newest = {}
    for skip in data.get('skips') or []:
        key = skip.get('id')
        rank = (skip.get('updated_at') or '', skip.get('created_at') or '', skip.get('device') or '')
        if key and (key not in newest or rank > newest[key][0]):
            newest[key] = (rank, skip)
    skipped = {}
    for _, skip in newest.values():
        if not skip.get('removed_at'):
            skipped.setdefault(skip.get('plan_id'), set()).add(skip.get('day'))
    return {ident: Schedule(p.get('reading_days', ''), p.get('reading_days_from', ''), skipped.get(ident, ()))
            for ident, p in (data.get('plans') or {}).items()} | \
        {ident: Schedule(skipped=days) for ident, days in skipped.items() if ident not in (data.get('plans') or {})}


def calendar_status(plan, today, reads, schedule=None):
    """A calendar plan (Mac app, Model/Daily.swift calendarStatus): today's readings, and those
    from earlier days still to read. The reading log is by chapter, so a reading is read once its
    chapter is logged in its pass through it (a log counts for the nearer pass); a chapter split
    over days in a row counts from each part's own day, except the first, which may be read ahead."""
    start, end = date.fromisoformat(plan['start_on']), date.fromisoformat(plan['end_on'])
    days = json.loads(plan['tracks'])
    readings = [(i, code, *calendar_reading(code)) for i, day in enumerate(days) for code in day]
    found, whole = {}, {}
    for i, _, book, chapter, first, _ in readings:
        found.setdefault((book, chapter), set()).add(i)
        whole[(book, chapter, i)] = whole.get((book, chapter, i), False) or first is None
    windows = {}
    for key, on in found.items():
        passes = []
        for d in sorted(on):
            if passes and d - passes[-1][-1] <= PASS_GAP and not (whole[(*key, d)] and whole[(*key, passes[-1][-1])]):
                passes[-1].append(d)
            else:
                passes.append([d])
        bounds = [0] + [(a[-1] + b[0] + 1) // 2 for a, b in zip(passes, passes[1:])] + [math.inf]
        for k, p in enumerate(passes):
            for d in p:
                windows[(*key, d)] = (bounds[k] if d == p[0] else d, bounds[k + 1])
    logged = {key: [(date.fromisoformat(x) - start).days for x in reads.get(key, ())] for key in found}
    t = (today - start).days
    shown = []
    for i, code, book, chapter, first, last in readings:
        low, high = windows[(book, chapter, i)]
        read = any(low <= x < high for x in logged[(book, chapter)])
        shown.append(dict(day=i, reading=code, book=book, chapter=chapter, start=first, end=last, read=read))
    done = sum(r['read'] for r in shown)
    # A day skipped on purpose: its readings not read leave the catch-up and aren't behind (calendar
    # plans have no weekdays: their readings are by date).
    only = Schedule(skipped=(schedule.skipped if schedule else ()))
    skipped_days = {(date.fromisoformat(d) - start).days for d in only.skipped}
    skipped = sum(1 for r in shown if not r['read'] and r['day'] in skipped_days)
    catch_up = [r for r in shown if r['day'] < t and not r['read'] and r['day'] not in skipped_days]
    ahead = sum(r['read'] for r in shown if r['day'] > t) - len(catch_up)
    # A day with no readings (the Five Day schedule's weekends, M'Cheyne's 29 February) isn't a reading
    # day either: Today says Not a reading day and names the next (lane content-plans).
    has = {r['day'] for r in shown}
    empty = {i for i in range(len(days)) if i not in has}
    reading_today = t not in skipped_days and t not in empty
    # Skipped today: only what was read anyway (a skip never hides reading).
    portion = [r for r in shown if r['day'] == t and (reading_today or r['read'])]
    reads_on = sorted(has - skipped_days)
    days_left = sum(1 for i in reads_on if i >= t) if today <= end else 0
    later = next((i for i in reads_on if i > t), None)
    next_day = None if reading_today or later is None else (start + timedelta(days=later)).isoformat()
    status = dict(plan)
    status.update(tracks=[{'books': [], 'total': len(shown), 'done': done, 'portion': portion, 'catch_up': catch_up}],
                  done=done, total=len(shown), days_left=days_left, total_days=(end - start).days + 1, ahead=ahead,
                  skipped=skipped, reading_today=reading_today, next_reading_day=next_day, days_off=bool(empty),
                  finished=done + skipped >= len(shown))
    return status


def plan_status(db, plan, today, reads, chapters, schedule=None):
    """Today's portion and progress. Forgiving: what's left is spread over the reading days left, so
    a missed day makes the next ones a little longer rather than leaving you behind; a day off (not
    one of its weekdays, or skipped) has no portion but what was read on it."""
    schedule = schedule or Schedule()
    if plan['kind'] in CALENDARS:
        return calendar_status(plan, today, reads, schedule)
    start, end = date.fromisoformat(plan['start_on']), date.fromisoformat(plan['end_on'])
    total_days = schedule.count(start, end)
    days_left = schedule.count(today, end) if today <= end else 0
    reading_today = schedule.reads(today)
    tracks, done_total, total = [], 0, 0
    for books in json.loads(plan['tracks']):
        sequence = [(b, c) for b in books for c in range(1, chapters.get(b, 0) + 1)]
        done = {x for x in sequence if any(d >= plan['start_on'] for d in reads.get(x, ()))}
        today_read = [x for x in sequence if today.isoformat() in reads.get(x, ()) and x in done]
        remaining = [x for x in sequence if x not in done]
        pace = math.ceil(len(sequence) / total_days) if total_days else len(sequence)
        if days_left:
            size = math.ceil((len(remaining) + len(today_read)) / days_left)
        else:
            size = pace
        # Today's portion is the next chapters in the plan's order, counting those read today, so
        # it stays put as chapters are ticked and a chapter read out of order doesn't take its place.
        position = {x: i for i, x in enumerate(sequence)}
        portion = sorted(set(remaining) | set(today_read), key=position.get)[:size] if reading_today else today_read
        tracks.append({'books': books, 'total': len(sequence), 'done': len(done),
                       'portion': [{'book': b, 'chapter': c, 'read': (b, c) in done} for b, c in portion]})
        done_total += len(done)
        total += len(sequence)
    # Ahead counts past the end of today's portion; behind only once a day is over, so the first
    # morning of a plan is "on pace", not "behind".
    elapsed = min(total_days, schedule.count(start, min(today, end)))
    through_today = math.ceil(total * elapsed / total_days) if total_days else total
    before_today = max(0, elapsed - (1 if today >= start and schedule.reads(today) else 0))
    through_yesterday = math.ceil(total * before_today / total_days) if total_days else total
    # Weekdays changed mid-plan: the expected line restarts where they took effect (the Mac app's
    # Daily.status, case for case).
    if schedule.weekdays and schedule.start_from and start.isoformat() < schedule.start_from <= end.isoformat():
        frm = date.fromisoformat(schedule.start_from)
        calendar_days = (end - start).days + 1
        at_from = (frm - start).days / calendar_days
        after = max(1, schedule.count(frm, end))

        def expected(day):
            if day < start:
                return 0
            through = min(day, end)
            share = ((through - start).days + 1) / calendar_days if through < frm else \
                at_from + (1 - at_from) * schedule.count(frm, through) / after
            return math.ceil(total * share)
        through_today = expected(today)
        through_yesterday = expected(today - timedelta(days=1)) if schedule.reads(today) else through_today
    ahead = done_total - through_today if done_total > through_today else \
        -(through_yesterday - done_total) if done_total < through_yesterday else 0
    status = dict(plan)
    status.update(tracks=tracks, done=done_total, total=total, days_left=days_left, total_days=total_days,
                  ahead=ahead, reading_today=reading_today, next_reading_day=None if reading_today else schedule.next_after(today),
                  finished=done_total >= total)
    return status


def plans(db, data=None):
    today = local_day(data)
    reads = {}
    for r in db.execute('SELECT book,chapter,read_on FROM reading_log'):
        reads.setdefault((r['book'], r['chapter']), set()).add(r['read_on'])
    chapters = {b['book']: b['chapters'] for b in book_chapters(db)}
    found = []
    kept = schedules(db)
    for plan in rows(db, 'SELECT * FROM reading_plans ORDER BY created_at DESC'):
        status = plan_status(db, plan, today, reads, chapters, kept.get(plan['id']))
        if status['finished'] and not plan['finished_at']:
            with db:
                db.execute('UPDATE reading_plans SET finished_at=? WHERE id=?', (now(), plan['id']))
            status['finished_at'] = now()
        found.append(status)
    return found


# ---- Scripture memory (SM-2, as Anki's original scheduler) ----

GRADES = {'again': 1, 'hard': 3, 'good': 4, 'easy': 5}
MEMORY_VERSES = 5


def verse_texts(db, resource, book, chapter, start, end):
    return [dict(r) for r in db.execute('''SELECT verse,text,missing FROM verses WHERE resource=? AND book=?
        AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse''', (resource, book, chapter, start, end))]


def add_memory(db, data):
    if data.get('start') is None:
        raise ValueError('Choose the verses to memorise')
    passage = check_passage(db, data)
    if passage['end'] - passage['start'] + 1 > MEMORY_VERSES:
        raise ValueError(f'Memorise up to {MEMORY_VERSES} verses at a time')
    verses = verse_texts(db, *passage.values())
    if any(v['missing'] for v in verses):
        raise ValueError('A verse in this range is missing in the source')
    source_hash = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?',
                             (passage['resource'], passage['book'], passage['chapter'])).fetchone()[0]
    with db:
        db.execute('BEGIN IMMEDIATE')
        same = db.execute('''SELECT id FROM memory_verses WHERE resource=? AND book=? AND chapter=? AND start=? AND end=?
                             AND retired_at IS NULL''', tuple(passage.values())).fetchone()
        if same:
            return {'id': same['id']}
        ident = str(uuid.uuid4())
        insert_dict(db, 'memory_verses', dict(id=ident, **passage, source_hash=source_hash, created_at=now(),
                                              due_on=local_day(data).isoformat()))
    return {'id': ident}


def memory_list(db, data=None):
    today = local_day(data).isoformat()
    found = []
    for m in rows(db, 'SELECT * FROM memory_verses ORDER BY retired_at IS NOT NULL,due_on,created_at'):
        m['verses'] = verse_texts(db, m['resource'], m['book'], m['chapter'], m['start'], m['end'])
        m['due'] = m['retired_at'] is None and m['due_on'] <= today
        found.append(m)
    return {'today': today, 'verses': found, 'due': sum(1 for m in found if m['due'])}


def memory_review(db, data):
    grade = GRADES.get(data.get('grade'))
    if grade is None:
        raise ValueError('Grade the recall as again, hard, good or easy')
    today = local_day(data)
    with db:
        db.execute('BEGIN IMMEDIATE')
        m = db.execute('SELECT * FROM memory_verses WHERE id=? AND retired_at IS NULL', (data.get('id'),)).fetchone()
        if not m:
            raise ValueError('This memory verse was removed')
        reps, interval, ease, lapses = m['reps'], m['interval_days'], m['ease'], m['lapses']
        if grade < 3:
            reps, interval, lapses = 0, 1, lapses + 1
        else:
            reps += 1
            interval = 1 if reps == 1 else 3 if reps == 2 else round(interval * (1.2 if grade == 3 else ease))
            if grade == 5:
                interval = round(interval * 1.3)
        ease = max(1.3, ease + 0.1 - (5 - grade) * (0.08 + (5 - grade) * 0.02))
        interval = max(1, min(MAX_INTERVAL, interval))
        due = (today + timedelta(days=interval)).isoformat()
        db.execute('''UPDATE memory_verses SET reps=?,interval_days=?,ease=?,lapses=?,due_on=?,last_reviewed_on=?
                      WHERE id=?''', (reps, interval, round(ease, 2), lapses, due, today.isoformat(), m['id']))
    return {'saved': True, 'due_on': due, 'interval_days': interval}


def memory_state(db, data):
    """Retire a memory verse (it stays listed, and can come back) or restore it."""
    with db:
        changed = db.execute('UPDATE memory_verses SET retired_at=? WHERE id=?',
                             (None if data.get('restore') else now(), data.get('id'))).rowcount
    if not changed:
        raise ValueError('Memory verse not found')
    return {'saved': True}


# ---- Links between passages ----


def link_side(db, side):
    if not isinstance(side, dict) or side.get('start') is None:
        raise ValueError('Choose verses on both sides of the link')
    return check_passage(db, side)


def save_link(db, data):
    note = str(data.get('note') or '').strip()
    if len(note) > 2000:
        raise ValueError('Keep a link note to 2,000 characters')
    stamp = now()
    with db:
        db.execute('BEGIN IMMEDIATE')
        if data.get('id'):
            if not db.execute('UPDATE passage_links SET note=?,updated_at=? WHERE id=? AND deleted_at IS NULL',
                              (note, stamp, data['id'])).rowcount:
                raise ValueError('This link was removed')
            return {'id': data['id']}
        a, b = link_side(db, data.get('from')), link_side(db, data.get('to'))
        if a == b:
            raise ValueError('Link two different passages')
        key = lambda p: (p['book'], p['chapter'], p['start'], p['end'])
        for row in db.execute('SELECT * FROM passage_links WHERE deleted_at IS NULL'):
            ends = {(row['from_book'], row['from_chapter'], row['from_start'], row['from_end']),
                    (row['to_book'], row['to_chapter'], row['to_start'], row['to_end'])}
            if ends == {key(a), key(b)}:
                if note:
                    db.execute('UPDATE passage_links SET note=?,updated_at=? WHERE id=?', (note, stamp, row['id']))
                return {'id': row['id']}
        ident = str(uuid.uuid4())
        insert_dict(db, 'passage_links', dict(
            id=ident, resource=a['resource'], from_book=a['book'], from_chapter=a['chapter'], from_start=a['start'],
            from_end=a['end'], to_book=b['book'], to_chapter=b['chapter'], to_start=b['start'], to_end=b['end'],
            note=note, created_at=stamp, updated_at=stamp))
    return {'id': ident}


def remove_link(db, data):
    with db:
        changed = db.execute('UPDATE passage_links SET deleted_at=?,updated_at=? WHERE id=?',
                             (None if data.get('restore') else now(), now(), data.get('id'))).rowcount
    if not changed:
        raise ValueError('Link not found')
    return {'saved': True}


def chapter_links(db, data):
    """Links touching a chapter, each seen from this chapter (`here`) to the other passage
    (`there`, with its verses' text for a peek)."""
    resource, book, chapter = data.get('resource') or 'NASB95', data.get('book'), int(data.get('chapter'))
    found = []
    for r in rows(db, '''SELECT * FROM passage_links WHERE deleted_at IS NULL AND resource=? AND
            ((from_book=? AND from_chapter=?) OR (to_book=? AND to_chapter=?)) ORDER BY created_at''',
                  (resource, book, chapter, book, chapter)):
        sides = [{'book': r[f'{s}_book'], 'chapter': r[f'{s}_chapter'], 'start': r[f'{s}_start'], 'end': r[f'{s}_end']}
                 for s in ('from', 'to')]
        pairs = [(sides[0], sides[1])] if (sides[0]['book'], sides[0]['chapter']) == (book, chapter) else []
        if (sides[1]['book'], sides[1]['chapter']) == (book, chapter):
            pairs.append((sides[1], sides[0]))
        for here, there in pairs:
            there = {**there, 'verses': verse_texts(db, resource, there['book'], there['chapter'], there['start'], there['end'])}
            found.append({'id': r['id'], 'note': r['note'], 'created_at': r['created_at'], 'here': here, 'there': there})
    return found


def all_links(db):
    return rows(db, 'SELECT * FROM passage_links WHERE deleted_at IS NULL ORDER BY created_at DESC')


# ---- Notebook and tag introductions ----


def save_description(db, data):
    table = {'notebook': 'notebooks', 'tag': 'tags'}.get(data.get('kind'))
    text = data.get('description')
    if table is None or not isinstance(text, str):
        raise ValueError('Choose a notebook or tag')
    text = text.strip()
    if len(text) > 10000:
        raise ValueError('Keep an introduction to 10,000 characters')
    with db:
        if not db.execute(f'UPDATE {table} SET description=?,updated_at=? WHERE id=? AND deleted_at IS NULL',
                          (text, now(), data.get('id'))).rowcount:
            raise ValueError('This notebook or tag was removed')
    return {'saved': True}


# ---- Today, and restoring from an archive ----


def today_payload(db, data=None):
    review = review_today(db, data)
    memory = memory_list(db, data)
    return {**review, 'on_this_day': on_this_day(db, data), 'plans': plans(db, data),
            'memory_due': memory['due'], 'memory_count': sum(1 for m in memory['verses'] if not m['retired_at'])}


def restore_daily(db, data):
    for r in data.get('review_items', []):
        values = check_review_row(r)
        if not db.execute(f"SELECT 1 FROM {ITEM_TABLES[r['item_type']]} WHERE id=?", (r['item_id'],)).fetchone():
            raise ValueError('Archive review state refers to a missing note or highlight')
        db.execute('INSERT INTO review_items VALUES(?,?,?,?,?,?,?,?)', values)
    for r in data.get('reading_log', []):
        passage = check_passage(db, {**r, 'start': None, 'end': None})
        insert_dict(db, 'reading_log', dict(id=r['id'], **{k: passage[k] for k in ['resource', 'book', 'chapter']},
                                            read_on=check_day(r['read_on'], 'reading day'), created_at=r['created_at']))
    names = {b['book'] for b in book_chapters(db)}
    for p in data.get('reading_plans', []):
        tracks = json.loads(p['tracks'])
        if p['kind'] in CALENDARS:
            # Each day's readings; a day may have none (M'Cheyne's 29 February).
            try:
                valid = bool(tracks) and all(calendar_reading(code)[0] in names for day in tracks for code in day)
            except (TypeError, ValueError, AttributeError):
                valid = False
        else:
            valid = p['kind'] in PLANS and tracks and all(t and all(b in names for b in t) for t in tracks)
        if not valid:
            raise ValueError('Invalid reading plan in archive')
        insert_dict(db, 'reading_plans', {**{k: p[k] for k in ['id', 'kind', 'name', 'tracks', 'created_at',
                                                                'finished_at', 'removed_at']},
                                          'start_on': check_day(p['start_on']), 'end_on': check_day(p['end_on'])})
    for m in data.get('memory_verses', []):
        passage = check_passage(db, m)
        source_hash = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?',
                                 (passage['resource'], passage['book'], passage['chapter'])).fetchone()[0]
        if m['start'] is None or m['source_hash'] != source_hash:
            raise ValueError('Archive memory verse does not match the source')
        insert_dict(db, 'memory_verses', {k: m[k] for k in ['id', 'resource', 'book', 'chapter', 'start', 'end',
                    'source_hash', 'created_at', 'interval_days', 'ease', 'reps', 'lapses', 'last_reviewed_on',
                    'retired_at']} | {'due_on': check_day(m['due_on'])})
    for link in data.get('passage_links', []):
        for side in ('from', 'to'):
            link_side(db, {'resource': link['resource'], **{k: link[f'{side}_{k}'] for k in ['book', 'chapter', 'start', 'end']}})
        if not isinstance(link['note'], str) or len(link['note']) > 2000:
            raise ValueError('Invalid link note in archive')
        insert_dict(db, 'passage_links', {k: link[k] for k in [
            'id', 'resource', 'from_book', 'from_chapter', 'from_start', 'from_end', 'to_book', 'to_chapter',
            'to_start', 'to_end', 'note', 'created_at', 'updated_at', 'deleted_at']})
