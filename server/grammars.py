"""unfoldingWord's Hebrew (UHG), Aramaic (UAG) and Greek (UGG) grammars, as articles keyed to the
grammatical terms of the Open Scriptures Hebrew Bible's and Robinson's parsing codes, so a word
study can open the article on its stem, conjugation, tense, voice, mood, person, gender, number,
case or state (server/language.py keeps them; `grammar_terms` there maps a code to articles).

Read from their reStructuredText sources on Door43 (pinned commits): headings, paragraphs, lists,
notes, the paradigm tables and the worked examples (the original, a transliteration, a word-for-word
gloss and a translation), with their references (the Hebrew Bible's verse numbers given as NASB95
numbers them) and their links between articles. CC BY-SA 4.0. Changed here (converted, empty
headings and empty articles left out), so named without unfoldingWord's trademark, as its licence
asks of a changed copy. The Greek grammar is unfinished: its pages marked UNDER CONSTRUCTION keep
the mark and are flagged so the app says so.

Why articles and not books: the app needs to open the one article a parsing names, in a popover or
a sheet beside the word study, and each article is a short reference page; the grammars are also
listed article by article (their own order and nesting) in the Library to read through.
"""
import csv
import io
import re
import zipfile
from pathlib import Path

from server import language
from server.lexicons import Node, book_named, tree
from server.wordstudy import BOOKS

D43 = 'https://' + 'g' + 'it.door43.org/unfoldingWord/'
GRAMMAR_COMMITS = {
    'uhg': ('en_uhg', 'ddad74ff2632140569c8ab49cf2950bd4cccf768'),
    'uag': ('en_uag', '6babf1977048702caa3bddf12f57507e318caf0e'),
    'ugg': ('en_ugg', 'e358acbf9c86ae0f0c381df0ccf5e1ddd7e54a84'),
}
DOWNLOADS = {f'unfoldingWord/grammars/{repo}-{commit[:7]}.zip': D43 + f'{repo}/archive/{commit}.zip'
             for repo, commit in GRAMMAR_COMMITS.values()}
NAMES = {
    'uhg': ('Hebrew Grammar (an open reference grammar)', 'Hebrew grammar', 'hbo'),
    'uag': ('Aramaic Grammar (an open reference grammar)', 'Aramaic grammar', 'arc'),
    'ugg': ('Greek Grammar (an open reference grammar, unfinished)', 'Greek grammar', 'grc'),
}


def licence(source):
    repo, commit = GRAMMAR_COMMITS[source]
    return ('CC BY-SA 4.0. Adapted (converted from its reStructuredText, empty headings and articles left out) from the '
            f'original work by unfoldingWord, available from unfoldingword.org/{source} (Door43 {repo}, commit {commit[:7]})')


USFM = ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM '
        'EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP '
        'COL 1TH 2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split()
BY_USFM = dict(zip(USFM, BOOKS))
REFERENCE = re.compile(r'\b((?:[1-3]\s?)?[A-Za-z][A-Za-z]{1,13}\.?)\s(\d{1,3}):(\d{1,3})(?:\s?[-–]\s?(\d{1,3})(?::(\d{1,3}))?)?([a-c]?)\b')
UNDERLINE = re.compile(r'^([=\-~^"\'`#*+_.:])\1{2,}\s*$')
TRADEMARK = re.compile(r'unfoldingWord®?\s+((?:Hebrew|Aramaic|Greek) Grammar)')


# ---------------------------------------------------------------- the sources


class Grammar:
    """One grammar's files, read from its archive; includes may reach into another grammar's."""

    def __init__(self, source, files, others):
        self.source = source
        self.files = files  # {'content/verb.rst': text}
        self.others = others  # {'uhg': Grammar}

    def read(self, path):
        return self.files.get(path)

    def expand(self, path, seen=()):
        """A file's lines with its includes put in (by path from the including file, or into another
        grammar as `en_uhg/content/includes/…`), honouring :start-after: and :end-before:."""
        text = self.read(path)
        if text is None or path in seen:
            return []
        lines = text.replace('\r\n', '\n').replace('\t', '    ').split('\n')
        out = []
        i = 0
        while i < len(lines):
            m = re.match(r'^(\s*)\.\.\s+includes?::\s*(\S+)', lines[i])
            if not m:
                out.append(lines[i])
                i += 1
                continue
            indent, target = m[1], m[2]
            options = {}
            i += 1
            while i < len(lines) and re.match(r'^\s+:([\w-]+):\s*(.*)$', lines[i]):
                o = re.match(r'^\s+:([\w-]+):\s*(.*)$', lines[i])
                options[o[1]] = o[2].strip()
                i += 1
            included = self.resolve(path, target)
            if included is None:
                continue
            grammar, inner_path = included
            inner = grammar.expand(inner_path, seen + (path,))
            body = '\n'.join(inner)
            if options.get('start-after') and options['start-after'] in body:
                body = body.split(options['start-after'], 1)[1]
            if options.get('end-before') and options['end-before'] in body:
                body = body.split(options['end-before'], 1)[0]
            out += [indent + line if line.strip() else line for line in body.split('\n')]
            out.append('')
        return out

    def resolve(self, path, target):
        m = re.match(r'^en_(uhg|uag|ugg)/content/(.+)$', target)
        if m and m[1] in self.others:
            return self.others[m[1]], 'content/' + m[2]
        base = Path(path).parent
        joined = (base / target).as_posix()
        parts = []
        for p in joined.split('/'):
            if p == '..':
                parts = parts[:-1]
            elif p and p != '.':
                parts.append(p)
        joined = '/'.join(parts)
        return (self, joined) if joined in self.files else None


def read_archive(path):
    files = {}
    with zipfile.ZipFile(path) as archive:
        for name in archive.namelist():
            if name.endswith(('.rst', '.txt')):
                parts = name.split('/', 1)
                if len(parts) == 2:
                    files[parts[1]] = archive.read(name).decode('utf-8', 'replace')
    return files


def toc(index_text):
    """The table of contents (index.rst's toctree) as [(key, parent key)] in order."""
    out, stack = [], []
    in_tree = False
    for line in index_text.replace('\t', '    ').split('\n'):
        if re.match(r'^\.\.\s+toctree::', line.strip()):
            in_tree = True
            continue
        if not in_tree:
            continue
        if not line.strip() or re.match(r'^\s+:[\w-]+:', line):
            continue
        if not line.startswith(' '):
            break
        indent = len(line) - len(line.lstrip())
        entry = line.strip()
        m = re.search(r'<([^>]+)>\s*$', entry)
        key = (m[1] if m else entry).strip()
        while stack and stack[-1][0] >= indent:
            stack.pop()
        out.append((key, stack[-1][1] if stack else None))
        stack.append((indent, key))
    return out


# ---------------------------------------------------------------- reStructuredText to blocks


class Converter:
    def __init__(self, source, keys, anchors, hebrew):
        self.source = source
        self.keys = keys  # {key: title}
        self.anchors = anchors  # {anchor: key}
        self.hebrew = hebrew
        self.old_numbering = source in ('uhg', 'uag')

    # -- inline

    def reference(self, name, chapter, verse, end_chapter, end_verse):
        book = BY_USFM.get(name.upper().replace(' ', '')) or book_named(name.rstrip('.').replace(' ', ''))
        if not book:
            return None
        c1, v1 = int(chapter), int(verse)
        c2, v2 = (int(end_chapter), int(end_verse)) if end_verse else (c1, int(end_chapter)) if end_chapter else (c1, v1)
        if self.old_numbering and BOOKS.index(book) < 39:
            c1, v1 = self.hebrew.get((book, c1, v1), (book, c1, v1))[1:]
            c2, v2 = self.hebrew.get((book, c2, v2), (book, c2, v2))[1:]
        if (c2, v2) < (c1, v1):
            c2, v2 = c1, v1
        label = f'{book} {c1}:{v1}' + (f'–{v2}' if (c2, v2) != (c1, v1) and c2 == c1 else f'–{c2}:{v2}' if (c2, v2) != (c1, v1) else '')
        return {'r': label, 'b': book, 's': c1 * 1000 + v1, 'f': c2 * 1000 + v2}

    def words(self, spans, text, style=''):
        """Plain words, any Scripture references in them as links."""
        pos = 0
        for m in REFERENCE.finditer(text):
            ref = self.reference(m[1], m[2], m[3], m[4], m[5])
            if not ref:
                continue
            spans.add(text[pos:m.start()], style)
            spans.span(ref)
            pos = m.end()
        spans.add(text[pos:], style)

    def link(self, label, target):
        target = target.strip()
        if target in self.keys:
            return {'k': label or self.keys[target], 'e': target}
        if target in self.anchors:
            return {'k': label or target, 'e': self.anchors[target], 'a': target}
        return None

    def inline(self, text, spans=None):
        spans = spans or language.Spans()
        text = TRADEMARK.sub(r'\1', text)
        text = text.replace('\\ ', '').replace('\\*', '\x01').replace('\\_', '_').replace('\\`', '`').replace('\\|', '|')
        pattern = re.compile(
            r':ref:`(?P<ref>[^`]+)`'
            r'|`(?P<label>[^`<]*?)\s*<(?P<url>[^>]+)>`__?'
            r'|\*\*(?P<bold>[^*]+?)\*\*'
            r'|``(?P<lit>.+?)``'
            r'|(?<![\w*])\*(?P<it>[^*\s](?:[^*]*?[^*\s])?)\*(?![\w*])'
            r'|`(?P<plain>[^`]+)`_{0,2}')
        pos = 0
        for m in pattern.finditer(text):
            self.words(spans, text[pos:m.start()].replace('\x01', '*'))
            pos = m.end()
            if m['ref'] is not None:
                inner = m['ref']
                t = re.match(r'^(.*?)\s*<([^>]+)>\s*$', inner, re.S)
                label, target = (t[1].strip(), t[2]) if t else ('', inner)
                link = self.link(label, target)
                if link:
                    spans.span(link)
                else:
                    spans.add(label or target)
            elif m['url'] is not None:
                label = m['label'].strip() or m['url']
                site = re.match(r'https?://(uhg|uag|ugg)\.readthedocs\.io/en/latest/([\w-]+)\.html', m['url'])
                link = self.link(label, site[2]) if site and site[1] == self.source else None
                spans.span(link or {'w': label, 'u': m['url']})
            elif m['bold'] is not None:
                self.words(spans, m['bold'].replace('\x01', '*'), 'b')
            elif m['it'] is not None:
                self.words(spans, m['it'].replace('\x01', '*'), 'i')
            elif m['lit'] is not None:
                spans.add(m['lit'])
            else:
                spans.add(m['plain'])
        self.words(spans, text[pos:].replace('\x01', '*'))
        return spans.done()

    # -- blocks

    def convert(self, lines):
        """A file's lines (includes expanded) as (title, blocks, unfinished)."""
        self.blocks = []
        self.title = ''
        self.heading_chars = []
        self.pending_anchor = None
        self.unfinished = False
        self.parse(lines, 0, base_level=0)
        return self.title, tidy(self.blocks), self.unfinished

    def emit(self, block):
        if self.pending_anchor:
            block['a'] = self.pending_anchor
            self.pending_anchor = None
        self.blocks.append(block)

    def parse(self, lines, base_indent, base_level):
        i, n = 0, len(lines)
        indents = []

        def level_of(indent):
            if indent <= base_indent:
                return base_level
            if indent not in indents:
                indents.append(indent)
                indents.sort()
            return base_level + 1 + [x for x in indents if x > base_indent].index(indent)

        while i < n:
            raw = lines[i]
            line = raw.rstrip()
            if not line.strip():
                i += 1
                continue
            indent = len(line) - len(line.lstrip())
            stripped = line.strip()
            nxt = lines[i + 1].rstrip() if i + 1 < n else ''
            if stripped.startswith(':github_url:'):
                i += 1
                continue
            # A heading (underlined, or over- and underlined).
            if UNDERLINE.match(stripped) and i + 2 < n and lines[i + 1].strip() and UNDERLINE.match(lines[i + 2].strip()) \
                    and not UNDERLINE.match(lines[i + 1].strip()):
                self.heading(lines[i + 1].strip(), stripped[0] * 2)
                i += 3
                continue
            if not UNDERLINE.match(stripped) and nxt.strip() and UNDERLINE.match(nxt.strip()) and indent == 0 \
                    and len(nxt.strip()) >= 2:
                self.heading(stripped, nxt.strip()[0])
                indents = []
                i += 2
                continue
            if UNDERLINE.match(stripped):  # a transition (a rule), or a stray underline
                i += 1
                continue
            if stripped.startswith('..'):
                i = self.directive(lines, i, indent, base_level)
                continue
            m = re.match(r'^([*\-•+])\s+(.*)$', stripped) or re.match(r'^(\d+[.)]|#\.|[a-zA-Z][.)]|\(\d+\)|[ivx]+\.)\s+(.*)$', stripped)
            if m:
                marker = '•' if m[1] in '*-•+' else m[1]
                text = [m[2]]
                j = i + 1
                item_indent = indent + len(stripped) - len(m[2])
                while j < n and lines[j].strip() and (len(lines[j]) - len(lines[j].lstrip())) >= item_indent \
                        and not re.match(r'^\s*([*\-•+]\s|\d+[.)]\s|\.\.)', lines[j]):
                    text.append(lines[j].strip())
                    j += 1
                spans = self.inline(' '.join(text))
                if spans:
                    level = level_of(indent)
                    block = {'t': 'li', 'm': marker, 's': spans}
                    if level:
                        block['l'] = level
                    self.emit(block)
                i = j
                continue
            # A paragraph: lines at this indent until a blank line or a new construct.
            text = [stripped]
            j = i + 1
            while j < n and lines[j].strip() and (len(lines[j]) - len(lines[j].lstrip())) == indent \
                    and not lines[j].strip().startswith('..') \
                    and not (j + 1 < n and UNDERLINE.match(lines[j + 1].strip() or 'x') and lines[j].strip()) \
                    and not re.match(r'^([*\-•+]\s|\d+[.)]\s)', lines[j].strip()):
                text.append(lines[j].strip())
                j += 1
            joined = ' '.join(text)
            if under_construction(joined):
                self.unfinished = True
            spans = self.inline(joined)
            if spans:
                level = level_of(indent)
                block = {'t': 'p', 's': spans}
                if level:
                    block['l'] = level
                self.emit(block)
            i = j

    def heading(self, text, char):
        if char not in self.heading_chars:
            self.heading_chars.append(char)
        level = self.heading_chars.index(char)
        text = TRADEMARK.sub(r'\1', re.sub(r'\s+', ' ', text)).strip()
        if under_construction(text):
            self.unfinished = True
        if level == 0 and not self.title:
            self.title = re.sub(r'^unfoldingWord®?\s+', '', language.plain_spans(self.inline(text))).strip()
            return
        spans = self.inline(text)
        if spans:
            self.emit({'t': 'h', 'l': max(1, level), 's': spans})

    def directive(self, lines, i, indent, base_level):
        line = lines[i].strip()
        n = len(lines)
        anchor = re.match(r'^\.\.\s+_([^:]+):\s*$', line)
        if anchor:
            # The page's own anchor (before its title) marks nothing within it.
            self.pending_anchor = anchor[1].strip() if anchor[1].strip() not in self.keys else None
            return i + 1
        m = re.match(r'^\.\.\s+([\w-]+)::\s*(.*)$', line)
        # The directive's options and body: the lines after it indented further (or blank).
        j = i + 1
        body = []
        while j < n and (not lines[j].strip() or len(lines[j]) - len(lines[j].lstrip()) > indent):
            body.append(lines[j])
            j += 1
        while body and not body[-1].strip():
            body.pop()
        if not m:
            return j  # a comment
        name, args = m[1].lower(), m[2].strip()
        options, k = {}, 0
        while k < len(body) and re.match(r'^\s+:([\w-]+):\s*(.*)$', body[k]):
            o = re.match(r'^\s+:([\w-]+):\s*(.*)$', body[k])
            options[o[1]] = o[2].strip()
            k += 1
        content = body[k:]
        if name == 'csv-table':
            self.csv_table(args, options, content)
        elif name in ('note', 'warning', 'tip', 'important', 'hint', 'caution', 'attention'):
            words = ' '.join(x.strip() for x in ([args] if args else []) + content if x.strip())
            spans = self.inline(words)
            if spans:
                self.emit({'t': 'note', 'k': name.capitalize(), 's': spans})
        elif name == 'raw':
            self.raw_html('\n'.join(content))
        elif name == 'rubric':
            spans = self.inline(args)
            if spans:
                self.emit({'t': 'h', 'l': 3, 's': spans})
        elif name in ('container', 'admonition', 'topic', 'epigraph', 'highlights', 'pull-quote', 'compound'):
            dedent = min((len(x) - len(x.lstrip()) for x in content if x.strip()), default=0)
            self.parse([x[dedent:] if x.strip() else '' for x in content], 0, base_level + 1)
        # image, toctree, include (already put in), figure and the rest show nothing here.
        return j

    def csv_table(self, caption, options, content):
        dedent = min((len(x) - len(x.lstrip()) for x in content if x.strip()), default=0)
        text = '\n'.join(x[dedent:] if x.strip() else '' for x in content).strip('\n')
        delimiter = options.get('delim', ',')
        delimiter = {'tab': '\t', 'space': ' '}.get(delimiter, delimiter[:1] or ',')
        rows = [r for r in csv.reader(io.StringIO(text), delimiter=delimiter, skipinitialspace=True) if any(c.strip() for c in r)]
        # The Hebrew and Aramaic grammars' examples are lines (the original, a transliteration, a
        # word-for-word gloss, a translation) in a one-column table; a comma the source left
        # unquoted splits a line, so the cells go back together. The Greek grammar's run word by
        # word across columns and stay a table.
        example = caption.strip().lower().startswith('example') and self.source != 'ugg'
        if example:
            rows = [[', '.join(c.strip() for c in r if c.strip())] for r in rows]
        cells = [[{'s': self.inline(c.strip())} for c in r] for r in rows]
        if not cells:
            return
        block = {'t': 'tb', 'rows': cells}
        if caption:
            block['c'] = self.inline(caption)
        header = options.get('header-rows', '0')
        if header.isdigit() and int(header):
            block['h'] = int(header)
        if example:
            block['ex'] = 1
        self.emit(block)

    def raw_html(self, markup):
        root = tree(markup)

        def find(node, tag):
            for c in node.children:
                if isinstance(c, Node):
                    if c.tag == tag:
                        yield c
                    else:
                        yield from find(c, tag)

        for table in find(root, 'table'):
            rows, header = [], 0
            for section in [c for c in table.children if isinstance(c, Node)]:
                trs = [section] if section.tag == 'tr' else list(find(section, 'tr'))
                for tr in trs:
                    row = []
                    for cell in [c for c in tr.children if isinstance(c, Node) and c.tag in ('td', 'th')]:
                        words = re.sub(r'\s+', ' ', cell_text(cell)).strip()
                        span = int(cell.attrs.get('colspan') or 1) if str(cell.attrs.get('colspan') or '1').isdigit() else 1
                        entry = {'s': self.inline(words) if words else []}
                        if span > 1:
                            entry['w'] = span
                        row.append(entry)
                    if row:
                        rows.append(row)
                        if section.tag == 'thead':
                            header += 1
            if rows:
                block = {'t': 'tb', 'rows': rows}
                if header:
                    block['h'] = header
                self.emit(block)


def under_construction(text):
    """The Greek grammar's mark on an unfinished page, "[UNDER CONSTRUCTION]" or spaced out."""
    return 'underconstruction' in re.sub(r'[^a-z]', '', text.lower())


def cell_text(node):
    out = []
    for c in node.children:
        if isinstance(c, str):
            out.append(c)
        elif c.tag == 'br':
            out.append(' ')
        else:
            out.append(cell_text(c))
    return ''.join(out)


def tidy(blocks):
    """Headings with nothing under them (before the next heading at their level or above) left out."""
    out = []
    for n, b in enumerate(blocks):
        if b['t'] == 'h':
            rest = blocks[n + 1:]
            has = False
            for later in rest:
                if later['t'] == 'h' and later['l'] <= b['l']:
                    break
                if later['t'] != 'h':
                    has = True
                    break
            if not has:
                continue
        out.append(b)
    return out


def load(db, folder, log, hebrew):
    grammars = {}
    for source, (repo, commit) in GRAMMAR_COMMITS.items():
        path = folder / 'unfoldingWord' / 'grammars' / f'{repo}-{commit[:7]}.zip'
        if path.exists():
            grammars[source] = Grammar(source, read_archive(path), None)
    for g in grammars.values():
        g.others = grammars
    count = 0
    for source, grammar in grammars.items():
        files = {Path(p).stem: p for p in grammar.files if re.fullmatch(r'content/[\w-]+\.rst', p)}
        order = [(k, parent) for k, parent in toc(grammar.read('content/index.rst') or '') if k in files]
        listed = {k for k, _ in order}
        order += [(k, None) for k in sorted(files) if k not in listed and k != 'index']
        # Titles and anchors first, for the links between articles.
        keys, anchors = {}, {}
        expanded = {}
        for key, _ in order:
            lines = grammar.expand(files[key])
            expanded[key] = lines
            for line in lines:
                a = re.match(r'^\s*\.\.\s+_([^:]+):\s*$', line)
                if a:
                    anchors.setdefault(a[1].strip(), key)
            keys[key] = key.replace('_', ' ').capitalize()
        parents = dict(order)
        for key in list(parents):
            if parents[key] is None and '_' in key:
                head = key.rsplit('_', 1)[0]
                while head and head not in files and '_' in head:
                    head = head.rsplit('_', 1)[0]
                if head in files and head != key:
                    parents[key] = head
        converter = Converter(source, keys, anchors, hebrew)
        articles = unfinished = 0
        seen = set()
        for sort, (key, _) in enumerate(order):
            title, blocks, flagged = converter.convert(expanded[key])
            if not any(b['t'] != 'h' for b in blocks):
                continue  # an empty placeholder page
            words = language.plain_blocks(blocks)
            # A page copied from another: word for word, or under the other's title (the Aramaic
            # grammar's state_determined is an older copy of its State Absolute, titled so).
            slug = re.sub(r'\W+', '_', (title or '').lower()).strip('_')
            if words in seen or (slug != key and slug in files):
                continue
            seen.add(words)
            language.store(db, source, key, title or keys[key], blocks, language=NAMES[source][2], sort=sort,
                           parent=parents.get(key), unfinished=1 if flagged else 0)
            articles += 1
            unfinished += 1 if flagged else 0
        name, short, _ = NAMES[source]
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (source, 'grammar', name, short, licence(source), articles,
                                                                 list(GRAMMAR_COMMITS).index(source)))
        log(f'{name}: {articles} articles' + (f' ({unfinished} marked under construction)' if unfinished else ''))
        count += 1
    # Links to articles left out (empty) read as plain words.
    present = {(s, k) for s, k in db.execute('SELECT source,key FROM language_entries WHERE source IN (?,?,?)', language.GRAMMARS)}
    for entry, source, body in db.execute('SELECT id,source,body FROM language_entries WHERE source IN (?,?,?)',
                                          language.GRAMMARS).fetchall():
        blocks = language.decompress(body)
        changed = False

        def fix(spans):
            nonlocal changed
            for n, s in enumerate(spans or []):
                if isinstance(s, dict) and 'e' in s and (source, s['e']) not in present:
                    spans[n] = s['k']
                    changed = True

        for b in blocks:
            fix(b.get('s'))
            fix(b.get('c'))
            for row in b.get('rows') or []:
                for cell in row:
                    fix(cell.get('s'))
        if changed:
            db.execute('UPDATE language_entries SET body=? WHERE id=?', (language.compress(blocks), entry))
    return count


# server.opendata downloads these with the rest.
from server import opendata as _opendata  # noqa: E402
_opendata.FILES.update(DOWNLOADS)
