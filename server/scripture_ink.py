"""Ink the author drew on the chapters' words, for `wol ink` and the MCP tool `scripture_ink`
(docs/native-plan.md decision 59; the newcomer walkthrough's idea 23).

In the Mac and iPad app's Ink mode he circles words and draws arrows on the Bible's text itself
with Apple Pencil. Each mark is a record anchored like a highlight (verse, UTF-16 offsets, the
chapter's source hash and the quoted word), with its strokes in ems from that word, so it stays
with its word whatever the text's size. Scripture is never changed by it. The app keeps them in its
archive's `scripture_ink` section, which server.native writes beside its copy of the study
(scripture_ink.json). Claude reads them here and can erase or bring one back with change_study
(eraseInk, restoreInk); drawing is the author's. Ink on books' words (lane Pen on books) is in the
archive's book_study.ink (`book_inks`), kept apart: a commentary's John 3 is book John, chapter 3 too.

Since Written on the Page's step 1 (docs/written-on-the-page.md) each mark has a `kind`. From
0.77.0 to 0.81.0 an underline under words or a loop round them was kept as such, anchored to that
range of words (possibly across verses); since 0.81.1 (decision 106) every new mark is free ink,
and every mark is drawn as written. A mark made while a note was open names it (`note_uid`).
Older rows have neither: free ink in no note.
"""
import json
from pathlib import Path
from server import booknotes
from server.references import passage_contains

FILE = 'scripture_ink.json'


def section(home):
    """The archive's scripture_ink, as server.native wrote it beside the study (empty when none)."""
    return booknotes.read(Path(home) / FILE)


def inks(home, ref=None, removed=False, order=None):
    """Ink on the text (erased ink only with `removed`), on a passage if given, in Bible order."""
    order = order or {}
    found = []
    for r in section(home).get('inks', []):
        if bool(r.get('removed_at')) != removed or (ref and not passage_contains(ref, r)):
            continue
        try:
            strokes = json.loads(r.get('strokes') or '[]')
        except ValueError:
            strokes = []
        colors = sorted({s.get('color', '') for s in strokes if s.get('color')})
        end = r.get('end') or r['start']
        reference = f"{r['book']} {r['chapter']}:{r['start']}" + (f"–{end}" if end != r['start'] else '')
        found.append(dict(id=r['id'], reference=reference, word=r.get('quote', ''), kind=r.get('kind') or 'free',
                          note=r.get('note_uid'),
                          strokes=len(strokes), colors=colors, created_at=r.get('created_at'), removed_at=r.get('removed_at'),
                          key=(order.get(r['book'], 99), r['chapter'], r['start'], r.get('start_offset') or 0)))
    found.sort(key=lambda i: i.pop('key'))
    return found


def book_inks(home, book=None, removed=False):
    """Ink drawn on books' words (lane Pen on books: a classic book's, a vault book's, a commentary
    read through, Spurgeon's sermons), from the archive's book_study.ink beside the study; on one
    book when `book` names it (its resource, "book:institutes", or its id, "institutes"). Each with
    its ID, the book's and page's names and paragraph (`reference`), the word, its strokes and
    colours, in the book's and page's order. Never the Bible's: `inks` reads those."""
    places = booknotes.Places(home)
    found = []
    try:
        for r in booknotes.read(Path(home) / booknotes.FILE).get('ink', []):
            resource = r.get('resource') or ''
            if bool(r.get('removed_at')) != removed or ':' not in resource:
                continue
            if book and book not in (resource, resource.partition(':')[2]):
                continue
            try:
                strokes = json.loads(r.get('strokes') or '[]')
            except ValueError:
                strokes = []
            item = dict(resource=resource, book=r.get('book', ''), chapter=r.get('chapter', 0), start=r.get('start', 0),
                        end=r.get('end') or r.get('start', 0))
            found.append(dict(id=r['id'], book=resource, reference=places.describe(item), word=r.get('quote', ''),
                              strokes=len(strokes), colors=sorted({s.get('color', '') for s in strokes if s.get('color')}),
                              created_at=r.get('created_at'), removed_at=r.get('removed_at'),
                              key=(resource, str(item['book']), item['chapter'], item['start'], r.get('start_offset') or 0)))
    finally:
        places.close()
    found.sort(key=lambda i: i.pop('key'))
    return found
