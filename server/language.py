"""Language tools in the open library: the unabridged Brown–Driver–Briggs Hebrew and Aramaic
lexicon (server/lexicons.py), the full Liddell–Scott–Jones entries for the Greek of the Bible
(STEPBible's TFLSJ, server/lexicons.py), and unfoldingWord's Hebrew, Aramaic and Greek grammars
(server/grammars.py), each grammar article keyed to the grammatical term it explains so a word's
parsing ("Qal perfect 3ms", "aorist participle") opens its explanation.

They live in library.sqlite3, loaded by `server.library` with everything else, but in tables of
their own rather than the dictionaries' `articles`: those feed the verse-by-verse Dictionary tab,
the Topic Guide's word search, the meaning index and Vine's list in a word study, which 20,000
lexicon entries citing 170,000 verses would swamp. Each entry keeps its structure (senses and
subsenses, stems, tables, examples, citations) as blocks of spans:

    blocks: [{"t": "p"|"h"|"li"|"note"|"hr"|"tb", "l": level, "s": [span, ...], ...}]
    span:   "words"
            {"t": "words", "y": "b"|"i"|"bi"|"sup"|"sub"}      styled words
            {"r": label, "b": book, "s": start, "f": finish}   a Scripture reference (NASB95 numbering)
            {"k": label, "e": key}                             another entry of the same work
            {"k": label, "q": headword}                        another entry, by its headword
            {"c": label, "n": [span, ...]}                     LSJ's citation, folded under its date
            {"g": name, "a": alt}                              BDB's picture of a word in another script
            {"w": label, "u": url}                             a link out
    table:  {"t": "tb", "c": [caption spans], "h": header rows, "ex": 1 for an example,
             "rows": [[{"s": [spans], "w": columns spanned}, ...], ...]}

kept zlib-compressed in `body`, with the words as plain text in `text` for search and `wol`.
Reference data, never exported, built again from the downloads at any time.
"""
import json
import re
import sqlite3
import unicodedata
import zlib
from pathlib import Path

SCHEMA = '''
CREATE TABLE IF NOT EXISTS language_entries(id INTEGER PRIMARY KEY, source TEXT, key TEXT, title TEXT, lemma TEXT,
    bare TEXT, language TEXT, sort INTEGER, parent TEXT, text TEXT, body BLOB, refs INTEGER, unfinished INTEGER DEFAULT 0);
CREATE TABLE IF NOT EXISTS language_strongs(entry INTEGER, strong TEXT, rank INTEGER);
CREATE TABLE IF NOT EXISTS language_refs(entry INTEGER, book TEXT, start INTEGER, finish INTEGER);
CREATE TABLE IF NOT EXISTS language_images(source TEXT, name TEXT, alt TEXT, data BLOB, PRIMARY KEY(source, name));
CREATE TABLE IF NOT EXISTS language_abbreviations(source TEXT, abbr TEXT, meaning TEXT, ord INTEGER, marked INTEGER);
'''
INDEXES = '''
CREATE INDEX IF NOT EXISTS language_entries_key ON language_entries(source, key);
CREATE INDEX IF NOT EXISTS language_entries_bare ON language_entries(bare);
CREATE INDEX IF NOT EXISTS language_strongs_strong ON language_strongs(strong);
CREATE INDEX IF NOT EXISTS language_strongs_entry ON language_strongs(entry);
CREATE INDEX IF NOT EXISTS language_refs_entry ON language_refs(entry);
CREATE INDEX IF NOT EXISTS language_refs_at ON language_refs(book, start);
'''

LEXICONS = ('bdb', 'lsj')
GRAMMARS = ('uhg', 'uag', 'ugg')


# ---------------------------------------------------------------- spans and blocks


class Spans:
    """A paragraph's spans as they're added: neighbouring words in the same style run together,
    and runs of white space (the sources' own line breaks and indentation) close up to one."""

    def __init__(self):
        self.items = []

    def add(self, text, style=''):
        text = re.sub(r'\s+', ' ', text or '')
        if not text:
            return
        if self.items and self.at_space() and text.startswith(' '):
            text = text[1:]
            if not text:
                return
        if not self.items and text.startswith(' '):
            text = text[1:]
            if not text:
                return
        last = self.items[-1] if self.items else None
        if not style:
            if isinstance(last, str):
                self.items[-1] = last + text
            else:
                self.items.append(text)
        elif isinstance(last, dict) and set(last) == {'t', 'y'} and last['y'] == style:
            last['t'] += text
        else:
            self.items.append({'t': text, 'y': style})

    def span(self, item):
        self.items.append(item)

    def at_space(self):
        last = self.items[-1] if self.items else None
        words = last if isinstance(last, str) else last.get('t') if isinstance(last, dict) and 't' in last else None
        return bool(words) and words.endswith(' ')

    def done(self):
        """The spans with the paragraph's outer white space trimmed, and the space a pretty-printed
        source leaves inside brackets and before punctuation ("( P )", "barû , make") closed up;
        [] when there are no words."""
        items = [i for i in self.items if i != '' and i != {}]
        for n, item in enumerate(items):
            if isinstance(item, str):
                items[n] = item = re.sub(r'\s+([,;:.)\]])', r'\1', re.sub(r'([(\[])\s+', r'\1', item))
            elif set(item) == {'t', 'y'}:
                item['t'] = re.sub(r'\s+([,;:.)\]])', r'\1', re.sub(r'([(\[])\s+', r'\1', item['t']))
        for n in range(len(items) - 1):
            a, b = items[n], items[n + 1]
            words_b = b if isinstance(b, str) else b.get('t', '') if set(b) == {'t', 'y'} else ''
            if words_b[:1] in (',', ';', ':', '.', ')', ']') and words_b:
                if isinstance(a, str):
                    items[n] = a.rstrip()
                elif set(a) == {'t', 'y'}:
                    a['t'] = a['t'].rstrip()
            words_a = a if isinstance(a, str) else a.get('t', '') if set(a) == {'t', 'y'} else ''
            if words_a[-1:] in ('(', '[') and words_a:
                if isinstance(b, str):
                    items[n + 1] = b.lstrip()
                elif set(b) == {'t', 'y'}:
                    b['t'] = b['t'].lstrip()
        while items and isinstance(items[-1], str) and not items[-1].strip():
            items.pop()
        if items and isinstance(items[-1], str):
            items[-1] = items[-1].rstrip()
        if items and isinstance(items[-1], dict) and 't' in items[-1] and set(items[-1]) == {'t', 'y'}:
            items[-1]['t'] = items[-1]['t'].rstrip()
        if items and isinstance(items[0], str):
            items[0] = items[0].lstrip()
        items = [i for i in items if i != '']
        return items if plain_spans(items).strip() or any(isinstance(i, dict) and 'g' in i for i in items) else []


SUPERSCRIPT = str.maketrans('0123456789', '⁰¹²³⁴⁵⁶⁷⁸⁹')
SUBSCRIPT = str.maketrans('0123456789', '₀₁₂₃₄₅₆₇₈₉')


def plain_spans(spans, citations=False):
    """A paragraph's words as plain text: a citation as its date ("[Refs 4th c.BC+]"), or in full
    with `citations`; a picture of another script as its name in angle brackets."""
    out = []
    for s in spans or []:
        if isinstance(s, str):
            out.append(s)
        elif 'r' in s:
            out.append(s['r'])
        elif 'k' in s:
            out.append(s['k'])
        elif 'c' in s:
            out.append(f"[{plain_spans(s['n'])}]" if citations else f"[{s['c']}]")
        elif 'g' in s:
            out.append(f"⟨{s.get('a') or 'another script'}⟩")
        elif 'w' in s:
            out.append(s['w'])
        elif 't' in s:
            words = s['t']
            if s.get('y') == 'sup' and words.isdigit():
                words = words.translate(SUPERSCRIPT)
            elif s.get('y') == 'sub' and words.isdigit():
                words = words.translate(SUBSCRIPT)
            elif s.get('y') in ('sup', 'sub'):
                words = ' ' + words if out and not out[-1].endswith(' ') else words
            out.append(words)
    return ''.join(out)


def plain_blocks(blocks, citations=False):
    """An entry as plain text: a line a paragraph, indented two spaces a level, tables a row a
    line with " | " between cells."""
    lines = []
    for b in blocks or []:
        pad = '  ' * int(b.get('l') or 0)
        kind = b.get('t')
        if kind == 'hr':
            lines.append('—')
        elif kind == 'tb':
            caption = plain_spans(b.get('c'), citations)
            if caption:
                lines.append(pad + caption)
            for row in b.get('rows') or []:
                lines.append(pad + ' | '.join(plain_spans(c.get('s'), citations) for c in row))
        elif kind == 'li':
            lines.append(pad + (b.get('m') or '•') + ' ' + plain_spans(b.get('s'), citations))
        elif kind == 'note':
            lines.append(pad + (b.get('k') or 'Note') + ': ' + plain_spans(b.get('s'), citations))
        else:
            lines.append(pad + plain_spans(b.get('s'), citations))
    return '\n'.join(lines)


def refs_in(blocks):
    """Every Scripture reference in an entry's blocks, in order: (book, start, finish)."""
    found = []

    def walk(spans):
        for s in spans or []:
            if isinstance(s, dict):
                if 'r' in s and s.get('b'):
                    found.append((s['b'], s['s'], s['f']))
                if 'n' in s:
                    walk(s['n'])

    for b in blocks or []:
        walk(b.get('s'))
        walk(b.get('c'))
        for row in b.get('rows') or []:
            for cell in row:
                walk(cell.get('s'))
    return found


def compress(blocks):
    return zlib.compress(json.dumps(blocks, ensure_ascii=False, separators=(',', ':')).encode(), 6)


def decompress(body):
    return json.loads(zlib.decompress(body)) if body else []


def bare(word):
    """A headword for matching: Hebrew without its vowels and accents, Greek without its accents
    and breathings, lower case, final sigma as σ; a numeral before it ("II.") left out."""
    word = re.sub(r'^\s*[IVX]+\.\s*', '', word or '')
    word = unicodedata.normalize('NFD', word)
    word = ''.join(c for c in word if not unicodedata.combining(c) and c not in '־׀׃ֽֿ')
    word = re.sub(r'[\s\-·,.;:()\[\]’\'"]+', '', word).lower().replace('ς', 'σ')
    return unicodedata.normalize('NFC', word)


# ---------------------------------------------------------------- storing


def create(db):
    db.executescript(SCHEMA)


def store(db, source, key, title, blocks, *, lemma='', language='', sort=0, parent=None, strongs=(), unfinished=0):
    """One entry with its blocks, its plain words, its references and its Strong's numbers (in
    the order given, the first the most fitting)."""
    refs = list(dict.fromkeys(refs_in(blocks)))
    cur = db.execute('INSERT INTO language_entries(source,key,title,lemma,bare,language,sort,parent,text,body,refs,unfinished) '
                     'VALUES(?,?,?,?,?,?,?,?,?,?,?,?)',
                     (source, key, title, lemma, bare(lemma or title), language, sort, parent, plain_blocks(blocks),
                      compress(blocks), len(refs), unfinished))
    entry = cur.lastrowid
    db.executemany('INSERT INTO language_refs VALUES(?,?,?,?)', [(entry, *r) for r in refs])
    db.executemany('INSERT INTO language_strongs VALUES(?,?,?)', [(entry, s, n) for n, s in enumerate(dict.fromkeys(strongs))])
    return entry


def load(db, folder, log, hebrew):
    """BDB, LSJ and the grammars, from whatever of them the folder holds; the number of works loaded."""
    from server import grammars, lexicons
    create(db)
    count = lexicons.load(db, Path(folder), log, hebrew)
    count += grammars.load(db, Path(folder), log, hebrew)
    db.executescript(INDEXES)
    return count


# ---------------------------------------------------------------- the grammar a parsing names

# Each grammatical term in STEPBible's codes, as the article explaining it (the grammars' own file
# names). Hebrew and Aramaic codes are the Open Scriptures Hebrew Bible's (TAHOT), Greek Robinson's
# (TAGNT); native's Model/LanguageTools.swift reads them the same way (keep the two in step).
HEBREW_STEMS = {
    'q': 'qal', 'N': 'niphal', 'p': 'piel', 'P': 'pual', 'h': 'hiphil', 'H': 'hophal', 't': 'hithpael', 'o': 'polel',
    'O': 'polal', 'r': 'hithpolel', 'm': 'poel', 'M': 'poal', 'k': 'palel', 'K': 'pulal', 'Q': 'qal_passive', 'l': 'pilpel',
    'L': 'polpal', 'f': 'hithpalpel', 'D': 'nithpael', 'j': 'pealal', 'i': 'pilel', 'u': 'hothpaal', 'c': 'tiphil',
    'v': 'hishtaphel', 'w': 'nithpalel', 'y': 'nithpoel', 'z': 'hithpoel',
}
ARAMAIC_STEMS = {
    'q': 'peal', 'Q': 'peil', 'u': 'hithpeel', 'p': 'pael', 'P': 'ithpaal', 'M': 'hithpaal', 'a': 'aphel', 'h': 'haphel',
    's': 'saphel', 'e': 'shaphel', 'H': 'hophal', 'i': 'ithpeel', 't': 'hishtaphel', 'v': 'ishtaphel', 'w': 'hithaphel',
    'o': 'polel', 'z': 'ithpoel', 'r': 'hithpolel', 'f': 'hithpalpel', 'b': 'hephal', 'c': 'tiphel', 'm': 'poel',
    'l': 'palpel', 'L': 'ithpalpel', 'O': 'ithpolel', 'G': 'ittaphal',
}
HEBREW_FORMS = {
    'p': ('verb_perfect', 'perfect'), 'q': ('verb_sequential_perfect', 'sequential perfect'),
    'i': ('verb_imperfect', 'imperfect'), 'w': ('verb_sequential_imperfect', 'sequential imperfect'),
    'u': ('verb_imperfect', 'imperfect'), 'h': ('verb_cohortative', 'cohortative'), 'j': ('verb_jussive', 'jussive'),
    'v': ('verb_imperative', 'imperative'), 'r': ('participle_active', 'active participle'),
    's': ('participle_passive', 'passive participle'), 'a': ('infinitive_absolute', 'infinitive absolute'),
    'c': ('infinitive_construct', 'infinitive construct'),
}
# The Aramaic grammar has one article on the infinitive.
ARAMAIC_FORMS = {**HEBREW_FORMS, 'a': ('infinitive', 'infinitive'), 'c': ('infinitive', 'infinitive')}
PERSONS = {'1': ('person_first', 'first person'), '2': ('person_second', 'second person'), '3': ('person_third', 'third person')}
HEBREW_GENDERS = {'m': ('gender_masculine', 'masculine'), 'f': ('gender_feminine', 'feminine'),
                  'b': ('gender_both', 'both genders'), 'c': ('gender_common', 'common gender')}
HEBREW_NUMBERS = {'s': ('number_singular', 'singular'), 'p': ('number_plural', 'plural'), 'd': ('number_dual', 'dual')}
STATES = {'a': ('state_absolute', 'absolute state'), 'c': ('state_construct', 'construct state'),
          'd': ('state_determined', 'determined state')}
HEBREW_PARTS = {
    'C': ('conjunction', 'conjunction'), 'D': ('adverb', 'adverb'), 'R': ('preposition', 'preposition'),
    'Nc': ('noun_common', 'common noun'), 'Ng': ('noun_gentilic', 'gentilic noun'), 'Nt': ('noun', 'noun'),
    'Np': ('noun_proper_name', 'proper name'), 'Aa': ('adjective', 'adjective'),
    'Ac': ('adjective_cardinal_number', 'cardinal number'), 'Ag': ('adjective_gentilic', 'gentilic adjective'),
    'Ao': ('adjective_ordinal_number', 'ordinal number'), 'Pd': ('pronoun_demonstrative', 'demonstrative pronoun'),
    'Pf': ('pronoun_indefinite', 'indefinite pronoun'), 'Pi': ('pronoun_interrogative', 'interrogative pronoun'),
    'Pp': ('pronoun_personal', 'personal pronoun'), 'Pr': ('pronoun_relative', 'relative pronoun'),
    'Sd': ('suffix_directional_he', 'directional he'), 'Sh': ('suffix_paragogic_he', 'paragogic he'),
    'Sn': ('suffix_paragogic_nun', 'paragogic nun'), 'Sp': ('suffix_pronominal', 'pronominal suffix'),
    'Ta': ('particle_affirmation', 'particle of affirmation'), 'Td': ('particle_definite_article', 'definite article'),
    'Te': ('particle_exhortation', 'particle of exhortation'), 'Ti': ('particle_interrogative', 'interrogative particle'),
    'Tj': ('particle_interjection', 'interjection'), 'Tm': ('particle_demonstrative', 'demonstrative particle'),
    'Tn': ('particle_negative', 'negative particle'), 'To': ('particle_direct_object_marker', 'direct object marker'),
    'Tr': ('particle_relative', 'relative particle'), 'Tc': ('particle', 'particle'),
}
GREEK_PARTS = {
    'N': ('noun', 'noun'), 'A': ('adjective', 'adjective'), 'T': ('determiner_article', 'article'), 'V': ('verb', 'verb'),
    'P': ('pronoun_personal', 'personal pronoun'), 'R': ('pronoun_relative', 'relative pronoun'),
    'C': ('pronoun_reciprocal', 'reciprocal pronoun'), 'D': ('pronoun_demonstrative', 'demonstrative pronoun'),
    'K': ('adverb_correlative', 'correlative'), 'I': ('pronoun_interrogative', 'interrogative pronoun'),
    'X': ('pronoun_indefinite', 'indefinite pronoun'), 'Q': ('interrogative', 'correlative or interrogative'),
    'F': ('pronoun_reflexive', 'reflexive pronoun'), 'S': ('determiner_possessive', 'possessive'),
    'ADV': ('adverb', 'adverb'), 'CONJ': ('conjunction', 'conjunction'), 'COND': ('cond', 'conditional'),
    'PRT': ('particle', 'particle'), 'PREP': ('preposition', 'preposition'), 'INJ': ('interjection', 'interjection'),
    'ARAM': ('particle_foreign', 'Aramaic word'), 'HEB': ('particle_foreign', 'Hebrew word'),
}
GREEK_TENSES = {'P': ('tense_present', 'present'), 'I': ('tense_imperfect', 'imperfect'), 'F': ('tense_future', 'future'),
                'A': ('tense_aorist', 'aorist'), 'R': ('tense_perfect', 'perfect'), 'L': ('tense_pluperfect', 'pluperfect')}
GREEK_VOICES = {'A': [('voice_active', 'active')], 'M': [('voice_middle', 'middle')], 'P': [('voice_passive', 'passive')],
                'E': [('voice_middle', 'middle'), ('voice_passive', 'passive')], 'D': [('voice_middle', 'middle')],
                'O': [('voice_passive', 'passive')], 'N': [('voice_middle', 'middle'), ('voice_passive', 'passive')],
                'Q': [('voice_active', 'active')]}
GREEK_MOODS = {'I': ('mood_indicative', 'indicative'), 'S': ('mood_subjunctive', 'subjunctive'), 'O': ('mood_optative', 'optative'),
               'M': ('mood_imperative', 'imperative'), 'N': ('mood_infinitive', 'infinitive'), 'P': ('mood_participle', 'participle'),
               'R': ('mood_participle', 'participle')}
GREEK_CASES = {'N': ('case_nominative', 'nominative'), 'G': ('case_genitive', 'genitive'), 'D': ('case_dative', 'dative'),
               'A': ('case_accusative', 'accusative'), 'V': ('case_vocative', 'vocative')}
GREEK_NUMBERS = {'S': ('number_singular', 'singular'), 'P': ('number_plural', 'plural')}
GREEK_GENDERS = {'M': ('gender_masculine', 'masculine'), 'F': ('gender_feminine', 'feminine'), 'N': ('gender_neuter', 'neuter')}
GREEK_SUFFIXES = {'C': ('comparative', 'comparative'), 'S': ('superlative', 'superlative'), 'N': ('negative', 'negative'),
                  'I': ('interrogative', 'interrogative'), 'ATT': ('attic', 'Attic form'), 'K': ('crasis', 'crasis'),
                  'PRI': ('proper_noun_indeclinable', 'proper name, indeclinable'),
                  'NUI': ('numeral_indeclinable', 'numeral, indeclinable')}


def _hebrew_part(code, aramaic):
    out = []
    kind, sub = code[:1], code[1:2]
    if kind == 'V':
        stem = (ARAMAIC_STEMS if aramaic else HEBREW_STEMS).get(sub)
        if stem:
            out.append((f'stem_{stem}', stem.replace('_', ' ').capitalize()))
        form = (ARAMAIC_FORMS if aramaic else HEBREW_FORMS).get(code[2:3])
        if form:
            out.append(form)
        rest = code[3:]
    elif kind in ('C', 'D'):
        return [HEBREW_PARTS[kind]]
    elif kind == 'R':
        return [('preposition_definite_article', 'preposition with the article') if sub == 'd' else HEBREW_PARTS['R']]
    elif kind == 'T' and sub == 'a' and aramaic:
        return [('state_determined', 'determined state')]
    elif kind + sub in HEBREW_PARTS:
        out.append(HEBREW_PARTS[kind + sub])
        rest = code[2:] if kind != 'N' or sub != 'p' else ''
        if kind == 'T':
            return out
    else:
        return out
    i = 0
    for table in (PERSONS, HEBREW_GENDERS, HEBREW_NUMBERS, STATES):
        if i < len(rest) and rest[i] in table:
            out.append(table[rest[i]])
            i += 1
    return out


def _greek_part(code):
    parts = code.split('-')
    head, rest = parts[0], parts[1:]
    out = [GREEK_PARTS[head]] if head in GREEK_PARTS else []
    if not out:
        return out
    tail = rest
    if head == 'V' and rest and re.fullmatch(r'2?[A-Z]{3}', rest[0]):
        t, v, m = rest[0][-3], rest[0][-2], rest[0][-1]
        out = [x for x in (GREEK_TENSES.get(t),) if x] + GREEK_VOICES.get(v, []) + [x for x in (GREEK_MOODS.get(m),) if x]
        tail = rest[1:]
        if tail and re.fullmatch(r'[123][SP]', tail[0]):
            out += [PERSONS[tail[0][0]], GREEK_NUMBERS[tail[0][1]]]
            tail = tail[1:]
        elif tail and re.fullmatch(r'[NGDAV][SP][MFN]', tail[0]):
            out += [GREEK_CASES[tail[0][0]], GREEK_NUMBERS[tail[0][1]], GREEK_GENDERS[tail[0][2]]]
            tail = tail[1:]
    elif rest and rest[0] in GREEK_SUFFIXES and rest[0] in ('PRI', 'NUI'):
        out = [GREEK_SUFFIXES[rest[0]]]
        tail = rest[1:]
    elif rest:
        m = re.fullmatch(r'([123]?)([SP]?)([NGDAV])([SP])([MFN]?)', rest[0])
        if m:
            if m[1]:
                out.append(PERSONS[m[1]])
            out += [GREEK_CASES[m[3]], GREEK_NUMBERS[m[4]]]
            if m[5]:
                out.append(GREEK_GENDERS[m[5]])
            tail = rest[1:]
    for suffix in tail:
        if suffix in GREEK_SUFFIXES:
            out.append(GREEK_SUFFIXES[suffix])
    return out


def grammar_terms(code):
    """The grammar articles a STEPBible parsing names, in its order: [(grammar, article key, term)].
    "HVqp3ms" -> Qal, perfect, third person, masculine, singular in the Hebrew grammar; an "A"
    code the Aramaic grammar's; a Robinson code ("V-AAP-NPM") the Greek grammar's."""
    code = (code or '').strip()
    if not code:
        return []
    if '-' not in code and code not in GREEK_PARTS and code[0] in 'HA' and len(code) > 1:
        aramaic = code[0] == 'A'
        source = 'uag' if aramaic else 'uhg'
        out = []
        for word in code[1:].split('//'):
            for part in word.split('/'):
                if part:
                    out += [(source, k, label) for k, label in _hebrew_part(part, aramaic)]
        return list(dict.fromkeys(out))
    out = []
    for part in code.split(' + '):
        part = re.sub(r'^G\d+[A-Z]?=', '', part.strip())
        out += [('ugg', k, label) for k, label in _greek_part(part)]
    return list(dict.fromkeys(out))


# ---------------------------------------------------------------- reading (wol, MCP)


def connect(home):
    from server import library
    db = library.connect(home)
    return db


def has_tables(db):
    return db.execute("SELECT 1 FROM sqlite_master WHERE name='language_entries'").fetchone() is not None


def source_rows(db, kind=None):
    rows = db.execute('SELECT id,kind,name,short,licence FROM sources' + (' WHERE kind=?' if kind else '') + ' ORDER BY ord',
                      (kind,) if kind else ()).fetchall()
    return {r['id']: dict(r) for r in rows}


def abbreviations(db, source):
    """A work's abbreviations as (pattern, {abbr: meaning}): its spellings, longest first, standing
    alone (no letter or digit before, no letter after; a single letter with no stop beside it)."""
    if not db.execute("SELECT 1 FROM sqlite_master WHERE name='language_abbreviations'").fetchone():
        return None
    meanings = dict(db.execute('SELECT abbr,meaning FROM language_abbreviations WHERE source=? ORDER BY ord', (source,)).fetchall())
    if not meanings:
        return None
    alternatives = sorted(meanings, key=len, reverse=True)
    pattern = re.compile(r'(?<![\w.])(' + '|'.join(re.escape(a) for a in alternatives) + r')(?![^\W\d_])')
    return pattern, meanings


def abbreviations_in(text, found):
    """The abbreviations a text uses, in the order they first appear: [[abbr, meaning], ...]."""
    if not found:
        return []
    pattern, meanings = found
    out = []
    for m in pattern.finditer(text):
        a = m[1]
        if len(a) == 1 and m.end() < len(text) and text[m.end()] == '.':
            continue  # an initial ("J. Wellhausen"), not the Jehovist
        if a not in (x[0] for x in out):
            out.append([a, meanings[a]])
    return out


def entry_dict(db, row, citations=False, sources=None):
    blocks = decompress(row['body'])
    source = (sources or source_rows(db)).get(row['source'], {})
    strongs = [r[0] for r in db.execute('SELECT strong FROM language_strongs WHERE entry=? ORDER BY rank', (row['id'],))]
    text = plain_blocks(blocks, citations=citations)
    out = dict(id=row['id'], source=row['source'], work=source.get('name', row['source']), key=row['key'], title=row['title'],
               language=row['language'], strongs=strongs, unfinished=bool(row['unfinished']),
               text=text, cites=row['refs'],
               attribution=f"{source.get('name', '')}: {source.get('licence', '')}.")
    # BDB's own list of abbreviations, for the ones this entry uses (server/lexicons.py).
    used = abbreviations_in(text, abbreviations(db, row['source']))
    if used:
        out['abbreviations'] = used
    return out


def strong_key(value):
    """`G25`, `g0025`, `H1254A` -> ('G0025', None) or ('H1254', 'H1254A'): the bare number and the
    extended one when given; None when it isn't a Strong's number."""
    m = re.fullmatch(r'\s*([GHgh])0*(\d{1,5})([A-Za-z]?)\s*', value or '')
    if not m:
        return None
    number = f'{m[1].upper()}{int(m[2]):04d}'
    return number, number + m[3].upper() if m[3] else None


def lexicon_entries(db, value, sources=LEXICONS):
    """BDB and LSJ entries for a Strong's number (an extended one, H1254A, first by its own
    mapping) or a headword (with or without its vowels or accents)."""
    if not has_tables(db):
        return []
    marks = ','.join('?' * len(sources))
    key = strong_key(value)
    rows = []
    if key:
        number, extended = key
        if extended:
            rows = db.execute(f'''SELECT e.* FROM language_strongs s JOIN language_entries e ON e.id=s.entry
                WHERE s.strong=? AND e.source IN ({marks}) ORDER BY e.source, s.rank, e.sort''', (extended, *sources)).fetchall()
        if not rows:
            rows = db.execute(f'''SELECT e.* FROM language_strongs s JOIN language_entries e ON e.id=s.entry
                WHERE s.strong=? AND e.source IN ({marks}) ORDER BY e.source, s.rank, e.sort''', (number, *sources)).fetchall()
    else:
        rows = db.execute(f'SELECT * FROM language_entries WHERE bare=? AND source IN ({marks}) ORDER BY source, sort',
                          (bare(value), *sources)).fetchall()
    seen, out = set(), []
    for r in rows:
        if r['id'] not in seen:
            seen.add(r['id'])
            out.append(r)
    return out


def lexicon(db, home, value, citations=False):
    """Every lexicon the app has on a word: STEPBible's brief entry (abridged BDB or Abbott-Smith),
    the Middle Liddell and Dodson, the unabridged BDB and the full LSJ."""
    from server import wordstudy
    found = dict(query=value, brief=None, lexicons=[], entries=[])
    key = strong_key(value)
    words_db = wordstudy.database(home)
    if key and words_db.exists():
        w = sqlite3.connect(f'file:{words_db}?mode=ro', uri=True)
        w.row_factory = sqlite3.Row
        try:
            number, extended = key
            row = w.execute('SELECT * FROM lexicon WHERE strong IN (?,?) ORDER BY strong=? DESC LIMIT 1',
                            (extended or number, number, extended or number)).fetchone() \
                or w.execute("SELECT * FROM lexicon WHERE strong GLOB ? || '[A-Z]' LIMIT 1", (number,)).fetchone()
            if row:
                found['brief'] = dict(strong=row['strong'], lemma=row['lemma'], translit=row['translit'], gloss=row['gloss'],
                                      definition=row['definition'], work='STEPBible ' + ('TBESH (abridged BDB)' if number[0] == 'H'
                                                                                         else 'TBESG (Abbott-Smith)'))
        finally:
            w.close()
    sources = source_rows(db)
    if key and db.execute("SELECT 1 FROM sqlite_master WHERE name='lexicon'").fetchone():
        for r in db.execute('SELECT source,headword,text FROM lexicon WHERE strong=? ORDER BY source DESC', (key[0],)):
            found['lexicons'].append(dict(work=sources.get(r['source'], {}).get('name', r['source']), headword=r['headword'],
                                          text=r['text']))
    found['entries'] = [entry_dict(db, r, citations, sources) for r in lexicon_entries(db, value)]
    return found


def grammar_entries(db, value, source=None):
    """Grammar articles by key (verb_perfect), by a parsing code (HVqp3ms, V-AAP-NPM), or by words
    in their title then their text."""
    if not has_tables(db):
        return []
    grammars = (source,) if source else GRAMMARS
    marks = ','.join('?' * len(grammars))
    value = (value or '').strip()
    by_key = db.execute(f'SELECT * FROM language_entries WHERE key=? AND source IN ({marks}) ORDER BY source',
                        (value.lower().replace(' ', '_'), *grammars)).fetchall()
    if by_key:
        return by_key
    terms = [t for t in grammar_terms(value) if t[0] in grammars] if ' ' not in value else []
    if terms:
        rows = []
        for source_id, key, _ in terms:
            rows += db.execute('SELECT * FROM language_entries WHERE source=? AND key=?', (source_id, key)).fetchall()
        if rows:
            return rows
    words = [w for w in re.findall(r'\w+', value.lower()) if len(w) > 1]
    if not words:
        return []
    every = db.execute(f'SELECT * FROM language_entries WHERE source IN ({marks}) ORDER BY source, sort', grammars).fetchall()

    def titled(word):
        return [r for r in every if re.search(rf'\b{re.escape(word)}\b', r['title'].lower())]

    rows = [r for r in every if all(re.search(rf'\b{re.escape(w)}\b', r['title'].lower()) for w in words)]
    if rows:
        return rows
    # "Qal perfect 3ms", "aorist participle": each term's article, in the order given, from the
    # grammar naming the most of them (Qal is Hebrew, aorist Greek).
    found = []
    for w in words:
        if re.fullmatch(r'[123][mfcb][spd]', w):
            keys = [PERSONS[w[0]][0], HEBREW_GENDERS[w[1]][0], HEBREW_NUMBERS[w[2]][0]]
            found.append([r for k in keys for r in every if r['key'] == k and r['source'] != 'ugg'])
        else:
            found.append(titled(w))
    score = {g: sum(1 for rows in found if any(r['source'] == g for r in rows)) for g in grammars}
    best = max(score.values(), default=0)
    if best:
        chosen = next(g for g in ('uhg', 'ugg', 'uag') if g in score and score[g] == best)
        rows = [r for rows in found for r in rows if r['source'] == chosen]
        return list({r['id']: r for r in rows}.values())
    like = ' AND '.join('LOWER(text) LIKE ?' for _ in words)
    return db.execute(f'SELECT * FROM language_entries WHERE source IN ({marks}) AND {like} ORDER BY source, sort LIMIT 12',
                      (*grammars, *[f'%{w}%' for w in words])).fetchall()


def grammar_contents(db, source):
    return [dict(key=r['key'], title=r['title'], parent=r['parent'], unfinished=bool(r['unfinished']))
            for r in db.execute('SELECT key,title,parent,unfinished FROM language_entries WHERE source=? ORDER BY sort', (source,))]


# ---------------------------------------------------------------- loading into a built library


def refresh(home, folder, log=print):
    """Puts BDB, LSJ and the grammars into an existing library.sqlite3 (in place of any loaded
    before), without building the whole library again; `server.library` loads them with the rest."""
    from server import library
    path = library.database(home)
    if not path.exists():
        raise SystemExit(f'{path} is not built yet: run python3 -m server.library FOLDER')
    from server.ref_lock import reference_db_lock
    with reference_db_lock(path, blocking=True):
        db = sqlite3.connect(path)
        try:
            db.execute('BEGIN')
            for table in ('language_entries', 'language_strongs', 'language_refs', 'language_images', 'language_abbreviations'):
                db.execute(f'DROP TABLE IF EXISTS {table}')
            db.execute(f"DELETE FROM sources WHERE id IN ({','.join('?' * (len(LEXICONS) + len(GRAMMARS)))})", (*LEXICONS, *GRAMMARS))
            count = load(db, folder, log, library.hebrew_numbering(Path(folder)))
            db.commit()
        finally:
            db.close()
    return count


def main(argv=None):
    import argparse
    import os
    from server.store import DEFAULT_HOME
    parser = argparse.ArgumentParser(description='Load BDB, the full LSJ and the grammars into the built open library.')
    parser.add_argument('folder', type=Path, help='the folder server.opendata downloaded to')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    refresh(home, args.folder.expanduser(), lambda line: print(line, flush=True))
    return 0


if __name__ == '__main__':
    raise SystemExit(main())
