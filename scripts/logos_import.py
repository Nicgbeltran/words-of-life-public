#!/usr/bin/env python3
"""Bring the author's own Logos study into the Mac app's study, through Claude's ops (docs/claude-ops.md).

Reads only his own Logos documents, from copies of Logos's local databases (never the live files,
never Logos's books or their encrypted resources):

- notebooks (notestool.db Notebooks)            -> `notebook` ops
- notes with words (Kind 0)                     -> `addNote` on the verses Logos indexed for them
- highlights (Kind 1)                           -> `highlight` (or `addNote` with a highlight when
                                                   Logos kept words with it), whole verses
- passage lists (Documents/PassageList)         -> `study` (a topic study of the passages, in order)

Logos anchors a note to a position inside its own book file; it also indexes the verses each note
covers (NoteAnchorFacetReferences), and that index is what this reads, so notes land on whole
verses. ESV and NASB95 share their verse numbering. Notes keep a last line saying they came from
Logos and when they were written there. Running it again adds nothing already there (`addNote`
finds the same words; topic studies and notebooks are found by name).

    python3 -I scripts/logos_import.py --out ops.json            # write the ops file and a summary
    scripts/wol ops ops.json --model … --request … --dry-run     # check them in the Mac app
"""
from __future__ import annotations

import argparse
import json
import re
import sqlite3
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
BOOKS = list(json.loads((ROOT / 'shared' / 'book-aliases.json').read_text()).keys())

# Logos's highlighter and symbol styles -> the app's colour and style (shared/highlight-styles.json).
COLOURS = {'yellow': 'gold', 'blue': 'blue', 'purple': 'purple', 'green': 'green', 'red': 'red',
           'orange': 'orange', 'pink': 'rose', 'gray': 'gray', 'grey': 'gray', 'brown': 'brown'}
SYMBOLS = {'sin': 'study-sin', 'location': 'study-location', 'jesuschrist': 'study-jesus-christ',
           'godslove': 'study-gods-love', 'holy': 'study-holy', 'israel': 'study-israel',
           'comingofthelord': 'study-coming-of-the-lord', 'holyspirit': 'study-holy-spirit',
           'god': 'study-god', 'grace': 'study-grace', 'love': 'study-love', 'pray': 'study-pray',
           'repent': 'study-repent', 'covenant': 'study-covenant', 'death': 'study-death',
           'devil': 'study-devil', 'gospel': 'study-gospel', 'kingdom': 'study-kingdom',
           'law': 'study-law', 'wrath': 'study-wrath', 'believe': 'study-believe', 'blood': 'study-blood'}


def logos_dir() -> Path:
    base = Path.home() / 'Library' / 'Application Support' / 'Logos4' / 'Documents'
    found = [p for p in base.glob('*.wrs') if (p / 'NotesToolManager' / 'notestool.db').exists()]
    if len(found) != 1:
        raise SystemExit(f'Expected one Logos user folder in {base}, found {len(found)}; pass --logos')
    return found[0]


def snapshot(src: Path, dest_dir: Path) -> Path:
    """A consistent read-only copy of a Logos database (its WAL included)."""
    dest = dest_dir / src.name
    with sqlite3.connect(f'file:{src}?mode=ro', uri=True) as live, sqlite3.connect(dest) as copy:
        live.backup(copy)
    return dest


def book_name(number: int) -> str | None:
    if 1 <= number <= 39:
        return BOOKS[number - 1]
    if 61 <= number <= 87:
        return BOOKS[39 + number - 61]
    return None  # the Apocrypha (40-60) has no place in NASB95


def passage(reference: str) -> list[str]:
    """`bible+esv.66.8.28-66.8.30` -> ["Romans 8:28-30"]; a range across chapters becomes one passage
    per chapter, since a note or highlight in the app lies within one chapter."""
    body = reference.split('.', 1)[1] if reference.startswith('bible') else ''
    parts = body.split('-')
    try:
        start = [int(x) for x in parts[0].split('.')]
        end = [int(x) for x in parts[1].split('.')] if len(parts) > 1 else list(start)
    except ValueError:
        return []
    if len(start) == 2:
        start.append(1)
    if len(end) == 2:
        end.append(999)  # a whole chapter: the app clips to the chapter's last verse
    if len(start) != 3 or len(end) != 3 or start[0] != end[0]:
        return []
    name = book_name(start[0])
    if not name:
        return []
    out = []
    for chapter in range(start[1], end[1] + 1):
        first = start[2] if chapter == start[1] else 1
        last = end[2] if chapter == end[1] else 999
        if first == 1 and last == 999:
            out.append(f'{name} {chapter}')
        elif last == 999:
            out.append(f'{name} {chapter}:{first}-999')
        else:
            out.append(f'{name} {chapter}:{first}' + (f'-{last}' if last != first else ''))
    return out


def readable(reference: str) -> str:
    return '; '.join(passage(reference)) or reference


def markdown(rich: str | None) -> str:
    """Logos's rich text (<Paragraph><Run Text=…/></Paragraph>) as the app's Markdown."""
    if not rich or not rich.strip():
        return ''
    try:
        root = ET.fromstring(f'<root>{rich}</root>')
    except ET.ParseError:
        return re.sub(r'<[^>]+>', '', rich).strip()

    def run(el) -> str:
        text = el.get('Text', '')
        if not text.strip():
            return text
        lead, core, trail = re.match(r'(\s*)(.*?)(\s*)$', text, re.S).groups()
        if el.get('FontBold') == 'True':
            core = f'**{core}**'
        if el.get('FontItalic') == 'True':
            core = f'*{core}*'
        return lead + core + trail

    def inline(el) -> str:
        out = []
        for child in el:
            if child.tag == 'Run':
                out.append(run(child))
            elif child.tag == 'UriLink':
                words = inline(child)
                uri = child.get('Uri', '')
                out.append(f'[{words}]({uri})' if uri.startswith(('http://', 'https://')) and words.strip() else words)
            elif child.tag == 'Reference':
                out.append(inline(child) or readable(child.get('Reference', '')))
            else:
                out.append(inline(child))
        return ''.join(out)

    lines: list[str] = []

    def block(el, bullet=False):
        for child in el:
            if child.tag == 'Paragraph':
                lines.append(('- ' if bullet else '') + inline(child).rstrip())
            elif child.tag == 'List':
                block(child, bullet=True)
            elif child.tag == 'ListItem':
                block(child, bullet=True)
            else:
                lines.append(inline(child).rstrip())

    block(root)
    text = '\n'.join(lines)
    return re.sub(r'\n{3,}', '\n\n', text).strip()


def look(style: str | None) -> tuple[str | None, str]:
    """A Logos style name -> (colour, style) in the app, or (None, '') for none."""
    if not style or style == 'none':
        return None, ''
    name = style.split(':', 1)[-1].split('/')[-1].lower().replace(' ', '').replace("'", '')
    if name in SYMBOLS:
        return 'gold', SYMBOLS[name]
    for word, colour in COLOURS.items():
        if word in name:
            if 'foreground' in name:
                return colour, 'text'
            if 'underline' in name:
                return colour, 'underline'
            return colour, 'fill'
    return 'gold', 'fill'


def when(stamp: str | None) -> str:
    try:
        return datetime.fromisoformat((stamp or '').replace('Z', '+00:00')).strftime('%-d %B %Y')
    except ValueError:
        return ''


def build(logos: Path, existing_studies: frozenset[str] = frozenset()) -> tuple[list[dict], dict]:
    """The ops for everything in Logos. Topic studies whose title (any case) is in `existing_studies`
    are left as they are, so passages added in the app since are kept."""
    summary = {'notebooks': 0, 'notes': 0, 'highlights': 0, 'studies': 0, 'passages_in_studies': 0,
               'skipped': {}}

    def skip(reason):
        summary['skipped'][reason] = summary['skipped'].get(reason, 0) + 1

    with tempfile.TemporaryDirectory() as tmp:
        notes_db = snapshot(logos / 'NotesToolManager' / 'notestool.db', Path(tmp))
        lists_src = logos / 'Documents' / 'PassageList' / 'PassageList.db'
        lists_db = snapshot(lists_src, Path(tmp)) if lists_src.exists() else None
        db = sqlite3.connect(notes_db)
        ops: list[dict] = []

        notebooks = {}
        for ext, title in db.execute('SELECT ExternalId, Title FROM Notebooks WHERE IsDeleted=0 AND IsTrashed=0'):
            if title:
                notebooks[ext] = title
                ops.append({'op': 'notebook', 'name': title})
                summary['notebooks'] += 1

        tags_by_note: dict[int, list[str]] = {}
        for note_id, tag in db.execute('SELECT nt.NoteId, t.Text FROM NoteTags nt JOIN Tags t ON t.TagId = nt.TagId'):
            tags_by_note.setdefault(note_id, []).append(tag)

        refs: dict[int, list[str]] = {}
        for note_id, ref in db.execute(
                "SELECT f.NoteId, f.Reference FROM NoteAnchorFacetReferences f JOIN DataTypes d ON d.DataTypeId = f.DataTypeId "
                "WHERE d.Name LIKE 'bible%' ORDER BY f.NoteId, f.AnchorIndex"):
            refs.setdefault(note_id, []).append(ref)

        rows = db.execute(
            'SELECT n.NoteId, n.Kind, n.ContentRichText, n.CreatedDate, n.NotebookExternalId, s.Name '
            'FROM Notes n LEFT JOIN NoteStyles s ON s.NoteStyleId = n.NoteStyleId '
            'WHERE n.IsDeleted = 0 AND n.IsTrashed = 0 ORDER BY n.CreatedDate')
        for note_id, kind, rich, created, notebook_ext, style in rows:
            places = [p for ref in refs.get(note_id, []) for p in passage(ref)]
            words = markdown(rich)
            if not places:
                skip('not on Bible verses (a daily reading, a word or the Apocrypha)')
                continue
            colour, mark = look(style)
            notebook = notebooks.get(notebook_ext or '')
            dated = when(created)
            if kind == 0 and not words:
                skip('empty note')
                continue
            if words:
                body = words + f'\n\n*From Logos{", written " + dated if dated else ""}.*'
                op = {'op': 'addNote', 'passage': places[0], 'body': body}
                if colour and kind == 1:
                    op['highlight'] = colour
                    op['style'] = mark
                if notebook:
                    op['notebook'] = notebook
                if tags_by_note.get(note_id):
                    op['tags'] = tags_by_note[note_id]
                ops.append(op)
                summary['notes'] += 1
                for extra in places[1:]:
                    if colour and kind == 1:
                        ops.append({'op': 'highlight', 'passage': extra, 'color': colour, 'style': mark,
                                    **({'notebook': notebook} if notebook else {})})
                if len(places) > 1:
                    skip('note on several chapters: on its first, the rest highlighted or in its text')
            else:
                for place in places:
                    op = {'op': 'highlight', 'passage': place, 'color': colour or 'gold', 'style': mark or 'fill'}
                    if notebook:
                        op['notebook'] = notebook
                    ops.append(op)
                summary['highlights'] += 1

        if lists_db:
            lists = sqlite3.connect(lists_db)
            for title, blob in lists.execute('SELECT Title, CompressedItems FROM PassageLists WHERE IsDeleted = 0 ORDER BY Id'):
                items = parse_list(blob)
                places = [p for item in items for p in passage(item.get('ref', ''))]
                if not title or not places:
                    skip('empty passage list')
                    continue
                if title.casefold() in existing_studies:
                    skip('passage list already a topic study')
                    continue
                ops.append({'op': 'study', 'title': title, 'items': places,
                            'introduction': 'From a passage list in Logos.'})
                summary['studies'] += 1
                summary['passages_in_studies'] += len(places)
    return one_highlight_per_passage(ops), summary


def one_highlight_per_passage(ops: list[dict]) -> list[dict]:
    """Logos can mark different words of one verse in different colours; as whole verses they'd
    replace each other on every run. Keep the latest one (ops are in the order they were made)."""
    last = {op['passage']: i for i, op in enumerate(ops) if op['op'] == 'highlight'}
    return [op for i, op in enumerate(ops) if op['op'] != 'highlight' or last[op['passage']] == i]


def studies_in_app() -> frozenset[str]:
    out = subprocess.run([str(ROOT / 'scripts' / 'wol'), 'studies', '--json'], capture_output=True, text=True, check=True)
    return frozenset(s['title'].casefold() for s in json.loads(out.stdout).get('studies', []) if not s.get('deleted_at'))


def parse_list(blob: bytes) -> list[dict]:
    """A passage list's items: Logos stores `02`, the length (4 bytes, little-endian), then JSON."""
    if not blob or blob[0] != 2 or int.from_bytes(blob[1:5], 'little') != len(blob) - 5:
        raise ValueError('unrecognised passage-list format')
    return json.loads(blob[5:].decode('utf-8'))


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--logos', type=Path, help="Logos's user folder (…/Logos4/Documents/<id>.wrs)")
    parser.add_argument('--out', type=Path, required=True, help='where to write the ops (JSON list)')
    parser.add_argument('--replace-studies', action='store_true',
                        help="set topic studies' passages from Logos even when the study is already in the app")
    args = parser.parse_args(argv)
    existing = frozenset() if args.replace_studies else studies_in_app()
    ops, summary = build(args.logos or logos_dir(), existing)
    args.out.write_text(json.dumps(ops, ensure_ascii=False, indent=1))
    print(json.dumps(summary, indent=1))
    print(f'{len(ops)} ops written to {args.out}')
    return 0


if __name__ == '__main__':
    sys.exit(main())
