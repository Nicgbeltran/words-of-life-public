"""A book's outline as the author keeps it in the native app (lane w1-bookpage): outline paragraphs (each
starting at a verse, titled by him, NASB95's section heading there until he does), divisions grouping them,
the book's purpose, key verses and the book's layout. The archive's `book_outline` section holds every
version of every item (append-only; a removal is a version with `removed`); server/native.py writes it to
`book_outline.json`. This resolves it by the app's `BookOutline.resolve`/`build` rules: the newest version
of each item wins (its `created_at`, a tie settled by its id), divisions hidden under a newer one are listed
as removed, and the first verse keeps its last title. One difference: the app also drops paragraph starts and
key verses outside the book's verses (it knows each chapter's last verse); this read doesn't."""
import json
import sqlite3
from pathlib import Path

FILE = 'book_outline.json'


def load(home):
    path = Path(home) / FILE
    if not path.exists():
        return []
    rows = json.loads(path.read_text() or '[]')
    return [r for r in rows if isinstance(r, dict) and r.get('id') and r.get('entry_id') and r.get('book')]


def resolve(rows):
    """The newest version of each item, by `entry_id`."""
    newest = {}
    for r in rows:
        known = newest.get(r['entry_id'])
        if known is None or (r.get('created_at') or '', r['id']) > (known.get('created_at') or '', known['id']):
            newest[r['entry_id']] = r
    return newest


def headings(home, study, book):
    """NASB95's section headings in the book, from `nasb95-notes.sqlite3` where the data home has it, only
    in chapters whose text they were read against (as the app's `ReferenceData.sections`)."""
    path = Path(home) / 'nasb95-notes.sqlite3'
    if not path.exists():
        return []
    current = {}
    if study is not None:
        try:
            current = dict(study.execute("SELECT chapter, hash FROM chapters WHERE resource='NASB95' AND book=?", (book,)).fetchall())
        except sqlite3.Error:
            current = {}
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        built = dict(db.execute('SELECT chapter, hash FROM chapters WHERE book=?', (book,)).fetchall())
        found = []
        for chapter, verse, text in db.execute(
                "SELECT chapter, verse, text FROM headings WHERE book=? AND kind IN ('section','stanza') ORDER BY chapter, position", (book,)):
            if current and current.get(chapter) != built.get(chapter):
                continue
            found.append(((chapter, verse), text))
        return found
    except sqlite3.Error:
        return []
    finally:
        db.close()


def outline(rows, book, heads=()):
    """The book's outline: paragraph starts (the first verse, each heading not joined away, each of his
    starts), his titles, divisions (newest first, none overlapping), purpose, key verses, layout, removed."""
    mine = [r for r in rows if r['book'] == book]
    live = resolve(mine)
    def place(r):
        return (int(r.get('chapter') or 0), int(r.get('verse') or 0))
    def end(r):
        return (int(r['end_chapter']), int(r['end_verse'])) if r.get('end_chapter') is not None and r.get('end_verse') is not None else None
    starts = {(1, 1): {'heading': None, 'his': None}}
    for at, title in heads:
        v = live.get(f'{book}|paragraph|{at[0]}|{at[1]}')
        if v and v.get('removed') and at != (1, 1):
            continue
        starts.setdefault(at, {'heading': None, 'his': None})
        starts[at]['heading'] = starts[at]['heading'] or title
    for v in live.values():
        if v.get('kind') == 'paragraph' and not v.get('removed'):
            starts.setdefault(place(v), {'heading': None, 'his': None})['his'] = v
    # The first verse's own version (titled), even when its newest says removed (it can't be joined).
    first = live.get(f'{book}|paragraph|1|1')
    if first and first.get('removed') and starts[(1, 1)]['his'] is None:
        titled = [r for r in mine if r['entry_id'] == first['entry_id'] and r.get('text')]
        kept = max(titled, key=lambda r: (r.get('created_at') or '', r['id']))['text'] if titled else ''
        starts[(1, 1)]['his'] = dict(first, text=kept, by_claude=False)
    order = sorted(starts)
    paragraphs = [dict(start=at, title=(starts[at]['his'] or {}).get('text') or '', heading=starts[at]['heading'],
                       version=(starts[at]['his'] or {}).get('id'), by_claude=bool((starts[at]['his'] or {}).get('by_claude')))
                  for at in order]
    taken, divisions, hidden = set(), [], []
    for v in sorted((v for v in live.values() if v.get('kind') == 'division' and not v.get('removed') and end(v)),
                    key=lambda v: (v.get('created_at') or '', v['id']), reverse=True):
        idx = [i for i, p in enumerate(paragraphs) if place(v) <= p['start'] <= end(v)]
        if not idx:
            continue
        if taken & set(idx):
            hidden.append(v['entry_id'])
            continue
        taken |= set(idx)
        divisions.append(dict(id=v['entry_id'], title=v.get('text') or '', version=v['id'], first=idx[0], last=idx[-1],
                              start=place(v), end=end(v)))
    divisions.sort(key=lambda d: d['first'])
    purpose = live.get(f'{book}|purpose')
    layout = live.get(f'{book}|layout')
    keys = sorted((place(v), end(v) or place(v)) for v in live.values() if v.get('kind') == 'key' and not v.get('removed'))
    removed = sorted([v['entry_id'] for v in live.values() if v.get('removed') and v.get('kind') != 'layout'
                      and v['entry_id'] != f'{book}|paragraph|1|1'] + hidden)
    return dict(book=book, paragraphs=paragraphs, divisions=divisions,
                purpose=(purpose or {}).get('text') or '' if purpose and not purpose.get('removed') else '',
                purpose_version=purpose['id'] if purpose and not purpose.get('removed') else None,
                key_verses=keys, layout_id=layout.get('layout_id') if layout and not layout.get('removed') else None,
                removed=removed, versions=len(mine))


def label(at):
    return f'{at[0]}:{at[1]}'


def key_label(book, pair):
    a, b = pair
    if a == b:
        return f'{book} {label(a)}'
    return f'{book} {label(a)}–{b[1]}' if a[0] == b[0] else f'{book} {label(a)}–{label(b)}'


def markdown(o, layout_name=None):
    book = o['book']
    lines = [f'# {book}: outline']
    if o['purpose']:
        lines.append(f"Purpose: {o['purpose']} (version {o['purpose_version']})")
    if o['key_verses']:
        lines.append('Key verses: ' + ', '.join(key_label(book, k) for k in o['key_verses']))
    if layout_name or o['layout_id']:
        lines.append(f"Layout: {layout_name or o['layout_id']}")
    by_first = {d['first']: d for d in o['divisions']}
    inside = {i for d in o['divisions'] for i in range(d['first'], d['last'] + 1)}
    lines.append('')
    for i, p in enumerate(o['paragraphs']):
        if i in by_first:
            d = by_first[i]
            lines.append(f"## {d['title'] or 'Division'} ({label(d['start'])}–{label(d['end'])}; {d['id']}, version {d['version']})")
        title = p['title'] or (f"[NASB95's heading] {p['heading']}" if p['heading'] else '(untitled)')
        version = f" (version {p['version']})" if p['version'] else ''
        lines.append(f"{'  ' if i in inside else ''}- {label(p['start'])} {title}{version}{' [Claude]' if p['by_claude'] else ''}")
    if o['removed']:
        lines += ['', 'Removed (restore brings back): ' + ', '.join(o['removed'])]
    return '\n'.join(lines)


def layout_name(home, layout_id):
    """The layout's name from study_setups.json, where the data home has it."""
    if not layout_id:
        return None
    path = Path(home) / 'study_setups.json'
    try:
        setups = json.loads(path.read_text()) if path.exists() else {}
    except ValueError:
        return None
    for a in (setups.get('arrangements') or []) if isinstance(setups, dict) else []:
        if isinstance(a, dict) and (a.get('id') == layout_id or a.get('uid') == layout_id):
            return a.get('name')
    return None


def listing(rows):
    """Each book with an outline, and how many versions it holds."""
    books = {}
    for r in rows:
        books[r['book']] = books.get(r['book'], 0) + 1
    return [dict(book=b, versions=n) for b, n in sorted(books.items())]
