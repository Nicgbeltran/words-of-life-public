"""Textual variants: where the Hebrew and Greek texts behind the translations differ, from four
open sources kept apart, because they are different kinds of evidence:

- **Editorial ratings**: the UBS Hebrew Old Testament Text Project (HOTTP, CC BY-SA 4.0), a
  committee's preliminary and interim report on difficult Old Testament readings. Each entry gives
  the readings, rates the one the committee preferred A to D, and names the factors that explain
  the others. Its references count Hebrew verses; they are renumbered to English ones with
  STEPBible's TAHOT, as for the UBS dictionaries.
- **Edition comparisons**: the SBL Greek New Testament's apparatus (CC BY 4.0, Joey McCollum's TEI
  edition, which corrects the 2010 files), comparing SBLGNT with the printed editions of Westcott
  and Hort, Tregelles, the Greek behind the NIV and Robinson–Pierpont; and the edition readings
  STEPBible's TAGNT carries (CC BY 4.0) that the word study leaves out (NA28, NA27, Tyndale House,
  SBL, WH, Tregelles, TR, Byzantine). Both compare printed editions, not manuscripts.
- **Manuscript witnesses**: the Center for New Testament Restoration's transcriptions of the early
  Greek manuscripts and quotations (CC BY-SA 4.0, Alan Bunning), verse by verse, in its Manuscript
  Encoding Specification (MES). The transcription is kept as it is, and shown in the usual
  epigraphic way: lost letters in [brackets], damaged letters with a dot below, sacred names and
  numbers with their overline, corrections with the hand that made them. A verse a fragment
  doesn't reach is simply not there: only a verse marked absent in a surviving manuscript is.

Reference data, like the library: `variants.sqlite3` beside the study, never exported, built again
from the downloads at any time:

    python3 -m server.opendata "$HOME/Downloads/Words of Life data"
    python3 -m server.variants "$HOME/Downloads/Words of Life data"

SBLGNT's own text also goes into the library as a Greek text to compare (`load_bible`, called by
`server.library`). NASB95 stays the text studied: nothing here fills or changes it.
"""
import argparse
import html
import json
import os
import re
import sqlite3
import sys
import zipfile
from pathlib import Path
import xml.etree.ElementTree as ET

from server.wordstudy import BOOK as STEP_BOOK, BOOKS, ENGLISH, WORD_LINE

# Pinned to the commits checked on 2026-10-07.
HOTTP_COMMIT = '55129c515042fb6fd4bfc6fa9f7ea0310842e721'
SBLGNT_COMMIT = '2a95589b2a9cb9b8bda5372650c7f55745ceecad'
CNTR_COMMIT = '4e743a41a4b2ca010ece53229cd272aa59b1efe6'
_HOTTP = f'https://raw.githubusercontent.com/ubsicap/ubs-open-license/{HOTTP_COMMIT}/HOTTP/'
_SBLGNT = f'https://raw.githubusercontent.com/jjmccollum/sblgnt-tei/{SBLGNT_COMMIT}/'
CNTR_ZIP = f'Variants/CNTR/transcriptions-{CNTR_COMMIT[:7]}.zip'
DOWNLOADS = {
    'Variants/HOTTP/HOTTP.XML': _HOTTP + 'HOTTP.XML',
    'Variants/HOTTP/HOTTP-FACTORS-EN.HTML': _HOTTP + 'HOTTP-FACTORS-EN.HTML',
    'Variants/HOTTP/HOTTP-RATINGS-EN.HTML': _HOTTP + 'HOTTP-RATINGS-EN.HTML',
    'Variants/HOTTP/README.md': _HOTTP + 'README.md',
    'Variants/HOTTP/LICENSE.md': _HOTTP + 'LICENSE.md',
    'Variants/SBLGNT/sblgnt_tei.xml': _SBLGNT + 'xml/sblgnt_tei.xml',
    'Variants/SBLGNT/README.md': _SBLGNT + 'README.md',
    'Variants/SBLGNT/LICENSE': _SBLGNT + 'LICENSE',
    'Variants/SBLGNT/SBL_Errata.txt': _SBLGNT + 'SBL_Errata.txt',
    CNTR_ZIP: f'https://codeload.github.com/Center-for-New-Testament-Restoration/transcriptions/zip/{CNTR_COMMIT}',
}

HOTTP_LICENCE = ('CC BY-SA 4.0. Preliminary and Interim Report on the Hebrew Old Testament Text Project, '
                 '© United Bible Societies 1973–1980, 2003–2023 (github.com/ubsicap/ubs-open-license, HOTTP)')
SBLGNT_LICENCE = ('CC BY 4.0. The Greek New Testament: SBL Edition, © 2010 Society of Biblical Literature and Logos Bible '
                  'Software; text and apparatus as corrected and encoded in TEI by Joey McCollum (github.com/jjmccollum/sblgnt-tei)')
TAGNT_LICENCE = ('CC BY 4.0. Translators Amalgamated Greek NT, STEPBible.org (Tyndale House, Cambridge); '
                 'its edition readings, regrouped by verse')
CNTR_LICENCE = ('CC BY-SA 4.0. Electronic transcriptions © 2020–2026 Alan Bunning, Center for New Testament Restoration '
                '(github.com/Center-for-New-Testament-Restoration/transcriptions)')

SCHEMA = '''
CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, about TEXT, version TEXT,
  units INTEGER, ord INTEGER);
CREATE TABLE sigla(source TEXT, siglum TEXT, name TEXT, about TEXT, ord INTEGER, PRIMARY KEY(source, siglum));
CREATE TABLE rated_units(id TEXT PRIMARY KEY, source TEXT, book TEXT, chapter INTEGER, verse INTEGER, end_chapter INTEGER,
  end_verse INTEGER, word INTEGER, hebrew_ref TEXT, remark TEXT, suggestion TEXT);
CREATE TABLE rated_readings(id TEXT PRIMARY KEY, unit TEXT, ord INTEGER, text TEXT, literal TEXT, rating TEXT, factors TEXT,
  versions TEXT);
CREATE TABLE factors(source TEXT, code TEXT, title TEXT, text TEXT, PRIMARY KEY(source, code));
CREATE TABLE ratings(source TEXT, code TEXT, meaning TEXT, PRIMARY KEY(source, code));
CREATE TABLE edition_units(id TEXT PRIMARY KEY, source TEXT, book TEXT, chapter INTEGER, verse INTEGER, end_chapter INTEGER,
  end_verse INTEGER, word INTEGER, base TEXT, minor INTEGER, note TEXT);
CREATE TABLE edition_readings(id TEXT PRIMARY KEY, unit TEXT, ord INTEGER, text TEXT, english TEXT, editions TEXT, kind TEXT);
CREATE TABLE witnesses(source TEXT, siglum TEXT, class INTEGER, name TEXT, verses INTEGER, ord INTEGER,
  PRIMARY KEY(source, siglum));
CREATE TABLE witness_verses(id TEXT PRIMARY KEY, source TEXT, witness TEXT, book TEXT, chapter INTEGER, verse INTEGER,
  state TEXT, mes TEXT, reading TEXT);
'''
INDEXES = '''
CREATE INDEX rated_units_at ON rated_units(book, chapter, verse);
CREATE INDEX rated_readings_unit ON rated_readings(unit, ord);
CREATE INDEX edition_units_at ON edition_units(book, chapter, verse);
CREATE INDEX edition_readings_unit ON edition_readings(unit, ord);
CREATE INDEX witness_verses_at ON witness_verses(book, chapter, verse);
'''


def database(home):
    return Path(home) / 'variants.sqlite3'


def installed(home):
    return database(home).exists()


def position(chapter, verse):
    return int(chapter) * 1000 + int(verse)


# ---------------------------------------------------------------- HOTTP (editorial ratings)

HOTTP_VERSIONS = [('RSV', 'Revised Standard Version'), ('NEB', 'New English Bible'), ('BJ', 'Bible de Jérusalem (French)'),
                  ('LUT', 'Luther Bible (German)'), ('TOB', 'Traduction œcuménique de la Bible (French)')]
USFM_MARK = re.compile(r'\\\+?[a-z]+\d?\*?\s?')


def clean_usfm(text):
    """HOTTP's text with its few USFM character marks (`\\heb …\\heb*`) taken out."""
    return ' '.join(USFM_MARK.sub(' ', text or '').split())


def html_text(fragment):
    text = re.sub(r'<br\s*/?>|</p>|</li>|</h\d>|</tr>', '\n', fragment, flags=re.I)
    text = html.unescape(re.sub(r'<[^>]+>', '', text))
    return '\n'.join(' '.join(line.split()) for line in text.split('\n') if line.strip())


def hottp_factors(text):
    """The factors HTML as {number: (title, explanation)}: each heading ends "= Factor N." and its
    explanation runs to the next heading."""
    text = html_text(re.sub(r'<(script|style)[^>]*>.*?</\1>', '', text, flags=re.S | re.I))
    lines = text.split('\n')
    found, current = {}, None
    for line in lines:
        m = re.match(r'^\d+\.\s*(.+?)\s*=\s*Factor\s+(\d+)\.?$', line)
        if m:
            current = m[2]
            found[current] = [m[1].rstrip('.'), []]
        elif current and re.match(r'^(?:[A-C]\.\s|The unconscious|All these factors|Two kinds of|Two further|Three factors|'
                                  r'These evaluative factors)', line):
            current = None
        elif current:
            found[current][1].append(line)
    return {k: (v[0], '\n'.join(v[1])) for k, v in found.items()}


def hottp_ratings(text):
    """The ratings HTML as {letter: meaning}: "A - This form of the text has a very high probability…"."""
    text = html_text(re.sub(r'<(script|style)[^>]*>.*?</\1>', '', text, flags=re.S | re.I))
    return {m[1]: m[2].strip() for m in re.finditer(r'^([A-D])\s*[-–]\s*(.+)$', text, re.M)}


def ubs_code(code, hebrew):
    """`00901300100002` (book 9, chapter 13, verse 1, word 2, Hebrew numbering) -> (book, chapter,
    verse, word) in English numbering, or None."""
    if not code or len(code) < 14 or not code.isdigit():
        return None
    number, chapter, verse, word = int(code[:3]), int(code[3:6]), int(code[6:9]), int(code[9:14])
    if not 1 <= number <= 39:
        return None
    book, chapter, verse = hebrew.get((BOOKS[number - 1], chapter, verse), (BOOKS[number - 1], chapter, verse))
    return book, chapter, verse, word


def hottp_entries(xml_text, hebrew):
    """HOTTP.XML as (unit, readings) pairs, the units with their English verses."""
    root = ET.fromstring(xml_text)
    out = []
    for entry in root.findall('HOTTP_Entry'):
        ident = entry.get('Id') or ''
        codes = [r.text.strip() for r in entry.iter('Reference') if r.text]
        places = [p for p in (ubs_code(c, hebrew) for c in codes) if p]
        if not ident or not places:
            continue
        book = places[0][0]
        places = [p for p in places if p[0] == book]
        first, last = min(places, key=lambda p: (p[1], p[2], p[3])), max(places, key=lambda p: (p[1], p[2], p[3]))
        hebrew_first = codes[0]
        hebrew_ref = f'{int(hebrew_first[3:6])}:{int(hebrew_first[6:9])}'
        unit = dict(id=f'hottp:{ident}', source='hottp', book=book, chapter=first[1], verse=first[2], end_chapter=last[1],
                    end_verse=last[2], word=first[3], hebrew_ref=hebrew_ref,
                    remark=clean_usfm(entry.findtext('Remark')), suggestion=clean_usfm(entry.findtext('Suggestion')))
        readings = []
        for n, alt in enumerate(entry.iter('Alternative'), 1):
            factors = [clean_usfm(f.text) for f in alt.iter('Factor') if f.text and f.text.strip()]
            versions = [[(v.findtext('Text') or '').strip(), clean_usfm(v.findtext('Content'))] for v in alt.iter('Version')]
            readings.append(dict(id=f'hottp:{ident}.{n}', unit=unit['id'], ord=n, text=clean_usfm(alt.findtext('Source')),
                                 literal=clean_usfm(alt.findtext('Literal')), rating=(alt.findtext('Rating') or '').strip(),
                                 factors=json.dumps(factors, ensure_ascii=False),
                                 versions=json.dumps([v for v in versions if v[0]], ensure_ascii=False)))
        out.append((unit, readings))
    return out


def load_hottp(db, folder, log, hebrew):
    base = folder / 'Variants' / 'HOTTP'
    path = base / 'HOTTP.XML'
    if not path.exists():
        return 0
    entries = hottp_entries(path.read_text(encoding='utf-8-sig'), hebrew)
    for unit, readings in entries:
        db.execute('INSERT INTO rated_units VALUES(:id,:source,:book,:chapter,:verse,:end_chapter,:end_verse,:word,'
                   ':hebrew_ref,:remark,:suggestion)', unit)
        db.executemany('INSERT INTO rated_readings VALUES(:id,:unit,:ord,:text,:literal,:rating,:factors,:versions)', readings)
    factors_path, ratings_path = base / 'HOTTP-FACTORS-EN.HTML', base / 'HOTTP-RATINGS-EN.HTML'
    if factors_path.exists():
        for code, (title, text) in hottp_factors(factors_path.read_text(encoding='utf-8', errors='replace')).items():
            db.execute('INSERT INTO factors VALUES(?,?,?,?)', ('hottp', code, title, text))
    if ratings_path.exists():
        for code, meaning in hottp_ratings(ratings_path.read_text(encoding='utf-8', errors='replace')).items():
            db.execute('INSERT INTO ratings VALUES(?,?,?)', ('hottp', code, meaning))
    for i, (siglum, name) in enumerate(HOTTP_VERSIONS):
        db.execute('INSERT INTO sigla VALUES(?,?,?,?,?)', ('hottp', siglum, name, 'a modern translation the committee compared', i))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?)', (
        'hottp', 'ratings', 'UBS Hebrew Old Testament Text Project', 'HOTTP', HOTTP_LICENCE,
        'A committee of Hebrew scholars (1969–1980) on difficult Old Testament readings: the readings of each place, '
        'the one it preferred rated A to D, and the factors that explain the others. The preliminary and interim '
        'report, not Barthélemy’s later Critique textuelle, and not the BHS or BHQ apparatus.',
        HOTTP_COMMIT[:12], len(entries), 0))
    log(f'HOTTP: {len(entries):,} places rated')
    return 1


# ---------------------------------------------------------------- SBLGNT (text and apparatus)

TEI = '{http://www.tei-c.org/ns/1.0}'
XML_ID = '{http://www.w3.org/XML/1998/namespace}id'
MILESTONE = re.compile(r'^B(\d+)K(\d+)(?:V(\d+))?$')
# The editions SBLGNT's apparatus compares, as the TEI header lists them.
SBLGNT_SIGLA = [
    ('SBLGNT', 'SBLGNT (Holmes, 2010)', 'The SBL Greek New Testament’s own text'),
    ('WH', 'Westcott–Hort (1881)', 'Westcott and Hort, The New Testament in the Original Greek'),
    ('WHmarg', 'Westcott–Hort, margin', 'A reading in Westcott and Hort’s margin'),
    ('WHspur', 'Westcott–Hort, in ⟦ ⟧','Printed by Westcott and Hort in double brackets, as not part of the original'),
    ('WHapp', 'Westcott–Hort, Appendix', 'A reading in Westcott and Hort’s Introduction and Appendix (1882)'),
    ('Treg', 'Tregelles (1857–1879)', 'Tregelles, The Greek New Testament, Edited from Ancient Authorities'),
    ('Tregmarg', 'Tregelles, margin', 'A reading in Tregelles’s margin'),
    ('NIV', 'NIV’s Greek (2003)', 'The Greek text behind the NIV: Goodrich and Lukaszewski, A Reader’s Greek New Testament'),
    ('RP', 'Robinson–Pierpont (2005)', 'The New Testament in the Original Greek: Byzantine Textform'),
    ('NA', 'Nestle–Aland 27', 'Novum Testamentum Graece, 27th edition'),
    ('Holmes', 'Holmes', 'Holmes, SBLGNT’s editor, where his reading is his own'),
    ('TR', 'Textus Receptus', 'Scrivener’s edition of Stephanus’s 1550 text (Nestle’s 4th edition, 1906)'),
    ('ECM', 'Editio Critica Maior', 'Novum Testamentum Graecum: Editio Critica Maior, Catholic Letters (1997–2005)'),
    ('Greeven', 'Huck–Greeven (1981)', 'Huck, Synopsis of the First Three Gospels, 13th edition revised by Greeven'),
]
ADDED_VERSES = re.compile(r'(?<![\w:])(\d+)(?:[–-](\d+))?(?=[\s:.,]|$)')


def greek_join(parts):
    """Words and punctuation as text: punctuation sits on the word before; an opening ⟦ on the word after."""
    out = ''
    for kind, text in parts:
        if not text:
            continue
        if kind == 'pc' and text not in '⟦([' and out:
            out = out.rstrip() + text + ' '
        elif kind == 'pc':
            out += text
        else:
            out += text + ' '
    return ' '.join(out.split())


def added_through(text, chapter, start):
    """The last verse a reading adds ("+ 21 Τοῦτο…", "+ 9–20", "+ 7:53–8:11: 53 …"), so the place
    shows on those verses too; (chapter, verse) or None."""
    if not (text.lstrip().startswith('+') or re.match(r'^\s*\d', text) or ' + ' in text):
        return None
    m = re.search(r'(\d+):(\d+)\s*[–-]\s*(\d+):(\d+)', text)
    if m:
        return int(m[3]), int(m[4])
    best = None
    for m in ADDED_VERSES.finditer(text):
        verse = int(m[2] or m[1])
        if start < verse < 200 and (best is None or verse > best):
            best = verse
    return (chapter, best) if best else None


def sblgnt_parse(xml_text):
    """The TEI as ({(book, chapter, verse): {'parts', 'heading', 'notes'}}, [unit, …]). An apparatus
    entry is a unit; its first reading is SBLGNT's own (the editions agreeing with it), and SBLGNT
    is added to its witnesses."""
    root = ET.fromstring(xml_text)
    body = root.find(f'.//{TEI}body')
    verses, units = {}, []
    # `notes`: headings waiting for what follows them; `extra`: text under a heading before the next
    # verse begins (Mark's intermediate ending), kept as a note on the verse before.
    state = dict(book=None, chapter=0, verse=0, notes=[], extra=False)
    per_verse = {}

    def verse_entry():
        key = (state['book'], state['chapter'], state['verse'])
        return verses.setdefault(key, {'parts': [], 'heading': None, 'notes': [], 'extra': []})

    def walk(node, in_lemma=False):
        for child in node:
            tag = child.tag.replace(TEI, '')
            if tag == 'div' and child.get('type') == 'book':
                m = re.match(r'^B(\d+)$', child.get(XML_ID) or '')
                state.update(book=BOOKS[38 + int(m[1])] if m else None, chapter=0, verse=0, notes=[], extra=False)
                walk(child)
            elif tag == 'ab':
                continue  # the book's title
            elif tag == 'milestone':
                m = MILESTONE.match(child.get(XML_ID) or '')
                if m and m[3]:
                    state.update(chapter=int(m[2]), verse=int(m[3]), extra=False)
                    if state['notes']:
                        verse_entry()['heading'] = ' — '.join(state['notes'])
                        state['notes'] = []
                elif m:
                    state.update(chapter=int(m[2]), verse=0)
            elif tag == 'note':
                state['notes'].append(' '.join(''.join(child.itertext()).split()))
            elif tag in ('w', 'pc'):
                if state['book'] and state['verse']:
                    if state['notes']:
                        state['extra'] = True
                        verse_entry()['extra'].append([' — '.join(state['notes']), []])
                        state['notes'] = []
                    if state['extra']:
                        verse_entry()['extra'][-1][1].append((tag, child.text or ''))
                    else:
                        verse_entry()['parts'].append((tag, child.text or ''))
            elif tag == 'app':
                book, chapter, verse = state['book'], state['chapter'], state['verse']
                lem = child.find(TEI + 'lem')
                base = greek_join([(x.tag.replace(TEI, ''), x.text or '') for x in lem.iter() if x.tag in (TEI + 'w', TEI + 'pc')]) \
                    if lem is not None else ''
                count = per_verse[(book, chapter, verse)] = per_verse.get((book, chapter, verse), 0) + 1
                loc = child.get('loc') or f'{chapter}:{verse}'
                m = re.match(r'^(\d+):(\d+)(?:[-–](?:(\d+):)?(\d+))?$', loc)
                end_chapter, end_verse = (chapter, verse)
                if m and m[4]:
                    end_chapter, end_verse = int(m[3] or m[1]), int(m[4])
                ident = f'sblgnt:{book}.{chapter}.{verse}.{count}'
                readings = []
                for r in child.findall(TEI + 'rdg'):
                    text = ' '.join(''.join(r.itertext()).split())
                    wits = [w.lstrip('#') for w in (r.get('wit') or '').split()]
                    if r.get('n') == '1':
                        wits = ['SBLGNT'] + [w for w in wits if w != 'SBLGNT']
                    kind = 'omit' if not text else 'add' if text.startswith('+') else 'reading'
                    if r.get('type') == 'emendation':
                        kind += ' conjecture'
                    shown = text[1:].strip() if text.startswith('+') else text
                    through = added_through(text, chapter, verse)
                    if through and through > (end_chapter, end_verse):
                        end_chapter, end_verse = through
                    readings.append(dict(id=f'{ident}.{r.get("n") or len(readings) + 1}', unit=ident, ord=len(readings) + 1,
                                         text=shown, english='', editions=' '.join(wits), kind=kind))
                units.append((dict(id=ident, source='sblgnt', book=book, chapter=chapter, verse=verse, end_chapter=end_chapter,
                                   end_verse=end_verse, word=count, base=base, minor=0, note=''), readings))
                if lem is not None:
                    walk(lem, True)
            else:
                walk(child, in_lemma)

    walk(body)
    return verses, units


def sblgnt_verses(verses):
    """[(book, chapter, verse, text, heading, notes)] for the library's `bible` table."""
    out = []
    for (book, chapter, verse), v in verses.items():
        if not book or not verse:
            continue
        notes = [f'{label}: {greek_join(parts)}' for label, parts in v['extra'] if parts]
        out.append((book, chapter, verse, greek_join(v['parts']), v['heading'], notes))
    return out


def load_sblgnt(db, folder, log):
    path = folder / 'Variants' / 'SBLGNT' / 'sblgnt_tei.xml'
    if not path.exists():
        return 0
    _, units = sblgnt_parse(path.read_text(encoding='utf-8'))
    for unit, readings in units:
        db.execute('INSERT INTO edition_units VALUES(:id,:source,:book,:chapter,:verse,:end_chapter,:end_verse,:word,:base,'
                   ':minor,:note)', unit)
        db.executemany('INSERT INTO edition_readings VALUES(:id,:unit,:ord,:text,:english,:editions,:kind)', readings)
    for i, (siglum, name, about) in enumerate(SBLGNT_SIGLA):
        db.execute('INSERT INTO sigla VALUES(?,?,?,?,?)', ('sblgnt', siglum, name, about, i))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?)', (
        'sblgnt', 'editions', 'SBL Greek New Testament apparatus', 'SBLGNT', SBLGNT_LICENCE,
        'Where SBLGNT’s text differs from four printed editions (Westcott–Hort, Tregelles, the Greek behind the NIV, '
        'Robinson–Pierpont), with each edition’s reading. It compares printed editions, not manuscripts.',
        SBLGNT_COMMIT[:12], len(units), 1))
    log(f'SBLGNT apparatus: {len(units):,} places')
    return 1


def load_bible(db, folder, log):
    """SBLGNT's text as a Greek text to compare in the library's `bible` table (server.library calls
    this). John 7:53–8:11 isn't in the 2010 text: its apparatus gives it as Robinson–Pierpont's,
    and so does the Textual variants panel."""
    path = folder / 'Variants' / 'SBLGNT' / 'sblgnt_tei.xml'
    if not path.exists():
        return 0
    verses, _ = sblgnt_parse(path.read_text(encoding='utf-8'))
    rows = sblgnt_verses(verses)
    db.executemany('INSERT INTO bible VALUES(?,?,?,?,?,?,?)',
                   [('SBLGNT', b, c, v, t, h, json.dumps(n, ensure_ascii=False) if n else None) for b, c, v, t, h, n in rows])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('SBLGNT', 'translation', 'SBL Greek New Testament (2010)', 'SBLGNT',
                                                             SBLGNT_LICENCE, len(rows), 50))
    log(f'SBL Greek New Testament: {len(rows):,} verses')
    return 1


# ---------------------------------------------------------------- TAGNT (edition readings)

TAGNT_EDITIONS = ['NA28', 'NA27', 'Tyn', 'SBL', 'WH', 'Treg', 'TR', 'Byz']
TAGNT_SIGLA = [
    ('NA28', 'Nestle–Aland 28 (2012)', 'Novum Testamentum Graece, 28th edition, as most modern translations use'),
    ('NA27', 'Nestle–Aland 27', 'Novum Testamentum Graece, 27th edition'),
    ('Tyn', 'Tyndale House GNT (2017)', 'The Greek New Testament produced at Tyndale House, Cambridge'),
    ('SBL', 'SBLGNT (2010)', 'The SBL Greek New Testament (Holmes)'),
    ('WH', 'Westcott–Hort (1881)', 'Westcott and Hort'),
    ('Treg', 'Tregelles (1879)', 'Tregelles, with Jongkind’s 2009 edition'),
    ('TR', 'Textus Receptus (1894)', 'Scrivener’s 1894 Textus Receptus, the Greek behind the KJV'),
    ('Byz', 'Byzantine (2005)', 'The Byzantine Textform, Robinson–Pierpont 2005'),
    ('KJV', 'KJV’s translators', 'Where the KJV translators followed another Greek reading than the TR'),
]
EDITION_MARK = re.compile(r'[»«]\d*')
MEANING_VARIANT = re.compile(r'^\s*(.+?)\s+\(([tToO])=([^)]*)\)\s*(.*?)\s+-\s+(\S+)\s+in:\s*(.+?)\s*$')


def tagnt_editions(text):
    """"NA28+NA27+Tyn+SBL+WH+Treg+TR»1+Byz»1" -> the set of editions (word order moves ignored)."""
    return {EDITION_MARK.sub('', e).strip() for e in (text or '').split('+') if EDITION_MARK.sub('', e).strip()}


def tagnt_minor(kind):
    """Whether a word's type marks its difference as too small to change a translation: TAGNT puts
    those letters in lower case ("k", "N(k)O"); a word missing from the NA text counts."""
    if kind == kind.lower():
        return True
    inside = ''.join(re.findall(r'\(([^)]*)\)', kind))
    outside = re.sub(r'\([^)]*\)', '', kind)
    return '(' in kind and inside == inside.lower() and 'N' in outside


def tagnt_note(text):
    text = re.sub(r'</?i>', '', text or '')
    text = re.sub(r'^\s*[\^v]\s*', '', text)
    return ' '.join(text.split())


def tagnt_words(lines):
    """TAGNT word lines as dicts in verse order (English verse numbers, as the word study uses)."""
    words = []
    for line in lines:
        m = WORD_LINE.match(line)
        if not m or m[1] not in STEP_BOOK:
            continue
        f = line.rstrip('\n').split('\t')
        if len(f) < 6:
            continue
        english = ENGLISH.search(m[4])
        chapter, verse = (int(english[1]), int(english[2])) if english else (int(m[2]), int(m[3]))
        greek, _, translit = f[1].partition('(')
        variants = []
        for part in (f[6] if len(f) > 6 else '').split('¦'):
            v = MEANING_VARIANT.match(part)
            if v:
                variants.append(dict(greek=v[1].strip(), gloss=v[4].strip(), editions=tagnt_editions(v[6]), minor=v[2].islower()))
        words.append(dict(book=STEP_BOOK[m[1]], chapter=chapter, verse=verse, number=int(m[5]), kind=m[6],
                          greek=greek.strip(), english=' '.join((f[2] if len(f) > 2 else '').split()),
                          editions=tagnt_editions(f[5]), variants=variants,
                          note=tagnt_note(f[13]) if len(f) > 13 and f[13].strip() not in ('', '^', 'v') else ''))
    return words


def tagnt_units(words):
    """Places where the editions' words differ, verse by verse: a run of words the same editions
    have (and others lack or read otherwise) is one place, and each edition's words there are its
    reading (editions reading alike together; none at all is "omit")."""
    by_verse = {}
    for w in words:
        by_verse.setdefault((w['book'], w['chapter'], w['verse']), []).append(w)
    units = []
    for (book, chapter, verse), ws in by_verse.items():
        ws.sort(key=lambda w: w['number'])
        run = []
        for w in ws + [None]:
            if w is not None and tagnt_varies(w) and (not run or (w['number'] == run[-1]['number'] + 1
                                                                  and tagnt_presence(w) == tagnt_presence(run[-1]))):
                run.append(w)
                continue
            if run:
                units.append(tagnt_unit(book, chapter, verse, run))
            run = [w] if w is not None and tagnt_varies(w) else []
    return units


def tagnt_forms(w):
    """Each edition's form of a word and its English ({edition: (greek, english)}; an edition
    without it is missing). KJV is there only where TAGNT names it (the KJV's translators followed
    another Greek than the TR)."""
    out = {e: (w['greek'], w['english']) for e in TAGNT_EDITIONS + ['KJV'] if e in w['editions']}
    for v in w['variants']:
        for e in v['editions']:
            out[e] = (v['greek'], v['gloss'])
    return out


def tagnt_varies(w):
    f = tagnt_forms(w)
    return len({f.get(e) for e in TAGNT_EDITIONS}) > 1


def tagnt_presence(w):
    """The editions with some form of the word: words side by side that the same editions have (or
    lack) are one place, so "TR and Byzantine add these six words" is one reading, not six."""
    return frozenset(tagnt_forms(w)) & set(TAGNT_EDITIONS)


def tagnt_unit(book, chapter, verse, run):
    forms = [tagnt_forms(w) for w in run]
    editions = TAGNT_EDITIONS + (['KJV'] if any('KJV' in f for f in forms) else [])
    readings = {}
    for e in editions:
        words = [f.get(e) for f in forms]
        greek = ' '.join(x[0] for x in words if x)
        english = ' '.join(x[1] for x in words if x and x[1])
        readings.setdefault(greek, {'english': english, 'editions': []})['editions'].append(e)
    first, last = run[0]['number'], run[-1]['number']
    ident = f'tagnt:{book}.{chapter}.{verse}#{first:02d}' + (f'-{last:02d}' if last != first else '')
    ordered = sorted(readings.items(), key=lambda kv: (-('NA28' in kv[1]['editions']), not kv[0], -len(kv[1]['editions'])))
    rows = [dict(id=f'{ident}.{i}', unit=ident, ord=i, text=greek, english=r['english'], editions=' '.join(r['editions']),
                 kind='omit' if not greek else 'reading') for i, (greek, r) in enumerate(ordered, 1)]
    base = next((g for g, r in ordered if 'NA28' in r['editions']), '')
    minor = all(tagnt_minor(w['kind']) and all(v['minor'] for v in w['variants']) for w in run)
    note = ' '.join(w['note'] for w in run if w['note'])
    return dict(id=ident, source='tagnt', book=book, chapter=chapter, verse=verse, end_chapter=chapter, end_verse=verse,
                word=first, base=base, minor=int(minor), note=note), rows


def load_tagnt(db, folder, log):
    paths = sorted((folder / 'STEPBible').glob('TAGNT*.txt'))
    if not paths:
        return 0
    lines = []
    for path in paths:
        with open(path, encoding='utf-8-sig') as handle:
            lines.extend(handle)
    units = tagnt_units(tagnt_words(lines))
    for unit, readings in units:
        db.execute('INSERT INTO edition_units VALUES(:id,:source,:book,:chapter,:verse,:end_chapter,:end_verse,:word,:base,'
                   ':minor,:note)', unit)
        db.executemany('INSERT INTO edition_readings VALUES(:id,:unit,:ord,:text,:english,:editions,:kind)', readings)
    for i, (siglum, name, about) in enumerate(TAGNT_SIGLA):
        db.execute('INSERT INTO sigla VALUES(?,?,?,?,?)', ('tagnt', siglum, name, about, i))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?)', (
        'tagnt', 'editions', 'STEPBible’s Amalgamated Greek NT: edition readings', 'TAGNT', TAGNT_LICENCE,
        'Every word that eight printed editions (NA28, NA27, Tyndale House, SBL, Westcott–Hort, Tregelles, the '
        'Textus Receptus, the Byzantine text) don’t all share, with the English of each reading. Edition '
        'readings, not a manuscript apparatus; “minor” ones don’t change a translation.',
        '', len(units), 2))
    log(f'TAGNT edition readings: {len(units):,} places')
    return 1


# ---------------------------------------------------------------- CNTR (manuscript witnesses)

MES_LINE = re.compile(r'^(\d{2})(\d{3})(\d{3}) (.*)$')
GREEK_NAMES = {'01': 'Codex Sinaiticus (ℵ)', '02': 'Codex Alexandrinus (A)', '03': 'Codex Vaticanus (B)',
               '04': 'Codex Ephraemi Rescriptus (C)', '05': 'Codex Bezae (D)', '032': 'Codex Washingtonianus (W)'}
HANDS = {'a': 'a second hand', 'b': 'a third hand', 'c': 'a fourth hand'}
COMBINING_DOT, COMBINING_OVERLINE = '\u0323', '\u0305'
UNKNOWN = chr(0xFFFD)  # a letter that was there but can't be read
LIGATURES = {'\ue001': '(μου)'}


def mes_tokens(text):
    """A verse's MES text as segments: words, and correction groups (`x{…} {…} a{…}`) kept whole."""
    out, i = [], 0
    group = re.compile(r'(?:[\\|/]\d*)*(?:[xabc]?\{[^{}]*\})(?: [xabc]?\{[^{}]*\})*')
    while i < len(text):
        if text[i] == ' ':
            i += 1
            continue
        m = group.match(text, i)
        if m:
            out.append(('fix', m[0]))
            i = m.end()
            continue
        j = text.find(' ', i)
        j = len(text) if j < 0 else j
        out.append(('word', text[i:j]))
        i = j
    return out


def mes_word(raw):
    """One MES word as (a gap before it, its display text, a gap after it). Lost letters go in
    [brackets] (a word supplied whole, ~ or +, is bracketed whole), damaged ones take a dot below,
    a nomen sacrum or a number its overline; a final stroke standing for ν shows as (ν)."""
    text = re.sub(r'⋄\d+', '', raw)  # where another verse division falls
    text = re.sub(r'[\\|/]\d*', '', text)  # page, column and line breaks
    m = re.match(r'^((?:[*&]\d*)*)(.*?)((?:[*&]\d*)*)$', text)
    before, body, after = bool(m[1]), m[2], bool(m[3])
    m = re.match(r'^([+-]?)(~?)([=$]?)(.*)$', body)
    vid, supplied, abbreviation, body = m[1], m[2], m[3], m[4]
    letters = []  # (character, condition)
    for ch in body:
        if ch in '%^':
            if letters:
                letters[-1] = (letters[-1][0], ch)
        else:
            letters.append((ch, ''))
    if not letters:
        return before, '', after
    whole = (supplied or vid == '+') and not any(c == '^' for _, c in letters)
    out, open_bracket = '', False
    for ch, condition in letters:
        shown = LIGATURES.get(ch, '(ν)' if ch == '¯' else '?' if ch == UNKNOWN else ch)
        if condition == '%':
            shown += COMBINING_DOT
        if abbreviation and ch.isalpha() and ch not in LIGATURES:
            shown += COMBINING_OVERLINE
        missing = whole or condition == '^'
        if missing != open_bracket:
            out += '[' if missing else ']'
            open_bracket = missing
        out += shown
    return before, out + (']' if open_bracket else ''), after


def mes_words(text):
    """MES words (a verse, or one hand's reading in a correction) as display text, gaps as ⋯."""
    shown = []

    def gap():
        if not shown or shown[-1] != '⋯':
            shown.append('⋯')

    for kind, raw in mes_tokens(text):
        if kind == 'fix':
            fixed = mes_fix(raw)
            if fixed:
                shown.append(fixed)
            continue
        before, word, after = mes_word(raw)
        if before:
            gap()
        if word:
            shown.append(word)
        if after:
            gap()
    # Lost words side by side share one pair of brackets, as in print: [ουκ εξεστιν].
    return ' '.join(shown).replace('] [', ' ')


def mes_fix(raw):
    """A correction as the scribe's own final text, then ⟨…⟩ notes of what was first written and
    what later hands did (CNTR keeps only corrections made by about AD 400)."""
    edits = re.findall(r'([xabc]?)\{([^{}]*)\}', raw)
    original = next((t for h, t in edits if h == 'x'), None)
    scribe = next((t for h, t in edits if h == ''), None)
    main = mes_words(scribe if scribe is not None else original or '')
    notes = []
    if original is not None and scribe is not None and original != scribe:
        first = mes_words(original)
        notes.append('added by the scribe' if not first else f'first written: {first}, then struck out by the scribe'
                     if not main else f'first written: {first}')
    for hand, text in edits:
        if hand in HANDS:
            changed = mes_words(text)
            notes.append(f'struck out by {HANDS[hand]}' if not changed else f'added by {HANDS[hand]}: {changed}'
                         if not main else f'{HANDS[hand]}: {changed}')
    return ' '.join(([main] if main else []) + [f'⟨{n}⟩' for n in notes])


def mes_reading(text):
    """A verse's MES text as (state, display): `text`, or `absent`/`present` for a verse the
    manuscript is known to lack or have (`?` when only apparently, "by vid")."""
    text = text.strip()
    if re.fullmatch(r'[-+]~?', text):
        return ('absent' if text[0] == '-' else 'present') + ('?' if text.endswith('~') else ''), ''
    return 'text', mes_words(text)


def witness_name(siglum, cls):
    if cls == 1:
        if siglum.startswith('P'):
            return f'Papyrus {siglum[1:]} (𝔓{siglum[1:]})'
        if siglum.startswith('O'):
            return f'Ostracon {siglum}'
        return f'{siglum} · {GREEK_NAMES[siglum]}' if siglum in GREEK_NAMES else f'Majuscule {siglum}'
    if cls == 2:
        return f'TM {siglum} (quotation in a manuscript)'
    return f'{siglum} (a church writer’s quotations)'


def cntr_files(zip_path):
    """(class, siglum, lines) of the class 1–3 transcriptions in the pinned zip."""
    with zipfile.ZipFile(zip_path) as z:
        for name in sorted(z.namelist()):
            m = re.search(r'/class ([123])/([^/]+)\.txt$', name)
            if not m or m[2].upper() == 'README':
                continue
            yield int(m[1]), m[2], z.read(name).decode('utf-8-sig').splitlines()


def cntr_rows(cls, siglum, lines):
    """A witness's verses in its order. A verse written twice (a scribe copying a passage again, then
    striking it out) keeps both lines, the second as `…:<verse>.2`."""
    rows, seen = [], {}
    for line in lines:
        m = MES_LINE.match(line.rstrip('\r'))
        if not m:
            continue
        number, chapter, verse = int(m[1]), int(m[2]), int(m[3])
        if not 40 <= number <= 66:
            continue
        state, reading = mes_reading(m[4])
        key = f'{m[1]}{m[2]}{m[3]}'
        seen[key] = seen.get(key, 0) + 1
        rows.append(dict(id=f'cntr:{siglum}:{key}' + (f'.{seen[key]}' if seen[key] > 1 else ''), source='cntr', witness=siglum,
                         book=BOOKS[number - 1], chapter=chapter, verse=verse, state=state, mes=m[4].strip(), reading=reading))
    return rows


def witness_order(cls, siglum):
    if cls == 1 and siglum.startswith('P'):
        return (1, 0, int(re.sub(r'\D', '', siglum) or 0), siglum)
    if cls == 1 and siglum[0].isdigit():
        return (1, 1, int(siglum), siglum)
    return (cls, 2, int(siglum) if siglum.isdigit() else 0, siglum)


def load_cntr(db, folder, log):
    path = folder / CNTR_ZIP
    if not path.exists():
        return 0
    files = sorted(cntr_files(path), key=lambda f: witness_order(f[0], f[1]))
    total = 0
    for order, (cls, siglum, lines) in enumerate(files):
        rows = cntr_rows(cls, siglum, lines)
        db.executemany('INSERT INTO witness_verses VALUES(:id,:source,:witness,:book,:chapter,:verse,:state,:mes,:reading)', rows)
        db.execute('INSERT INTO witnesses VALUES(?,?,?,?,?,?)', ('cntr', siglum, cls, witness_name(siglum, cls), len(rows), order))
        total += len(rows)
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?,?,?)', (
        'cntr', 'manuscripts', 'CNTR early Greek manuscript transcriptions', 'CNTR', CNTR_LICENCE,
        'The New Testament as the earliest Greek manuscripts have it (to about AD 400): continuous-text papyri and '
        'majuscules (class 1), quotations in other manuscripts (class 2) and in church writers (class 3), transcribed '
        'letter by letter. A manuscript that doesn’t reach a verse isn’t listed there: that isn’t an omission.',
        CNTR_COMMIT[:12], total, 3))
    log(f'CNTR transcriptions: {len(files)} witnesses, {total:,} verses')
    return 1


# ---------------------------------------------------------------- building


def load(home, folder, log=print):
    """Builds variants.sqlite3 from what the folder holds, replacing the old one only when done."""
    folder = Path(folder).expanduser()
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    done = False
    try:
        db.executescript(SCHEMA)
        from server.library import hebrew_numbering
        parts = load_hottp(db, folder, log, hebrew_numbering(folder))
        parts += load_sblgnt(db, folder, log)
        parts += load_tagnt(db, folder, log)
        parts += load_cntr(db, folder, log)
        if not parts:
            raise ValueError('No textual-variant sources in that folder: run `python3 -m server.opendata` first')
        db.executescript(INDEXES)
        db.commit()
        db.execute('VACUUM')
        done = True
    finally:
        db.close()
        if not done:
            temp.unlink(missing_ok=True)
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    return parts


# ---------------------------------------------------------------- reading

TEXTUAL_NOTE = re.compile(r'\bmss?\b|\bM\.T\.|\bDSS\b|\bLXX\b|\bversions?\b|\bSyr\b|\bVg\b|\bTarg|'
                          r'\bHeb (?:omits|adds|lacks)\b|\bGr\b but not|\bGr (?:reads|adds|omits)\b')


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def overlapping(db, table, book, chapter, start, end):
    """Rows of a units table whose verses overlap chapter:start–end (a psalm's title, verse 0, with verse 1)."""
    first = 0 if start == 1 else start
    return db.execute(f'''SELECT * FROM {table} WHERE book=? AND (chapter*1000+verse) <= ? AND (end_chapter*1000+end_verse) >= ?
        ORDER BY chapter, verse, word''', (book, position(chapter, end), position(chapter, first))).fetchall()


def passage(home, data, minor=False):
    """The textual variants of verses within a chapter: ratings, edition comparisons and manuscript
    readings, each with its source."""
    if not installed(home):
        return {'installed': False}
    book, chapter = data['book'], int(data['chapter'])
    start = int(data.get('start') or 1)
    end = int(data.get('end') or start)
    db = connect(home)
    try:
        sources = {r['id']: dict(r) for r in db.execute('SELECT * FROM sources ORDER BY ord')}
        sigla = {}
        for r in db.execute('SELECT * FROM sigla ORDER BY ord'):
            sigla.setdefault(r['source'], {})[r['siglum']] = r['name']
        factors = {r['code']: r['title'] for r in db.execute("SELECT code,title FROM factors WHERE source='hottp'")}
        ratings = {r['code']: r['meaning'] for r in db.execute("SELECT code,meaning FROM ratings WHERE source='hottp'")}
        rated = []
        for u in overlapping(db, 'rated_units', book, chapter, start, end):
            readings = []
            for r in db.execute('SELECT * FROM rated_readings WHERE unit=? ORDER BY ord', (u['id'],)):
                codes = json.loads(r['factors'])
                readings.append({**dict(r), 'factors': [{'code': c, 'title': factors.get(re.sub(r'\D.*', '', c), '')} for c in codes],
                                 'versions': json.loads(r['versions']),
                                 'rating_meaning': ratings.get(r['rating'][:1].upper(), '') if r['rating'] else ''})
            rated.append({**dict(u), 'readings': readings})
        editions = []
        for u in overlapping(db, 'edition_units', book, chapter, start, end):
            if u['minor'] and not minor:
                continue
            readings = [dict(r) for r in db.execute('SELECT * FROM edition_readings WHERE unit=? ORDER BY ord', (u['id'],))]
            editions.append({**dict(u), 'readings': readings})
        hidden = sum(1 for u in overlapping(db, 'edition_units', book, chapter, start, end) if u['minor']) if not minor else 0
        names = {r['siglum']: dict(r) for r in db.execute("SELECT * FROM witnesses WHERE source='cntr'")}
        manuscripts = [{**dict(r), 'name': names.get(r['witness'], {}).get('name', r['witness']),
                        'class': names.get(r['witness'], {}).get('class')}
                       for r in db.execute('''SELECT w.* FROM witness_verses w LEFT JOIN witnesses n
            ON n.source=w.source AND n.siglum=w.witness WHERE w.book=? AND w.chapter=? AND w.verse BETWEEN ? AND ?
            ORDER BY w.verse, n.ord''', (book, chapter, start, end))]
    finally:
        db.close()
    return {'installed': True, 'book': book, 'chapter': chapter, 'start': start, 'end': end, 'sources': sources,
            'sigla': sigla, 'rated': rated, 'editions': editions, 'minor_hidden': hidden, 'manuscripts': manuscripts}


def textual_notes(notes):
    """NASB's notes that speak of manuscripts or versions ("Later mss add…", "M.T. reads…")."""
    return [n for n in notes if TEXTUAL_NOTE.search(n.get('text', ''))]


def main(argv=None):
    parser = argparse.ArgumentParser(description='Build the textual-variants reference file for Words of Life.')
    parser.add_argument('folder', type=Path, help='the downloads folder, e.g. "~/Downloads/Words of Life data"')
    parser.add_argument('--data-home', type=Path)
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    load(home, args.folder, lambda line: print(line, flush=True))
    print(f'Wrote {database(home)}.')
    return 0


# server.opendata downloads these with the rest (as server.books does).
from server import opendata as _opendata  # noqa: E402
_opendata.FILES.update(DOWNLOADS)


if __name__ == '__main__':
    sys.exit(main())
