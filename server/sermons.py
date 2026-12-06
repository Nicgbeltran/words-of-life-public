"""Spurgeon's sermons by passage: the New Park Street and Metropolitan Tabernacle Pulpit (63
volumes, 1855–1917) from CCEL's ThML edition, each with its text, number, date and place, the
Scripture it quotes, and the expositions of a passage printed with many of the later ones.

Reference data like the open library: `sermons.sqlite3` beside the study, never exported, built
from the volumes `server.opendata` downloads (to `CCEL/spurgeon/`). `server.library` builds it
too, whenever it's missing or the downloads (or this parser) have changed:

    python3 -m server.sermons "$HOME/Downloads/Words of Life data"

Spurgeon's own words are kept as the edition has them: nothing is generated, and the passages
they're on are shown in your NASB95. Each sermon's text is stored compressed (zlib, about a
third of the size), with a full-text index of the words but not a second copy of them.
"""
import argparse
import difflib
import gzip
import hashlib
import html
import json
import os
import re
import shutil
import sqlite3
import sys
import time
import zlib
from pathlib import Path

from server import library
from server.references import parse_reference
from server.wordstudy import BOOKS

FOLDER = 'CCEL/spurgeon'
# Bumped when the parsing changes, so a database built by an older parser is built again.
PARSER = 1
NAME = 'Spurgeon’s sermons'
LICENCE = ('Public domain (1855–1917); CCEL’s edition, free for personal, educational and non-profit use '
           '(ccel.org/ccel/spurgeon)')
EXPOSITIONS = ('spurgeon-expositions', 'Spurgeon’s expositions (read with his sermons)', 'Spurgeon (exp.)')
SERMON_COLUMN = ('spurgeon-sermons', 'Spurgeon’s sermons on texts in this chapter', 'Sermons')
# Volumes CCEL keeps in the wording first printed; the others are a lightly modernized edition
# ("gives" for "giveth", capitals for pronouns of God), measured on the downloads in October 2026.
ORIGINAL_WORDING = {1, 2, 3, 4, 5, 17}

SCHEMA = '''
CREATE TABLE sermons(id INTEGER PRIMARY KEY, number INTEGER, suffix TEXT NOT NULL, volume INTEGER NOT NULL,
  title TEXT NOT NULL, preached TEXT, published TEXT, occasion TEXT NOT NULL, place TEXT, quote TEXT NOT NULL,
  texts TEXT NOT NULL, body BLOB NOT NULL, words INTEGER NOT NULL);
CREATE TABLE sermon_texts(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL);
CREATE TABLE sermon_refs(sermon INTEGER NOT NULL, book TEXT NOT NULL, start INTEGER NOT NULL, finish INTEGER NOT NULL,
  para INTEGER NOT NULL);
CREATE TABLE expositions(id INTEGER PRIMARY KEY, sermon INTEGER NOT NULL, para INTEGER NOT NULL, label TEXT NOT NULL);
CREATE TABLE exposition_notes(exposition INTEGER NOT NULL, book TEXT NOT NULL, chapter INTEGER NOT NULL,
  verse INTEGER NOT NULL, last INTEGER NOT NULL, para INTEGER NOT NULL, text TEXT NOT NULL);
CREATE TABLE meta(key TEXT PRIMARY KEY, value TEXT NOT NULL);
CREATE TABLE passages(sermon INTEGER NOT NULL, first INTEGER NOT NULL, last INTEGER NOT NULL, hash TEXT NOT NULL);
CREATE VIRTUAL TABLE sermons_fts USING fts5(title, body, content='', tokenize='porter unicode61');
'''
INDEXES = '''
CREATE INDEX sermon_texts_at ON sermon_texts(book, start);
CREATE INDEX sermon_texts_sermon ON sermon_texts(sermon);
CREATE INDEX sermon_refs_at ON sermon_refs(book, start);
CREATE INDEX exposition_notes_at ON exposition_notes(book, chapter, verse);
CREATE INDEX sermons_number ON sermons(number);
CREATE INDEX sermons_volume ON sermons(volume, id);
CREATE INDEX passages_hash ON passages(hash);
'''

MONTH_NAMES = ['january', 'february', 'march', 'april', 'may', 'june', 'july', 'august', 'september', 'october',
               'november', 'december']
MONTH = r'(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sept?(?:ember)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)'
DATE = re.compile(rf'\b(?:({MONTH})\.?\s+(\d{{1,2}})(?:st|nd|rd|th|d)?|(\d{{1,2}})(?:st|nd|rd|th|d)?\s+(?:of\s+)?({MONTH})\.?)'
                  r'\s*,?\s*(1[89]\d\d)\b', re.I)
YEAR = re.compile(r'\b(1[89]\d\d)\b')
DELIVERED = re.compile(r'\b(?:deliver|preached|spoken)', re.I)
PUBLISHED = re.compile(r'\b(?:intended\s+for\s+reading|published)', re.I)
HEADER = re.compile(r'^(?:A\s+Sermon\b|\(No\.|(?:A\s+SERMON\s+)?(?:Delivered|Intended|Published|Preached)\b|by\b|REV\b|'
                    r'C\.\s*H\.\s*SPURGEON|at\b|on\b|for\s+the\b|from\s+the\b)', re.I)
NUMBER = re.compile(r'\(No\.\s*([\d,]+)\s*([A-Z]?)\s*\)')
TITLE_NUMBER = re.compile(r'^Sermon\s+(?:(\d+)([A-Z]?)|[^.]*?)\.\s+')
EXPOSITION = re.compile(r'^\s*EXPOSITIONS?\s+B\s?Y\s+C\.\s*H\.\s*S\s?PURGEON\b[\s.:,]*(.*)$', re.I)
# Where an exposition (or the sermon) ends: the hymns and reading listed after it, a letter, the edition's own lines.
CLOSING = re.compile(r'^\s*(?:PORTION\s+OF\s+SCRIPTURE|HYMNS?\s+FROM|LETTER\s+FROM|PRAY\s+THE\s+HOLY\s+SPIRIT|'
                     r'Adapted\s+from|DEAR\s+FRIENDS)', re.I)
VERSE_MARK = re.compile(r'^(?:Verses?\s+|Ver\.\s+|vv?\.\s+)?(\d{1,3})((?:\s*(?:[-–,&]|and|to)\s*\d{1,3})*)\s*[.:]\s*(?=\S)', re.I)
SMALL = {'the', 'of', 'in', 'at', 'and', 'on', 'a', 'to', 'for'}


# ---------------------------------------------------------------------------------- reading the volumes

def volumes(folder):
    """(volume number, path) for each downloaded volume, in order."""
    found = []
    for path in (Path(folder).expanduser() / FOLDER).glob('sermons*.xml*'):
        m = re.match(r'sermons(\d+)\.xml(?:\.gz)?$', path.name)
        if m:
            found.append((int(m[1]), path))
    return sorted(found)


def signature(folder):
    """What the database was built from: each volume's name and size, and the parser's version."""
    return json.dumps([PARSER] + [[p.name, p.stat().st_size] for _, p in volumes(folder)])


def read_volume(path):
    data = Path(path).read_bytes()
    return (gzip.decompress(data) if path.name.endswith('.gz') else data).decode('utf-8')


def spans_of(markup):
    """A ThML paragraph's inner markup as spans: plain strings, {'i': text} for italics and
    {'r': label, 'b': book, 's': start, 'f': finish} for a Scripture reference."""
    out = []

    def text(raw):
        # Only <br/> breaks a line (a hymn's lines); the file's own line breaks are just spaces.
        raw = re.sub(r'<br\s*/?>', '\x00', raw, flags=re.I)
        raw = re.sub(r'<note\b.*?</note>', '', raw, flags=re.S | re.I)
        raw = re.sub(r'\s+', ' ', html.unescape(re.sub(r'<[^>]+>', '', raw)))
        return re.sub(r' ?\x00 ?', '\n', raw)

    def add(item):
        if isinstance(item, str):
            if not item:
                return
            if out and isinstance(out[-1], str):
                out[-1] += item
                return
        out.append(item)

    pos = 0
    for m in re.finditer(r'<scripRef\b([^>]*)>(.*?)</scripRef>|<(i|em)\b[^>]*>(.*?)</\3>', markup, re.S | re.I):
        add(text(markup[pos:m.start()]))
        pos = m.end()
        if m[1] is not None:
            label = text(m[2]).strip()
            osis = re.search(r'osisRef="([^"]+)"', m[1])
            found = library.osis_range(osis[1].split()[0]) if osis else None
            add({'r': label, 'b': found[0], 's': found[1], 'f': found[2]} if found and label else label)
        else:
            inner = text(m[4])
            if inner.strip():
                add({'i': inner})
            else:
                add(inner)
    add(text(markup[pos:]))
    # Trim the paragraph's outer whitespace.
    if out and isinstance(out[0], str):
        out[0] = out[0].lstrip()
    if out and isinstance(out[-1], str):
        out[-1] = out[-1].rstrip()
    return [s for s in out if s != '']


def plain(spans):
    return ''.join(s if isinstance(s, str) else s.get('i') or s.get('r') or '' for s in spans)


def blocks_of(body):
    """The sermon's paragraphs and headings in order: {'t': 'p'|'q'|'h', 's': spans}, with the
    text references (scripCom) it opens with."""
    texts = [m[1] for m in re.finditer(r'<scripCom\b[^>]*osisRef="([^"]+)"', body)]
    blocks = []
    for m in re.finditer(r'<(h[1-6]|p)\b([^>]*?)(?:/>|>(.*?)</\1>)', body, re.S):
        spans = spans_of(m[3] or '')
        if not plain(spans).strip():
            continue
        kind = 'h' if m[1].startswith('h') else 'q' if 'Centered' in m[2] else 'p'
        blocks.append({'t': kind, 's': spans})
    return texts, blocks


def join_broken(blocks):
    """CCEL's text breaks some paragraphs where the printed page did ("…does magnify the" /
    "Lord."): a paragraph starting in lower case continues the one before it."""
    out = []
    for b in blocks:
        first = plain(b['s']).lstrip()[:1]
        prev = out[-1] if out else None
        if (prev and b['t'] == 'p' and prev['t'] == 'p' and first.islower()
                and not re.search(r'[.!?:;"”’)\]]\s*$', plain(prev['s']))):
            joined = list(prev['s'])
            tail = joined[-1] if joined and isinstance(joined[-1], str) else None
            if tail is not None and re.search(r'\w-$', tail):
                joined[-1] = tail[:-1]  # a word hyphenated across the break
            elif tail is not None:
                joined[-1] = tail + ' '
            else:
                joined.append(' ')
            for s in b['s']:
                if isinstance(s, str) and joined and isinstance(joined[-1], str):
                    joined[-1] += s
                else:
                    joined.append(s)
            prev['s'] = joined
        else:
            out.append({'t': b['t'], 's': list(b['s'])})
    return out


def iso(m):
    month = (m[1] or m[4]).lower()[:3]
    number = next(i for i, name in enumerate(MONTH_NAMES) if name.startswith(month)) + 1
    day = int(m[2] or m[3])
    return f'{int(m[5]):04d}-{number:02d}-{day:02d}' if 1 <= day <= 31 else m[5]


def dates_in(text):
    """(preached, published) from a sermon's heading lines. The date after "Delivered" is when it
    was preached; one after "Intended for reading" or "Published" is when it was printed."""
    found = [(m.start(), iso(m)) for m in DATE.finditer(text)]
    delivered = [m.end() for m in DELIVERED.finditer(text)]
    published = [m.end() for m in PUBLISHED.finditer(text)]

    def after(marks, avoid):
        for mark in marks:
            nxt = min([a for a in avoid if a > mark] or [len(text) + 1])
            for at, value in found:
                if mark <= at < nxt:
                    return value
        return None

    preached = after(delivered, published)
    printed = after(published, delivered)
    if not preached and found and not printed:
        preached = found[0][1]
    if not preached and delivered:
        year = YEAR.search(text, delivered[0])
        preached = year[1] if year else None
    return preached, printed


def place_in(text):
    """Where it was preached, from "…at New Park Street Chapel, Southwark." or "AT EXETER HALL."."""
    m = re.search(r'\b(?:at|in)\s+((?:the\s+)?[A-Z][^,.;]*?(?:,\s*[A-Z][\w’\'-]+(?:\s+[A-Z][\w’\'-]+)*)?)'
                  r'(?=\s*(?:[,.;]|\bon\b|\bin\s+the\s+year\b|$))', text, re.I)
    if not m:
        return None
    place = re.split(r'(?i)\s+(?:on|in\s+the\s+year|during)\s+', ' '.join(m[1].split()))[0].strip(' ,')
    if re.match(r'(?i)the\s+year\b|\d', place) or len(place) > 80:
        return None
    if place.upper() == place:
        words = place.lower().split(' ')
        place = ' '.join(w if i and w in SMALL else w[:1].upper() + w[1:] for i, w in enumerate(words))
        place = re.sub(r"(?<=[’'])S\b", 's', place)
    if place.lower().startswith('the '):
        return 'the ' + place[4:]
    return place[:1].upper() + place[1:]


def text_ranges(osis_refs):
    out = []
    for ref in osis_refs:
        for part in ref.split():
            found = library.osis_range(part)
            if found and found not in out:
                out.append(found)
    return out


def split_digits(book, digits, end, counts):
    """A heading whose colon was lost ("LUKE937-62", "ISAIAH 411-20"): the one way to split the
    digits into chapter and verse that the book's chapters and verses allow, or None."""
    chapters = (counts or {}).get(book)
    if not chapters:
        return None
    found = []
    for k in range(1, len(digits)):
        chapter, verse = digits[:k], digits[k:]
        if verse.startswith('0') or chapter.startswith('0'):
            continue
        c, v = int(chapter), int(verse)
        last = int(end) if end else v
        if c <= len(chapters) and 1 <= v <= last <= chapters[c - 1]:
            found.append((book, c, v, last))
    return found[0] if len(found) == 1 else None


BOOK_KEYS = {re.sub(r'\W', '', b.lower()): b for b in BOOKS}


def close_book(name):
    """A book name as typed in a heading, or the one book it is a letter away from ("ROMAANS",
    "TJTUS", "NEHEJMAH"); unchanged when it is a real name or nothing is that close."""
    key = re.sub(r'\W', '', name.lower())
    if key in BOOK_KEYS or key in {'psalm', 'song', 'canticles'} or len(key) < 4:
        return name
    close = difflib.get_close_matches(key, list(BOOK_KEYS), n=2, cutoff=0.8)
    return BOOK_KEYS[close[0]] if len(close) == 1 else name


def heading_passages(text, refs, counts=None):
    """The passages an exposition's heading names: its references' targets, or "PSALM 142; 143",
    "John 17; 18:1-9", "Ezekiel 16:1-3, 6-16; 60-63" read with the book (and, after a verse, the
    chapter) carried over. Each as (book, chapter, first, last)."""
    out = []
    for book, start, finish in refs:
        (c1, v1), (c2, v2) = library.unposition(start), library.unposition(finish)
        out += [(book, c1, max(1, v1), v2)] if c1 == c2 else [(book, c1, max(1, v1), 999), (book, c2, 1, v2)]
    if out:
        return out
    books = [(b, len(counts[b]) if counts and b in counts else 150) for b in BOOKS]
    text = re.sub(r"(?i)solomon[’']?s\s+song", 'Song of Solomon', text)
    text = re.sub(r'^[^\w]+', '', text)
    # "IJOHN5", "II KINGS 4": a numbered book's roman numeral.
    text = re.sub(r'(?i)^(I{1,3})\s*(?=(?:samuel|kings|chronicles|corinthians|thessalonians|timothy|peter|john)\b|'
                  r'(?:samuel|kings|chronicles|corinthians|thessalonians|timothy|peter|john)\d)',
                  lambda m: f'{len(m[1])} ', text)
    text = re.sub(r'(?<=[:\d-])l|l(?=\d)', '1', text)  # the OCR's "4:l-34"
    text = re.sub(r'(?i)^\s*the\s+(?:general\s+)?(?:(?:first|second|third)\s+)?(?:epistle|book|gospel|prophecy)\s+'
                  r'(?:of|according\s+to)\s+(?:st\.?\s+)?(?:paul\s+(?:the\s+apostle\s+)?to\s+the\s+)?', '', text)
    text = re.sub(r'(?i)^([1-3]?\s?[a-z]+)(?=\s*\d|\s*$)', lambda m: close_book(m[1]), text)
    text = re.sub(r'(?i)\b(psalms?|[a-z]{3,})(\d)', r'\1 \2', text)
    book, chapter = None, None
    for part in re.split(r'\s*(?:;|,|\band\b|&)\s*', text.strip(' .’\'"')):
        part = part.strip(' .,’\'"')
        if not part:
            continue
        found = parse_reference(part, books)
        bare = re.fullmatch(r'(\d{1,3})(?:\s*[-–]\s*(\d{1,3}))?', part)
        if bare and book and chapter:
            # Verses of the chapter just named ("16:1-3, 6-16").
            out.append((book, chapter, int(bare[1]), int(bare[2] or bare[1])))
            continue
        if (not found or 'ref' not in found) and book and re.match(r'^\d', part):
            found = parse_reference(f'{book} {part}', books)
        if not found or 'ref' not in found:
            glued = re.fullmatch(r'(?i)([1-3]?\s?[a-z][a-z .]*?)\s*(\d{2,6})\s*[-–]\s*(\d{1,3})', part)
            named = parse_reference(glued[1], books) if glued else None
            split = split_digits(named['ref']['book'], glued[2], glued[3], counts) if named and 'ref' in named else None
            if split:
                out.append(split)
                book, chapter = split[0], split[1]
            continue
        ref = found['ref']
        book = ref['book']
        first, last_chapter = ref.get('verse', 1), ref.get('endChapter', ref['chapter'])
        chapter = ref['chapter'] if 'verse' in ref and last_chapter == ref['chapter'] else None
        if last_chapter == ref['chapter']:
            # A bare chapter is the whole chapter; "Psalm 103:1" stays that verse.
            last = ref.get('endVerse', ref['verse']) if 'verse' in ref else 999
            out.append((book, ref['chapter'], first, last))
        else:
            out.append((book, ref['chapter'], first, 999))
            out += [(book, c, 1, 999) for c in range(ref['chapter'] + 1, last_chapter)]
            out.append((book, last_chapter, 1, ref.get('endVerse', 999)))
    return out


PASSAGE_IN_WORDS = re.compile(r'(?i)\b(?:the\s+)?(\d{1,3})(?:st|nd|rd|th)\s+(Psalm)\b|\b(?:the\s+)?(\d{1,3})(?:st|nd|rd|th)\s+'
                              r'chapter\s+of\s+(?:the\s+)?(?:(?:gospel|epistle|book|prophecy)\s+(?:according\s+to|of)\s+)?'
                              r'(?:st\.?\s+)?((?:[1-3]\s?)?[A-Z][a-z]+)')


def passage_named(words, counts=None):
    """The passage an exposition with a bare heading names first: a line of its own ("PSALM22."),
    or "Let us read … the 94th Psalm", "the 12th chapter of John". A label, or ''."""
    words = words.strip()
    if len(words) <= 40 and heading_passages(words, [], counts):
        return words
    m = PASSAGE_IN_WORDS.search(words[:300])
    if not m:
        return ''
    return f'Psalm {m[1]}' if m[1] else f'{m[4]} {m[3]}'


def exposition_notes(blocks, passages):
    """An exposition's notes verse by verse: [(book, chapter, verse, last, index of its first
    paragraph, text)]. Each note starts "5, 6." or "Verse 1." (or names its passage); a paragraph
    without one continues the note before. When the verse numbers go back, the next passage in the
    heading has begun. Words before the first note speak to the whole passage."""
    notes = []
    seg, previous = 0, 0
    current = None
    for index, block in blocks:
        spans = block['s']
        lead = spans[0] if spans else ''
        explicit = lead if isinstance(lead, dict) and 'b' in lead else None
        text = plain(spans).strip()
        mark = None if explicit else VERSE_MARK.match(text)
        if explicit:
            (c1, v1), (c2, v2) = library.unposition(explicit['s']), library.unposition(explicit['f'])
            rest = plain(spans[1:]).lstrip(' .:')
            hit = next((i for i, p in enumerate(passages) if p[0] == explicit['b'] and p[1] == c1), None)
            if hit is not None:
                seg = hit
            current = [explicit['b'], c1, max(1, v1), v2 if c2 == c1 else 999, index, rest]
            notes.append(current)
            previous = max(1, v1)
            continue
        if mark and passages:
            first = int(mark[1])
            numbers = [first] + [int(n) for n in re.findall(r'\d{1,3}', mark[2] or '')]
            last = max(numbers)
            book, chapter, lo, hi = passages[seg]
            # Back to a lower verse, or past this passage: the next passage has begun.
            while seg + 1 < len(passages) and (first < previous or first > hi):
                seg += 1
                book, chapter, lo, hi = passages[seg]
                previous = 0
                if lo <= first <= hi:
                    break
            current = [book, chapter, first, max(first, last), index, text[mark.end():].strip()]
            notes.append(current)
            previous = first
            continue
        if current is None:
            if passages:
                book, chapter, lo, hi = passages[0]
                current = [book, chapter, lo, hi, index, text]
                notes.append(current)
            continue
        current[5] = (current[5] + '\n\n' + text).strip()
    return [tuple(n) for n in notes if n[5]]


def parse_sermon(volume, attrs, body, counts=None):
    """One sermon from its <div1>: a dict ready to store, or None for a part that isn't one.
    counts ({book: [verses per chapter]}) helps read an exposition's damaged heading."""
    title_attr = html.unescape(re.search(r'title="([^"]*)"', attrs)[1]) if 'title="' in attrs else ''
    texts, blocks = blocks_of(body)
    if not blocks or (not texts and not title_attr.lower().startswith('sermon')):
        return None
    title_number = TITLE_NUMBER.match(title_attr)
    title = title_attr[title_number.end():] if title_number else title_attr
    title = ' '.join(title.split()).strip() or 'Untitled'
    # The heading: the title, "A Sermon", "(No. 1)", when and where; then the text quoted.
    ranges = text_ranges(texts)
    text_books = {r[0] for r in ranges}
    head, quote_block, body_from = [], None, 0
    for i, b in enumerate(blocks[:16]):
        words = plain(b['s']).strip()
        refs = [s for s in b['s'] if isinstance(s, dict) and 'b' in s]
        if b['t'] == 'h' and i < 3:
            body_from = i + 1
            continue
        if refs and len(words) < 1500 and (not text_books or any(r['b'] in text_books for r in refs)):
            quote_block, body_from = b, i + 1
            break
        if len(words) < 250 and (HEADER.match(words) or DATE.search(words) or NUMBER.search(words) or i < 2):
            head.append(words)
            body_from = i + 1
            continue
        break
    heading = ' '.join(head)
    number = NUMBER.search(heading)
    if number:
        num, suffix = int(number[1].replace(',', '')), number[2] or ''
    elif title_number and title_number[1]:
        num, suffix = int(title_number[1]), title_number[2] or ''
    else:
        num, suffix = None, ''
    occasion = ' '.join(h for h in head if not NUMBER.fullmatch(h.strip()) and not re.fullmatch(r'(?i)a\s+sermon\.?', h.strip())
                        and h.strip() != title)
    occasion = re.sub(rf'^{re.escape(title)}\s*(?:A\s+Sermon)?\s*', '', occasion).strip()
    preached, published = dates_in(occasion)
    quote = plain(quote_block['s']).strip() if quote_block else ''
    if not ranges and quote_block:
        ranges = [(s['b'], s['s'], s['f']) for s in quote_block['s'] if isinstance(s, dict) and 'b' in s]
    rest = join_broken(blocks[body_from:])
    rest = [b for b in rest if not (b['t'] == 'h' and plain(b['s']).strip() == title)]
    # Headings in the text: an exposition, a letter. The reading, the hymns and the edition's own
    # lines at the end are notes ('n'), printed small.
    expositions = []
    for i, b in enumerate(rest):
        words = plain(b['s']).strip()
        m = EXPOSITION.match(words)
        if m:
            b['t'] = 'h'
            refs = [(s['b'], s['s'], s['f']) for s in b['s'] if isinstance(s, dict) and 'b' in s]
            expositions.append((i, m[1].strip(' .:'), refs))
        elif b['t'] == 'p' and len(words) < 200 and CLOSING.match(words) and not re.match(r'(?i)\s*dear\s+friends', words):
            b['t'] = 'h' if re.match(r'(?i)\s*letter\s+from', words) else 'n'
    exposed = []
    for n, (i, label, refs) in enumerate(expositions):
        end = expositions[n + 1][0] if n + 1 < len(expositions) else len(rest)
        part = []
        for j in range(i + 1, end):
            words = plain(rest[j]['s']).strip()
            if rest[j]['t'] == 'h' or CLOSING.match(words):
                break
            part.append((j, rest[j]))
        # (A heading may go on after its passage: "PSALM 50:1-10. A Psalm of Asaph.")
        passages = heading_passages(label, refs, counts) or heading_passages(label.split('. ')[0], refs, counts)
        if not passages and part:
            # A bare heading: the passage is on the next line ("PSALM22."), or named as it begins.
            named = passage_named(plain(part[0][1]['s']), counts)
            passages = heading_passages(named, [], counts) if named else []
            if named and len(plain(part[0][1]['s']).strip()) <= 40:
                part = part[1:]
        notes = exposition_notes(part, passages)
        names = [library.label(p[0], library.position(p[1], p[2]), library.position(p[1], p[3])) for p in passages]
        exposed.append({'para': i, 'label': '; '.join(names) or label, 'passages': passages, 'notes': notes})
    cited = []
    for i, b in enumerate(rest):
        for s in b['s']:
            if isinstance(s, dict) and 'b' in s:
                cited.append((s['b'], s['s'], s['f'], i))
    words = sum(len(plain(b['s']).split()) for b in rest)
    return {'number': num, 'suffix': suffix, 'volume': volume, 'title': title, 'preached': preached,
            'published': published, 'occasion': occasion, 'place': place_in(occasion) if occasion else None,
            'quote': quote, 'texts': ranges, 'blocks': rest, 'refs': cited, 'expositions': exposed, 'words': words}


def read_sermons(folder):
    """Every sermon in the downloaded volumes, in order."""
    counts = library.kjv_counts(folder)
    for volume, path in volumes(folder):
        xml = read_volume(path)
        for m in re.finditer(r'<div1\b([^>]*)>(.*?)</div1>', xml, re.S):
            if 'title="Indexes"' in m[1]:
                continue
            sermon = parse_sermon(volume, m[1], m[2], counts)
            if sermon:
                yield sermon


# ---------------------------------------------------------------------------------- the database

def database(home):
    return Path(home) / 'sermons.sqlite3'


def installed(home):
    return database(home).exists()


def connect(home):
    db = sqlite3.connect(f'file:{database(home)}?mode=ro', uri=True)
    db.row_factory = sqlite3.Row
    return db


def stale(home, folder):
    """True when there are volumes to read and the database wasn't built from these."""
    if not volumes(folder):
        return False
    if not installed(home):
        return True
    db = connect(home)
    try:
        row = db.execute("SELECT value FROM meta WHERE key='signature'").fetchone()
    except sqlite3.Error:
        return True
    finally:
        db.close()
    return not row or row[0] != signature(folder)


def label_texts(ranges):
    return '; '.join(library.label(*r) for r in ranges)


class IdsMoved(ValueError):
    """A rebuild would give an existing sermon id to another sermon."""


def moved_ids(old, new):
    """The ids of the old database whose sermon (volume, number, suffix, title) the new one gives
    another sermon or drops; [] when there is no old database. Sermons only added after the old ones
    keep every id."""
    if not Path(old).exists():
        return []
    def sermons(path):
        con = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
        try:
            return {r[0]: tuple(r[1:]) for r in con.execute('SELECT id, volume, number, suffix, title FROM sermons')}
        except sqlite3.DatabaseError:
            return {}
        finally:
            con.close()
    before, after = sermons(old), sermons(new)
    return sorted(i for i, s in before.items() if after.get(i) != s)


def build(home, folder, log=print):
    """Reads the volumes into sermons.sqlite3, replacing the old database only when done."""
    started = time.time()
    if not volumes(folder):
        raise ValueError(f'No Spurgeon volumes in {Path(folder) / FOLDER}: run `python3 -m server.opendata` first')
    target = database(home)
    target.parent.mkdir(parents=True, exist_ok=True)
    temp = target.with_name(target.name + '.tmp')
    temp.unlink(missing_ok=True)
    db = sqlite3.connect(temp)
    done = False
    counts = {'sermons': 0, 'without_text': 0, 'expositions': 0, 'notes': 0, 'refs': 0}
    try:
        db.execute('PRAGMA page_size = 16384')
        db.executescript(SCHEMA)
        for s in read_sermons(folder):
            body = zlib.compress(json.dumps(s['blocks'], ensure_ascii=False, separators=(',', ':')).encode(), 6)
            cur = db.execute('''INSERT INTO sermons(number,suffix,volume,title,preached,published,occasion,place,quote,texts,body,words)
                VALUES(?,?,?,?,?,?,?,?,?,?,?,?)''', (s['number'], s['suffix'], s['volume'], s['title'], s['preached'],
                                                   s['published'], s['occasion'], s['place'], s['quote'],
                                                   label_texts(s['texts']), body, s['words']))
            sid = cur.lastrowid
            db.executemany('INSERT INTO sermon_texts VALUES(?,?,?,?)', [(sid, *r) for r in s['texts']])
            db.executemany('INSERT INTO sermon_refs VALUES(?,?,?,?,?)', [(sid, *r) for r in s['refs']])
            for e in s['expositions']:
                eid = db.execute('INSERT INTO expositions(sermon,para,label) VALUES(?,?,?)', (sid, e['para'], e['label'])).lastrowid
                db.executemany('INSERT INTO exposition_notes VALUES(?,?,?,?,?,?,?)', [(eid, *n) for n in e['notes']])
                counts['expositions'] += 1
                counts['notes'] += len(e['notes'])
            db.executemany('INSERT INTO passages VALUES(?,?,?,?)',
                           [(sid, first, last, h) for first, last, h, _ in passages_of(s['title'], s['blocks'])])
            db.execute('INSERT INTO sermons_fts(rowid,title,body) VALUES(?,?,?)',
                       (sid, s['title'], '\n'.join(plain(b['s']) for b in s['blocks'])))
            counts['sermons'] += 1
            counts['without_text'] += not s['texts']
            counts['refs'] += len(s['refs'])
        db.executescript(INDEXES)
        db.executemany('INSERT INTO meta VALUES(?,?)', [
            ('signature', signature(folder)), ('built_at', time.strftime('%Y-%m-%dT%H:%M:%S')),
            ('counts', json.dumps(counts)), ('licence', LICENCE)])
        db.execute("INSERT INTO sermons_fts(sermons_fts) VALUES('optimize')")
        db.execute('ANALYZE')
        db.commit()
        if shutil.disk_usage(temp.parent).free > 3 * temp.stat().st_size + 2e9:
            db.execute('VACUUM')
        done = True
    finally:
        db.close()
        if not done:
            temp.unlink(missing_ok=True)
    moved = moved_ids(target, temp)
    if moved:
        temp.unlink(missing_ok=True)
        raise IdsMoved(f'{NAME}: not replaced: {len(moved):,} sermon ids would name other sermons (first: id {moved[0]}). '
                       'Notes, ink, Finished and Up next on Spurgeon\'s sermons are kept by these ids (lane sermon-items); '
                       'a volume missing from an earlier build shifts every id after it. Keep the old file, or rebuild '
                       'from the same volumes.')
    from server.ref_lock import atomic_publish_db
    atomic_publish_db(temp, target)
    log(f"{NAME}: {counts['sermons']:,} sermons ({counts['without_text']} without a text), "
        f"{counts['expositions']:,} expositions in {counts['notes']:,} notes, {counts['refs']:,} references, "
        f"{target.stat().st_size / 1e6:.0f} MB in {time.time() - started:.0f} s")
    return counts


def refresh(home, folder, log=print, force=False):
    """Builds the database when it's missing or older than the downloads; False when nothing to do."""
    if force or stale(home, folder):
        build(home, folder, log)
        return True
    return False


# ---------------------------------------------------------------------------------- reading it in the app

def number_label(row):
    return f"No. {row['number']}{row['suffix']}" if row['number'] else ''


def year_of(row):
    for key in ('preached', 'published'):
        if row[key]:
            return row[key][:4]
    return None


def card(row, extra=None):
    out = {'id': row['id'], 'number': row['number'], 'label': number_label(row), 'title': row['title'],
           'volume': row['volume'], 'preached': row['preached'], 'published': row['published'],
           'place': row['place'], 'texts': row['texts'], 'year': year_of(row)}
    return {**out, **(extra or {})}


def status(home):
    if not installed(home):
        return {'installed': False}
    db = connect(home)
    try:
        meta = dict(db.execute('SELECT key,value FROM meta').fetchall())
    finally:
        db.close()
    from server import meaning
    done, total = meaning.sermon_progress(home) or (0, 0)
    return {'installed': True, 'built_at': meta.get('built_at'), 'counts': json.loads(meta.get('counts') or '{}'),
            'licence': meta.get('licence', LICENCE), 'meaning': {'indexed': done, 'passages': total}}


def for_passage(study, home, data, most=60):
    """Spurgeon on the chosen verses: the sermons preached on them (most specific text first),
    the expositions that take them in, and the sermons that quote them, a page at a time."""
    book, chapter, start, end = library.selection(data)
    if not installed(home):
        return {'installed': False, 'texts': [], 'expositions': [], 'quoting': [], 'quoting_total': 0}
    first, last = library.position(chapter, start), library.position(chapter, end)
    offset = max(0, int(data.get('offset') or 0))
    limit = min(50, int(data.get('limit') or 12))
    db = connect(home)
    try:
        rows = db.execute('''SELECT s.*, t.start AS t_start, t.finish AS t_finish FROM sermon_texts t JOIN sermons s ON s.id=t.sermon
            WHERE t.book=? AND t.start<=? AND t.finish>=? ORDER BY (t.finish-t.start), s.number, s.id''',
                          (book, last, first)).fetchall()
        texts, seen = [], set()
        for r in rows:
            if r['id'] in seen:
                continue
            seen.add(r['id'])
            texts.append(card(r, {'on': library.label(book, r['t_start'], r['t_finish']), 'quote': r['quote'],
                                  'whole_chapter': r['t_finish'] - r['t_start'] >= 998}))
        texts.sort(key=lambda c: c['whole_chapter'])
        expo = db.execute('''SELECT s.*, e.id AS e_id, e.para AS e_para, e.label AS e_label, COUNT(*) AS n
            FROM exposition_notes n JOIN expositions e ON e.id=n.exposition JOIN sermons s ON s.id=e.sermon
            WHERE n.book=? AND n.chapter=? AND n.verse<=? AND n.last>=? GROUP BY e.id ORDER BY s.number, s.id''',
                          (book, chapter, end, start)).fetchall()
        expositions = [card(r, {'exposition': r['e_id'], 'at': r['e_para'], 'on': r['e_label']}) for r in expo]
        # Sermons citing the verses (a chapter at most), other than those preached on them.
        quoting_where = '''r.book=? AND r.start<=? AND r.finish>=? AND r.finish-r.start<1000 AND r.sermon NOT IN
            (SELECT sermon FROM sermon_texts WHERE book=? AND start<=? AND finish>=?)'''
        where = (book, last, first, book, last, first)
        total = db.execute(f'SELECT COUNT(DISTINCT r.sermon) FROM sermon_refs r WHERE {quoting_where}', where).fetchone()[0]
        quoting = [card(r, {'at': r['para'], 'on': library.label(book, r['r_start'], r['r_finish']), 'times': r['n']})
                   for r in db.execute(f'''SELECT s.*, MIN(r.para) AS para, r.start AS r_start, r.finish AS r_finish, COUNT(*) AS n
                FROM sermon_refs r JOIN sermons s ON s.id=r.sermon WHERE {quoting_where}
                GROUP BY r.sermon ORDER BY n DESC, s.number LIMIT ? OFFSET ?''', (*where, limit, offset))]
    finally:
        db.close()
    return {'installed': True, 'texts': texts[:most], 'texts_total': len(texts), 'expositions': expositions,
            'quoting': quoting, 'quoting_total': total, 'offset': offset, 'attribution': f'{NAME}: {LICENCE}'}


def add_counts(counts, home, data):
    """The study tabs' counts with Spurgeon added: the sermons preached on the chosen verses, and his
    expositions as one more commentary with something on them."""
    if not installed(home):
        return counts
    book, chapter, start, end = library.selection(data)
    db = connect(home)
    try:
        counts['sermons'] = db.execute('SELECT COUNT(DISTINCT sermon) FROM sermon_texts WHERE book=? AND start<=? AND finish>=?',
                                       (book, library.position(chapter, end), library.position(chapter, start))).fetchone()[0]
        expounded = db.execute('SELECT 1 FROM exposition_notes WHERE book=? AND chapter=? AND verse<=? AND last>=? LIMIT 1',
                               (book, chapter, end, start)).fetchone()
    finally:
        db.close()
    if expounded and counts.get('installed'):
        counts['commentary'] = (counts.get('commentary') or 0) + 1
    return counts


def add_to_commentary(result, home, data):
    """The library's commentary on the chosen verses with Spurgeon's expositions as one more."""
    if not result.get('installed') or (data.get('source') and data.get('source') != EXPOSITIONS[0]):
        return result
    found = commentary(home, data)
    if found:
        result['commentaries'] = result.get('commentaries', []) + [found]
    return result


def add_to_column(result, home, book, chapter, source=None):
    """The commentary column's answer with Spurgeon's expositions and sermons as two more sources."""
    sources, chosen = chapter_column(home, book, chapter, source)
    result['sources'] = result.get('sources', []) + sources
    if chosen:
        result['commentary'] = chosen
    return result


def find(db, data):
    """A sermon by id, or by its number ("1762", "No. 1451A")."""
    if data.get('id'):
        return db.execute('SELECT * FROM sermons WHERE id=?', (int(data['id']),)).fetchone()
    m = re.match(r'^\s*(?:no\.?\s*)?(\d+)\s*([A-Za-z]?)\s*$', str(data.get('number') or ''), re.I)
    if not m:
        return None
    return db.execute('SELECT * FROM sermons WHERE number=? AND suffix=? ORDER BY id LIMIT 1',
                      (int(m[1]), m[2].upper())).fetchone()


def sermon(study, home, data):
    """One sermon to read: its heading, its text(s) in your NASB95, its paragraphs, the passages
    it quotes and the expositions printed with it."""
    if not installed(home):
        raise ValueError('Spurgeon’s sermons aren’t loaded yet (README › Open library)')
    db = connect(home)
    try:
        row = find(db, data)
        if not row:
            raise ValueError('No such sermon')
        texts = db.execute('SELECT book,start,finish FROM sermon_texts WHERE sermon=? ORDER BY rowid', (row['id'],)).fetchall()
        expositions = [dict(r) for r in db.execute('SELECT id,para,label FROM expositions WHERE sermon=? ORDER BY para', (row['id'],))]
        cited = db.execute('''SELECT book,start,finish,MIN(para) AS para,COUNT(*) AS n FROM sermon_refs WHERE sermon=?
            GROUP BY book,start,finish ORDER BY MIN(para)''', (row['id'],)).fetchall()
        neighbours = {k: db.execute(f'SELECT id,number,suffix,title FROM sermons WHERE id=?', (row['id'] + d,)).fetchone()
                      for k, d in (('previous', -1), ('next', 1))}
    finally:
        db.close()
    blocks = json.loads(zlib.decompress(row['body']))
    return {**card(row), 'occasion': row['occasion'], 'quote': row['quote'], 'words': row['words'],
            'original_wording': row['volume'] in ORIGINAL_WORDING,
            'passages': [library.passage(study, r['book'], r['start'], r['finish']) for r in texts] if study is not None
            else [{'label': library.label(r['book'], r['start'], r['finish'])} for r in texts],
            'blocks': blocks, 'expositions': expositions,
            'cites': [{'book': r['book'], 'start': r['start'], 'finish': r['finish'], 'para': r['para'], 'times': r['n'],
                       'label': library.label(r['book'], r['start'], r['finish'])} for r in cited],
            'neighbours': {k: ({'id': v['id'], 'label': f"No. {v['number']}{v['suffix']}" if v['number'] else '',
                                'title': v['title']} if v else None) for k, v in neighbours.items()},
            'attribution': f'{NAME}: {LICENCE}'}


PASSAGE_WORDS = 350


def passages_of(title, blocks):
    """A sermon cut into passages for search by meaning: paragraphs gathered up to about 350
    words (a heading starts a new one; the edition's own notes are left out). Each as (first
    paragraph, last paragraph, hash, text), the hash naming the passage's words in meaning.sqlite3."""
    out, part, first, count = [], [], None, 0

    def close(last):
        if part:
            text = '\n\n'.join(part)
            out.append((first, last, hashlib.sha1(f'{title}\n{text}'.encode()).hexdigest()[:20], f'{title}\n{text}'))

    last = None
    for i, b in enumerate(blocks):
        if b['t'] == 'n':
            continue
        words = plain(b['s']).strip()
        if not words:
            continue
        if part and (b['t'] == 'h' or count + len(words.split()) > PASSAGE_WORDS):
            close(last)
            part, first, count = [], None, 0
        if first is None:
            first = i
        part.append(words)
        count += len(words.split())
        last = i
    close(last)
    return out


def passage_texts(home):
    """(hash, text) for every passage, a sermon at a time, for indexing by meaning."""
    if not installed(home):
        return
    db = connect(home)
    try:
        for row in db.execute('SELECT id,title,body FROM sermons ORDER BY id'):
            blocks = json.loads(zlib.decompress(row['body']))
            for _, _, h, text in passages_of(row['title'], blocks):
                yield h, text
    finally:
        db.close()


def passage_count(home):
    if not installed(home):
        return 0
    db = connect(home)
    try:
        return db.execute('SELECT COUNT(DISTINCT hash) FROM passages').fetchone()[0]
    except sqlite3.OperationalError:  # a database from before passages
        return 0
    finally:
        db.close()


def meaning_search(home, query, most=20):
    """Sermons whose passages are closest in meaning to the query (as far as they're indexed),
    each with its closest passage. Raises meaning.Unavailable without Ollama."""
    from server import meaning
    if not installed(home):
        return {'installed': False, 'meaning': True, 'total': 0, 'results': []}
    ranked = meaning.rank(home, query, kinds=('sermon',), limit=600).get('sermon', [])
    done, total = meaning.sermon_progress(home) or (0, 0)
    out = {'installed': True, 'meaning': True, 'indexed': done, 'passages': total, 'total': 0, 'results': []}
    scores = {}
    for score, h in ranked:
        scores.setdefault(h, score)
    if not scores:
        return out
    db = connect(home)
    try:
        best = {}
        hashes = list(scores)
        for i in range(0, len(hashes), 900):
            part = hashes[i:i + 900]
            marks = ','.join('?' * len(part))
            for r in db.execute(f'SELECT p.hash, p.first, p.last, s.* FROM passages p JOIN sermons s ON s.id=p.sermon '
                                f'WHERE p.hash IN ({marks})', part):
                score = scores[r['hash']]
                if r['id'] not in best or score > best[r['id']][0]:
                    best[r['id']] = (score, r)
        ordered = sorted(best.values(), key=lambda x: -x[0])[:most]
        results = []
        for score, r in ordered:
            blocks = json.loads(zlib.decompress(r['body']))
            text = ' '.join(plain(b['s']).strip() for b in blocks[r['first']:r['last'] + 1] if b['t'] != 'n')
            results.append(card(r, {'snippet': text[:320] + ('…' if len(text) > 320 else ''), 'at': r['first'],
                                    'score': round(score, 3)}))
    finally:
        db.close()
    out['total'] = len(best)
    out['results'] = results
    return out


def as_text(blocks):
    """A sermon's paragraphs as plain text: headings as "## …", italics as *…*, references as
    written. For the command line and Claude."""
    out = []
    for b in blocks:
        line = ''.join(s if isinstance(s, str) else f"*{s['i']}*" if 'i' in s else s.get('r', '') for s in b['s'])
        out.append(f'## {line}' if b['t'] == 'h' else f'_{line}_' if b['t'] == 'n' else line)
    return '\n\n'.join(out)


def fts_query(text):
    """Words as FTS5 terms: "quoted phrases" kept, other words each a prefix-free term."""
    terms = []
    for m in re.finditer(r'"([^"]+)"|(\S+)', text or ''):
        if m[1]:
            words = re.findall(r'\w+', m[1])
            if words:
                terms.append('"' + ' '.join(words) + '"')
        else:
            words = re.findall(r'\w+', m[2])
            terms += ['"' + w + '"' for w in words]
    return ' '.join(terms)


def snippet(blocks, text, size=220):
    """The first paragraph holding a searched "phrase" (or, failing that, a searched word of four
    letters or more), around it."""
    # A phrase's words in order, whatever punctuation or spacing comes between them.
    phrases = [re.compile(r'\b' + r'\W+'.join(re.escape(w) for w in re.findall(r'\w+', p.lower())) + r'\b')
               for p in re.findall(r'"([^"]+)"', text or '') if re.search(r'\w', p)]
    words = [w.lower() for w in re.findall(r'\w+', re.sub(r'"[^"]*"', ' ', text or '')) if len(w) >= 4]
    stems = [w[:max(4, len(w) - 2)] for w in words]
    if not stems and not phrases:
        stems = [w.lower() for w in re.findall(r'\w+', text or '')]
    for i, b in enumerate(blocks):
        line = plain(b['s'])
        low = line.lower()
        hits = [m.start() for m in (p.search(low) for p in phrases) if m] or [low.find(s) for s in stems if low.find(s) >= 0]
        if hits:
            at = min(hits)
            begin = max(0, at - size // 3)
            piece = line[begin:begin + size]
            return i, ('…' if begin else '') + ' '.join(piece.split()) + ('…' if begin + size < len(line) else '')
    return None, ''


def search(home, data):
    """Sermons by words (title words count most), or by number; a page at a time."""
    if not installed(home):
        return {'installed': False, 'total': 0, 'results': []}
    query = ' '.join(str(data.get('q') or '').split())
    offset = max(0, int(data.get('offset') or 0))
    limit = min(50, int(data.get('limit') or 20))
    if str(data.get('meaning') or '') in ('1', 'true') and query:
        from server import meaning
        try:
            return {**meaning_search(home, query, most=limit), 'query': query}
        except meaning.Unavailable as error:
            return {'installed': True, 'meaning': True, 'query': query, 'total': 0, 'results': [], 'reason': str(error)}
    db = connect(home)
    try:
        by_number = find(db, {'number': query}) if re.match(r'^\s*(?:no\.?\s*)?\d+[A-Za-z]?\s*$', query, re.I) else None
        if by_number:
            return {'installed': True, 'query': query, 'total': 1, 'results': [card(by_number, {'snippet': by_number['quote']})]}
        match = fts_query(query)
        if not match:
            rows = db.execute('SELECT * FROM sermons ORDER BY number IS NULL, number, id LIMIT ? OFFSET ?', (limit, offset)).fetchall()
            total = db.execute('SELECT COUNT(*) FROM sermons').fetchone()[0]
            return {'installed': True, 'query': '', 'total': total,
                    'results': [card(r, {'snippet': r['quote']}) for r in rows]}
        total = db.execute('SELECT COUNT(*) FROM sermons_fts WHERE sermons_fts MATCH ?', (match,)).fetchone()[0]
        rows = db.execute('''SELECT s.* FROM sermons_fts f JOIN sermons s ON s.id=f.rowid WHERE sermons_fts MATCH ?
            ORDER BY bm25(sermons_fts, 10.0, 1.0) LIMIT ? OFFSET ?''', (match, limit, offset)).fetchall()
    except sqlite3.OperationalError:
        raise ValueError('Search with words, or "a phrase" in quotes')
    finally:
        db.close()
    results = []
    for r in rows:
        at, text = snippet(json.loads(zlib.decompress(r['body'])), query)
        results.append(card(r, {'snippet': text or r['quote'], 'at': at}))
    return {'installed': True, 'query': query, 'total': total, 'offset': offset, 'results': results}


def exposition_entries(db, book, chapter, start=None, end=None):
    where, params = 'n.book=? AND n.chapter=?', [book, chapter]
    if start is not None:
        where += ' AND n.verse<=? AND n.last>=?'
        params += [end, start]
    rows = db.execute(f'''SELECT n.verse,n.last,n.text,n.para,e.label,s.id,s.number,s.suffix,s.title,s.preached,s.published
        FROM exposition_notes n JOIN expositions e ON e.id=n.exposition JOIN sermons s ON s.id=e.sermon
        WHERE {where} ORDER BY n.verse, n.last, s.number, n.rowid''', params).fetchall()
    return [{'verse': r['verse'], 'last': r['last'], 'text': r['text'],
             'sermon': {'id': r['id'], 'label': f"No. {r['number']}{r['suffix']}" if r['number'] else '',
                        'title': r['title'], 'year': (r['preached'] or r['published'] or '')[:4] or None,
                        'at': r['para'], 'on': r['label']}} for r in rows]


def commentary(home, data):
    """Spurgeon's expositions on the chosen verses, shaped like one of the library's commentaries
    (each note naming the sermon it was printed with), or None when there are none."""
    if not installed(home):
        return None
    book, chapter, start, end = library.selection(data)
    db = connect(home)
    try:
        entries = exposition_entries(db, book, chapter, start, end)
    finally:
        db.close()
    if not entries:
        return None
    sid, name, short = EXPOSITIONS
    entries.sort(key=lambda e: (e['verse'] < start, e['verse'], e['last']))
    return {'id': sid, 'name': name, 'short': short, 'licence': LICENCE, 'entries': entries, 'introduction': False,
            'sections': False, 'overview': None, 'articles': [], 'sermons': True}


def chapter_column(home, book, chapter, source=None):
    """For the commentary column: Spurgeon's expositions and his sermons as two more sources, each
    with its count on the chapter; for the chosen one, its entries in verse order."""
    if not installed(home) or book not in library.ORDER:
        return [], None
    lo, hi = library.position(chapter, 0), library.position(chapter, 999)
    db = connect(home)
    try:
        notes = db.execute('SELECT COUNT(*) FROM exposition_notes WHERE book=? AND chapter=?', (book, chapter)).fetchone()[0]
        preached = db.execute('SELECT COUNT(DISTINCT sermon) FROM sermon_texts WHERE book=? AND start<=? AND finish>=?',
                              (book, hi, lo)).fetchone()[0]
        sources = [{'id': EXPOSITIONS[0], 'name': EXPOSITIONS[1], 'short': EXPOSITIONS[2], 'licence': LICENCE,
                    'count': notes, 'overview': False, 'sermons': True},
                   {'id': SERMON_COLUMN[0], 'name': SERMON_COLUMN[1], 'short': SERMON_COLUMN[2], 'licence': LICENCE,
                    'count': preached, 'overview': False, 'sermons': True}]
        if source == EXPOSITIONS[0]:
            entries = exposition_entries(db, book, chapter)
        elif source == SERMON_COLUMN[0]:
            entries = []
            for r in db.execute('''SELECT s.*, t.start AS t_start, t.finish AS t_finish FROM sermon_texts t JOIN sermons s
                    ON s.id=t.sermon WHERE t.book=? AND t.start<=? AND t.finish>=? ORDER BY t.start, t.finish, s.number''',
                                (book, hi, lo)):
                (c1, v1), (c2, v2) = library.unposition(r['t_start']), library.unposition(r['t_finish'])
                verse = max(1, v1) if c1 == chapter else 1
                last = v2 if c2 == chapter else 999
                entry = {'verse': verse, 'last': max(verse, last), 'text': r['quote'],
                         'sermon': {**card(r), 'on': library.label(book, r['t_start'], r['t_finish'])}}
                if verse <= 1 and last >= 999:
                    entry['whole'] = True
                entries.append(entry)
            entries.sort(key=lambda e: (e.get('whole', False), e['verse'], e['last']))
        else:
            return sources, None
    finally:
        db.close()
    chosen = next(s for s in sources if s['id'] == source)
    return sources, {**chosen, 'count': len(entries), 'entries': entries, 'overview': None, 'introduction': False,
                     'sections': False, 'articles': []}


def main(argv=None):
    parser = argparse.ArgumentParser(description='Read Spurgeon’s sermons into Words of Life (sermons.sqlite3).')
    parser.add_argument('folder', type=Path, help='the folder server.opendata downloaded to')
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--force', action='store_true', help='build it again even if nothing has changed')
    args = parser.parse_args(argv)
    from server.store import DEFAULT_HOME
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', DEFAULT_HOME))
    if not refresh(home, args.folder, lambda line: print(line, flush=True), force=args.force):
        print(f'{database(home)} is up to date.')
    return 0


if __name__ == '__main__':
    sys.exit(main())
