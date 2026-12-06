"""The Treasury of Scripture Knowledge, Enhanced (TSKe, Timothy S. Morton, BibleAnalyzer.com) beside
OpenBible's cross-references, in `crossrefs.sqlite3`.

The TSK gives each verse its cross-references under the words of the verse they explain ("we know:",
"the called:"), with the chapter's outline, a note here and there (dates, a Hebrew word, a table), and
since Morton's edition every reference made reciprocal: the verses whose own entries point here,
each with the words it points from ("Gen 42:36 — all these things are against me"). 670,558
references in all, against the 381,775 of the TSK OpenBible ranks.

It's read from the MySword module (`tske.cmt.mybible`, a SQLite file whose entries are light HTML),
which Morton's licence lets anyone share freely, in an open format, with his notice:

    python3 -m server.tske ~/Downloads/"Words of Life data/TSKe/tske.cmt.mybible"

Each verse's entry is kept as the book prints it, zlib-compressed JSON in `tsk_verses`:

    [{"k": "phrase"|"reciprocal"|"note"|"overview"|"intro", "h": heading, "lines": [[span, ...], ...]}]
    span: {"t": words, "y": "i"|"b"}                                    words, italic or bold
          {"r": [book, chapter, verse, end_chapter, end_verse], "l": label}  a reference (KJV numbering, as NASB95's)
          {"s": "H2053"}                                                   a Strong's number

and every reference again, one row each, in `tsk_refs` (from the verse, to the passage, whether it's a
reciprocal), so the app counts and lists them with OpenBible's. Verse 0 is the chapter's outline;
chapter 0 the book's introduction. Reference data like OpenBible's: never exported, loaded again at
any time, and kept when OpenBible's cross-references are loaded again (`server.crossrefs`).
"""
import argparse
import json
import re
import sqlite3
import sys
import zlib
from html.parser import HTMLParser
from pathlib import Path

from server import crossrefs

BOOKS = list(crossrefs.OSIS.values())
NAME = 'The Treasury of Scripture Knowledge, Enhanced'
NOTICE = ('The Treasury of Scripture Knowledge, Enhanced, v1.5. Copyright 2010–2014, Timothy S. Morton '
          '(www.BibleAnalyzer.com). All Rights Reserved. The original Treasury of Scripture Knowledge is in the public '
          'domain. This greatly enhanced and expanded edition is protected by a derivative copyright to ensure its free '
          'and open distribution: it may be used in any way so long as it is freely provided, with any additions or '
          'improvements, in an open and easily accessible format, with this notice. From the MySword module (theWord '
          'edition by Jon Graef)')
ATTRIBUTION = 'The Treasury of Scripture Knowledge, Enhanced © Timothy S. Morton (BibleAnalyzer.com), free and open'
SCHEMA = '''
CREATE TABLE IF NOT EXISTS tsk_verses(book TEXT, chapter INTEGER, verse INTEGER, body BLOB, PRIMARY KEY(book, chapter, verse));
CREATE TABLE IF NOT EXISTS tsk_refs(from_book TEXT, from_chapter INTEGER, from_verse INTEGER, to_book TEXT, to_chapter INTEGER,
    to_start INTEGER, to_end_chapter INTEGER, to_end INTEGER, reciprocal INTEGER);
CREATE TABLE IF NOT EXISTS tsk_source(name TEXT, version TEXT, refs INTEGER, verses INTEGER, notice TEXT);
'''
INDEXES = 'CREATE INDEX IF NOT EXISTS tsk_refs_from ON tsk_refs(from_book, from_chapter, from_verse);'
TABLES = ('tsk_verses', 'tsk_refs', 'tsk_source')
HREF = re.compile(r'#b(\d+)\.(\d+)\.(\d+)(?:-(\d+)\.(\d+)\.(\d+))?$')


def target(href):
    """`#b45.4.7-45.4.8` -> [book, chapter, verse, end_chapter, end_verse]; None for anything else or a
    range into another book. A psalm's title (verse 0) is its first verse, as NASB95 numbers it."""
    m = HREF.match(href or '')
    if not m:
        return None
    b, c, v = int(m[1]), int(m[2]), max(1, int(m[3]))
    if not 1 <= b <= 66 or c < 1:
        return None
    if m[4]:
        if int(m[4]) != b:
            return None
        ec, ev = int(m[5]), max(1, int(m[6]))
    else:
        ec, ev = c, v
    if (ec, ev) < (c, v):
        return None
    return [BOOKS[b - 1], c, v, ec, ev]


class Entry(HTMLParser):
    """One verse's entry as groups of lines of spans (the module's light HTML: strong headings,
    `<br/>` lines, `<em>`, links to verses and Strong's numbers, now and then a table)."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.groups = []
        self.group = {'k': 'note', 'h': '', 'lines': [[]]}
        self.style = []
        self.link = None  # ('r', target) or ('s', number) while inside an <a>
        self.link_text = ''
        self.heading = None  # the text of a <strong> being read
        self.table = 0  # inside a table (a note's census of the tribes): bold is only bold

    # Lines and spans.

    def line(self):
        return self.group['lines'][-1]

    def new_line(self):
        if self.line():
            self.group['lines'].append([])

    def words(self, text):
        if not text:
            return
        text = re.sub(r'\s+', ' ', text)
        style = 'b' if 'b' in self.style and 'i' not in self.style else ('i' if 'i' in self.style else '')
        line = self.line()
        if not line and not text.strip():
            return
        if not line:
            text = text.lstrip()
        if line and 't' in line[-1] and line[-1].get('y', '') == style:
            line[-1]['t'] += text
        else:
            line.append({'t': text, **({'y': style} if style else {})})

    def close_group(self):
        lines = [l for l in self.group['lines'] if l]
        for l in lines:  # trailing white space on each line
            while l and 't' in l[-1]:
                l[-1]['t'] = l[-1]['t'].rstrip(' ·')  # a table row's empty last cells
                if l[-1]['t']:
                    break
                l.pop()
        lines = [l for l in lines if l]
        if lines or self.group['h']:
            self.groups.append({**self.group, 'lines': lines})

    def start_group(self, kind, heading):
        self.close_group()
        self.group = {'k': kind, 'h': heading, 'lines': [[]]}

    # The parser's events.

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        if tag == 'table':
            self.table += 1
            self.new_line()
        elif self.table and tag in ('p', 'br'):
            pass  # a table's rows are its lines; the module's stray paragraphs inside cells aren't
        elif tag == 'br' or tag in ('p', 'tr'):
            self.new_line()
        elif tag == 'td':
            if self.line():
                self.words('  ·  ')
        elif tag == 'strong':
            if self.table:
                self.style.append('b')
            else:
                self.heading = ''
        elif tag == 'em':
            self.style.append('i')
        elif tag == 'a':
            href = a.get('href', '')
            if a.get('class') == 'strong' and href.startswith('#s'):
                self.link = ('s', href[2:])
            else:
                self.link = ('r', target(href))
            self.link_text = ''

    def handle_endtag(self, tag):
        if tag == 'strong' and self.heading is None:
            if 'b' in self.style:
                self.style.remove('b')
        elif tag == 'strong':
            text, self.heading = self.heading, None
            plain = text.strip()
            # "we know: " heads a group of references; "Reciprocal: " the verses pointing here;
            # "Overview" the chapter's outline; any other bold line heads a note ("Title").
            if plain.endswith(':') and len(plain) > 1:
                name = plain[:-1].strip()
                self.start_group('reciprocal' if name == 'Reciprocal' else 'phrase', '' if name == 'Reciprocal' else name)
            elif plain == 'Overview':
                self.start_group('overview', '')
            elif plain and not self.line() and len(plain) <= 40:
                self.start_group('note', plain)
            elif plain:
                self.style.append('b')
                self.words(text)
                self.style.pop()
        elif tag == 'em' and 'i' in self.style:
            self.style.remove('i')
        elif tag == 'a' and self.link:
            kind, value = self.link
            self.link = None
            label = self.link_text.strip()
            if kind == 's' and value:
                self.line().append({'s': value})
            elif kind == 'r' and value:
                line = self.line()
                # "2Sa 15:1-2Sa 18:33": two links joined by a dash, one passage.
                if (len(line) >= 2 and line[-1].get('t') == '-' and 'r' in line[-2]
                        and line[-2]['r'][0] == value[0] and (value[1], value[2]) > (line[-2]['r'][1], line[-2]['r'][2])):
                    line.pop()
                    line[-1]['r'][3:5] = [value[3], value[4]]
                    line[-1]['l'] += '-' + label
                elif label:
                    line.append({'r': value, 'l': label})
            elif label:
                self.words(label)
        elif tag == 'table':
            self.table = max(0, self.table - 1)
            self.new_line()
        elif tag == 'p' and not self.table:
            self.new_line()

    def handle_data(self, data):
        if self.heading is not None:
            self.heading += data
        elif self.link:
            self.link_text += data
        else:
            self.words(data)

    def result(self):
        self.close_group()
        return self.groups


def parse(html):
    p = Entry()
    p.feed(html or '')
    p.close()
    return p.result()


def references(groups):
    """Each reference an entry makes: (target, reciprocal)."""
    for g in groups:
        if g['k'] in ('overview', 'intro'):
            continue
        for line in g['lines']:
            for span in line:
                if 'r' in span:
                    yield span['r'], g['k'] == 'reciprocal'


def read_module(path):
    """(rows for tsk_verses, rows for tsk_refs, version) from the MySword module."""
    module = sqlite3.connect(f'file:{Path(path)}?mode=ro', uri=True)
    try:
        version = (module.execute('SELECT version FROM details').fetchone() or ['?'])[0]
        verses, refs = [], []
        for b, c, v, html in module.execute('SELECT book,chapter,fromverse,data FROM commentary ORDER BY book,chapter,fromverse,id'):
            if not 1 <= (b or 0) <= 66:
                continue
            groups = parse(html)
            if not groups:
                continue
            if c == 0:
                for g in groups:
                    g['k'] = 'intro'
            book = BOOKS[b - 1]
            verses.append((book, c, v, zlib.compress(json.dumps(groups, ensure_ascii=False, separators=(',', ':')).encode())))
            if c >= 1 and v >= 1:
                seen = set()
                for r, reciprocal in references(groups):
                    key = (*r, reciprocal)
                    if key in seen or (r[0] == book and r[1] == c and r[2] == v and r[3] == c and r[4] == v):
                        continue
                    seen.add(key)
                    refs.append((book, c, v, r[0], r[1], r[2], r[3], r[4], int(reciprocal)))
    finally:
        module.close()
    return verses, refs, version


def copy_into(db, old):
    """Carries TSKe's tables from `old` (an open crossrefs database) into `db`, when it has them."""
    have = {r[0] for r in old.execute("SELECT name FROM sqlite_master WHERE type='table'")}
    if 'tsk_verses' not in have:
        return False
    db.executescript(SCHEMA)
    for table in TABLES:
        cols = len(old.execute(f'SELECT * FROM {table} LIMIT 0').description)
        db.executemany(f'INSERT INTO {table} VALUES({",".join("?" * cols)})', old.execute(f'SELECT * FROM {table}'))
    db.executescript(INDEXES)
    return True


def load(home, path):
    """Puts TSKe into the data home's crossrefs.sqlite3 (in place of any earlier copy). Returns (verses, refs)."""
    target_db = crossrefs.database(home)
    if not target_db.exists():
        raise ValueError('Load OpenBible’s cross-references first (python3 -m server.crossrefs FILE)')
    verses, refs, version = read_module(path)
    if len(verses) < 1000 or len(refs) < 10000:
        raise ValueError('Too few entries; is this the TSKe module (tske.cmt.mybible)?')
    from server.ref_lock import reference_db_lock
    with reference_db_lock(target_db, blocking=True):
        db = sqlite3.connect(target_db)
        try:
            for table in TABLES:
                db.execute(f'DROP TABLE IF EXISTS {table}')
            db.executescript(SCHEMA)
            db.executemany('INSERT INTO tsk_verses VALUES(?,?,?,?)', verses)
            db.executemany('INSERT INTO tsk_refs VALUES(?,?,?,?,?,?,?,?,?)', refs)
            db.execute('INSERT INTO tsk_source VALUES(?,?,?,?,?)', (NAME, str(version), len(refs), len(verses), NOTICE))
            db.executescript(INDEXES)
            db.commit()
            db.execute('VACUUM')
        finally:
            db.close()
    return len(verses), len(refs)


def installed(home):
    path = crossrefs.database(home)
    if not path.exists():
        return False
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        return db.execute("SELECT 1 FROM sqlite_master WHERE name='tsk_verses'").fetchone() is not None
    finally:
        db.close()


def entry(home, book, chapter, verse):
    """A verse's TSKe entry as its groups (verse 0 the chapter's outline), or None."""
    if not installed(home):
        return None
    db = sqlite3.connect(f'file:{crossrefs.database(home)}?mode=ro', uri=True)
    try:
        row = db.execute('SELECT body FROM tsk_verses WHERE book=? AND chapter=? AND verse=?', (book, chapter, verse)).fetchone()
    finally:
        db.close()
    return json.loads(zlib.decompress(row[0])) if row else None


def plain(groups):
    """An entry as the TSK prints it, in plain lines ("we know: Rom 8:35-39; 5:3-4 …")."""
    out = []
    for g in groups:
        head = 'Reciprocal' if g['k'] == 'reciprocal' else g['h']
        text = ' / '.join(''.join(s.get('t') or s.get('l') or s.get('s') or '' for s in line) for line in g['lines'])
        out.append(f'{head}: {text}' if head else text)
    return '\n'.join(out)


def main(argv=None):
    parser = argparse.ArgumentParser(description='Load the Treasury of Scripture Knowledge, Enhanced into Words of Life.')
    parser.add_argument('module', type=Path, help='tske.cmt.mybible (the MySword module)')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    import os
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    verses, refs = load(home, args.module)
    print(f'Loaded the TSKe: {verses:,} entries, {refs:,} cross-references. {ATTRIBUTION}.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
