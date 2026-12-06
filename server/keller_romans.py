"""Timothy Keller's Romans 1–7 For You and Romans 8–16 For You (The Good Book Company's God's Word
For You series) as the commentary `keller-romans` in library.sqlite3, with each volume's appendices and
glossary as the articles of `keller-romans-appendices`.

The author's own copies of the e-books, as PDFs (© 2014 and © 2015 Timothy Keller, not freely licensed),
read for his own study like his MacArthur and IVP: they are under `Personal/` in the downloads
(`keller-romans-1-7.pdf`, `keller-romans-8-16.pdf`), never fetched, never in Git, tests or exports.

Each volume is twelve chapters, each opening one passage ("ROMANS CHAPTER 1 VERSES 1-17", then
"1. Introducing the Gospel") in two halves ("PART TWO", then its title), with questions for reflection
after each. A chapter is one comment on its passage; a passage running into the next chapter ("ROMANS
6 VERSE 15 TO 7 VERSE 6") is on both, as Darby's and TGC's sections are. The series preface and each
volume's introduction are Romans's introduction. The words marked for the glossary ("gospel[1]") lose
their marks; the glossary is an article.
"""
import re
import shutil
import subprocess
from pathlib import Path

SOURCE = 'keller-romans'
ARTICLES = 'keller-romans-appendices'
NAME = 'Timothy Keller: Romans For You (Romans 1–7, Romans 8–16)'
SHORT = 'Keller'
VOLUMES = ['Personal/keller-romans-1-7.pdf', 'Personal/keller-romans-8-16.pdf']
LICENCE = ('the author’s own copies of The Good Book Company’s e-books, Romans 1–7 For You (© 2014 Timothy Keller) and '
           'Romans 8–16 For You (© 2015 Timothy Keller), not freely licensed: for his own study, never shared')
PASSAGE = re.compile(r'ROMANS (?:CHAPTER )?(\d{1,2}) VERSES? (\d{1,2})(?:-| TO )(?:(\d{1,2}) VERSES? )?(\d{1,2})')
END = re.compile(r'Glossary|Appendix: .+|APPENDIX: .+|Bibliography')
CHAPTER_LAST = {1: 32, 2: 29, 3: 31, 4: 25, 5: 21, 6: 23, 7: 25, 8: 39, 9: 33, 10: 21, 11: 36, 12: 21, 13: 14, 14: 23,
                15: 33, 16: 27}  # Romans's verses in each chapter (the same in every English Bible)


def text_of(path):
    tool = shutil.which('pdftotext') or '/opt/homebrew/bin/pdftotext'
    return subprocess.run([tool, '-enc', 'UTF-8', str(path), '-'], capture_output=True, check=True, text=True).stdout


def paragraphs(lines):
    """pdftotext's lines as paragraphs: a paragraph ends at a blank line, or at a short line that
    closes a sentence; a short line that doesn't (a heading: "Separate for the Gospel", "Part Two:
    Harvest Time in Rome") stands alone; a question ("1. What is missing …") starts its own."""
    plain = [line.replace('\f', '').strip() for line in lines]
    widths = sorted(len(line) for line in plain if line)
    width = widths[int(0.9 * len(widths))] if widths else 75
    out, para = [], []

    def end():
        if para:
            joined = re.sub(r'(\w)- (\w)', r'\1-\2', ' '.join(para))
            out.append(re.sub(r'\[\d{1,3}\]', '', joined))  # a glossary word's mark
            para.clear()

    for i, line in enumerate(plain):
        if not line:
            if i + 1 < len(plain) and lines[i + 1].startswith('\f') and para and len(para[-1]) > 0.7 * width \
                    and not re.search(r'[.!?:”’")]$', para[-1]):
                continue  # a page break inside a sentence
            end()
            continue
        if line == 'PART TWO':
            end()
            para.append('Part Two:')
            continue
        if para == ['Part Two:']:
            para.append(line)
            end()
            continue
        if re.match(r'\d{1,2}\. ', line) and para and re.search(r'[.!?:”’")]$', para[-1]):
            end()
        heading = len(line) < 0.75 * width and not re.search(r'[.!?:;,”’")—]$', line) and line[:1].isupper()
        if line == 'Questions for reflection' or heading and not para and (
                i + 1 >= len(plain) or not plain[i + 1] or len(plain[i + 1]) > 0.75 * width):
            end()
            out.append(line)
            continue
        para.append(line)
        if len(line) < 0.85 * width and re.search(r'[.!?:”’")]$', line):
            end()
    end()
    return out


def volume(text):
    """(introduction's paragraphs, [(chapter, verse, chapter2, verse2, title, paragraphs)],
    [(title, paragraphs)] of the end matter) of one volume's text."""
    lines = text.split('\n')
    bare = [line.replace('\f', '').strip() for line in lines]
    start = next((i for i, b in enumerate(bare) if b == 'Series Preface'), 0)
    heads = [i for i, b in enumerate(bare) if PASSAGE.fullmatch(b)]
    ends = [i for i, b in enumerate(bare) if END.fullmatch(b) and heads and i > heads[-1]]
    stop = ends[0] if ends else len(lines)
    intro = paragraphs(lines[start:heads[0]]) if heads else []
    passages = []
    for n, at in enumerate(heads):
        m = PASSAGE.fullmatch(bare[at])
        c1, v1 = int(m[1]), int(m[2])
        c2, v2 = (int(m[3]), int(m[4])) if m[3] else (c1, int(m[4]))
        body = at + 1
        while body < stop and not bare[body]:
            body += 1
        title = bare[body]
        body += 1
        if body < stop and bare[body] and len(bare[body]) < 30 and not re.search(r'[.!?]$', bare[body]):
            title += ' ' + bare[body]  # "7. New relationships: To God and the" / "Church"
            body += 1
        finish = heads[n + 1] if n + 1 < len(heads) else stop
        passages.append((c1, v1, c2, v2, title, paragraphs(lines[body:finish])))
    matter = []
    for n, at in enumerate(ends):
        finish = ends[n + 1] if n + 1 < len(ends) else len(lines)
        title = re.sub(r'^APPENDIX:', 'Appendix:', bare[at])
        if title != 'Bibliography':
            matter.append((title, paragraphs(lines[at + 1:finish])))
    return intro, passages, matter


def commentary(folder):
    """(rows, introduction, [(key, title, text)] articles), or None when neither PDF is there."""
    folder = Path(folder)
    rows, intro, articles = [], [], []
    found = False
    for number, name in enumerate(VOLUMES, 1):
        path = folder / name
        if not path.exists():
            continue
        found = True
        preface, passages, matter = volume(text_of(path))
        if number > 1 and preface and preface[0] == 'Series Preface':  # the series preface once
            preface = preface[next((i for i, p in enumerate(preface) if p.isupper() or p.startswith('Introduction')), 0):]
        intro += preface
        for c1, v1, c2, v2, title, paras in passages:
            text = '\n\n'.join([title] + paras)
            for c in range(c1, c2 + 1):
                rows.append((SOURCE, 'Romans', c, v1 if c == c1 else 1, v2 if c == c2 else CHAPTER_LAST.get(c, 999), text))
        for title, paras in matter:
            articles.append((f'{Path(name).stem}/{title}', title + (f' (Romans {"1–7" if number == 1 else "8–16"})'
                                                                    if title == 'Glossary' else ''), '\n\n'.join(paras)))
    return (rows, '\n\n'.join(intro), articles) if found else None


def load(db, folder, log, order=212, group=('On single books', 5)):
    """The commentary and its appendices in the library (server.library.load calls it)."""
    found = commentary(folder)
    if not found or not found[0]:
        return 0
    rows, intro, articles = found
    db.executemany('INSERT INTO comments VALUES(?,?,?,?,?,?)', rows)
    if intro:
        db.execute('INSERT INTO intros VALUES(?,?,?)', (SOURCE, 'Romans', intro))
    db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (SOURCE, 'commentary', NAME, SHORT, LICENCE, len(rows), order))
    db.execute('INSERT INTO source_groups VALUES(?,?,?)', (SOURCE, *group))
    log(f'{NAME}: {len(rows):,} comments, its introduction ({len(intro.split()):,} words)')
    from server.stem import references, written
    counts, verses = written(folder)
    refs = 0
    for key, title, text in articles:
        cited = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)', (ARTICLES, key, title, text, len(cited)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in cited])
        refs += len(cited)
    if articles:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)',
                   (ARTICLES, 'dictionary', 'Timothy Keller’s Romans For You: appendices and glossary', 'Keller', LICENCE,
                    len(articles), order + 1))
        log(f'Keller’s Romans appendices: {len(articles)} articles, {refs:,} references')
    return 1 + bool(articles)
