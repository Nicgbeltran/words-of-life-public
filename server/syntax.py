"""Clauses, syntactic roles and referents (who "he", "him" or "it" is) for the Greek and Hebrew
words of the word study, in `linguistics.sqlite3` beside the other reference files.

Two analyses, kept apart and each said to be its source's:

- **MACULA Greek and MACULA Hebrew** (Clear Bible / Biblica, CC BY 4.0): syntax trees giving each
  word its role in its clause (subject, verb, object…), and participant referents. Greek is
  MACULA's SBLGNT edition: its words match STEPBible's TAGNT (which the word study uses) 99.2 % word
  for word, against 98.6 % for MACULA's Nestle 1904 edition, and TAGNT marks the SBLGNT's words
  among its editions. Hebrew is the Westminster Leningrad Codex, in morphemes (a prefix, a word, a
  suffix), as TAHOT's words are.
- **ETCBC's BHSA** (Biblia Hebraica Stuttgartensia Amstelodamensis, CC BY-NC 4.0, data version
  2021): phrase functions and the clause and phrase types MACULA Hebrew lacks. Its own tables:
  never merged into MACULA's.

Fields the MACULA licences mark "used with permission" are never read: Greek `ln` and `domain`
(Louw–Nida), Hebrew `sdbh`, `lexdomain`, `coredomain` and `contextualdomain` (SDBH). Nor are the
glosses: the app has STEPBible's and the BSB's.

Every word is joined to the word study's own (STEPBible's TAGNT and TAHOT, `server/wordstudy.py`)
by book, English chapter and verse and the STEPBible word's position, so a word tapped in the app
finds its clause. Reference data: never exported, built again from the downloads at any time.

    python3 -m server.syntax "~/Downloads/Words of Life data"

downloads what's missing (pinned commits, into MACULA/ and BHSA/), then builds the file from it
and the STEPBible folder (TAHOT, TAGNT) beside it.
"""
import argparse
import bisect
import collections
import difflib
import json
import os
import re
import sqlite3
import sys
import time
import unicodedata
import urllib.parse
import xml.etree.ElementTree as ET
from pathlib import Path

from server import wordstudy

# Pinned snapshots (commit hashes), so a rebuild reads exactly what was checked.
GREEK_REPO, GREEK_COMMIT = 'Clear-Bible/macula-greek', '8423afe47b9e8f24b7772e808af45c7159a6fe7e'
HEBREW_REPO, HEBREW_COMMIT = 'Clear-Bible/macula-hebrew', '47db250bd55d0d8577f2a94fba114ef16c35b23c'
BHSA_REPO, BHSA_COMMIT, BHSA_VERSION = 'ETCBC/bhsa', '4db00e2157915495e1a4d3d57e41223df24775da', '2021'
GREEK_DIR, HEBREW_DIR, BHSA_DIR = (f'MACULA/greek-{GREEK_COMMIT[:7]}', f'MACULA/hebrew-{HEBREW_COMMIT[:7]}',
                                   f'BHSA/bhsa-{BHSA_COMMIT[:7]}')
BHSA_FEATURES = ['otype', 'oslots', 'book', 'chapter', 'verse', 'g_word_utf8', 'trailer_utf8', 'function', 'typ', 'kind',
                 'rela', 'txt', 'domain', 'mother', 'code', 'tab']

GREEK_ATTRIBUTION = ('MACULA Greek Linguistic Datasets (SBLGNT edition), © 2022–2024 Biblica, Inc., CC BY 4.0, '
                     'https://github.com/Clear-Bible/macula-greek/; SBL Greek New Testament (Logos), CC BY 4.0')
HEBREW_ATTRIBUTION = ('MACULA Hebrew Linguistic Datasets, © 2022–2024 Biblica, Inc., CC BY 4.0, '
                      'https://github.com/Clear-Bible/macula-hebrew/; Westminster Leningrad Codex (public domain); '
                      'Westminster Hebrew Syntax (Groves Center) and OpenScriptures Hebrew Bible, CC BY 4.0')
BHSA_ATTRIBUTION = ('BHSA (Biblia Hebraica Stuttgartensia Amstelodamensis), Eep Talstra Centre for Bible and Computer, '
                    'data version 2021, CC BY-NC 4.0, doi:10.17026/dans-z6y-skyh')
CONDITIONALS_REPO, CONDITIONALS_COMMIT = 'Clear-Bible/nt-conditionals', 'e0e0968f5d82dea534d806dc17514bd7f5ae08e4'
SPEAKERS_REPO, SPEAKERS_COMMIT = 'Clear-Bible/speaker-quotations', 'b09e308a3a1aafdb7d6c75baf0fe2a31d61601da'
CONDITIONALS_DIR = f'ClearBible/nt-conditionals-{CONDITIONALS_COMMIT[:7]}'
SPEAKERS_DIR = f'ClearBible/speaker-quotations-{SPEAKERS_COMMIT[:7]}'
CONDITIONALS_FILE = 'data/json/nt-conditionals-sblgnt.json'
SPEAKERS_FILE = 'tsv/NASB95-Aligned-Projections.tsv'
CONDITIONALS_ATTRIBUTION = ('Conditionals in the Greek New Testament (Steve Nicolle), Canada Institute of Linguistics (CanIL), '
                            'CC BY-SA 4.0, https://github.com/Clear-Bible/nt-conditionals (SBLGNT edition)')
SPEAKERS_ATTRIBUTION = ('MACULA Quotation and Speaker Data, © 2023 by Clear Bible, Inc, CC BY 4.0, available at '
                        'https://github.com/Clear-Bible/speaker-quotations/ (NASB95 projections); speaker names from '
                        'Glyssen CharacterDetail, © 2014–2020 SIL LSDev and Faith Comes By Hearing, MIT License')
SOURCES = {
    'macula-greek': ('MACULA Greek (SBLGNT)', 'G', 'CC BY 4.0 (Biblica, Inc.); SBLGNT CC BY 4.0', GREEK_ATTRIBUTION,
                     f'https://github.com/{GREEK_REPO}/tree/{GREEK_COMMIT}'),
    'macula-hebrew': ('MACULA Hebrew (WLC)', 'H', 'CC BY 4.0 (Biblica, Inc.); WLC public domain', HEBREW_ATTRIBUTION,
                      f'https://github.com/{HEBREW_REPO}/tree/{HEBREW_COMMIT}'),
    'bhsa': ('ETCBC BHSA', 'H', 'CC BY-NC 4.0 (non-commercial use, with attribution)', BHSA_ATTRIBUTION,
             f'https://github.com/{BHSA_REPO}/tree/{BHSA_COMMIT}/tf/{BHSA_VERSION}'),
    'nt-conditionals': ('Conditionals in the Greek NT (CanIL)', 'G', 'CC BY-SA 4.0 (Canada Institute of Linguistics)',
                        CONDITIONALS_ATTRIBUTION, f'https://github.com/{CONDITIONALS_REPO}/tree/{CONDITIONALS_COMMIT}'),
    'speaker-quotations': ('MACULA Quotation and Speaker Data (NASB95)', '', 'CC BY 4.0 (Clear Bible, Inc.); character names MIT',
                           SPEAKERS_ATTRIBUTION, f'https://github.com/{SPEAKERS_REPO}/tree/{SPEAKERS_COMMIT}'),
}

SCHEMA = '''
CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT, language TEXT, licence TEXT, attribution TEXT, url TEXT,
  units INTEGER, linked INTEGER, words INTEGER, words_linked INTEGER, exact INTEGER);
CREATE TABLE units(id INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, part INTEGER,
  strong TEXT, text TEXT, after TEXT, class TEXT, role TEXT, phrase INTEGER, clause INTEGER, refers TEXT, subject TEXT);
CREATE TABLE clauses(id INTEGER PRIMARY KEY, language TEXT, parent INTEGER, depth INTEGER, role TEXT, inside TEXT,
  rule TEXT);
CREATE TABLE bhsa_words(slot INTEGER PRIMARY KEY, book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, part INTEGER,
  text TEXT, after TEXT, phrase INTEGER, clause INTEGER, atom INTEGER);
CREATE TABLE bhsa_phrases(id INTEGER PRIMARY KEY, function TEXT, typ TEXT, rela TEXT);
CREATE TABLE bhsa_clauses(id INTEGER PRIMARY KEY, typ TEXT, kind TEXT, rela TEXT, txt TEXT, domain TEXT, mother INTEGER);
CREATE TABLE bhsa_atoms(id INTEGER PRIMARY KEY, clause INTEGER, tab INTEGER, typ TEXT, code TEXT);
CREATE TABLE labels(field TEXT, code TEXT, label TEXT, PRIMARY KEY(field, code));
CREATE TABLE frames(unit INTEGER, seq INTEGER, arg TEXT, role TEXT, target INTEGER);
CREATE TABLE septuagint(book TEXT, chapter INTEGER, verse INTEGER, position INTEGER, strong TEXT,
  PRIMARY KEY(book, chapter, verse, position)) WITHOUT ROWID;
CREATE TABLE greek_words(strong TEXT PRIMARY KEY, lemma TEXT, gloss TEXT);
CREATE TABLE conditional_words(unit INTEGER PRIMARY KEY, line TEXT, reference TEXT);
CREATE TABLE speeches(start INTEGER, end INTEGER, speaker TEXT, alternate TEXT, kind TEXT);
'''
INDEXES = '''
CREATE INDEX units_at ON units(book, chapter, verse, position);
CREATE INDEX frames_unit ON frames(unit);
CREATE INDEX speeches_start ON speeches(start, end);
CREATE INDEX units_clause ON units(clause);
CREATE INDEX units_phrase ON units(phrase);
CREATE INDEX bhsa_words_at ON bhsa_words(book, chapter, verse, position);
'''

# What the codes mean, kept in the file so the apps and `wol` say the same (MACULA's documentation;
# BHSA's docs/features). A role is a word's (or its phrase's) in the clause it is in.
ROLES = {'s': 'subject', 'v': 'verb', 'vc': 'linking verb', 'o': 'object', 'o2': 'second object', 'io': 'indirect object',
         'p': 'predicate', 'adv': 'adverbial', 'pp': 'adverbial', 'aux': 'auxiliary'}
CLASSES = {'noun': 'noun', 'verb': 'verb', 'det': 'article', 'art': 'article', 'adj': 'adjective', 'adv': 'adverb',
           'pron': 'pronoun', 'prep': 'preposition', 'conj': 'conjunction', 'cj': 'conjunction', 'ptcl': 'particle',
           'num': 'number', 'intj': 'interjection', 'ij': 'interjection', 'om': 'object marker', 'rel': 'relative particle'}
BHSA_LABELS = {
    'typ': {'AjCl': 'adjective clause', 'CPen': 'casus pendens', 'Defc': 'defective clause atom', 'Ellp': 'ellipsis',
            'InfA': 'infinitive absolute clause', 'InfC': 'infinitive construct clause', 'MSyn': 'macrosyntactic sign',
            'NmCl': 'nominal clause', 'Ptcp': 'participle clause', 'Reop': 'reopening', 'Unkn': 'unknown',
            'Voct': 'vocative clause', 'Way0': 'wayyiqtol-null clause', 'WayX': 'wayyiqtol-X clause',
            'WIm0': 'we-imperative-null clause', 'WImX': 'we-imperative-X clause', 'WQt0': 'we-qatal-null clause',
            'WQtX': 'we-qatal-X clause', 'WxI0': 'we-x-imperative-null clause', 'WXIm': 'we-X-imperative clause',
            'WxIX': 'we-x-imperative-X clause', 'WxQ0': 'we-x-qatal-null clause', 'WXQt': 'we-X-qatal clause',
            'WxQX': 'we-x-qatal-X clause', 'WxY0': 'we-x-yiqtol-null clause', 'WXYq': 'we-X-yiqtol clause',
            'WxYX': 'we-x-yiqtol-X clause', 'WYq0': 'we-yiqtol-null clause', 'WYqX': 'we-yiqtol-X clause',
            'xIm0': 'x-imperative-null clause', 'XImp': 'X-imperative clause', 'xImX': 'x-imperative-X clause',
            'XPos': 'extraposition', 'xQt0': 'x-qatal-null clause', 'XQtl': 'X-qatal clause', 'xQtX': 'x-qatal-X clause',
            'xYq0': 'x-yiqtol-null clause', 'XYqt': 'X-yiqtol clause', 'xYqX': 'x-yiqtol-X clause',
            'ZIm0': 'zero-imperative-null clause', 'ZImX': 'zero-imperative-X clause', 'ZQt0': 'zero-qatal-null clause',
            'ZQtX': 'zero-qatal-X clause', 'ZYq0': 'zero-yiqtol-null clause', 'ZYqX': 'zero-yiqtol-X clause',
            'VP': 'verbal phrase', 'NP': 'nominal phrase', 'PrNP': 'proper-noun phrase', 'AdvP': 'adverbial phrase',
            'PP': 'prepositional phrase', 'CP': 'conjunctive phrase', 'PPrP': 'personal pronoun phrase',
            'DPrP': 'demonstrative pronoun phrase', 'IPrP': 'interrogative pronoun phrase', 'InjP': 'interjectional phrase',
            'NegP': 'negative phrase', 'InrP': 'interrogative phrase', 'AdjP': 'adjective phrase'},
    'function': {'Adju': 'adjunct', 'Cmpl': 'complement', 'Conj': 'conjunction', 'EPPr': 'enclitic personal pronoun',
                 'ExsS': 'existence with subject suffix', 'Exst': 'existence', 'Frnt': 'fronted element',
                 'Intj': 'interjection', 'IntS': 'interjection with subject suffix', 'Loca': 'locative', 'Modi': 'modifier',
                 'ModS': 'modifier with subject suffix', 'NCop': 'negative copula',
                 'NCoS': 'negative copula with subject suffix', 'Nega': 'negation', 'Objc': 'object',
                 'PrAd': 'predicative adjunct', 'PrcS': 'predicate complement with subject suffix',
                 'PreC': 'predicate complement', 'Pred': 'predicate', 'PreO': 'predicate with object suffix',
                 'PreS': 'predicate with subject suffix', 'PtcO': 'participle with object suffix', 'Ques': 'question',
                 'Rela': 'relative', 'Subj': 'subject', 'Supp': 'supplementary constituent', 'Time': 'time reference',
                 'Unkn': 'unknown', 'Voct': 'vocative'},
    'kind': {'VC': 'verbal', 'NC': 'nominal', 'WP': 'without predication'},
    'rela': {'Adju': 'adjunctive clause', 'Attr': 'attributive clause', 'Cmpl': 'complement clause',
             'Coor': 'coordinated clause', 'Objc': 'object clause', 'PrAd': 'predicative adjunct clause',
             'PreC': 'predicative complement clause', 'ReVo': 'referral to the vocative', 'Resu': 'resumptive clause',
             'RgRc': 'regens/rectum connection', 'Spec': 'specification clause', 'Subj': 'subject clause'},
    'txt': {'N': 'narrative', 'D': 'discursive', 'Q': 'quotation', '?': 'unknown'},
}


# A verb's semantic roles (MACULA's `frame`) in a learner's words (lane content-wordcard).
FRAME_LABELS = {'doer': 'Who does it', 'what': 'Whom or what', 'to': 'To or for whom'}


def labels():
    rows = [('role', k, v) for k, v in ROLES.items()] + [('class', k, v) for k, v in CLASSES.items()]
    rows += [('frame', k, v) for k, v in FRAME_LABELS.items()]
    for field, codes in BHSA_LABELS.items():
        rows += [(f'bhsa.{field}', k, v) for k, v in codes.items()]
    return rows

AGENT = 'Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/130.0 Safari/537.36'
RAW = 'https://raw.githubusercontent.com/{repo}/{commit}/{path}'
TREE = 'https://api.github.com/repos/{repo}/git/trees/{commit}?recursive=1'


def database(home):
    return Path(home) / 'linguistics.sqlite3'


def installed(home):
    return database(home).exists()


# MARK: Downloading

def _listing(repo, commit, prefix):
    from server.opendata import get
    tree = json.loads(get(TREE.format(repo=repo, commit=commit)))
    return sorted(e['path'] for e in tree['tree'] if e['type'] == 'blob' and e['path'].startswith(prefix)
                  and e['path'].endswith('.xml') and re.match(r'\d\d-', e['path'].rsplit('/', 1)[-1]))


def fetch(folder, log=print, pause=0.3):
    """Downloads the pinned MACULA lowfat trees, licences and BHSA features that aren't there yet.
    One request at a time, with a short pause, since other downloads share GitHub."""
    from server.opendata import get, save
    folder = Path(folder).expanduser()
    jobs = []
    for repo, commit, target, docs, prefix in [
            (GREEK_REPO, GREEK_COMMIT, GREEK_DIR, ['LICENSE.md', 'README.md', 'SBLGNT/README.md'], 'SBLGNT/lowfat/'),
            (HEBREW_REPO, HEBREW_COMMIT, HEBREW_DIR, ['LICENSE.md', 'README.md'], 'WLC/lowfat/')]:
        done = folder / target / '.complete'
        if done.exists():
            log(f'kept {target}')
            continue
        jobs.append((repo, commit, target, docs + _listing(repo, commit, prefix), done))
    jobs.append((BHSA_REPO, BHSA_COMMIT, BHSA_DIR, ['LICENSE', 'README.md'] +
                 [f'tf/{BHSA_VERSION}/{f}.tf' for f in BHSA_FEATURES], None))
    for repo, commit, target, paths, done in jobs:
        fetched = 0
        for path in paths:
            local = folder / target / path
            if local.exists() and local.stat().st_size:
                continue
            save(local, get(RAW.format(repo=repo, commit=commit, path=path)))
            fetched += 1
            time.sleep(pause)
        if done:
            save(done, (commit + '\n').encode())
        log(f'{target}: {len(paths)} files' + (f' ({fetched} downloaded)' if fetched else ''))
    # Clear Bible's conditionals and speakers (lane content-wordcard): a few files each.
    for repo, commit, target, paths in [
            (CONDITIONALS_REPO, CONDITIONALS_COMMIT, CONDITIONALS_DIR,
             ['LICENSE.md', 'README.md', CONDITIONALS_FILE, 'docs/Categories used in the database.pdf']),
            (SPEAKERS_REPO, SPEAKERS_COMMIT, SPEAKERS_DIR, ['LICENSE.md', 'ReadMe.md', 'sources.md', SPEAKERS_FILE])]:
        fetched = 0
        for path in paths:
            local = folder / target / path
            if local.exists() and local.stat().st_size:
                continue
            save(local, get(RAW.format(repo=repo, commit=commit, path=urllib.parse.quote(path))))
            fetched += 1
            time.sleep(pause)
        log(f'{target}: {len(paths)} files' + (f' ({fetched} downloaded)' if fetched else ''))


# MARK: The STEPBible words the app shows (the hub everything is joined to)

USFM = ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM EZK DAN '
        'HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP COL 1TH 2TH 1TI 2TI '
        'TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split()
BOOK = dict(zip(USFM, wordstudy.BOOKS))
FINALS = str.maketrans('ךםןףץ', 'כמנפצ')


def greek_key(text):
    """A Greek word without accents, breathings, case, punctuation or final sigma, to compare spellings."""
    text = unicodedata.normalize('NFD', text.lower())
    return ''.join(c for c in text if c.isalpha() and not unicodedata.combining(c)).replace('ς', 'σ')


def consonants(text):
    """A Hebrew word's letters alone (no points, accents, maqaf or sof pasuq; final forms as others),
    without the paragraph mark (ס, פ) TAHOT writes after a verse's last word."""
    text = re.sub(r'\s+[ספ]\s*$', '', text)
    return ''.join(c for c in text if 'א' <= c <= 'ת').translate(FINALS)


def step_greek(folder):
    """The Greek words the app shows (wordstudy's rule: Nestle–Aland's, or every edition's in a verse
    without them), per book in reading order, with their dictionary form."""
    books = collections.defaultdict(list)
    for path in sorted(Path(folder).glob('TAGNT*.txt')):
        with open(path, encoding='utf-8') as handle:
            for line in handle:
                w = wordstudy.parse_greek(line)
                if w:
                    f = line.split('\t')
                    w['lemma'] = f[4].split('=')[0].strip() if len(f) > 4 else ''
                    w['lexgloss'] = f[4].partition('=')[2].strip() if len(f) > 4 else ''
                    books[w['book']].append(w)
    for book, words in books.items():
        with_na = {(w['chapter'], w['verse']) for w in words if w['in_na']}
        books[book] = [w for w in words if w['in_na'] or (w['chapter'], w['verse']) not in with_na]
    return books


def step_hebrew(folder):
    """The Hebrew words the app shows, by verse of the Hebrew text (book, Hebrew chapter and verse),
    in order, each with the English chapter and verse and the position the app keys it by."""
    verses = collections.defaultdict(list)
    for path in sorted(Path(folder).glob('TAHOT*.txt')):
        with open(path, encoding='utf-8') as handle:
            for line in handle:
                w = wordstudy.parse_hebrew(line)
                if not w:
                    continue
                m = wordstudy.WORD_LINE.match(line)
                hebrew = re.search(r'\((\d+)\.(\d+)\)', m[4])
                chapter, verse = (int(hebrew[1]), int(hebrew[2])) if hebrew else (int(m[2]), int(m[3]))
                verses[(w['book'], chapter, verse)].append(w)
    return verses


# MARK: MACULA's trees

XML_ID = '{http://www.w3.org/XML/1998/namespace}id'


def unit_id(value):
    """MACULA's word ids as numbers: a Greek word (n43001001001: book, chapter, verse, word) gets a
    zero for the morpheme a Hebrew one has (o010010010011), so the two never meet."""
    value = value.strip()
    if value.startswith('n'):
        return int(value[1:]) * 10
    return int(value.lstrip('o'))


def unit_ids(value):
    return ' '.join(str(unit_id(v)) for v in re.split(r'[\s;]+', value or '') if re.fullmatch(r'[no]?\d{11,12}', v))


class Trees:
    """Walks MACULA lowfat sentences into units (words or morphemes) and clauses.

    A clause (`wg class="cl"`) none of whose parts has a role (subject, verb, object…) only joins
    others ("καί + clause", "ὅτι + clause", an article and its clause): it is no line of its own,
    and its role passes to the clauses it holds. Its own words (καί, ὅτι, וְ, the article), and any
    outside every clause, are joining words: in the text's order each goes with the clause of the
    word after it, except δέ, γάρ, οὖν, μέν and τε, which come second and go with the word before
    them (`settle`)."""
    POSTPOSITIVE = {'δε', 'γαρ', 'ουν', 'μεν', 'τε'}

    def __init__(self):
        self.units, self.clauses, self.phrases, self.next_clause, self.sentences = [], [], 0, 0, 0
        self.found = {}

    @staticmethod
    def parts(el):
        """An element's constituents, looking through groups that are neither a phrase nor a role."""
        for child in el:
            if child.tag not in ('w', 'wg', 'c'):
                continue
            if child.tag == 'c' or (child.tag == 'wg' and not child.get('class') and not child.get('role')):
                yield from Trees.parts(child)
            else:
                yield child

    @staticmethod
    def is_clause(el):
        return el.tag == 'wg' and el.get('class') == 'cl'

    def joins(self, el):
        return self.is_clause(el) and not any(p.get('role') for p in self.parts(el))

    def sentence(self, el):
        self.sentences += 1
        # A sentence joins its clauses as a joining clause does ("וְ + clause, וְ + clause").
        self.join(list(self.parts(el)), None, None, None, None)

    def walk(self, el, clause, role, phrase, carried=None, joining=False):
        if el.tag == 'w':
            if el.get('role'):
                self.phrases += 1
                role, phrase = el.get('role'), self.phrases
            self.emit(el, None if joining else clause, role, phrase, joining)
            return
        if self.is_clause(el):
            if self.joins(el):
                self.join(list(self.parts(el)), clause, role, phrase, el.get('role') or carried)
                return
            self.next_clause += 1
            cid, own, parent = self.next_clause, el.get('role') or carried, self.found.get(clause)
            self.found[cid] = dict(id=cid, parent=clause, depth=parent['depth'] + 1 if parent else 0, role=own,
                                   inside=None if own else role, rule=el.get('rule') or el.get('Rule') or '')
            self.clauses.append(self.found[cid])
            for part in self.parts(el):
                self.walk(part, cid, None, None)
            return
        if el.get('role'):
            self.phrases += 1
            role, phrase = el.get('role'), self.phrases
        for part in self.parts(el):
            self.walk(part, clause, role, phrase, carried, joining)

    def join(self, parts, clause, role, phrase, carried):
        """Parts of a joining clause (or a sentence): clauses walked as such, carrying its role; the
        words between them (καί, ὅτι, וְ, an article) marked as joining words."""
        for part in parts:
            if any(self.is_clause(n) for n in part.iter('wg')):
                self.walk(part, clause, role, phrase, carried)
            else:
                self.walk(part, clause, None, None, joining=True)

    def emit(self, el, clause, role, phrase, joining):
        ref = re.match(r'^(\w+) (\d+):(\d+)!(\d+)', el.get('ref', ''))
        # An article the vowels imply but no letter writes (לָאוֹר, "to the light") has no text,
        # and an id of its own only by a letter added to its preposition's: it isn't shown.
        if not ref or not re.fullmatch(r'[no]\d{11,12}', el.get(XML_ID) or '') or not (el.text or '').strip():
            return
        uid = unit_id(el.get(XML_ID))
        greek = el.get(XML_ID).startswith('n')
        after = el.get('after') or ''
        if greek and not after.endswith(' '):
            after += ' '  # Greek words are always apart; MACULA gives a comma or ’ alone
        self.units.append(dict(
            id=uid, code=ref[1], chapter=int(ref[2]), verse=int(ref[3]), word=int(ref[4]), part=uid % 10,
            text=(el.text or '').strip(), after=after, cls=el.get('class') or '', role=role or None,
            phrase=phrase, clause=clause, lemma=el.get('lemma') or '', sentence=self.sentences,
            joins=joining or clause is None,
            refers=unit_ids(el.get('referent') or el.get('participantref')), subject=unit_ids(el.get('subjref')),
            frame=el.get('frame') or '', form=el.get('mood') or el.get('type') or '', lxx=el.get('greekstrong') or '',
            book=None, position=None, strong=None))

    def settle(self):
        """Puts the text in order (the trees put a word where its phrase is: Οἴδαμεν after δέ) and
        gives each joining word the clause it goes with."""
        self.units.sort(key=lambda u: u['id'])
        sentences = collections.defaultdict(list)
        for u in self.units:
            sentences[u['sentence']].append(u)
        for units in sentences.values():
            for i, u in enumerate(units):
                if not u['joins']:
                    continue
                before = next((x for x in reversed(units[:i]) if not x['joins']), None)
                after = next((x for x in units[i + 1:] if not x['joins']), None)
                if before and greek_key(u['lemma']) in self.POSTPOSITIVE:
                    u['clause'] = before['clause']
                elif after or before:
                    u['clause'] = (after or before)['clause']


def read_trees(paths):
    """Every sentence of the lowfat files, in order."""
    trees = Trees()
    for path in paths:
        for sentence in ET.parse(path).getroot().iter('sentence'):
            trees.sentence(sentence)
    trees.settle()
    return trees


def _place(unit, word):
    unit.update(book=word['book'], chapter=word['chapter'], verse=word['verse'], position=word['position'],
                strong=word['strong'])


def link_greek(units, step):
    """Joins MACULA's SBLGNT words to TAGNT's, book by book, in reading order: by spelling (accents
    aside), then, where the two differ (ἀλλ᾽ and ἀλλά, πᾶσιν and πᾶσι), by dictionary form. A word
    of one text that isn't in the other (a variant) stays unjoined."""
    stats = collections.Counter()
    by_book = collections.defaultdict(list)
    for u in units:
        by_book[BOOK[u['code']]].append(u)
    for book, us in by_book.items():
        words = step.get(book, [])
        stats['words'] += len(words)
        a, m = [greek_key(w['original']) for w in words], [greek_key(u['text']) for u in us]
        for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, a, m, autojunk=False).get_opcodes():
            if tag == 'equal':
                for k in range(i2 - i1):
                    _place(us[j1 + k], words[i1 + k])
                    stats['exact'] += 1
            elif tag == 'replace':
                la = [greek_key(words[i]['lemma']) for i in range(i1, i2)]
                lm = [greek_key(us[j]['lemma']) for j in range(j1, j2)]
                for block in difflib.SequenceMatcher(None, la, lm, autojunk=False).get_matching_blocks():
                    for k in range(block.size):
                        _place(us[j1 + block.b + k], words[i1 + block.a + k])
        _fill(us, book)
    stats['units'] = len(units)
    stats['linked'] = sum(1 for u in units if u['position'] is not None)
    stats['words_linked'] = stats['linked']
    return stats


def link_hebrew(units, step):
    """Joins MACULA's Hebrew morphemes to TAHOT's words by the place both give in the Hebrew text
    (book, Hebrew chapter and verse, word number), checking the letters agree. A verse whose words
    don't line up one for one is matched by letters."""
    stats = collections.Counter()
    verses = collections.OrderedDict()
    for u in units:
        verses.setdefault((BOOK[u['code']], u['chapter'], u['verse']), collections.OrderedDict()).setdefault(u['word'], []).append(u)
    stats['words'] = sum(len(ws) for ws in step.values())
    for (book, chapter, verse), words in verses.items():
        mine = list(words.values())
        theirs = step.get((book, chapter, verse), [])
        mk = [consonants(''.join(u['text'] for u in w)) for w in mine]
        tk = [consonants(w['original']) for w in theirs]
        if len(mine) == len(theirs):
            pairs = list(zip(range(len(mine)), range(len(theirs))))
        else:
            pairs = []
            for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, mk, tk, autojunk=False).get_opcodes():
                if tag == 'equal' or (tag == 'replace' and i2 - i1 == j2 - j1):
                    pairs += list(zip(range(i1, i2), range(j1, j2)))
        for i, j in pairs:
            for u in mine[i]:
                _place(u, theirs[j])
            stats['words_linked'] += 1
            stats['exact'] += mk[i] == tk[j]
    by_book = collections.defaultdict(list)
    for u in units:
        by_book[BOOK[u['code']]].append(u)
    for book, us in by_book.items():
        _fill(us, book)
    stats['units'] = len(units)
    stats['linked'] = sum(1 for u in units if u['position'] is not None)
    return stats


def _fill(units, book):
    """An unjoined word takes the verse of the joined word before it (or after it), so it shows
    with its neighbours."""
    last = None
    for u in units:
        if u['position'] is not None:
            last = u
        elif last:
            u.update(book=book, chapter=last['chapter'], verse=last['verse'])
    nxt = None
    for u in reversed(units):
        if u['position'] is not None:
            nxt = u
        elif u['book'] is None:
            u.update(book=book, chapter=nxt['chapter'] if nxt else u['chapter'], verse=nxt['verse'] if nxt else u['verse'])


# MARK: What the word card says (lane content-wordcard)

FRAME_ARGS = re.compile(r'\b(AA2|AA|A0|A1|A2)\s*:\s*([^A]*)')
FRAME_ORDER = {'doer': 0, 'what': 1, 'to': 2}


def frame_roles(frame):
    """MACULA's `frame` ("A0:n43003016005 A1:n43003016007", Hebrew "AA:0100…42; A0:0100…51;0100…61;") as
    (arg, role, [unit ids]) in the card's order, each role in a learner's words: A0 who does it, A1 whom
    or what, A2 and AA2 to or for whom. A Hebrew causer (AA, on the Hiphil: "Noah removed the covering")
    is who does it, its A0 then whom or what (to or for whom beside an A1), as the English reads. An
    unstated role (MACULA's id of zeros) is left out."""
    parts = []
    for arg, value in FRAME_ARGS.findall(frame or ''):
        ids = [unit_id(v) for v in re.findall(r'[no]?\d{11,12}', value) if int(v.lstrip('no'))]
        if ids:
            parts.append((arg, ids))
    args = {a for a, _ in parts}
    causer = 'AA' in args

    def role(arg):
        if arg == 'AA':
            return 'doer'
        if arg == 'A0':
            return ('to' if 'A1' in args else 'what') if causer else 'doer'
        return 'what' if arg == 'A1' else 'to'
    found = [(arg, role(arg), ids) for arg, ids in parts]
    return sorted(found, key=lambda f: FRAME_ORDER[f[1]])


ARTICLES = {'det', 'art'}


def frame_rows(units):
    """The roles of every verb with a frame, each target a word the English can name: an article
    gives way to the word it goes with; a clause (a finite verb, an infinitive, a participle without
    an article) is left out, since one word of it would name it wrongly."""
    by_id = {u['id']: u for u in units}
    phrases = collections.defaultdict(list)
    for u in units:
        if u['phrase']:
            phrases[u['phrase']].append(u)
    rows = []
    for u in units:
        if not u['frame']:
            continue
        seq = 0
        for arg, role, ids in frame_roles(u['frame']):
            seen = set()
            for i in ids:
                t = by_id.get(i)
                if t is None:
                    continue
                if t['cls'] in ARTICLES:
                    t = next((x for x in phrases.get(t['phrase'], []) if x['id'] > t['id'] and x['cls'] not in ARTICLES), None)
                    if t is None:
                        continue
                if t['cls'] == 'verb':
                    group = phrases.get(t['phrase'], [])
                    articled = any(x['cls'] in ARTICLES and x['id'] < t['id'] for x in group)
                    if not (t['form'].startswith('participle') and articled):
                        continue
                if t['id'] in seen or t['id'] == u['id']:
                    continue
                seen.add(t['id'])
                rows.append((u['id'], seq, arg, role, t['id']))
                seq += 1
    return rows


CONTENT_GRAMMAR = ('N-', 'V-', 'A-', 'ADV')


def greek_lexicon(step):
    """Each New Testament Strong's number (G1656) that names a thing, an action or a quality (a noun,
    verb, adjective or adverb in TAGNT, not an article, pronoun or particle), with its most used
    dictionary form and gloss there."""
    counts, kinds = collections.defaultdict(collections.Counter), collections.defaultdict(collections.Counter)
    for words in step.values():
        for w in words:
            if w.get('lemma'):
                counts[w['strong'][:5]][(w['lemma'], w.get('lexgloss', ''))] += 1
                kinds[w['strong'][:5]][w.get('grammar', '').startswith(CONTENT_GRAMMAR)] += 1
    return {strong: c.most_common(1)[0][0] for strong, c in counts.items() if kinds[strong].most_common(1)[0][0]}


# Words left off either end of the English naming a role's word ("of David" → "David", "the mountains
# of" → "mountains"); Swift's WordCardFacts.trimmed keeps the same list.
SMALL_WORDS = {'a', 'an', 'and', 'at', 'by', 'for', 'from', 'in', 'into', 'o', 'of', 'on', 'the', 'to', 'with'}


def english_name(words):
    """NASB95's words linked to a role's word, as the card names it: each word once, small words off
    either end; None when nothing is left."""
    words = list(dict.fromkeys(words))
    while words and words[0].lower() in SMALL_WORDS:
        words.pop(0)
    while words and words[-1].lower() in SMALL_WORDS:
        words.pop()
    return ' '.join(words) or None


LXX_CLASSES = {'noun', 'verb', 'adj', 'adv', 'num'}


def septuagint_rows(units, lexicon):
    """For each Hebrew word (STEPBible's), the Septuagint's word for its main part, from MACULA Hebrew's
    `greekstrong`, named by TAGNT's dictionary form and gloss: only a word the New Testament uses (so
    its study exists), never a name, a prefix, an article or a suffix. MACULA's own `greek` form isn't
    read: it swaps χ and ξ throughout (ἐχομολογεῖσθε, ξρηστός in Psalm 136:1)."""
    rows, done = [], set()
    for u in units:
        key = (u['book'], u['chapter'], u['verse'], u['position'])
        if u['position'] is None or key in done or u['cls'] not in LXX_CLASSES or u['form'] == 'proper':
            continue
        number = re.sub(r'\D', '', u['lxx'])
        if not number:
            continue
        strong = f'G{int(number):04d}'
        if strong not in lexicon:
            continue
        done.add(key)
        rows.append(key + (strong,))
    return rows


PROBABILITY = {'Factual': 'takes it as true', 'Very Likely': 'takes it as very likely', 'Likely': 'takes it as likely',
               'Neutral': 'leaves it open', 'Unlikely': 'takes it as unlikely', 'Very Unlikely': 'takes it as very unlikely',
               'Non-factual': 'takes it as not true'}
FORCE = {'Argue': 'an argument', 'Assert': 'a statement', 'Command': 'a command', 'Encourage': 'encouragement',
         'Exhort': 'an appeal', 'Instruct': 'an instruction', 'Mock': 'mockery', 'Permit': 'permission',
         'Promise': 'a promise', 'Question': 'a question', 'Rebuke': 'a rebuke', 'Request': 'a request', 'Warn': 'a warning'}
IF_WORDS = {'ει', 'εαν', 'καν', 'ειπερ', 'εανπερ'}


def if_line(probability, force):
    """CanIL's reading of an "if" as the speaker's stance, in plain words: "the speaker takes it as true ·
    a warning". Unknown values and "Not applicable" are left out; nothing when neither half is known."""
    stances = [PROBABILITY[p] for p in probability if p in PROBABILITY]
    stance = ''
    if stances:
        stance = 'the speaker ' + stances[0]
        for more in stances[1:]:
            stance += ' or ' + (more.replace('takes it as ', '') if more.startswith('takes') and stances[0].startswith('takes') else more)
    forces = ' and '.join(FORCE[f] for f in force if f in FORCE)
    return ' · '.join(x for x in (stance, forces) if x)


def conditional_rows(path, units):
    """Each conditional's "if" word (εἰ, ἐάν, κἄν…, and the μή of "unless" after it) with its line; a
    statement with two conditions and two readings gives each "if" its own."""
    by_id = {u['id']: u for u in units}
    rows = {}
    for c in json.loads(Path(path).read_text(encoding='utf-8')):
        protases = sorted((c.get('greek_protasis_words') or {}).items())
        probability, force = c.get('probability') or [], c.get('illocutionary_force') or []
        for i, (_, ids) in enumerate(protases):
            own = [probability[i]] if len(protases) > 1 and len(probability) == len(protases) else probability
            line = if_line(own, force)
            words = [by_id[unit_id(x)] for x in ids if re.fullmatch(r'n\d{11}', x) and unit_id(x) in by_id]
            if not line or not words:
                continue
            k = next((j for j, w in enumerate(words) if greek_key(w['lemma']) in IF_WORDS), None)
            chosen = [words[k]] if k is not None else [words[0]]
            if k is not None and k + 1 < len(words) and greek_key(words[k + 1]['lemma']) == 'μη':
                chosen.append(words[k + 1])
            for w in chosen:
                rows.setdefault(w['id'], (w['id'], line, c.get('reference', '')))
    return list(rows.values())


TITLES = {'king', 'queen', 'prophet', 'priest'}


def speaker_name(raw):
    """FCBH's character id as a reader would say it: "Peter (Simon)" → "Peter", "Jews, the" → "The Jews",
    "angels at Sodom, two" → "The two angels at Sodom", "Solomon, king" → "King Solomon", "Abimelech 1,
    king of the Philistines (in Gerar)" → "Abimelech, king of the Philistines", "disciples" → "The
    disciples". None for the writer's own narration ("narrator-JHN")."""
    name = (raw or '').strip()
    if not name or name.startswith('narrator'):
        return None
    if name == 'scripture':
        return 'Scripture'
    if name == 'Psalmist':
        return 'The psalmist'
    name = re.sub(r'\s*\([^)]*\)', '', name)
    name = re.sub(r'\s+\d+(?=,|$)', '', name).strip()
    head, comma, tail = name.rpartition(', ')
    if comma and tail in TITLES:
        name = f'{tail.capitalize()} {head}'
    elif comma and tail and ' ' not in tail:
        # A word FCBH put after the name ("Jews, the", "explorers, ten", "slave drivers, Egyptian").
        name = f'{tail} {head}'
        if tail.islower() and tail not in ('the', 'some'):
            name = 'the ' + name
    if name[:1].islower():
        name = ('' if name.startswith(('the ', 'some ')) else 'the ') + name
    return name[:1].upper() + name[1:]


SPEECH_KINDS = {'Normal', 'Dialogue', 'Quotation'}


def speech_rows(path):
    """The quotations NASB95's quotation marks bound, each a range of MACULA word ids with its speaker.
    Left out: implied speech (FCBH's Implicit: no quotation marks in NASB95), hypothetical speech ("if
    someone says…"), the writer's own narration, and ranges without both ends."""
    import csv
    rows = []
    with open(path, encoding='utf-8', newline='') as handle:
        for r in csv.DictReader(handle, delimiter='\t'):
            start, end = (r.get('CLEAR START') or '').strip(), (r.get('CLEAR END') or '').strip()
            if r.get('QUOTE TYPE') not in SPEECH_KINDS or not re.fullmatch(r'[no]\d{11,12}', start) \
                    or not re.fullmatch(r'[no]\d{11,12}', end):
                continue
            speaker = speaker_name(r.get('SPEAKER (FCBH)'))
            if not speaker:
                continue
            alternate = speaker_name(r.get('ALT SPEAKER (FCBH)'))
            rows.append((unit_id(start), unit_id(end), speaker, alternate if alternate != speaker else None,
                         'scripture' if speaker == 'Scripture' else 'speech'))
    return rows


def speaking(speaker, alternate=None):
    """The card's words for who is speaking: "Jesus speaking", "God speaking (or Ezekiel)", "Quoting Scripture"."""
    if speaker == 'Scripture':
        return 'Quoting Scripture'
    return f'{speaker} speaking' + (f' (or {alternate})' if alternate else '')


# MARK: ETCBC's BHSA (Text-Fabric files)

def _nodes(spec):
    found = []
    for part in spec.split(','):
        a, _, b = part.partition('-')
        found.extend(range(int(a), int(b or a) + 1))
    return found


def _tf_lines(path):
    with open(path, encoding='utf-8') as handle:
        header = True
        for line in handle:
            line = line.rstrip('\n')
            if header:
                if line.startswith('@'):
                    continue
                header = False
                if not line:
                    continue
            yield line


def _unescape(value):
    return value.replace('\\t', '\t').replace('\\n', '\n').replace('\\\\', '\\')


def tf_feature(path, keep=None):
    """A node feature: {node: value}, for nodes `keep` accepts (all when None)."""
    values, node = {}, 0
    for line in _tf_lines(path):
        if '\t' in line:
            spec, value = line.split('\t', 1)
            nodes = _nodes(spec)
        else:
            nodes, value = [node + 1], line
        node = nodes[-1]
        value = _unescape(value)
        for n in nodes:
            if keep is None or keep(n):
                values[n] = value
    return values


def tf_edges(path, first=1, keep=None):
    """An edge feature without values (oslots, mother): {from: [to…]}. Nodes without a from-node
    follow on from the one before; oslots starts after the last slot."""
    edges, node = {}, first - 1
    for line in _tf_lines(path):
        fields = line.split('\t')
        if len(fields) >= 2 and fields[0]:
            nodes, targets = _nodes(fields[0]), _nodes(fields[1])
        else:
            nodes, targets = [node + 1], _nodes(fields[-1])
        node = nodes[-1]
        for n in nodes:
            if keep is None or keep(n):
                edges[n] = targets
    return edges


BHSA_BOOKS = dict(zip(
    ['Genesis', 'Exodus', 'Leviticus', 'Numeri', 'Deuteronomium', 'Josua', 'Judices', 'Ruth', 'Samuel_I', 'Samuel_II',
     'Reges_I', 'Reges_II', 'Chronica_I', 'Chronica_II', 'Esra', 'Nehemia', 'Esther', 'Iob', 'Psalmi', 'Proverbia',
     'Ecclesiastes', 'Canticum', 'Jesaia', 'Jeremia', 'Threni', 'Ezechiel', 'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadia',
     'Jona', 'Micha', 'Nahum', 'Habakuk', 'Zephania', 'Haggai', 'Sacharia', 'Maleachi'], wordstudy.BOOKS[:39]))


def read_bhsa(folder, step):
    """BHSA's words, phrases, clauses and clause atoms, the words joined to TAHOT's: BHSA writes
    each prefix as a word of its own, so its words run together (nothing between them) up to a
    space or maqaf, and that is one of TAHOT's, numbered from the verse's start."""
    tf = Path(folder) / BHSA_DIR / 'tf' / BHSA_VERSION
    ranges = {}
    for line in _tf_lines(tf / 'otype.tf'):
        spec, kind = line.split('\t')
        a, _, b = spec.partition('-')
        ranges[kind] = (int(a), int(b or a))
    slots = ranges['word'][1]
    wanted = {k: ranges[k] for k in ('book', 'verse', 'phrase', 'clause', 'clause_atom')}

    def kind(n):
        for k, (a, b) in wanted.items():
            if a <= n <= b:
                return k
        return None
    in_any = lambda n: kind(n) is not None
    oslots = tf_edges(tf / 'oslots.tf', first=slots + 1, keep=in_any)
    text = tf_feature(tf / 'g_word_utf8.tf', keep=lambda n: n <= slots)
    trailer = tf_feature(tf / 'trailer_utf8.tf', keep=lambda n: n <= slots)
    book = tf_feature(tf / 'book.tf')
    chapter, verse = tf_feature(tf / 'chapter.tf'), tf_feature(tf / 'verse.tf')
    is_phrase = lambda n: wanted['phrase'][0] <= n <= wanted['phrase'][1]
    is_clause = lambda n: wanted['clause'][0] <= n <= wanted['clause'][1]
    is_atom = lambda n: wanted['clause_atom'][0] <= n <= wanted['clause_atom'][1]
    function = tf_feature(tf / 'function.tf', keep=is_phrase)
    typ = tf_feature(tf / 'typ.tf', keep=lambda n: is_phrase(n) or is_clause(n) or is_atom(n))
    rela = tf_feature(tf / 'rela.tf', keep=lambda n: is_phrase(n) or is_clause(n))
    ckind, txt, domain = (tf_feature(tf / f'{f}.tf', keep=is_clause) for f in ('kind', 'txt', 'domain'))
    code, tab = tf_feature(tf / 'code.tf', keep=is_atom), tf_feature(tf / 'tab.tf', keep=is_atom)
    mother = tf_edges(tf / 'mother.tf', keep=is_clause)
    # Each verse's book: the book whose slots it starts in.
    starts = sorted((s[0], BHSA_BOOKS.get(book.get(n), '')) for n, s in oslots.items() if kind(n) == 'book')
    keys = [s for s, _ in starts]
    words = {}
    phrase_of, clause_of, atom_of = {}, {}, {}
    for n, s in oslots.items():
        k = kind(n)
        target = {'phrase': phrase_of, 'clause': clause_of, 'clause_atom': atom_of}.get(k)
        if target is not None:
            for slot in s:
                target[slot] = n
    stats = collections.Counter()
    for n in sorted(x for x in oslots if kind(x) == 'verse'):
        s = oslots[n]
        name = starts[bisect.bisect_right(keys, s[0]) - 1][1]
        ch, vs = int(chapter.get(n, 0)), int(verse.get(n, 0))
        theirs = step.get((name, ch, vs), [])
        printed, current = [], []
        for slot in s:
            current.append(slot)
            if trailer.get(slot, ''):
                printed.append(current)
                current = []
        if current:
            printed.append(current)
        mk = [consonants(''.join(text.get(x, '') for x in p)) for p in printed]
        tk = [consonants(w['original']) for w in theirs]
        if len(printed) == len(theirs):
            pairs = list(zip(range(len(printed)), range(len(theirs))))
        else:
            pairs = []
            for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(None, mk, tk, autojunk=False).get_opcodes():
                if tag == 'equal' or (tag == 'replace' and i2 - i1 == j2 - j1):
                    pairs += list(zip(range(i1, i2), range(j1, j2)))
        joined = dict(pairs)
        stats['printed'] += len(printed)
        for i, p in enumerate(printed):
            w = theirs[joined[i]] if i in joined else None
            if w:
                stats['linked'] += 1
                stats['exact'] += mk[i] == tk[joined[i]]
            for part, slot in enumerate(p):
                words[slot] = dict(slot=slot, book=name, chapter=w['chapter'] if w else ch, verse=w['verse'] if w else vs,
                                   position=w['position'] if w else None, part=part, text=text.get(slot, ''),
                                   after=trailer.get(slot, ''), phrase=phrase_of.get(slot), clause=clause_of.get(slot),
                                   atom=atom_of.get(slot))
    stats['words'] = sum(len(ws) for ws in step.values())
    phrases = [(n, function.get(n), typ.get(n), rela.get(n)) for n in sorted(x for x in oslots if kind(x) == 'phrase')]
    clauses = [(n, typ.get(n), ckind.get(n), rela.get(n), txt.get(n), domain.get(n), (mother.get(n) or [None])[0])
               for n in sorted(x for x in oslots if kind(x) == 'clause')]
    atoms = [(n, clause_of.get(oslots[n][0]), int(tab.get(n) or 0), typ.get(n), code.get(n))
             for n in sorted(x for x in oslots if kind(x) == 'clause_atom')]
    return [words[s] for s in sorted(words)], phrases, clauses, atoms, stats


# MARK: Building

def build(home, folder, log=print):
    """linguistics.sqlite3 from the downloads (MACULA, BHSA) and STEPBible's TAHOT and TAGNT."""
    folder = Path(folder).expanduser()
    step_dir = folder / 'STEPBible'
    greek_files = sorted((folder / GREEK_DIR / 'SBLGNT' / 'lowfat').glob('[0-9][0-9]-*.xml'))
    hebrew_files = sorted((folder / HEBREW_DIR / 'WLC' / 'lowfat').glob('[0-9][0-9]-*.xml'))
    if not greek_files or not hebrew_files or not list(step_dir.glob('TAGNT*.txt')):
        raise ValueError('That folder needs MACULA/ (python3 -m server.syntax FOLDER downloads it) and STEPBible/')
    target = database(home)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    try:
        db.executescript(SCHEMA)
        clause_base = phrase_base = 0
        tagnt = step_greek(step_dir)
        lexicon = greek_lexicon(tagnt)
        greek_units = []
        for source, files, step, link in [('macula-hebrew', hebrew_files, step_hebrew(step_dir), link_hebrew),
                                          ('macula-greek', greek_files, tagnt, link_greek)]:
            trees = read_trees(files)
            stats = link(trees.units, step)
            frames = frame_rows(trees.units)
            db.executemany('INSERT INTO frames VALUES(?,?,?,?,?)', frames)
            extra = f'; {len({f[0] for f in frames}):,} verbs with who does it'
            if source == 'macula-hebrew':
                lxx = septuagint_rows(trees.units, lexicon)
                db.executemany('INSERT OR IGNORE INTO septuagint VALUES(?,?,?,?,?)', lxx)
                db.executemany('INSERT INTO greek_words VALUES(?,?,?)',
                               ((k, *lexicon[k]) for k in sorted({r[4] for r in lxx})))
                extra += f', {len(lxx):,} words with the Septuagint\'s word'
            else:
                greek_units = trees.units
            language = SOURCES[source][1]
            db.executemany('INSERT INTO units VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)', (
                (u['id'], u['book'], u['chapter'], u['verse'], u['position'], u['part'], u['strong'], u['text'], u['after'],
                 u['cls'], u['role'], u['phrase'] and u['phrase'] + phrase_base, u['clause'] and u['clause'] + clause_base,
                 u['refers'] or None, u['subject'] or None) for u in trees.units))
            db.executemany('INSERT INTO clauses VALUES(?,?,?,?,?,?,?)', (
                (c['id'] + clause_base, language, c['parent'] and c['parent'] + clause_base, c['depth'], c['role'], c['inside'],
                 c['rule']) for c in trees.clauses))
            _source(db, source, stats)
            log(f"{SOURCES[source][0]}: {stats['units']:,} {'morphemes' if language == 'H' else 'words'}, "
                f"{len(trees.clauses):,} clauses; {stats['linked'] / stats['units']:.2%} joined to STEPBible's words "
                f"({stats['words_linked']:,} of its {stats['words']:,} words, {stats['exact']:,} spelled alike){extra}")
            clause_base += trees.next_clause
            phrase_base += trees.phrases
        if (folder / BHSA_DIR / 'tf' / BHSA_VERSION / 'oslots.tf').exists():
            words, phrases, clauses, atoms, stats = read_bhsa(folder, step_hebrew(step_dir))
            db.executemany('INSERT INTO bhsa_words VALUES(?,?,?,?,?,?,?,?,?,?,?)', (
                (w['slot'], w['book'], w['chapter'], w['verse'], w['position'], w['part'], w['text'], w['after'], w['phrase'],
                 w['clause'], w['atom']) for w in words))
            db.executemany('INSERT INTO bhsa_phrases VALUES(?,?,?,?)', phrases)
            db.executemany('INSERT INTO bhsa_clauses VALUES(?,?,?,?,?,?,?)', clauses)
            db.executemany('INSERT INTO bhsa_atoms VALUES(?,?,?,?,?)', atoms)
            _source(db, 'bhsa', dict(units=len(words), linked=sum(1 for w in words if w['position'] is not None),
                                     words=stats['words'], words_linked=stats['linked'], exact=stats['exact']))
            log(f"ETCBC BHSA: {len(words):,} words in {stats['printed']:,} printed words, {len(clauses):,} clauses; "
                f"{stats['linked'] / stats['printed']:.2%} joined to TAHOT's words ({stats['exact']:,} spelled alike)")
        conditionals = folder / CONDITIONALS_DIR / CONDITIONALS_FILE
        if conditionals.exists():
            rows = conditional_rows(conditionals, greek_units)
            db.executemany('INSERT INTO conditional_words VALUES(?,?,?)', rows)
            _source(db, 'nt-conditionals', dict(units=len(rows), linked=len(rows), words=0, words_linked=0, exact=0))
            log(f"{SOURCES['nt-conditionals'][0]}: {len(rows):,} “if” words")
        speakers = folder / SPEAKERS_DIR / SPEAKERS_FILE
        if speakers.exists():
            rows = speech_rows(speakers)
            db.executemany('INSERT INTO speeches VALUES(?,?,?,?,?)', rows)
            _source(db, 'speaker-quotations', dict(units=len(rows), linked=len(rows), words=0, words_linked=0, exact=0))
            log(f"{SOURCES['speaker-quotations'][0]}: {len(rows):,} quotations with a speaker")
        db.executemany('INSERT INTO labels VALUES(?,?,?)', labels())
        db.executescript(INDEXES)
        db.commit()
        db.execute('VACUUM')
    finally:
        db.close()
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return target.stat().st_size


def _source(db, source, stats):
    name, language, licence, attribution, url = SOURCES[source]
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?,?,?)', (
        source, name, language, licence, attribution, url, stats['units'], stats['linked'], stats['words'],
        stats['words_linked'], stats['exact']))


# MARK: Reading (wol, MCP; the apps read the same tables in Swift, Model/Syntax.swift)

def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def label_map(db):
    return {(r['field'], r['code']): r['label'] for r in db.execute('SELECT * FROM labels')}


def describe(clause, labels):
    """A clause's place, in words: "main clause", "object clause", "clause within the subject"."""
    if clause is None:
        return ''
    if clause['role']:
        return f"{labels.get(('role', clause['role']), clause['role'])} clause"
    if clause['inside']:
        return f"clause within the {labels.get(('role', clause['inside']), clause['inside'])}"
    return 'main clause' if clause['parent'] is None else 'clause within the one above'


def _word_text(units):
    """Units as printed: each followed by what follows it (a space, punctuation, maqaf, or nothing
    inside a Hebrew word)."""
    return ''.join(u['text'] + (u['after'] or '') for u in units).strip()


def outline(home, book, chapter, start, end, library=None):
    """The clause outline of verses (one chapter): each line a clause, or the part of one before
    another interrupts it, with its depth, its place in words and its words; and the referents of
    its pronouns and implied subjects. With the library's BSB tables, each line's English in the
    BSB's own order. Hebrew adds BHSA's clause atoms, apart."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        labels = label_map(db)
        rows = db.execute('''SELECT u.*, c.depth, c.role AS clause_role, c.inside, c.parent, c.rule FROM units u
            LEFT JOIN clauses c ON c.id=u.clause WHERE u.book=? AND u.chapter=? AND u.verse BETWEEN ? AND ? ORDER BY u.id''',
                          (book, chapter, start, end)).fetchall()
        lines, seen = [], set()
        for r in rows:
            if not lines or lines[-1]['clause'] != r['clause']:
                clause = None if r['clause'] is None else dict(role=r['clause_role'], inside=r['inside'], parent=r['parent'])
                lines.append(dict(clause=r['clause'], depth=r['depth'] or 0, place=describe(clause, labels),
                                  resumes=r['clause'] in seen, verse=r['verse'], units=[]))
                seen.add(r['clause'])
            lines[-1]['units'].append(r)
        least = min((ln['depth'] for ln in lines), default=0)
        language = 'H' if rows and rows[0]['id'] < 400_000_000_000 else 'G'
        english = _bsb_lines(library, book, chapter, start, end, lines, language == 'H') if library else {}
        out = []
        for i, ln in enumerate(lines):
            out.append(dict(depth=ln['depth'] - least, place=ln['place'], resumes=ln['resumes'], verse=ln['verse'],
                            original=_word_text(ln['units']), english=english.get(i, ''),
                            words=[dict(text=u['text'], role=labels.get(('role', u['role'])) if u['role'] else None,
                                        verse=u['verse'], position=u['position'], strong=u['strong']) for u in ln['units']]))
        referents = _referents(db, rows, home)
        bhsa = _bhsa_lines(db, book, chapter, start, end, labels) if language == 'H' else []
        sources = {r['id']: dict(r) for r in db.execute('SELECT * FROM sources')}
    finally:
        db.close()
    source = sources.get('macula-hebrew' if language == 'H' else 'macula-greek', {})
    return {'installed': True, 'language': language, 'lines': out, 'referents': referents, 'bhsa': bhsa,
            'source': source.get('name'), 'attribution': source.get('attribution'),
            'bhsa_attribution': sources.get('bhsa', {}).get('attribution') if bhsa else None}


def _referents(db, rows, home):
    """Who each pronoun (or a verb's implied subject) refers to, as MACULA's annotators read it."""
    wanted = sorted({int(x) for r in rows for x in f"{r['refers'] or ''} {r['subject'] or ''}".split()})
    targets = {}
    found_rows = db.execute(f"SELECT * FROM units WHERE id IN ({','.join('?' * len(wanted))})", wanted).fetchall() if wanted else []
    for t in found_rows:
        whole = db.execute('SELECT text, after FROM units WHERE book=? AND chapter=? AND verse=? AND position=? ORDER BY id',
                           (t['book'], t['chapter'], t['verse'], t['position'])).fetchall() if t['position'] else [t]
        targets[t['id']] = dict(text=t['text'], word=''.join(w['text'] for w in whole), book=t['book'], chapter=t['chapter'], verse=t['verse'],
                                position=t['position'], strong=t['strong'],
                                reference=f"{t['book']} {t['chapter']}:{t['verse']}")
    glosses = _glosses(home, targets.values())
    for t in targets.values():
        t['gloss'] = glosses.get((t['book'], t['chapter'], t['verse'], t['position']), '')
    found = []
    for r in rows:
        for kind, value in (('pronoun', r['refers']), ('implied subject', r['subject'])):
            to = [targets[int(x)] for x in (value or '').split() if int(x) in targets]
            if to:
                found.append(dict(text=r['text'], verse=r['verse'], position=r['position'], kind=kind, refers_to=to))
    return found


def _glosses(home, targets):
    """STEPBible's gloss of each target word, when the word study is loaded."""
    if not wordstudy.installed(home):
        return {}
    words = wordstudy.connect_words(home)
    found = {}
    try:
        for key in {(t['book'], t['chapter'], t['verse'], t['position']) for t in targets}:
            row = words.execute('SELECT gloss FROM words WHERE book=? AND chapter=? AND verse=? AND position=?', key).fetchone()
            if row:
                found[key] = row[0] or ''
    finally:
        words.close()
    return found


def _bsb_lines(library, book, chapter, start, end, lines, hebrew):
    path = Path(library)
    if not path.exists():
        return {}
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        if not db.execute("SELECT 1 FROM sqlite_master WHERE name='bsb_words'").fetchone():
            return {}
        bsb = db.execute('''SELECT verse, position, original, strong, english, punct FROM bsb_words
            WHERE book=? AND chapter=? AND verse BETWEEN ? AND ? ORDER BY verse, original_order''',
                         (book, chapter, start, end)).fetchall()
    finally:
        db.close()
    return assign_english(lines, bsb, hebrew)


def lcs_pairs(a, b, same):
    """The pairs (i, j) of a longest common subsequence of `a` and `b` (`same` says when two
    match), taking the earliest pairing where there's a choice. Model/Syntax.swift's `pairs` is the
    same algorithm, so the apps and `wol` pair alike."""
    n, m = len(a), len(b)
    table = [[0] * (m + 1) for _ in range(n + 1)]
    for i in range(n - 1, -1, -1):
        for j in range(m - 1, -1, -1):
            table[i][j] = table[i + 1][j + 1] + 1 if same(a[i], b[j]) else max(table[i + 1][j], table[i][j + 1])
    pairs, i, j = [], 0, 0
    while i < n and j < m:
        if same(a[i], b[j]) and table[i][j] == table[i + 1][j + 1] + 1:
            pairs.append((i, j))
            i, j = i + 1, j + 1
        elif table[i + 1][j] >= table[i][j + 1]:
            i += 1
        else:
            j += 1
    return pairs


def assign_english(lines, bsb, hebrew):
    """Each line's English in the BSB's order, {line index: English}. In each verse the BSB's words
    (rows of verse, position, original, Strong's number, English, punctuation, in the original's
    order) are paired with STEPBible's in order, a pair being the same Strong's number or the same
    spelling (STEPBible numbers οἶδα G6063, the BSB G1492), and each goes to the line holding its
    partner; a BSB word with none (a variant the BSB follows, ὁ θεός in Romans 8:28) goes with the
    word before it. Model/Syntax.swift does the same."""
    key = consonants if hebrew else greek_key
    words = {}
    for i, ln in enumerate(lines):
        for u in ln['units']:
            if u['position'] is None:
                continue
            w = words.setdefault((u['verse'], u['position']), dict(line=i, size=-1, strong=(u['strong'] or '')[:5], text=''))
            w['text'] += u['text']
            # A word split across lines (a leading וְ) goes with its longest part.
            if len(u['text']) > w['size']:
                w['line'], w['size'] = i, len(u['text'])
    mine = collections.defaultdict(list)
    for (verse, _), w in sorted(words.items()):
        w['key'] = key(w['text'])
        mine[verse].append(w)
    theirs = collections.defaultdict(list)
    for r in bsb:
        theirs[r[0]].append(dict(position=r[1], key=key(r[2] or ''), strong=(r[3] or '')[:5], english=r[4] or '',
                                 punct=r[5] or ''))
    same = lambda t, w: bool((t['strong'] and t['strong'] == w['strong']) or (t['key'] and t['key'] == w['key']))
    placed, last = collections.defaultdict(list), None
    for verse in sorted(theirs):
        rows, partners = theirs[verse], mine.get(verse, [])
        paired = dict(lcs_pairs(rows, partners, same))
        first = next((partners[paired[k]]['line'] for k in range(len(rows)) if k in paired), last)
        for k, t in enumerate(rows):
            if k in paired:
                last = partners[paired[k]]['line']
            line = last if last is not None else first
            if line is None or t['english'] in ('', '-', 'vvv'):
                continue
            placed[line].append((verse, t['position'], t['english'] + t['punct']))
    return {i: ' '.join(e for _, _, e in sorted(found)) for i, found in placed.items()}


def _bhsa_lines(db, book, chapter, start, end, labels):
    """BHSA's clause atoms of the verses, with its own indentation (`tab`), clause type, kind,
    relation and text type, and each phrase's function: its analysis, shown apart from MACULA's."""
    rows = db.execute('''SELECT w.*, a.tab, a.typ AS atom_typ, c.kind, c.rela, c.txt, p.function, p.typ AS phrase_typ
            FROM bhsa_words w LEFT JOIN bhsa_atoms a ON a.id=w.atom LEFT JOIN bhsa_clauses c ON c.id=w.clause
            LEFT JOIN bhsa_phrases p ON p.id=w.phrase
            WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ? ORDER BY w.slot''', (book, chapter, start, end)).fetchall()
    out = []
    for r in rows:
        if not out or out[-1]['atom'] != r['atom']:
            out.append(dict(atom=r['atom'], tab=r['tab'] or 0, verse=r['verse'],
                            type=labels.get(('bhsa.typ', r['atom_typ']), r['atom_typ'] or ''),
                            kind=labels.get(('bhsa.kind', r['kind']), r['kind'] or ''),
                            relation=labels.get(('bhsa.rela', r['rela']), '') if r['rela'] else '',
                            text_type=' within '.join(labels.get(('bhsa.txt', c), c) for c in reversed((r['txt'] or '').strip('?'))),
                            units=[], phrases=[]))
        line = out[-1]
        line['units'].append(r)
        if not line['phrases'] or line['phrases'][-1]['id'] != r['phrase']:
            line['phrases'].append(dict(id=r['phrase'], units=[],
                                        function=labels.get(('bhsa.function', r['function']), r['function'] or ''),
                                        type=labels.get(('bhsa.typ', r['phrase_typ']), r['phrase_typ'] or '')))
        line['phrases'][-1]['units'].append(r)
    for line in out:
        line['original'] = _word_text(line.pop('units'))
        line.pop('atom')
        for p in line['phrases']:
            p['text'] = _word_text(p.pop('units'))
            p.pop('id')
    return out


def word(home, book, chapter, verse, position):
    """One of the app's words (a STEPBible word): each of its units' role, phrase and clause, and
    who it refers to; for Hebrew, BHSA's phrase and clause too."""
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        labels = label_map(db)
        units = db.execute('SELECT * FROM units WHERE book=? AND chapter=? AND verse=? AND position=? ORDER BY id',
                           (book, chapter, verse, position)).fetchall()
        parts = []
        for u in units:
            clause = db.execute('SELECT * FROM clauses WHERE id=?', (u['clause'],)).fetchone() if u['clause'] else None
            phrase = db.execute('SELECT * FROM units WHERE phrase=? ORDER BY id', (u['phrase'],)).fetchall() if u['phrase'] else []
            members = db.execute('SELECT * FROM units WHERE clause=? ORDER BY id', (u['clause'],)).fetchall() if u['clause'] else []
            parts.append(dict(text=u['text'], kind=labels.get(('class', u['class']), u['class']),
                              role=labels.get(('role', u['role'])) if u['role'] else None, phrase=_word_text(phrase),
                              clause=_word_text(members), place=describe(clause, labels)))
        referents = _referents(db, units, home)
        bhsa = [dict(text=r['text'], function=labels.get(('bhsa.function', r['function']), r['function']),
                     phrase=labels.get(('bhsa.typ', r['ptyp']), r['ptyp']), clause=labels.get(('bhsa.typ', r['typ']), r['typ']),
                     kind=labels.get(('bhsa.kind', r['kind']), r['kind']))
                for r in db.execute('''SELECT w.text, p.function, p.typ AS ptyp, c.typ, c.kind FROM bhsa_words w
                    LEFT JOIN bhsa_phrases p ON p.id=w.phrase LEFT JOIN bhsa_clauses c ON c.id=w.clause
                    WHERE w.book=? AND w.chapter=? AND w.verse=? AND w.position=? ORDER BY w.slot''',
                                    (book, chapter, verse, position))]
    finally:
        db.close()
    return {'installed': True, 'parts': parts, 'referents': referents, 'bhsa': bhsa}


def _has(db, table):
    return db.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name=?", (table,)).fetchone() is not None


def word_facts(home, book, chapter, start, end):
    """What the word card says of each word of the verses (lane content-wordcard), by (verse, position):
    `roles` (who does it, whom or what, to or for whom: each target's place, its original and who a
    pronoun target refers to), `septuagint` (the Septuagint's word: strong, lemma, gloss), `if` (CanIL's
    reading of an "if") and `speaker` (who is speaking, by NASB95's quotation marks). Empty without the
    file or an older one."""
    if not installed(home):
        return {}
    db = connect(home)
    found = collections.defaultdict(dict)
    try:
        if not _has(db, 'frames'):
            return {}
        labels = label_map(db)
        units = db.execute('SELECT * FROM units WHERE book=? AND chapter=? AND verse BETWEEN ? AND ? AND position IS NOT NULL '
                           'ORDER BY id', (book, chapter, start, end)).fetchall()

        def place(unit_id):
            t = db.execute('SELECT * FROM units WHERE id=?', (unit_id,)).fetchone()
            if not t or t['position'] is None:
                return None
            whole = db.execute('SELECT text FROM units WHERE book=? AND chapter=? AND verse=? AND position=? ORDER BY id',
                               (t['book'], t['chapter'], t['verse'], t['position'])).fetchall()
            return dict(book=t['book'], chapter=t['chapter'], verse=t['verse'], position=t['position'], text=t['text'],
                        word=''.join(w['text'] for w in whole), cls=t['class'], refers=t['refers'])
        for u in units:
            key = (u['verse'], u['position'])
            for f in db.execute('SELECT * FROM frames WHERE unit=? ORDER BY seq', (u['id'],)):
                t = place(f['target'])
                if not t:
                    continue
                refers = [r for r in (place(int(x)) for x in (t.pop('refers') or '').split()) if r]
                for r in refers:
                    r.pop('refers', None)
                found[key].setdefault('roles', []).append(dict(role=f['role'], label=labels.get(('frame', f['role']), f['role']),
                                                               target=t, refers_to=refers))
            row = db.execute('SELECT line FROM conditional_words WHERE unit=?', (u['id'],)).fetchone()
            if row:
                found[key]['if'] = row['line']
            if 'speaker' not in found[key]:
                speech = db.execute('SELECT speaker, alternate FROM speeches WHERE start<=? AND end>=? ORDER BY end-start LIMIT 1',
                                    (u['id'], u['id'])).fetchone()
                if speech:
                    found[key]['speaker'] = speaking(speech['speaker'], speech['alternate'])
        for r in db.execute('SELECT s.verse, s.position, s.strong, g.lemma, g.gloss FROM septuagint s JOIN greek_words g ON g.strong=s.strong '
                            'WHERE s.book=? AND s.chapter=? AND s.verse BETWEEN ? AND ?', (book, chapter, start, end)):
            found[(r['verse'], r['position'])]['septuagint'] = dict(strong=r['strong'], lemma=r['lemma'], gloss=r['gloss'])
    finally:
        db.close()
    return dict(found)


def main(argv=None):
    parser = argparse.ArgumentParser(description='Download MACULA and BHSA and build linguistics.sqlite3 for Words of Life.')
    parser.add_argument('folder', type=Path, help='the downloads folder ("~/Downloads/Words of Life data"), with STEPBible/ in it')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--no-fetch', action='store_true', help="build from what's downloaded, fetching nothing")
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    log = lambda line: print(line, flush=True)
    if not args.no_fetch:
        fetch(args.folder, log)
    size = build(home, args.folder, log)
    print(f'Wrote {database(home)} ({size / 1e6:.0f} MB).')
    return 0


if __name__ == '__main__':
    sys.exit(main())
