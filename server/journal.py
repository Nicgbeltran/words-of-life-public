"""The journal: a page for every day (lane journal, docs/lanes/journal.md), for `wol journal` and the
MCP tool `journal`.

A journal day is stored as a sermon record: a row of the archive's `sermon_study.sermons` whose id is
`journal-<yyyy-MM-dd>`, with its handwriting on the sermon's leaf (`writing_leaves`, `writing_pieces`).
It has no title, speaker, `held_on` or main passage; the passages cited on it are `sermon_study.passages`
rows as a sermon's are. This file mirrors native/WordsOfLife/Model/JournalDays.swift:

- `is_journal` is the one test, asked by every reader of sermon rows: a journal day is never shown,
  counted or named as a sermon (server/sermon_record.py leaves them out), never placed on a chapter of
  the Bible (server/leaves.py), never an event of a verse's story (server/history.py).
- Two devices may each make a day's row before they sync, so a store can hold two rows with one id that
  differ. `resolve` gives one winner per id, as Swift's `JournalDays.resolved`: the newest `updated_at`,
  then the earliest `created_at`, then the later `deleted_at`. Every reader of sermon rows takes its
  rows from it.
- The day turns at 3 a.m. local time (`today`): 00:30 is still last night's page.

Nothing here imports the rest of the server at the top, so the readers of sermon rows can import it.
"""
import re
import time
from datetime import date, datetime
from pathlib import Path

JOURNAL_PREFIX = 'journal-'
# The hour the journal's day turns over (JournalDays.turnHour).
TURN_HOUR = 3
MONTHS = ('January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October',
          'November', 'December')
_DAY = re.compile(r'\d{4}-\d\d-\d\d')


def is_journal(uid):
    """Whether a sermon record's id names a journal day. The one test; ask it, never the prefix."""
    return isinstance(uid, str) and uid.startswith(JOURNAL_PREFIX)


def checked_day(day):
    """A day as the app keeps days ("2026-12-02"), checked: None for anything else."""
    if not isinstance(day, str) or not _DAY.fullmatch(day):
        return None
    try:
        date.fromisoformat(day)
    except ValueError:
        return None
    return day


def journal_day(uid):
    """The day a journal id names, checked; None for a sermon's id or a day that isn't one."""
    return checked_day(uid[len(JOURNAL_PREFIX):]) if is_journal(uid) else None


def uid(day):
    """"journal-2026-12-02" for a checked day; None for anything else."""
    return JOURNAL_PREFIX + day if checked_day(day) else None


def today(now=None):
    """The journal's day now: the local calendar day of three hours ago (JournalDays.today). `now` is a
    datetime (a naive one is local time)."""
    stamp = time.time() if now is None else now.timestamp()
    return datetime.fromtimestamp(stamp - TURN_HOUR * 3600).date().isoformat()


def _words(day):
    day = checked_day(day)
    if not day:
        return None
    d = date.fromisoformat(day)
    return f'{d.day} {MONTHS[d.month - 1]} {d.year}'


def title(day):
    """"Journal, 2 December 2026": the record's name (JournalDays.title); "Journal" without a day."""
    words = _words(day)
    return 'Journal, ' + words if words else 'Journal'


def label(uid):
    """How a journal day reads where a sermon reads "Sermon · …": "Journal · 2 December 2026"."""
    words = _words(journal_day(uid))
    return 'Journal · ' + words if words else 'Journal'


def _stamp(value):
    from server.leaves import time_key
    return time_key(value if isinstance(value, str) else '')


def _loses(a, b):
    """Whether copy `a` loses to copy `b` (JournalDays.resolved's order)."""
    updated = _stamp(a.get('updated_at')), _stamp(b.get('updated_at'))
    if updated[0] != updated[1]:
        return updated[0] < updated[1]
    created = _stamp(a.get('created_at')), _stamp(b.get('created_at'))
    if created[0] != created[1]:
        return created[0] > created[1]
    return _stamp(a.get('deleted_at')) < _stamp(b.get('deleted_at'))


def winner(copies):
    """One of the rows that share an id: the newest change, then the earliest made, then the one with
    the later `deleted_at`; None of none."""
    best = None
    for row in copies:
        if best is None or _loses(best, row):
            best = row
    return best


def resolve(rows):
    """One row per id, the winner of each, in the order the ids first come. Sermons and journal days
    alike: every reader of `sermon_study.sermons` takes its rows from here."""
    order, groups = [], {}
    for row in rows or []:
        if not isinstance(row, dict) or 'id' not in row:
            continue
        if row['id'] not in groups:
            order.append(row['id'])
        groups.setdefault(row['id'], []).append(row)
    return [winner(groups[ident]) for ident in order]


def _source(source):
    """(sermon_study, the archive if one was given, the data home if one was given)."""
    if isinstance(source, dict):
        if 'sermon_study' in source:
            return source.get('sermon_study') or {}, source, None
        return source, None, None
    from server import sermon_record
    return sermon_record.section(source), None, Path(source)


def _pages(uid, archive, home):
    """A day's handwritten pages, from the reader a sermon's pages come from (server/leaves.py, as
    server/sermon_scroll.py reads them): each as the leaf read gives it, with its leaf, how many strokes
    it has and the words typed on it, top to bottom."""
    from server import leaves
    if home is not None:
        projected = leaves.read(home, session=uid)
    elif archive is not None:
        projected = leaves.project(archive, session=uid)
    else:
        projected = []
    out = []
    for leaf in projected:
        for page in leaf['pages']:
            if page.get('legacy'):
                continue
            typed = sorted((e['body'] for e in page['elements'] if e.get('kind') == 'text' and isinstance(e.get('body'), dict)),
                           key=lambda body: (body.get('y', 0), body.get('x', 0)))
            out.append(dict(page, leaf_id=leaf['id'], strokes=sum(e.get('kind') == 'stroke' for e in page['elements']),
                            texts=[body.get('text', '') for body in typed if body.get('text')]))
    return out


def days(source, day=None, limit=None, pages=False, trash=False, unwritten=False, now=None):
    """The journal's days, the newest first, one per id (JournalDays.journalDays).

    `source` is a data home (the copy server.native keeps), an archive, or its `sermon_study`. Each day:
    its id, day, title, the passages cited on it in order (removed ones left out, the same passage
    once), `started_at`, `deleted_at`. `day` ("today", or yyyy-MM-dd) gives that one day. Days in Trash
    come only with `trash` (and then only those). A day opened and never written (no `started_at`) is
    left out unless `unwritten`, or it is the `day` asked for. With `pages`, each day's handwritten
    pages (`_pages`), and from a data home the words this device read in its handwriting."""
    from server import sermon_record
    data, archive, home = _source(source)
    wanted = None
    if day is not None:
        wanted = today(now) if day == 'today' else checked_day(day)
        if not wanted:
            raise ValueError('Give a day as yyyy-MM-dd, or "today"')
    rows = [r for r in resolve(data.get('sermons', [])) if journal_day(r['id'])]
    rows = [r for r in rows if bool(r.get('deleted_at')) == bool(trash)
            and (journal_day(r['id']) == wanted if wanted else unwritten or bool(r.get('started_at')))]
    rows.sort(key=lambda r: r['id'], reverse=True)
    if limit is not None:
        rows = rows[:max(0, limit)]
    found = [dict(id=r['id'], day=journal_day(r['id']), title=title(journal_day(r['id'])), cited=sermon_record.cited(data, r['id']),
                  started_at=r.get('started_at'), deleted_at=r.get('deleted_at'), in_trash=bool(r.get('deleted_at')),
                  written=bool(r.get('started_at')), created_at=r.get('created_at'), updated_at=r.get('updated_at')) for r in rows]
    if pages and found:
        read = None
        if home is not None:
            from server import handwriting
            read = handwriting.every(home, facet=handwriting.JOURNAL)
        for item in found:
            item['pages'] = _pages(item['id'], archive, home)
            if read is not None:
                lines = sorted((h for h in read['hits'] if h.get('session_id') == item['id']),
                               key=lambda h: (h.get('created_at') or '', h['id']))
                item['handwriting_state'] = read['state']
                item['handwriting'] = [dict(text=h['text'], corrected=h['corrected'], page_id=h.get('page_id'),
                                            created_at=h.get('created_at')) for h in lines]
    return found


def as_text(result):
    """`wol journal`'s words: a line a day, with its passages; with pages, what is on each."""
    if not result['days']:
        if result.get('day'):
            return f"No journal page for {_words(result['day'])}" + (' in Trash.' if result['trash'] else '.')
        return 'No journal days in Trash.' if result['trash'] else 'No journal days yet.'
    lines = []
    for d in result['days']:
        facts = [] if d['written'] else ['opened, nothing written']
        lines.append(d['title'] + ('  [in Trash]' if d['in_trash'] else '') + (f"  ({'; '.join(facts)})" if facts else ''))
        if d['cited']:
            lines.append('  Cited: ' + ', '.join(d['cited']))
        for number, page in enumerate(d.get('pages', []), 1):
            lines.append(f"  Page {number}: {page['strokes']} strokes, {page['width']} × {page['height']} ({page['paper']}; "
                         f"leaf {page['leaf_id']})")
            if page['texts']:
                lines.append('    Typed: ' + ' / '.join(t.replace('\n', ' ') for t in page['texts']))
        if d.get('handwriting'):
            lines.append('  Handwriting: ' + ' / '.join(h['text'].replace('\n', ' ') for h in d['handwriting']))
        elif d.get('handwriting_state') == 'unavailable' and d.get('pages'):
            lines.append('  Handwriting: not read on this device')
    return '\n'.join(lines)
