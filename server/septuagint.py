"""The Septuagint beside NASB95: Brenton's Greek text with the Apocrypha and his English
translation (1851, public domain), and Adam Boyd's updated English of it (2020, CC0), from
eBible.org's USFM files (or, without them, the Free Use Bible API's JSON of the first two), with a
verse-number map from English numbering to the Septuagint's.

The Septuagint numbers much of the Old Testament differently (Psalms 10–147 are a number lower,
Jeremiah's later chapters run in another order, Nehemiah is 2 Esdras 11–23, Malachi 4 is 3:19–24),
and its text is sometimes longer or shorter. Two things propose where each English verse is:

- STEPBible's TVTMS (server/versification.py), its Greek rules run on Brenton's Greek, so a rule
  applies only where its tests hold for this text;
- aligning Brenton's English with the KJV (both English, numbered as the Septuagint and as NASB95
  are): each English chapter first votes for the Septuagint chapter(s) its verses match best, then
  the verses are aligned within those chapters, preferring runs of consecutive verses. A verse
  whose best match is weak gets no Septuagint verse rather than a wrong one.

`load` keeps what they agree on, either where only one has a verse, and where they differ the one
whose English is more like the KJV's (each row's `how`). Loose matches are marked. The Septuagint
keeps its own numbering and books (`lxx`); Brenton's lettered additions (1 Kings 2:35a–o) are
joined to their verse, marked "(35a)".

Loaded into `library.sqlite3` with the open library (`python3 -m server.library FOLDER`).
"""
import collections
import json
import math
import re
import zipfile
from pathlib import Path

from server import usfm, versification

ATTRIBUTION = ("Septuagint: Brenton's Greek text and English translation (1851), public domain, via eBible.org; "
               "verse numbers mapped to NASB95 with STEPBible's TVTMS (CC BY 4.0) and by aligning Brenton's English with the KJV")
GREEK_ATTRIBUTION = ("The Greek Septuagint with the Apocrypha as Brenton printed it (1851; Vaticanus with gaps from "
                     'Alexandrinus), public domain, via eBible.org; not a modern critical edition')
UPDATED_ATTRIBUTION = ("Brenton's English (1851, public domain) with Adam Boyd's spelling and name updates (2020), "
                       'CC0 public-domain dedication, via eBible.org')
LOOSE = 0.2  # matches scoring below this are shown as loose
NAMES = {'EZR': '2 Esdras', 'ESG': 'Esther (Greek)', 'DAG': 'Daniel (Greek)', 'TOB': 'Tobit', 'JDT': 'Judith',
         'WIS': 'Wisdom of Solomon', 'SIR': 'Sirach', 'BAR': 'Baruch', 'LJE': 'Letter of Jeremiah', 'SUS': 'Susanna',
         'BEL': 'Bel and the Dragon', '1MA': '1 Maccabees', '2MA': '2 Maccabees', '3MA': '3 Maccabees',
         '4MA': '4 Maccabees', '1ES': '1 Esdras', 'MAN': 'Prayer of Manasseh'}
# English book -> the Septuagint book(s) its text is in (Brenton's English also prints Nehemiah
# on its own, but the Greek has it as 2 Esdras 11–23).
SOURCE = {'NEH': ['EZR'], 'EST': ['ESG'], 'DAN': ['DAG']}
# eBible.org's files (server.bibles DOWNLOADS fetches them).
EBIBLE = {'greek': 'Bibles/eBible/grcbrent_usfm.zip', 'english': 'Bibles/eBible/eng-Brenton_usfm.zip',
          'updated': 'Bibles/eBible/englxxup_usfm.zip', 'kjv': 'Bibles/eBible/eng-kjv_usfm.zip'}
# Not Scripture: front matter, introductions, glossaries and appendices.
OTHER = {'FRT', 'INT', 'BAK', 'OTH', 'XXA', 'XXB', 'XXC', 'XXD', 'XXE', 'XXF', 'XXG', 'GLO', 'TDX', 'NDX', 'CNC', 'TOP'}
# The Septuagint's three forms by source id: Brenton's English, his Greek, the updated English.
COLUMNS = {'LXX': 'english', 'LXXG': 'greek', 'LXXU': 'updated'}
CANON = usfm.CANON

SCHEMA = '''
CREATE TABLE lxx(book TEXT, chapter INTEGER, verse INTEGER, greek TEXT, english TEXT, updated TEXT,
  PRIMARY KEY(book, chapter, verse)) WITHOUT ROWID;
CREATE TABLE lxx_map(book TEXT, chapter INTEGER, verse INTEGER, lxx_book TEXT, lxx_chapter INTEGER, lxx_verse INTEGER, score REAL,
  how TEXT);
CREATE INDEX lxx_map_at ON lxx_map(book, chapter, verse);
'''

STOP = set('''the and of to in that he his him i a for is be shall with not they them it was all thou thee thy will unto my
me you your by as from which have this but are were at on o up out their so who said an or there then when ye also upon even
before am hath had do did us we our has into her she no nor these those its let thus now one what how may should would every
any shalt hast art doth went came come go made make saith say'''.split())


def stem(word):
    for suffix in ('eth', 'est', 'ing', 'ed', 'es', 's'):
        if len(word) > len(suffix) + 3 and word.endswith(suffix):
            return word[:-len(suffix)]
    return word


def words(text):
    return [stem(w) for w in re.findall(r'[a-z]+', text.lower()) if w not in STOP and len(w) > 2]


def read(path):
    """{book id: {(chapter, verse): text}} from a HelloAO complete.json."""
    data = json.loads(Path(path).read_text(encoding='utf-8'))
    out = {}
    for book in data['books']:
        verses = out.setdefault(book['id'], {})
        for wrapper in book['chapters']:
            chapter = wrapper['chapter']
            for item in chapter['content']:
                if item.get('type') != 'verse':
                    continue
                text = ' '.join(x if isinstance(x, str) else x.get('text', '') for x in item.get('content', []))
                key = (chapter['number'], item['number'])
                verses[key] = ' '.join((verses.get(key, '') + ' ' + text).split())
    return out


def align(english, candidates):
    """{(chapter, verse): (lxx book, (chapter, verse), score)} for one English book.
    `english` is {(c, v): text}; `candidates` is [(lxx book, (c, v), text)] in order."""
    toks = [words(t) for _, _, t in candidates]
    df = collections.Counter(w for ts in toks for w in set(ts))
    n = len(candidates) + 1
    idf = {w: math.log(n / (1 + c)) + 1 for w, c in df.items()}

    def vector(ts):
        return {w: c * idf.get(w, math.log(n) + 1) for w, c in collections.Counter(ts).items()}

    vectors = [vector(ts) for ts in toks]
    norms = [math.sqrt(sum(x * x for x in v.values())) or 1 for v in vectors]
    inverted = collections.defaultdict(list)
    for i, v in enumerate(vectors):
        for w, x in v.items():
            inverted[w].append((i, x))
    keys = sorted(english)
    scores = {}
    for k in keys:
        v = vector(words(english[k]))
        norm = math.sqrt(sum(x * x for x in v.values())) or 1
        found = collections.Counter()
        for w, x in v.items():
            for i, y in inverted.get(w, ()):
                found[i] += x * y
        scores[k] = {i: s / (norm * norms[i]) for i, s in found.items()}
    # Chapters first: each English chapter votes for the Septuagint chapters of its best matches.
    chapters = collections.defaultdict(list)
    for k in keys:
        chapters[k[0]].append(k)
    allowed = {}
    for c, ks in chapters.items():
        votes = collections.Counter()
        for k in ks:
            if scores[k]:
                i, s = max(scores[k].items(), key=lambda t: t[1])
                if s >= 0.25:
                    votes[(candidates[i][0], candidates[i][1][0])] += s
        if votes:
            top = votes.most_common(1)[0][1]
            allowed[c] = {ch for ch, v in votes.items() if v == top or v >= max(0.3 * top, 1.0)}
        else:
            allowed[c] = None
    states = []
    for k in keys:
        ok = allowed[k[0]]
        options = {i: s for i, s in scores[k].items() if ok is None or (candidates[i][0], candidates[i][1][0]) in ok}
        states.append(sorted(options.items(), key=lambda t: -t[1])[:10])
    # Best path through the verses: a candidate or none for each, rewarding consecutive verses.
    none = -1
    previous = {none: 0.0}
    back = []
    for options in states:
        current = {}
        for i, emit in [(none, 0.12)] + options:
            best = None
            for j, total in previous.items():
                if i == none:
                    step = 0.0
                elif j == none:
                    step = -0.02
                elif i == j + 1:
                    step = 0.35
                elif i == j:
                    step = 0.05
                elif 0 < i - j <= 3:
                    step = 0.1
                else:
                    step = -0.08
                value = total + step + emit
                if best is None or value > best[0]:
                    best = (value, j)
            current[i] = best
        back.append(current)
        previous = {i: v[0] for i, v in current.items()}
    if not states:
        return {}
    state = max(previous, key=previous.get)
    path = [state]
    for t in range(len(states) - 1, 0, -1):
        path.append(back[t][path[-1]][1])
    path.reverse()
    out = {}
    for k, i, options in zip(keys, path, states):
        if i == none:
            continue
        score = dict(options).get(i, 0.0)
        if score >= 0.1:  # weaker than this is more likely a different text than the same verse
            out[k] = (candidates[i][0], candidates[i][1], round(score, 3))
    return out


def find(folder, name):
    folder = Path(folder) / 'HelloAO'
    for sub in ('septuagint', 'translations'):
        if (folder / sub / name).exists():
            return folder / sub / name
    return None


def read_usfm(path, books=None):
    """{book id: {(chapter, verse, sub): text}} from one of eBible.org's USFM zips (front matter,
    introductions and appendices left out)."""
    out = {}
    with zipfile.ZipFile(path) as z:
        for name in sorted(z.namelist()):
            if not name.lower().endswith(('.usfm', '.sfm')) or name.startswith('__MACOSX'):
                continue
            book = usfm.parse(z.read(name).decode('utf-8-sig', errors='replace'))
            if book.code in OTHER or books is not None and book.code not in books:
                continue
            out[book.code] = {k: v.text for k, v in book.verses.items() if v.text}
    return out


def as_units(verses):
    """A HelloAO book's {(chapter, verse): text} as units with no lettered additions."""
    return {b: {(c, v, ''): t for (c, v), t in vs.items()} for b, vs in verses.items()}


def joined(units):
    """{book: {(chapter, verse): text}}: Brenton's lettered additions (1 Kings 2:35a–o) joined to
    their verse, each marked "(35a)", as the library keeps a verse to a row."""
    out = {}
    for book, verses in units.items():
        rows = out.setdefault(book, {})
        for (c, v, sub), text in verses.items():
            piece = f'({v}{sub}) {text}' if sub else text
            rows[(c, v)] = f'{rows[(c, v)]} {piece}' if (c, v) in rows else piece
    return out


def kjv_text(folder):
    """The KJV's English, {USFM book: {(chapter, verse): text}} for the 66 books in order: the Free
    Use Bible API's JSON (the KJV loaded as a translation), else eBible.org's USFM."""
    folder = Path(folder)
    path = find(folder, 'eng_kjv.json')
    if path:
        return read(path)
    if (folder / EBIBLE['kjv']).exists():
        found = read_usfm(folder / EBIBLE['kjv'], set(CANON))
        return {b: {(c, v): t for (c, v, sub), t in found[b].items() if v and not sub} for b in CANON if b in found}
    return None


def texts(folder):
    """(Greek, English, updated English) as lettered units, the KJV, and where they came from:
    eBible.org's USFM files when downloaded, else the Free Use Bible API's JSON (no lettered
    additions or updated English there). None when they aren't there."""
    folder = Path(folder)
    greek, english, updated = (folder / EBIBLE[k] for k in ('greek', 'english', 'updated'))
    if greek.exists() and english.exists():
        g, e = read_usfm(greek), read_usfm(english)
        u = read_usfm(updated) if updated.exists() else {}
        origin = 'ebible'
    else:
        english_path, greek_path = find(folder, 'eng_bre.json'), find(folder, 'grc_bre.json')
        if not english_path or not greek_path:
            return None
        g, e, u = as_units(read(greek_path)), as_units(read(english_path)), {}
        origin = 'helloao'
    kjv = kjv_text(folder)
    if not kjv:
        return None
    for units in (e, u):
        units.pop('NEH', None)  # the Greek's 2 Esdras 11–23
    return g, e, u, kjv, origin


def scorer(texts):
    """How alike two English verses are (cosine of their words, rarer words counting more in this
    book): the measure `align` matches by, for weighing a mapping found another way."""
    toks = [words(t) for t in texts]
    df = collections.Counter(w for ts in toks for w in set(ts))
    n = len(texts) + 1
    idf = {w: math.log(n / (1 + c)) + 1 for w, c in df.items()}

    def vector(text):
        return {w: c * idf.get(w, math.log(n) + 1) for w, c in collections.Counter(words(text or '')).items()}

    def score(a, b):
        va, vb = vector(a), vector(b)
        dot = sum(x * vb.get(w, 0) for w, x in va.items())
        norm = math.sqrt(sum(x * x for x in va.values())) * math.sqrt(sum(x * x for x in vb.values()))
        return dot / norm if norm else 0.0

    return score


def tvtms_places(greek, folder):
    """{(USFM book, chapter, verse) in English numbering: [(Septuagint book, chapter, verse)]} from
    STEPBible's TVTMS, its Greek rules run on Brenton's Greek (2 Esdras 11–23 as Nehemiah and the
    Greek Daniel as Daniel, as TVTMS names them; a lettered addition's place is its verse's).
    Empty when TVTMS isn't downloaded. A verse copied from elsewhere (1 Kings 2:35a–o) isn't one."""
    rules = versification.cached(folder)
    if not rules:
        return {}
    native, units = {}, {}
    for book, verses in greek.items():
        for (c, v, sub), text in verses.items():
            key = ('NEH', c - 10, v, sub) if book == 'EZR' and c > 10 else ('DAN', c, v, sub) if book == 'DAG' else (book, c, v, sub)
            units[key] = text
            native[key] = (book, c, v)
    placed = versification.place(versification.Bible(units), rules, tradition='greek')
    out = {}
    for key, (standard, _) in placed.items():
        if standard is None or not standard[2]:
            continue
        standard = versification.canonical(standard)
        if standard[0] in CANON[:39]:
            target = out.setdefault(standard, [])
            if native[key] not in target:
                target.append(native[key])
    return out


def choose(text, by_content, by_rules, english, score):
    """One English verse's Septuagint verse from the two proposals: (book, (chapter, verse), score,
    how) or None. `by_content` is align's (book, (chapter, verse), score); `by_rules` TVTMS's
    [(book, chapter, verse)]; `english` Brenton's English by book; `score` a scorer."""
    rule = by_rules[0] if by_rules else None
    if rule:
        rule_score = round(score(text, english.get(rule[0], {}).get(rule[1:])), 3)
    if by_content and rule and (by_content[0], *by_content[1]) == rule:
        return (*by_content, 'both')
    if by_content and rule:
        b, place, _ = by_content
        if score(text, english.get(b, {}).get(place)) >= rule_score:
            return (*by_content, 'content')
        return rule[0], rule[1:], rule_score, 'tvtms'
    if by_content:
        return (*by_content, 'content')
    if rule:
        return rule[0], rule[1:], rule_score, 'tvtms'
    return None


def load(db, folder, log, by_usfm):
    """The Septuagint and its verse map, when Brenton's files are downloaded; returns parts loaded.

    Where TVTMS and the content alignment differ, the KJV's verse decides: TVTMS is right for Joel
    2:28–32 (Septuagint Joel 3:1–5), which the alignment missed because Joel 2's votes kept it in
    Joel 2; the alignment is right for Malachi 4:4–6, where TVTMS's tests choose an order Brenton's
    text doesn't have, and for Jeremiah 31:31 (38:31), where Brenton's chapter lengths fail TVTMS's
    tests, so it has no rule there."""
    db.executescript(SCHEMA)
    found = texts(folder)
    if not found:
        return 0
    greek_units, english_units, updated_units, kjv, origin = found
    greek, english, updated = joined(greek_units), joined(english_units), joined(updated_units)
    rows = {}
    for book, verses in greek.items():
        for (c, v), text in verses.items():
            rows[(book, c, v)] = [text, english.get(book, {}).get((c, v)), updated.get(book, {}).get((c, v))]
    for book, verses in english.items():
        for (c, v), text in verses.items():
            rows.setdefault((book, c, v), [None, text, updated.get(book, {}).get((c, v))])
    db.executemany('INSERT INTO lxx VALUES(?,?,?,?,?,?)', [(*k, g, e, u) for k, (g, e, u) in rows.items()])
    proposals = tvtms_places(greek_units, folder) if origin == 'ebible' else {}
    mapped = total = 0
    hows = collections.Counter()
    for code in list(kjv)[:39]:  # the Old Testament
        book = by_usfm.get(code)
        sources = SOURCE.get(code, [code])
        candidates = [(b, k, t) for b in sources for k, t in sorted(english.get(b, {}).items())]
        if not book or not candidates:
            continue
        content = align(kjv[code], candidates)
        score = scorer([t for _, _, t in candidates])
        chosen = {}
        for (c, v), text in kjv[code].items():
            rules = [r for r in proposals.get((code, c, v), []) if r[0] in sources]
            pick = choose(text, content.get((c, v)), rules, english, score)
            if pick:
                chosen[(c, v)] = pick
        db.executemany('INSERT INTO lxx_map VALUES(?,?,?,?,?,?,?,?)',
                       [(book, c, v, b, lc, lv, s, how) for (c, v), (b, (lc, lv), s, how) in sorted(chosen.items())])
        hows.update(x[3] for x in chosen.values())
        mapped += len(chosen)
        total += len(kjv[code])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('LXX', 'septuagint', "Brenton's Septuagint", 'LXX',
                                                             ATTRIBUTION, len(rows), 0))
    if origin == 'ebible':
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   ('LXXG', 'septuagint', "The Septuagint in Greek (Brenton's text)", 'LXX Greek', GREEK_ATTRIBUTION,
                    sum(1 for g, _, _ in rows.values() if g), 1))
        if updated:
            db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                       ('LXXU', 'septuagint', "Brenton's Septuagint, updated English", 'LXX updated', UPDATED_ATTRIBUTION,
                        sum(1 for _, _, u in rows.values() if u), 2))
    log(f'Septuagint: {len(rows):,} verses; {mapped:,} of {total:,} Old Testament verses mapped to NASB95 numbering'
        + (f" ({hows['both']:,} by TVTMS and the alignment alike, {hows['tvtms']:,} by TVTMS, {hows['content']:,} by the alignment)"
           if proposals else ''))
    return 1


def label(book_names, lxx_book, chapter, verse):
    name = NAMES.get(lxx_book) or book_names.get(lxx_book, lxx_book)
    if name == 'Psalms':
        name = 'Psalm'
    return f'{name} {chapter}:{verse}'


def installed(db):
    return bool(db.execute("SELECT 1 FROM sqlite_master WHERE name='lxx_map'").fetchone()) and \
        bool(db.execute('SELECT 1 FROM lxx_map LIMIT 1').fetchone())


def for_verses(db, book_names, book, chapter, start, end):
    """The Septuagint for NASB95 verses: each verse with the Septuagint verse(s) mapped to it, their
    Greek and Brenton's English, the Septuagint reference, and whether the match is loose."""
    out = []
    updated = 'l.updated' if any(c[1] == 'updated' for c in db.execute('PRAGMA table_info(lxx)')) else 'NULL'
    for r in db.execute(f'''SELECT m.verse,m.lxx_book,m.lxx_chapter,m.lxx_verse,m.score,l.greek,l.english,{updated} FROM lxx_map m
            LEFT JOIN lxx l ON l.book=m.lxx_book AND l.chapter=m.lxx_chapter AND l.verse=m.lxx_verse
            WHERE m.book=? AND m.chapter=? AND m.verse BETWEEN ? AND ? ORDER BY m.verse''', (book, chapter, start, end)):
        ref = label(book_names, r[1], r[2], r[3])
        renumbered = book_names.get(r[1]) != book or (r[2], r[3]) != (chapter, r[0])
        out.append({'verse': r[0], 'lxx': ref, 'renumbered': renumbered, 'greek': r[5], 'english': r[6], 'updated': r[7],
                    'loose': r[4] < LOOSE})
    return out
