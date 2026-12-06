#!/usr/bin/env python3
"""Build the public edition's reference library: only freely licensed works (lane public-edition).

Reads the author's reference files read-only (the data home) and writes filtered copies for the
public (TestFlight) build into native/build/public-library/, which the public targets bundle.
It never copies the study, the vault, meaning vectors, NASB95's notes or the cover images, and
it drops every row whose licence doesn't let a free app give it away (the MacArthur, IVP, RHB,
NIV and ESV notes and texts, the author's own books, non-commercial and "unmodified only" works).

    python3 scripts/public_library.py            # build, then print what went in and what didn't
    python3 scripts/public_library.py --report   # only classify the sources, write nothing

The classification is in `classify()`, with each decision by name in OVERRIDES. Its report
(`report.json` beside the files) lists every source kept or left out and why; nothing in it is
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

DATA_HOME = Path.home() / 'Library' / 'Application Support' / 'Words of Life'
OUT = ROOT / 'native' / 'build' / 'public-library'

# The files a public build carries. Everything else in the data home stays out: the study and its
# backups, vault.sqlite3 (the author's Obsidian notes), meaning.sqlite3 (vectors of his vault),
# nasb95-notes.sqlite3 (Lockman's footnotes), coverimages.sqlite3 (publishers' covers),
# facsimiles.sqlite3 (points at PDFs in his Downloads) and sermons.sqlite3 (CCEL's edition,
# "personal, educational and non-profit use": left out until CCEL says a free app may carry it).
FILES = ['library', 'books', 'crossrefs', 'wordstudy', 'people', 'atlas', 'linguistics', 'variants']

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
    'kingcomments': (False, 'non-commercial only'),
    'robertson': (False, 'volumes 5-6 are in by permission for the author, not for others'),
    'rossier': (False, "the English translations are STEM Publishing's, by kind permission"),
    'bhsa': (False, 'CC BY-NC: left out so the package stays free of non-commercial terms'),
    'speaker-quotations': (False, "keyed to NASB95's words"),
    'koechlin': (False, "STEM Publishing's English edition, free for personal study, not to be published"),
    'gaebelein': (False, 'a distinctive NKJV sample matched this edition (October audit); provenance unproven'),
    'kretzmann': (False, 'the Kretzmann Project edition may only be copied unaltered'),
    'fathers': (False, 'mixed excerpts from the HCF database; held out rather than inferred (October audit)'),
    'creeds': (False, 'some confessions are modern translations; held out pending a per-document review'),
    'open-hymnal': (False, 'mixed: each hymn as its own copyright line says; held out (October audit)'),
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

# Words that keep a licence out whatever else it says (lower case).
HARD_NO = ('the author', 'not freely licensed', 'all rights reserved', 'non-commercial', 'noncommercial',
           'cc by-nc', 'not to be republished', 'personal use', 'personal study', 'personal, educational',
           'public domain in canada', 'ccel', 'stem publishing', 'by permission')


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


def classify(source_id: str, licence: str | None) -> tuple[bool, str]:
    """Whether a free app may carry this source, and why."""
    if source_id in OVERRIDES:
        return OVERRIDES[source_id]
    text = (licence or '').strip()
    low = text.lower()
    if not text:
        return False, 'no licence recorded'
    for word in HARD_NO:
        if word in low:
            return False, f'licence says "{word}"'
    if 'cc0' in low or 'cc by-sa' in low or 'cc by 4.0' in low or 'cc by 3.0' in low or 'cc by,' in low \
            or low.endswith('cc by') or 'cc by 2.' in low:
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


def build(out: Path) -> dict:
    report: dict = {'files': {}}
    for name in FILES:
        src = DATA_HOME / f'{name}.sqlite3'
        dst = out / f'{name}.sqlite3'
        db = copy_db(src, dst)
        if name == 'library':
            filter_library(db, report)
        elif name == 'books':
            filter_books(db, report)
        elif name == 'linguistics':
            filter_linguistics(db, report)
        db.execute('PRAGMA journal_mode=DELETE')
        db.execute('VACUUM')
        db.close()
        report['files'][name] = dst.stat().st_size
    (out / 'report.json').write_text(json.dumps(report, ensure_ascii=False, indent=1) + '\n')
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
NEVER = ('macarthur', 'ivp', 'rhb', 'lasb', 'quest', 'keller', 'beale-carson', 'ESV', 'NIV', 'tgc', 'garland',
         'kingcomments', 'speaker-quotations', 'bhsa', 'koechlin', 'gaebelein', 'kretzmann', 'utley')


def check(out: Path) -> list[str]:
    problems = []
    for name in FILES:
        path = out / f'{name}.sqlite3'
        if not path.exists():
            problems.append(f'{name}.sqlite3 missing')
            continue
        with ro(path) as db:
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
                for table in ('people_groups', 'father_comments', 'hymns', 'creeds'):
                    if db.execute(f'SELECT COUNT(*) FROM "{table}"').fetchone()[0]:
                        problems.append(f'library.{table} should be empty')
                if not db.execute("SELECT COUNT(*) FROM bible WHERE source='BSB'").fetchone()[0]:
                    problems.append('library has no BSB')
            if name == 'books':
                for row in db.execute('SELECT id, licence FROM books'):
                    if not book_classify(row['id'], row['licence'])[0]:
                        problems.append(f'books: {row["id"]} is not open')
    for name in ('vault', 'meaning', 'nasb95-notes', 'coverimages', 'study', 'sermons', 'facsimiles'):
        if (out / f'{name}.sqlite3').exists():
            problems.append(f'{name}.sqlite3 must not be in the public library')
    return problems


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    parser.add_argument('--out', type=Path, default=OUT)
    parser.add_argument('--report', action='store_true', help='classify the sources only')
    parser.add_argument('--check', action='store_true', help='scan an existing output only')
    parser.add_argument('--packs', type=Path, metavar='DIR',
                        help='write the library as built (--out) into DIR as packs and manifest.json; builds nothing')
    parser.add_argument('--packs-check', type=Path, metavar='DIR', help='check a packs folder against its manifest')
    args = parser.parse_args(argv)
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
        clearable(args.out, 'report.json')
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
