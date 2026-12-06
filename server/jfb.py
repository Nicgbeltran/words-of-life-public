"""Jamieson, Fausset & Brown on the Song of Solomon, from CCEL's edition.

The library's JFB comes from the Free Use Bible API (bible.helloao.org), whose Song of Songs has
the book's introduction but eight empty chapters (checked 2026-10-07; its Keil & Delitzsch and
Clarke lack the book likewise). CCEL's ThML edition of the same work, A Commentary, Critical and
Explanatory, on the Old and New Testaments (1871), has it: this fills only that gap, under the
same source (`jamieson-fausset-brown`). Downloaded by `server.opendata` into `CCEL/jfb.xml.gz`.

CCEL's ThML marks each comment with the verse it starts at (`<scripCom ... parsed="|Song|1|2|0|0"/>`),
followed by its paragraphs; a comment runs to the next.
"""
import gzip
import re
from pathlib import Path

PATH = 'CCEL/jfb.xml.gz'
DOWNLOADS = {PATH: 'https://ccel.org/ccel/jamieson/jfb.xml'}
SOURCE = 'jamieson-fausset-brown'
LICENCE_NOTE = 'Song of Solomon from CCEL’s edition (ccel.org)'
# The books this fills, as CCEL's ThML names them in `parsed`, when the main source has none.
GAPS = {'Song': 'Song of Solomon'}


def paragraphs(markup):
    """A stretch of ThML as plain paragraphs (the verse number CCEL bolds at a comment's start,
    "<b>2. vanity</b>", dropped as the main source drops it)."""
    from server import sword
    out = []
    for p in re.findall(r'<p\b[^>]*>(.*?)</p>', markup, re.S):
        text = ' '.join(sword.plain(p).split())
        if text:
            out.append(text)
    if out:
        out[0] = re.sub(r'^\d+\.\s*', '', out[0])
    return [p for p in out if p]


def read(folder, wanted):
    """{book: [(chapter, verse, last, text)]} for the books in `wanted` (CCEL's names) from CCEL's
    ThML: each comment from its `<scripCom>` marker to the next, on the verse the marker names."""
    path = Path(folder) / PATH
    if not path.exists():
        return {}
    text = gzip.decompress(path.read_bytes()).decode('utf-8')
    out = {}
    marks = list(re.finditer(r'<scripCom\b[^>]*\bparsed="\|(\w+)\|(\d+)\|(\d+)\|[^"]*"[^>]*/>', text))
    for i, m in enumerate(marks):
        if m[1] not in wanted:
            continue
        chapter, verse = int(m[2]), int(m[3])
        if not chapter or not verse:
            continue  # a chapter's heading ("CHAPTER 1")
        end = marks[i + 1].start() if i + 1 < len(marks) else len(text)
        # A book ends at its division's close; the next book's title page isn't this comment's.
        chunk = re.split(r'</div2>', text[m.end():end], maxsplit=1)[0]
        body = '\n\n'.join(paragraphs(chunk))
        if body:
            out.setdefault(wanted[m[1]], []).append((chapter, verse, verse, body))
    return out


def fill(rows, folder):
    """The library's JFB rows with the books it lacks added from CCEL's edition; and the books
    added."""
    have = {r[1] for r in rows}
    missing = {name: book for name, book in GAPS.items() if book not in have}
    added = read(folder, missing) if missing else {}
    extra = [(SOURCE, book, c, v, last, text) for book, items in added.items() for c, v, last, text in items]
    return rows + extra, sorted(added)
