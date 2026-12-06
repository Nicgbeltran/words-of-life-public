"""Searching the Greek and Hebrew themselves (Logos's morph search; Bible Word Study's "every use").

A query names a word, its parsing, the books, or several of them together:

    G25 / G0025 / H2617 / H2617A      a Strong's number (a plain one takes in all its meanings)
    ἀγαπάω / חסד                      a word in Greek or Hebrew letters (accents, breathings and
                                       vowel points aside): its dictionary form, else a form in the text
    agapao / chesed / lemma:agapao     a word spelled in Latin letters (STEPBible's transliteration)
    V-AAM / HVqp / morph:N-GSF         a parsing code (Robinson's for Greek, the OSHB's for Hebrew)
    aorist imperative / qal perfect    a parsing in words (aor, impv, ptc… too; plurals are fine)
    in John / in Rom-Gal / in NT       where: a book, a range, OT, NT, the Gospels, Paul, the Prophets…
    G25 aorist imperative in John      all of them (every condition must hold)
    agapao or phileo                   either word

Reading a query is pure (`parse`) and the Mac and iPad apps read it the same way
(native/WordsOfLife/Model/OriginalSearch.swift): tests/original-search-cases.json holds made-up
queries and what both must make of them. `search` runs a parsed query on wordstudy.sqlite3 (read
only) and gives the hits, their counts by book, the forms and the dictionary words found, and the
NASB95 words linked to each hit (nasb_align.sqlite3, decision 94) where the verse's text is the one
the links were made for.
"""
import json
import re
import sqlite3
import unicodedata
from pathlib import Path

from server.filters import BOOK_GROUPS
from server.references import find_book, normalize as normalize_reference
from server.wordstudy import BOOKS

OT, NT = BOOKS[:39], BOOKS[39:]
LANGUAGE = {'G': 'Greek', 'H': 'Hebrew'}

# ---- the vocabulary of parsing words ----

GREEK_POS = ['P', 'R', 'C', 'D', 'K', 'I', 'X', 'Q', 'F', 'S']
GREEK_HEADS = {'V', 'N', 'A', 'T', 'P', 'R', 'C', 'D', 'K', 'I', 'X', 'Q', 'F', 'S', 'ADV', 'CONJ', 'COND', 'PRT', 'PREP',
               'INJ', 'ARAM', 'HEB'}
GREEK_WORD_HEADS = {'ADV', 'CONJ', 'COND', 'PRT', 'PREP', 'INJ', 'ARAM', 'HEB'}
GREEK_INDECLINABLE = {'PRI', 'NUI', 'LI', 'OI'}
GREEK_SUFFIXES = {'C', 'S', 'N', 'I', 'T', 'P', 'L', 'PG', 'LG', 'ATT', 'ARAM', 'HEB', 'K', 'ABB', 'LI'}
PROPER = ['P', 'L', 'T', 'PG', 'LG', 'PRI']

HEBREW_STEMS = {'q': 'qal', 'N': 'niphal', 'p': 'piel', 'P': 'pual', 'h': 'hiphil', 'H': 'hophal', 't': 'hithpael',
                'o': 'polel', 'O': 'polal', 'r': 'hithpolel', 'm': 'poel', 'M': 'poal', 'k': 'palel', 'K': 'pulal',
                'Q': 'qal passive', 'l': 'pilpel', 'L': 'polpal', 'f': 'hithpalpel', 'D': 'nithpael', 'j': 'pealal',
                'i': 'pilel', 'u': 'hothpaal', 'c': 'tiphil', 'v': 'hishtaphel', 'w': 'nithpalel', 'y': 'nithpoel',
                'z': 'hithpoel'}
ARAMAIC_STEMS = {'q': 'peal', 'Q': 'peil', 'u': 'hithpeel', 'p': 'pael', 'P': 'ithpaal', 'M': 'hithpaal', 'a': 'aphel',
                 'h': 'haphel', 's': 'saphel', 'e': 'shaphel', 'H': 'hophal', 'i': 'ithpeel', 't': 'hishtaphel',
                 'v': 'ishtaphel', 'w': 'hithaphel', 'o': 'polel', 'z': 'ithpoel', 'r': 'hithpolel', 'f': 'hithpalpel',
                 'b': 'hephal', 'c': 'tiphel', 'm': 'poel', 'l': 'palpel', 'L': 'ithpalpel', 'O': 'ithpolel', 'G': 'ittaphal'}
HEBREW_FORMS = set('pqiwuhjvrsac')
HEBREW_KINDS = {'N': set('cgtp'), 'A': set('acgo'), 'P': set('dfipr'), 'S': set('dhnp'), 'T': set('acdeijmnor')}
PROPER_KINDS = set('mflt')


def _vocabulary():
    v = {}

    def add(names, greek=None, hebrew=None):
        for name in names.split('|'):
            v[name] = (greek, hebrew)

    add('verb', {'pos': ['V']}, {'kind': ['V']})
    add('noun', {'pos': ['N']}, {'kind': ['N']})
    add('proper noun|proper name|name', {'pos': ['N'], 'suffix': PROPER}, {'kind': ['Np']})
    add('adjective|adj', {'pos': ['A']}, {'kind': ['A']})
    add('article|art', {'pos': ['T']}, {'kind': ['Td']})
    add('pronoun|pron', {'pos': GREEK_POS}, {'kind': ['P']})
    add('personal pronoun', {'pos': ['P']}, {'kind': ['Pp']})
    add('relative pronoun|relative', {'pos': ['R']}, {'kind': ['Pr', 'Tr']})
    add('demonstrative pronoun|demonstrative', {'pos': ['D']}, {'kind': ['Pd', 'Tm']})
    add('interrogative pronoun|interrogative', {'pos': ['I']}, {'kind': ['Pi', 'Ti']})
    add('reflexive pronoun|reflexive', {'pos': ['F']})
    add('possessive pronoun|possessive', {'pos': ['S']})
    add('preposition|prep', {'pos': ['PREP']}, {'kind': ['R']})
    add('conjunction|conj', {'pos': ['CONJ']}, {'kind': ['C', 'c']})
    add('adverb|adv', {'pos': ['ADV']}, {'kind': ['D']})
    add('particle', {'pos': ['PRT']}, {'kind': ['T']})
    add('interjection', {'pos': ['INJ']}, {'kind': ['Tj']})
    add('negative', {'suffix': ['N']}, {'kind': ['Tn']})
    add('conditional', {'pos': ['COND']})
    add('suffix|pronominal suffix', None, {'kind': ['Sp']})
    add('object marker|direct object marker', None, {'kind': ['To']})
    add('present|pres', {'tense': ['P']})
    add('imperfect|impf', {'tense': ['I']}, {'form': ['i', 'u', 'w']})
    add('future|fut', {'tense': ['F']})
    add('aorist|aor', {'tense': ['A']})
    add('second aorist|2aor', {'tense': ['A'], 'second': ['Y']})
    add('perfect|perf', {'tense': ['R']}, {'form': ['p', 'q']})
    add('pluperfect|plupf', {'tense': ['L']})
    add('active|act', {'voice': ['A', 'Q']})
    add('middle|mid', {'voice': ['D', 'E', 'M', 'N']})
    add('passive|pass', {'voice': ['E', 'N', 'O', 'P']})
    add('middle or passive', {'voice': ['E', 'N']})
    add('deponent', {'voice': ['D', 'N', 'O']})
    add('middle deponent', {'voice': ['D']})
    add('passive deponent', {'voice': ['O']})
    add('indicative|ind', {'mood': ['I']})
    add('subjunctive|subj', {'mood': ['S']})
    add('optative|opt', {'mood': ['O']})
    add('imperative|impv|imper|imptv', {'mood': ['M']}, {'form': ['v']})
    add('infinitive|inf', {'mood': ['N']}, {'form': ['a', 'c']})
    add('participle|ptc|ptcp|part', {'mood': ['P', 'R']}, {'form': ['r', 's']})
    add('active participle', {'voice': ['A', 'Q'], 'mood': ['P', 'R']}, {'form': ['r']})
    add('passive participle', {'voice': ['E', 'N', 'O', 'P'], 'mood': ['P', 'R']}, {'form': ['s']})
    add('nominative|nom', {'case': ['N']})
    add('genitive|gen', {'case': ['G']})
    add('dative|dat', {'case': ['D']})
    add('accusative|acc', {'case': ['A']})
    add('vocative|voc', {'case': ['V']})
    add('singular|sg|sing', {'number': ['S']}, {'number': ['s']})
    add('plural|pl|plur', {'number': ['P']}, {'number': ['p']})
    add('dual', None, {'number': ['d']})
    add('masculine|masc', {'gender': ['M']}, {'gender': ['m']})
    add('feminine|fem', {'gender': ['F']}, {'gender': ['f']})
    add('neuter|neut', {'gender': ['N']})
    add('common', None, {'gender': ['b']})
    add('first person|first|1st|1st person', {'person': ['1']}, {'person': ['1']})
    add('second person|second|2nd|2nd person', {'person': ['2']}, {'person': ['2']})
    add('third person|third|3rd|3rd person', {'person': ['3']}, {'person': ['3']})
    add('qatal', None, {'form': ['p']})
    add('weqatal|consecutive perfect|sequential perfect', None, {'form': ['q']})
    add('yiqtol', None, {'form': ['i']})
    add('wayyiqtol|consecutive imperfect|sequential imperfect|preterite', None, {'form': ['w']})
    add('conjunctive imperfect', None, {'form': ['u']})
    add('cohortative|coh', None, {'form': ['h']})
    add('jussive|juss', None, {'form': ['j']})
    add('infinitive absolute|inf abs', None, {'form': ['a']})
    add('infinitive construct|inf cstr|inf constr', None, {'form': ['c']})
    add('absolute|abs', None, {'state': ['a']})
    add('construct|cstr', None, {'state': ['c']})
    add('determined|emphatic', None, {'state': ['d']})
    add('qal active participle', None, {'stem': ['H:q'], 'form': ['r']})
    add('qal passive participle', None, {'stem': ['H:q'], 'form': ['s']})
    stems = {}
    for letter, name in HEBREW_STEMS.items():
        stems.setdefault(name, []).append('H:' + letter)
    for letter, name in ARAMAIC_STEMS.items():
        stems.setdefault(name, []).append('A:' + letter)
    for name, values in stems.items():
        v[name] = (None, {'stem': sorted(values)})
    for alias, name in [('nifal', 'niphal'), ('hifil', 'hiphil'), ('hofal', 'hophal'), ('hitpael', 'hithpael')]:
        v[alias] = v[name]
    return v


VOCABULARY = _vocabulary()
ABBREVIATIONS = {'adj', 'art', 'pron', 'prep', 'conj', 'adv', 'pres', 'impf', 'fut', 'aor', '2aor', 'perf', 'plupf', 'act',
                 'mid', 'pass', 'ind', 'subj', 'opt', 'impv', 'imper', 'imptv', 'inf', 'ptc', 'ptcp', 'part', 'nom', 'gen',
                 'dat', 'acc', 'voc', 'sg', 'sing', 'pl', 'plur', 'masc', 'fem', 'neut', 'coh', 'juss', 'abs', 'cstr', '1st',
                 '2nd', '3rd'}
# The words a misspelling is compared with: whole words of six letters or more, not abbreviations,
# and of the stems only the seven most used, since dozens of real words lie one letter from a rare
# stem's name (kephale from hephal, shaphat from shaphel).
RARE_STEMS = (set(HEBREW_STEMS.values()) | set(ARAMAIC_STEMS.values())) - {'qal', 'niphal', 'piel', 'pual', 'hiphil', 'hophal',
                                                                          'hithpael'}
SPELLED = sorted(k for k in VOCABULARY if ' ' not in k and len(k) >= 6 and k not in ABBREVIATIONS and k not in RARE_STEMS)
FILLER = {'every', 'all', 'of', 'the', 'a', 'an', 'use', 'uses', 'form', 'forms', 'and', 'with', 'word', 'words'}
LONGEST = max(len(k.split(' ')) for k in VOCABULARY)

# ---- books and groups ----


def _groups():
    def group(name):
        return list(BOOK_GROUPS.get(name, []))
    g = {}

    def add(names, books):
        for name in names.split('|'):
            g[name] = books
    add('nt|new testament', NT)
    add('ot|old testament', OT)
    add('gospels|gospel|four gospels', group('Gospels'))
    add('synoptics|synoptic gospels|synoptic', ['Matthew', 'Mark', 'Luke'])
    add("paul|pauline|pauline epistles|pauline letters|paul's letters|paul's epistles|letters of paul|epistles of paul",
        group('Pauline Epistles'))
    add('general epistles|general letters|catholic epistles', group('General Epistles'))
    add('epistles|letters', group('Pauline Epistles') + group('General Epistles'))
    add('pentateuch|torah|law|books of moses|moses', group('Pentateuch'))
    add('historical books|history|histories', group('Historical Books'))
    add('wisdom|poetry|wisdom and poetry|wisdom & poetry|poetic books|wisdom literature', group('Wisdom & Poetry'))
    add('major prophets', group('Major Prophets'))
    add('minor prophets|the twelve|twelve', group('Minor Prophets'))
    add('prophets', group('Major Prophets') + group('Minor Prophets'))
    return g


GROUPS = _groups()
# Groups that are searched without "in" before them: none is also a word's spelling.
# ("Torah" and "Moses" are words too, searched as words; "in Torah" is the Pentateuch.)
BARE_GROUPS = {'nt', 'ot', 'new testament', 'old testament', 'gospels', 'synoptics', 'synoptic gospels', 'pentateuch',
               'pauline epistles', 'general epistles', 'major prophets', 'minor prophets', 'historical books', 'prophets'}
BOOK_LIST = [(b, 1) for b in BOOKS]
RANGE = re.compile(r'\s*(?:-|\bto\b|\bthrough\b|\bthru\b)\s*')

# ---- the messages, word for word as the apps give them ----

E_EMPTY = 'Type a Strong’s number (G25), a word (ἀγαπάω, agapao) or a parsing (aorist imperative).'
E_PARSING = 'I don’t know the parsing word “{0}”.'
E_SUGGEST = ' Did you mean “{0}”?'
E_CODE = 'I don’t know the parsing code “{0}”.'
E_SCOPE = 'I don’t know the book or group “{0}”.'
E_IN = '“{0}” needs a book or group after it, such as “in John” or “in NT”.'
E_PREFIX = '“{0}” needs something after it, such as “{0}{1}”.'
E_BACKWARDS = 'The range “{0}” runs backwards: {1} comes after {2}.'
E_BOTH = 'A word can’t be both “{0}” and “{1}”.'
E_LANGS = '“{0}” is Greek and “{1}” is Hebrew: no word is both.'
E_SCOPE_LANG = '“{0}” is {1}, and there’s no {1} in “{2}”.'
E_WORDS = 'Search one word at a time, or put “or” between them: “{0} or {1}”.'
E_OR = 'Put “or” between two words, such as “G25 or G5368”.'
E_BOOK = 'To search in a book, put “in” before it: “in {0}”.'


class QueryError(ValueError):
    pass


# ---- reading words ----

STRONG = re.compile(r'^([HG])0*(\d{1,4})([A-Z]?)$')
GREEK_CODE = re.compile(r'^[A-Z0-9]+(?:-[A-Z0-9]+)+$')
HEBREW_PREFIXED = re.compile(r'^[HA][A-Z][A-Za-z0-9/]*$')
HEBREW_BARE = re.compile(r'^[VNAPSRTCD][a-z0-9][A-Za-z0-9/]*$')
SHORTHAND = re.compile(r'^([123])([mfc]?)([sp])$')
LATIN = re.compile(r"^[A-Za-zÀ-ɏ][A-Za-zÀ-ɏ.'ʼʽ-]*$")


def strong(text):
    """A Strong's number in the words table's spelling (G0025, H2617A), or None."""
    m = STRONG.match(text.strip().upper())
    return f'{m[1]}{int(m[2]):04d}{m[3]}' if m else None


def script(text):
    """'G' for Greek letters, 'H' for Hebrew, or None."""
    for c in text:
        o = ord(c)
        if 0x0370 <= o <= 0x03FF or 0x1F00 <= o <= 0x1FFF:
            return 'G'
        if 0x0590 <= o <= 0x05FF or 0xFB1D <= o <= 0xFB4F:
            return 'H'
    return None


FINALS = str.maketrans({'ς': 'σ', 'ך': 'כ', 'ם': 'מ', 'ן': 'נ', 'ף': 'פ', 'ץ': 'צ'})


def fold(text):
    """A word without accents, breathings, vowel points or punctuation, in lower case, with final
    letters as the others (ἀγαπάω → αγαπαω, חֶ֫סֶד → חסד, agapaō → agapao, che.sed → chesed)."""
    kept = ''.join(c for c in unicodedata.normalize('NFD', text) if unicodedata.category(c) in ('Lu', 'Ll', 'Lt', 'Lo'))
    return kept.lower().translate(FINALS)


LOOSE = [('kh', 'h'), ('ch', 'h'), ('ph', 'f'), ('tz', 'ts'), ('q', 'k'), ('w', 'v'), ('v', 'b'), ('y', 'i')]


def loose(text):
    """A transliteration as loosely as two spellings of one word differ (hesed, chesed, khesed)."""
    t = fold(text)
    for a, b in LOOSE:
        t = t.replace(a, b)
    return re.sub(r'(.)\1+', r'\1', t)


def distance(a, b):
    row = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        previous, row[0] = row[0], i
        for j, cb in enumerate(b, 1):
            previous, row[j] = row[j], min(row[j] + 1, row[j - 1] + 1, previous + (ca != cb))
    return row[-1]


def suggestion(word):
    """The parsing word a misspelling most likely meant, or None."""
    w = word.lower()
    if len(w) < 5 or not w.isalpha():
        return None
    most = 1 if len(w) <= 7 else 2
    best = None
    for name in SPELLED:
        d = distance(w, name)
        if d > most:
            continue
        shared = next((i for i, (a, b) in enumerate(zip(w, name)) if a != b), min(len(w), len(name)))
        if shared < 3:  # a slip after the first letters (naphal, to fall, isn't niphal)
            continue
        key = (d, -shared, name)
        if best is None or key < best:
            best = key
    return best[2] if best else None


def tokenize(text):
    text = text.replace('’', "'").replace('‘', "'").replace('“', '"').replace('”', '"')
    out = []
    for piece in text.split():
        piece = piece.strip('"')
        trailing = []
        while piece and piece[-1] in ',.;!?':
            if piece[-1] == ',':
                trailing.append(',')
            piece = piece[:-1]
        if piece:
            out.append(piece)
        out.extend(trailing)
    return out


# ---- parsing codes ----

GREEK_VERB = re.compile(r'^(2?)([PIFARL])([AMPEDONQX]?)([ISOMNPR]?)$')
GREEK_PERSON = re.compile(r'^([123])([SP])$')
GREEK_CASE = re.compile(r'^([NGDAV])([SP])([MFN])$')
GREEK_CASES = re.compile(r'^([123]?)([SP]?)([NGDAV])([SP]?)([MFN]?)$')


def greek_part(code, strict):
    """One Robinson code's features, or None when `strict` and it isn't one."""
    parts = code.split('-')
    head = parts[0]
    if head not in GREEK_HEADS:
        return None
    f = {'pos': head, 'suffix': []}
    rest = parts[1:]
    if head == 'V' and rest:
        m = GREEK_VERB.match(rest[0])
        if not m:
            if strict:
                return None
        else:
            f['tense'], f['second'] = m[2], 'Y' if m[1] else 'N'
            if m[3]:
                f['voice'] = m[3]
            if m[4]:
                f['mood'] = m[4]
            rest = rest[1:]
            if rest and GREEK_PERSON.match(rest[0]):
                f['person'], f['number'] = rest[0][0], rest[0][1]
                rest = rest[1:]
            elif rest and GREEK_CASE.match(rest[0]):
                f['case'], f['number'], f['gender'] = rest[0][0], rest[0][1], rest[0][2]
                rest = rest[1:]
    elif rest and rest[0] in GREEK_INDECLINABLE:
        f['suffix'].append(rest[0])
        rest = rest[1:]
    elif head not in GREEK_WORD_HEADS and rest and GREEK_CASES.match(rest[0]):
        m = GREEK_CASES.match(rest[0])
        if m[1]:
            f['person'] = m[1]
        f['case'] = m[3]
        if m[4]:
            f['number'] = m[4]
        if m[5]:
            f['gender'] = m[5]
        rest = rest[1:]
    for s in rest:
        if s not in GREEK_SUFFIXES and strict:
            return None
        f['suffix'].append(s)
    return f


def greek_features(code):
    """Each part of a Greek word's code (a crasis has two: "CONJ + G1565=D-NSM")."""
    parts = [re.sub(r'^G\d+[A-Z]?=', '', p.strip()) for p in code.split(' + ')]
    return [f for f in (greek_part(p, False) for p in parts if p) if f]


def hebrew_rest(rest, f, strict):
    """Person, gender, number, state: "3ms", "fsa", "1cp"."""
    i = 0
    if i < len(rest) and rest[i] in '123':
        f['person'] = rest[i]
        i += 1
    if i < len(rest) and rest[i] in 'mfbc':
        f['gender'] = 'b' if rest[i] in 'bc' else rest[i]
        i += 1
    if i < len(rest) and rest[i] in 'spd':
        f['number'] = rest[i]
        i += 1
    if i < len(rest) and rest[i] in 'acd':
        f['state'] = rest[i]
        i += 1
    return i == len(rest) or not strict


def hebrew_segment(seg, dialects, strict):
    """One part of an OSHB code ("Vqp3ms", "Ncmsc", "Sp3ms") as features, or None when `strict` and
    it isn't one. `dialects` is the languages it may be: "H", "A" or both."""
    if not seg:
        return None
    kind = seg[0]
    f = {}
    if kind == 'V':
        if len(seg) < 2:
            return None if strict else {'kind': 'V'}
        stems = [d + ':' + seg[1] for d in dialects if seg[1] in (HEBREW_STEMS if d == 'H' else ARAMAIC_STEMS)]
        if not stems and strict:
            return None
        f = {'kind': 'V', 'stem': stems}
        if len(seg) > 2:
            if seg[2] not in HEBREW_FORMS:
                return None if strict else f
            f['form'] = seg[2]
            if not hebrew_rest(seg[3:], f, strict):
                return None
        return f
    if kind in HEBREW_KINDS:
        if len(seg) < 2 or seg[1] not in HEBREW_KINDS[kind]:
            return None if strict else {'kind': kind}
        code = kind + seg[1]
        rest = seg[2:]
        if kind == 'N' and seg[1] == 'p':
            if rest and rest[0] in PROPER_KINDS:
                code, rest = code + rest[0], rest[1:]
        f = {'kind': code}
        if kind == 'T':
            return f if not rest or not strict else None
        if not hebrew_rest(rest, f, strict):
            return None
        return f
    if kind == 'R':
        if seg[1:] == 'd':
            return {'kind': 'Rd'}
        return {'kind': 'R'} if not seg[1:] or not strict else None
    if kind in 'CcD':
        return {'kind': kind} if len(seg) == 1 or not strict else None
    return None


def hebrew_features(code):
    """A Hebrew or Aramaic word's code: its language letter and its parts' features."""
    if not code or code[0] not in 'HA':
        return code[:1], []
    segments = [s for s in re.split(r'/+', code[1:]) if s]
    return code[0], [f for f in (hebrew_segment(s, code[0], False) for s in segments) if f]


def code_fields(token):
    """A parsing code typed in a query, as (greek fields, hebrew fields), or None when it isn't one."""
    if GREEK_CODE.match(token) or token in GREEK_WORD_HEADS:
        f = greek_part(token, True)
        if not f:
            return None
        fields = {'pos': [f['pos']]}
        for key in ('tense', 'voice', 'mood', 'person', 'case', 'number', 'gender'):
            if key in f:
                fields[key] = [f[key]]
        if f.get('second') == 'Y':
            fields['second'] = ['Y']
        if f['suffix']:
            fields['suffix'] = sorted(set(f['suffix']))
        return fields, None
    prefixed = bool(HEBREW_PREFIXED.match(token))
    if not prefixed and not HEBREW_BARE.match(token):
        return None
    dialects = token[0] if prefixed else 'HA'
    body = token[1:] if prefixed else token
    segments = [s for s in re.split(r'/+', body) if s]
    if not segments:
        return None
    if len(segments) > 1:
        if not all(hebrew_segment(s, dialects, True) for s in segments):
            return None
        fields = {'prefix': [body]}
    else:
        f = hebrew_segment(segments[0], dialects, True)
        if not f:
            return None
        fields = {'kind': [f['kind']]}
        if 'stem' in f:
            fields['stem'] = sorted(f['stem'])
        for key in ('form', 'person', 'gender', 'number', 'state'):
            if key in f:
                fields[key] = [f[key]]
    if prefixed:
        fields['dialect'] = [token[0]]
    return None, fields


def shorthand_fields(token):
    """"3ms", "1cp", "2s": person, gender and number."""
    m = SHORTHAND.match(token.lower())
    if not m:
        return None
    greek = {'person': [m[1]], 'number': [m[3].upper()]}
    hebrew = {'person': [m[1]], 'number': [m[3]]}
    if m[2]:
        hebrew['gender'] = ['b' if m[2] == 'c' else m[2]]
        if m[2] == 'c':
            greek = None
        else:
            greek['gender'] = [m[2].upper()]
    return greek, hebrew


def vocabulary_at(tokens, i):
    """The longest parsing word or phrase at tokens[i], as (length, greek, hebrew), or None."""
    for n in range(min(LONGEST, len(tokens) - i), 0, -1):
        words = [t.lower().replace("'", '') for t in tokens[i:i + n]]
        if any(w == ',' for w in words):
            continue
        last = words[-1]
        for end in (last, last[:-1] if last.endswith('s') else None, last[:-2] if last.endswith('es') else None):
            if end:
                key = ' '.join(words[:-1] + [end])
                if key in VOCABULARY:
                    return (n,) + VOCABULARY[key]
    return None


# ---- where ----

def scope_item(tokens, i):
    """The longest book, range or group at tokens[i], as (length, books, typed), or None."""
    for n in range(min(5, len(tokens) - i), 0, -1):
        span = tokens[i:i + n]
        if ',' in span:
            continue
        typed = ' '.join(span)
        books = scope_books(typed)
        if books is not None:
            return n, books, typed
    return None


def bare_group(tokens, i):
    """How many tokens at tokens[i] name a group searched without "in" (NT, the Gospels), or 0."""
    for n in range(min(3, len(tokens) - i), 0, -1):
        key = ' '.join(tokens[i:i + n]).lower()
        if key.startswith('the '):
            key = key[4:]
        if key in BARE_GROUPS:
            return n
    return 0


def scope_books(typed):
    text = typed.replace('–', '-').replace('—', '-')
    key = re.sub(r'\s+', ' ', text.lower().replace('’', "'")).strip()
    if key.startswith('the '):
        key = key[4:]
    if key in GROUPS:
        return GROUPS[key]
    parts = [p for p in RANGE.split(key)]
    if len(parts) == 2 and parts[0] and parts[1]:
        first, last = book(parts[0]), book(parts[1])
        if first and last:
            a, b = BOOKS.index(first), BOOKS.index(last)
            if b < a:
                raise QueryError(E_BACKWARDS.format(typed, first, last))
            return BOOKS[a:b + 1]
        return None
    found = book(key)
    return [found] if found else None


def book(text):
    found = find_book(normalize_reference(text), BOOK_LIST)
    return found[0] if found else None


# ---- reading a query ----

def parse(text):
    """A query as {words, languages, greek?, hebrew?, books?, scope?, parsing}; QueryError says
    what's wrong, in words. Pure: no data is read."""
    tokens = tokenize(text)
    words, items, books, scope_label = [], [], None, None
    pending_or = False
    i = 0

    def add_word(word, typed):
        nonlocal pending_or
        if words and not pending_or:
            raise QueryError(E_WORDS.format(words[0]['typed'], typed))
        pending_or = False
        words.append(dict(word, typed=typed))

    def add_scope(start, label_word):
        nonlocal books, scope_label
        j = start
        found, labels = [], []
        while True:
            item = scope_item(tokens, j) if j < len(tokens) else None
            if not item:
                if not labels:
                    if j >= len(tokens) or tokens[j] == ',':
                        raise QueryError(E_IN.format(label_word))
                    raise QueryError(E_SCOPE.format(tokens[j]))
                break
            n, b, typed = item
            found += [x for x in b if x not in found]
            labels.append(typed)
            j += n
            if j < len(tokens) and (tokens[j] == ',' or tokens[j].lower() in ('and', '&', '+')):
                sep = tokens[j]
                nxt = scope_item(tokens, j + 1) if j + 1 < len(tokens) else None
                if nxt:
                    labels.append(sep)
                    j += 1
                    continue
                if sep == ',':
                    raise QueryError(E_SCOPE.format(tokens[j + 1]) if j + 1 < len(tokens) else E_IN.format(label_word))
            break
        books = sorted(set((books or []) + found), key=BOOKS.index)
        label = ' '.join(labels).replace(' , ', ', ')
        scope_label = label if scope_label is None else scope_label + ', ' + label
        return j

    while i < len(tokens):
        t = tokens[i]
        low = t.lower()
        if t == ',':
            i += 1
            continue
        if low == 'in':
            i = add_scope(i + 1, t)
            continue
        if low in ('scope:', 'book:', 'books:'):
            i = add_scope(i + 1, t)
            continue
        if low.startswith(('scope:', 'book:', 'books:')):
            head, _, rest = t.partition(':')
            tokens[i] = rest
            i = add_scope(i, head + ':')
            continue
        if low == 'or':
            if not words or pending_or:
                raise QueryError(E_OR)
            pending_or = True
            i += 1
            continue
        if low.startswith('lemma:') or low.startswith('morph:'):
            head, _, rest = t.partition(':')
            head = head.lower() + ':'
            if not rest:
                raise QueryError(E_PREFIX.format(head, 'agapao' if head == 'lemma:' else 'V-AAM'))
            if head == 'lemma:':
                s = script(rest)
                add_word({'lemma': fold(rest), 'language': s} if s else {'translit': fold(rest)}, rest)
            else:
                fields = code_fields(rest) or shorthand_fields(rest)
                if not fields and rest.lower() in VOCABULARY:
                    fields = VOCABULARY[rest.lower()]
                if not fields:
                    raise QueryError(E_CODE.format(rest))
                items.append((rest,) + tuple(fields) + (True,))
            i += 1
            continue
        s = strong(t)
        if s:
            add_word({'strong': s}, t)
            i += 1
            continue
        lang = script(t)
        if lang:
            add_word({'lemma': fold(t), 'language': lang}, t)
            i += 1
            continue
        if GREEK_CODE.match(t):
            fields = code_fields(t)
            if not fields:
                raise QueryError(E_CODE.format(t))
            items.append((t,) + tuple(fields) + (True,))
            i += 1
            continue
        found = vocabulary_at(tokens, i)
        if found:
            n, greek, hebrew = found
            items.append((' '.join(tokens[i:i + n]), greek, hebrew, False))
            i += n
            continue
        if t in GREEK_WORD_HEADS or HEBREW_PREFIXED.match(t):
            fields = code_fields(t)
            if not fields:
                raise QueryError(E_CODE.format(t))
            items.append((t,) + tuple(fields) + (True,))
            i += 1
            continue
        if HEBREW_BARE.match(t):
            fields = code_fields(t)
            if fields:
                items.append((t,) + tuple(fields) + (True,))
                i += 1
                continue
        fields = shorthand_fields(t)
        if fields:
            items.append((t,) + tuple(fields) + (True,))
            i += 1
            continue
        if low in FILLER:
            i += 1
            continue
        n = bare_group(tokens, i)
        if n:
            i = add_scope(i, 'in')
            continue
        if LATIN.match(t):
            meant = None if pending_or else suggestion(t)
            if meant:
                raise QueryError(E_PARSING.format(t) + E_SUGGEST.format(meant))
            named = book(t)
            if words and not pending_or:
                if named:
                    raise QueryError(E_BOOK.format(named))
                raise QueryError(E_WORDS.format(words[0]['typed'], t))
            add_word({'translit': fold(t), **({'book': named} if named else {})}, t)
            i += 1
            continue
        raise QueryError(E_PARSING.format(t))
    if pending_or:
        raise QueryError(E_OR)
    if not words and not items:
        raise QueryError(E_EMPTY)
    return combine(words, items, books, scope_label)


def word_languages(word):
    if 'strong' in word:
        return {word['strong'][0]}
    if 'lemma' in word:
        return {word['language']}
    return {'G', 'H'}


def merge(field, a, b):
    if field in ('kind', 'prefix'):
        return sorted({x if x.startswith(y) else y for x in a for y in b if x.startswith(y) or y.startswith(x)})
    return sorted(set(a) & set(b))


def combine(words, items, books, scope_label):
    """Each language's parsing, every condition together, and the languages a hit can be in."""
    states = {}
    for lang in ('G', 'H'):
        fields, set_by, failed = {}, {}, None
        if words and not any(lang in word_languages(w) for w in words):
            failed = ('not', words[0]['typed'])
        for text, greek, hebrew, _ in items:
            if failed:
                break
            f = greek if lang == 'G' else hebrew
            if f is None:
                failed = ('not', text)
                break
            for key in sorted(f):
                if key in fields:
                    merged = merge(key, fields[key], f[key])
                    if not merged:
                        failed = ('both', set_by[key], text)
                        break
                    fields[key] = merged
                else:
                    fields[key] = sorted(f[key])
                set_by[key] = text
        states[lang] = failed or fields
    ok = [lang for lang in ('G', 'H') if isinstance(states[lang], dict)]
    if not ok:
        g, h = states['G'], states['H']
        if g[0] == 'both':
            raise QueryError(E_BOTH.format(g[1], g[2]))
        if h[0] == 'both':
            raise QueryError(E_BOTH.format(h[1], h[2]))
        raise QueryError(E_LANGS.format(h[1], g[1]))
    if books is not None:
        allowed = {'H'} if all(b in OT for b in books) else {'G'} if all(b in NT for b in books) else {'G', 'H'}
        remaining = [lang for lang in ok if lang in allowed]
        if not remaining:
            lang = ok[0]
            other = states['H' if lang == 'G' else 'G']
            if other[0] == 'both':
                raise QueryError(E_BOTH.format(other[1], other[2]))
            raise QueryError(E_SCOPE_LANG.format(other[1], LANGUAGE[lang], scope_label))
        ok = remaining
    query = {'words': [{k: v for k, v in w.items()} for w in words], 'languages': ok, 'parsing': bool(items),
             'codes': any(item[3] for item in items), 'parsings': len(items)}
    if 'G' in ok:
        query['greek'] = states['G']
    if 'H' in ok:
        query['hebrew'] = states['H']
    if books is not None:
        query['books'] = books
        query['scope'] = scope_label
    return query


def canonical(query):
    """The parsed form the shared test cases compare (tests/original-search-cases.json), keys and
    values in order."""
    out = {'words': [{k: w[k] for k in sorted(w) if k != 'typed'} for w in query['words']], 'languages': query['languages']}
    for key in ('greek', 'hebrew'):
        if key in query:
            out[key] = {k: sorted(query[key][k]) for k in sorted(query[key])}
    if 'books' in query:
        out['books'] = query['books']
    return out


def looks_original(text):
    """Whether a search field's words read as a Greek and Hebrew search, so the field can offer one:
    a Strong's number, Greek or Hebrew letters, lemma:, a parsing code, a parsing alone ("aorist
    imperative"), or a word with two parsing words ("agapao aorist imperative"; not "perfect love")."""
    try:
        q = parse(text)
    except QueryError:
        return False
    if q['codes'] or any('strong' in w or 'lemma' in w for w in q['words']) or 'lemma:' in text.lower():
        return True
    return q['parsing'] and (not q['words'] or q['parsings'] >= 2)


# ---- matching a word's code ----

def greek_matches(fields, code):
    for f in greek_features(code):
        if all(_greek_field(f, key, values) for key, values in fields.items()):
            return True
    return False


def _greek_field(f, key, values):
    if key == 'suffix':
        return any(s in values for s in f['suffix'])
    return f.get(key) in values


def hebrew_matches(fields, code):
    dialect, segments = hebrew_features(code)
    segment_keys = [k for k in fields if k not in ('dialect', 'prefix')]
    if 'dialect' in fields and dialect not in fields['dialect']:
        return False
    if 'prefix' in fields and not any(code[1:].startswith(p) for p in fields['prefix']):
        return False
    if not segment_keys:
        return True
    for seg in segments:
        ok = True
        for key in segment_keys:
            values = fields[key]
            if key == 'kind':
                ok = any(seg['kind'].startswith(v) for v in values)
            elif key == 'stem':
                ok = 'stem' in seg and any(s in values for s in seg['stem'])
            else:
                ok = seg.get(key) in values
            if not ok:
                break
        if ok:
            return True
    return False


def code_matches(query, language, code):
    if language == 'G':
        return 'G' in query['languages'] and greek_matches(query.get('greek', {}), code)
    return 'H' in query['languages'] and hebrew_matches(query.get('hebrew', {}), code)


# ---- the search ----

ORDER = 'CASE w.book ' + ' '.join(f"WHEN '{b}' THEN {i}" for i, b in enumerate(BOOKS)) + ' ELSE 99 END'
PAGE = 60
FORMS = 500


class Words:
    """wordstudy.sqlite3, read only, with what a search reads every time kept: the codes in use, the
    dictionary forms and transliterations folded, each Strong's number's count."""

    def __init__(self, home):
        self.home = Path(home)
        path = self.home / 'wordstudy.sqlite3'
        if not path.exists():
            raise QueryError('The Greek and Hebrew words aren’t here yet (python3 -m server.wordstudy FOLDER; see README).')
        self.db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        self._codes = self._lexicon = self._forms = self._counts = None

    def close(self):
        self.db.close()

    def codes(self):
        if self._codes is None:
            self._codes = self.db.execute('SELECT DISTINCT language, grammar FROM words').fetchall()
        return self._codes

    def counts(self):
        if self._counts is None:
            self._counts = dict(self.db.execute('SELECT strong, COUNT(*) FROM words GROUP BY strong'))
        return self._counts

    def lexicon(self):
        """Folded dictionary forms, transliterations and loose transliterations → Strong's numbers."""
        if self._lexicon is None:
            lemmas, translits, loosely = {}, {}, {}
            for strong_, lemma, translit in self.db.execute('SELECT strong, lemma, translit FROM lexicon ORDER BY strong'):
                for form in (lemma or '').split(','):
                    if fold(form):
                        lemmas.setdefault(fold(form), []).append(strong_)
                for form in (translit or '').split(','):
                    if fold(form):
                        translits.setdefault(fold(form), []).append(strong_)
                        loosely.setdefault(loose(form), []).append(strong_)
            self._lexicon = lemmas, translits, loosely
        return self._lexicon

    def forms(self):
        """Every form in the text, folded → Strong's numbers (for Greek or Hebrew that isn't a dictionary form)."""
        if self._forms is None:
            found = {}
            for original, strong_ in self.db.execute("SELECT DISTINCT original, strong FROM words WHERE strong<>''"):
                found.setdefault(fold(original), set()).add(strong_)
            self._forms = found
        return self._forms


def resolve(words, query):
    """The Strong's numbers a query's words stand for (present in the text, in its languages), and notes."""
    found, notes = [], []
    counts = words.counts()
    for word in query['words']:
        typed = word['typed']
        if 'strong' in word:
            s = word['strong']
            # A plain number (G0025) takes in its meanings (G0025A…), as the word study counts it.
            got = ([s] if s in counts else []) if s[-1].isalpha() else sorted(
                k for k in counts if k == s or (len(k) == 6 and k.startswith(s) and k[5].isalpha()))
            if not got:
                raise QueryError(f'No Greek or Hebrew word is numbered “{typed}”.')
        elif 'lemma' in word:
            lemmas, _, _ = words.lexicon()
            got = [s for s in lemmas.get(word['lemma'], []) if s in counts]
            if not got:
                got = sorted(words.forms().get(word['lemma'], ()))
        else:
            _, translits, loosely = words.lexicon()
            got = [s for s in translits.get(word['translit'], []) if s in counts]
            if not got:
                got = [s for s in loosely.get(loose(word['translit']), []) if s in counts]
            if word.get('book'):
                notes.append(E_BOOK.format(word['book']))
        got = [s for s in got if s[0] in query['languages']]
        if not got:
            langs = query['languages']
            which = f"{LANGUAGE[langs[0]]} word" if len(langs) == 1 else 'Greek or Hebrew word'
            message = f'No {which} is spelled “{typed}”.'
            if word.get('book'):
                message += ' ' + E_BOOK.format(word['book'])
            raise QueryError(message)
        found += [s for s in got if s not in found]
    return found, notes


def where(query, strongs, codes, book=None, strong_=None, form=None, books=True):
    clauses, args = [], []
    if strongs:
        clauses.append(f"w.strong IN ({','.join('?' * len(strongs))})")
        args += strongs
    if codes is not None:
        parts = []
        for lang in ('G', 'H'):
            mine = [c for (l, c) in codes if l == lang]
            if mine:
                parts.append(f"(w.language=? AND w.grammar IN ({','.join('?' * len(mine))}))")
                args += [lang] + mine
        clauses.append('(' + (' OR '.join(parts) or '0') + ')')
    elif not strongs:
        clauses.append(f"w.language IN ({','.join('?' * len(query['languages']))})")
        args += query['languages']
    if books and query.get('books') is not None:
        clauses.append(f"w.book IN ({','.join('?' * len(query['books']))})")
        args += query['books']
    for column, value in (('book', book), ('strong', strong_)):
        if value is not None:
            clauses.append(f'w.{column}=?')
            args.append(value)
    if form is not None:
        clauses.append('w.strong=? AND w.grammar=?')
        args += list(form)
    return ' AND '.join(clauses) or '1', args


def search(home, text, book=None, form=None, strong_=None, offset=0, limit=PAGE, study=None):
    """A query run on wordstudy.sqlite3: total uses and verses; uses by book (in the Bible's order);
    the forms (Strong's number + parsing, the most used spelling, how many spellings); the dictionary
    words found; and a page of verses, each use with its NASB95 words where nasb_align.sqlite3 has
    the verse as `study` (a connection with NASB95's verses) holds it. `form` is "G0025 V-AAM-2S"."""
    query = parse(text)
    words = Words(home)
    try:
        strongs, notes = resolve(words, query) if query['words'] else ([], [])
        codes = [(l, c) for (l, c) in words.codes() if code_matches(query, l, c)] if query['parsing'] else None
        # Each count leaves out its own choice (the books chart stays whole while a book is chosen).
        chosen = tuple(form.split(' ', 1)) if form and ' ' in form else None
        db = words.db

        def run(sql, args):
            return db.execute(sql, args).fetchall()

        w_all, a_all = where(query, strongs, codes, book, strong_, chosen)
        total, verses = run(f"SELECT COUNT(*), COUNT(DISTINCT w.book||' '||w.chapter||':'||w.verse) FROM words w WHERE {w_all}", a_all)[0]
        w_b, a_b = where(query, strongs, codes, None, strong_, chosen)
        by_book = sorted(run(f'SELECT w.book, COUNT(*) FROM words w WHERE {w_b} GROUP BY w.book', a_b), key=lambda r: BOOKS.index(r[0]))
        w_l, a_l = where(query, strongs, codes, book)
        lemmas = run(f'''SELECT w.strong, COUNT(*) AS n, IFNULL(l.lemma,''), IFNULL(l.translit,''), IFNULL(l.gloss,'')
            FROM words w LEFT JOIN lexicon l ON l.strong=w.strong WHERE {w_l} GROUP BY w.strong ORDER BY n DESC, w.strong''', a_l)
        w_f, a_f = where(query, strongs, codes, book, strong_)
        forms = {}
        for s, g, original, n in run(f'SELECT w.strong, w.grammar, w.original, COUNT(*) FROM words w WHERE {w_f} '
                                     'GROUP BY w.strong, w.grammar, w.original', a_f):
            f = forms.setdefault((s, g), {'strong': s, 'grammar': g, 'count': 0, 'spellings': {}})
            f['count'] += n
            f['spellings'][original] = f['spellings'].get(original, 0) + n
        form_list = []
        for f in forms.values():
            spelling = sorted(f['spellings'].items(), key=lambda kv: (-kv[1], kv[0]))[0][0]
            form_list.append({'strong': f['strong'], 'grammar': f['grammar'], 'spelling': spelling,
                              'spellings': len(f['spellings']), 'count': f['count']})
        form_list.sort(key=lambda f: (-f['count'], f['strong'], f['grammar']))
        # The verses with their uses' rows in one pass over the condition (a broad parsing's holds a
        # thousand codes), then the rows themselves.
        page = run(f'''SELECT w.book, w.chapter, w.verse, GROUP_CONCAT(w.rowid) FROM words w WHERE {w_all}
            GROUP BY w.book, w.chapter, w.verse ORDER BY {ORDER}, w.chapter, w.verse LIMIT ? OFFSET ?''',
                   a_all + [max(1, min(limit, 500)), max(0, offset)])
        ids = [int(x) for row in page for x in row[3].split(',')]
        found = {r[0]: r[1:] for r in run(f"SELECT rowid, position, original, translit, gloss, strong, grammar FROM words "
                                          f"WHERE rowid IN ({','.join('?' * len(ids))})", ids)} if ids else {}
        out_verses = []
        links = _links(home)
        try:
            for b, c, v, rows in page:
                hits = sorted((found[int(x)] for x in rows.split(',')), key=lambda h: h[0])
                item = {'book': b, 'chapter': c, 'verse': v,
                        'hits': [dict(position=p, original=o, translit=t, gloss=g, strong=s, grammar=gr) for p, o, t, g, s, gr in hits]}
                _add_nasb(item, links, study)
                out_verses.append(item)
        finally:
            if links:
                links.close()
        return {'query': text, 'parsed': canonical(query), 'scope': query.get('scope'), 'total': total, 'verses': verses,
                'by_book': [{'book': b, 'count': n} for b, n in by_book],
                'lemmas': [{'strong': s, 'count': n, 'lemma': lm, 'translit': tr, 'gloss': gl} for s, n, lm, tr, gl in lemmas],
                'forms': form_list[:FORMS], 'form_count': len(form_list), 'offset': max(0, offset), 'page': out_verses,
                'notes': notes, 'filter': {k: v for k, v in (('book', book), ('strong', strong_), ('form', form)) if v}}
    finally:
        words.close()


def _links(home):
    path = Path(home) / 'nasb_align.sqlite3'
    return sqlite3.connect(f'file:{path}?mode=ro', uri=True) if path.exists() else None


def _add_nasb(item, links, study):
    """Each use's NASB95 words (decision 94's links), when the verse's text is the one they were made for."""
    from server.nasb_align import tokens, verse_hash
    if links is None or study is None or item['verse'] < 1:
        return
    row = links.execute('SELECT id, hash FROM verses WHERE book=? AND chapter=? AND verse=?',
                        (item['book'], item['chapter'], item['verse'])).fetchone()
    text = study.execute("SELECT text FROM verses WHERE resource='NASB95' AND book=? AND chapter=? AND verse=?",
                         (item['book'], item['chapter'], item['verse'])).fetchone()
    if not row or not text or row[1] != verse_hash(text[0]):
        return
    words = tokens(text[0])
    item['text'] = text[0]
    for hit in item['hits']:
        indices = [w for (w,) in links.execute('SELECT word FROM links WHERE verse=? AND position=? ORDER BY word',
                                              (row[0], hit['position']))]
        hit['nasb'] = [words[w] for w in indices if w < len(words)]
        hit['nasb_words'] = indices
