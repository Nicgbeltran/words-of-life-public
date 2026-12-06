"""unfoldingWord's translationWords, translationQuestions and translationAcademy (CC BY-SA 4.0),
beside the Translation Notes the library already has, each pinned to the commit of its v92
release (2026-11-18) on Door43, where unfoldingWord publishes them.

- translationWords (`translation-words`, a dictionary): an article for each term ("Grace",
  "Abraham", "Ephod"), with its definition, translation suggestions and the verses it is used in
  (its "Bible References"), keyed by its Door43 id (`kt/grace`).
- translationQuestions (`translation-questions`, a commentary among the study notes): questions
  on each passage with their answers, by verse; each question and its answer kept apart
  ("Q: …" then "A: …").
- translationAcademy (`translation-academy`, a dictionary): its articles on translating and
  interpreting (figures of speech, metaphor, hyperbole…), keyed by their id (`translate/figs-metaphor`).

Internal links (`rc://*/tw/dict/bible/kt/grace`, `[[rc://*/ta/man/translate/figs-metaphor]]`,
`../kt/grace.md`) become plain cross-references: the linked article's title ("see: Grace"), never a
dead link. The texts are adapted (markup and links changed), so, as the licence asks of a changed
copy, the sources are named without unfoldingWord's trademarks and say they are adapted.
"""
import io
import re
import zipfile
from pathlib import Path

HOST = 'https://' + 'git.door43.org/unfoldingWord/'
COMMITS = {'en_tw': '974d9efb41658da7682ca8590cba86f7567c771f',  # v92
           'en_tq': 'ee5d1b99ac4959416d42dd99484f000122f7c22c',  # v92
           'en_ta': 'f6f5c655b09a496b420eadea05bcfa10f5944c18'}  # v92
DOWNLOADS = {f'unfoldingWord/{repo}-{commit[:12]}.zip': f'{HOST}{repo}/archive/{commit}.zip' for repo, commit in COMMITS.items()}
ADAPTED = 'adapted (markup removed, internal links written as the titles they point to)'
TW_LICENCE = (f'CC BY-SA 4.0. Translation Words, {ADAPTED}, from the original work by unfoldingWord, available from '
              'unfoldingword.org/utw')
TQ_LICENCE = (f'CC BY-SA 4.0. Translation Questions, {ADAPTED}, from the original work by unfoldingWord, available from '
              'unfoldingword.org/utq')
TA_LICENCE = (f'CC BY-SA 4.0. Translation Academy (its Translation Manual), {ADAPTED}, from the original work by '
              'unfoldingWord, available from unfoldingword.org/uta')
# translationAcademy's manuals: only the Translation Manual (figures of speech, grammar, how to
# understand and render a passage) is read; its manuals on checking and on running a translation
# project are about the work of a translation team.
TA_MANUALS = ['translate']
# A translationWords article's sections left out: examples from unfoldingWord's Open Bible Stories,
# a separate resource the app doesn't have (their "4:6" are story frames, not verses).
TW_LEFT_OUT = re.compile(r'^Examples from the Bible stories', re.I)
USFM = ('GEN EXO LEV NUM DEU JOS JDG RUT 1SA 2SA 1KI 2KI 1CH 2CH EZR NEH EST JOB PSA PRO ECC SNG ISA JER LAM '
        'EZK DAN HOS JOL AMO OBA JON MIC NAM HAB ZEP HAG ZEC MAL MAT MRK LUK JHN ACT ROM 1CO 2CO GAL EPH PHP '
        'COL 1TH 2TH 1TI 2TI TIT PHM HEB JAS 1PE 2PE 1JN 2JN 3JN JUD REV').split()


def archive(folder, repo):
    """The pinned archive of one repository, or None when it isn't downloaded."""
    path = Path(folder) / f'unfoldingWord/{repo}-{COMMITS[repo][:12]}.zip'
    return zipfile.ZipFile(path) if path.exists() else None


def titles(folder):
    """{('ta', 'translate/figs-metaphor'): 'Metaphor', ('tw', 'kt/grace'): 'Grace, gracious'}: the
    articles internal links point to, by resource and path."""
    out = {}
    ta = archive(folder, 'en_ta')
    if ta:
        for name in ta.namelist():
            m = re.match(r'^en_ta/([^/]+/[^/]+)/title\.md$', name)
            if m:
                out[('ta', m[1])] = ta.read(name).decode('utf-8').strip()
    tw = archive(folder, 'en_tw')
    if tw:
        for name in tw.namelist():
            m = re.match(r'^en_tw/bible/([^/]+/[^/]+)\.md$', name)
            if m:
                head = re.search(r'^#\s+(.+)$', tw.read(name).decode('utf-8'), re.M)
                if head:
                    out[('tw', m[1])] = capitalized(head[1].strip())
    return out


def capitalized(title):
    return title[:1].upper() + title[1:]


def link_title(target, titles):
    """The title a link points to: `rc://*/ta/man/translate/figs-metaphor`, `../figs-simile/01.md`,
    `../../translate/figs-explicit/01.md`, `rc://en/tw/dict/bible/kt/grace`, `../kt/grace.md`; '' for
    one that isn't an article."""
    m = re.search(r'/ta/man/([^/\]\s]+/[^/\]\s]+)', target)
    if m:
        return titles.get(('ta', m[1]), m[1].split('/')[-1])
    m = re.search(r'/tw/dict/bible/([^/\]\s]+/[^/\]\s]+)', target)
    if m:
        return titles.get(('tw', m[1]), m[1].split('/')[-1])
    return ''


def plain(markdown, titles, here=('', '')):
    """Door43 markdown as text to read: headings as lines, bold and italic marks gone, links as
    their words, and a bare internal link (`[[rc://*/ta/man/translate/figs-metaphor]]`) as the title
    of the article it points to ("Metaphor"). `here` is (resource, manual) for relative links."""
    def bare(m):
        return link_title(m[1], titles) or m[1]

    def relative(m):
        words, target = m[1], m[2]
        if target.startswith('rc://') or target.startswith('http'):
            return words
        resource, manual = here
        parts = [p for p in target.split('/') if p not in ('.', '')]
        if resource == 'ta' and parts and parts[-1].endswith('.md'):
            path = [manual]
            for p in parts[:-1]:
                path = path[:-1] if p == '..' else path + [p]
            # `../figs-simile/01.md` from translate/figs-metaphor: translate/figs-simile
            key = '/'.join(path[-2:]) if len(path) >= 2 else '/'.join(path)
            return words or titles.get(('ta', key), key)
        return words
    text = markdown.replace('\r\n', '\n')
    text = re.sub(r'\[\[([^\]]+)\]\]', bare, text)
    text = re.sub(r'\[([^\]]*)\]\(([^)]*)\)', relative, text)
    text = re.sub(r'^#+\s*', '', text, flags=re.M)
    text = re.sub(r'(\*\*|__)(.+?)\1', r'\2', text)
    text = re.sub(r'(?<![\w*])\*(?!\s)(.+?)(?<!\s)\*(?![\w*])', r'\1', text)
    text = re.sub(r'^\s*[*-]\s+', '• ', text, flags=re.M)
    text = re.sub(r'<br\s*/?>', '\n', text)
    text = re.sub(r'<[^>]+>', '', text)
    text = re.sub(r'[ \t]+\n', '\n', text)
    return re.sub(r'\n{3,}', '\n\n', text).strip()


def strong_number(code):
    """translationWords' Strong's numbers as the app's: `H0087` stays, `G21430` (unfoldingWord's
    extended Greek numbers, a digit added) is G2143."""
    m = re.match(r'^([GH])(\d+)', code.strip())
    if not m:
        return None
    digits = m[2][:-1] if m[1] == 'G' and len(m[2]) == 5 else m[2]
    return f'{m[1]}{int(digits):04d}' if digits else None


def reference(display, link, books):
    """(book, start, finish) for a Bible reference link: its words ("Genesis 43:28-29"), or failing
    them its target (`rc://en/tn/help/gen/43/28`)."""
    from server.library import position
    from server.references import parse_reference
    parsed = parse_reference(display, books)
    if parsed and 'ref' in parsed and 'verse' in parsed['ref']:
        r = parsed['ref']
        start = position(r['chapter'], r['verse'])
        last_chapter = r.get('endChapter', r['chapter'])
        return r['book'], start, max(start, position(last_chapter, r.get('endVerse', r['verse'])))
    m = re.search(r'/tn/help/([1-3]?[a-z]{2,3})/(\d+)/(\d+)', link)
    if m and m[1].upper() in USFM:
        from server.wordstudy import BOOKS
        start = position(int(m[2]), int(m[3]))
        return BOOKS[USFM.index(m[1].upper())], start, start
    return None


def words_articles(folder, books, titles):
    """(key, title, text, refs, strongs) for each translationWords article."""
    tw = archive(folder, 'en_tw')
    if not tw:
        return
    for name in sorted(tw.namelist()):
        m = re.match(r'^en_tw/bible/((kt|names|other)/[^/]+)\.md$', name)
        if not m:
            continue
        markdown = tw.read(name).decode('utf-8')
        head = re.search(r'^#\s+(.+)$', markdown, re.M)
        if not head:
            continue
        refs, strongs, kept = [], [], []
        for section in re.split(r'(?m)^(?=##\s)', markdown[head.end():]):
            heading = re.match(r'##\s+(.*?):?\s*$', section.split('\n', 1)[0])
            name_ = heading[1] if heading else ''
            if TW_LEFT_OUT.match(name_):
                continue
            if name_.lower().startswith('bible references'):
                for display, link in re.findall(r'\[([^\]]*)\]\((rc://[^)]*)\)', section):
                    found = reference(display, link, books)
                    if found:
                        refs.append(found)
            if name_.lower().startswith('word data'):
                for code in re.findall(r'[GH]\d+', section):
                    number = strong_number(code)
                    if number:
                        strongs.append(number)
            kept.append(section)
        text = plain(''.join(kept), titles, ('tw', ''))
        yield m[1], capitalized(head[1].strip()), text, list(dict.fromkeys(refs)), list(dict.fromkeys(strongs))


def academy_articles(folder, titles):
    """(key, title, text) for each article of translationAcademy's Translation Manual, in its
    contents' order: the question it answers, then its text."""
    ta = archive(folder, 'en_ta')
    if not ta:
        return
    names = set(ta.namelist())
    for manual in TA_MANUALS:
        toc = ta.read(f'en_ta/{manual}/toc.yaml').decode('utf-8') if f'en_ta/{manual}/toc.yaml' in names else ''
        order = list(dict.fromkeys(re.findall(r'link:\s*([\w-]+)', toc)))
        folders = sorted({n.split('/')[2] for n in names if n.startswith(f'en_ta/{manual}/') and n.count('/') >= 3})
        for slug in order + [f for f in folders if f not in order]:
            body = f'en_ta/{manual}/{slug}/01.md'
            if body not in names:
                continue
            title = ta.read(f'en_ta/{manual}/{slug}/title.md').decode('utf-8').strip() if f'en_ta/{manual}/{slug}/title.md' in names else slug
            question = ta.read(f'en_ta/{manual}/{slug}/sub-title.md').decode('utf-8').strip() if f'en_ta/{manual}/{slug}/sub-title.md' in names else ''
            text = plain(ta.read(body).decode('utf-8'), titles, ('ta', manual))
            if text:
                yield f'{manual}/{slug}', title, '\n\n'.join(([question] if question else []) + [text])


def questions(folder, books):
    """Comment rows (source, book, chapter, verse, last, text) of translationQuestions: the
    questions on each passage, each followed by its answer ("Q. …" over "A. …"). A question on
    verses running into the next chapter is kept on both."""
    tq = archive(folder, 'en_tq')
    if not tq:
        return []
    from server.wordstudy import BOOKS
    rows = []
    for code, book in zip(USFM, BOOKS):
        name = f'en_tq/tq_{code}.tsv'
        if name not in tq.namelist():
            continue
        found = {}
        for line in tq.read(name).decode('utf-8').splitlines()[1:]:
            cells = line.split('\t')
            if len(cells) < 7 or not cells[5].strip():
                continue
            ref, question, answer = cells[0].strip(), cells[5].strip(), cells[6].strip()
            m = re.fullmatch(r'(\d+):(\d+)(?:[-–](?:(\d+):)?(\d+))?(?:,.*)?', ref)
            if not m:
                continue
            c1, v1 = int(m[1]), int(m[2])
            c2 = int(m[3]) if m[3] else c1
            v2 = int(m[4]) if m[4] else v1
            if ',' in ref:  # "3:7,8-9": the verses after the comma, to their end
                tail = re.findall(r'\d+', ref.split(',', 1)[1])
                v2 = max(v2, int(tail[-1])) if tail else v2
            text = f'Q. {question}\nA. {answer}' if answer else f'Q. {question}'
            for c in range(c1, c2 + 1):
                key = (c, v1 if c == c1 else 1, v2 if c == c2 else 999)
                found.setdefault(key, []).append(text)
        rows += [('translation-questions', book, c, v, last, '\n\n'.join(texts)) for (c, v, last), texts in sorted(found.items())]
    return rows


def load(db, folder, log, books, order=30):
    """translationWords and translationAcademy as dictionaries. (translationQuestions is a
    commentary, loaded with the others by server.library.)"""
    folder = Path(folder)
    known = titles(folder)
    count = 0
    articles = refs = links = 0
    for key, title, text, found, strongs in words_articles(folder, books, known):
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                         ('translation-words', key, title, text, len(found)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in found])
        db.executemany('INSERT INTO article_strongs VALUES(?,?)', [(cur.lastrowid, s) for s in strongs])
        articles += 1
        refs += len(found)
        links += len(strongs)
    if articles:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('translation-words', 'dictionary', 'Translation Words: key terms of the Bible',
                                                                 'Translation Words', TW_LICENCE, articles, order))
        log(f'Translation Words: {articles:,} articles, {refs:,} references, {links:,} Strong’s numbers')
        count += 1
    from server.stem import references, written
    counts, verses = written(folder)
    articles = refs = 0
    for key, title, text in academy_articles(folder, known):
        found = references(text, counts, verses)
        cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                         ('translation-academy', key, title, text, len(found)))
        db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)', [(cur.lastrowid, *r) for r in found])
        articles += 1
        refs += len(found)
    if articles:
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', ('translation-academy', 'dictionary',
                                                                 'Translation Academy: understanding and translating a passage',
                                                                 'Translation Academy', TA_LICENCE, articles, order + 1))
        log(f'Translation Academy: {articles:,} articles, {refs:,} references')
        count += 1
    return count
