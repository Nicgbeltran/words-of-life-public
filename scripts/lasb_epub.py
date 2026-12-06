#!/usr/bin/env python3
"""Reads the NIV Life Application Study Bible, Third Edition (Tyndale and Zondervan's e-book, the
ePub in the author's Downloads) into the parts the library shows:

- the NIV text (2011), every verse at its number, with the section headings, the psalms' titles,
  the Psalter's five books and Psalm 119's stanzas, and the NIV's own footnotes (a translation);
- the Life Application notes, each on the verses its reference names, with the book's outline
  (its lettered sections and the blurb under each) and each psalm's theme and author, kept as notes
  on the verses they open (a commentary);
- the introductions to the 66 books: the opening essay, Vital Statistics, the Blueprint and the
  Megathemes;
- the profiles of the Bible's people (strengths, weaknesses, lessons, vital statistics, key verse),
  the charts and the articles (the harmonies, the time between the Testaments), as articles on the
  passages they cite;
- the maps, with their keys, on the chapters they draw (pictures).

    python3 scripts/lasb_epub.py extract ~/Downloads/"NIV Life Application Study Bible 3rd Edition.epub"
    python3 -m server.library "$HOME/Downloads/Words of Life data"

It writes `lasb.json` and `pictures/` to `~/Downloads/Words of Life data/LASB/`. The e-book is
marked up by verse (`vs-Gen.1.2` anchors, `vn` numbers, `tr` footnote letters, `cr` cross-reference
letters), so this reads only its markup, never guessed wording; standard library only.

The notes are © Tyndale House Publishers and the NIV © Biblica, all rights reserved: they stay
outside Git and are never exported (server/lasb.py), like the MacArthur Study Bible.
"""
import argparse
import html
import json
import re
import sys
import zipfile
from html.parser import HTMLParser
from pathlib import Path, PurePosixPath

OUT = Path.home() / 'Downloads/Words of Life data/LASB'
BOOKS = ['Genesis', 'Exodus', 'Leviticus', 'Numbers', 'Deuteronomy', 'Joshua', 'Judges', 'Ruth', '1 Samuel',
         '2 Samuel', '1 Kings', '2 Kings', '1 Chronicles', '2 Chronicles', 'Ezra', 'Nehemiah', 'Esther', 'Job',
         'Psalms', 'Proverbs', 'Ecclesiastes', 'Song of Solomon', 'Isaiah', 'Jeremiah', 'Lamentations', 'Ezekiel',
         'Daniel', 'Hosea', 'Joel', 'Amos', 'Obadiah', 'Jonah', 'Micah', 'Nahum', 'Habakkuk', 'Zephaniah',
         'Haggai', 'Zechariah', 'Malachi', 'Matthew', 'Mark', 'Luke', 'John', 'Acts', 'Romans', '1 Corinthians',
         '2 Corinthians', 'Galatians', 'Ephesians', 'Philippians', 'Colossians', '1 Thessalonians',
         '2 Thessalonians', '1 Timothy', '2 Timothy', 'Titus', 'Philemon', 'Hebrews', 'James', '1 Peter', '2 Peter',
         '1 John', '2 John', '3 John', 'Jude', 'Revelation']
ROMAN = {'I': 'One', 'II': 'Two', 'III': 'Three', 'IV': 'Four', 'V': 'Five'}

# Paragraph classes of the NIV pages that aren't the Bible's words.
HEADINGS = {'outline-3', 'outline-3-roman', 'psa-title-ch', 'psa-title-ch-hd', 'psa-book', 'psa-hebrew', 'text-critical'}
OUTLINE = {'outline-1', 'outline-2', 'outline-blurb', 'psa-theme', 'psa-author'}
SKIP_P = {'chapter-number', 'h1', 'h2', 'toc', 'KeyMap-ref', 'Chart-ref', 'Map-ref', 'Profile-ref'}
SKIP_INLINE = {'cr', 'tr', 'vn', 'vn-red', 'lasb-loc'}
BLOCKS = {'p', 'div', 'li', 'tr', 'h1', 'h2', 'h3', 'h4', 'table', 'section'}
VOID = {'br', 'img', 'hr', 'meta', 'link', 'input'}


def clean(text):
    text = html.unescape(text).replace('­', '').replace('​', '').replace('﻿', '')
    text = re.sub(r'[     ]', ' ', text)
    return re.sub(r'[ \t\r\n]+', ' ', text)


SMALL = {'a', 'an', 'and', 'as', 'at', 'but', 'by', 'for', 'from', 'in', 'into', 'of', 'on', 'or', 'the', 'to', 'with'}


def headline(caps):
    """"DAYS OF CREATION" as a title: "Days of Creation"."""
    words = caps.lower().split(' ')
    # After "A." the next word starts the title too.
    out = [w if i and w in SMALL and not re.fullmatch(r'[a-z0-9]+\.', words[i - 1]) else w[:1].upper() + w[1:]
           for i, w in enumerate(words)]
    return re.sub(r'(?<=\w)-(\w)', lambda m: '-' + m[1].upper(), ' '.join(out))  # "Made-Up", as titles set it


def hidden(classes):
    """Words the e-book keeps for print ("on page 0000") or hides from e-readers."""
    return any(c == 'print' or c.startswith('print') or c == 'ebook-hid' for c in classes)


class Blocks(HTMLParser):
    """A page as blocks in order: (classes of the block and its parents, text, bold first words).
    Inline words in a bold or heading span at a paragraph's start are its run-in headword."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.stack, self.blocks, self.text, self.skip, self.lead, self.bold = [], [], [], 0, None, 0

    def classes(self):
        return [c for _, cs, _ in self.stack for c in cs]

    def flush(self):
        words = clean(''.join(self.text)).strip()
        if words:
            lead = clean(self.lead).strip() if self.lead else ''
            self.blocks.append((self.classes(), words, lead))
        self.text, self.lead = [], None

    def handle_starttag(self, tag, attrs):
        if tag in VOID:
            if tag == 'br':
                self.text.append('\n')
            return
        cs = (dict(attrs).get('class') or '').split()
        skip = hidden(cs) or tag in ('script', 'style', 'head', 'title')
        if tag in BLOCKS:
            self.flush()
        self.stack.append((tag, cs, skip))
        if skip:
            self.skip += 1
        bold = tag in ('b', 'strong') or any(c in ('b', 'bold', 'vital-subhead') for c in cs)
        if bold and not self.skip and not clean(''.join(self.text)).strip():
            self.lead = ''
        if bold:
            self.bold += 1

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        while self.stack:
            t, cs, skip = self.stack.pop()
            if skip:
                self.skip -= 1
            if t in ('b', 'strong') or any(c in ('b', 'bold', 'vital-subhead') for c in cs):
                self.bold -= 1
            if t == tag:
                break
        if tag in BLOCKS:
            self.flush()

    def handle_data(self, data):
        if self.skip:
            return
        self.text.append(data)
        if self.lead is not None and self.bold:
            self.lead += data


def blocks(markup):
    parser = Blocks()
    parser.feed(markup)
    parser.close()
    parser.flush()
    return parser.blocks


def paragraphs(markup, drop=()):
    """A page's words as paragraphs ("\\n\\n" between them); a paragraph opening with a bold
    headword keeps it as its first line, which the apps set bold, run in."""
    out = []
    for classes, words, lead in blocks(markup):
        if any(c in drop for c in classes):
            continue
        if lead and len(lead) < 80 and words.startswith(lead) and len(words) > len(lead) + 2:
            words = lead.rstrip(' :.') + ('.' if not re.search(r'[.:?!]$', lead.strip()) else '') + '\n' + words[len(lead):].lstrip(' :.')
        out.append(words)
    return '\n\n'.join(out)


# MARK: The NIV pages

class Chapter(HTMLParser):
    """One chapter's page: verses (words, headings before them, footnote ids) and the outline's notes."""

    def __init__(self):
        super().__init__(convert_charrefs=True)
        self.verse = None
        self.words, self.headings, self.footnotes, self.outline = {}, {}, {}, []
        self.stack = []  # (tag, classes, mode)
        self.buffer = []
        self.pending = []  # headings met before the next verse's anchor

    def mode(self):
        for _, _, m in reversed(self.stack):
            if m:
                return m
        return None

    def handle_starttag(self, tag, attrs):
        a = dict(attrs)
        cs = (a.get('class') or '').split()
        if tag == 'a' and 'verse' in cs and (a.get('id') or '').startswith('vs-'):
            parts = a['id'][3:].split('.')
            self.verse = int(parts[-1])
            self.words.setdefault(self.verse, [])
            if self.pending:
                self.headings.setdefault(self.verse, []).extend(self.pending)
                self.pending = []
            return
        if tag in VOID:
            return
        mode = None
        if hidden(cs) or (tag == 'div' and ('right' in cs or 'Index' in cs)):
            mode = 'skip'
        elif tag == 'p' and set(cs) & SKIP_P:
            mode = 'skip'
        elif tag == 'p' and set(cs) & HEADINGS:
            mode = 'heading'
        elif tag == 'p' and set(cs) & OUTLINE:
            mode = 'outline'
        elif tag in ('a', 'span') and (set(cs) & SKIP_INLINE or any(c.startswith('vn-') for c in cs)):
            if 'tr' in cs and self.verse is not None:
                target = (a.get('href') or '').split('#')[-1]
                self.footnotes.setdefault(self.verse, []).append(target)
            mode = 'skip'
        if tag == 'p' and self.mode() is None and self.verse is not None:
            self.words[self.verse].append(' ')
        self.stack.append((tag, cs, mode))
        if mode in ('heading', 'outline'):
            self.buffer = []

    def handle_endtag(self, tag):
        if tag in VOID:
            return
        while self.stack:
            t, cs, mode = self.stack.pop()
            if mode in ('heading', 'outline') and t == tag:
                words = clean(''.join(self.buffer)).strip()
                if words:
                    if mode == 'heading':
                        self.add_heading(cs, words)
                    else:
                        self.outline.append((self.verse_next(), cs, words))
                self.buffer = []
            if t == tag:
                break

    def verse_next(self):
        return self.verse or 1

    def add_heading(self, cs, words):
        if 'psa-book' in cs:
            # "BOOK TWO (PSALMS 42:1–72:20)" as the other Bibles name it: "Book Two".
            m = re.match(r'(?i)book\s+([a-z]+)', words)
            words = f'Book {ROMAN.get(m[1].upper(), m[1].title())}' if m else words.title()
        elif 'psa-hebrew' in cs:
            words = re.sub(r'^[֐-׿\s]+', '', words).strip()
        elif 'outline-3-roman' in cs:
            words = re.sub(r'\s*\([^)]*\)\s*$', '', words)  # the harmony's number and parallels
        # A heading before the verse's anchor (most) waits for it; after the anchor, it's that verse's.
        if self.verse is not None and not ''.join(self.words.get(self.verse, [])).strip():
            self.headings.setdefault(self.verse, []).append(words)
        else:
            self.pending.append(words)

    def handle_data(self, data):
        mode = self.mode()
        if mode == 'skip':
            return
        if mode in ('heading', 'outline'):
            self.buffer.append(data)
        elif self.verse is not None:
            self.words[self.verse].append(data)


def footnote_texts(zf, names):
    """Each footnote's words by its id ("tn-Gen.1.26-a_NIV-Textnote_LASB"), without its letter and reference."""
    out = {}
    for name in names:
        page = zf.read(name).decode('utf-8')
        for fid, body in re.findall(r'<div class="NIV-Textnote" id="([^"]+)">(.*?)</div>', page, re.S):
            body = re.sub(r'<span class="tn-marker">.*?</span>', '', body, flags=re.S)
            body = re.sub(r'<a class="tn-ref"[^>]*>.*?</a>', '', body, flags=re.S)
            out[fid] = clean(re.sub(r'<[^>]+>', '', body)).strip()
    return out


# MARK: References

def place(ref, chapters):
    """A note's reference ("1:1-31", "1:3–2:7", "23:2, 3", "5" in a one-chapter book) as
    (c1, v1, c2, v2) ranges, or [] when it isn't one."""
    ref = ref.strip().replace('–', '-').replace('—', '-')
    out, chapter = [], None
    for item in re.split(r'\s*[,;]\s*', ref):
        m = re.fullmatch(r'(?:(\d+):)?(\d+)[a-c]?(?:-(?:(\d+):)?(\d+)[a-c]?)?', item)
        if not m:
            return out
        c1, v1, c2, v2 = m.groups()
        if c1:
            chapter = int(c1)
        elif chapter is None:
            if chapters != 1:
                return out
            chapter = 1
        v1 = int(v1)
        end_c = int(c2) if c2 else chapter
        end_v = int(v2) if v2 else v1
        out.append([chapter, v1, end_c, end_v])
        chapter = end_c
    return out


def book_of(name):
    """"01-Gen-001_StudyNotes.xhtml" → Genesis."""
    m = re.match(r'(\d\d)-', PurePosixPath(name).name)
    return BOOKS[int(m[1]) - 1] if m and 1 <= int(m[1]) <= 66 else None


def body(page):
    return page[page.find('<body'):]


# MARK: Reading the e-book

def extract(epub):
    zf = zipfile.ZipFile(epub)
    names = sorted(zf.namelist())
    data = {'title': 'NIV Life Application Study Bible, Third Edition', 'books': [], 'articles': [], 'pictures': []}
    books = {b: {'book': b, 'verses': [], 'notes': [], 'intro': ''} for b in BOOKS}

    # The NIV, chapter by chapter, with its footnotes.
    notes = footnote_texts(zf, [n for n in names if n.startswith('NIV-Textnotes/')])
    counts = {}
    for name in names:
        m = re.match(r'NIV/(\d\d)-[^-]+-(\d{3})\.\d{3}-\d{3}\.\d{3}_NIV\.xhtml$', name)
        if not m:
            continue
        book, chapter = BOOKS[int(m[1]) - 1], int(m[2])
        page = Chapter()
        page.feed(zf.read(name).decode('utf-8'))
        page.close()
        for verse in sorted(page.words):
            text = clean(''.join(page.words[verse])).strip()
            text = re.sub(r'\s+([,.;:!?’”)])', r'\1', text)
            heading = '\n'.join(page.headings.get(verse, [])) or None
            foot = [notes[f] for f in page.footnotes.get(verse, []) if notes.get(f)]
            if not text:
                # A verse the NIV leaves out (Matthew 17:21): no row, as the ESV has none; its
                # footnote ("Some manuscripts include here…") goes with the verse before.
                rows = books[book]['verses']
                if rows and rows[-1][0] == chapter and foot:
                    rows[-1][4] = (rows[-1][4] or []) + foot
                continue
            books[book]['verses'].append([chapter, verse, text, heading, foot or None])
        counts[book] = max(counts.get(book, 0), chapter)
        # The outline's sections and blurbs, and each psalm's theme and author, as notes on the verse they open.
        run = []
        for verse, cs, words in page.outline:
            run.append((verse, cs, words))
        merged = []
        for verse, cs, words in run:
            # Joined only at one verse: a part left with no blurb ("7. Abraham dies") never takes in the
            # next part's heading verses later (Codex, 2026-10-18: Genesis 25:19's went to verse 1).
            same = bool(merged) and merged[-1][2] == 'head' and merged[-1][0] == verse
            if 'outline-blurb' in cs and same:
                v, head, _ = merged.pop()
                merged.append((v, f'{head}\n{words}', 'done'))
            elif set(cs) & {'outline-1', 'outline-2'}:
                if words.isupper():
                    words = re.sub(r'^([a-z])\.', lambda m: m[1].upper() + '.', headline(words))
                if same:  # "A. …" over "1. …": one heading over the other
                    v, head, _ = merged.pop()
                    merged.append((v, f'{head} · {words}', 'head'))
                else:
                    merged.append((verse, words, 'head'))
            elif 'psa-theme' in cs or 'psa-author' in cs:
                label, _, rest = words.partition(':')
                merged.append((verse, f'{label.strip()}.\n{rest.strip()}', 'done'))
            else:
                merged.append((verse, words, 'done'))
        for verse, text, state in merged:
            # A numbered part with no words under it ("1. Adam and Eve") stays in the introduction's outline.
            if state == 'head' and '\n' not in text and not re.match(r'[A-Z]\. ', text):
                continue
            books[book]['notes'].append({'places': [[chapter, verse, chapter, verse]], 'text': text, 'kind': 'outline'})

    # The study notes.
    for name in names:
        if not re.match(r'StudyNotes/\d\d-.*_StudyNotes\.xhtml$', name):
            continue
        book = book_of(name)
        page = zf.read(name).decode('utf-8')
        for div in re.findall(r'<div class="StudyNote"[^>]*>(.*?)</div>\s*</section>', page, re.S):
            m = re.search(r'<a class="note-ref"[^>]*>(.*?)</a>', div, re.S)
            ref = clean(re.sub(r'<[^>]+>', '', m[1])).strip() if m else ''
            places = place(ref, counts.get(book, 1))
            if not places:
                href = re.search(r'#vs-[^.]+\.(\d+)\.(\d+)', div)
                if not href:
                    continue
                places = [[int(href[1]), int(href[2]), int(href[1]), int(href[2])]]
            text = paragraphs(re.sub(r'<a class="note-ref"[^>]*>.*?</a>', '', div, count=1, flags=re.S))
            if text:
                books[book]['notes'].append({'places': places, 'ref': ref, 'text': text, 'kind': 'note'})

    # The introductions.
    for name in names:
        if re.match(r'BookIntros/\d\d-.*_BookIntro\.xhtml$', name) and (book := book_of(name)):
            text = paragraphs(body(zf.read(name).decode('utf-8')), drop={'th-mega-subtitle', 'timeline-title', 'timeline-text'})
            # The e-book's tabs over the essay ("Vital Statistics Timeline The Blueprint Megathemes")
            # and its title; the timeline is a picture, so its heading goes too.
            text = re.sub(r'^(?:(?:Vital Statistics|Timeline|The Blueprint|Megathemes)\n\n)+', '', text)
            text = re.sub(rf'^{re.escape(book)}\n\n', '', text, flags=re.I)
            text = text.replace('\n\nTimeline\n\n', '\n\n')
            # "PURPOSE:" over its words: a run-in heading, as the apps set them.
            text = re.sub(r'(?m)^([A-Z][A-Z ’\'-]+):\n\n', lambda m: m[1].title().replace('’S', '’s') + ':\n', text)
            books[book]['intro'] = text

    # Profiles, charts and articles; each book's index of its charts and profiles says whose they are.
    owner = {}
    for name in names:
        if m := re.match(r'(Charts|Profiles)/(\d\d)-[^/]*_Index\.xhtml$', name):
            for href in re.findall(r'href="([^"#]+)', zf.read(name).decode('utf-8')):
                owner.setdefault(f'{m[1]}/{PurePosixPath(href).name}', BOOKS[int(m[2]) - 1])
    for folder, group in [('Profiles/', 'profiles'), ('Charts/', 'charts'), ('Articles/', 'articles'), ('Reference/', 'articles')]:
        for name in names:
            if not name.startswith(folder) or not name.endswith('.xhtml') or re.search(r'(^|/)00_|_Index\.xhtml$', name):
                continue
            page = zf.read(name).decode('utf-8')
            t = re.search(r'class="(?:pro-name|chart-title|h1)"[^>]*>(.*?)</p>', page, re.S)
            title = clean(re.sub(r'<[^>]+>', '', t[1])).strip() if t else ''
            if not title:
                t = re.search(r'<title>(.*?)</title>', page, re.S)
                title = clean(t[1]).strip() if t else PurePosixPath(name).stem
            text = paragraphs(body(page))
            # A profile or chart opens with the passage it's printed beside ("Exodus 32:1-35", or
            # "1:1" in its own book), then the name again.
            ref = ''
            if title and text.lower().startswith(title.lower()):
                text = text[len(title):].lstrip('\n ')
            first, _, rest = text.partition('\n\n')
            if text.startswith('Index to '):
                continue
            if len(first) < 100 and re.match(r'(?:(?:[1-3] )?[A-Z][a-z]+(?: of [A-Z][a-z]+)? )?\d+(?::\d+|[–-]\d+|$|[,;])', first) \
                    and not re.search(r'[.!?]$', first.strip()):
                ref, text = first.strip(), rest
            if title and text.lower().startswith(title.lower()):
                text = text[len(title):].lstrip('\n ')
            if title.isupper():
                title = headline(title)
            if text:
                data['articles'].append({'group': group, 'title': title, 'ref': ref, 'text': text, 'file': name,
                                         'book': owner.get(name)})

    # The maps: each map page's picture and its key.
    (OUT / 'pictures').mkdir(parents=True, exist_ok=True)
    for name in names:
        if not re.match(r'Maps/[^/]+_Map\.xhtml$', name) or name.startswith('Maps/00_'):
            continue
        page = zf.read(name).decode('utf-8')
        sources = [s for s in re.findall(r'src="([^"]+)"', page) if not s.endswith('key.jpg')]
        if not sources:
            continue
        path = str(PurePosixPath(name).parent / sources[0])
        path = str(PurePosixPath(*[p for p in PurePosixPath(path).parts]))
        while '/../' in path or path.startswith('../'):
            path = re.sub(r'[^/]+/\.\./', '', path, count=1)
        if path not in names:
            continue
        t = re.search(r'class="mapkey-title"[^>]*>(.*?)</p>', page, re.S) or re.search(r'<title>(.*?)</title>', page, re.S)
        title = clean(re.sub(r'<[^>]+>', '', t[1])).strip() if t else PurePosixPath(name).stem
        caption = paragraphs(body(page))
        if caption.lower().startswith(title.lower()):
            caption = caption[len(title):].lstrip('\n ')
        file = 'pictures/' + PurePosixPath(path).name
        (OUT / file).write_bytes(zf.read(path))
        book = None
        if m := re.match(r'(\d\d)-', PurePosixPath(path).name):
            book = BOOKS[int(m[1]) - 1] if 1 <= int(m[1]) <= 66 else None
        data['pictures'].append({'title': title, 'caption': caption, 'file': file, 'book': book})

    data['books'] = [books[b] for b in BOOKS]
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / 'lasb.json').write_text(json.dumps(data, ensure_ascii=False), encoding='utf-8')
    verses = sum(len(b['verses']) for b in data['books'])
    notes = sum(1 for b in data['books'] for n in b['notes'] if n['kind'] == 'note')
    outline = sum(1 for b in data['books'] for n in b['notes'] if n['kind'] == 'outline')
    intros = sum(1 for b in data['books'] if b['intro'])
    groups = {}
    for a in data['articles']:
        groups[a['group']] = groups.get(a['group'], 0) + 1
    print(f'NIV: {verses:,} verses; notes: {notes:,} (+{outline:,} outline and psalm notes); intros: {intros}; '
          f'articles: {groups}; maps: {len(data["pictures"])}', file=sys.stderr)
    for b in data['books']:
        if not b['verses'] or not any(n['kind'] == 'note' for n in b['notes']) or not b['intro']:
            print(f'  {b["book"]}: {len(b["verses"])} verses, {len(b["notes"])} notes, intro {bool(b["intro"])}', file=sys.stderr)


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = parser.add_subparsers(dest='command', required=True)
    p = sub.add_parser('extract', help='read the e-book into ~/Downloads/Words of Life data/LASB/')
    p.add_argument('epub', type=Path)
    args = parser.parse_args()
    if args.command == 'extract':
        extract(args.epub)


if __name__ == '__main__':
    main()
