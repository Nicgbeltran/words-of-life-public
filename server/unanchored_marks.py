"""Read-only NASB95 anchor checks, matching Model/UnanchoredMarks.swift.

No search and no reanchoring. The caller supplies the device's chapter text.
"""
import json
from pathlib import Path
from server.store import utf16_slice

# Lossless native highlight rows and a snapshot of the device's chapter text, beside the cache.
FILE = 'native_marks.json'


def native_marks(home):
    path = Path(home) / FILE
    return json.loads(path.read_text()) if path.exists() else None


def is_unanchored(anchor, chapter, *, ink=False):
    if anchor.get('resource', 'NASB95') != 'NASB95':
        return False
    if anchor.get('source_hash') == chapter['hash']:
        return False
    if ink and not anchor.get('context_before') and not anchor.get('context_after'):
        return True
    start, end = anchor['start'], anchor['end']
    if start < 1 or end < start or anchor.get('end_chapter'):
        return True
    verses = sorted((v for v in chapter['verses'] if start <= v['verse'] <= end), key=lambda v: v['verse'])
    if len(verses) != end - start + 1 or any(v['missing'] for v in verses):
        return True
    begin, finish = anchor['start_offset'], anchor['end_offset']
    length = lambda text: len(text.encode('utf-16-le')) // 2
    if not (0 <= begin < length(verses[0]['text']) and 0 < finish <= length(verses[-1]['text'])) or (start == end and finish <= begin):
        return True
    try:
        quote = '\n'.join(utf16_slice(v['text'], begin if i == 0 else 0,
                                    finish if i == len(verses) - 1 else None) for i, v in enumerate(verses))
        return (quote != anchor['quote']
                or utf16_slice(verses[0]['text'], 0, begin)[-32:] != anchor.get('context_before', '')
                or utf16_slice(verses[-1]['text'], finish)[:32] != anchor.get('context_after', ''))
    except ValueError:
        # A changed text can put a surrogate pair across a saved boundary. Only this read
        # classifier accepts that as unanchored; utf16_slice and write validation stay strict.
        return True
