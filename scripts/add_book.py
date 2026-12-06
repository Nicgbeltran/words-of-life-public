#!/usr/bin/env python3
"""Add a book to the Words of Life library in one command (the author, 2026-11-21: "make it 100x faster to
upload new books and any new content into the library (especially from pdf form)").

    python3 scripts/add_book.py ~/Downloads/some-book.pdf             # check, read, preview, add, place
    python3 scripts/add_book.py some-book.pdf --dry-run               # only show how it would read
    python3 scripts/add_book.py some-book.pdf --title "…" --author "…" --year 2015 --group Theology

What it does, in about a minute and with no code change or landing:
1. Reads the PDF's title, author and copyright line, and finds how it reads (server/localbooks.detect):
   where the text starts past the contents, its chapters, headings and endnotes. Every PDF he asks for
   comes in (the author, 2026-11-27: "it should 100% accept all content I ask you to put in").
2. Shows the sections it found; with --dry-run it stops there.
3. Copies the file into the downloads' Personal/ folder (never in Git) and lists it in local-books.json.
4. Adds just this book to books.sqlite3 (server.books.add_one: seconds, not the full build's minutes),
   then places it among the subjects (server.subjects; skip with --no-subjects).
5. Takes its cover image (server.cover_images, lane library-covers; skip with --no-cover): the PDF's own first
   page when that is a cover picture, else online, by the ISBNs on its copyright page and then its title and
   author, and rebuilds coverimages.sqlite3. A book with none found keeps its drawn label and is listed.
The Mac app reads the new files when it next opens them and sends them to the iPad and iPhone.
A book that reads poorly this way (a printer's PDF with running heads and footnotes) is reported with
its score; the add-library-content skill says how to profile it by its fonts instead.
"""
import argparse
import datetime
import importlib
import json
import os
import shutil
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))

from server import localbooks  # noqa: E402

GOOD = 0.75


def main(argv=None):
    parser = argparse.ArgumentParser(description='Add a PDF to the library in one command.')
    parser.add_argument('file', type=Path)
    parser.add_argument('--title')
    parser.add_argument('--author')
    parser.add_argument('--year')
    parser.add_argument('--id', help='the book id (default: author-title)')
    parser.add_argument('--group', choices=localbooks.GROUPS, default='The Christian life')
    parser.add_argument('--licence', help='the licence line (default: his own copy, for his own study, never shared)')
    parser.add_argument('--dry-run', action='store_true', help='show how it reads and stop')
    parser.add_argument('--force', action='store_true', help='add it even when it reads poorly')
    parser.add_argument('--no-subjects', action='store_true', help="don't place it among the subjects now")
    parser.add_argument('--no-cover', action='store_true', help="don't fetch its cover image now")
    parser.add_argument('--data-home', type=Path)
    parser.add_argument('--no-build', action='store_true', help='only list it; the next build of the books adds it '
                                                                '(for several books at once, then one build)')
    parser.add_argument('--spec', help='a layout written by hand, as JSON or a file of it, used instead of finding one: '
                                       'e.g. {"sized": true, "start": "INTRODUCTION", "title": 37, …} for an e-book calibre '
                                       'printed in one face (server/sized_pdf.py), or {"scanned": true, "contents": […], …} for a '
                                       'printed book scanned and read by OCR (server/scanned_pdf.py)')
    args = parser.parse_args(argv)

    path = args.file.expanduser()
    if not path.is_file():
        print(f'No such file: {path}')
        return 2
    if path.suffix.lower() != '.pdf':
        print('Only PDFs are read by this command so far; for an EPUB see the add-library-content skill.')
        return 2

    text = localbooks.pdf_text(path)
    info = localbooks.pdf_info(path)
    facts = localbooks.facts(text, info)
    title = args.title or facts['title'] or path.stem
    author = args.author or facts['author'] or 'Unknown'
    year = args.year or facts['year'] or ''
    bid = args.id or localbooks.slug(author, title)

    from server import books
    if any(b[0] == bid for b in books.BOOKS):
        print(f'Already in the library as {bid}. Use --id to add it under another id, or remove its local-books.json entry first.')
        return 4
    same = [b for b in books.BOOKS if b[2].lower().split(':')[0].strip() == title.lower().split(':')[0].strip()]
    if same:
        print(f'A book with this title is already in the library: {same[0][0]} ({same[0][3]}). Use --id to add it anyway.')
        return 4

    print(f'Reading {path.name}: {title} ({author}, {year or "year unknown"})')
    if args.spec:
        raw = Path(args.spec).read_text(encoding='utf-8') if Path(args.spec).is_file() else args.spec
        spec = json.loads(raw)
        nodes = localbooks.read_with(path, spec)
        words = sum(localbooks.plain_words(m) for _, _, m in nodes)
        notes = sum(m.count('<note>') for _, _, m in nodes)
        report = {'sections': len(nodes), 'words': words, 'total': words, 'kept': 1, 'notes': notes, 'notes_expected': notes,
                  'score': 1.0}
    else:
        spec, nodes, report = localbooks.detect(path, log=print)
    if not nodes:
        print('It could not be read as a book. See the add-library-content skill for a printer\'s PDF.')
        return 5
    for depth, name, markup in nodes:
        words = localbooks.plain_words(markup)
        notes = markup.count('<note>')
        print(f'  {"  " * depth}{name[:70]:<70} {words:>7,} words' + (f', {notes} notes' if notes else ''))
    print(f'{report["sections"]} sections, {report["words"]:,} of about {report["total"]:,} words kept '
          f'({report["kept"]:.0%}), {report["notes"]} of {report["notes_expected"]} notes placed; score {report["score"]}')
    if report['score'] < GOOD and not args.force:
        print(f'It reads poorly this way (score under {GOOD}). Not added: profile it by its fonts as the '
              'add-library-content skill says, or add it anyway with --force.')
        return 6
    if args.dry_run:
        print('Dry run: nothing added.')
        return 0

    folder = localbooks.FOLDER
    home = args.data_home or Path(os.environ.get('WORDS_OF_LIFE_HOME', Path.home() / 'Library' / 'Application Support' / 'Words of Life'))
    was_current = not books.stale(home, folder)
    target = folder / 'Personal' / f'{bid}.pdf'
    target.parent.mkdir(parents=True, exist_ok=True)
    if not target.exists():
        shutil.copy2(path, target)
    licence = args.licence or (f'the author’s own copy ({facts["rights"] or ("© " + year + " " + author).strip()}, not freely '
                               'licensed): for his own study, never shared')
    entries = [b for b in localbooks.load(folder) if b.get('id') != bid]
    entries.append({'id': bid, 'file': target.name, 'title': title, 'author': author, 'written': year, 'group': args.group,
                    'licence': licence, 'spec': spec, 'source': path.name, 'added': datetime.date.today().isoformat()})
    localbooks.save(entries, folder)
    print(f'Listed in {localbooks.manifest(folder)}')

    if args.no_build:
        cover(args, home, bid, title, author, text, target)
        print('Listed only (--no-build): the next build of the books adds it, e.g. python3 -m server.library "<downloads>".')
        return 0
    books = importlib.reload(books)
    if was_current:
        added = books.add_one(home, folder, bid)
    else:
        print('The books file was not up to date: building all of it (a few minutes).')
        books.build(home, folder)
        added = None
    if added:
        print(f'Added to {books.database(home)}: {added["sections"]} sections, {added["words"]:,} words, {added["refs"]:,} verse references.')
    if not args.no_subjects:
        from server import subjects
        subjects.refresh(home, log=print)
    cover(args, home, bid, title, author, text, target)
    print('Done. The Mac app reads it when it next opens the library, and sends it to the iPad and iPhone.')
    return 0


def cover(args, home, bid, title, author, text, pdf):
    """The routine cover step (the author, 2026-11-27: "make this a routine part of adding books"): the PDF's own
    cover page, else online by its ISBNs, title and author; a miss keeps the label and says how to add a hint."""
    if args.no_cover:
        return False
    from server import cover_images
    try:
        return cover_images.cover_for_book(home, 'book:' + bid, title, author, pdf=pdf,
                                           isbn_list=cover_images.isbns(text[:40000]))
    except Exception as e:  # a cover never stops a book going in
        print(f'Cover: not taken ({e}); run python3 -m server.cover_images fetch --only book:{bid}')
        return False


if __name__ == '__main__':
    sys.exit(main())
