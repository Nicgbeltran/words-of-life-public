"""A reader for CrossWire SWORD modules (the free Bible-software library's format), enough to
load public-domain commentaries and dictionaries once into Words of Life's own database. Nothing
reads SWORD at reading time.

Formats read (as SWORD writes them; all integers little-endian):

- Commentaries, `zCom` and `zCom4`: per testament, `ot.bzs` (or `.czs`) lists compressed blocks
  (offset, size, uncompressed size: 3 × 4 bytes); `ot.bzv` has one entry per verse position
  (block, offset, size: 4 + 4 + 2 bytes, or 4 + 4 + 4 for zCom4); `ot.bzz` holds the zlib blocks.
  Verse positions follow the KJV versification with headings: 0 the module, 1 the testament, then
  for each book a heading, and for each chapter a heading followed by its verses.
- Dictionaries, `RawLD`/`RawLD4`: `x.idx` gives (offset, size) into `x.dat`, where each entry is
  its key, a newline, then its text. `zLD`: `x.idx` points into `x.dat` at a key, a newline and
  (block, entry); `x.zdx` locates zlib blocks in `x.zdt`; a block begins with its entry count and
  each entry's (offset, size).
"""
import codecs
import html
import re
import struct
import zlib
from pathlib import Path


def _latin1_byte(error):
    """A byte cp1252 has no character for, read as Latin-1 (one character for one byte)."""
    return ''.join(chr(b) for b in error.object[error.start:error.end]), error.end


def _cp1252_byte(error):
    """An invalid UTF-8 byte read as cp1252, one character for one byte."""
    return error.object[error.start:error.end].decode('cp1252', errors='wol-latin1-byte'), error.end


codecs.register_error('wol-latin1-byte', _latin1_byte)
codecs.register_error('wol-cp1252-byte', _cp1252_byte)

# How a module's bytes become text. "utf-8" is every module's but a few: an invalid byte becomes
# U+FFFD, as it always was. "cp1252" is a module whose .conf has no Encoding= and whose data is
# Latin (SWORD's own default then): checked module by module, since some with no Encoding= line are
# UTF-8 all the same (Wesley's, McCheyne's). "utf-8+cp1252" is a module declared UTF-8 that holds
# stray cp1252 bytes (Barnes's): each invalid byte is read as cp1252. server/library.py names them.


def decode(data, encoding='utf-8'):
    if encoding == 'cp1252':
        return data.decode('cp1252', errors='wol-latin1-byte')
    if encoding == 'utf-8+cp1252':
        return data.decode('utf-8', errors='wol-cp1252-byte')
    return data.decode('utf-8', errors='replace')


def verse_layout(chapters):
    """[(book, chapter, verse)] by index for one testament: `chapters` is [(book, [verses per chapter])].
    Headings take index positions as (book, 0, 0) and (book, chapter, 0)."""
    layout = [None, None]  # module heading, testament heading
    for book, counts in chapters:
        layout.append((book, 0, 0))
        for c, n in enumerate(counts, 1):
            layout.append((book, c, 0))
            layout.extend((book, c, v) for v in range(1, n + 1))
    return layout


def read_commentary(folder, testament, layout, wide=False, encoding='utf-8'):
    """(book, chapter, verse, last_verse, text) for each entry of one testament ('ot' or 'nt').
    A run of verses pointing at the same text (a comment on a range) comes back once, as a range.
    A book's introduction comes back as chapter 0, verse 0; a chapter's as verse 0."""
    folder = Path(folder)
    if (folder / f'{testament}.vss').exists():
        return read_rawcom(folder, testament, layout, encoding)
    for letter in 'bc':
        index = folder / f'{testament}.{letter}zv'
        if index.exists() and index.stat().st_size:
            break
    else:
        return []
    blocks_raw = (folder / f'{testament}.{letter}zs').read_bytes()
    data = (folder / f'{testament}.{letter}zz').read_bytes()
    raw = index.read_bytes()
    size = 12 if wide else 10
    if len(raw) % size or len(raw) // size != len(layout):
        raise ValueError(f'{index.name} has {len(raw) // size} positions, the KJV layout {len(layout)}')
    blocks = [struct.unpack_from('<III', blocks_raw, i) for i in range(0, len(blocks_raw), 12)]
    cache, out, previous = {}, [], None
    for i in range(len(layout)):
        block, offset, length = struct.unpack_from('<III' if wide else '<IIH', raw, i * size)
        where = layout[i]
        if not length or where is None:
            previous = None
            continue
        key = (block, offset, length)
        if key == previous and where[2] and out and out[-1][0] == where[0] and out[-1][1] == where[1]:
            out[-1][3] = where[2]  # the same comment continues over this verse
            continue
        previous = key
        if block not in cache:
            start, stored, _ = blocks[block]
            cache = {block: zlib.decompress(data[start:start + stored])}
        text = decode(cache[block][offset:offset + length], encoding)
        out.append([where[0], where[1], where[2], where[2], text])
    return [tuple(x) for x in out]


def read_bible(folder, testament, layout, wide=False):
    """{(book, chapter, verse): markup} for one testament of a `zText` (or `zText4`, wide) Bible
    module: the same files as a zCom commentary, one entry per verse position of its
    versification (`layout`, from `verse_layout`). Headings' positions (a book's or chapter's
    introduction, verse 0) are kept when they hold words. A verse sharing its text with the one
    before (SWORD's linked verses) comes back once, at the first."""
    folder = Path(folder)
    for letter in 'bc':
        index = folder / f'{testament}.{letter}zv'
        if index.exists() and index.stat().st_size:
            break
    else:
        return {}
    blocks_raw = (folder / f'{testament}.{letter}zs').read_bytes()
    data = (folder / f'{testament}.{letter}zz').read_bytes()
    raw = index.read_bytes()
    size = 12 if wide else 10
    if len(raw) % size or len(raw) // size != len(layout):
        raise ValueError(f'{index.name} has {len(raw) // size} positions, its versification {len(layout)}')
    blocks = [struct.unpack_from('<III', blocks_raw, i) for i in range(0, len(blocks_raw), 12)]
    cache, out, previous = {}, {}, None
    for i, where in enumerate(layout):
        block, offset, length = struct.unpack_from('<III' if wide else '<IIH', raw, i * size)
        if not length or where is None:
            continue
        if (block, offset, length) == previous and where[2]:
            continue
        previous = (block, offset, length)
        if block not in cache:
            start, stored, _ = blocks[block]
            cache = {block: zlib.decompress(data[start:start + stored])}
        out[where] = cache[block][offset:offset + length].decode('utf-8', errors='replace')
    return out


def canon(header):
    """A versification from SWORD's own C header for it (canon_vulg.h): ([(osis book, [verses per
    chapter])] for the Old Testament, the same for the New), read from its `otbooks_…`,
    `ntbooks_…` and `vm_…` arrays. SWORD's versification files are part of its source, downloaded
    with the data, not kept here."""
    text = re.sub(r'//[^\n]*', '', header)

    def books(name):
        m = re.search(r'struct\s+sbook\s+' + name + r'\w*\[\]\s*=\s*\{(.*?)\n\};', text, re.S)
        if not m:
            raise ValueError(f'No {name} in that versification header')
        found = re.findall(r'\{\s*"([^"]*)",\s*"([^"]*)",\s*"([^"]*)",\s*(\d+)\s*\}', m[1])
        return [(osis, int(chapters)) for _, osis, _, chapters in found if osis]

    ot, nt = books('otbooks'), books('ntbooks')
    m = re.search(r'int\s+vm\w*\[\]\s*=\s*\{(.*?)\};', text, re.S)
    if not m:
        raise ValueError('No verse counts in that versification header')
    counts = [int(n) for n in re.findall(r'\d+', m[1])]
    if len(counts) < sum(c for _, c in ot + nt):
        raise ValueError('Too few verse counts for its books')
    out, i = [], 0
    for osis, chapters in ot + nt:
        out.append((osis, counts[i:i + chapters]))
        i += chapters
    return out[:len(ot)], out[len(ot):]


VERSE_TITLE = re.compile(r'<title\b[^>]*?type="(?:psalm|x-psalm|main)"[^>]*>(.*?)</title>', re.S | re.I)
VERSE_NOTE = re.compile(r'<note\b[^>]*>(.*?)</note>', re.S | re.I)


def bible_verse(markup):
    """A Bible module's verse (OSIS) as (text, heading, notes): a psalm's title and any section
    heading go to the heading, its notes to the notes, every other tag reduced to its words."""
    markup = markup or ''
    headings = [plain(t) for t in VERSE_TITLE.findall(markup)]
    markup = VERSE_TITLE.sub(' ', markup)
    headings += [plain(t) for t in re.findall(r'<title\b[^>]*>(.*?)</title>', markup, re.S | re.I)]
    markup = re.sub(r'<title\b[^>]*>.*?</title>', ' ', markup, flags=re.S | re.I)
    notes = [' '.join(plain(n).split()) for n in VERSE_NOTE.findall(markup)]
    markup = VERSE_NOTE.sub('', markup)
    # Block tags part words; inline ones (<hi>, <w>, <divineName>, <transChange>) sit inside them.
    text = re.sub(r'</?(?:div|p|l|lg|lb|br|chapter|milestone|list|item|q)\b[^>]*>', ' ', markup, flags=re.I)
    text = re.sub(r'<[^>]+>', '', text)
    text = html.unescape(text)
    return ' '.join(text.split()), '\n'.join(h for h in headings if h), [n for n in notes if n]


def read_rawcom(folder, testament, layout, encoding='utf-8'):
    """As read_commentary, for an uncompressed `RawCom` (or `RawCom4`) module: `ot.vss` has one
    (offset, size) entry per verse position, 4 + 2 bytes (4 + 4 for RawCom4), into the text file `ot`."""
    folder = Path(folder)
    raw = (folder / f'{testament}.vss').read_bytes()
    data = (folder / testament).read_bytes() if (folder / testament).exists() else b''
    size = len(raw) // len(layout) if layout else 0
    if layout and len(raw) % 6 == 0 and 0 < len(layout) - len(raw) // 6 <= 2:
        # An older module (Doré's, 2007) ends its index an entry or two short: Malachi's last verses.
        size, raw = 6, raw + bytes(6 * (len(layout) - len(raw) // 6))
    if size not in (6, 8) or len(raw) != size * len(layout):
        raise ValueError(f'{testament}.vss has {len(raw)} bytes, not 6 or 8 for each of {len(layout)} KJV positions')
    out, previous = [], None
    for i, where in enumerate(layout):
        offset, length = struct.unpack_from('<IH' if size == 6 else '<II', raw, i * size)
        if not length or where is None:
            previous = None
            continue
        if (offset, length) == previous and where[2] and out and out[-1][0] == where[0] and out[-1][1] == where[1]:
            out[-1][3] = where[2]
            continue
        previous = (offset, length)
        out.append([where[0], where[1], where[2], where[2], decode(data[offset:offset + length], encoding)])
    return [tuple(x) for x in out]


def read_genbook(path):
    """A `RawGenBook` (a book in sections) as [(depth, title, text)] in reading order; `path`
    without extension. `x.idx` holds each node's offset in `x.dat`; a node there is its parent,
    next sibling and first child (each a position in `x.idx`, -1 for none), its name ending in a
    zero byte, then the size and bytes of its data: for a book, its text's (offset, size) in `x.bdt`."""
    path = Path(path)
    index = path.with_suffix('.idx').read_bytes()
    tree = path.with_suffix('.dat').read_bytes()
    data = path.with_suffix('.bdt').read_bytes()

    def node(position):
        offset = struct.unpack_from('<I', index, position)[0]
        _, following, child = struct.unpack_from('<iii', tree, offset)
        end = tree.index(b'\0', offset + 12)
        name = tree[offset + 12:end].decode('utf-8', errors='replace')
        size = struct.unpack_from('<H', tree, end + 1)[0]
        text = ''
        if size >= 8:
            start, length = struct.unpack_from('<II', tree, end + 3)
            text = data[start:start + length].decode('utf-8', errors='replace')
        return following, child, name, text

    out, seen = [], set()
    stack = [(0, -1)]  # (position, depth); the root's own depth is -1 and it isn't listed
    while stack:
        position, depth = stack.pop()
        if position in seen or position < 0 or position + 4 > len(index):
            continue
        seen.add(position)
        following, child, name, text = node(position)
        if depth >= 0:
            out.append((depth, name, text))
        # A sibling comes after this node's children, so push it first.
        if following >= 0:
            stack.append((following, depth))
        if child >= 0:
            stack.append((child, depth + 1))
    return out


def read_rawld(path, wide=False, encoding='utf-8'):
    """{key: text} from a RawLD (or RawLD4) dictionary; `path` without extension."""
    path = Path(path)
    index = path.with_suffix('.idx').read_bytes()
    data = path.with_suffix('.dat').read_bytes()
    size = 8 if wide else 6
    entries = {}
    for i in range(0, len(index) - size + 1, size):
        start, length = struct.unpack_from('<II' if wide else '<IH', index, i)
        chunk = decode(data[start:start + length], encoding)
        key, _, text = chunk.partition('\n')
        entries[key.strip()] = text
    return resolve_links(entries)


def read_zld(path, encoding='utf-8'):
    """{key: text} from a zLD dictionary; `path` without extension."""
    path = Path(path)
    index = path.with_suffix('.idx').read_bytes()
    keys = path.with_suffix('.dat').read_bytes()
    blocks_index = path.with_suffix('.zdx').read_bytes()
    data = path.with_suffix('.zdt').read_bytes()
    blocks = [struct.unpack_from('<II', blocks_index, i) for i in range(0, len(blocks_index), 8)]
    cache, entries = {}, {}
    for i in range(0, len(index) - 7, 8):
        start, length = struct.unpack_from('<II', index, i)
        chunk = keys[start:start + length]
        cut = chunk.find(b'\n')
        if cut < 0 or len(chunk) < cut + 9:
            continue
        key = decode(chunk[:cut], encoding).strip()
        block, entry = struct.unpack_from('<II', chunk, cut + 1)
        if block not in cache:
            offset, stored = blocks[block]
            cache = {block: zlib.decompress(data[offset:offset + stored])}
        raw = cache[block]
        count = struct.unpack_from('<I', raw, 0)[0]
        if entry >= count:
            continue
        offset, size = struct.unpack_from('<II', raw, 4 + entry * 8)
        entries[key] = decode(raw[offset:offset + size], encoding).rstrip('\x00')
    return resolve_links(entries)


def resolve_links(entries):
    """SWORD marks an entry that only points at another as `@LINK key`."""
    out = {}
    for key, text in entries.items():
        seen = 0
        while text.startswith('@LINK') and seen < 5:
            text = entries.get(text[5:].strip(), '')
            seen += 1
        out[key] = text
    return out


BREAKS = re.compile(r'<(?:lb|br)\b[^>]*/?>|</?(?:p|div|l|lg|item|list|title|head|h\d)\b[^>]*>', re.I)


def plain(markup):
    """OSIS, ThML, TEI or GBF markup as plain paragraphs."""
    # GBF (the Fourfold Gospel): <CM> ends a paragraph, <RF>…<Rf> is a footnote, left out like OSIS notes.
    text = re.sub(r'<RF>.*?<Rf>', '', markup or '', flags=re.S)
    text = text.replace('<CM>', '\n\n')
    text = BREAKS.sub('\n', text)
    text = re.sub(r'<note\b[^>]*>.*?</note>', '', text, flags=re.S | re.I)
    text = re.sub(r'<[^>]+>', '', text)
    text = html.unescape(text)
    # Some modules escape twice (Matthew Henry's "&amp;#226;"): unescape what is still an entity.
    text = re.sub(r'&(?:#\d+|#x[0-9a-fA-F]+|[a-zA-Z]+);', lambda m: html.unescape(m[0]), text)
    lines = [' '.join(line.split()) for line in text.split('\n')]
    paragraphs, current = [], []
    for line in lines:
        if line:
            current.append(line)
        elif current:
            paragraphs.append(' '.join(current))
            current = []
    if current:
        paragraphs.append(' '.join(current))
    return '\n\n'.join(paragraphs)


def references(markup):
    """OSIS references in the markup: osisRef="Ps.23.1" (OSIS, TEI) and passage/osisRef in ThML."""
    return re.findall(r'osisRef="(?:Bible:)?([^"]+)"', markup or '')
