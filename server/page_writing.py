"""Writing on the Bible's page, for `wol writing` and the MCP tool `page_writing`
(docs/written-on-the-page.md, lane 4).

In the iPad app the Pencil writes on the chapter itself: in the margin lane at the text's right,
level with a verse (a section, with a heading that folds), and in room opened under a verse (every
highlight opens some; it closes again while nothing is written in it). On the Mac a section takes
typed lines instead (`text`), which the iPad shows. Each piece is a record beside
or under verses, never inside Scripture, with its strokes in the shared drawing format
(server/drawings.py) at text of 18 points. The app keeps them in its archive's `page_writing`
section, which server.native writes beside its copy of the study (page_writing.json); writing on books'
pages (lane Pen on books) is in book_study.writing (`book_writing`), kept apart. Claude reads
them here, as IDs and counts, or as a picture (SVG) for one piece; folds, renames and opens room with
change_study (pageWriting). The writing itself is the author's.
"""
import json
from pathlib import Path
from server import booknotes
from server.references import passage_contains

FILE = 'page_writing.json'


def section(home):
    """The archive's page_writing, as server.native wrote it beside the study (empty when none)."""
    return booknotes.read(Path(home) / FILE)


def _drawing(row):
    text = row.get('drawing')
    if not text:
        return None
    try:
        return json.loads(text)
    except ValueError:
        return None


def squashed(row):
    """How many of a margin section's strokes have every point at x 0, the lane's left edge.

    From 0.77.0 until 0.80.1 (2026-10-16) writing in the margin lane's empty space was moved left by
    the lane's x twice and clamped at the edge, so each stroke was kept as a short vertical tick where
    the words had been. Their x was never saved, so they can't be put back; this only finds them,
    reading the archive and changing nothing. Room under a verse wasn't affected."""
    if row.get('place', 'margin') != 'margin':
        return 0
    drawing = _drawing(row) or {}
    return sum(1 for s in drawing.get('strokes', []) if s.get('points') and all(p[0] == 0 for p in s['points']))


def writing(home, ref=None, removed=False, order=None, squashed_only=False):
    """Margin sections and room under verses (removed ones only with `removed`), on a passage if
    given, in Bible order. `squashed_only`: only margin sections with strokes squashed to the lane's
    left edge (`squashed`). `earlier_versions`: how many earlier versions of its writing the app keeps
    (Bring Back Earlier Writing takes strokes back from them; archives since 2026-10-17)."""
    order = order or {}
    found = []
    kept = section(home)
    earlier = {}
    for e in kept.get('earlier', []):
        earlier[e.get('writing_id')] = earlier.get(e.get('writing_id'), 0) + 1
    for r in kept.get('writing', []):
        if bool(r.get('removed_at')) != removed or (ref and not passage_contains(ref, r)):
            continue
        ticks = squashed(r)
        if squashed_only and not ticks:
            continue
        drawing = _drawing(r)
        strokes = len(drawing.get('strokes', [])) if drawing else 0
        verses = f"{r['start']}" if r['start'] == r['end'] else f"{r['start']}–{r['end']}"
        found.append(dict(id=r['id'], place=r.get('place', 'margin'), side=r.get('side') or 'right',
                          reference=f"{r['book']} {r['chapter']}:{verses}",
                          title=r.get('title', ''), text=r.get('text') or '', folded=bool(r.get('folded')),
                          height_ems=r.get('height', 0),
                          strokes=strokes, squashed=ticks, earlier_versions=earlier.get(r['id'], 0),
                          note_id=r.get('note_id'), kept_open=bool(r.get('keep')),
                          created_at=r.get('created_at'), updated_at=r.get('updated_at'), removed_at=r.get('removed_at'),
                          key=(order.get(r['book'], 99), r['chapter'], r['start'], r.get('place') != 'margin', r.get('order') or 0)))
    found.sort(key=lambda w: w.pop('key'))
    return found


def book_writing(home, book=None, removed=False):
    """Writing beside and under books' paragraphs (lane Pen on books: a classic book's, a vault
    book's, a commentary read through, Spurgeon's sermons), from the archive's book_study.writing
    beside the study; on one book when `book` names it (its resource, "book:institutes", or its id).
    Each as `writing` gives the Bible's, its `reference` the book's and page's names and paragraph, and
    `unanchored` when it keeps no words to find its paragraph again. Never the Bible's."""
    places = booknotes.Places(home)
    study = booknotes.read(Path(home) / booknotes.FILE)
    earlier = {}
    for e in study.get('earlier_writing', []):
        earlier[e.get('writing_id')] = earlier.get(e.get('writing_id'), 0) + 1
    found = []
    try:
        for r in study.get('writing', []):
            resource = r.get('resource') or ''
            if bool(r.get('removed_at')) != removed or ':' not in resource:
                continue
            if book and book not in (resource, resource.partition(':')[2]):
                continue
            drawing = _drawing(r)
            item = dict(resource=resource, book=r.get('book', ''), chapter=r.get('chapter', 0), start=r.get('start', 0),
                        end=r.get('end') or r.get('start', 0))
            found.append(dict(id=r['id'], book=resource, place=r.get('place', 'margin'), side=r.get('side') or 'right',
                              reference=places.describe(item),
                              title=r.get('title', ''), text=r.get('text') or '', folded=bool(r.get('folded')),
                              height_ems=r.get('height', 0), strokes=len(drawing.get('strokes', [])) if drawing else 0,
                              earlier_versions=earlier.get(r['id'], 0), kept_open=bool(r.get('keep')),
                              unanchored=not r.get('quote'), created_at=r.get('created_at'), updated_at=r.get('updated_at'),
                              removed_at=r.get('removed_at'),
                              key=(resource, str(item['book']), item['chapter'], item['start'], r.get('place') != 'margin', r.get('order') or 0)))
    finally:
        places.close()
    found.sort(key=lambda w: w.pop('key'))
    return found


def picture(home, ident, theme='light'):
    """One piece's writing as an SVG (its ID or the start of it; the Bible's or a book's), or None when it has none."""
    from server.drawings import render_svg
    pieces = section(home).get('writing', []) + booknotes.read(Path(home) / booknotes.FILE).get('writing', [])
    rows = [r for r in pieces if r['id'] == ident or r['id'].startswith(ident)]
    if len(rows) != 1:
        return None
    drawing = _drawing(rows[0])
    return render_svg(drawing, theme) if drawing else None
