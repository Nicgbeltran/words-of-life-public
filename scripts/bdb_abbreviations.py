#!/usr/bin/env python3
"""Reads the Brown–Driver–Briggs list of abbreviations (its 1906 front matter, public domain) out of
the Enhanced BDB PDF in the author's Downloads, so the app can say who "Che", "We" and "Nö" are, and what
"ZMG" or "cstr." mean, under each BDB entry and when one is tapped (server/lexicons.py loads it).

    # needs PyMuPDF; any Python that has it, e.g. a project venv:
    python scripts/bdb_abbreviations.py extract ~/Downloads/"Enhanced BDB.pdf"
    python3 -m server.library "$HOME/Downloads/Words of Life data"

It writes `BDB/abbreviations.json` in the downloads folder: [{"a": "Che", "m": "T. K. Cheyne."}, …],
in the book's order. The list sets each as "Che      =      T. K. Cheyne." (a wide space either side
of the equals sign; the pages' own footnotes use a narrow one and are left out), a work of a scholar
named above as "Id., Founders of Old Testament Criticism" (read as his name and the work), and a
long meaning on as many lines as it takes.
"""
import argparse
import json
import re
import sys
from pathlib import Path

OUT = Path.home() / 'Downloads/Words of Life data/BDB'
PAGES = (10, 50)  # the list, 1-based PDF pages
ENTRY = re.compile(r'^(\S.*?)\s{3,}=\s{3,}(.*)$')


def lines(page):
    """A page's lines in reading order, each its spans joined (a key's small second half included)."""
    rows = {}
    for b in page.get_text('dict')['blocks']:
        for l in b.get('lines', []):
            for s in l['spans']:
                if s['text']:
                    rows.setdefault(round(l['bbox'][1]), []).append((s['bbox'][0], s['text'], l['bbox'][0]))
    out = []
    for y in sorted(rows):
        spans = sorted(rows[y])
        out.append((spans[0][2], ''.join(t for _, t, _ in spans)))
    return out


def tidy(text):
    text = re.sub(r'\s+', ' ', text).strip()
    return re.sub(r'\s+([,.;:)])', r'\1', text).replace('( ', '(')


def entries(pdf):
    import fitz
    doc = fitz.open(pdf)
    found, last = [], None
    for pno in range(PAGES[0] - 1, PAGES[1]):
        footnotes = False
        for x, text in lines(doc[pno]):
            if not text.strip():
                footnotes = True  # the rule's blank line: the page's footnotes follow
                continue
            if footnotes:
                continue
            m = ENTRY.match(text.strip())
            if m:
                last = {'a': tidy(m[1]), 'm': tidy(m[2])}
                found.append(last)
            elif last is not None and x > 100 and not text.strip().startswith(('*', '+')):
                last['m'] = tidy(last['m'] + ' ' + text)  # a meaning running on
    return [e for e in found if e['a'] and e['m'] and e['a'] != 'ABBREVIATIONS']


# The PDF's glyphs for a raised e (vocal shewa) and a stray accent, as the 1906 print has them.
FIXES = {'Kƒthibh.': 'Kᵉthîbh.', 'Q rê.': 'Qᵉrê.'}


def resolve(found):
    """"Id." as the scholar the key names: "We Comp." -> "J. Wellhausen, Composition des Hexateuchs"."""
    for e in found:
        e['m'] = FIXES.get(e['m'], e['m']).replace('\u0313', '').strip()
    plain = {}
    for e in found:
        if not e['m'].startswith('Id.'):
            plain.setdefault(e['a'], e['m'])
    for e in found:
        if e['m'].startswith('Id.'):
            words = e['a'].split()
            base = next((plain[' '.join(words[:n])] for n in range(len(words) - 1, 0, -1) if ' '.join(words[:n]) in plain), None)
            if base:
                e['m'] = base.rstrip('.') + e['m'][3:]
    return found


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split('\n\n')[0])
    sub = parser.add_subparsers(dest='command', required=True)
    x = sub.add_parser('extract')
    x.add_argument('pdf', type=Path)
    x.add_argument('--out', type=Path, default=OUT)
    args = parser.parse_args(argv)
    found = resolve(entries(args.pdf))
    args.out.mkdir(parents=True, exist_ok=True)
    (args.out / 'abbreviations.json').write_text(json.dumps(found, ensure_ascii=False, indent=0), encoding='utf-8')
    print(f'Wrote {args.out / "abbreviations.json"}: {len(found)} abbreviations')
    return 0


if __name__ == '__main__':
    sys.exit(main())
