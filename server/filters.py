"""Study filters shared by saved filters, the CLI and the MCP tools; a port of src/study.ts.

A filter definition is the workspace's state as data:
  view      "All" | "Notes" | "Highlights"
  query     words, a passage ("Rom 8"), #tag prefixes, "phrases"
  notebook  a notebook ID, "unfiled", or ""
  tag       a tag ID or ""
  book      "", "ot", "nt", "other", "unplaced", "group:<name>" (shared/book-groups.json) or a book name
  dates     {"field": "created"|"edited", "preset": ""|"today"|"7d"|"30d"|"90d"|"month"|"last-month"|"quarter"|"year",
             "from": "YYYY-MM-DD"|None, "to": "YYYY-MM-DD"|None}
  sort      "canon" | "recent";  color, palette  (highlight views)
  content   "" | "typed" | "handwritten" | "mixed"  (notes only: the Mac app's kind of note, from its words)
Presets stay relative to the day the filter is used.
"""
import json
import re
from datetime import date, datetime, timedelta
from pathlib import Path

BOOK_GROUPS = json.loads((Path(__file__).resolve().parents[1] / 'shared/book-groups.json').read_text())
PRESETS = {'', 'today', '7d', '30d', '90d', 'month', 'last-month', 'quarter', 'year'}
DAY = re.compile(r'^\d{4}-\d{2}-\d{2}$')
CONTENT = ('typed', 'handwritten', 'mixed')


def note_content(body):
    """What a note holds, as the Mac app's NoteFilter.Content: typed words only, drawings only (the
    words pasted onto their pages belong to them), or both."""
    from server.drawings import REFERENCE
    drawings = bool(REFERENCE.search(body or ''))
    words = bool(REFERENCE.sub('', body or '').strip())
    return 'mixed' if words and drawings else 'handwritten' if drawings else 'typed' if words else ''


def check_definition(db, definition):
    """Return a canonical copy of a filter definition, or raise ValueError naming what is wrong."""
    if not isinstance(definition, dict):
        raise ValueError('A filter must be an object')
    known = {'view', 'query', 'notebook', 'tag', 'book', 'dates', 'sort', 'color', 'palette', 'meaning', 'content'}
    extra = set(definition) - known
    if extra:
        raise ValueError(f"Unknown filter setting: {', '.join(sorted(extra))}")
    if definition.get('content', '') not in ('', *CONTENT):
        raise ValueError('Filter content must be typed, handwritten or mixed')
    clean = {}
    for key in ['query', 'notebook', 'tag', 'book', 'color', 'palette', 'meaning', 'content']:
        value = definition.get(key, '')
        if not isinstance(value, str) or len(value) > 250:
            raise ValueError(f'Filter {key} must be text')
        if value:
            clean[key] = value
    if definition.get('view', 'All') not in ('All', 'Notes', 'Highlights'):
        raise ValueError('Filter view must be All, Notes or Highlights')
    if definition.get('sort', 'recent') not in ('canon', 'recent'):
        raise ValueError('Filter order must be canon or recent')
    clean['view'] = definition.get('view', 'All')
    clean['sort'] = definition.get('sort', 'recent')
    book = clean.get('book', '')
    if book and book not in ('ot', 'nt', 'other', 'unplaced') and not (book.startswith('group:') and book[6:] in BOOK_GROUPS) \
            and not db.execute('SELECT 1 FROM chapters WHERE book=?', (book,)).fetchone():
        raise ValueError(f'Unknown book or group: {book}')
    dates = definition.get('dates')
    if dates is not None:
        if not isinstance(dates, dict) or dates.get('field') not in ('created', 'edited') \
                or dates.get('preset', '') not in PRESETS or set(dates) - {'field', 'preset', 'from', 'to'}:
            raise ValueError('Filter dates need a field (created or edited) and a known preset')
        for end in ('from', 'to'):
            if dates.get(end) not in (None, '') and not (isinstance(dates[end], str) and DAY.match(dates[end])):
                raise ValueError('Filter dates must look like 2026-10-03')
        span = {k: dates[k] for k in ('preset', 'from', 'to') if dates.get(k)}
        if span:
            clean['dates'] = {'field': dates['field'], **span}
    return clean


def book_matches(book, spec, testament, resource='NASB95'):
    if not spec:
        return True
    if spec == 'other':
        return resource.startswith('other:')
    if resource != 'NASB95':
        return False
    if spec in ('ot', 'nt'):
        return testament.get(book) == spec.upper()
    if spec.startswith('group:'):
        return book in BOOK_GROUPS.get(spec[6:], [])
    return book == spec


def date_range(dates, now=None):
    """Local-time bounds [from, to) for a date filter; None where open."""
    if not dates:
        return None, None
    # Work in naive local wall time and convert each boundary on its own, so a boundary on the
    # far side of a daylight-saving change gets that day's offset (1 Jan is PST, not October's PDT).
    wall = (now or datetime.now()).astimezone().replace(tzinfo=None)
    today = datetime(wall.year, wall.month, wall.day)
    preset = dates.get('preset') or ''
    if preset:
        month = datetime(wall.year, wall.month, 1)
        if preset == 'month':
            return month.astimezone(), None
        if preset == 'last-month':  # the whole of last calendar month
            return (month - timedelta(days=1)).replace(day=1).astimezone(), month.astimezone()
        if preset == 'quarter':
            return datetime(wall.year, (wall.month - 1) // 3 * 3 + 1, 1).astimezone(), None
        back = {'today': 0, '7d': 6, '30d': 29, '90d': 89}.get(preset)
        start = datetime(wall.year, 1, 1) if preset == 'year' else today - timedelta(days=back)
        return start.astimezone(), None

    def local(day, extra=0):
        return (datetime.combine(date.fromisoformat(day), datetime.min.time()) + timedelta(days=extra)).astimezone()
    start = local(dates['from']) if dates.get('from') else None
    end = local(dates['to'], 1) if dates.get('to') else None
    return start, end


def date_matches(created, changed, dates, now=None):
    start, end = date_range(dates, now)
    if not start and not end:
        return True
    when = datetime.fromisoformat(created if dates['field'] == 'created' else changed)
    return (not start or when >= start) and (not end or when < end)


def fold_quotes(text):
    return text.replace('’', "'").replace('‘', "'").replace('“', '"').replace('”', '"')


def study_query(text, books):
    """The workspace's search box: a passage, #tag prefixes, "phrases", and words that must all appear."""
    from server.references import parse_reference
    text = text.strip()
    pattern = r'\bhighlight:\s*(?:"([^"]+)"|(\S+))'
    meanings = [(a or b).lower() for a, b in re.findall(pattern, fold_quotes(text), flags=re.I)]
    text = re.sub(pattern, ' ', fold_quotes(text), flags=re.I).strip()
    parsed = parse_reference(text, books) if text else None
    if parsed and 'ref' in parsed:
        ref = parsed['ref']
        if not re.search(r'\d', text):  # "Romans" means the whole book here
            ref = dict(book=ref['book'], chapter=1, endChapter=dict(books)[ref['book']])
        return dict(passage=ref, terms=[], tags=[], meanings=meanings)
    terms, tags = [], []
    for token in re.findall(r'#\S+|"[^"]+"|\S+', fold_quotes(text.lower())):
        if token.startswith('#'):
            if len(token) > 1:
                tags.append(token[1:])
        elif token.strip('"').strip():
            terms.append(token.strip('"').strip())
    return dict(passage=None, terms=terms, tags=tags, meanings=meanings)


def select(db, payload, definition, now=None):
    """Notes and highlights matching a filter definition, in its order (the workspace list, in Python)."""
    from server.documents import COLOR_NAMES, STYLE_LABELS
    from server.drawings import REFERENCE
    from server.references import passage_contains
    from server.store import STYLE_CATALOG
    books = [(r['book'], r['chapters']) for r in db.execute(
        'SELECT book, MAX(chapter) AS chapters, MIN(book_order) AS o FROM chapters GROUP BY book ORDER BY o')]
    order = {b: i for i, (b, _) in enumerate(books)}
    testament = {r['book']: r['testament'] for r in db.execute('SELECT DISTINCT book, testament FROM chapters')}
    groups = {s['id']: s['group'] for s in STYLE_CATALOG}
    notebooks = {n['id']: n['name'] for n in payload['notebooks'] if not n['deleted_at']}
    tags = {t['id']: t['name'] for t in payload['tags'] if not t['deleted_at']}
    query = study_query(definition.get('query', ''), books)
    view = 'Highlights' if query['meanings'] or definition.get('meaning') else definition.get('view', 'All')
    items = [dict(kind='note', **n) for n in payload['notes'] if not n['deleted_at']] if view != 'Highlights' else []
    items += [dict(kind='highlight', **h) for h in payload['highlights']] if view != 'Notes' else []
    found = []
    for item in items:
        notebook, tag = definition.get('notebook'), definition.get('tag')
        item_notebook = item['notebook_id'] if item['notebook_id'] in notebooks else None
        if notebook == 'unfiled' and item_notebook is not None or notebook not in (None, '', 'unfiled') and item_notebook != notebook:
            continue
        if tag and tag not in item['tag_ids']:
            continue
        if definition.get('content') and item['kind'] == 'note' and note_content(item.get('body')) != definition['content']:
            continue
        if definition.get('book') == 'unplaced':
            if item['kind'] != 'note' or not item.get('resource', '').startswith('thought:') or any(not a.get('deleted_at') for a in item.get('note_attachments', [])):
                continue
        elif not (book_matches(item['book'], definition.get('book', ''), testament, item.get('resource', 'NASB95')) or
                any(not a.get('deleted_at') and book_matches(a['book'], definition.get('book', ''), testament, a.get('resource', 'NASB95'))
                    for a in item.get('note_attachments', []))):
            continue
        if not date_matches(item['created_at'], item.get('modified_at') or item.get('updated_at'), definition.get('dates'), now):
            continue
        if item['kind'] == 'highlight':
            if definition.get('color') and item['color'] != definition['color']:
                continue
            if definition.get('palette') and definition['palette'] not in (groups.get(item['style']), item.get('preset_palette'), *item.get('meaning_palettes', [])):
                continue
        if definition.get('meaning'):
            wanted = definition['meaning']
            if (wanted == 'none' and item.get('meaning') is not None) or (wanted != 'none' and item.get('meaning') != wanted):
                continue
        if query['meanings'] and not all(wanted in [name.lower() for name in item.get('meaning_names', [])] for wanted in query['meanings']):
            continue
        # A passage means the Bible's verses (AGENTS.md): a commentary's John 3 page has book "John"
        # and chapter 3 too, and a sermon's own page is on no verse.
        if query['passage'] and not ((item.get('resource', 'NASB95') == 'NASB95' and passage_contains(query['passage'], item)) or
                any(a.get('resource') == 'NASB95' and not a.get('deleted_at') and passage_contains(query['passage'], a)
                    for a in item.get('note_attachments', []))):
            continue
        item_tags = [tags[t] for t in item['tag_ids'] if t in tags]
        if not all(any(fold_quotes(name.lower()).startswith(t) for name in item_tags) for t in query['tags']):
            continue
        label = ' '.join([item.get('preset_name') or '', item.get('preset_palette') or '',
                          STYLE_LABELS.get(item.get('style'), ''), COLOR_NAMES.get(item.get('color'), '')])
        # A note on a book (server/booknotes.py) is found by its book and page as well.
        reference = item.get('place') or f"{item['book']} {item['chapter']}:{item['start']}"
        # A note's title (the Mac app's, server/booknotes.py `titles`) is searched with its words.
        # And the words in its handwriting (booknotes.handwriting: as the Mac read them, or as he corrected them).
        # The words typed, without the drawings' links ("![Handwritten note](drawing:…)" isn't words
        # he wrote: "handwritten" found every note with a drawing, 2026-10-06).
        typed = REFERENCE.sub('\n', item.get('body') or '')
        haystack = fold_quotes('\n'.join([reference, item['quote'], typed, item.get('title') or '', item.get('tail_quote') or '', item.get('handwriting') or '',
                                          notebooks.get(item_notebook, ''), *item_tags, label]).lower())
        if all(term in haystack for term in query['terms']):
            found.append(dict(item, notebook=notebooks.get(item_notebook), tags=item_tags,
                              changed=item.get('modified_at') or item.get('updated_at')))
    if definition.get('sort', 'recent') == 'recent':
        found.sort(key=lambda f: f['changed'], reverse=True)
    else:
        found.sort(key=lambda f: (order.get(f['book'], 99), f['chapter'], f['start'], f['start_offset'] or 0, f['kind'] != 'note'))
    return found
