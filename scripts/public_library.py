#!/usr/bin/env python3
"""Build the public edition's reference library: only freely licensed works (lane public-edition).

Reads the author's reference files read-only (the data home) and writes filtered copies for the
public (TestFlight) build into native/build/public-library/, which the public targets bundle.
It never copies the study, the vault, meaning vectors, NASB95's notes or the cover images, and
it drops every row that may not be given away (the MacArthur, IVP, RHB, NIV and ESV notes and
texts, the author's own books, "unmodified only" works, and what only he was given permission for).

What goes in (the author, 2026-12-15: "the library and ALL the open source books allowed"), since the
same files are public beside the source code and anyone may copy them:

- writing in the public domain in the United States (published by 1930), unless the site that typed
  it up asks that it not be republished. CCEL, SermonIndex and the Google scans ask only that it
  not be sold, so those go in with that said beside each work (`TERMS`);
- works under an open licence (CC0, CC BY, CC BY-SA, GFDL) or a Creative Commons non-commercial
  one, which lets anyone share the work for free.

A permission given to the author for his own app is not one anybody else can use: STEM Publishing's
texts, allowed for the app in December 2026, are never in these files.

    python3 scripts/public_library.py            # build, then print what went in and what didn't
    python3 scripts/public_library.py --report   # only classify the sources, write nothing
    python3 scripts/public_library.py --works docs/library.md   # list what a built library holds

The classification is in `classify()`, with each decision by name in OVERRIDES. Its report
(`public-library.report.json`, beside the folder) lists every source kept or left out and why; nothing in it is
text from a work. Run `--check` on the output to scan it for the restricted sources again.

Sending the library without a new build (lane library-packs, docs/testflight.md › "Sending content
without a build"): each build also writes `library.json` (the library's version and each file's
size and SHA-256), which the app reads from its bundle. From a built library,

    python3 scripts/public_library.py --packs <dir>         # one .xz pack a file, and manifest.json
    python3 scripts/public_library.py --packs-check <dir>   # a packs folder against its manifest

`--packs` never builds: it runs the licence check on the library as built, then compresses. The
manifests and what these print hold names, sizes and hashes only.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import lzma
import os
import re
import shutil
import sqlite3
import sys
import time
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ROOT))
sys.path.insert(0, str(ROOT / 'scripts'))

import public_book_edits  # noqa: E402

DATA_HOME = Path.home() / 'Library' / 'Application Support' / 'Words of Life'
DOWNLOADS = Path.home() / 'Downloads' / 'Words of Life data'
OUT = ROOT / 'native' / 'build' / 'public-library'

# The files a public build carries. Everything else in the data home stays out: the study and its
# backups, vault.sqlite3 (the author's Obsidian notes), meaning.sqlite3 (vectors of his vault),
# nasb95-notes.sqlite3 (Lockman's footnotes), coverimages.sqlite3 (publishers' covers),
# facsimiles.sqlite3 (points at PDFs in his Downloads). sermons.sqlite3 is Spurgeon's only.
FILES = ['library', 'books', 'crossrefs', 'wordstudy', 'people', 'atlas', 'linguistics', 'variants', 'sermons']

# What the people who typed or scanned a public-domain work ask, read on 2026-12-15.
CCEL_TERMS = ('Text from the Christian Classics Ethereal Library (ccel.org), which asks that its files not be sold.')
SERMONINDEX_TERMS = ('Text from SermonIndex.net, which asks that it be shared for free and never sold.')
GOOGLE_TERMS = ('Scanned by Google, which asks that its scans be used non-commercially.')
NC_TERMS = 'Creative Commons, non-commercial: free to share with credit, never sold'

# Decisions by source id, each with its reason. They win over the rules in classify().
OVERRIDES: dict[str, tuple[bool, str]] = {
    # Held out as an October licence audit did, or
    # for the reason given; each can come in once its rights are shown.
    'utley': (False, 'free to distribute with credit, but held out by the October audit pending review'),
    'utley-revelation-1996': (False, 'as utley'),
    'utley-topics': (False, 'as utley'),
    'garland': (False, 'only unmodified copies may be distributed; the app splits it by verse'),
    'garland-topics': (False, 'only unmodified copies may be distributed'),
    'tgc': (False, 'TGC allows only the whole work without changes'),
    'kingcomments': (False, 'kingcomments.com says "All rights reserved. No part … may be reproduced" (read 2026-12-15)'),
    'robertson': (True, 'volumes 1-3 only (Matthew to Acts, 1930): public domain in the US since 2026; the rest is later'),
    'darby': (True, "the New Testament only, from SermonIndex's module; the rest is STEM Publishing's edition"),
    'rossier': (False, "the English translations are Believers Bookshelf's, on STEM by its kind permission"),
    'speaker-quotations': (False, "keyed to NASB95's words"),
    'koechlin': (False, "STEM Publishing's English edition, free for personal study, not to be published"),
    'gaebelein': (False, 'a distinctive NKJV sample matched this edition (October audit); provenance unproven'),
    'kretzmann': (True, 'public domain, "the original volumes were not copyrighted"; the Kretzmann Project gives "full '
                        'permission … to replicate and distribute the text in any form" unaltered (read 2026-12-15)'),
    'vine': (False, 'published in Britain in 1940: its US copyright was most likely restored in 1996 and runs to 2035'),
    'hamilton-smith': (False, 'Smith wrote until 1943 and the module gives no dates: some is later than 1930'),
    'fathers': (True, 'only excerpts found word for word in the public-domain translations carried here'),
    'creeds': (True, 'only the documents in a public-domain translation (CREEDS_HELD)'),
    'open-hymnal': (True, 'only the hymns whose words and music are public domain'),
    'dore': (True, 'public domain; scans by Felix Just, S.J., who encourages anyone to copy and distribute them '
                   'for any non-commercial purpose, with credit'),
    'book:berkhof-systematic-theology': (False, '1941: CCEL marks it public domain, but a US renewal is not ruled out'),
    'book:berkhof-summary': (False, '1938: as Berkhof’s Systematic Theology'),
    'book:pink-the-antichrist': (True, 'public domain in the US (1923)'),
    'book:pink-the-redeemers-return': (True, 'public domain in the US (1918)'),
    'book:pink-divine-inspiration': (True, 'public domain in the US (1917)'),
    'book:origin-of-pauls-religion': (True, 'public domain in the US (1921)'),
    'fiveday': (True, 'reading plan: "make all the copies you want, as long as you don\'t alter or sell" (kept as printed)'),
    'natural-earth': (True, 'Natural Earth: public domain'),
    'OEB': (True, 'Open English Bible: public domain (CC0)'),
    'LXXG': (True, "Brenton's Septuagint (1851): public domain"),
    'LXXU': (True, "Brenton's Septuagint (1851): public domain"),
    'bsb-tables': (True, "the Berean Bible's own alignment tables: public domain"),
}

# Tables with no source column, and the source each belongs to: emptied when it is left out.
# people_groups (Joshua Project: non-commercial and revocable) is always emptied.
TABLE_SOURCE = {'fathers': 'fathers', 'father_comments': 'fathers', 'creeds': 'creeds', 'creed_items': 'creeds',
                'creed_proofs': 'creeds', 'creeds_fts': 'creeds', 'hymns': 'open-hymnal', 'hymn_refs': 'open-hymnal',
                'daily_light': 'daily-light', 'people_groups': None}

# Creeds.json's documents whose English is, or may be, a translation still in copyright, though
# Creeds.json calls its whole collection free (each compared by its opening words, 2026-12-15).
CREEDS_HELD = {
    'belgic_confession_of_faith': 'the Christian Reformed Church’s translation of 1985',
    'heidelberg_catechism': 'the Canadian Reformed Churches’ modern translation',
    'second_helvetic_confession': 'Cochrane’s translation (1966)',
    'first_confession_of_basel': 'Cochrane’s translation (1966)',
    'council_of_orange': 'a modern translation whose source is not given',
    'apostles_creed': 'the modern ecumenical wording (ELLC, 1988)',
    'ignatius_creed': 'a modern translation whose source is not given',
    'irenaeus_rule_of_faith': 'a modern translation whose source is not given',
}
ROBERTSON_BOOKS = ('Matthew', 'Mark', 'Luke', 'Acts')   # volumes 1-3, all 1930

# Words that keep a licence out whatever else it says (lower case): not free at all, or free only
# for the reader's own use, or only by permission.
NEVER_FREE = ('the author', 'not freely licensed', 'all rights reserved', 'not to be republished',
              'stem publishing', 'by permission', 'sold or modified', 'public domain in canada')
# And these, unless the writing is in the public domain and the site asks only that it not be sold.
HARD_NO = NEVER_FREE + ('non-commercial', 'noncommercial', 'personal use', 'personal study', 'personal, educational')


def clearable(out: Path, marker: str) -> None:
    """Refuses to clear a folder this script didn't make: one beside or inside the author's data
    home, his vault, his home or the repository, or one that holds anything but its own output."""
    out = never_private(out)
    if out.exists() and any(out.iterdir()) and not (out / marker).exists():
        raise SystemExit(f'refusing to clear {out}: it holds files this script did not write (no {marker})')


def never_private(out: Path) -> Path:
    """Refuses a folder that is, holds or sits inside the author's data home, his vault or his
    downloads, or that is his home or the repository. Returns it resolved."""
    out = out.expanduser().resolve()
    home = Path.home().resolve()
    private = [Path.home() / 'Library' / 'Application Support' / 'Words of Life', Path.home() / '40 Notes 3.0 (obsidian)',
               Path.home() / 'Downloads' / 'Words of Life data']
    for place in private:
        place = place.resolve()
        if out == place or place in out.parents or out in place.parents:
            raise SystemExit(f'refusing to write into {out}: it overlaps {place}')
    if out in (home, ROOT.resolve()) or out in home.parents:
        raise SystemExit(f'refusing to clear {out}')
    return out


def terms(licence: str) -> str:
    """What the site a public-domain text came from asks of people who share it, or nothing."""
    low = licence.lower()
    if 'ccel' in low:
        return CCEL_TERMS
    if 'sermonindex' in low:
        return SERMONINDEX_TERMS
    if 'google' in low:
        return GOOGLE_TERMS
    return ''


def with_terms(licence: str) -> str:
    """A work's licence line as the public library shows it: the site named, with what it asks."""
    asked = terms(licence) if licence.lower().startswith('public domain') else ''
    if not asked or asked in licence:
        return licence
    # The loaders wrote "for personal use" before the sites had answered; what they ask is said once.
    shown = re.sub(r',? free for personal(?:, educational and non-profit)? use', '', licence)
    return f'{shown.rstrip(". ")}. {asked}'


def classify(source_id: str, licence: str | None) -> tuple[bool, str]:
    """Whether a free app may carry this source, and why."""
    if source_id in OVERRIDES:
        return OVERRIDES[source_id]
    text = (licence or '').strip()
    low = text.lower()
    if not text:
        return False, 'no licence recorded'
    for word in NEVER_FREE:
        if word in low:
            return False, f'licence says "{word}"'
    if low.startswith('public domain') and terms(text):
        return True, 'public domain; ' + terms(text)
    if 'cc by-nc' in low:
        return True, NC_TERMS
    for word in HARD_NO:
        if word in low:
            return False, f'licence says "{word}"'
    if 'cc0' in low or 'cc by-sa' in low or 'cc by 4.0' in low or 'cc by 3.0' in low or 'cc by,' in low \
            or low.endswith('cc by') or 'cc by 2.' in low or low in ('gfdl', 'free art license'):
        return True, 'Creative Commons (attribution shown in Sources)'
    if low.startswith('public domain'):
        return True, 'public domain'
    return False, 'no open licence found'


def book_classify(book_id: str, licence: str) -> tuple[bool, str]:
    low = licence.lower()
    if low.startswith('© ') and 'third millennium' in low:
        return False, 'Third Millennium: free to use, never for profit; left out until they say an app may'
    return classify(f'book:{book_id}', licence)


def ro(path: Path) -> sqlite3.Connection:
    con = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    con.row_factory = sqlite3.Row
    return con


def copy_db(src: Path, dst: Path) -> sqlite3.Connection:
    if not src.exists() or src.stat().st_size == 0:
        raise SystemExit(f'missing reference file: {src}')
    dst.parent.mkdir(parents=True, exist_ok=True)
    for extra in (dst, dst.with_name(dst.name + '-wal'), dst.with_name(dst.name + '-shm')):
        if extra.exists():
            extra.unlink()
    with ro(src) as source:
        out = sqlite3.connect(dst)
        source.backup(out)
    out.row_factory = sqlite3.Row
    return out


def columns(db: sqlite3.Connection, table: str) -> list[str]:
    return [r[1] for r in db.execute(f"PRAGMA table_info('{table}')")]


def tables(db: sqlite3.Connection) -> list[str]:
    return [r[0] for r in db.execute("SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' "
                                     "AND name NOT LIKE '%_fts%' ORDER BY name")]


def partial_sources(db: sqlite3.Connection, keep: set[str], report: dict) -> None:
    """The collections that go in only in part: what isn't shown to be free is taken out row by row."""
    parts = report.setdefault('parts', {})
    if 'robertson' in keep:
        marks = ','.join('?' * len(ROBERTSON_BOOKS))
        for table in ('comments', 'intros'):
            db.execute(f"DELETE FROM {table} WHERE source='robertson' AND book NOT IN ({marks})", ROBERTSON_BOOKS)
        db.execute("UPDATE sources SET licence='Public domain in the USA: volumes 1–3 (Matthew, Mark, Luke and Acts), "
                   "published 1930; the later volumes are not here. CrossWire module' WHERE id='robertson'")
        parts['robertson'] = list(ROBERTSON_BOOKS)
    if 'darby' in keep:
        from server.wordstudy import BOOKS
        new = BOOKS[BOOKS.index('Matthew'):]
        db.execute(f"DELETE FROM comments WHERE source='darby' AND book NOT IN ({','.join('?' * len(new))})", new)
        db.execute("DELETE FROM intros WHERE source='darby'")
        db.execute("UPDATE sources SET licence='Public domain (Darby died in 1882; the Synopsis 1857–1867): the New "
                   "Testament. SermonIndex.net module' WHERE id='darby'")
        parts['darby'] = 'the New Testament'
    if 'numerical-bible' in keep:
        for table in ('comments', 'intros'):
            db.execute(f"DELETE FROM {table} WHERE source='numerical-bible' AND book='Ezekiel'")
        db.execute("UPDATE sources SET licence='Public domain (Grant died in 1902), without Ezekiel, which J. Bloore "
                   "finished in 1931. SermonIndex.net module' WHERE id='numerical-bible'")
        parts['numerical-bible'] = 'without Ezekiel (1931)'
    if 'creeds' in keep:
        for cid in CREEDS_HELD:
            for table, column in (('creed_proofs', 'creed'), ('creed_items', 'creed'), ('creeds', 'id')):
                db.execute(f'DELETE FROM {table} WHERE {column}=?', (cid,))
        db.execute('DROP TABLE creeds_fts')
        db.execute("CREATE VIRTUAL TABLE creeds_fts USING fts5(creed UNINDEXED, ord UNINDEXED, question, text, "
                   "tokenize='porter unicode61')")
        db.execute('INSERT INTO creeds_fts SELECT creed, ord, question, text FROM creed_items')
        parts['creeds'] = {'held': CREEDS_HELD, 'kept': db.execute('SELECT COUNT(*) FROM creeds').fetchone()[0]}
    if 'open-hymnal' in keep:
        gone = [r['id'] for r in db.execute("SELECT id, copyright FROM hymns WHERE collection='open-hymnal'")
                if not hymn_is_free(r['copyright'])]
        db.executemany('DELETE FROM hymn_refs WHERE hymn=?', [(g,) for g in gone])
        db.executemany('DELETE FROM hymns WHERE id=?', [(g,) for g in gone])
        parts['open-hymnal'] = {'held': len(gone)}
    # The other hymn books share the table: each stays only if its own source does.
    others = [r[0] for r in db.execute('SELECT DISTINCT collection FROM hymns') if r[0] not in keep]
    for collection in others:
        db.execute('DELETE FROM hymn_refs WHERE hymn IN (SELECT id FROM hymns WHERE collection=?)', (collection,))
        db.execute('DELETE FROM hymns WHERE collection=?', (collection,))


def hymn_is_free(copyright_line: str | None) -> bool:
    """Only a hymn whose own line says public domain and claims nothing for anybody."""
    low = (copyright_line or '').lower().strip()
    return 'public domain' in low and not any(w in low for w in ('copyright', 'reserved', 'cpdl', 'reproduced', '©'))


RUN = 8          # words in a run
RUNS = 24        # runs looked for in an excerpt, spread over it
FOUND = 0.75     # how many must be there


def word_runs(words: list[str], most: int | None = None) -> list[int]:
    starts = range(max(0, len(words) - RUN + 1))
    if most and len(starts) > most:
        step = len(starts) / most
        starts = [int(i * step) for i in range(most)]
    return [hash(' '.join(words[i:i + RUN])) for i in starts]


def proven_excerpts(excerpts, corpus) -> set[int]:
    """The ids of the excerpts (id, text) whose words are in `corpus` (texts known to be free).
    Their database calls most of its excerpts public domain and warns that some are not, without
    marking which, so an excerpt goes in only when its own words are found in a free translation."""
    wanted, runs_of = {}, {}
    for ident, text in excerpts:
        runs = set(word_runs(re.findall(r"[a-z0-9]+", text.lower()), RUNS))
        if runs:
            runs_of[ident] = runs
            for run in runs:
                wanted[run] = False
    for text in corpus:
        for run in word_runs(re.findall(r"[a-z0-9]+", text.lower())):
            if run in wanted:
                wanted[run] = True
    return {i for i, runs in runs_of.items() if sum(wanted[r] for r in runs) >= FOUND * len(runs)}


# The free translations of the fathers this library carries: books by id, and commentaries.
FATHERS_BOOKS = ('early-church-fathers', 'luthers-works', 'institutes', 'summa')
FATHERS_COMMENTARIES = ('catena-aurea', 'chrysostom', 'augustine', 'john-calvin', 'luther', 'lightfoot-paul',
                        'lightfoot-notes')


def filter_fathers(db: sqlite3.Connection, books: Path, report: dict) -> None:
    from server.books import plain

    def corpus():
        with ro(books) as source:
            for book in FATHERS_BOOKS:
                for row in source.execute('SELECT body FROM sections WHERE book=? AND body IS NOT NULL', (book,)):
                    yield plain(json.loads(zlib.decompress(row['body'])))
        for work in FATHERS_COMMENTARIES:
            for row in db.execute('SELECT text FROM comments WHERE source=?', (work,)):
                yield re.sub(r'<[^>]+>', ' ', row['text'] or '')

    total = db.execute('SELECT COUNT(*) FROM father_comments').fetchone()[0]
    kept = proven_excerpts(db.execute('SELECT id, text FROM father_comments').fetchall(), corpus())
    db.execute('CREATE TEMP TABLE proven(id INTEGER PRIMARY KEY)')
    db.executemany('INSERT INTO proven VALUES(?)', [(k,) for k in kept])
    db.execute('DELETE FROM father_comments WHERE id NOT IN (SELECT id FROM proven)')
    db.execute('DELETE FROM fathers WHERE name NOT IN (SELECT father FROM father_comments)')
    db.execute("UPDATE sources SET licence=?, rows=? WHERE id='fathers'",
               ('Church fathers by verse, public domain: excerpts placed by the Historical Christian Faith Commentaries '
                'Database, only those found word for word in the public-domain translations in this library', len(kept)))
    db.commit()
    report.setdefault('parts', {})['fathers'] = {'kept': len(kept), 'of': total}


def filter_library(db: sqlite3.Connection, report: dict) -> None:
    kept, dropped = [], []
    for row in db.execute('SELECT id, kind, name, licence FROM sources ORDER BY ord, id'):
        ok, why = classify(row['id'], row['licence'])
        (kept if ok else dropped).append({'id': row['id'], 'kind': row['kind'], 'name': row['name'], 'why': why})
    keep = {k['id'] for k in kept}
    db.execute('CREATE TEMP TABLE keep(id TEXT PRIMARY KEY)')
    db.executemany('INSERT INTO keep VALUES(?)', [(k,) for k in keep])
    db.execute('CREATE TEMP TABLE sources_gone(id TEXT PRIMARY KEY)')
    db.executemany('INSERT INTO sources_gone VALUES(?)', [(d['id'],) for d in dropped])
    for table in tables(db):
        cols = columns(db, table)
        if table == 'sources':
            db.execute('DELETE FROM sources WHERE id NOT IN (SELECT id FROM keep)')
        elif 'source' in cols:
            db.execute(f'DELETE FROM "{table}" WHERE source IS NOT NULL AND source NOT IN (SELECT id FROM keep)')
    # Rows that hang from a kept or dropped parent.
    db.execute('DELETE FROM article_refs WHERE article NOT IN (SELECT id FROM articles)')
    db.execute('DELETE FROM article_strongs WHERE article NOT IN (SELECT id FROM articles)')
    db.execute('DELETE FROM topic_refs WHERE topic NOT IN (SELECT id FROM topics)')
    db.execute('DELETE FROM language_strongs WHERE entry NOT IN (SELECT id FROM language_entries)')
    db.execute('DELETE FROM language_refs WHERE entry NOT IN (SELECT id FROM language_entries)')
    db.execute('DELETE FROM picture_refs WHERE picture NOT IN (SELECT id FROM pictures)')
    for table, owner in TABLE_SOURCE.items():
        if owner is None or owner not in keep:
            db.execute(f'DELETE FROM "{table}"')
    # Reading plans by their id, which is their source's.
    db.execute('DELETE FROM reading_calendar WHERE plan IN (SELECT id FROM sources_gone)')
    partial_sources(db, keep, report)
    report['expositor_passages'] = public_book_edits.clean_comments(db)
    for row in list(db.execute('SELECT id, licence FROM sources')):
        db.execute('UPDATE sources SET licence=? WHERE id=?', (with_terms(row['licence'] or ''), row['id']))
    # NASB95's words, one per row (the one-tap word card on NASB95): the public study text is the
    # BSB, whose words are in bsb_words.
    db.execute('DELETE FROM verse_words')
    # Pictures each carry their own licence too.
    for row in list(db.execute('SELECT id, licence FROM pictures')):
        ok, why = classify(f"picture:{row['id']}", row['licence'])
        if not ok:
            db.execute('DELETE FROM pictures WHERE id=?', (row['id'],))
            db.execute('DELETE FROM picture_refs WHERE picture=?', (row['id'],))
    db.execute("INSERT INTO articles_fts(articles_fts) VALUES('rebuild')")
    db.commit()
    report['library'] = {'kept': kept, 'dropped': dropped}


def only_kept(signature: str, keep: set[str]) -> str:
    """The books' build record, [parser, [id, size], …], with only the books that are in: the whole one
    names every book the author has."""
    parser, *entries = json.loads(signature)
    return json.dumps([parser] + [e for e in entries if e[0] in keep])


def filter_books(db: sqlite3.Connection, report: dict) -> None:
    from server.books import plain  # the same words the index was built from
    kept, dropped = [], []
    for row in db.execute('SELECT id, title, author, licence FROM books ORDER BY ord'):
        ok, why = book_classify(row['id'], row['licence'])
        (kept if ok else dropped).append({'id': row['id'], 'title': row['title'], 'author': row['author'], 'why': why})
    keep = [k['id'] for k in kept]
    db.execute('CREATE TEMP TABLE keep(id TEXT PRIMARY KEY)')
    db.executemany('INSERT INTO keep VALUES(?)', [(k,) for k in keep])
    db.execute('DELETE FROM books WHERE id NOT IN (SELECT id FROM keep)')
    db.execute('DELETE FROM section_writers WHERE section IN (SELECT id FROM sections WHERE book NOT IN (SELECT id FROM keep))')
    db.execute('DELETE FROM section_refs WHERE section IN (SELECT id FROM sections WHERE book NOT IN (SELECT id FROM keep))')
    db.execute('DELETE FROM sections WHERE book NOT IN (SELECT id FROM keep)')
    # Before the index is made below, so it holds none of what they take out.
    report['books_edited'] = {}
    for bid in public_book_edits.EDITS:
        if bid in keep:
            report['books_edited'][bid] = public_book_edits.read_again(db, DOWNLOADS, bid)
    for row in list(db.execute('SELECT id, written, licence FROM books')):
        licence = row['licence']
        if licence.startswith('Public domain in Canada') and 'USA' not in licence:
            licence = licence.replace('Public domain in Canada', f"Public domain in the USA (published {row['written']}) and Canada", 1)
        licence = with_terms(licence)
        if row['id'] in public_book_edits.WHY:  # the Creative Commons licences ask that changes be said
            licence = f"{licence.rstrip('. ')}. Here {public_book_edits.WHY[row['id']]}."
        db.execute('UPDATE books SET licence=? WHERE id=?', (licence, row['id']))
    # The index has no content of its own (content=''), so build it again from what's kept.
    db.execute('DROP TABLE sections_fts')
    db.execute("CREATE VIRTUAL TABLE sections_fts USING fts5(title, body, content='', tokenize='porter unicode61')")
    rows = db.execute('SELECT id, title, body FROM sections').fetchall()
    db.executemany('INSERT INTO sections_fts(rowid,title,body) VALUES(?,?,?)',
                   [(r['id'], r['title'], plain(json.loads(zlib.decompress(r['body']))) if r['body'] else '')
                    for r in rows])
    db.execute("INSERT INTO sections_fts(sections_fts) VALUES('optimize')")
    counts = db.execute('SELECT COUNT(*) b, (SELECT COUNT(*) FROM sections) s, (SELECT COUNT(*) FROM section_refs) r, '
                        '(SELECT COALESCE(SUM(words),0) FROM books) w FROM books').fetchone()
    for row in db.execute("SELECT value FROM meta WHERE key='signature'").fetchall():
        db.execute("UPDATE meta SET value=? WHERE key='signature'", (only_kept(row['value'], set(keep)),))
    db.execute("UPDATE meta SET value=? WHERE key='counts'",
               (json.dumps({'books': counts['b'], 'sections': counts['s'], 'refs': counts['r'], 'words': counts['w']}),))
    db.commit()
    report['books'] = {'kept': kept, 'dropped': dropped}


def filter_linguistics(db: sqlite3.Connection, report: dict) -> None:
    kept, dropped = [], []
    for row in db.execute('SELECT * FROM sources'):
        row = dict(row)
        ok, why = classify(row['id'], ' '.join(str(v) for k, v in row.items() if k != 'id' and v))
        (kept if ok else dropped).append({'id': row['id'], 'why': why})
    gone = [d['id'] for d in dropped]
    for table in tables(db):
        cols = columns(db, table)
        if table == 'sources':
            db.executemany('DELETE FROM sources WHERE id=?', [(g,) for g in gone])
        elif 'source' in cols:
            db.executemany(f'DELETE FROM "{table}" WHERE source=?', [(g,) for g in gone])
    if 'bhsa' in gone:
        for table in ('bhsa_words', 'bhsa_phrases', 'bhsa_clauses', 'bhsa_atoms'):
            if table in tables(db):
                db.execute(f'DELETE FROM "{table}"')
    if 'speaker-quotations' in gone and 'speeches' in tables(db):
        db.execute('DELETE FROM speeches')
    db.commit()
    report['linguistics'] = {'kept': kept, 'dropped': dropped}


def report_path(out: Path) -> Path:
    return out.with_name(out.name + '.report.json')


def sample_again(db: sqlite3.Connection) -> None:
    """SQLite's planner keeps samples of every indexed value (sqlite_stat4): those made before the works
    held back went still name them, so they are dropped and made again."""
    for (table,) in [tuple(r) for r in db.execute("SELECT name FROM sqlite_master WHERE name LIKE 'sqlite_stat%'")]:
        db.execute(f'DROP TABLE {table}')
    db.execute('ANALYZE')
    db.commit()


def old_samples(db: sqlite3.Connection) -> list[str]:
    """The tables whose planner samples are of more rows than they hold."""
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='sqlite_stat1'").fetchone():
        return []
    out = []
    for table in ('books', 'sections', 'sources', 'comments', 'articles'):
        row = db.execute("SELECT MAX(CAST(stat AS INTEGER)) FROM sqlite_stat1 WHERE tbl=?", (table,)).fetchone()
        if row[0] and row[0] > db.execute(f'SELECT COUNT(*) FROM "{table}"').fetchone()[0]:
            out.append(table)
    return out


def build(out: Path) -> dict:
    report: dict = {'files': {}}
    for name in FILES:
        src = DATA_HOME / f'{name}.sqlite3'
        dst = out / f'{name}.sqlite3'
        db = copy_db(src, dst)
        if name == 'library':
            filter_library(db, report)
            if classify('fathers', '')[0]:
                filter_fathers(db, DATA_HOME / 'books.sqlite3', report)
        elif name == 'sermons':
            licence = db.execute("SELECT value FROM meta WHERE key='licence'").fetchone()[0]
            if not classify('sermons', licence)[0]:
                raise SystemExit('sermons.sqlite3 is not free to share: ' + licence)
            db.execute("UPDATE meta SET value=? WHERE key='licence'", (with_terms(licence),))
            db.commit()
        elif name == 'books':
            filter_books(db, report)
        elif name == 'linguistics':
            filter_linguistics(db, report)
        sample_again(db)
        db.execute('PRAGMA journal_mode=DELETE')
        db.execute('VACUUM')
        db.close()
        report['files'][name] = dst.stat().st_size
    # Beside the folder, never in it: the folder is bundled whole in the public apps, and the report names
    # the works held back, the author's own books among them.
    report_path(out).write_text(json.dumps(report, ensure_ascii=False, indent=1) + '\n')
    write_library_manifest(out)
    return report


# The library as packs (lane library-packs): what a public app can fetch instead of waiting for a
# build. Format 1, read by native/WordsOfLife/Model/LibraryPacks.swift; change both together.
PACK_FORMAT = 1
LIBRARY_MANIFEST = 'library.json'   # inside the library folder, bundled with it
PACKS_MANIFEST = 'manifest.json'    # in a packs folder, beside the packs
VERSION = re.compile(r'\d{8}T\d{6}Z')
FILE_NAME = re.compile(r'[a-z0-9][a-z0-9-]*\.sqlite3')
PACK_NAME = re.compile(r'[a-z0-9][a-z0-9-]*\.sqlite3\.[0-9a-f]{16}\.xz')
CHUNK = 1 << 20


def new_version() -> str:
    """A library's version: when it was built, in UTC, so a later build always sorts after."""
    return time.strftime('%Y%m%dT%H%M%SZ', time.gmtime())


def file_digest(path: Path) -> tuple[int, str]:
    digest, size = hashlib.sha256(), 0
    with path.open('rb') as f:
        while chunk := f.read(CHUNK):
            digest.update(chunk)
            size += len(chunk)
    return size, digest.hexdigest()


def write_json(path: Path, value: dict) -> None:
    """Whole or not at all: a reader never sees half a manifest."""
    tmp = path.with_name(path.name + '.tmp')
    tmp.write_text(json.dumps(value, indent=1) + '\n')
    os.replace(tmp, path)


def write_library_manifest(out: Path, version: str | None = None) -> dict:
    """`library.json` in a built library: its version and each file's size and SHA-256. The app
    reads it from its bundle to know how new its library is and which files a newer one changes."""
    files = []
    for path in sorted(out.glob('*.sqlite3')):
        size, sha = file_digest(path)
        files.append({'name': path.name, 'bytes': size, 'sha256': sha})
    manifest = {'format': PACK_FORMAT, 'version': version or new_version(), 'files': files}
    write_json(out / LIBRARY_MANIFEST, manifest)
    return manifest


def read_library_manifest(library: Path) -> dict:
    path = library / LIBRARY_MANIFEST
    if not path.exists():
        raise SystemExit(f'{library} has no {LIBRARY_MANIFEST}: build the library again (python3 scripts/public_library.py)')
    try:
        manifest = json.loads(path.read_text())
        listed = sorted(f['name'] for f in manifest['files'])
    except (ValueError, KeyError, TypeError):
        raise SystemExit(f'{path} cannot be read: build the library again')
    if manifest.get('format') != PACK_FORMAT or not VERSION.fullmatch(str(manifest.get('version', ''))):
        raise SystemExit(f'{path} is not a format {PACK_FORMAT} library manifest: build the library again')
    here = sorted(p.name for p in library.glob('*.sqlite3'))
    if here != listed:
        raise SystemExit(f'{library} holds {here} but its {LIBRARY_MANIFEST} lists {listed}: build the library again')
    for name in listed:
        if not FILE_NAME.fullmatch(name):
            raise SystemExit(f'{name}: not a name a pack can have (lower-case letters, digits and hyphens, then .sqlite3)')
    return manifest


def compress(src: Path, dst: Path) -> tuple[int, str, int, str]:
    """`src` as one xz stream in `dst`: Apple's own Compression framework expands it (as LZMA), so
    the app needs no library added. Returns the size and SHA-256 of what was read, then of what
    was written."""
    raw, packed = hashlib.sha256(), hashlib.sha256()
    size = pack_size = 0
    xz = lzma.LZMACompressor(format=lzma.FORMAT_XZ, preset=6)
    with src.open('rb') as source, dst.open('wb') as target:
        while True:
            chunk = source.read(CHUNK)
            raw.update(chunk)
            size += len(chunk)
            piece = xz.compress(chunk) if chunk else xz.flush()
            packed.update(piece)
            pack_size += len(piece)
            target.write(piece)
            if not chunk:
                break
    return size, raw.hexdigest(), pack_size, packed.hexdigest()


def make_packs(library: Path, out: Path) -> dict:
    """Writes each of a built library's files as `<name>.<the start of its SHA-256>.xz`, and
    `manifest.json`, into `out`. A pack is named for what is in it: a file that didn't change keeps
    its pack (and its address) from one version to the next, and no cache can hand back an old
    pack under a new version's name."""
    library, out = library.expanduser().resolve(), never_private(out)
    if out == library or library in out.parents or out in library.parents:
        raise SystemExit(f'refusing to write packs into {out}: the library folder is bundled into the app')
    source = read_library_manifest(library)
    out.mkdir(parents=True, exist_ok=True)
    foreign = sorted(p.name for p in out.iterdir() if p.name != PACKS_MANIFEST and not PACK_NAME.fullmatch(p.name)
                     and not p.name.endswith('.tmp'))
    if foreign:
        raise SystemExit(f'refusing to write packs into {out}: it holds {foreign[:5]}, which this script did not write')
    earlier = {}
    if (out / PACKS_MANIFEST).exists():
        try:
            earlier = {f['url']: f for f in json.loads((out / PACKS_MANIFEST).read_text())['files']}
        except (ValueError, KeyError, TypeError):
            earlier = {}
    files = []
    for entry in source['files']:
        name = entry['name']
        pack = f"{name}.{entry['sha256'][:16]}.xz"
        kept = earlier.get(pack)
        if kept and (out / pack).exists() and (out / pack).stat().st_size == kept.get('pack_bytes') \
                and kept.get('sha256') == entry['sha256'] and kept.get('bytes') == entry['bytes']:
            pack_size, pack_sha = kept['pack_bytes'], kept['pack_sha256']
        else:
            tmp = out / (pack + '.tmp')
            size, sha, pack_size, pack_sha = compress(library / name, tmp)
            if (size, sha) != (entry['bytes'], entry['sha256']):
                tmp.unlink()
                raise SystemExit(f'{name} changed since the library was built: build it again')
            os.replace(tmp, out / pack)
        files.append({'name': name, 'bytes': entry['bytes'], 'sha256': entry['sha256'],
                      'url': pack, 'pack_bytes': pack_size, 'pack_sha256': pack_sha})
    manifest = {'format': PACK_FORMAT, 'version': source['version'], 'files': files}
    write_json(out / PACKS_MANIFEST, manifest)
    wanted = {f['url'] for f in files}
    for path in list(out.iterdir()):
        if path.name not in wanted and (PACK_NAME.fullmatch(path.name) or path.name.endswith('.tmp')):
            path.unlink()
    return manifest


def check_packs(folder: Path) -> list[str]:
    """A packs folder against its manifest: every pack there, with the size and SHA-256 the
    manifest gives, expanding to a SQLite file of the size and SHA-256 it gives. The problems name
    files only."""
    folder = folder.expanduser().resolve()
    path = folder / PACKS_MANIFEST
    if not path.exists():
        return [f'no {PACKS_MANIFEST} in {folder}']
    try:
        manifest = json.loads(path.read_text())
    except ValueError:
        return [f'{PACKS_MANIFEST} is not JSON']
    if not isinstance(manifest, dict) or manifest.get('format') != PACK_FORMAT:
        return [f'{PACKS_MANIFEST} is not format {PACK_FORMAT}']
    problems = []
    if not VERSION.fullmatch(str(manifest.get('version', ''))):
        problems.append(f'version {manifest.get("version")!r} is not a UTC time like 20261205T183000Z')
    files = manifest.get('files')
    if not isinstance(files, list) or not files:
        return problems + ['the manifest lists no files']
    seen, packs = set(), set()
    for entry in files:
        if not isinstance(entry, dict):
            problems.append('an entry is not an object')
            continue
        name, url = str(entry.get('name', '')), str(entry.get('url', ''))
        if not FILE_NAME.fullmatch(name):
            problems.append(f'{name!r} is not a library file name')
            continue
        if name in seen:
            problems.append(f'{name} is listed twice')
        seen.add(name)
        if not PACK_NAME.fullmatch(url):
            problems.append(f'{name}: its pack {url!r} is not a file name beside the manifest')
            continue
        packs.add(url)
        pack = folder / url
        if not pack.exists():
            problems.append(f'{name}: its pack {url} is missing')
            continue
        pack_size, pack_sha = file_digest(pack)
        if pack_size != entry.get('pack_bytes') or pack_sha != entry.get('pack_sha256'):
            problems.append(f'{name}: its pack {url} is not the one the manifest describes (size or SHA-256)')
            continue
        digest, size, head = hashlib.sha256(), 0, b''
        try:
            with lzma.open(pack, 'rb') as f:
                while chunk := f.read(CHUNK):
                    head = head or chunk[:16]
                    digest.update(chunk)
                    size += len(chunk)
        except (lzma.LZMAError, EOFError):
            problems.append(f'{name}: its pack {url} does not expand')
            continue
        if size != entry.get('bytes') or digest.hexdigest() != entry.get('sha256'):
            problems.append(f'{name}: its pack expands to something else (size or SHA-256)')
        elif head != b'SQLite format 3\x00':
            problems.append(f'{name}: its pack does not hold a SQLite file')
    for extra in sorted(p.name for p in folder.iterdir() if p.name != PACKS_MANIFEST and p.name not in packs):
        problems.append(f'{extra} is not in the manifest')
    return problems


# Sources that must never be in a public file, by id (a second check, apart from classify()).
NEVER = ('macarthur', 'ivp', 'rhb', 'lasb', 'quest', 'nkjv', 'keller', 'beale-carson', 'ESV', 'NIV', 'tgc', 'garland',
         'kingcomments', 'speaker-quotations', 'koechlin', 'gaebelein', 'utley', 'macdonald-bbc', 'rossier', 'dennett',
         'morrish', 'vine', 'hamilton-smith', 'pink', 'ironside', 'morgan', 'hole')


def check(out: Path) -> list[str]:
    from server.books import plain
    problems = []
    for name in FILES:
        path = out / f'{name}.sqlite3'
        if not path.exists():
            problems.append(f'{name}.sqlite3 missing')
            continue
        with ro(path) as db:
            problems += [f'{name}.{t}: SQLite’s samples are from before the works held back went' for t in old_samples(db)]
            for table in tables(db):
                cols = columns(db, table)
                if 'source' in cols:
                    for bad in NEVER:
                        n = db.execute(f'SELECT COUNT(*) FROM "{table}" WHERE source=? OR source LIKE ?',
                                       (bad, f'{bad}-%')).fetchone()[0]
                        if n:
                            problems.append(f'{name}.{table}: {n} rows from {bad}')
            if name == 'library':
                if db.execute('SELECT COUNT(*) FROM verse_words').fetchone()[0]:
                    problems.append('library.verse_words still holds NASB95 words')
                if db.execute('SELECT COUNT(*) FROM people_groups').fetchone()[0]:
                    problems.append('library.people_groups should be empty')
                for row in db.execute('SELECT id, licence FROM sources'):
                    if not classify(row['id'], row['licence'])[0]:
                        problems.append(f'library: {row["id"]} is not free to share')
                for cid in CREEDS_HELD:
                    if db.execute('SELECT COUNT(*) FROM creeds WHERE id=?', (cid,)).fetchone()[0]:
                        problems.append(f'library.creeds still holds {cid}')
                for row in db.execute("SELECT id, collection, copyright FROM hymns"):
                    if row['collection'] == 'little-flock-1881' or not hymn_is_free(row['copyright']):
                        problems.append(f'library.hymns: hymn {row["id"]} is not free')
                later = db.execute("SELECT COUNT(*) FROM comments WHERE source='robertson' AND book NOT IN (?,?,?,?)",
                                   ROBERTSON_BOOKS).fetchone()[0]
                if later:
                    problems.append(f'library.comments: {later} rows of Robertson after 1930')
                for work, book, why in (('darby', 'Genesis', 'STEM Publishing’s edition'),
                                        ('numerical-bible', 'Ezekiel', 'published 1931')):
                    if db.execute('SELECT COUNT(*) FROM comments WHERE source=? AND book=?', (work, book)).fetchone()[0]:
                        problems.append(f'library.comments: {work} still holds {book} ({why})')
                for row in db.execute("SELECT book, chapter, verse, text FROM comments WHERE source='expositors-bible'"):
                    if public_book_edits.PASTED_BIBLE.search(row['text']):
                        problems.append(f"library.comments: a modern Bible pasted into the Expositor's {row['book']} {row['chapter']}:{row['verse']}")
                if not db.execute("SELECT COUNT(*) FROM bible WHERE source='BSB'").fetchone()[0]:
                    problems.append('library has no BSB')
            if name == 'books':
                for row in db.execute('SELECT id, licence FROM books'):
                    if not book_classify(row['id'], row['licence'])[0]:
                        problems.append(f'books: {row["id"]} is not open')
                held = {r['id'] for r in db.execute('SELECT id FROM books')}
                for row in db.execute("SELECT value FROM meta WHERE key='signature'"):
                    named = [e[0] for e in json.loads(row['value'])[1:] if e[0] not in held]
                    if named:
                        problems.append(f'books.meta names {len(named)} books that are not in it')
                for row in db.execute('SELECT book, title, body FROM sections WHERE body IS NOT NULL'):
                    words = ' '.join(plain(json.loads(zlib.decompress(row['body']))).split())
                    if found := public_book_edits.TELLTALES.search(words):
                        problems.append(f'books: {row["book"]} › {row["title"]} still has a modern addition ({found[0]})')
    if (out / 'report.json').exists():
        problems.append('report.json is in the folder the public apps bundle, and it names the works held back')
    for name in ('vault', 'meaning', 'nasb95-notes', 'coverimages', 'study', 'facsimiles'):
        if (out / f'{name}.sqlite3').exists():
            problems.append(f'{name}.sqlite3 must not be in the public library')
    return problems


def works_list(library: Path) -> str:
    """Every work a built library holds, with its terms, as a page for the public repository."""
    def line(*cells):
        return '| ' + ' | '.join(' '.join(str(c or '').split()).replace('|', '/') for c in cells) + ' |'

    with ro(library / 'library.sqlite3') as db, ro(library / 'books.sqlite3') as books, \
            ro(library / 'sermons.sqlite3') as sermons:
        sources = db.execute('SELECT kind, name, licence FROM sources ORDER BY kind, name').fetchall()
        rows = books.execute('SELECT author, title, written, licence FROM books ORDER BY author, title').fetchall()
        spurgeon = sermons.execute("SELECT (SELECT COUNT(*) FROM sermons), value FROM meta WHERE key='licence'").fetchone()
    out = ['# What is in the library', '',
           'Made by `python3 scripts/public_library.py --works docs/library.md` from the library itself.',
           '`python3 scripts/fetch_library.py` downloads it (docs/open-source.md).', '',
           'The MIT licence covers the code only. Each work below keeps its own terms. The writing marked public',
           'domain is so in the United States; another country may differ. Where a site that typed up or scanned',
           'an old book asks that its files not be sold, the line says so: please respect it. Works marked',
           '"CC BY-NC" may not be used commercially at all.', '',
           f'## Books ({len(rows)})', '', line('Author', 'Title', 'Written', 'Terms'), line(*['---'] * 4)]
    out += [line(r['author'], r['title'], r['written'], r['licence']) for r in rows]
    out += ['', f'## Sermons', '', f'C. H. Spurgeon: {spurgeon[0]:,} sermons. {spurgeon[1]}', '',
            f'## Commentaries, Bibles, dictionaries and the rest ({len(sources)})', '',
            line('Kind', 'Work', 'Terms'), line(*['---'] * 3)]
    out += [line(r['kind'], r['name'], r['licence']) for r in sources]
    return '\n'.join(out) + '\n'


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--out', type=Path, default=OUT)
    parser.add_argument('--report', action='store_true', help='classify the sources only')
    parser.add_argument('--check', action='store_true', help='scan an existing output only')
    parser.add_argument('--packs', type=Path, metavar='DIR',
                        help='write the library as built (--out) into DIR as packs and manifest.json; builds nothing')
    parser.add_argument('--packs-check', type=Path, metavar='DIR', help='check a packs folder against its manifest')
    parser.add_argument('--works', type=Path, metavar='FILE', help='write the list of works in a built library (--out)')
    args = parser.parse_args(argv)
    if args.works:
        args.works.write_text(works_list(args.out), encoding='utf-8')
        print(f'wrote {args.works}')
        return 0
    if args.packs_check:
        problems = check_packs(args.packs_check)
        for p in problems:
            print('PROBLEM:', p)
        print('packs check: ' + ('FAILED' if problems else 'clean'))
        return 1 if problems else 0
    if args.packs:
        # Only a library that passes the licence check as built is ever written as packs.
        problems = check(args.out)
        for p in problems:
            print('PROBLEM:', p)
        if problems:
            print('check: FAILED (no packs written)')
            return 1
        manifest = make_packs(args.out, args.packs)
        for f in manifest['files']:
            print(f"{f['name']:<22} {f['bytes'] / 1e6:8.1f} MB  pack {f['pack_bytes'] / 1e6:8.1f} MB")
        print(f"{'total':<22} {sum(f['bytes'] for f in manifest['files']) / 1e6:8.1f} MB  "
              f"pack {sum(f['pack_bytes'] for f in manifest['files']) / 1e6:8.1f} MB  version {manifest['version']}")
        problems = check_packs(args.packs)
        for p in problems:
            print('PROBLEM:', p)
        print('packs check: ' + ('FAILED' if problems else 'clean'))
        return 1 if problems else 0
    if args.report:
        with ro(DATA_HOME / 'library.sqlite3') as db:
            for row in db.execute('SELECT id, kind, licence FROM sources ORDER BY ok DESC' if False else
                                  'SELECT id, kind, licence FROM sources ORDER BY kind, id'):
                ok, why = classify(row['id'], row['licence'])
                print(f"{'IN ' if ok else 'OUT'}  {row['kind']:<12} {row['id']:<28} {why}")
        return 0
    if not args.check:
        clearable(args.out, LIBRARY_MANIFEST)
        if args.out.exists():
            shutil.rmtree(args.out)
        report = build(args.out)
        total = sum(report['files'].values())
        for name, size in report['files'].items():
            print(f'{name:<12} {size / 1e6:8.1f} MB')
        print(f'{"total":<12} {total / 1e6:8.1f} MB')
        print(f"library: {len(report['library']['kept'])} sources in, {len(report['library']['dropped'])} out; "
              f"books: {len(report['books']['kept'])} in, {len(report['books']['dropped'])} out")
    problems = check(args.out)
    for p in problems:
        print('PROBLEM:', p)
    print('check: ' + ('FAILED' if problems else 'clean'))
    return 1 if problems else 0


if __name__ == '__main__':
    raise SystemExit(main())
