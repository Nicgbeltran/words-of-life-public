"""Native continuations leave the SQL archive's first-chapter anchor valid for old readers."""
TAIL_KEYS = ('end_chapter', 'end_verse', 'end_verse_offset', 'tail_quote', 'tail_context_after', 'tail_source_hashes')


def check_tail(row):
    last = row.get('end_chapter')
    if last is None:
        if any(row.get(k) not in (None, '', []) for k in TAIL_KEYS):
            raise ValueError('Incomplete passage continuation')
        return
    if row.get('resource', 'NASB95') != 'NASB95' or type(last) is not int or not row['chapter'] < last <= 150 \
            or type(row.get('end_verse')) is not int or row['end_verse'] < 1 \
            or type(row.get('end_verse_offset')) is not int or row['end_verse_offset'] < 0 \
            or not isinstance(row.get('tail_quote'), str) or not row['tail_quote'] \
            or not isinstance(row.get('tail_context_after', ''), str):
        raise ValueError('Invalid passage continuation')
    hashes = row.get('tail_source_hashes')
    if not isinstance(hashes, list) or any(not isinstance(h, dict) for h in hashes) \
            or [h.get('chapter') for h in hashes] != list(range(row['chapter'] + 1, last + 1)) \
            or any(not isinstance(h.get('hash'), str) or not h['hash'] for h in hashes):
        raise ValueError('Incomplete continuation source hashes')


def tail_identity(row):
    check_tail(row)
    return (row.get('end_chapter'), row.get('end_verse'), row.get('end_verse_offset'), row.get('tail_quote', ''),
            row.get('tail_context_after', ''), tuple((h['chapter'], h['hash']) for h in row.get('tail_source_hashes', [])))
