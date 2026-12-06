"""Synthetic schema-wave archives; all paths belong to each test's temporary directory."""
import copy
import hashlib
import json

from pathlib import Path
from tests.test_store import SOURCE

NATIVE = Path(__file__).parent / "fixtures/native-export.json"
from server.native import native_home


def cross_chapter(test):
    study = json.loads(NATIVE.read_text())
    second = SOURCE.replace('chapter: 1', 'chapter: 2').replace('Example 1', 'Example 2')
    (test.source / 'Example 02.md').write_text(second)
    note = study['notes'][0]
    note.update(start=4, end=4, start_offset=0, end_offset=len('Grace and gracious words.'), highlight_id=None,
                quote='Grace and gracious words.', end_chapter=2, end_verse=2,
                end_verse_offset=len('Another phrase of grace.'),
                tail_quote='First phrase, with “punctuation” and <script>literal</script>.\nAnother phrase of grace.',
                tail_context_after='', tail_source_hashes=[{'chapter': 2, 'hash': hashlib.sha256(second.encode()).hexdigest()}])
    study['note_attachments'] = []
    return study


def no_passage(test):
    from server.store import export_study
    original = json.loads(NATIVE.read_text())
    study = export_study(test.db)
    study['notebooks'] = original['notebooks']; study['tags'] = original['tags']
    books = {}; study['book_study'] = books
    note = copy.deepcopy(original['notes'][0])
    old = note['id']; note.update(id='capture', resource='thought:capture', book='', chapter=1, start=1, end=1,
                                 source_hash='', quote='', start_offset=0, end_offset=0, context_before='', context_after='', highlight_id=None)
    revisions = [copy.deepcopy(r) for r in original['revisions'] if r['note_id'] == old]
    for revision in revisions:
        revision['note_id'] = note['id']
        revision['body'] = 'Patience while waiting'
    books['notes'] = [note]; books['revisions'] = revisions
    for section in ('notebook_items', 'tag_items', 'review_items'):
        books[section] = [dict(row, item_id=note['id']) for row in original.get(section, []) if row.get('item_id') == old]
    draft = copy.deepcopy(next(d for d in original['drafts'] if d['kind'] == 'new-note'))
    draft.update({k: note[k] for k in ('resource', 'book', 'chapter', 'start', 'end', 'source_hash', 'quote', 'start_offset', 'end_offset', 'context_before', 'context_after')})
    pending = dict(draft, id='capture-pending', resource='thought:capture-pending', status='pending', body='A waiting proposal')
    accepted = dict(draft, id='capture-accepted', status='accepted', result_note_id=note['id'],
                    result_revision=note['revision'], decided_at='2026-10-29T12:00:00Z', edited=0)
    books['drafts'] = [pending, accepted]
    study['notes'] = []; study['revisions'] = []; study['drafts'] = []; study['note_attachments'] = []
    # An old native build already routes these rows away from the Bible collections.
    for section in ('notebook_items', 'tag_items', 'review_items'):
        study[section] = [r for r in study.get(section, []) if r.get('item_id') != old]
    return study


def cached(test, study):
    archive = test.root / 'schema-wave/study.json'
    archive.parent.mkdir(exist_ok=True)
    archive.write_text(json.dumps(study))
    return native_home(archive, test.root / 'schema-wave-cache', test.source,
                       inbox=test.root / 'inbox', reference=test.root / 'reference', library=test.root / 'missing-native-library.sqlite3')
