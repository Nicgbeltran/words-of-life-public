"""Sermons the author heard: his own record of them (docs/native-plan.md, decision 51), for `wol
my-sermons` and the MCP tool `my_sermons`. Not Spurgeon's sermons (server/sermons.py), which are
reference data.

The Mac app keeps them in its archive's `sermon_study` section, which server.native writes beside
its copy of the study (sermon_study.json): each sermon (title, speaker, the day, its main passage,
and the translation the speaker reads from, a label only: NASB95 stays the study text), the
passages it cited in order, the notes in it (each with its part: capture, study or discussion;
its kind: a note or a main point of the outline; and its order), and the sermon's own pages:
notes whose anchor is the sermon itself (resource `session:<id>`), which server/booknotes.py also
adds to search, saved filters and get_note. Also there (lane H): the church's outlines kept with each
sermon (`outlines`: a PDF or picture as it came, or words pasted) and the page templates the author made
or changed (`templates`; the built-ins are shared/sermon-templates.json).

A journal day (server/journal.py) is kept as a sermon record whose id is `journal-<day>`. It is never a
sermon here: `rows` leaves journal days out and gives one row per id (two devices may each have made
one), and the list, a sermon by ID or title and the counts all read through it.
"""
import json
from datetime import date, datetime, timezone
from pathlib import Path
from server import booknotes, journal
from server.organization import study_payload

PARTS = ('capture', 'study', 'discussion')
PART_NAMES = {'capture': 'Sermon capture', 'study': 'My study', 'discussion': 'Discussion'}


def section(home):
    """The archive's sermon_study, as server.native wrote it beside the study (empty when none)."""
    return booknotes.read(Path(home) / booknotes.SERMONS)


def rows(data):
    """The sermons he heard: one row per id (the winner of any copies, server/journal.py `resolve`),
    journal days left out."""
    return [s for s in journal.resolve(data.get('sermons', [])) if not journal.is_journal(s['id'])]


def title(sermon):
    """Its title, or "Sermon, 5 October 2026" while it has none (as the app's displayTitle). A journal
    day's row, should one ever be asked, is "Journal, 2 December 2026", never a sermon."""
    if journal.is_journal(sermon.get('id')):
        return journal.title(journal.journal_day(sermon['id']))
    if sermon.get('title'):
        return sermon['title']
    try:
        d = date.fromisoformat(sermon.get('held_on') or '')
    except ValueError:
        return 'Sermon'
    return f'Sermon, {d.day} {d:%B %Y}'


def cited(data, sermon_id, removed=False):
    """The passages a sermon cited, in order, each once (as the app reads them)."""
    rows = [p for p in data.get('passages', []) if p.get('sermon_id') == sermon_id and bool(p.get('removed_at')) == removed]
    rows.sort(key=lambda p: (p.get('position') or 0, p.get('created_at') or '', p.get('id') or ''))
    out = []
    for p in rows:
        if p.get('reference') and p['reference'] not in out:
            out.append(p['reference'])
    return out


def entries(data, sermon_id):
    """A sermon's live entries, one per id (the newest of any copies two devices made)."""
    newest = {}
    for e in data.get('entries', []):
        if e.get('sermon_id') == sermon_id and (e['id'] not in newest or (e.get('updated_at') or '') > (newest[e['id']].get('updated_at') or '')):
            newest[e['id']] = e
    return [e for e in newest.values() if not e.get('removed_at')]


def outlines(data, sermon_id, removed=False):
    """The church's outlines kept with a sermon (a file as it came, or words pasted), in order: what each
    is, and a pasted one's words. A file's bytes stay in the archive; they are never quoted here."""
    rows = [o for o in data.get('outlines', []) if o.get('sermon_id') == sermon_id and bool(o.get('removed_at')) == removed]
    rows.sort(key=lambda o: (o.get('position') or 0, o.get('created_at') or '', o.get('id') or ''))
    return [dict(id=o['id'], name=o.get('name') or '', kind=o.get('kind') or 'text', content_type=o.get('content_type') or '',
                 size=o.get('byte_count') or 0, text=o.get('text') or '' if o.get('kind') == 'text' else '',
                 created_at=o.get('created_at')) for o in rows]


BUILT_IN_TEMPLATES = json.loads((Path(__file__).resolve().parents[1] / 'shared/sermon-templates.json').read_text())['templates']


def templates(home, removed=False):
    """Sermon page templates (shared/sermon-templates.json's built-ins, each as the author changed it if he
    did, then his own by name), or the removed ones. A template sets up a sermon's first page: its paper
    ('' for the device's own) and the headings printed on it."""
    rows = [t for t in section(home).get('templates', []) if bool(t.get('deleted_at')) == removed]
    if removed:
        return [dict(id=t['id'], name=t.get('name') or '', built_in=t.get('built_in') or '', paper=t.get('paper') or '',
                     headings=t.get('headings') or [], removed=True) for t in rows]
    newest = {}
    for t in sorted(rows, key=lambda t: t.get('updated_at') or ''):
        newest[t.get('built_in') or ('own', t.get('name', '').casefold())] = t
    out = []
    for b in BUILT_IN_TEMPLATES:
        t = newest.get(b['id'])
        out.append(dict(id='builtin:' + b['id'], name=(t or b)['name'], built_in=b['id'], paper=(t or b).get('paper') or '',
                        headings=(t or b).get('headings') or [], edited=bool(t), about=b.get('about', '')))
    taken = {t['name'].casefold() for t in out}
    own = [t for key, t in newest.items() if isinstance(key, tuple) and t.get('name', '').casefold() not in taken]
    for t in sorted(own, key=lambda t: t.get('name', '').casefold()):
        out.append(dict(id=t['id'], name=t.get('name') or '', built_in='', paper=t.get('paper') or '', headings=t.get('headings') or [],
                        edited=False, about=''))
    return out


def recording(rows, session_id):
    """The same whole-row winner as SermonRecordings; select tombstones before filtering."""
    def stamp(value):
        if not value:
            return 0.0
        parsed = datetime.fromisoformat(value.replace('Z', '+00:00'))
        if parsed.tzinfo is None:
            parsed = parsed.replace(tzinfo=timezone.utc)
        return parsed.timestamp() - 978307200

    def precise(row, field):
        value = row.get(field + '_reference')
        return float(value) if value is not None else stamp(row.get(field))

    def key(row):
        tie = '\x1f'.join(['0' if row.get('removed_at') else '1', row.get('choice_json') or '{}',
                           str(precise(row, 'created_at')),
                           str(precise(row, 'removed_at')) if row.get('removed_at') else '', row.get('session_id') or ''])
        return (-precise(row, 'updated_at'), row.get('id') or '', tie)
    found = sorted((r for r in rows if r.get('session_id') == session_id), key=key)
    return dict(found[0]) if found else None


def recording_for(home, session_id):
    path = Path(home) / 'sermon_recordings.json'
    try:
        rows = json.loads(path.read_text())
    except (OSError, ValueError):
        rows = []
    row = recording(rows, session_id)
    if row:
        try:
            row['choice'] = json.loads(row['choice_json'])
        except (KeyError, ValueError):
            row['choice'] = None
    return row


def summary(data, s):
    return dict(id=s['id'], title=title(s), speaker=s.get('speaker') or '', held_on=s.get('held_on'), started_at=s.get('started_at'),
                passage=s.get('passage'), speaker_reads=s.get('speaker_reads') or '', cited=cited(data, s['id']),
                citations=[dict(id=p['id'], reference=p.get('reference'), cited_at=p.get('cited_at'))
                           for p in data.get('passages', []) if p.get('sermon_id') == s['id'] and not p.get('removed_at')],
                entries=len(entries(data, s['id'])), outlines=len(outlines(data, s['id'])), in_trash=bool(s.get('deleted_at')),
                created_at=s.get('created_at'), updated_at=s.get('updated_at'))


def listing(home, query=None, trash=False):
    """Sermons (or those in Trash), the latest day first; with `query`, those whose title, speaker,
    day, translation, main or cited passages hold every word of it (any case)."""
    data = section(home)
    found = [summary(data, s) for s in rows(data) if bool(s.get('deleted_at')) == trash]
    words = (query or '').casefold().split()
    if words:
        def text(s):
            return '\n'.join([s['title'], s['speaker'], s['held_on'] or '', s['speaker_reads'], s['passage'] or ''] + s['cited']).casefold()
        found = [s for s in found if all(w in text(s) for w in words)]
    found.sort(key=lambda s: (s['held_on'] or '', s['created_at'] or '', s['id']), reverse=True)
    return found


def find(home, ref):
    """A sermon's row by ID, a unique start of one (6+ characters), or its title (any case)."""
    found = rows(section(home))
    exact = [s for s in found if s['id'] == ref]
    if exact:
        return exact[0]
    if len(ref) >= 6:
        start = [s for s in found if s['id'].startswith(ref.lower())]
        if len(start) == 1:
            return start[0]
    wanted = ref.casefold()
    for match in ([s for s in found if title(s).casefold() == wanted], [s for s in found if wanted in title(s).casefold()]):
        live = [s for s in match if not s.get('deleted_at')] or match
        if len(live) == 1:
            return live[0]
        if len(live) > 1:
            raise ValueError(f'{len(live)} sermons match “{ref}”; name one by its ID')
    raise ValueError(f'No sermon “{ref}” (wol my-sermons lists them)')


def reference(note):
    if note.get('place'):
        return note['place']
    return f"{note['book']} {note['chapter']}:{note['start']}" + (f"–{note['end']}" if note['end'] != note['start'] else '')


def sermon(db, home, ref):
    """One sermon: its fields, the passages it cited, and its notes part by part in order (its own
    pages, and notes on Scripture or a book put in it), with their current words."""
    data = section(home)
    s = find(home, ref)
    on_books, _ = booknotes.items(db, home)
    notes = {n['id']: n for n in study_payload(db)['notes'] + on_books}
    rank = {p: i for i, p in enumerate(PARTS)}
    live = sorted(entries(data, s['id']), key=lambda e: (rank.get(e.get('part'), len(PARTS)), e.get('position') or 0,
                                                         e.get('created_at') or '', e['id']))
    placed = {e['note_id'] for e in live}
    waiting = sorted((n for n in notes.values() if n['resource'] == booknotes.SESSION + s['id'] and n['id'] not in placed),
                     key=lambda n: (n['created_at'], n['id']))
    parts = {p: [] for p in PARTS}

    def item(note, part, kind):
        return dict(id=note['id'], part=part, kind=kind, page=note['resource'].startswith(booknotes.SESSION),
                    reference=reference(note), quote=note.get('quote') or '', body=note.get('body') or '',
                    created_at=note['created_at'], modified_at=note.get('modified_at'))

    for e in live:
        note = notes.get(e['note_id'])
        if note and not note.get('deleted_at') and e.get('part') in parts:
            parts[e['part']].append(item(note, e['part'], e.get('kind') or 'note'))
    parts['capture'] += [item(n, 'capture', 'note') for n in waiting if not n.get('deleted_at')]
    return dict(summary(data, s), recording=recording_for(home, s['id']), removed_passages=cited(data, s['id'], removed=True),
                outline_files=outlines(data, s['id']), removed_outlines=outlines(data, s['id'], removed=True),
                parts=[dict(part=p, name=PART_NAMES[p], notes=parts[p]) for p in PARTS])
