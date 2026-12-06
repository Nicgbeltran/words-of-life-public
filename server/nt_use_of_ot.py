"""G. K. Beale and D. A. Carson (eds.), *Commentary on the New Testament Use of the Old Testament*
(Baker Academic and Apollos, 2007): the author's copy, added at his word (2026-11-27: "it should 100%
accept all content I ask you to put in"). Its text stays out of Git, tests, exports and anything
published, like every copyrighted work here (AGENTS.md › Rules for the data).

It goes in twice, because the two places do different jobs:
- **a book** (books.sqlite3, `read_book`): read through in its own tab, chapter by chapter, with every
  Scripture reference linked to its verse, so Everything lists it on every verse it cites, the Old
  Testament's too (Isaiah 7:14 shows Blomberg on Matthew 1:23);
- **a commentary** (library.sqlite3, `load`): each passage and each quotation on the New Testament
  verses it discusses, in the commentary tab, Every work and Verse by verse.

The PDF is a calibre print of the e-book, read here by its text positions (pdftohtml -xml): a chapter
title centred in capitals, passage headings bold and larger ("Matthew 1:18–25", "The Prologue
(1:1–18)"), each quotation's heading bold on its own line ("1:23"), its parts led in bold italics ("A.
NT Context."), paragraphs indented, quotations set in, tables in cells, the bibliography hanging.

Every reference is resolved here, never left to a scanner later: written ones ("Isa. 7:14", "Gen. 37;
40", "Ps. 72:10–11, 15", "Jude 14"), bare ones ("in 1:23", "(see 7:1)") and relative ones ("v. 1",
"vv. 2–5a", "Verse 11"). A bare or relative one could be the New Testament book's, the Old Testament
text's being discussed, or the last one cited; the book's own Index of Scripture decides, by which of
them it lists near the page (pages estimated from the references the index places for certain). Works
that aren't Scripture keep their numbers unlinked ("Jub. 1:23", "Pss. Sol. 17:21", "Tg. Isa. 53:5",
"4 Ezra 7:28", "CD 7:18", "Ign. Eph. 7:2", "Davies and Allison 1988–1997: 1:213").

`python3 -m server.nt_use_of_ot check` compares the references linked with every entry of the index
and lists the ones not found."""
import bisect
import html
import re
import subprocess
import sys
from pathlib import Path

SOURCE = 'beale-carson'
BOOK_ID = 'beale-carson-nt-use-of-ot'
FILE = 'beale-carson-nt-use-of-ot.pdf'  # in the downloads' Personal/ folder
TITLE = 'Commentary on the New Testament Use of the Old Testament'
AUTHOR = 'G. K. Beale and D. A. Carson (eds.)'
NAME = 'Beale and Carson: Commentary on the New Testament Use of the Old Testament'
SHORT = 'Beale–Carson'
WRITTEN = '2007'
LICENCE = ('the author’s copy of the e-book (© 2007 G. K. Beale and D. A. Carson; Baker Academic and Apollos; all rights '
           'reserved): for his own study, never shared')

# The chapters: the title as set (in capitals), the New Testament books it covers, its writers.
CHAPTERS = [
    ('MATTHEW', ['Matthew'], 'Craig L. Blomberg'), ('MARK', ['Mark'], 'Rikk E. Watts'),
    ('LUKE', ['Luke'], 'David W. Pao and Eckhard J. Schnabel'), ('JOHN', ['John'], 'Andreas J. Köstenberger'),
    ('ACTS', ['Acts'], 'I. Howard Marshall'), ('ROMANS', ['Romans'], 'Mark A. Seifrid'),
    ('1 CORINTHIANS', ['1 Corinthians'], 'Roy E. Ciampa and Brian S. Rosner'),
    ('2 CORINTHIANS', ['2 Corinthians'], 'Peter Balla'), ('GALATIANS', ['Galatians'], 'Moisés Silva'),
    ('EPHESIANS', ['Ephesians'], 'Frank S. Thielman'), ('PHILIPPIANS', ['Philippians'], 'Moisés Silva'),
    ('COLOSSIANS', ['Colossians'], 'G. K. Beale'),
    ('1–2 THESSALONIANS', ['1 Thessalonians', '2 Thessalonians'], 'Jeffrey A. D. Weima'),
    ('1–2 TIMOTHY AND TITUS', ['1 Timothy', '2 Timothy', 'Titus'], 'Philip H. Towner'),
    ('HEBREWS', ['Hebrews'], 'George H. Guthrie'), ('JAMES', ['James'], 'D. A. Carson'),
    ('1 PETER', ['1 Peter'], 'D. A. Carson'), ('2 PETER', ['2 Peter'], 'D. A. Carson'),
    ('1–3 JOHN', ['1 John', '2 John', '3 John'], 'D. A. Carson'), ('JUDE', ['Jude'], 'D. A. Carson'),
    ('REVELATION', ['Revelation'], 'G. K. Beale and Sean M. McDonough'),
]
FRONT = {'PREFACE': 'Preface', 'LIST OF ABBREVIATIONS': 'Abbreviations', 'ABBREVIATIONS': 'Abbreviations',
         'INTRODUCTION': 'Introduction (G. K. Beale and D. A. Carson)'}
SKIP = {'LIST OF CONTRIBUTORS', 'CONTRIBUTORS', 'CONTENTS'}
END = 'INDEX OF SCRIPTURE AND OTHER ANCIENT WRITINGS'

# Book names as the writers give them (SBL's abbreviations, and in full), longest first in the pattern.
NAMES = {
    'Genesis': 'Gen Genesis', 'Exodus': 'Exod Exodus', 'Leviticus': 'Lev Leviticus', 'Numbers': 'Num Numbers',
    'Deuteronomy': 'Deut Deuteronomy', 'Joshua': 'Josh Joshua', 'Judges': 'Judg Judges', 'Ruth': 'Ruth',
    '1 Samuel': '1 Sam|1 Samuel', '2 Samuel': '2 Sam|2 Samuel', '1 Kings': '1 Kings|1 Kgs', '2 Kings': '2 Kings|2 Kgs',
    '1 Chronicles': '1 Chron|1 Chronicles', '2 Chronicles': '2 Chron|2 Chronicles', 'Ezra': 'Ezra',
    'Nehemiah': 'Neh Nehemiah', 'Esther': 'Esth Esther', 'Job': 'Job', 'Psalms': 'Ps Pss Psalm Psalms',
    'Proverbs': 'Prov Proverbs', 'Ecclesiastes': 'Eccles Eccl Ecclesiastes Qoh', 'Song of Solomon': 'Song|Song of Songs|Song of Solomon',
    'Isaiah': 'Isa Isaiah', 'Jeremiah': 'Jer Jeremiah', 'Lamentations': 'Lam Lamentations', 'Ezekiel': 'Ezek Ezekiel',
    'Daniel': 'Dan Daniel', 'Hosea': 'Hos Hosea', 'Joel': 'Joel', 'Amos': 'Amos', 'Obadiah': 'Obad Obadiah',
    'Jonah': 'Jon Jonah', 'Micah': 'Mic Micah', 'Nahum': 'Nah Nahum', 'Habakkuk': 'Hab Habakkuk',
    'Zephaniah': 'Zeph Zephaniah', 'Haggai': 'Hag Haggai', 'Zechariah': 'Zech Zechariah', 'Malachi': 'Mal Malachi',
    'Matthew': 'Matt Matthew', 'Mark': 'Mark', 'Luke': 'Luke', 'John': 'John', 'Acts': 'Acts', 'Romans': 'Rom Romans',
    '1 Corinthians': '1 Cor|1 Corinthians', '2 Corinthians': '2 Cor|2 Corinthians', 'Galatians': 'Gal Galatians',
    'Ephesians': 'Eph Ephesians', 'Philippians': 'Phil Philippians', 'Colossians': 'Col Colossians',
    '1 Thessalonians': '1 Thess|1 Thessalonians', '2 Thessalonians': '2 Thess|2 Thessalonians',
    '1 Timothy': '1 Tim|1 Timothy', '2 Timothy': '2 Tim|2 Timothy', 'Titus': 'Titus', 'Philemon': 'Philem Philemon Phlm',
    'Hebrews': 'Heb Hebrews', 'James': 'James Jas', '1 Peter': '1 Pet|1 Peter', '2 Peter': '2 Pet|2 Peter',
    '1 John': '1 John|1 Jn', '2 John': '2 John|2 Jn', '3 John': '3 John|3 Jn', 'Jude': 'Jude', 'Revelation': 'Rev Revelation',
}
ALIASES = {}
for _book, _names in NAMES.items():
    for _n in (_names.split('|') if '|' in _names else _names.split()):
        ALIASES[_n.lower()] = _book
ONE_CHAPTER = {'Obadiah', 'Philemon', '2 John', '3 John', 'Jude'}
OSIS = {'Genesis': 'Gen', 'Exodus': 'Exod', 'Leviticus': 'Lev', 'Numbers': 'Num', 'Deuteronomy': 'Deut', 'Joshua': 'Josh',
        'Judges': 'Judg', 'Ruth': 'Ruth', '1 Samuel': '1Sam', '2 Samuel': '2Sam', '1 Kings': '1Kgs', '2 Kings': '2Kgs',
        '1 Chronicles': '1Chr', '2 Chronicles': '2Chr', 'Ezra': 'Ezra', 'Nehemiah': 'Neh', 'Esther': 'Esth', 'Job': 'Job',
        'Psalms': 'Ps', 'Proverbs': 'Prov', 'Ecclesiastes': 'Eccl', 'Song of Solomon': 'Song', 'Isaiah': 'Isa',
        'Jeremiah': 'Jer', 'Lamentations': 'Lam', 'Ezekiel': 'Ezek', 'Daniel': 'Dan', 'Hosea': 'Hos', 'Joel': 'Joel',
        'Amos': 'Amos', 'Obadiah': 'Obad', 'Jonah': 'Jonah', 'Micah': 'Mic', 'Nahum': 'Nah', 'Habakkuk': 'Hab',
        'Zephaniah': 'Zeph', 'Haggai': 'Hag', 'Zechariah': 'Zech', 'Malachi': 'Mal', 'Matthew': 'Matt', 'Mark': 'Mark',
        'Luke': 'Luke', 'John': 'John', 'Acts': 'Acts', 'Romans': 'Rom', '1 Corinthians': '1Cor', '2 Corinthians': '2Cor',
        'Galatians': 'Gal', 'Ephesians': 'Eph', 'Philippians': 'Phil', 'Colossians': 'Col', '1 Thessalonians': '1Thess',
        '2 Thessalonians': '2Thess', '1 Timothy': '1Tim', '2 Timothy': '2Tim', 'Titus': 'Titus', 'Philemon': 'Phlm',
        'Hebrews': 'Heb', 'James': 'Jas', '1 Peter': '1Pet', '2 Peter': '2Pet', '1 John': '1John', '2 John': '2John',
        '3 John': '3John', 'Jude': 'Jude', 'Revelation': 'Rev'}
# The abbreviation written into the commentary's text where the app would read a bare reference
# against the wrong book ("in 1:23" after "Isa. 7:14" becomes "in Matt. 1:23").
SHORTS = {b: (n.split('|')[0] if '|' in n else n.split()[0]) + ('' if b in {'Ruth', 'Ezra', 'Job', 'Joel', 'Amos', 'Mark',
          'Luke', 'John', 'Acts', 'Titus', 'Jude', 'James', '1 John', '2 John', '3 John', '1 Kings', '2 Kings'} else '.')
          for b, n in NAMES.items()}

_NAME = '|'.join(sorted((re.escape(n).replace(r'\ ', r'\s') for n in ALIASES), key=len, reverse=True))
# A suffix after a verse: "11b", "5a" (never "ff" at the end of a word that follows).
_V = r'\d{1,3}[a-d]?'
_REF = rf'\d{{1,3}}(?::{_V})?(?:\s?[–-]\s?\d{{1,3}}(?::{_V})?[a-d]?)?'
WRITTEN_REF = re.compile(
    rf'(?<![\w.])(?P<name>{_NAME})(?:\.)?\s(?P<first>{_REF})'
    rf'(?P<more>(?:\s?[,;]\s?(?:cf\.\s|and\s|or\s|see\s(?:also\s)?|also\s)?(?!\d{{4}}\b){_REF}(?![\d:])(?!\s(?-i:[A-Z])))*)', re.I)
BARE_REF = re.compile(
    rf'(?<![\w.:/–-])(?P<first>\d{{1,3}}:{_V}(?:\s?[–-]\s?\d{{1,3}}(?::{_V})?[a-d]?)?)'
    rf'(?P<more>(?:\s?[,;]\s?(?:cf\.\s|and\s|or\s)?(?!\d{{4}}\b){_REF}(?![\d:])(?!\s[A-Z]))*)')
RELATIVE_REF = re.compile(
    rf'\b(?P<word>vv?|vss?|ver|verses?|Verses?)\.?\s(?P<first>{_V}(?:\s?[–-]\s?{_V})?)'
    rf'(?P<more>(?:\s?,\s?(?:and\s)?{_V}(?:\s?[–-]\s?{_V})?(?![\d:]))*)')
# What makes the name before numbers another work: "Pss. Sol.", "Gen. Rab.", "Tg. Isa.", "Ign. Eph.",
# "4 Ezra", "1 En."; and "Mart. Isa.", "Midr. Ps.", "T. Levi" and the like.
NOT_SCRIPTURE_BEFORE = re.compile(r'(?:\b(?:Tg|Frg|Ign|Pol|Midr|Mart|Asc|Liv|Apoc|Gos|Pesiq|Sipre|Mek|Lad|Hist|Odes|Ps\.-|Pseudo|Sib|T|Exag|Ezek\.\s?Trag)\.?(?:\s(?:Neof|Onq|Ps\.-J|Yer|Pro|Rab)\.)?\s$)|(?:\b[4-6]\s$)|(?:\bL\.A\.B\.\s$)')
NOT_SCRIPTURE_AFTER = re.compile(r'\s?(?:Rab(?:bah)?\.?|Sol\.|Apoc\.|Midr\.)')
# A bare "c:v" is another work's when the word before it is a work's name ("Jub. 1:23", "CD 7:18",
# "1QS 9:11", "Ant. 3.180"), or a page of a book cited by year ("1988–1997: 1:213").
CITATION_BEFORE = re.compile(r'(?:\d{4}[a-z]?(?:[–-]\d{2,4}[a-z]?)?:\s?$)|(?:\b(?:\d*Q\w*|CD|Jub|En|Bar|Sir|Wis|Tob|Jdt|Macc|Esd|Did|Clem|Barn|Herm|Vis|Mand|Sim|Ant|J\.W\.|Ag\. Ap|Dial|Apol|Haer|Sanh|Ber|Pesah|Sukkah|Yoma|Meg|Abot|Šabb|Shabb|Ned|Ta\Wan|Hag|Mid|Rab|Sol|Levi|Jud|Reu|Sim|Naph|Benj|Dan|Gad|Iss|Zeb|Mos|Ab|Isaac|Jac|Job|Adam|Eve|Mos|Ezra|Bib|Ant|Spec|Leg|Cher|Opif|Migr|Praem|Abr|Somn|Conf|Post|Her|Fug|Mut|Virt|Prob|Contempl|Flacc|Legat|Hypoth|Prov|QG|QE|LAE)\.?\s?$)')
# Words before a bare reference that leave it the writers' own ("in 1:23", "(see 7:1)", "MT 7:14").
OWN_BEFORE = re.compile(r'(?:^|[\s(\[“"‘;,—–])(?:[a-z][\w’\'-]*|LXX|MT|NT|OT|In|See|Cf\.|Compare|At|From|On|And|But|Also|Here|Then|'
                        r'With|As|Thus|This|That|Both|For|By|So|Yet|Even|When|After|Before|Since|While|Only|Note|Again|Like|'
                        r'Unlike|Similarly|Likewise|Finally|Indeed|Therefore|Hence|Already|Elsewhere|Later|Earlier)?[\s(\[“"‘]*$')

# The word heading the list a bare reference ends: "Ps." in "Ps. 66:11 [65:11 LXX]; 81:6", "En." in
# "1 En. 40; 54:6" (only numbers, brackets and "cf." between).
LIST_HEAD = re.compile(r'(?P<word>(?:[1-4]\s)?[A-Z][\w’\-]*\.?|\d*Q\w+)\s?(?:[\d:;,–\-\[\]()a-d\s]|cf\.|par\.|and\s|or\s|LXX|MT|ET)*$')
OTHER_WORKS = {'jubilees', 'enoch', 'sirach', 'baruch', 'tobit', 'judith', 'wisdom', 'josephus', 'philo', 'didache', 'barnabas',
               'hermas', 'maccabees', 'esdras', 'targum', 'mishnah', 'talmud'}
FUNCTION_WORDS = {'In', 'See', 'Cf.', 'Compare', 'At', 'From', 'On', 'And', 'But', 'Also', 'Here', 'Then', 'With', 'As', 'Thus',
                  'This', 'That', 'Both', 'For', 'By', 'So', 'Yet', 'Even', 'When', 'After', 'Before', 'Since', 'While', 'Only',
                  'Note', 'Again', 'Like', 'Unlike', 'Similarly', 'Likewise', 'Finally', 'Indeed', 'Therefore', 'Hence', 'Already',
                  'Elsewhere', 'Later', 'Earlier', 'LXX', 'MT', 'NT', 'OT', 'ET', 'Where', 'Whereas', 'If', 'Just', 'Of', 'To'}


def other_numbering(text, at):
    """Whether `at` is inside brackets giving the Hebrew or Greek numbering ("[MT 7:19, 22]",
    "[89:4, 50 MT]", "(77:16, 20 LXX)"), where the verses aren't the English Bible's."""
    opened = max(text.rfind('[', 0, at), text.rfind('(', 0, at))
    if opened < 0 or max(text.rfind(']', opened, at), text.rfind(')', opened, at)) > opened:
        return False
    close = min([i for i in (text.find(']', at), text.find(')', at)) if i >= 0] or [len(text)])
    inside = text[opened + 1:close].strip()
    return bool(re.match(r'(?:MT|LXX)\b', inside) or re.search(r'\b(?:MT|LXX)$', inside))


def own_before(before):
    """Whether a bare "c:v" is the writers' own: nothing before it, an opening bracket, a list's
    separator, a word in lower case ("in 1:23", "see 7:1") or one of FUNCTION_WORDS ("In 1:23");
    never after another word in capitals ("Soṭah 9:15", "Jub. 1:23")."""
    if before.rstrip().endswith(('(', '[')):
        return True
    m = re.search(r'([^\s(\[“"‘]+)[\s(\[“"‘]*$', before)
    if not m:
        return True
    token = m[1]
    if token[-1] in ';,:—–' or token in ('cf.', 'and', 'or', 'e.g.,', 'i.e.,'):
        return True
    word = token.strip('.,;:’\'"”)')
    return bool(word) and (word[0].islower() or token in FUNCTION_WORDS or word in FUNCTION_WORDS)


PART = re.compile(r'^[A-F]\.\s')
BODY, INDENT, SETIN, HANG, TABLE = 108, 130, 151, 173, 111


# ---------------------------------------------------------------- the PDF's lines


def lines(path):
    """[{page, top, left, right, size, bold, lead, text, cells}] in reading order: each row of the
    PDF's text, its fragments joined; `lead` is the bold italics a paragraph opens with ("A. NT
    Context."), `cells` the row cut where a gap shows a table's columns."""
    tool = subprocess.run(['pdftohtml', '-xml', '-i', '-q', '-stdout', '-enc', 'UTF-8', str(path)],
                          capture_output=True, text=True, check=True).stdout
    return lines_of(tool)


def lines_of(xml):
    sizes = dict(re.findall(r'<fontspec id="(\d+)" size="(\d+)"', xml))
    out = []
    for page, body in re.findall(r'<page number="(\d+)"[^>]*>(.*?)</page>', xml, re.S):
        rows = {}
        for top, left, width, font, raw in re.findall(
                r'<text top="(\d+)" left="(\d+)" width="(\d+)" height="\d+" font="(\d+)">(.*?)</text>', body, re.S):
            top = int(top)
            key = next((k for k in rows if abs(k - top) <= 11), top)
            text = html.unescape(re.sub(r'<[^>]+>', '', raw))
            rows.setdefault(key, []).append({'left': int(left), 'right': int(left) + int(width), 'size': int(sizes.get(font, 0)),
                                             'b': '<b>' in raw, 'i': '<i>' in raw, 'text': text})
        for top in sorted(rows):
            frags = sorted(rows[top], key=lambda f: f['left'])
            inked = [f for f in frags if f['text'].strip()]
            if not inked:
                continue
            cells, cell, end = [], '', None
            for f in frags:
                if end is not None and f['left'] - end > 25 and cell.strip():
                    cells.append(cell.strip())
                    cell = ''
                cell += f['text']
                end = f['right'] if f['text'].strip() else end
            cells.append(cell.strip())
            lead = ''
            for f in frags:
                if f['b'] and (f['i'] or f['text'].strip() in ('.', '')):
                    lead += f['text']
                elif f['text'].strip():
                    break
            out.append({'page': int(page), 'top': top, 'left': inked[0]['left'], 'right': max(f['right'] for f in inked),
                        'size': max(f['size'] for f in inked), 'bold': all(f['b'] for f in inked),
                        'lead': lead.strip() if lead.strip() and PART.match(lead.strip()) else '',
                        'text': ''.join(f['text'] for f in frags).strip(), 'cells': [c for c in cells if c]})
    return out


# ---------------------------------------------------------------- the book's shape


def shape(rows):
    """[(depth, title, [block])] in reading order: the front matter, then each chapter (depth 0),
    its sections (depth 1: an introduction, a passage, the bibliography) and each quotation (depth
    2); a block is ('p'|'q'|'t'|'b', text, part) for a paragraph, a quotation set in, a table's row,
    a bibliography entry. The index is left out (it's read by `index_entries`)."""
    titles = {t: (t, books, who) for t, books, who in CHAPTERS}
    nodes, current, blocks = [], None, None
    started = in_bib = False
    heading = []          # a heading set over lines, until the text after it
    last = None           # the row before, for joining a paragraph's lines

    def flush_heading():
        nonlocal current, blocks, heading
        if heading:
            title = ' '.join(heading)
            depth = heading_depth[0]
            blocks = []
            current = (depth, title, blocks)
            nodes.append(current)
            heading = []

    heading_depth = [1]
    for row in rows:
        text = row['text']
        centred = row['left'] > 250 and row['size'] >= 22 and len(text) < 60
        upper = re.sub(r'\s+', ' ', text).upper()
        if started and text == upper and upper.startswith('INDEX OF SCRIPTURE'):
            break
        if centred and text == upper and (upper in FRONT or upper in SKIP or upper in titles):
            flush_heading()
            started = True
            in_bib = False
            if upper in SKIP:
                blocks = None
                current = None
                continue
            if upper in titles:
                t, books, who = titles[upper]
                blocks = []
                current = (0, f'{books_title(books)} ({who})', blocks)
                nodes.append(current)
                current[2].append(('chapter', books, ''))
            else:
                blocks = []
                current = (0, FRONT[upper], blocks)
                nodes.append(current)
            last = None
            continue
        if not started or blocks is None:
            continue
        if centred and current and current[0] == 0 and not any(b[0] != 'chapter' for b in current[2]) and \
                re.fullmatch(r'[A-ZÀ-Ž .,\-’]+(?: AND [A-ZÀ-Ž .,\-’]+)?', upper):
            continue  # the chapter's writers, set under its title
        if row['size'] >= 24 and row['bold']:
            if heading and last is not None and last.get('heading'):
                heading.append(text)
            else:
                flush_heading()
                heading_depth[0] = 1
                heading = [text]
            in_bib = text == 'Bibliography'
            last = {'heading': True}
            continue
        if not in_bib and row['size'] == 22 and row['bold'] and not row['lead'] and row['left'] == BODY and \
                len(row['cells']) == 1 and QUOTATION_HEADING.fullmatch(text):
            flush_heading()
            # A quotation sits under its passage; in a chapter without passage headings (Mark) it
            # is a section of its own, never one of the introduction's.
            under = next((t for d, t, _ in reversed(nodes) if d <= 1), '')
            heading_depth[0] = 2 if nodes and nodes[-1][0] >= 1 and heading_passage(under, None, ['x']) and \
                not under.startswith(('Introduction', 'Conclusion')) else 1
            heading = [text]
            flush_heading()
            last = {'heading': True}
            continue
        flush_heading()
        if row['size'] < 20:
            continue
        if in_bib:
            if row['left'] <= SETIN + 4 or not blocks or blocks[-1][0] != 'b':
                blocks.append(['b', text, ''])
            else:
                blocks[-1][1] = joined(blocks[-1][1], text)
            last = row
            continue
        if len(row['cells']) > 1 or abs(row['left'] - TABLE) <= 1 or row['left'] > 260:
            blocks.append(['t', ' | '.join(row['cells']), ''])
            last = row
            continue
        if row['left'] >= SETIN - 4:
            if blocks and blocks[-1][0] == 'q' and last is not None and last.get('left', 0) >= SETIN - 4:
                sep = '\n' if (last['right'] - last['left']) < 480 else ' '
                blocks[-1][1] = joined(blocks[-1][1], text, sep)
            else:
                blocks.append(['q', text, ''])
            last = row
            continue
        starts = row['left'] >= INDENT - 4 or row['lead'] or not blocks or blocks[-1][0] not in ('p',) or \
            last is None or last.get('heading') or last.get('left', 0) >= SETIN - 4 or len(last.get('cells', [])) > 1
        if starts:
            blocks.append(['p', text, row['lead']])
        else:
            blocks[-1][1] = joined(blocks[-1][1], text)
        last = row
    flush_heading()
    return [(d, t, [tuple(b) for b in bl]) for d, t, bl in nodes]


QUOTATION_HEADING = re.compile(rf'(?:(?:[1-3]\s)?[A-Z][a-z]+\.?\s)?\d{{1,3}}:{_V}(?:\s?[–-]\s?(?:\d{{1,3}}:)?{_V})?'
                               rf'(?:,\s?{_V}(?:[–-]{_V})?)*(?:\s(?:LXX|MT))?|Verses?\s{_V}(?:[–-]{_V})?')
HYPHENATED = set()


def joined(before, after, sep=' '):
    """A paragraph's lines as one: a word broken over a line keeps its hyphen only where the book
    writes it so elsewhere ("pre-Christian"), and a dash at a line's end takes no space."""
    if sep == '\n':
        return before + '\n' + after
    m = re.search(r'(\w+)-$', before)
    if m and after[:1].islower():
        word = m[1] + '-' + re.match(r'[\w’]*', after)[0]
        if word.lower() in HYPHENATED:
            return before + after
        return before[:-1] + after
    if before.endswith(('—', '–', '-', '/')):
        return before + after
    return before + sep + after


def books_title(books):
    """"Matthew", "1–2 Thessalonians", "1–3 John", "1 Timothy, 2 Timothy and Titus"."""
    if len(books) == 1:
        return books[0]
    word = books[0].split()[-1]
    if all(b.split()[-1] == word and b.split()[0].isdigit() for b in books):
        return f"{books[0].split()[0]}–{books[-1].split()[0]} {word}"
    return ', '.join(books[:-1]) + ' and ' + books[-1]


# ---------------------------------------------------------------- references


def chapter_count(book, verses):
    return len(verses[book]) if verses and book in verses else 200


def valid(book, c1, v1, c2, v2, verses):
    if not verses or book not in verses:
        return True
    n = verses[book]
    if not 1 <= c1 <= len(n) or not 1 <= c2 <= len(n) or c2 < c1:
        return False
    if v1 is not None and not 1 <= v1 <= n[c1 - 1]:
        return False
    if v2 is not None and not 1 <= v2 <= n[c2 - 1]:
        return False
    return not (c1 == c2 and v1 is not None and v2 is not None and v2 < v1)


def numbers(text, book, chapter_only=None):
    """(c1, v1, c2, v2) of "7:14", "7:10–11", "1:1–2:3", "12–50", "37"; `book` decides whether a
    lone number is a chapter or (in a book of one chapter) a verse."""
    t = re.sub(r'\s', '', text)
    m = re.fullmatch(r'(\d+)(?::(\d+)[a-d]?)?(?:[–-](\d+)(?::(\d+))?[a-d]?)?', t)
    if not m:
        return None
    a, av, b, bv = (int(x) if x else None for x in m.groups())
    if book in ONE_CHAPTER and av is None:
        return (1, a, 1, b if b else a)
    if av is None:
        return (a, None, b or a, None)
    if b is None:
        return (a, av, a, av)
    if bv is None:
        return (a, av, a, b)
    return (a, av, b, bv)


def items(first, more):
    """The pieces of a list after its first: [(separator, text)]."""
    out = [('', first)]
    for m in re.finditer(rf'\s?([,;])\s?(?:cf\.\s|and\s|or\s|see\s(?:also\s)?|also\s)?({_REF})(?![\d:])(?!\s[A-Z])', more):
        out.append((m[1], m[2]))
    return out


def find(text, verses=None):
    """[{start, end, label, kind, book?, ...}] for every reference-like piece of a paragraph, in
    order: kind 'written' (a book named: resolved), 'list' (carried on from one: resolved), 'bare'
    ("7:14": to resolve), 'relative' ("v. 1": to resolve). Pieces of other works are left out."""
    found, taken = [], []

    def free(a, b):
        return all(b <= s or a >= e for s, e in taken)

    for m in WRITTEN_REF.finditer(text):
        before = text[max(0, m.start() - 14):m.start()]
        if NOT_SCRIPTURE_BEFORE.search(before) or NOT_SCRIPTURE_AFTER.match(text, m.end('name') + (1 if text[m.end('name'):m.end('name') + 1] == '.' else 0)):
            taken.append((m.start(), m.end()))
            continue
        book = ALIASES[re.sub(r'\s+', ' ', m['name']).lower()]
        pos = m.start('first')
        prev = None
        for sep, piece in items(m['first'], m['more'] or ''):
            at = text.index(piece, pos)
            pos = at + len(piece)
            if prev and sep == ',' and ':' not in piece:
                # "8:8, 10": a verse of the same chapter; "37, 40" (chapters) stays chapters.
                nums = (prev[0], int(re.match(r'\d+', piece)[0]), prev[0], int(re.findall(r'\d+', piece)[-1])) \
                    if prev[1] is not None else numbers(piece, book)
            else:
                nums = numbers(piece, book)
            if not nums or not valid(book, *nums, verses):
                break
            start = m.start() if not prev else at
            found.append({'start': start, 'end': pos, 'label': text[start:pos], 'kind': 'list' if prev else 'written',
                          'book': book, 'c1': nums[0], 'v1': nums[1], 'c2': nums[2], 'v2': nums[3],
                          **({'numbering': 'lxx'} if book == 'Psalms' and re.match(r'\s?(?:LXX|MT)\b', text[pos:pos + 5]) else {})})
            prev = (nums[2], nums[3])
        taken.append((m.start(), pos if prev else m.end()))
    for m in BARE_REF.finditer(text):
        if not free(m.start(), m.end()):
            continue
        before = text[max(0, m.start() - 24):m.start()]
        head = LIST_HEAD.search(text[max(0, m.start() - 160):m.start()])
        hint = None
        if head:
            word = re.sub(r'\s+', ' ', head['word']).rstrip('.').lower()
            if word in ALIASES and not NOT_SCRIPTURE_BEFORE.search(text[max(0, m.start() - 160):m.start()][:head.start('word')][-14:]):
                hint = ALIASES[word]  # a list carried on past a break ("Ps. 66:11 [65:11 LXX]; 81:6")
            elif head['word'].endswith('.') or re.search(r'\dQ|^CD$', head['word']) or word in OTHER_WORKS:
                taken.append((m.start(), m.end()))  # another work's list ("1 En. 40; 54:6")
                continue
        if other_numbering(text, m.start()):
            taken.append((m.start(), m.end()))  # inside "[MT 7:19, 22]" or "(77:16, 20 LXX)"
            continue
        if re.match(r'\s?(?:LXX|MT|Heb\.)[\]);]', text[m.end():m.end() + 6]):
            taken.append((m.start(), m.end()))  # another numbering, in brackets ("[65:11 LXX]")
            continue
        if not hint and (CITATION_BEFORE.search(before) or not own_before(before)):
            taken.append((m.start(), m.end()))
            continue
        pos = m.start()
        prev = None
        for sep, piece in items(m['first'], m['more'] or ''):
            at = text.index(piece, pos)
            pos = at + len(piece)
            found.append({'start': at, 'end': pos, 'label': piece, 'kind': 'bare' if not prev else 'bare-list', 'piece': piece, 'sep': sep,
                          'hint': hint})
            prev = piece
        taken.append((m.start(), pos))
    for m in RELATIVE_REF.finditer(text):
        if not free(m.start(), m.end()):
            continue
        pieces = [m['first']] + re.findall(rf'{_V}(?:\s?[–-]\s?{_V})?', m['more'] or '')
        pos = m.start('first')
        for i, piece in enumerate(pieces):
            at = text.index(piece, pos)
            pos = at + len(piece)
            found.append({'start': m.start() if i == 0 else at, 'end': pos, 'label': text[m.start() if i == 0 else at:pos],
                          'kind': 'relative', 'piece': piece})
        taken.append((m.start(), pos))
    found.sort(key=lambda f: f['start'])
    # The Greek Old Testament's numbering with the English after it ("Ps. 13:1 LXX [14:1 ET]", "Ps.
    # 6:9 LXX (6:8 ET)"): the English one is linked, in the book named before; the Greek one isn't.
    for i, f in enumerate(found):
        after = re.match(r'\s?(?:LXX\)?[,;]?\s?)?([\[(])', text[f['end']:f['end'] + 12])
        if not after:
            continue
        close = ']' if after[1] == '[' else ')'
        start = f['end'] + after.end()
        end = text.find(close, start)
        if end < 0 or not re.search(r'\b(?:ET|Eng\.?|English)\s?$', text[start:end]):
            continue
        inside = [g for g in found[i + 1:] if start <= g['start'] < end]
        if inside:
            f['numbering'] = 'lxx'
            for g in inside:
                g['et_of'] = i
    return found


def ref_key(r):
    return (r['book'], r['c1'], r['v1'], r['c2'], r['v2'])


def osis(r):
    o = OSIS[r['book']]
    a = f"{o}.{r['c1']}" + (f".{r['v1']}" if r['v1'] is not None else '')
    if (r['c2'], r['v2']) == (r['c1'], r['v1']):
        return a
    return a + f"-{o}.{r['c2']}" + (f".{r['v2']}" if r['v2'] is not None else '')


# ---------------------------------------------------------------- the index


def index_entries(rows, verses=None):
    """{(book, c1, v1, c2, v2): [pages]} from the book's Index of Scripture (Old and New Testaments;
    the Apocrypha and the other ancient writings left out)."""
    out, book, entry = {}, None, None
    # The index's own heading is the last time its title is set (the contents list it first).
    starts = [i for i, row in enumerate(rows) if re.sub(r'\s+', ' ', row['text']).strip().upper() == END]
    for row in rows[starts[-1] + 1:] if starts else []:
        text = re.sub(r'\s+', ' ', row['text']).strip()
        if text in ('Old Testament', 'New Testament'):
            book = None
            continue
        if text == 'Old Testament Apocrypha':
            book = 'skip'  # until the New Testament
            continue
        if text == 'Dead Sea Scrolls and Related Texts':
            break  # the other ancient writings: their "Jonah" and "Zechariah" are Lives of the Prophets'
        if text in NAMES:
            if book != 'skip':
                book = text
            continue
        if book in (None, 'skip'):
            continue
        m = re.fullmatch(r'(\d[\d:–\-a-d]*)\s+([\d, –-]+)', text)
        if m:
            nums = numbers(re.sub(r'[a-d](?=$|[–-])', '', m[1]), book)
            if nums and valid(book, *nums, verses):
                entry = (book, *nums)
                out.setdefault(entry, []).extend(int(p) for p in re.findall(r'\d+', m[2]))
            else:
                entry = None
        elif entry and re.fullmatch(r'[\d, –-]+', text):
            out[entry].extend(int(p) for p in re.findall(r'\d+', text))
    return out


class Pages:
    """A text offset's page of the printed book, estimated from the references the index lists on
    one or two pages only and that are written out once in the text (the longest run of them in
    order), straight between them."""

    def __init__(self, written, index):
        pairs = []
        for offset, key in written:
            pages = index.get(key)
            if pages and len(set(pages)) <= 3:
                pairs += [(offset, -p) for p in set(pages)]
        pairs.sort()
        tails, links, best = [], [], []
        for i, (off, neg) in enumerate(pairs):
            p = -neg
            j = bisect.bisect_right([pairs[t][1] * -1 for t in tails], p)
            # tails[j] holds the index of the smallest last page of a run of length j+1
            if j == len(tails):
                tails.append(i)
            else:
                tails[j] = i
            links.append(tails[j - 1] if j > 0 else None)
        k = tails[-1] if tails else None
        while k is not None:
            best.append(pairs[k])
            k = links[k]
        best.reverse()
        self.offsets = [o for o, _ in best]
        self.pages = [-n for _, n in best]

    def at(self, offset):
        if not self.offsets:
            return None
        i = bisect.bisect_left(self.offsets, offset)
        if i == 0:
            return self.pages[0]
        if i >= len(self.offsets):
            return self.pages[-1]
        o0, o1, p0, p1 = self.offsets[i - 1], self.offsets[i], self.pages[i - 1], self.pages[i]
        return p0 + (p1 - p0) * (offset - o0) / max(1, o1 - o0)


def listed(index, r, page, slack):
    """Whether the index lists the reference (or a passage holding it, or one inside it) within
    `slack` pages of `page`."""
    if page is None:
        return False
    for key in candidates_keys(index, r):
        if any(abs(p - page) <= slack for p in index[key]):
            return True
    return False


def distance(index, r, page):
    return min((abs(p - page) for key in candidates_keys(index, r) for p in index[key]), default=999)


def candidates_keys(index, r):
    if not hasattr(candidates_keys, 'by_book'):
        candidates_keys.by_book = {}
    by_book = candidates_keys.by_book.get(id(index))
    if by_book is None:
        by_book = {}
        for key in index:
            by_book.setdefault(key[0], []).append(key)
        candidates_keys.by_book[id(index)] = by_book
    a = (r['c1'], r['v1'] if r['v1'] is not None else 0)
    b = (r['c2'], r['v2'] if r['v2'] is not None else 999)
    out = []
    for key in by_book.get(r['book'], []):
        ka = (key[1], key[2] if key[2] is not None else 0)
        kb = (key[3], key[4] if key[4] is not None else 999)
        if ka <= b and a <= kb:
            out.append(key)
    return out


# ---------------------------------------------------------------- resolving a book's references


def resolve(nodes, verses, index):
    """The nodes with every reference resolved: [(depth, title, [(kind, text, part, refs)])], refs
    [{start, end, label, book, c1, v1, c2, v2, kind, how}] ('how' says how a bare one was decided).
    Also the totals: written, bare and relative found, resolved by the index, by context, dropped."""
    for _, _, blocks in nodes:
        for b in blocks:
            if b[0] in ('p', 'q', 't'):
                for w in re.findall(r'\b\w+-\w+\b', b[1]):
                    HYPHENATED.add(w.lower())
    # Pass 1: every piece, its offset in the whole text, the written ones' keys for the pages.
    offset, pieces, written, starts = 0, [], [], {}
    for n, (_, title, blocks) in enumerate(nodes):
        starts[n] = offset
        for i, b in enumerate(blocks):
            if b[0] in ('chapter', 'b'):
                continue
            found = find(b[1], verses)
            pieces.append((n, i, offset, found))
            for f in found:
                if f['kind'] in ('written', 'list'):
                    written.append((offset + f['start'], ref_key(f)))
            offset += len(b[1]) + 2
    pages = Pages(written, index)
    totals = {'written': 0, 'bare': 0, 'relative': 0, 'by index': 0, 'by context': 0, 'unlinked': 0}
    out = [(d, t, [list(b) + [[]] for b in bl]) for d, t, bl in nodes]
    # Context as it runs: the chapter's New Testament books, the passage's book and chapter, the
    # quotation's Old Testament text.
    nt_books, passage, quoted, span_here = [], None, None, None
    piece_at = {(n, i): (off, found) for n, i, off, found in pieces}
    for n, (depth, title, blocks) in enumerate(out):
        if depth == 0:
            nt_books = next((b[1] for b in blocks if b[0] == 'chapter'), [])
            passage = (nt_books[0], 1) if nt_books else None
            quoted = None
        span = heading_range(title, passage, nt_books, verses) if depth >= 1 and nt_books else None
        span_here = span if span else (span_here if depth == 2 or (depth == 1 and not span) else None) if n else None
        if span:
            totals.setdefault('headings', []).append((starts[n], dict(zip(('book', 'c1', 'v1', 'c2', 'v2'), span))))
        heading_ref = heading_passage(title, passage, nt_books)
        if heading_ref and depth >= 1:
            passage = heading_ref
            if depth == 1:
                quoted = None
        if depth == 2:
            quoted = None
        section_books = []
        for i, block in enumerate(blocks):
            if (n, i) not in piece_at:
                continue
            off, found = piece_at[(n, i)]
            last = None  # the last reference in this paragraph
            last_any = None  # the same, or a chapter named alone ("Luke 7, where … (v. 22)")
            resolved = []
            for k, f in enumerate(found):
                if f.get('et_of') is not None and found[f['et_of']].get('book_resolved'):
                    f = dict(f, hint=found[f['et_of']]['book_resolved'], kind='bare' if f['kind'] == 'relative' else f['kind'])
                if f['kind'] in ('written', 'list'):
                    totals['written'] += 1
                    r = dict(f, how='written')
                    found[k]['book_resolved'] = r['book']
                    if f.get('numbering') != 'lxx':
                        resolved.append(r)
                    if r['book'] in section_books:
                        section_books.remove(r['book'])
                    section_books.insert(0, r['book'])
                    if r['book'] not in (nt_books or []) and not quoted and depth == 2:
                        quoted = (r['book'], r['c1'])
                    if r['v1'] is not None:
                        last = r
                    last_any = dict(book=r['book'], c1=r['c2'], alone=r['v1'] is None, at=r['end'])
                    continue
                totals['bare' if f['kind'].startswith('bare') else 'relative'] += 1
                page = pages.at(off + f['start'])
                options = []
                own_option = False
                if f['kind'] == 'relative':
                    own = []
                    if passage and span_here and span_here[0] == passage[0]:
                        v = int(re.findall(r'\d+', f['piece'])[0])
                        if span_here[1] == span_here[3] == passage[1] and span_here[2] - 5 <= v <= (span_here[4] or span_here[2]) + 5:
                            own = [dict(book=passage[0], c1=passage[1])]
                            own_option = True
                    named = [dict(book=last_any['book'], c1=last_any['c1'])] if last_any and last_any.get('alone') and \
                        0 <= f['start'] - last_any['at'] < 100 else []
                    if named:
                        own, own_option = [], True
                    for ctx in named + own + ([last_any] if last_any else []) + ([dict(book=quoted[0], c1=quoted[1])] if quoted else []) + \
                               ([dict(book=passage[0], c1=passage[1])] if passage else []):
                        nums = numbers(f['piece'], ctx['book'])
                        if nums:
                            options.append(dict(book=ctx['book'], c1=ctx['c1'], v1=nums[0] if ctx['book'] in ONE_CHAPTER else nums[1] if nums[1] else nums[0],
                                                c2=ctx['c1'], v2=nums[2] if ctx['book'] in ONE_CHAPTER else (nums[3] if nums[3] else nums[2])))
                    # "v. 5": the verse numbers come from the piece itself
                    options = [dict(o, v1=int(re.findall(r'\d+', f['piece'])[0]), v2=int(re.findall(r'\d+', f['piece'])[-1])) for o in options]
                else:
                    if f.get('hint'):
                        books = [f['hint']]
                    elif f['kind'] == 'bare-list' and resolved and resolved[-1].get('book'):
                        books = [resolved[-1]['book']]
                    else:
                        books = [x for x in dict.fromkeys(([last['book']] if last else []) + ([quoted[0]] if quoted else []) +
                                                          ([passage[0]] if passage else []) + list(nt_books))]
                    narrow = len(books)
                    books += [b for b in section_books if b not in books]
                    for bk in books:
                        nums = numbers(f['piece'], bk)
                        if f['kind'] == 'bare-list' and f['sep'] == ',' and ':' not in f['piece'] and resolved and resolved[-1].get('book'):
                            p = resolved[-1]
                            nums = (p['c2'], int(re.findall(r'\d+', f['piece'])[0]), p['c2'], int(re.findall(r'\d+', f['piece'])[-1])) \
                                if p['v2'] is not None else nums
                        if nums:
                            options.append(dict(book=bk, c1=nums[0], v1=nums[1], c2=nums[2], v2=nums[3]))
                if f['kind'] == 'relative':
                    narrow = len(options)
                options = [dict(o, narrow=k < narrow) for k, o in enumerate(options)]
                options = [o for o in options if valid(o['book'], o['c1'], o['v1'], o['c2'], o['v2'], verses)]
                chosen, how = None, None
                for slack in (2, 4):
                    hits = [o for o in options if listed(index, o, page, slack)]
                    if hits:
                        # Two books both listed near: the one listed closest to the page, then in order.
                        chosen = min(hits, key=lambda o: (distance(index, o, page), hits.index(o)))
                        how = 'index'
                        break
                if not chosen and f['kind'] != 'relative' and not f.get('hint'):
                    # Any book of the Bible, when the index lists that verse near the page in one only.
                    anywhere = []
                    for bk in NAMES:
                        nums = numbers(f['piece'], bk)
                        if nums and valid(bk, *nums, verses):
                            o = dict(book=bk, c1=nums[0], v1=nums[1], c2=nums[2], v2=nums[3], narrow=False)
                            if listed(index, o, page, 2):
                                anywhere.append(o)
                    if len(anywhere) == 1:
                        chosen, how = anywhere[0], 'index'
                narrowed = [o for o in options if o['narrow']]
                head_written = f['kind'] == 'bare-list' and resolved and resolved[-1].get('how') in ('written', 'index') and \
                    resolved[-1]['end'] >= f['start'] - 12
                carried = f.get('hint') or head_written
                if f['kind'] == 'relative':
                    narrowed = narrowed[:1] if own_option else []
                elif not carried:
                    # Unplaced by the index, a bare one is taken only as the chapter's own book's,
                    # when no other book is cited before it in the paragraph ("(3:27)" in Mark).
                    narrowed = [o for o in narrowed if not last and o['book'] in (nt_books or [])]
                if not chosen and narrowed:
                    # The index doesn't place it: carried on from the list, else as read in context
                    # (the paragraph's last reference, else the quotation's text, else the passage).
                    # A book named only earlier in the section is taken on the index's word alone.
                    chosen, how = narrowed[0], 'context'
                if not chosen:
                    totals['unlinked'] += 1
                    continue
                totals['by index' if how == 'index' else 'by context'] += 1
                r = dict(f, **{key: v for key, v in chosen.items() if key != 'narrow'}, how=how)
                found[k]['book_resolved'] = r['book']
                if f.get('numbering') != 'lxx':
                    resolved.append(r)
                if r['v1'] is not None:
                    last = r
                    last_any = dict(book=r['book'], c1=r['c2'], alone=False, at=r['end'])
            block[3] = resolved
    return out, totals, pages


def heading_passage(title, passage, nt_books):
    """(book, chapter) a heading is on: "Matthew 2:1–12", "1 Thessalonians 1:9–10", "The Prologue
    (1:1–18)" (the chapter's book), "2:6" (the passage's book), "Acts 13:33"."""
    if title.strip() in NAMES:
        return (title.strip(), 1)  # a part headed by its book alone ("2 Timothy", "Titus")
    m = re.match(rf'(?:(?P<name>{_NAME})\.?\s)?(?P<c>\d{{1,3}})(?::\d|\b)', title, re.I) or \
        re.search(rf'\((?:(?P<name>{_NAME})\.?\s)?(?P<c>\d{{1,3}}):\d', title, re.I)
    if not m:
        return None
    book = ALIASES.get(re.sub(r'\s+', ' ', m['name']).lower()) if m['name'] else (passage[0] if passage else (nt_books or [None])[0])
    return (book, int(m['c'])) if book else None


def heading_range(title, passage, nt_books, verses):
    """(book, c1, v1, c2, v2) of a heading's passage, for the commentary's rows, or None."""
    m = re.match(rf'(?:(?P<name>{_NAME})\.?\s)?(?P<r>\d{{1,3}}:{_V}(?:\s?[–-]\s?(?:\d{{1,3}}:)?{_V})?(?:,\s?{_V}(?:[–-]{_V})?)*)', title, re.I) or \
        re.search(rf'\((?:(?P<name>{_NAME})\.?\s)?(?P<r>\d{{1,3}}:{_V}(?:\s?[–-]\s?(?:\d{{1,3}}:)?{_V})?)\)', title, re.I) or \
        re.fullmatch(r'Verses?\s(?P<v>\d+)(?:[–-](?P<w>\d+))?', title)
    if not m:
        return None
    if 'v' in m.groupdict() and m.groupdict().get('v'):
        if not passage:
            return None
        return (passage[0], passage[1], int(m['v']), passage[1], int(m['w'] or m['v']))
    book = ALIASES.get(re.sub(r'\s+', ' ', m['name']).lower()) if m['name'] else (passage[0] if passage else (nt_books or [None])[0])
    if not book:
        return None
    parts = re.split(r',\s?', re.sub(r'[a-d](?=$|[–,-])', '', m['r']))
    first = numbers(parts[0], book)
    if not first:
        return None
    c1, v1, c2, v2 = first
    for extra in parts[1:]:
        nums = re.findall(r'\d+', extra)
        if nums:
            v2 = max(v2 or 0, int(nums[-1])) if c2 == c1 else v2
    if v1 is None:
        return None
    return (book, c1, v1, c2, v2) if valid(book, c1, v1, c2, v2, verses) else None


# ---------------------------------------------------------------- the two outputs


def markup_of(text, refs):
    """A paragraph's words with each reference marked up for server.books (`<reference osisRef>`)."""
    out, pos = [], 0
    for r in refs:
        if r['start'] < pos:
            continue
        out.append(html.escape(text[pos:r['start']], quote=False))
        out.append(f'<reference osisRef="{osis(r)}">{html.escape(text[r["start"]:r["end"]], quote=False)}</reference>')
        pos = r['end']
    out.append(html.escape(text[pos:], quote=False))
    return ''.join(out)


def read_book(path, folder=None):
    """[(depth, title, markup)] for server.books: the front matter, the chapters, their sections and
    quotations, every reference marked up."""
    nodes, _, _ = book_parts(path, folder)
    out = []
    for depth, title, blocks, _ in walk(nodes):
        parts = []
        # The list of abbreviations is a key, not a discussion: its "Isa." isn't a reference to Isaiah.
        key = title == FRONT['LIST OF ABBREVIATIONS']
        for kind, text, part, refs in blocks:
            if key:
                refs = []
            if kind == 'chapter':
                continue
            if kind == 'b':
                parts.append(f'<p>{html.escape(text, quote=False)}</p>')
                continue
            body = markup_of(text, refs)
            if kind == 'q':
                body = body.replace('\n', '<br/>')
                parts.append(f'<lg>{body}</lg>' if '<br/>' not in body else f'<p>{body}</p>')
                continue
            if part and body.startswith(html.escape(part, quote=False)):
                body = f'<i>{html.escape(part, quote=False)}</i>' + body[len(html.escape(part, quote=False)):]
            parts.append(f'<p>{body}</p>')
        out.append((depth, title, ''.join(parts)))
    return out


def walk(nodes, verses=None):
    """(depth, title, blocks, span) for each node in order: a quotation's heading, its verse alone
    ("1:23"), named with its book, so Everything's list and the book's contents say which ("Matthew
    1:23"); `span` the New Testament passage a quotation section is on, (book, c1, v1, c2, v2), else
    None (introductions, passages' openings, bibliographies, the front matter)."""
    nt_books, passage = [], None
    for depth, title, blocks in nodes:
        span = None
        if depth == 0:
            nt_books = next((b[1] for b in blocks if b[0] == 'chapter'), [])
            passage = (nt_books[0], 1) if nt_books else None
        elif nt_books:
            if title.strip() in NAMES:
                passage = (title.strip(), 1)  # a part headed by its book alone ("2 Timothy")
            quotation = re.match(r'(?:\d{1,3}:\d|Verses?\s\d)', title)
            if depth == 2 or quotation:
                span = heading_range(title, passage, nt_books, verses)
            here = heading_passage(title, passage, nt_books)
            if here:
                passage = here
            if passage and quotation:
                title = f'{passage[0]} {title}'
        yield depth, title, blocks, span


OLD_TESTAMENT = set(list(NAMES)[:39])


def position(chapter, verse):
    return chapter * 1000 + verse


def uses(path, folder=None):
    """Where the New Testament uses the Old, as the quotation sections discuss it: [(nt_book,
    nt_start, nt_finish, ot_book, ot_start, ot_finish, section)], positions as the library writes them
    (chapter × 1000 + verse) and `section` the book's section (books.sqlite3's `sections.ord`) that
    discusses it. A section's Old Testament texts are the references it cites most: the first, and up
    to two more cited at least twice and at least half as often (measured on twelve known quotations:
    the source first in 8, among the three in 11; the parts' "B." alone found 3 and 4)."""
    from server import library
    nodes, _, _ = book_parts(path, folder)
    return pairs(nodes, library.kjv_counts(folder) if folder else None)


WIDE = 5  # a section on more New Testament verses than this (or across chapters) is a passage's
NEAR = 300  # letters: how far from an Old Testament text its New Testament verse may be cited


def wide(span):
    _, c1, v1, c2, v2 = span
    return c1 != c2 or (v2 if v2 is not None else v1) - v1 > WIDE


def nearest_use(blocks, key, span):
    """In a passage's section (Ephesians 4:17–5:20, which discusses each use as it comes), the New
    Testament verses cited nearest the Old Testament text `key` in one paragraph, within the passage
    and NEAR letters: (start, finish) positions, or None when no paragraph names both (the review,
    2026-11-27: the whole passage as the pair put Zech 8:16 on Eph 4:17, not 4:25)."""
    book, c1, v1, c2, v2 = span
    lo, hi = position(c1, v1), position(c2, v2 if v2 is not None else v1)
    best = None
    for b in blocks:
        if b[0] in ('chapter', 'b'):
            continue
        olds = [r['start'] for r in b[3] if r['book'] in OLD_TESTAMENT and r['v1'] is not None and ref_key(r) == key]
        if not olds:
            continue
        for r in b[3]:
            if r['book'] != book or r['v1'] is None:
                continue
            s = position(r['c1'], r['v1'])
            f = position(r['c2'] if r['c2'] is not None else r['c1'], r['v2'] if r['v2'] is not None else r['v1'])
            if not lo <= s <= f <= hi or wide((book, r['c1'], r['v1'], r['c2'] if r['c2'] is not None else r['c1'], r['v2'])):
                continue
            d = min(abs(r['start'] - o) for o in olds)
            if d <= NEAR and (best is None or d < best[0]):
                best = (d, s, f)
    return best[1:] if best else None


def pairs(nodes, verses=None):
    """`uses` from resolved nodes (made-up ones in the tests). A quotation's section pairs its whole
    span; a passage's section (wider than WIDE verses) pairs each text with the verse it's cited
    beside (`nearest_use`), and leaves out a text cited beside none."""
    from collections import Counter
    from server import books
    walked = list(walk(nodes, verses))
    # Each node's place in the book as the books build keeps it (it may leave a node out).
    # (A chapter's own node has no text, as read_book gives it, so the build treats it alike.)
    kept = books.shape([(d, t, '<p>x</p>' if any(b[0] != 'chapter' for b in bl) else '') for d, t, bl, _ in walked])
    ords, j = {}, 0
    for i, (_, title, _, _) in enumerate(walked):
        if j < len(kept) and kept[j][1] == books.section_title(title):
            ords[i] = j
            j += 1
    out = []
    for i, (_, _, blocks, span) in enumerate(walked):
        if not span or i not in ords:
            continue
        refs = [r for b in blocks if b[0] not in ('chapter', 'b') for r in b[3]
                if r['book'] in OLD_TESTAMENT and r['v1'] is not None]
        if not refs:
            continue
        book, c1, v1, c2, v2 = span
        passage = wide(span)
        # A passage's section discusses several uses, each cited at least twice: up to six of them.
        counted = Counter(ref_key(r) for r in refs).most_common(6 if passage else 3)
        top = counted[0][1]
        # The most-cited, and more cited at least twice and at least half as often (a composite
        # quotation's other texts, never the context verses a part names once or twice).
        for key, n in counted:
            if key != counted[0][0] and (n < 2 or n * 2 < top):
                continue
            if passage:
                near = nearest_use(blocks, key, span)
                if not near:
                    continue
                ns, nf = near
            else:
                ns, nf = position(c1, v1), position(c2, v2 if v2 is not None else v1)
            ob, oc1, ov1, oc2, ov2 = key
            out.append((book, ns, nf, ob, position(oc1, ov1), position(oc2, ov2 if ov2 is not None else ov1), ords[i]))
    return list(dict.fromkeys(out))


def load_uses(db, folder, log):
    """The `nt_uses` table (lane used-in-the-nt): Beale and Carson's pairs when the book is there,
    and UBS's parallel sets that pair an Old Testament passage with a New Testament one (read from
    the `parallels` table, so call it after those are loaded), so the Cross refs band and Context ›
    Parallels never disagree. A UBS pair Beale and Carson already have (the same books, the passages
    overlapping) isn't added again; when their New Testament passage is the wider, it takes UBS's
    narrower one and keeps its section."""
    rows = []
    path = Path(folder) / 'Personal' / FILE
    if path.exists():
        rows += [list((*r[:6], SOURCE, r[6])) for r in uses(path, folder)]
    have = {}
    for i, (nb, _, _, ob, *_) in enumerate(rows):
        have.setdefault((nb, ob), []).append(i)

    def covering(nb, ns, nf, ob, os_, of):
        """The rows already pairing these books whose passages overlap these, by index."""
        return [i for i in have.get((nb, ob), [])
                if ns <= rows[i][2] and rows[i][1] <= nf and os_ <= rows[i][5] and rows[i][4] <= of]

    def first_verse(p):
        return p + 1 if p % 1000 == 0 else p  # NASB95 has no verse 0 (a psalm's title; load_parallels)

    groups = {}
    for grp, book, start, finish in db.execute('SELECT grp, book, start, finish FROM parallels ORDER BY rowid'):
        groups.setdefault(grp, []).append((book, first_verse(start), max(first_verse(start), first_verse(finish))))
    ubs = 0
    for members in groups.values():
        old = [m for m in members if m[0] in OLD_TESTAMENT]
        new = [m for m in members if m[0] in NAMES and m[0] not in OLD_TESTAMENT]
        for nb, ns, nf in new:
            for ob, os_, of in old:
                found = covering(nb, ns, nf, ob, os_, of)
                for i in found:
                    if rows[i][6] == SOURCE and rows[i][1] <= ns and nf <= rows[i][2] and nf - ns < rows[i][2] - rows[i][1]:
                        rows[i][1], rows[i][2] = ns, nf  # Beale and Carson's section on UBS's verses
                if not found:
                    rows.append([nb, ns, nf, ob, os_, of, 'ubs', -1])
                    have.setdefault((nb, ob), []).append(len(rows) - 1)
                    ubs += 1
    rows = list(dict.fromkeys(tuple(r) for r in rows))
    db.executemany('INSERT INTO nt_uses VALUES(?,?,?,?,?,?,?,?)', rows)
    log(f'Used in the New Testament: {len(rows) - ubs:,} pairs from Beale and Carson, {ubs:,} from UBS')
    return 1 if rows else 0


_CACHE = {}


def book_parts(path, folder=None):
    key = (str(path), str(folder))
    if key not in _CACHE:
        from server import library
        verses = library.kjv_counts(folder) if folder else None
        rows = lines(path)
        index = index_entries(rows, verses)
        nodes = shape(rows)
        _CACHE[key] = resolve(nodes, verses, index) + (index,)
        _CACHE[key] = (_CACHE[key][0], _CACHE[key][1], _CACHE[key][3])
    return _CACHE[key]


def commentary_text(text, refs, surface):
    """A paragraph as the commentary shows it, where the app reads references in the text as it
    draws it (a bare "12:3" by the paragraph's last reference, else the comment's own passage): a
    bare or relative reference it would read against another book or chapter gets its book written
    in ("in 1:23" after "Isa. 7:14" becomes "in Matt. 1:23"; "v. 1" read as Micah 4 becomes "5:1")."""
    out, pos, ctx = [], 0, None
    for r in refs:
        if r['start'] < pos:
            continue
        if r['kind'] in ('written', 'list'):
            if r['v1'] is not None:
                ctx = (r['book'], r['c2'])
            continue
        app_book, app_chapter = ctx or surface
        label = text[r['start']:r['end']]
        new = None
        if r['kind'].startswith('bare'):
            if app_book != r['book']:
                new = f"{SHORTS[r['book']]} {label}"
        elif (app_book, app_chapter) != (r['book'], r['c1']):
            verse = f"{r['v1']}" + (f"–{r['v2']}" if r['v2'] not in (None, r['v1']) else '')
            new = (f"{SHORTS[r['book']]} " if app_book != r['book'] else '') + f"{r['c1']}:{verse}"
        if new:
            out.append(text[pos:r['start']])
            out.append(new)
            pos = r['end']
        ctx = (r['book'], r['c2'])
    out.append(text[pos:])
    return ''.join(out)


def commentary(path, folder=None):
    """(rows, {book: introduction}): each passage's opening and each quotation on its verses,
    (book, chapter, verse, last, text); each New Testament book's introduction (the chapter's
    sections before its first passage, and its conclusion)."""
    nodes, _, _ = book_parts(path, folder)
    from server import library
    verses = library.kjv_counts(folder) if folder else None
    rows, intros = [], {}
    nt_books, passage = [], None
    pending_intro = []

    def text_of(title, blocks, surface, with_title=True):
        paras = [title] if with_title else []
        for kind, text, part, refs in blocks:
            if kind in ('chapter', 'b'):
                continue
            paras.append(commentary_text(text, refs, surface))
        return '\n\n'.join(p for p in paras if p.strip())

    chapter_title = None
    for depth, title, blocks in nodes:
        if depth == 0:
            if nt_books and pending_intro:
                for b in nt_books:
                    intros[b] = '\n\n'.join(pending_intro)
            nt_books = next((b[1] for b in blocks if b[0] == 'chapter'), [])
            passage = (nt_books[0], 1) if nt_books else None
            pending_intro = []
            chapter_title = title
            if nt_books:
                own = text_of(title, blocks, passage, with_title=False)
                if own:
                    pending_intro.append(own)
            continue
        if not nt_books or title == 'Bibliography':
            continue
        if title.strip() in NAMES:
            passage = (title.strip(), 1)  # a part headed by its book alone ("2 Timothy")
            if any(k not in ('chapter', 'b') for k, *_ in blocks):
                pending_intro.append(text_of(title, blocks, passage))
            continue
        span = heading_range(title, passage, nt_books, verses)
        if span:
            passage = (span[0], span[1])
            book, c1, v1, c2, v2 = span
            text = text_of(title, blocks, (book, c1))
            if not any(k not in ('chapter', 'b') for k, *_ in blocks):
                continue
            last_of = (lambda c: verses[book][c - 1]) if verses and book in verses else (lambda c: 999)
            for c in range(c1, c2 + 1):
                rows.append((book, c, v1 if c == c1 else 1, v2 if c == c2 else last_of(c), text))
        else:
            # A section on no passage (the introduction's tables, a conclusion): the book's introduction.
            pending_intro.append(text_of(title, blocks, passage))
    if nt_books and pending_intro:
        for b in nt_books:
            intros[b] = '\n\n'.join(pending_intro)
    return rows, intros


def load(db, folder, log, order=213, group=('On the whole New Testament', 6)):
    """The commentary in the library (server.library.load calls it); nothing when the PDF isn't there."""
    path = Path(folder) / 'Personal' / FILE
    if not path.exists():
        return 0
    rows, intros = commentary(path, folder)
    if not rows:
        return 0
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', [(SOURCE, *r) for r in rows])
    db.executemany('INSERT INTO intros VALUES(?,?,?)', [(SOURCE, b, t) for b, t in intros.items()])
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, introductions to {len(intros)} books')
    return 1


# ---------------------------------------------------------------- the check


def check(path, folder):
    """How the references linked compare with the book's Index of Scripture: entries found near
    their page, and those not (printed)."""
    nodes, totals, index = book_parts(path, folder)
    linked = []
    offset = 0
    for _, _, blocks in nodes:
        for kind, text, part, refs in blocks:
            if kind in ('chapter', 'b'):
                continue
            for r in refs:
                linked.append((offset + r['start'], r))
            offset += len(text) + 2
    written = [(o, ref_key(r)) for o, r in linked if r['how'] == 'written']
    pages = Pages(written, index)
    linked += totals.get('headings', [])
    by_page = {}
    for o, r in linked:
        p = pages.at(o)
        if p is not None:
            by_page.setdefault(r['book'], []).append((p, r))
    total = hit = 0
    missing = []
    for key, plist in index.items():
        book = key[0]
        for p in sorted(set(plist)):
            total += 1
            near = [r for q, r in by_page.get(book, []) if abs(q - p) <= 3]
            probe = dict(book=key[0], c1=key[1], v1=key[2], c2=key[3], v2=key[4])
            if any(key in candidates_keys({key: [0]}, r) or ref_key(r) == key or overlaps(probe, r) for r in near):
                hit += 1
            else:
                missing.append((p, key))
    return totals, total, hit, missing


def overlaps(a, b):
    if a['book'] != b['book']:
        return False
    a1, a2 = (a['c1'], a['v1'] or 0), (a['c2'], a['v2'] if a['v2'] is not None else 999)
    b1, b2 = (b['c1'], b['v1'] or 0), (b['c2'], b['v2'] if b['v2'] is not None else 999)
    return a1 <= b2 and b1 <= a2


def main(argv=None):
    argv = sys.argv[1:] if argv is None else argv
    folder = Path.home() / 'Downloads' / 'Words of Life data'
    path = Path(argv[1]) if len(argv) > 1 else folder / 'Personal' / FILE
    if argv and argv[0] == 'check':
        totals, total, hit, missing = check(path, folder)
        print('References in the text:', {k: v for k, v in totals.items() if k != 'headings'},
              f"and {len(totals.get('headings', [])):,} headings on New Testament passages")
        print(f'Index of Scripture: {hit:,} of {total:,} entries linked near their page ({hit / max(1, total):.1%})')
        for p, key in sorted(missing, key=lambda m: (m[0], str(m[1])))[:400]:
            book, c1, v1, c2, v2 = key
            print(f'  p. {p}: {book} {c1}' + (f':{v1}' if v1 else '') + (f'–{c2}:{v2}' if (c2, v2) != (c1, v1) and v2 else ''))
        return 0
    if argv and argv[0] == 'outline':
        for depth, title, markup in read_book(path, folder):
            print('  ' * depth + title, f'({len(re.sub(r"<[^>]+>", "", markup).split()):,} words, '
                  f'{markup.count("<reference"):,} references)')
        return 0
    print(__doc__)
    return 0


if __name__ == '__main__':
    sys.exit(main())
