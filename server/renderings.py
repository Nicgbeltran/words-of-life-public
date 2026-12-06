"""The BSB's English gathered exactly as native/WordsOfLife/Model/Renderings.swift.

Keep the rules and their tests in step with Swift's RenderingsTests (native-plan decision 61).
These are translation-table counts, including words with no English of their own, not NASB95
alignments or STEPBible glosses. Original spellings are kept, never generated.
"""
import collections
import re

UNRENDERED_MARKS = {'', '-', 'vvv', '. . .', '...', '…'}
CARRIERS = {
    'of', 'to', 'in', 'into', 'from', 'for', 'by', 'with', 'on', 'upon', 'at', 'unto', 'as', 'among',
    'about', 'concerning', 'through', 'over', 'under', 'before', 'after', 'against', 'toward', 'towards', 'around',
    'that', 'is', 'are', 'was', 'were', 'be', 'been', 'may', 'let', 'will', 'shall', 'has', 'have', 'had',
    'the', 'a', 'an', 'and', 'but', 'then', 'so', 'or', 'nor', 'yet', 'even', 'also', 'now',
    'my', 'your', 'his', 'her', 'its', 'our', 'their', 'thy', 'o',
}
# Foundation's .whitespaces includes the zero-width space; Swift Character.isWhitespace does
# not. Python's str.strip/split also recognise extra control characters Swift leaves alone.
_WHITESPACES = ''.join(map(chr, (9, 32, 160, 5760, *range(8192, 8204), 8239, 8287, 12288)))
_WHITESPACES_AND_NEWLINES = _WHITESPACES + ''.join(map(chr, (10, 11, 12, 13, 133, 8232, 8233)))
_WORD_SEPARATOR = re.compile(f'[{_WHITESPACES_AND_NEWLINES.replace(chr(8203), "")}]+')
_EDGES = ',.;:!?“”‘"()—–' + _WHITESPACES


def core(english):
    """Set supplied words aside, strip leading grammar carriers and a final possessive.

    None means no English of its own. Supplied words alone stay ("[Him]" → "Him"), and
    carriers alone stay ("in the" → "in the"). Case is preserved here, as it is in Swift.
    """
    trimmed = english.strip(_WHITESPACES_AND_NEWLINES)
    if trimmed in UNRENDERED_MARKS:
        return None
    unsupplied = re.sub(r'\[[^\]]*\]|\{[^}]*\}', '', trimmed)
    text = trimmed if not unsupplied.strip(_WHITESPACES) else unsupplied
    text = text.translate(str.maketrans('', '', '[]{}'))
    words = [word for part in _WORD_SEPARATOR.split(text) if (word := part.strip(_EDGES))]
    if not words:
        return None
    while (len(words) > 1 and words[0].lower() in CARRIERS
           and any(word.lower() not in CARRIERS for word in words[1:])):
        words.pop(0)
    last = words[-1]
    for ending in ('’s', "'s", '’', "'"):
        if last.endswith(ending) and len(last) - len(ending) >= 2:
            words[-1] = last[:-len(ending)]
            break
    return ' '.join(words)


def breakdown(rows, order):
    """Group occurrence dicts (english, book, chapter, verse) in their supplied order.

    Counts include every occurrence, places once per verse in Bible order. Groups and spellings
    are most frequent first, ties first met; the unrendered group (english="") comes last.
    share is count / total (0–1), including the unrendered occurrences in the denominator.
    """
    rows = list(rows)
    if not rows:
        return None
    keyed = [core(row['english']) or '' for row in rows]
    counts = collections.Counter(keyed)
    merged = {}
    # Only an initial capital, and only when its lower-case rendering is at least as common.
    for key in counts:
        lower = key.lower()
        if key and lower != key and key[1:] == lower[1:] and lower in counts and counts[lower] >= counts[key]:
            merged[key] = lower
    # Inscription capitals join the most common usual spelling, but LORD stays when more common.
    for key in counts:
        if len(key) > 1 and key == key.upper() and key != key.lower() and key not in merged:
            usual = [other for other in counts if other != key and other.lower() == key.lower()
                     and other != other.upper() and other not in merged]
            usual = max(usual, key=counts.get, default=None)
            if usual is not None and counts[usual] >= counts[key]:
                merged[key] = usual
    groups = {}
    for row, key in zip(rows, keyed):
        label = merged.get(key, key)
        group = groups.setdefault(label, {'count': 0, 'spellings': collections.Counter(), 'places': {}})
        group['count'] += 1
        group['spellings'][row['english']] += 1
        place = {field: row[field] for field in ('book', 'chapter', 'verse')}
        group['places'].setdefault(tuple(place.values()), place)
    renderings = []
    for label, group in groups.items():
        renderings.append({
            'english': label, 'count': group['count'], 'share': group['count'] / len(rows),
            'spellings': [{'english': english, 'count': count} for english, count in group['spellings'].most_common()],
            'places': sorted(group['places'].values(), key=lambda p: (order.get(p['book'], 99), p['chapter'], p['verse'])),
            'unrendered': not label,
        })
    renderings.sort(key=lambda r: (r['unrendered'], -r['count']))
    return {'total': len(rows), 'renderings': renderings}


def rendering_of(breakdown, english):
    """The group a phrase belongs to, including an unseen phrase with the same core."""
    for rendering in breakdown['renderings']:
        if any(spelling['english'] == english for spelling in rendering['spellings']):
            return rendering
    key = core(english)
    if key is None:
        return next((r for r in breakdown['renderings'] if r['unrendered']), None)
    return next((r for r in breakdown['renderings'] if r['english'] in (key, key.lower())), None)


def slices(breakdown, here=None, limit=6):
    """Swift's chart selection: shown groups and the groups collected into its 'other' slice."""
    words = [r for r in breakdown['renderings'] if not r['unrendered']]
    shown = words[:limit]
    if here is not None and not any(r['english'] == here for r in shown):
        rendering = next((r for r in words if r['english'] == here), None)
        if rendering is not None:
            if len(shown) == limit:
                shown.pop()
            shown.append(rendering)
    other = [r for r in words if r not in shown]
    if len(other) == 1:
        shown += other
        other = []
    shown += [r for r in breakdown['renderings'] if r['unrendered']]
    return shown, other
