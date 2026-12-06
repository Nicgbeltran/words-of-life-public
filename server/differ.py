"""Where the commentators differ on a verse (docs/native-plan.md decision 90).

Reference data, not study content: two to four real questions the commentaries on some verses
answer differently, each answer with the works that give it and, for each work, a short quote
that is in that work's own words there. They are prepared ahead (by Claude through `wol differ
--add`, or a model chosen later), never written by the app, and kept in `differ.sqlite3` beside
library.sqlite3, which ReferenceSync takes to the iPad and iPhone. Every quote is checked here
against the library before it is kept, and the app checks again as it shows them (Swift's
Differences), so a wrong attribution is refused rather than shown.

The questions, as JSON:
    [{"question": "What does “all things” take in?",
      "answers": [{"answer": "The troubles in view here, not our sins",
                   "works": [{"source": "john-calvin", "quote": "Paul speaks here only of adversities"}]},
                  ...]},
     ...]
"""
import datetime
import json
import sqlite3
import unicodedata
from pathlib import Path

FILE = 'differ.sqlite3'
SCHEMA = """CREATE TABLE IF NOT EXISTS differences(book TEXT NOT NULL, chapter INTEGER NOT NULL, start INTEGER NOT NULL,
  end INTEGER NOT NULL, questions TEXT NOT NULL, made_by TEXT NOT NULL, made_on TEXT NOT NULL,
  PRIMARY KEY(book, chapter, start, end))"""
QUOTES = {'“': '"', '”': '"', '„': '"', '«': '"', '»': '"', '‘': "'", '’': "'", '‚': "'", '`': "'",
          '—': '-', '–': '-', '‑': '-'}


def normalized(text):
    """As Swift's Differences.normalized: lower case, one kind of quotation mark and dash, single spaces.
    Accents in one Unicode form (NFC): the library keeps some Greek decomposed, and Swift's string
    search already treats the two forms as equal, so a true quote of Vincent's πάντα wasn't refused
    there but was here (Romans 8 pilot, 2026-10-15)."""
    out, space = [], False
    for c in unicodedata.normalize('NFC', text).lower():
        if c.isspace():
            space = True
            continue
        if space and out:
            out.append(' ')
        space = False
        out.append(QUOTES.get(c, c))
    return ''.join(out)


def path(home):
    """differ.sqlite3 beside the library (the reference folder, also when `home` links to it)."""
    library = Path(home) / 'library.sqlite3'
    return (library.resolve().parent if library.exists() else Path(home)) / FILE


def tier(entry, start, end):
    """How closely a note keeps to the verses, as Swift's EveryWork.tier: 0 on them alone, 1 a
    passage taking them in, 2 the chapter or a section to its end, 3 the nearest earlier note."""
    if entry.get('earlier'):
        return 3
    if entry['last'] >= 999:
        return 2
    if entry['verse'] >= start and max(entry['verse'], entry['last']) <= end:
        return 0
    return 1


def texts(home, book, chapter, start, end):
    """Each work's notes on the verses as its card in the app shows them, by its id (the library's,
    and Spurgeon's expositions): only its closest notes (a passage's note is left out when the work
    has one on the verse alone), never the nearest earlier note, the chapter's overview only for a
    work with no notes. A quote must be inside one of these, so what passes here shows there."""
    from server import library, sermons
    q = dict(book=book, chapter=chapter, start=start, end=end, source='')
    found = sermons.add_to_commentary(library.commentary(home, q), home, q)
    out = {}
    for c in found['commentaries']:
        entries = c['entries']
        if entries:
            best = min(tier(e, start, end) for e in entries)
            if best == 3:
                continue
            out[c['id']] = [e['text'] for e in entries if tier(e, start, end) == best]
        elif c.get('overview'):
            out[c['id']] = [c['overview']]
    return out


def check(questions, works):
    """The questions as they may be kept, and what was wrong: every quote must be at least 8
    characters and inside one of that work's notes here (never across two run together); an
    answer needs a work, a question two answers."""
    if not isinstance(questions, list) or not questions:
        raise ValueError('The questions are a list of {"question", "answers": [{"answer", "works": [{"source", "quote"}]}]}')
    haystacks = {k: [normalized(n) for n in (v if isinstance(v, list) else [v])] for k, v in works.items()}
    kept, problems = [], []
    for q in questions:
        if not isinstance(q, dict) or not str(q.get('question', '')).strip() or not isinstance(q.get('answers'), list):
            raise ValueError('Each question needs "question" and a list of "answers"')
        answers = []
        for a in q['answers']:
            if not isinstance(a, dict) or not str(a.get('answer', '')).strip() or not isinstance(a.get('works'), list):
                raise ValueError(f'Each answer to “{q["question"]}” needs "answer" and a list of "works"')
            good = []
            for w in a['works']:
                source, quote = str(w.get('source', '')), str(w.get('quote', ''))
                if source not in haystacks:
                    problems.append(f'{source or "(no source)"} has nothing on these verses')
                elif len(normalized(quote)) < 8:
                    problems.append(f'{source}: quote too short to check')
                elif not any(normalized(quote) in note for note in haystacks[source]):
                    problems.append(f'{source}: “{quote}” isn\'t in its words here')
                else:
                    good.append(dict(source=source, quote=quote.strip()))
            if good:
                answers.append(dict(answer=a['answer'].strip(), works=good))
            else:
                problems.append(f'“{a["answer"]}” has no work left')
        if len(answers) >= 2:
            kept.append(dict(question=q['question'].strip(), answers=answers))
        else:
            problems.append(f'“{q["question"]}” has fewer than two answers left')
    return kept, problems


def add(home, book, chapter, start, end, questions, made_by, strict=True, today=None):
    """Keeps the questions on the verses (replacing any there), after checking every quote;
    with `strict`, any problem refuses the lot."""
    kept, problems = check(questions, texts(home, book, chapter, start, end))
    if problems and strict:
        raise ValueError('Not kept: ' + '; '.join(problems))
    if not kept:
        raise ValueError('Nothing left to keep: ' + '; '.join(problems))
    made_on = today or datetime.date.today().isoformat()
    from server.ref_lock import reference_db_lock
    with reference_db_lock(path(home)):
        db = sqlite3.connect(path(home))
        try:
            db.execute(SCHEMA)
            db.execute('INSERT OR REPLACE INTO differences VALUES(?,?,?,?,?,?,?)',
                       (book, chapter, start, end, json.dumps(kept, ensure_ascii=False), made_by, made_on))
            db.commit()
        finally:
            db.close()
    return dict(kept=kept, problems=problems, made_by=made_by, made_on=made_on)


def read(home, book, chapter, start, end, checked=True):
    """The questions kept on exactly these verses (checked again against the library), or None."""
    file = path(home)
    if not file.exists():
        return None
    db = sqlite3.connect(f'file:{file}?mode=ro', uri=True)
    try:
        row = db.execute('SELECT questions, made_by, made_on FROM differences WHERE book=? AND chapter=? AND start=? AND end=?',
                         (book, chapter, start, end)).fetchone()
    finally:
        db.close()
    if not row:
        return None
    questions = json.loads(row[0])
    problems = []
    if checked:
        questions, problems = check(questions, texts(home, book, chapter, start, end))
    return dict(questions=questions, made_by=row[1], made_on=row[2], problems=problems)


def prepared(home):
    """Every place with questions kept: [(book, chapter, start, end, made_by, made_on)]."""
    file = path(home)
    if not file.exists():
        return []
    db = sqlite3.connect(f'file:{file}?mode=ro', uri=True)
    try:
        return db.execute('SELECT book, chapter, start, end, made_by, made_on FROM differences ORDER BY book, chapter, start').fetchall()
    finally:
        db.close()
