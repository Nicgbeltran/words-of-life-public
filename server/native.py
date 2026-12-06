"""The native app's study for the command line and MCP (docs/native-plan.md, decisions 9 and 19).

The native Mac app keeps its study, as the web app's archive, in Native/Archive/study.json. `wol`
reads it through a cached copy of the web store: Scripture imported from the vault (again when its
chapter files change), and the study restored again whenever the archive changes. A chapter the
Mac app's notes are on keeps the text they were made on there, after a repair of the vault too
(ScriptureImport.take), so the copy takes that chapter from the Mac app's own library
(Native/Library.sqlite) instead of the vault. Highlights made on another text stay out of that
strict SQL restore. Their original rows, links and filing are kept separately in native_marks.json;
`wol marks` classifies them against a read-only snapshot of this device's library. Changes go
through the app's Ops channel and never depend on building this read copy.

Drafts go the other way through Native/Inbox: a proposal is checked against the cached copy, as
the web app checks one, and written there as a `drafts` row (`<id>.json`); the Mac app takes it
in, removes the file, and from then on the draft is in its archive. Until then the cache keeps
the inbox's drafts as pending, so a repeated proposal finds the one already waiting.
"""
import hashlib
import json
import os
import shutil
import sqlite3
import tempfile
from pathlib import Path
from server import booknotes, my_words, prayer_record, question_record, scripture_ink, unanchored_marks
from server.store import DEFAULT_HOME, DEFAULT_SOURCE, DRAFT_KEYS, connect, import_source, insert_dict, restore_study

ARCHIVE = Path(os.environ.get('WORDS_OF_LIFE_NATIVE_ARCHIVE', DEFAULT_HOME / 'Native/Archive/study.json'))
CACHE = Path(os.environ.get('WORDS_OF_LIFE_NATIVE_CACHE', DEFAULT_HOME / 'Native/wol-cache'))
INBOX = Path(os.environ.get('WORDS_OF_LIFE_NATIVE_INBOX', DEFAULT_HOME / 'Native/Inbox'))
# Where the reference data is (the library, sermons, word study, the vault, meaning vectors…): the
# web app's data folder, which the Mac app reads in place too.
REFERENCE = Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))


def source_stamp(source):
    """Changes whenever a chapter file of the source is added, removed or edited."""
    h = hashlib.sha256()
    for path in sorted(Path(source).rglob('*.md')):
        st = path.stat()
        h.update(f'{path.relative_to(source)}|{st.st_size}|{st.st_mtime_ns}\n'.encode())
    return h.hexdigest()


def native_home(archive=None, cache=None, source=None, inbox=None, reference=None, library=None):
    """The data home of an up-to-date copy of the native study, with the inbox's drafts waiting
    and the reference data beside it. `library`: the Mac app's Bible library (beside the archive's
    folder, as the app keeps them)."""
    archive, cache, source = Path(archive or ARCHIVE), Path(cache or CACHE), Path(source or DEFAULT_SOURCE)
    library = Path(library or os.environ.get('WORDS_OF_LIFE_NATIVE_LIBRARY') or archive.parent.parent / 'Library.sqlite')
    if not archive.exists():
        raise ValueError(f'The native app has not written its study yet ({archive}). Open Words of Life (the Mac app) once.')
    cache.mkdir(parents=True, exist_ok=True)
    info = archive.stat()
    scripture = source_stamp(source) if source.exists() else ''
    # Library-only repairs/replacements and live WAL updates change anchor classification too.
    library_stamp = []
    for path in (library, Path(str(library) + '-wal')):
        try:
            stat = path.stat()
            library_stamp.append((str(path.resolve()), stat.st_mtime_ns, stat.st_size))
        except FileNotFoundError:
            library_stamp.append((str(path.resolve()), None))
    stamp = f'n4-scroll-live+ni-parked-1+n6-parent-visibility-1:{info.st_mtime_ns}:{info.st_size}:{scripture}:{library_stamp}'
    home, marker = cache / 'data', cache / 'built-from'
    if not (marker.exists() and marker.read_text() == stamp and (home / 'study.sqlite3').exists()):
        build(archive, cache, source, scripture, home, marker, stamp, library)
    elif not all((home / name).exists() for name in (booknotes.FILE, booknotes.SERMONS, booknotes.TITLES, booknotes.HANDWRITING,
                                                     question_record.FILE, prayer_record.FILE, scripture_ink.FILE, "note_attachments.json", 'clippings.json', 'study_boards.json', 'board_writing.json', 'discourse_arcs.json', 'book_outline.json', 'manuscripts.json', 'sermon_prep.json', 'lessons.json',
                                                     'page_writing.json', 'writing_leaves.json', 'sermon_recordings.json', 'listening_spans.json', 'native_anchors.json', 'feature_use.json',
                                                     'highlight_meanings.json', my_words.FILE, 'reading_schedule.json', 'history.json', unanchored_marks.FILE,
                                                     'topic_study_outlines.json', 'own_books.json')):
        # A copy made before notes on books (sermons heard, notes' titles, handwriting, questions or ink) were read: their sections, from the archive.
        study = json.loads(archive.read_text())
        write_book_study(home, study)
        db = connect(home)
        try:
            _, marks = copyable_highlights(db, study, device_mark_chapters(study, library))
        finally:
            db.close()
        (home / unanchored_marks.FILE).write_text(json.dumps(marks, ensure_ascii=False))
    # The reader opens this database read-only on each call; OCR's generation can change
    # independently of the archive, so no recognition result is cached under the archive stamp.
    (home / 'handwriting_index.json').write_text(json.dumps({'path': str(archive.parent.parent / 'Handwriting/pieces.sqlite3')}))
    raw_status = prayer_record.booknotes.read(archive.parent / 'status.json')
    status = raw_status
    status = {k: status[k] for k in ('state', 'revision', 'exported_at', 'attempted_at', 'attempted_revision', 'retry') if k in status}
    if not status:
        status = dict(state='unknown', revision=None, exported_at=None)
    if status.get('state') == 'ready' and (raw_status.get('archive_size') != info.st_size or
            abs(raw_status.get('archive_modified_at', 0) - info.st_mtime) > 0.00001):
        status['state'] = 'unverified'
    status['archive_modified_at'] = info.st_mtime
    status['archive_size'] = info.st_size
    (home / 'prayer_archive_status.json').write_text(json.dumps(status))
    with_inbox(home, cache, Path(inbox or INBOX))
    link_reference(home, Path(reference or REFERENCE))
    return home


def link_reference(home, reference):
    """Links each reference database of the web app's data folder into the copy's, so `wol`'s
    library, sermon, word-study, vault and meaning commands read the same files the Mac app does.
    Not the web app's study or its backups. Meaning vectors are shared: a search refreshes the
    vectors of whichever study it reads (a few notes), as the web app's does for its own."""
    if not reference.is_dir() or reference.resolve() == home.resolve():
        return
    for path in reference.glob('*.sqlite3'):
        if path.name == 'study.sqlite3' or path.name.startswith('before-'):
            continue
        link = home / path.name
        if link.is_symlink() and link.resolve() == path.resolve():
            continue
        if link.exists() or link.is_symlink():
            link.unlink()
        link.symlink_to(path)


def anchored_hashes(study):
    """Each chapter the archive's Bible study points at the words of (its notes, highlights, memory
    verses and drafts of new notes, as the web app's restore checks them), with the hashes of the
    text they were made on."""
    found = {}
    rows = study.get('notes', []) + study.get('highlights', []) + study.get('memory_verses', []) + \
        [d for d in study.get('drafts', []) if d.get('kind') == 'new-note'] + study.get('note_attachments', [])
    for row in rows:
        if row.get('resource', 'NASB95') != 'NASB95':
            continue
        if isinstance(row.get('source_hash'), str) and isinstance(row.get('book'), str) and type(row.get('chapter')) is int:
            found.setdefault((row.get('resource') or 'NASB95', row['book'], row['chapter']), set()).add(row['source_hash'])
            from server.anchors import check_tail
            check_tail(row)
            for part in row.get('tail_source_hashes', []):
                found.setdefault((row.get('resource') or 'NASB95', row['book'], part['chapter']), set()).add(part['hash'])
    return found


def keep_native_text(db, study, library):
    """A chapter whose text the archive's notes weren't made on (the vault was repaired; the Mac app
    kept the chapter as its notes found it) is put back as the Mac app's library has it. Chapters
    nothing points at keep the vault's text, as the Mac app takes them too. Returns what was put back;
    a chapter it can't put back stops the copy, naming it, as the restore would refuse its notes."""
    def hash_here(key):
        row = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', key).fetchone()
        return row[0] if row else None
    stale, missing = {}, []
    for key, hashes in anchored_hashes(study).items():
        if len(hashes) > 1:
            missing.append(key)  # notes on two texts of one chapter: no one text holds them all
        elif hash_here(key) not in hashes:
            stale[key] = next(iter(hashes))
    if not stale and not missing:
        return []
    kept = []
    mac = sqlite3.connect(library.resolve().as_uri() + '?mode=ro', uri=True) if library.exists() else None
    try:
        with db:
            for key, wanted in sorted(stale.items()):
                row = mac and mac.execute('SELECT book_order,testament,hash FROM chapters WHERE resource=? AND book=? AND chapter=?',
                                          key).fetchone()
                if not row or row[2] != wanted:
                    missing.append(key)
                    continue
                verses = mac.execute('SELECT verse,text,missing FROM verses WHERE resource=? AND book=? AND chapter=? ORDER BY verse',
                                     key).fetchall()
                db.execute('INSERT OR IGNORE INTO resources VALUES(?,?,?,?,?)',
                           (key[0], 'New American Standard Bible' if key[0] == 'NASB95' else key[0],
                            '1995' if key[0] == 'NASB95' else key[0], str(library), None))
                for table in ('verse_search', 'verses', 'chapters'):
                    db.execute(f'DELETE FROM {table} WHERE resource=? AND book=? AND chapter=?', key)
                db.execute('INSERT INTO chapters VALUES(?,?,?,?,?,?,?,?)', (*key, row[0], row[1], wanted, str(library), None))
                db.executemany('INSERT INTO verses VALUES(?,?,?,?,?,?)', [(*key, v, t, int(bool(m))) for v, t, m in verses])
                db.executemany('INSERT INTO verse_search VALUES(?,?,?,?,?)', [(*key, v, t) for v, t, m in verses if not m])
                kept.append(key)
    finally:
        if mac:
            mac.close()
    if missing:
        raise ValueError('The Mac app\'s notes are on words the vault no longer has, and its library '
                         f'({library}) hasn\'t them either: ' + ', '.join(f'{b} {c}' for _, b, c in sorted(missing)))
    return kept


def device_mark_chapters(study, library):
    """A read-only snapshot of the device text for native highlight/ink classification.

    An absent chapter stays unknown; the vault is not evidence of what this device draws.
    """
    rows = (study.get('highlights') or []) + (study.get('scripture_ink') or {}).get('inks', [])
    keys = {(r.get('resource') or 'NASB95', r['book'], r['chapter']) for r in rows
            if r.get('resource', 'NASB95') == 'NASB95'}
    if not keys or not library.exists():
        return []
    result = []
    mac = sqlite3.connect(library.resolve().as_uri() + '?mode=ro', uri=True)
    try:
        mac.execute('BEGIN')
        for key in sorted(keys):
            row = mac.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', key).fetchone()
            if row:
                verses = mac.execute('SELECT verse,text,missing FROM verses WHERE resource=? AND book=? AND chapter=? ORDER BY verse', key).fetchall()
                result.append(dict(resource=key[0], book=key[1], chapter=key[2], hash=row[0],
                                   verses=[dict(verse=v, text=t, missing=bool(m)) for v, t, m in verses]))
    finally:
        mac.close()
    return result


def copyable_highlights(db, study, chapters):
    """Only matching-hash highlights enter the strict web restore. Original rows stay apart.

    This is a disposable read projection, never a modified native archive or a relaxed restore.
    Notes, attachments, drafts and memory retain their source validation. A linked note's cache
    association and a foreign mark's filing/review rows are retained in the sidecar as well.
    """
    device = {(c['resource'], c['book'], c['chapter']): c['hash'] for c in chapters}
    kept, outside = [], []
    for row in study.get('highlights', []):
        key = (row.get('resource') or 'NASB95', row['book'], row['chapter'])
        current = db.execute('SELECT hash FROM chapters WHERE resource=? AND book=? AND chapter=?', key).fetchone()
        wanted = device.get(key, current[0] if current else None)
        if key[0] == 'NASB95' and row.get('source_hash') != wanted:
            outside.append(row['id'])
        else:
            kept.append(row)
    outside_ids = set(outside)
    copy = dict(study, highlights=kept)
    filing = {}
    for section in ('notebook_items', 'tag_items', 'review_items'):
        filing[section] = [r for r in study.get(section, []) if r.get('item_type') == 'highlight' and r.get('item_id') in outside_ids]
        copy[section] = [r for r in study.get(section, []) if not (r.get('item_type') == 'highlight' and r.get('item_id') in outside_ids)]
    note_links = [dict(note_id=n['id'], highlight_id=n['highlight_id']) for n in study.get('notes', []) if n.get('highlight_id') in outside_ids]
    copy['notes'] = [dict(n, highlight_id=None) if n.get('highlight_id') in outside_ids else n for n in study.get('notes', [])]
    return copy, dict(highlights=study.get('highlights', []), outside_copy=outside, chapters=chapters,
                      filing=filing, note_links=note_links)


def build(archive, cache, source, scripture, home, marker, stamp, library):
    """Scripture imported once (again after a repair), then the archive's study restored over a copy
    of it, with the chapters the Mac app kept for its notes as it kept them (keep_native_text)."""
    base, base_marker = cache / 'scripture.sqlite3', cache / 'scripture-from'
    if base.exists() and source.exists() and (not base_marker.exists() or base_marker.read_text() != scripture):
        base.unlink()  # the vault's Scripture changed (a repair): import it again
    if not base.exists():
        with tempfile.TemporaryDirectory() as tmp:
            db = connect(Path(tmp))
            try:
                import_source(db, source)
                copy = sqlite3.connect(base)
                try:
                    db.backup(copy)
                finally:
                    copy.close()
            finally:
                db.close()
        base_marker.write_text(scripture)
    if home.exists():
        shutil.rmtree(home)
    home.mkdir()
    source_db, target = sqlite3.connect(base), sqlite3.connect(home / 'study.sqlite3')
    try:
        source_db.backup(target)
    finally:
        source_db.close()
        target.close()
    study = json.loads(archive.read_text())
    db = connect(home)
    try:
        copy, marks = copyable_highlights(db, study, device_mark_chapters(study, library))
        keep_native_text(db, copy, library)
        restore_study(db, copy)  # strict restore; the original native archive is never rewritten
    finally:
        db.close()
    write_book_study(home, study)
    (home / unanchored_marks.FILE).write_text(json.dumps(marks, ensure_ascii=False))
    (cache / 'archive-drafts.json').write_text(json.dumps([d['id'] for d in study.get('drafts', [])]))
    marker.write_text(stamp)


# What `wol` and the MCP tools keep of a book the person added: never its pages or its file.
OWN_BOOK_KEYS = ('id', 'title', 'author', 'file_name', 'kind', 'sections', 'words', 'references', 'added_at', 'deleted_at')


def write_book_study(home, study):
    """Notes and highlights on books (the archive's book_study, server/booknotes.py), the sermons
    heard (its sermon_study, server/sermon_record.py), the questions flagged and answered (its
    question_study, server/question_record.py) and the ink on the chapters' words (its scripture_ink,
    server/scripture_ink.py), beside the copy."""
    from server.anchors import TAIL_KEYS
    (home / 'native_anchors.json').write_text(json.dumps({n['id']: {k: n[k] for k in TAIL_KEYS if k in n}
                                                        for n in study.get('notes', [])}, ensure_ascii=False))
    (home / 'feature_use.json').write_text(json.dumps({'counts': study.get('feature_use') or [],
                                                     'started': study.get('feature_use_started') or []}, ensure_ascii=False))

    from server import highlight_meanings, history
    (home / history.FILE).write_text(json.dumps({key: study.get(key) for key in history.KEYS}, ensure_ascii=False))
    book = study.get('book_study') or {}
    (home / highlight_meanings.FILE).write_text(json.dumps(dict(
        meaning_versions=study.get('meaning_versions') or [],
        highlights=(study.get('highlights') or []) + (study.get('removed_highlights') or []) +
                   (book.get('highlights') or []) + (book.get('removed_highlights') or []),
        mark_versions=(study.get('mark_versions') or []) + (book.get('mark_versions') or []),
        style_presets=study.get('style_presets') or [],
        review_answers=[e for e in (study.get('retained_study_context') or {}).get('events', []) if e.get('kind') == 'meaning-review-answer'],
        # w1-inductive: words highlighted through a book (the native archive's marked_words).
        marked_words=study.get('marked_words') or []
    ), ensure_ascii=False))
    (home / 'note_attachments.json').write_text(json.dumps(study.get('note_attachments') or [], ensure_ascii=False))
    # Books the person added (lane own-books): names and ids only, never their pages or files.
    (home / 'own_books.json').write_text(json.dumps([{k: b.get(k) for k in OWN_BOOK_KEYS} for b in study.get('own_books') or []],
                                                     ensure_ascii=False))
    (home / 'clippings.json').write_text(json.dumps(study.get('clippings') or {}, ensure_ascii=False))
    (home / 'study_boards.json').write_text(json.dumps(study.get('study_boards') or [], ensure_ascii=False))
    # A study board's zones and open area (the native app's lane study-board-zones): their leaves, pieces and changes.
    (home / 'board_writing.json').write_text(json.dumps(study.get('board_writing') or {}, ensure_ascii=False))
    (home / 'book_outline.json').write_text(json.dumps(study.get('book_outline') or [], ensure_ascii=False))  # w1-bookpage
    (home / 'discourse_arcs.json').write_text(json.dumps(study.get('discourse_arcs') or [], ensure_ascii=False))
    # w1-writing: manuscripts and sermon preparations (server/writing.py).
    (home / 'manuscripts.json').write_text(json.dumps(study.get('manuscripts') or {}, ensure_ascii=False))
    (home / 'sermon_prep.json').write_text(json.dumps(study.get('sermon_prep') or {}, ensure_ascii=False))
    (home / booknotes.FILE).write_text(json.dumps(study.get('book_study') or {}, ensure_ascii=False))
    for family in ('sermon_recordings', 'listening_spans'):
        (home / (family + '.json')).write_text(json.dumps(study.get(family) or [], ensure_ascii=False))
    (home / booknotes.SERMONS).write_text(json.dumps(study.get('sermon_study') or {}, ensure_ascii=False))
    # Pen sets and study arrangements (server/setups.py).
    (home / 'study_setups.json').write_text(json.dumps(study.get('study_setups') or {}, ensure_ascii=False))
    # Handwriting's words (what the Mac read, and his corrections).
    (home / booknotes.HANDWRITING).write_text(json.dumps(study.get('handwriting') or {}, ensure_ascii=False))
    # The Bible's notes' titles, which the web store restored above has no place for.
    (home / booknotes.TITLES).write_text(json.dumps({n['id']: n['title'] for n in study.get('notes', [])
                                                     if isinstance(n.get('title'), str) and n['title']}, ensure_ascii=False))
    (home / question_record.FILE).write_text(json.dumps(study.get('question_study') or {}, ensure_ascii=False))
    (home / prayer_record.FILE).write_text(json.dumps(study.get('prayer_study') or {}, ensure_ascii=False))
    (home / "study_workflows.json").write_text(json.dumps(study.get("study_workflows") or {}, ensure_ascii=False))
    # w1-doctrine: each topic study's summary and headings (server/studies.py OUTLINES).
    (home / 'topic_study_outlines.json').write_text(json.dumps({s['id']: {'summary': s.get('summary') or '', 'headings': s.get('headings') or []}
                                                               for s in study.get('topic_studies') or [] if s.get('id')}, ensure_ascii=False))
    # w1-lesson: group lessons (server/lessons.py), a section the web app's restore leaves alone.
    (home / "lessons.json").write_text(json.dumps(study.get("lessons") or {}, ensure_ascii=False))
    (home / scripture_ink.FILE).write_text(json.dumps(study.get('scripture_ink') or {}, ensure_ascii=False))
    # Writing on the page beside and under verses (server/page_writing.py).
    (home / 'writing_leaves.json').write_text(json.dumps({key: study.get(key, {} if key in ('book_study', 'question_study', 'sermon_study', 'board_writing') else []) for key in ('reference_choices', 'writing_leaves', 'writing_pieces', 'writing_changes', 'scripture_ink', 'notes', 'revisions', 'drawings', 'book_study', 'question_study', 'sermon_study', 'page_writing', 'board_writing')}, ensure_ascii=False))
    (home / 'page_writing.json').write_text(json.dumps(study.get('page_writing') or {}, ensure_ascii=False))
    # Plans' reading days and the days skipped (server/daily.py schedules; lane Plan reading days).
    (home / 'reading_schedule.json').write_text(json.dumps({
        'plans': {p['id']: {'reading_days': p.get('reading_days') or '', 'reading_days_from': p.get('reading_days_from') or ''}
                  for p in study.get('reading_plans') or [] if p.get('id')},
        'skips': study.get('reading_plan_skips') or []}, ensure_ascii=False))
    # My words: the Greek and Hebrew words kept from a word study, one row each (server/my_words.py).
    (home / my_words.FILE).write_text(json.dumps(study.get('studied_words') or [], ensure_ascii=False))


def inbox_drafts(inbox):
    """The drafts written to the inbox that the Mac app hasn't taken in yet."""
    found = []
    for path in sorted(Path(inbox).glob('*.json')) if Path(inbox).is_dir() else []:
        try:
            row = json.loads(path.read_text())
        except (OSError, ValueError):
            continue
        if isinstance(row, dict) and isinstance(row.get('id'), str):
            found.append(row)
    return found


def with_inbox(home, cache, inbox):
    """The cache's drafts are the archive's plus the inbox's: one the app refused (moved out of the
    inbox, never in the archive) goes, and one waiting in the inbox is there as pending."""
    kept_file = cache / 'archive-drafts.json'
    kept = set(json.loads(kept_file.read_text())) if kept_file.exists() else None
    waiting = inbox_drafts(inbox)
    db = connect(home)
    try:
        with db:
            present = {r[0] for r in db.execute('SELECT id FROM drafts')}
            if kept is not None:
                for ident in present - kept:
                    db.execute('DELETE FROM drafts WHERE id=?', (ident,))
                present &= kept
            for row in waiting:
                if row['id'] not in present:
                    insert_dict(db, 'drafts', {k: row.get(k) for k in DRAFT_KEYS})
    finally:
        db.close()


def send(db, ident, inbox=None):
    """Writes a draft from the cached store to the inbox, for the Mac app to take in. Written whole
    under a hidden name, then renamed, so the app never reads half a file."""
    inbox = Path(inbox or INBOX)
    inbox.mkdir(parents=True, exist_ok=True)
    row = db.execute('SELECT * FROM drafts WHERE id=?', (ident,)).fetchone()
    data = json.dumps({k: row[k] for k in DRAFT_KEYS}, ensure_ascii=False, indent=2)
    hidden, target = inbox / f'.{ident}.json.tmp', inbox / f'{ident}.json'
    hidden.write_text(data)
    os.replace(hidden, target)
    return target
