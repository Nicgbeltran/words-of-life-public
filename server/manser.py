"""Manser's Dictionary of Bible Themes (1999) as topics beside Nave's, Torrey's and Thompson's: each
theme a topic of its own (`manser`), its outline's headings over the passages under them, as Nave's
are, and its short definition kept with it (`topics.about`).

The Dictionary numbers its themes in a tree (1000 God › 1010 God, nature and qualities of › 1020
God, all-knowing). The tree isn't carried over: the library's subjects are its own map
(shared/subjects.json), and a second way to browse by area would be a second map, so the themes are
a flat list found by name or by passage, as every topical index is. Its headings (Mainheading,
Subheading) hold no passages and are left out; a primary theme's list of its secondary themes is
left out too, since each is a topic of its own. A passage's own short comment and the "See also"
links between themes are left out (topics hold passages under headings, nothing more).

Read from Clear Bible's digital edition (github.com/Clear-Bible/BibleThemes, JSON, the commit
checked), whose references are `BBCCCVVV` codes in the Protestant canon's order: "Copyright 1999 by
Martin Manser. Biblica has been granted a license to make this content available … under a CC BY-SA
4.0 International license". Adapted, as the licence lets with attribution: nothing is generated.
"""
import json
import re
import zipfile
from pathlib import Path

SOURCE = 'manser'
COMMIT = '1d0669536e0aa5e038a54e719820ba33c72412ea'  # 2026-05-26, checked 2026-11-21
PATH = f'ClearBible/BibleThemes-{COMMIT[:12]}.zip'
DOWNLOADS = {PATH: f'https://codeload.github.com/Clear-Bible/BibleThemes/zip/{COMMIT}'}
NAME = "Manser's Dictionary of Bible Themes"
SHORT = 'Manser'
LICENCE = ('Dictionary of Bible Themes, copyright 1999 by Martin H. Manser (general editor Alister E. McGrath; consultant '
           'editors J. I. Packer and Donald J. Wiseman). Biblica has been granted a license to make this content available '
           'under a CC BY-SA 4.0 International license. Digital conversion by Sean Boisen (Clear Bible, '
           'github.com/Clear-Bible/BibleThemes); adapted here (themes as topics, the theme tree, passage comments and '
           'cross-links left out)')
# After Nave's, Torrey's, Thompson's and OpenBible's (orders 0–3).
ORDER = 4


def tidy(text):
    """The edition's TeX quotes (``new'') as typographic ones, and its spacing tidied."""
    text = re.sub(r"``(.*?)''", r'“\1”', text or '', flags=re.S)
    return ' '.join(text.replace('``', '“').replace("''", '”').split())


def code_range(code):
    """`40011027` or `23040013-23040014` as ((book number, chapter, verse), (book number, chapter, verse))."""
    parts = code.split('-')
    if not all(re.fullmatch(r'\d{8}', p) for p in parts):
        return None
    first, last = [(int(p[:2]), int(p[2:5]), int(p[5:])) for p in (parts[0], parts[-1])]
    return first, last


def references(group):
    """The codes of a ReferenceGroup (or one Reference) in order: each reference, then its parallels."""
    if not group:
        return []
    if group.get('type') == 'Reference':
        return list(group.get('bcvreferences') or []) + list(group.get('parallels') or [])
    out = []
    for key in ('primaryrefs', 'secondaryrefs', 'seealsos'):
        for ref in group.get(key) or []:
            out += references(ref)
    return out


def outline(theme):
    """(heading, level, code) for every passage of a theme, in its order."""
    out = []
    if theme['type'] == 'PrimaryTheme':
        top, subheadings = [theme.get('refgroup')], theme.get('cschildren') or []
    else:
        top, subheadings = [theme.get('primaryref')], theme.get('children') or []
    for group in top:
        out += [('', 0, c) for c in references(group)]

    def walk(node, level):
        title = tidy(node.get('title'))
        for group in node.get('refgroups') or []:
            out.extend((title, level, c) for c in references(group))
        for child in node.get('children') or []:
            if child.get('type', '').startswith('CommentSubheading'):
                walk(child, level + 1)

    for node in subheadings:
        if node.get('type', '').startswith('CommentSubheading'):
            walk(node, 1 if node.get('type') == 'CommentSubheadingTitle' else 0)
    return out


def name_of(title):
    title = tidy(title)
    return title[:1].upper() + title[1:]


def read(folder, counts):
    """[(number, name, definition, [(order, heading, level, book, start, finish)])] for every theme
    with passages, in the Dictionary's order; [] when it isn't downloaded. `counts` is
    [(book, chapters)] for the 66 books."""
    path = Path(folder) / PATH
    if not path.exists():
        return []
    books = [b for b, _ in counts]
    chapters = dict(counts)
    themes = []
    with zipfile.ZipFile(path) as archive:
        names = [n for n in archive.namelist() if re.search(r'/data/json/\d+\.json$', n)]
        for n in sorted(names, key=lambda n: int(re.search(r'(\d+)\.json$', n)[1])):
            theme = json.loads(archive.read(n))
            if theme.get('type') not in ('PrimaryTheme', 'SecondaryTheme'):
                continue
            rows, seen = [], set()
            for heading, level, code in outline(theme):
                found = code_range(code)
                if not found:
                    continue
                (b1, c1, v1), (b2, c2, v2) = found
                if b1 != b2 or not 1 <= b1 <= len(books):
                    continue
                book = books[b1 - 1]
                if not 1 <= c1 <= chapters.get(book, 150):
                    continue
                c2 = min(max(c2, c1), chapters.get(book, 150))
                start, finish = c1 * 1000 + max(v1, 1), c2 * 1000 + (v2 or 999)
                if (heading, book, start) in seen:
                    continue
                seen.add((heading, book, start))
                rows.append((len(rows), heading, level, book, start, max(start, finish)))
            if rows:
                themes.append((theme['number'], name_of(theme['title']), tidy(theme.get('comment')), rows))
    return themes


def load(db, folder, log, counts):
    themes = read(folder, counts)
    if not themes:
        return 0
    refs = 0
    for _number, name, about, rows in themes:
        cur = db.execute('INSERT INTO topics(source,name,refs,about) VALUES(?,?,?,?)', (SOURCE, name, len(rows), about or None))
        db.executemany('INSERT INTO topic_refs VALUES(?,?,?,?,?,?,?)', [(cur.lastrowid, *r) for r in rows])
        refs += len(rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'topics', NAME, SHORT, LICENCE, len(themes), ORDER))
    log(f"{NAME}: {len(themes):,} themes, {refs:,} references")
    return 1
