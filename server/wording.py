"""Text Comparison, word by word: a port of the native app's Model/TextComparison.swift, so `wol compare
--differences` and the MCP tool compare_translations (differences=true) give Claude what the Translations
tab shows the author: for each version's verse, the words where it differs from NASB95 and how much of the
verse differs (docs/lanes/bible-compare-links.md).

Words are split at spaces and compared by the longest common subsequence of their compared forms: lower
case, no punctuation, no accents or other marks, unless those options are off. A mark standing alone
("—") joins the word before it. The % difference is the words either text has unmatched over the words in
both, rounded half up as Swift rounds.
"""
import math
import unicodedata

QUOTES = {'’': "'", '‘': "'", '“': '"', '”': '"'}


def key(word, ignore_case=True, ignore_punctuation=True, ignore_marks=True):
    """The form a word is compared by."""
    w = ''.join(QUOTES.get(c, c) for c in word)
    w = unicodedata.normalize('NFKC', w)
    if ignore_marks:
        w = unicodedata.normalize('NFC', ''.join(c for c in unicodedata.normalize('NFD', w) if not unicodedata.category(c).startswith('M')))
    if ignore_case:
        w = w.lower()
    if ignore_punctuation:
        # As Swift's CharacterSet.alphanumerics: letters, numbers and marks.
        w = ''.join(c for c in w if c.isalnum() or unicodedata.category(c).startswith('M'))
    return w


def words(text, **options):
    """[(as written, compared form)]; with punctuation ignored a lone mark joins the word before (or after)."""
    out, pending = [], ''
    for raw in (text or '').split():
        k = key(raw, **options)
        if not k:
            if out:
                out[-1] = (out[-1][0] + ' ' + raw, out[-1][1])
            else:
                pending += raw + ' '
            continue
        out.append((pending + raw, k))
        pending = ''
    if pending and not out:
        return [(w, w) for w in pending.split()]
    return out


def compare(base, other, **options):
    """{'pieces': [{'same': words} | {'text': its words, 'nasb': the base's words}], 'difference': 0–100}."""
    a, b = words(base, **options), words(other, **options)
    n, m = len(a), len(b)
    if n + m == 0:
        return {'pieces': [], 'difference': 0}
    lcs = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n - 1, -1, -1):
        for j in range(m - 1, -1, -1):
            lcs[i][j] = lcs[i + 1][j + 1] + 1 if a[i][1] == b[j][1] else max(lcs[i + 1][j], lcs[i][j + 1])
    pieces, same, added, removed = [], [], [], []

    def flush_same():
        if same:
            pieces.append({'same': ' '.join(same)})
            same.clear()

    def flush_change():
        if added or removed:
            pieces.append({'text': ' '.join(added), 'nasb': ' '.join(removed)})
        added.clear()
        removed.clear()

    i = j = 0
    while i < n or j < m:
        if i < n and j < m and a[i][1] == b[j][1]:
            flush_change()
            same.append(b[j][0])
            i += 1
            j += 1
        elif j < m and (i == n or lcs[i][j + 1] >= lcs[i + 1][j]):
            flush_same()
            added.append(b[j][0])
            j += 1
        else:
            flush_same()
            removed.append(a[i][0])
            i += 1
    flush_same()
    flush_change()
    common = lcs[0][0]
    unmatched = (n - common) + (m - common)
    return {'pieces': pieces, 'difference': math.floor(unmatched * 100 / (n + m) + 0.5)}


def with_differences(found, **options):
    """`wol compare`'s result with each version's verse compared with NASB95's: its `difference` (%) and
    `changes` ([{'nasb': …, 'text': …}], "" where a side has no words). A verse NASB95's source is missing
    gets neither: there is nothing to compare it with, and nothing fills it."""
    nasb = {v['verse']: v['text'] for v in found.get('nasb', []) if v.get('text')}
    for t in found.get('translations', []):
        for v in t['verses']:
            if v['verse'] not in nasb:
                continue
            r = compare(nasb[v['verse']], v['text'], **options)
            v['difference'] = r['difference']
            v['changes'] = [p for p in r['pieces'] if 'same' not in p]
    return found
