"""NASB95's words lined up with the Greek and Hebrew behind them, worked out from open data.

No open source aligns NASB95 word by word (Lockman's own Strong's tagging is licensed; the author
asked Lockman for it on 2026-10-15). So this places each NASB95 word on a STEPBible word of the
same verse by rules alone, one verse at a time:

- `here`: the word's English in this verse agrees: STEPBible's gloss for that original word, or the
  English the Berean Standard Bible's translation tables give it here ("loved" for ἠγάπησεν);
- `elsewhere`: how the BSB and STEPBible render that original word across the Bible, or a short
  hand-made list of NASB95's own words (`NASB_WORDS`: "lovingkindness" is what the BSB calls
  "loving devotion" and STEPBible "covenant loyalty");
- `between`: the one word left between two words already placed, matched with the one original
  word left between theirs.

Where a verse's words come in the English matters too: the BSB's order of each original word says
roughly where its English falls, so of two "the"s the nearer article wins. Nothing is learned from
NASB95's text across verses and no model is trained on it (Lockman's terms forbid that without
permission, docs/native-plan.md decision 94): each verse is matched on its own against open data.

The links go to `nasb_align.sqlite3` in the data home (derived: delete it to rebuild). Each row
names a verse (`verses.id`), the NASB95 word's place in it (0-based, counted by `TOKEN`, which the
native app counts the same way: NasbAlignment.swift), the STEPBible word's position and number, and
how it was made (`METHODS`: 0 here, 1 elsewhere, 2 between); `verses` keeps a hash of each verse's
text, so a link is used only on the words it was made for.

    python3 -m server.nasb_align                       # the data home's own files
    python3 -m server.nasb_align --check gold.json     # how many links agree with a hand-made set
"""
import argparse
import collections
import hashlib
import json
import re
import sqlite3
import sys
from pathlib import Path

ATTRIBUTION = ('NASB95 words linked to STEPBible’s Hebrew and Greek (CC BY 4.0) by rules, through the Berean '
               'Standard Bible’s translation tables (public domain); no NASB data from Lockman')
SCHEMA = '''
CREATE TABLE verses(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, words INTEGER, hash TEXT);
CREATE UNIQUE INDEX verses_at ON verses(book, chapter, verse);
CREATE TABLE links(verse INTEGER, word INTEGER, position INTEGER, strong TEXT, method INTEGER,
  PRIMARY KEY(verse, word)) WITHOUT ROWID;
CREATE TABLE source(links INTEGER, verses INTEGER, attribution TEXT, built TEXT);
'''
# A word: letters and digits, joined by an apostrophe or hyphen inside it ("Christ’s", "well-being").
TOKEN = re.compile(r"[A-Za-z0-9À-ɏ]+(?:['’\-][A-Za-z0-9À-ɏ]+)*")
# Words that stand for grammar more than meaning: placed only by their English in this verse and
# where they fall, never by how a word is rendered elsewhere.
METHODS = {'here': 0, 'elsewhere': 1, 'between': 2}
SMALL = set('''the a an of to and in for is are was were be been being am that with by on at from as it its he she
they we you i him her them us me my his their our your who whom whose which this these those there not but or so
will shall have has had do does did into upon unto then than also even'''.split())

# NASB95's own words and the plainer English other translations use for them. Made by hand from
# English usage (not from NASB95's text), for words the BSB and STEPBible never spell this way.
NASB_WORDS = {
    'lovingkindness': 'kindness loving devotion loyalty love mercy faithfulness steadfast unfailing faithful',
    'lovingkindnesses': 'kindness loving devotion loyalty love mercy faithfulness steadfast faithful',
    'everlasting': 'forever ever eternal everlasting perpetual age ages ancient always',
    'whoever': 'everyone who anyone whosoever whoever all whatever',
    'whatever': 'what anything whatever all whoever',
    'behold': 'look see behold lo indeed now listen',
    'brethren': 'brothers brother',
    'truly': 'amen truly surely indeed',
    'gentiles': 'nations gentiles peoples',
    'nations': 'gentiles nations peoples',
    'iniquity': 'guilt iniquity sin wickedness',
    'iniquities': 'guilt iniquities sins wickedness iniquity',
    'transgression': 'transgression rebellion offense trespass',
    'transgressions': 'transgressions rebellion offenses trespasses transgression',
    'chastening': 'discipline chastisement punishment chastening',
    'scourging': 'wounds stripes wound scourging',
    'well-being': 'peace welfare well-being wellbeing',
    'compassionate': 'compassionate merciful compassion',
    'abounding': 'great abundant rich abounding much',
    'formless': 'formless formlessness waste',
    'void': 'void empty emptiness',
    'moving': 'hovering moving',
    'want': 'lack want',
    'lord': 'yahweh lord',
    'hosts': 'armies hosts',
    'saints': 'holy saints',
    'church': 'assembly church congregation',
    'christ': 'messiah christ anointed',
    'mankind': 'man men mankind',
    'therefore': 'therefore so then now',
    'lest': 'lest not otherwise',
    'begotten': 'begotten only',
    'abide': 'remain abide stay dwell',
    'abides': 'remains abides stays dwells',
    'woe': 'woe alas',
    'sojourner': 'foreigner sojourner alien stranger',
    'sojourners': 'foreigners sojourners aliens strangers',
    'shalt': 'shall will',
    'causes': 'works',
}


def tokens(text):
    return TOKEN.findall(text)


def stem(word):
    """A word's plain form for matching: lower case, no possessive, a few endings off."""
    w = word.lower().replace('’', "'")
    if w.endswith("'s"):
        w = w[:-2]
    w = w.strip("'")
    for end, new in (('ies', 'y'), ('ied', 'y'), ('ing', ''), ('edly', ''), ('ed', ''), ('es', ''), ('s', ''), ('ly', '')):
        if w.endswith(end) and len(w) - len(end) >= 3:
            w = w[: len(w) - len(end)] + new
            break
    if w.endswith('e') and len(w) > 3:
        w = w[:-1]
    return w


def english_stems(text):
    """The stems of an English gloss ("[is] for ever", "His loving devotion", "<obj.>")."""
    return {stem(t) for t in tokens(re.sub(r'<[^>]*>', ' ', text or ''))}


def bare(strong):
    """STEPBible's extended number as the BSB writes it: H2617A → H2617."""
    return (strong or '')[:5]


def verse_hash(text):
    return hashlib.sha256(text.encode('utf-8')).hexdigest()[:16]


class Renderings:
    """How each original word is rendered across the Bible: stem counts by bare Strong's number,
    from the BSB's English and STEPBible's glosses. Open data only."""

    def __init__(self):
        self.counts = collections.defaultdict(collections.Counter)
        self.totals = collections.Counter()

    def add(self, strong, english):
        b = bare(strong)
        if not b:
            return
        self.totals[b] += 1
        for s in english_stems(english):
            if s not in SMALL:
                self.counts[b][s] += 1

    def has(self, strong, s):
        """The stem renders this word somewhere often enough not to be chance (twice, or a
        twentieth of its uses)."""
        b = bare(strong)
        n = self.counts[b].get(s, 0)
        return n >= 2 or (n >= 1 and n * 20 >= self.totals[b])


def align_verse(text, originals, renderings, italics=()):
    """Links for one verse. `originals`: the verse's STEPBible words in order, each a dict with
    position, strong, gloss, and (when the BSB has the word) bsb (its English here) and order (0-1,
    where its English falls in the BSB's verse). `italics`: (start, end) offsets of the words NASB95
    prints in italics, which the translators supplied: they get no link. Returns {word index:
    (position, strong, method, score)}."""
    words = tokens(text)
    spans = [m.span() for m in TOKEN.finditer(text)]
    supplied = {i for i, (a, b) in enumerate(spans) if any(s <= a and b <= e for s, e in italics)}
    if not words or not originals:
        return {}
    n = len(words)
    place = lambda i: i / max(n - 1, 1)
    local = [english_stems(o.get('gloss', '')) | english_stems(o.get('bsb', '')) for o in originals]
    for o, stems in zip(originals, local):
        stems.discard('')
    pairs = []
    for i, w in enumerate(words):
        if i in supplied:
            continue
        s = stem(w)
        small = w.lower() in SMALL
        bridge = {stem(x) for x in NASB_WORDS.get(w.lower(), '').split()}
        for j, o in enumerate(originals):
            if s in local[j]:
                score, method = 3.0, 'here'
            elif bridge & local[j]:
                score, method = 2.6, 'here'
            elif small:
                continue
            elif renderings.has(o['strong'], s):
                score, method = 2.0, 'elsewhere'
            elif any(renderings.has(o['strong'], b) for b in bridge):
                score, method = 1.8, 'elsewhere'
            else:
                continue
            distance = abs(place(i) - o['order'])
            # Small words lean hard on where they fall; others a little.
            weight = 1 - min(1, distance * 3) * 0.9 if small else 1 - min(1, distance * 1.5) * 0.5
            pairs.append((score * weight, i, j, method))
    pairs.sort(key=lambda p: (-p[0], p[1], p[2]))
    taken, used = {}, collections.defaultdict(list)
    for score, i, j, method in pairs:
        if i in taken or score < 0.6:
            continue
        # An original word takes more than one English word only when each agrees here and sits
        # next to one it already has ("Give thanks", "only begotten", "shall not perish").
        if used[j] and not (method == 'here' and any(abs(i - k) <= 2 for k in used[j])):
            continue
        taken[i] = (j, method, score)
        used[j].append(i)
    # What's left: one word between two placed words, and one original word between theirs.
    content = [i for i in range(n) if i not in taken and i not in supplied and words[i].lower() not in SMALL]
    free = [j for j in range(len(originals)) if j not in used]
    for i in content:
        left = max((k for k in taken if k < i), default=None)
        right = min((k for k in taken if k > i), default=None)
        lo = taken[left][0] if left is not None else -1
        hi = taken[right][0] if right is not None else len(originals)
        gap_words = [k for k in content if (left is None or k > left) and (right is None or k < right)]
        a, b = sorted((lo, hi))
        gap_originals = [j for j in free if a < j < b and j not in used]
        if len(gap_words) == 1 and len(gap_originals) == 1:
            j = gap_originals[0]
            taken[i] = (j, 'between', 0.5)
            used[j].append(i)
    return {i: (originals[j]['position'], originals[j]['strong'], method, round(score, 2))
            for i, (j, method, score) in taken.items()}


def linked(home, book, chapter, start, end, study=None):
    """For reading (wol words, MCP original_words): each verse's NASB95 words by the STEPBible
    position they're linked to, {verse: {position: [(word, method)]}}; a verse whose text has
    changed since the links were made, or no links file, gives nothing. The verses' text comes
    from `study` (a study.sqlite3 connection, as wol has) or the Mac app's Library.sqlite."""
    home = Path(home)
    path, nasb = home / 'nasb_align.sqlite3', home / 'Native' / 'Library.sqlite'
    if not path.exists() or (study is None and not nasb.exists()):
        return {}
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    lib = study if study is not None else sqlite3.connect(f'file:{nasb}?mode=ro', uri=True)
    names = {v: k for k, v in METHODS.items()}
    found = {}
    try:
        for verse, text in lib.execute("SELECT verse, text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? "
                                       'AND verse BETWEEN ? AND ?', (book, chapter, start, end)):
            row = db.execute('SELECT id, hash FROM verses WHERE book=? AND chapter=? AND verse=?', (book, chapter, verse)).fetchone()
            if not row or row[1] != verse_hash(text):
                continue
            words = tokens(text)
            by = found.setdefault(verse, {})
            for word, position, method in db.execute('SELECT word, position, method FROM links WHERE verse=? ORDER BY word', (row[0],)):
                if word < len(words):
                    by.setdefault(position, []).append((words[word], names.get(method, 'between')))
    finally:
        db.close()
        if study is None:
            lib.close()
    return found


def load_italics(home):
    """NASB95's italics by verse, {(book, chapter, verse): [(start, end)]}, from nasb95-notes.sqlite3
    (the author's own NASB 1995 e-book, scripts/nasb95_ebook.py), when it's here."""
    path = Path(home) / 'nasb95-notes.sqlite3'
    found = collections.defaultdict(list)
    if path.exists():
        db = sqlite3.connect(f'file:{path}?immutable=1', uri=True)
        for book, c, v, start, end in db.execute('SELECT book, chapter, verse, start, "end" FROM italics'):
            found[(book, c, v)].append((start, end))
        db.close()
    return found


def load_originals(words_db, library_db):
    """Every verse's STEPBible words with their BSB English and place, and the renderings."""
    renderings = Renderings()
    bsb = collections.defaultdict(list)
    for book, c, v, position, order, strong, english in library_db.execute(
            'SELECT book, chapter, verse, position, original_order, strong, english FROM bsb_words'):
        english = '' if english in ('-', 'vvv') else english
        bsb[(book, c, v)].append((order, strong, english, position))
        renderings.add(strong, english)
    verses = collections.defaultdict(list)
    for book, c, v, position, strong, gloss in words_db.execute(
            'SELECT book, chapter, verse, position, strong, gloss FROM words WHERE verse > 0 ORDER BY book, chapter, verse, position'):
        verses[(book, c, v)].append({'position': position, 'strong': strong, 'gloss': gloss})
        renderings.add(strong, gloss)
    for key, originals in verses.items():
        rows = sorted(bsb.get(key, []))
        most = max((r[3] for r in rows), default=1)
        seen = collections.Counter()
        by_strong = collections.defaultdict(list)
        for r in rows:
            by_strong[r[1]].append(r)
        for k, o in enumerate(originals):
            b = bare(o['strong'])
            nth = seen[b]
            seen[b] += 1
            match = by_strong.get(b, [])
            if nth < len(match):
                o['bsb'] = match[nth][2]
                o['order'] = (match[nth][3] - 1) / max(most - 1, 1)
            else:
                o['order'] = k / max(len(originals) - 1, 1)
    return verses, renderings


def build(home, nasb_path, out_path, log=print):
    home = Path(home)
    words_db = sqlite3.connect(f"file:{home / 'wordstudy.sqlite3'}?immutable=1", uri=True)
    library_db = sqlite3.connect(f"file:{home / 'library.sqlite3'}?immutable=1", uri=True)
    nasb = sqlite3.connect(f'file:{nasb_path}?mode=ro', uri=True)
    originals, renderings = load_originals(words_db, library_db)
    italics = load_italics(home)
    out = Path(out_path)
    temp = out.with_suffix('.building')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    db.executescript(SCHEMA)
    links = verses = 0
    for book, c, v, text in nasb.execute(
            "SELECT book, chapter, verse, text FROM verses WHERE resource='NASB95' AND missing=0 ORDER BY book, chapter, verse"):
        found = align_verse(text, originals.get((book, c, v), []), renderings, italics.get((book, c, v), ()))
        verses += 1
        db.execute('INSERT INTO verses VALUES(?,?,?,?,?,?)', (verses, book, c, v, len(tokens(text)), verse_hash(text)))
        db.executemany('INSERT INTO links VALUES(?,?,?,?,?)',
                       [(verses, i, position, strong, METHODS[method]) for i, (position, strong, method, _) in sorted(found.items())])
        links += len(found)
    import datetime
    db.execute('INSERT INTO source VALUES(?,?,?,?)', (links, verses, ATTRIBUTION, datetime.date.today().isoformat()))
    db.commit()
    db.execute('VACUUM')
    db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, out)
    log(f'NASB95 word links: {links:,} words placed in {verses:,} verses → {out}')
    return links


def check(home, nasb_path, gold_path, log=print):
    """Precision and coverage against a hand-made set: {"Book c:v": {word index: [positions]}}."""
    home = Path(home)
    words_db = sqlite3.connect(f"file:{home / 'wordstudy.sqlite3'}?immutable=1", uri=True)
    library_db = sqlite3.connect(f"file:{home / 'library.sqlite3'}?immutable=1", uri=True)
    nasb = sqlite3.connect(f'file:{nasb_path}?mode=ro', uri=True)
    originals, renderings = load_originals(words_db, library_db)
    italics = load_italics(home)
    gold = {k: v for k, v in json.loads(Path(gold_path).read_text()).items() if not k.startswith('_')}
    tally = collections.Counter()
    for ref, answers in gold.items():
        book, cv = ref.rsplit(' ', 1)
        c, v = map(int, cv.split(':'))
        (text,) = nasb.execute("SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse=?",
                               (book, c, v)).fetchone()
        found = align_verse(text, originals.get((book, c, v), []), renderings, italics.get((book, c, v), ()))
        words = tokens(text)
        for key, right in answers.items():
            i = int(key)
            got = found.get(i)
            if right:
                tally['words'] += 1
                if got:
                    tally['placed'] += 1
                    tally['right' if got[0] in right else 'wrong'] += 1
                    tally[f'{got[2]}:{"right" if got[0] in right else "wrong"}'] += 1
                    if got[0] not in right:
                        log(f'  wrong  {ref} {words[i]!r}: got {got[0]} ({got[2]}), want {right}')
                else:
                    log(f'  none   {ref} {words[i]!r}: want {right}')
            else:
                tally['supplied'] += 1
                if got:
                    tally['supplied placed'] += 1
    w = max(tally['words'], 1)
    log(f"placed {tally['placed']}/{tally['words']} ({tally['placed'] / w:.0%}), right {tally['right']} "
        f"({tally['right'] / max(tally['placed'], 1):.0%} of placed, {tally['right'] / w:.0%} of all); "
        f"supplied words given a link {tally['supplied placed']}/{tally['supplied']}")
    for k in sorted(k for k in tally if ':' in k):
        log(f'  {k}: {tally[k]}')
    return tally


def main(argv=None):
    from server.store import DEFAULT_HOME
    parser = argparse.ArgumentParser(description='Line NASB95’s words up with the Hebrew and Greek (nasb_align.sqlite3).')
    parser.add_argument('--home', default=str(DEFAULT_HOME), help='the data home with wordstudy and library')
    parser.add_argument('--nasb', help='a file with NASB95 verses (default: the native app’s Library.sqlite)')
    parser.add_argument('--out', help='where to write (default: nasb_align.sqlite3 in the data home)')
    parser.add_argument('--check', help='a hand-made set to measure against, instead of building')
    args = parser.parse_args(argv)
    home = Path(args.home)
    nasb = args.nasb or str(home / 'Native' / 'Library.sqlite')
    if args.check:
        check(home, nasb, args.check)
    else:
        build(home, nasb, args.out or home / 'nasb_align.sqlite3')


if __name__ == '__main__':
    sys.exit(main())
