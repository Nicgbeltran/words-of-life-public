"""The word each verse turns on, for the reader's automatic margin gloss (docs/redesign.md › The
word a verse turns on): one Hebrew, Aramaic or Greek word per verse, or none, in library.sqlite3's
`verse_words`, worked out from what the library already holds. The author chose the rule
(2026-10-12, "D, combined"):

1. The commentators' word. Seven Greek word-study commentaries (COMMENTARIES) each have an entry
   on the New Testament verse; a word of the verse counts as discussed by one when its form
   appears in that entry (diacritics stripped, lower case, final sigma folded, forms of four
   letters or more). A content word at least three of them discuss is the verse's word: the one
   most of them discuss, the rarer word on a tie. A word in more than COMMON of all verses (θεός,
   κύριος) doesn't count here either.
2. Otherwise the passage's key word: a content word of the verse that the verses around it
   (NEAR either side, same chapter) repeat and the Bible uses seldom. Score = nearby verses with
   its Strong's number × ln(verses in the Bible / verses with it); at least two nearby verses, a
   score of at least MIN_SCORE, and in no more than COMMON of all verses.
3. Otherwise nothing.

Content words are nouns, verbs, adjectives and adverbs by the BSB tables' parsing, less proper
names, negatives, particles, function adverbs, the commonest verbs ("to be", "to say", ...) and a
few formula words (STOP). Each row keeps the word as it stands in the verse, its `bsb_words`
position (so the app can find it), the BSB's English for it, and a short gloss from the UBS
dictionaries (the meaning they give for this verse when they list it) or Dodson.

`server.library` builds it with the rest of the library; to add or refresh it in a library that
is already built, without building the rest again:

    python3 -m server.verse_words --data-home "$HOME/Library/Application Support/Words of Life"

Nothing here is a source (it isn't in `sources`): only words, numbers and glosses already in the
library, none of the commentaries' text.
"""
import argparse
import collections
import json
import math
import os
import re
import sqlite3
import sys
import time
import unicodedata
from pathlib import Path

# The Greek word-study commentaries whose entries count as discussing a word.
COMMENTARIES = ('vincent', 'robertson', 'expositors-greek', 'cambridge-greek', 'alford', 'bengel', 'meyer')
AGREE = 3          # commentaries that must discuss the same word (rule 1)
LETTERS = 4        # shortest form looked for in a commentary
NEAR = 6           # verses either side looked at for the key word (rule 2), same chapter
NEAR_MIN = 2       # nearby verses that must repeat it
COMMON = 0.02      # a word in more than this share of all verses is too common for rule 2
MIN_SCORE = 10.0   # rule 2's least score (tuned on the real library, 2026-10-12)

# Never a verse's word, by Strong's number (the parsing can't tell these apart).
STOP = frozenset({
    # Greek negatives (parsed Adv or Adj)
    'G3756', 'G3361', 'G3364', 'G3761', 'G3762', 'G3763', 'G3765', 'G3768', 'G3777', 'G3780', 'G3366', 'G3367',
    'G3371', 'G3379', 'G3383', 'G3385', 'G3386', 'G3387',
    # Greek adverbs that work as particles and conjunctions: as, so, then, now, again, how, when, where,
    # here, there, more, only, already, still, immediately, truly (ἀμήν), so that
    'G5613', 'G5616', 'G5618', 'G5615', 'G2531', 'G2509', 'G3779', 'G3668', 'G5119', 'G1899', 'G1534', 'G3568', 'G3570',
    'G0737', 'G2235', 'G2089', 'G3825', 'G4459', 'G4226', 'G4159', 'G3753', 'G3699', 'G3757', 'G1563', 'G1564', 'G5602',
    'G1759', 'G1782', 'G3123', 'G3440', 'G3029', 'G4970', 'G4250', 'G3704', 'G5620', 'G2112', 'G2117', 'G3916',
    'G4412', 'G0281',
    # Greek adjectives that work as pronouns and quantifiers: all, whole, each, other, own, many, more, self,
    # the rest ("Finally")
    'G3956', 'G0537', 'G3650', 'G1538', 'G0243', 'G2087', 'G2398', 'G4183', 'G4119', 'G0846', 'G3745', 'G3063',
    # Greek verbs too common to turn a verse: be, become, say, have, do, come, behold
    'G1510', 'G5225', 'G1096', 'G3004', 'G2036', 'G2046', 'G5346', 'G2192', 'G4160', 'G2064', 'G2400',
    # Hebrew and Aramaic negatives (besides parsing Adv-NegPrt)
    'H3808', 'H3809', 'H0408', 'H0369', 'H1077', 'H1097', 'H1115', 'H0657', 'H2962',
    # Hebrew adverbs that work as particles: there, so, thus, still, now, then, surely, only, perhaps,
    # there is, very, because, here, hither, where, how, around, together, after, for, if, behold
    'H8033', 'H3651', 'H3541', 'H3602', 'H5750', 'H6258', 'H0227', 'H0116', 'H0389', 'H7535', 'H0403', 'H0199', 'H0194',
    'H3426', 'H3966', 'H3282', 'H6311', 'H2008', 'H0575', 'H0335', 'H0349', 'H5439', 'H3162', 'H0310', 'H3588',
    'H0518', 'H2009', 'H4616',
    # Hebrew nouns that work as prepositions and quantifiers: all, before (face), among (midst), between
    'H3605', 'H6440', 'H8432', 'H7130', 'H0996', 'H5048',
    # Hebrew and Aramaic verbs too common to turn a verse: be, say, speak, do, come, go
    'H1961', 'H1934', 'H0559', 'H0560', 'H1696', 'H6213', 'H0935', 'H1980',
    # Formulas: "declares the LORD", "the LORD of Hosts"
    'H5002', 'H6635',
    # Aramaic for God: the Hebrew אֱלֹהִים is far too common to be a passage's key word, but Daniel's and
    # Ezra's few Aramaic chapters make this one look rare
    'H0426',
})
# Greek names Dodson spells in lower case: Christ, a title the BSB always renders as a name.
GREEK_NAMES = frozenset({'G5547'})
CONTENT = {'Greek': {'N', 'V', 'Adj', 'Adv'}, 'Hebrew': {'N', 'V', 'Adj', 'Adv'}, 'Aramaic': {'N', 'V', 'Adj', 'Adv'}}
# Part-of-speech spellings the tables use now and then.
SPELLED = {'Noun': 'N', 'Verb': 'V'}
# A Hebrew parsing lists prefixes, the word and its suffixes: 'Prep-b, Art | N-ms', 'N-msc | 3ms', '1cs, Pn'.
SUFFIX = re.compile(r'^(?:\d[a-z]+\d?|Pn)(?:,\s*(?:\d[a-z]+\d?|Pn))*$')
# The BSB's English for a word it renders with the next word, elsewhere, or not at all.
UNRENDERED = {'', '-', 'vvv', '. . .', '…'}
MARKS = re.compile(r'[\u0300-\u036f]')  # combining marks, after NFD
GREEK = re.compile(r'[\u03b1-\u03c9]+')  # α to ω

SCHEMA = '''CREATE TABLE verse_words(book TEXT, chapter INTEGER, verse INTEGER, strong TEXT, original TEXT,
  position INTEGER, english TEXT, gloss TEXT, why TEXT, agree INTEGER, score REAL, PRIMARY KEY(book, chapter, verse))'''


def database(home):
    return Path(home) / 'library.sqlite3'


def fold(text):
    """Greek as the commentaries' forms are compared: no diacritics, lower case, final sigma folded,
    Greek letters only, each run of them a word: 'Οἴδαμεν δὲ,' -> 'οιδαμεν δε'."""
    plain = MARKS.sub('', unicodedata.normalize('NFD', text or '')).lower().replace('ς', 'σ')
    return ' '.join(GREEK.findall(plain))


def head(parsing):
    """The word's own parsing, without a Hebrew word's prefixes and suffixes, and its part of speech:
    'Conj-w | V-Qal-ConsecImperf-3ms' -> ('V-Qal-ConsecImperf-3ms', 'V')."""
    parts = [p.strip() for p in (parsing or '').split('|')]
    parts = [p for p in parts if p and not SUFFIX.match(p)]
    own = parts[-1] if parts else ''
    pos = own.split('-')[0].split(',')[0].strip()
    return own, SPELLED.get(pos, pos)


def unrendered(english):
    return (english or '').strip() in UNRENDERED


def clean(english):
    """The BSB's English for a word, brackets and braces gone: '[His] purpose' -> 'His purpose'."""
    if unrendered(english):
        return None
    return ' '.join(re.sub(r'[\[\]{}]', '', english).split()) or None


def has(db, table):
    return bool(db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)).fetchone())


def greek_names(db, words):
    """Greek Strong's numbers that are names of people, places and peoples. The tables parse them
    as plain nouns, so the lexicons tell: Dodson (and the UBS dictionary) spell a name's headword
    with a capital ('Παῦλος', 'Ἰουδαῖος', but 'θεός'); a word in neither is a name when every one
    of its two or more forms in the text starts with a capital."""
    names, known = set(GREEK_NAMES), set()
    if has(db, 'lexicon'):
        for strong, headword in db.execute("SELECT strong, headword FROM lexicon WHERE source='dodson'"):
            headword = (headword or '').strip()
            if headword:
                known.add(strong)
                if headword[0].isupper():
                    names.add(strong)
    if has(db, 'senses'):
        for strong, lemma in db.execute("SELECT DISTINCT strong, lemma FROM senses WHERE language='G'"):
            if strong not in known and lemma and lemma.strip()[:1].isupper():
                names.add(strong)
            known.add(strong)
    forms = collections.defaultdict(list)
    for w in words:
        if w.language == 'Greek' and w.strong and w.strong not in known:
            forms[w.strong].append(w.original)
    names.update(s for s, fs in forms.items() if len(fs) >= 2 and all(f[:1].isupper() for f in fs))
    return names


Word = collections.namedtuple('Word', 'book chapter verse position language original parsing strong english')


def content(word, names):
    """Whether a word can be a verse's word: a noun, verb, adjective or adverb, not a name, not a
    negative or particle, not one of the commonest verbs."""
    if not word.strong or word.strong in STOP or word.strong in names:
        return False
    own, pos = head(word.parsing)
    if pos not in CONTENT.get(word.language, ()):
        return False
    if word.language != 'Greek' and ('proper' in own or own.startswith('Adv-NegPrt')):
        return False
    return True


def commentary_entries(db):
    """{(book, chapter, verse): [(source, folded Greek), ...]} from the word-study commentaries."""
    found = collections.defaultdict(list)
    if not has(db, 'comments'):
        return found
    marks = ','.join('?' * len(COMMENTARIES))
    for source, book, chapter, verse, last, text in db.execute(
            f'SELECT source, book, chapter, verse, last, text FROM comments WHERE source IN ({marks})', COMMENTARIES):
        if not verse:
            continue  # a chapter's introduction
        greek = fold(text)
        if not greek:
            continue
        for v in range(verse, max(verse, last or verse) + 1):
            found[(book, chapter, v)].append((source, greek))
    return found


def commentators(words, entries, freq, total):
    """Rule 1 for one verse: (word, commentaries) or None. `words` are the verse's content words.
    A word in more than COMMON of all verses (θεός, κύριος) is too common here too: commentaries
    quote it in passing everywhere (2026-10-12, after Romans 8:27 and 8:33 showed "God")."""
    if not entries:
        return None
    by_strong = collections.defaultdict(set)   # strong -> sources discussing it
    by_word = {}                               # position -> sources discussing that form
    for w in words:
        form = fold(w.original).replace(' ', '')
        if len(form) < LETTERS or freq[w.strong] > COMMON * total:
            continue
        sources = {source for source, text in entries if form in text}
        if sources:
            by_word[w.position] = sources
            by_strong[w.strong] |= sources
    if not by_strong:
        return None
    strong = min(by_strong, key=lambda s: (-len(by_strong[s]), freq[s], min(w.position for w in words if w.strong == s)))
    agree = len(by_strong[strong])
    if agree < AGREE:
        return None
    word = min((w for w in words if w.position in by_word and w.strong == strong),
               key=lambda w: (-len(by_word[w.position]), unrendered(w.english), w.position))
    return word, agree


def keyword(words, chapter_verses, verse, freq, total):
    """Rule 2 for one verse: (word, score) or None."""
    best = None
    for w in words:
        if freq[w.strong] > COMMON * total:
            continue
        near = sum(1 for v in range(verse - NEAR, verse + NEAR + 1)
                   if v != verse and w.strong in chapter_verses.get(v, ()))
        if near < NEAR_MIN:
            continue
        score = near * math.log(total / freq[w.strong])
        key = (-score, freq[w.strong], unrendered(w.english), w.position)
        if score >= MIN_SCORE and (best is None or key < best[0]):
            best = (key, w, score)
    return (best[1], best[2]) if best else None


def short(gloss):
    return ' '.join((gloss or '').split()).strip(' ,;:.') or None


def words_of(text):
    return set(re.findall(r'[a-z]+', (text or '').lower())) - {'the', 'a', 'an', 'of', 'to', 'and', 'is', 'be', 'in', 'his', 'her',
                                                                'my', 'your', 'their', 'our', 'it', 'he', 'she', 'they', 'you'}


def pick(items, word):
    """One gloss of a meaning: those sharing a word with the BSB's English if any; then, for all
    but verbs (the UBS dictionaries often gloss a noun's meaning as a verb phrase, 'to have faith
    in'), the shortest that isn't a verb phrase; else the first."""
    english = words_of(word.english)
    items = [g for g in items if english & words_of(g)] or items
    if head(word.parsing)[1] != 'V':
        plain = [g for g in items if not g.lower().startswith('to ')]
        if plain:
            return min(plain, key=lambda g: len(g.split()))
    return items[0]


def dodson_gloss(text):
    """Dodson's entry less its part of speech, to its first comma: 'n.f. love, benevolence' -> 'love',
    'n.f. & n.m. God, a god' -> 'God', 'Adj first, before' -> 'first'."""
    tokens = (text or '').split()
    while tokens and (tokens[0].endswith('.') or tokens[0] in ('&', 'Adj', 'Adv', 'Article', 'letter')):
        tokens.pop(0)
    return short(re.split(r'[,;:(]', ' '.join(tokens), maxsplit=1)[0])


BDB_POS = re.compile(r'^(?:(?:verb|noun|adjective|adverb|substantive|particle|preposition|conjunction|interjection|pronoun|'
                     r'masculine|feminine|plural|collective|denominative|\[[a-z ]+\])\b[\s,.;]*)+')
BDB_REF = re.compile(r'^(?:[1-3]?[A-Z][a-z]+\.? \d+:\d+(?:\s*\+)?[\s,;]*)+')
BDB_ASIDE = re.compile(r'^\([^()]*(?:\([^()]*\)[^()]*)*\)\s*')
BDB_HEADWORD = re.compile(r'^(?:[IV]+\.\s*)?\[?[^\s\[\]a-zA-Z(]+\]?(?:\s*\([^)]*\))?[\u2080-\u2089]*\s*')


def bdb_gloss(text):
    """Brown–Driver–Briggs's first English for a word, after its headword, part of speech, first
    verse and asides: 'שַׁ֫עַר₃₇₃ noun masculine 2Sam 18:24 (feminine ...) gate; —' -> 'gate'. None
    when what's left isn't a plain English word or two."""
    text = (text or '').split('\n', 1)[0]
    rest = BDB_HEADWORD.sub('', text, count=1)
    for _ in range(6):
        before = rest
        rest = BDB_ASIDE.sub('', BDB_REF.sub('', BDB_POS.sub('', rest))).lstrip(' ,;—-')
        if rest == before:
            break
    gloss = re.split(r'[,;(—:]', rest, maxsplit=1)[0].strip(' .')
    if (not re.fullmatch(r"[A-Za-z][A-Za-z' -]{1,30}", gloss) or len(gloss.split()) > 3
            or words_of(gloss) & {'id', 'qr', 'kt', 'probably', 'compare', 'see', 'name', 'proper'}):
        return None
    return gloss


def glosses(db, chosen):
    """{(book, chapter, verse): gloss} for the chosen words. The UBS dictionaries list the verses
    each meaning is found in: the meaning that lists this verse, else one with a gloss sharing a word
    with the BSB's English, else the first. Dodson for a Greek word they lack, Brown–Driver–Briggs
    for a Hebrew or Aramaic one."""
    wanted = {w.strong for w in chosen.values()}
    senses = collections.defaultdict(list)
    if has(db, 'senses'):
        from server.library import ubs_text
        for strong, raw, refs in db.execute('SELECT strong, glosses, refs FROM senses ORDER BY strong, lemma, ord'):
            if strong in wanted:
                try:
                    items = [short(ubs_text(g)) for g in json.loads(raw or '[]')]
                    places = {tuple(r) for r in json.loads(refs or '[]')}
                except (ValueError, TypeError):
                    continue
                items = [g for g in items if g]
                if items:
                    senses[strong].append((items, places))
    dodson = {}
    if has(db, 'lexicon'):
        dodson = {s: t for s, t in db.execute("SELECT strong, text FROM lexicon WHERE source='dodson'") if s in wanted}
    bdb = collections.defaultdict(list)
    if has(db, 'language_entries') and has(db, 'language_strongs'):
        for strong, language, text in db.execute(
                "SELECT s.strong, e.language, e.text FROM language_strongs s JOIN language_entries e ON e.id=s.entry "
                "WHERE e.source='bdb' ORDER BY s.strong, s.rank, e.id"):
            if strong in wanted:
                bdb[strong].append((language, text))
    out = {}
    for where, w in chosen.items():
        meanings = senses.get(w.strong)
        gloss = None
        if meanings:
            here = next((items for items, places in meanings if where in places), None)
            if not here:
                english = words_of(w.english)
                here = next((items for items, _ in meanings if any(english & words_of(g) for g in items)), meanings[0][0])
            gloss = pick(here, w)
        if not gloss and w.strong in dodson:
            gloss = dodson_gloss(dodson[w.strong])
        if not gloss and w.strong in bdb:
            own = 'arc' if w.language == 'Aramaic' else 'hbo'
            entries = sorted(bdb[w.strong], key=lambda e: e[0] != own)
            gloss = next((g for g in (bdb_gloss(text) for _, text in entries) if g), None)
        out[where] = gloss
    return out


def choose(db):
    """[(book, chapter, verse, word, why, agree, score)] for every verse that has a word."""
    words = [Word(*r) for r in db.execute(
        'SELECT book, chapter, verse, position, language, original, parsing, strong, english FROM bsb_words '
        'ORDER BY book, chapter, verse, position')]
    verses = collections.defaultdict(list)
    for w in words:
        verses[(w.book, w.chapter, w.verse)].append(w)
    total = len(verses)
    chapters = collections.defaultdict(dict)   # (book, chapter) -> {verse: {strongs}}
    freq = collections.Counter()               # strong -> verses with it
    for (book, chapter, verse), ws in verses.items():
        strongs = {w.strong for w in ws if w.strong}
        chapters[(book, chapter)][verse] = strongs
        freq.update(strongs)
    names = greek_names(db, words)
    entries = commentary_entries(db)
    out = []
    for (book, chapter, verse), ws in verses.items():
        candidates = [w for w in ws if content(w, names)]
        if not candidates:
            continue
        found = commentators(candidates, entries.get((book, chapter, verse)), freq, total)
        if found:
            word, agree = found
            out.append((book, chapter, verse, word, 'commentators', agree, agree * math.log(total / freq[word.strong])))
            continue
        found = keyword(candidates, chapters[(book, chapter)], verse, freq, total)
        if found:
            word, score = found
            out.append((book, chapter, verse, word, 'keyword', 0, score))
    return out


def build(db, log=print):
    """Makes `verse_words` in an open library from its BSB tables, commentaries and dictionaries,
    inside the caller's transaction; returns the rows made (0, and no table, without the BSB tables)."""
    return write(db, *work_out(db), log)


def work_out(db):
    """The rows for `verse_words` (reading only), and the line to log once they're written."""
    if not has(db, 'bsb_words') or not db.execute('SELECT 1 FROM bsb_words LIMIT 1').fetchone():
        return None, None
    started = time.monotonic()
    found = choose(db)
    gloss = glosses(db, {(b, c, v): w for b, c, v, w, *_ in found})
    rows = [(b, c, v, w.strong, w.original, w.position, clean(w.english), gloss.get((b, c, v)), why, agree, round(score, 2))
            for b, c, v, w, why, agree, score in found]
    by = collections.Counter(r[8] for r in rows)
    return rows, (f'The word each verse turns on: {len(rows):,} verses ({by["commentators"]:,} by the commentators, '
                  f'{by["keyword"]:,} by the passage’s key word) in {time.monotonic() - started:.0f} s')


def write(db, rows, line, log=print):
    if rows is None:
        return 0
    db.execute('DROP TABLE IF EXISTS verse_words')
    db.execute(SCHEMA)
    db.executemany('INSERT INTO verse_words VALUES(?,?,?,?,?,?,?,?,?,?,?)', rows)
    log(line)
    return len(rows)


def refresh(home, log=print):
    """Adds or rebuilds `verse_words` in a library already built, leaving the rest as it is: worked
    out first, then written in one transaction, so the app never reads half a table."""
    path = database(home)
    if not path.exists():
        raise FileNotFoundError(f'No library at {path}: build it with `python3 -m server.library` first')
    from server.ref_lock import reference_db_lock
    with reference_db_lock(path, blocking=True):
        db = sqlite3.connect(path, isolation_level=None, timeout=30)  # the app may be reading it
        try:
            rows, line = work_out(db)
            if rows is None:
                return 0
            db.execute('BEGIN IMMEDIATE')
            try:
                made = write(db, rows, line, log)
                db.execute('COMMIT')
            except BaseException:
                db.execute('ROLLBACK')
                raise
        finally:
            db.close()
    return made


def main(argv=None):
    parser = argparse.ArgumentParser(description='Work out the word each verse turns on (verse_words in library.sqlite3).')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    made = refresh(home, lambda line: print(line, flush=True))
    if not made:
        print(f'{database(home)} has no BSB translation tables, so no verse has a word.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
