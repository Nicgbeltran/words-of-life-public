"""Notes and highlights on books, for `wol` and the MCP tools (docs/native-plan.md, decisions 47–48).

The Mac app's reader takes notes on books the way it does on Scripture, but its archive keeps them
in a section of their own, `book_study`, because the web app's restore checks every anchor against
NASB95 and would refuse the archive for one on a book. `server.native` writes that section beside
its copy of the study (book_study.json); here its notes and highlights are shaped as the study
payload's (server/organization.py `study_payload`), each with `place`, how its book and page read
("Institutes of the Christian R… · Chapter 5 ¶3", as the app shows it), so search, saved filters
and get_note treat them as they do the Bible's.

An anchor's `resource` names the book (`book:<id>`, `vault:<collection>`, `commentary:<source>`,
`sermons:spurgeon`, `other:<text>/<book>` for a book outside the 66 in one text, "other:DRA/TOB");
its `book` and `chapter` the page (a classic book's id and its section's place plus one, a vault
document's path, a Bible book and chapter, a sermon's id, a book outside the 66's id and chapter, or
"<id>.prologue" and 1 for Sirach's prologue); its `start` and `end` the paragraphs (a book outside
the 66's verses, at the KJV Apocrypha's numbering).

The pages of the sermons the author heard (decision 51, server/sermon_record.py) have no Scripture
words either: the archive keeps them in `sermon_study`, which server.native writes beside the copy
too (sermon_study.json). They come in here with the notes on books, each with its sermon as its
place ("Sermon · Good Shepherd · Pastor Ann · 2026-10-04"), resource `session:<sermon id>`. A page of a
journal day (server/journal.py: a sermon record whose id is `journal-<day>`) reads "Journal · 2 December
2026", never as a sermon.
"""
import json
import re
import sqlite3
from datetime import datetime, timezone
from pathlib import Path
from server import journal

FILE = 'book_study.json'
# The archive's sermon_study (server/sermon_record.py): sermons heard and their own pages.
SERMONS = 'sermon_study.json'
SESSION = 'session:'
PAGE_KEYS = ('notes', 'revisions', 'notebook_items', 'tag_items', 'review_items')
# The titles of the Bible's notes (the Mac app's Note.title, docs/native-plan.md "Finding things
# later"): the web store has no column for them, so server.native writes them beside the copy.
TITLES = 'note_titles.json'
# The archive's `handwriting` (the Mac app's HandwritingIndex.swift): what a device read in each
# drawing, and the author's corrections, so a note is found by the words in its handwriting too.
HANDWRITING = 'handwriting.json'


def read(path):
    try:
        data = json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return {}
    return data if isinstance(data, dict) else {}


def load(home):
    """The archive's book_study section, as server.native wrote it beside the study (empty when none),
    with the sermons' own pages (sermon_study's notes and what belongs to them) added."""
    data = read(Path(home) / FILE)
    sermons = read(Path(home) / SERMONS)
    if any(sermons.get(key) for key in PAGE_KEYS):
        data = dict(data)
        for key in PAGE_KEYS:
            data[key] = list(data.get(key) or []) + list(sermons.get(key) or [])
    return data


def sermon_label(sermon):
    """How a sermon reads in a list: "Sermon · Good Shepherd · Pastor Ann · 2026-10-04"; a journal day,
    "Journal · 2 December 2026"."""
    if journal.is_journal(sermon.get('id')):
        return journal.label(sermon['id'])
    title = sermon.get('title') or 'Untitled'
    return ' · '.join(x for x in ['Sermon', title, sermon.get('speaker') or '', sermon.get('held_on') or ''] if x)


def short(title, most):
    """A title cut to its first part, as the app's Reading.short: "Chapter 5. - The Knowledge…" is
    "Chapter 5", "1. The Happiness of God: Foundation…" is "1. The Happiness of God"."""
    t = title
    for mark in (' - ', ' — ', ': ', ' – '):
        at = t.find(mark)
        if at >= 4:
            t = t[:at]
    t = t.strip(' .,;')
    return t[:most - 1].rstrip() + '…' if len(t) > most else t


def split_author(collection):
    """"Desiring God (Piper)" → "Desiring God"."""
    m = re.match(r'^(.*) \(([^()]*)\)$', collection)
    return m[1] if m else collection


class Places:
    """Book and page names from the reference files beside the study (books, vault, library)."""

    def __init__(self, home):
        self.home = Path(home)
        self.dbs = {}
        self.names = {}
        self.sermons = None

    def query(self, name, sql, args):
        if name not in self.dbs:
            path = self.home / name
            try:
                self.dbs[name] = sqlite3.connect(f'file:{path}?mode=ro', uri=True) if path.exists() and path.stat().st_size else None
            except sqlite3.Error:
                self.dbs[name] = None
        db = self.dbs[name]
        if db is None:
            return None
        try:
            return db.execute(sql, args).fetchone()
        except sqlite3.Error:
            return None

    def book(self, resource):
        kind, _, ident = resource.partition(':')
        if resource.startswith(SESSION):
            if self.sermons is None:
                self.sermons = {r['id']: r for r in journal.resolve(read(self.home / SERMONS).get('sermons', []))}
            return sermon_label(self.sermons.get(ident) or {'id': ident})
        if kind == 'book':
            row = self.query('books.sqlite3', 'SELECT title FROM books WHERE id=?', (ident,))
            return row[0] if row else ident
        if kind == 'vault':
            return split_author(ident)
        if kind == 'commentary':
            row = self.query('library.sqlite3', 'SELECT short, name FROM sources WHERE id=?', (ident,))
            return (row[0] or row[1]) if row else ident
        if kind == 'sermons':
            return 'SermonIndex' if ident == 'sermonindex' else 'Spurgeon’s Sermons'
        if kind == 'other':
            # A book outside the 66 in one text (lane notes-outside-the-66): "Tobit · Douay".
            text, _, book = ident.partition('/')
            name = self.query('library.sqlite3', 'SELECT name FROM extra_books WHERE id=?', (book,))
            source = self.query('library.sqlite3', 'SELECT short, name FROM sources WHERE id=?', (text,))
            name = 'Psalm 151' if book == 'PS2' else (name[0].split(' (', 1)[0] if name else book)
            return f"{name} · {(source[0] or source[1]) if source else text}"
        if kind == 'facsimile':
            # A scanned book's page, kept as its reading place (lane BOOK): its short name.
            from .facsimiles import SCANS
            return SCANS.get(ident, {}).get('short', ident)
        return ident

    def page(self, resource, key, number):
        kind = resource.partition(':')[0]
        if kind == 'book':
            row = self.query('books.sqlite3', 'SELECT title FROM sections WHERE book=? AND ord=?', (key, number - 1))
            return row[0] if row else ''
        if kind == 'vault':
            row = self.query('vault.sqlite3', 'SELECT title FROM documents WHERE path=?', (key,))
            return row[0] if row else re.sub(r'^\d+\s*-\s*', '', Path(key).stem)  # the file's name, its numbering left off
        if kind == 'commentary':
            return f"{'Psalm' if key == 'Psalms' else key} {number}"
        if kind == 'sermons' and resource == 'sermons:sermonindex':
            row = self.query('sermonindex.sqlite3', 'SELECT title FROM sermons WHERE id=?', (number,))
            return row[0] if row else ''
        if kind == 'sermons':
            row = self.query('sermons.sqlite3', 'SELECT number, suffix, title FROM sermons WHERE id=?', (number,))
            return ' · '.join(x for x in [f'No. {row[0]}{row[1]}' if row and row[0] else '', row[2] if row else ''] if x)
        if kind == 'other':
            if key.endswith('.prologue'):
                return 'Prologue'
            row = self.query('library.sqlite3', 'SELECT name, chapters FROM extra_books WHERE id=?', (key,))
            name = 'Psalm 151' if key == 'PS2' else (row[0].split(' (', 1)[0] if row else key)
            return name if row and row[1] == 1 else f'{name} {number}'
        return ''

    def describe(self, item):
        if item['resource'].startswith('thought:'):
            return 'No passage yet'
        if item['resource'].startswith(SESSION):  # a sermon's own page (or a journal day's): that is its place
            return self.book(item['resource'])
        key = (item['resource'], item['book'], item['chapter'])
        if key not in self.names:
            self.names[key] = (self.book(item['resource']), self.page(item['resource'], item['book'], item['chapter']))
        book, page = self.names[key]
        verses = f"{item['start']}" if item['start'] == item['end'] else f"{item['start']}–{item['end']}"
        if item['resource'].startswith('other:') and not item['book'].endswith('.prologue') and page:
            # A book outside the 66 at its verses, as the app reads it: "Tobit 3:5 · Douay".
            text = book.split(' · ')[-1] if ' · ' in book else ''
            return (f'{page}:{verses}' if page[-1].isdigit() else f'{page} {verses}') + (f' · {text}' if text else '')
        paragraph = f' ¶{verses}'
        return short(book, 30) + (f' · {short(page, 34)}' if page else '') + paragraph

    def close(self):
        for db in self.dbs.values():
            if db is not None:
                db.close()


def items(db, home):
    """(notes, highlights) on books, shaped as study_payload's, with `place`; filing only in a
    notebook or tag that is live (as the payload's)."""
    data = load(home)
    if not data:
        return [], []
    live_notebooks = {r[0] for r in db.execute('SELECT id FROM notebooks WHERE deleted_at IS NULL')}
    tag_names = {r[0]: r[1] for r in db.execute('SELECT id, name FROM tags WHERE deleted_at IS NULL')}
    notebook_of = {(a.get('item_type'), a.get('item_id')): a.get('notebook_id') for a in data.get('notebook_items', [])
                   if a.get('notebook_id') in live_notebooks}
    tags_of = {}
    for a in data.get('tag_items', []):
        if a.get('tag_id') in tag_names:
            tags_of.setdefault((a.get('item_type'), a.get('item_id')), []).append(a['tag_id'])
    for ids in tags_of.values():
        ids.sort(key=lambda t: tag_names[t].casefold())
    revisions = {r['id']: r for r in data.get('revisions', [])}
    places = Places(home)
    try:
        notes = []
        for n in data.get('notes', []):
            current = revisions.get(n.get('revision'))
            if current is None:
                continue
            notes.append(dict(n, body=current['body'], modified_at=current['created_at'], revision_draft=current.get('draft_id'),
                              notebook_id=notebook_of.get(('note', n['id'])), tag_ids=tags_of.get(('note', n['id']), []),
                              place=places.describe(n)))
        highlights = [dict(h, notebook_id=notebook_of.get(('highlight', h['id'])), tag_ids=tags_of.get(('highlight', h['id']), []),
                           place=places.describe(h)) for h in data.get('highlights', [])]
    finally:
        places.close()
    notes.sort(key=lambda n: n['modified_at'], reverse=True)
    return notes, highlights


def titles(home):
    """Each Bible note's title by its ID (only those with one), as server.native wrote them."""
    found = read(Path(home) / TITLES)
    return {k: v for k, v in found.items() if isinstance(v, str) and v}


def handwriting(home):
    """Each drawing's words: (text, corrected), his newest correction if he made one (an empty one
    goes back to what was read), else what the Mac read."""
    data = read(Path(home) / HANDWRITING)
    found = {k: (v, False) for k, v in (data.get('read') or {}).items() if isinstance(v, str) and v.strip()}
    newest = {}
    for c in data.get('corrections') or []:
        if isinstance(c, dict) and not c.get('piece_id') and c.get('drawing_id') and (c['drawing_id'] not in newest or newest[c['drawing_id']]['created_at'] <= c['created_at']):
            newest[c['drawing_id']] = c
    for drawing, c in newest.items():
        if (c.get('text') or '').strip():
            found[drawing] = (c['text'], True)
    return found


def add_to(payload, db, home):
    """The study payload with the notes and highlights on books added (each marked with its place),
    every note's title ("" for none) and the words in its handwriting ("" for none)."""
    from server.drawings import references
    notes, highlights = items(db, home)
    named = titles(home)
    tails_path = Path(home) / 'native_anchors.json'
    tails = json.loads(tails_path.read_text()) if tails_path.exists() else {}
    written = handwriting(home)
    for n in payload['notes']:
        n['title'] = named.get(n['id'], '')
        n.update(tails.get(n['id'], {}))
    for n in notes:
        n['title'] = n.get('title') or ''
    for n in payload['notes'] + notes:
        n['handwriting'] = '\n'.join(written[d][0] for d in references(n.get('body') or '') if d in written)
    payload['notes'] = payload['notes'] + notes
    payload['highlights'] = payload['highlights'] + highlights
    return payload


def moment(value):
    """An archive's ISO time as an aware datetime (None when missing or unreadable)."""
    if not isinstance(value, str) or not value:
        return None
    try:
        found = datetime.fromisoformat(value.replace('Z', '+00:00'))
    except ValueError:
        return None
    return found if found.tzinfo else found.replace(tzinfo=timezone.utc)


def is_finished(place):
    """The Mac app's rule (StudyActions.isFinished): a work is Finished when the latest Finished is
    later than the latest time he took it up again. The archive's row carries the latest of each
    across the copies two devices made."""
    finished, reopened = moment(place.get('finished_at')), moment(place.get('reopened_at'))
    return finished is not None and (reopened is None or finished > reopened)


# One sermon's id (lane sermon-items, native/WordsOfLife/Model/SermonItems.swift).
SERMON_PREFIX = 'preached:'


def places(home):
    """Where the author is in each book he's reading, the latest first: the book's name, the page's
    title and the paragraph at the top, and whether he has marked it Finished (lane Lib)."""
    found = []
    reader = Places(home)
    try:
        for p in load(home).get('places', []):
            if p['book'].startswith(SERMON_PREFIX):
                # One sermon's own row (lane sermon-items) carries only Finished: never a place he is reading.
                if is_finished(p):
                    found.append(dict(book=p.get('title') or p['book'], resource=p['book'], page='', paragraph=1,
                                      updated_at=p.get('updated_at'), finished=True, finished_at=p.get('finished_at'),
                                      key=p.get('key', ''), number=p.get('number', 1)))
                continue
            found.append(dict(book=reader.book(p['book']), resource=p['book'], page=p.get('title', ''),
                              paragraph=p.get('paragraph', 1), updated_at=p.get('updated_at'),
                              finished=is_finished(p), finished_at=p.get('finished_at'),
                              key=p.get('key', ''), number=p.get('number', 1)))
    finally:
        reader.close()
    return found


def revisions_of(home, note_id):
    """A note on a book's revisions, newest first."""
    return sorted((r for r in load(home).get('revisions', []) if r.get('note_id') == note_id),
                  key=lambda r: r['created_at'], reverse=True)
