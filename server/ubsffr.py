"""The United Bible Societies' Flora, Fauna and Realia handbooks (CC BY-SA 4.0), as dictionaries:
the animals (Edward R. Hope's Animals in the Bible), the plants and the things of daily life in
the Bible (weights and measures, clothes, buildings, tools, customs…), an article for each entry of
their thematic lexicons.

Each file (`UBS/FAUNA_1.1_en.xml`, `FLORA_…`, `REALIA_…`, downloaded by `server.opendata`) is a list
of `ThemLex_Entry` elements: a title, sections ("Reference:", "Discussion:", "Description:",
"Special significance or symbolism:", "Translation:"), each with its Hebrew, Aramaic, Greek or Latin
words (`LanguageSet`: lemma, transliteration and the verses they're in) and paragraphs. An article
keeps it all, in order: the words with their verses, then the paragraphs, so an uncertain
identification and its alternatives ("the choice seems to be between the addax and the kobus
antelope") stay as the handbook gives them. A category with no text of its own (Realia's
"Commerce") lists its entries.

Verses are UBS codes (book, chapter, verse, word: `00501400500018` is Deuteronomy 14:5); Realia's
carry a letter for the text they're in (H Hebrew, A Aramaic, G Greek New Testament, L Septuagint,
V Vulgate). The handbooks number the Old Testament as the Hebrew does (Malachi 3:19, Joel 4), so
those are renumbered to NASB95's (STEPBible's table, as for the UBS dictionaries). Verses in the
books outside the 66 (Sirach, the Maccabees…; Paratext's book numbers 67–86 and 112) are written
out by name in the text and not linked. The pictures the handbooks refer to (`<Image>`) aren't part
of these files and are left out; a link to another entry ("see also 2.7 Bubal hartebeest") is kept
as its words.

Hebrew and Greek words are linked to Strong's numbers (`article_strongs`) where the handbook's
lemma is one of the UBS Hebrew or Greek dictionary's own (the same publisher's lemmas), so the word
study shows the article.
"""
import html
import json
import re
import unicodedata

FILES = [('ubs-fauna', 'FAUNA_1.1_en.xml', 'UBS Fauna of the Bible (Animals in the Bible)', 'UBS Fauna'),
         ('ubs-flora', 'FLORA_1.1_en.xml', 'UBS Flora of the Bible (Plants of the Bible)', 'UBS Flora'),
         ('ubs-realia', 'REALIA_1.1_en.xml', 'UBS Realia: Everyday Things in the Bible', 'UBS Realia')]
LICENCE = ('© United Bible Societies, CC BY-SA 4.0 (github.com/ubsicap/ubs-open-license); adapted: markup and pictures '
           'left out, verse codes written as references, Old Testament verses numbered as in English Bibles')
ORDER = 20
# Paratext's numbers for the books outside the 66.
OTHER_BOOKS = {67: 'Tobit', 68: 'Judith', 69: 'Esther (Greek)', 70: 'Wisdom of Solomon', 71: 'Sirach', 72: 'Baruch',
               73: 'Letter of Jeremiah', 74: 'Song of the Three Young Men', 75: 'Susanna', 76: 'Bel and the Dragon',
               77: '1 Maccabees', 78: '2 Maccabees', 79: '3 Maccabees', 80: '4 Maccabees', 81: '1 Esdras', 82: '2 Esdras',
               83: 'Prayer of Manasseh', 84: 'Psalm 151', 85: 'Odes', 86: 'Psalms of Solomon', 112: 'Daniel (Greek)'}
# Realia writes a link's target after its words, escaped: "Sickle<REALIA:1.1.6>".
TARGET = re.compile(r'<(?:FAUNA|FLORA|REALIA):[^<>]*>')
CODE = re.compile(r'^[A-Z]?(\d{3})(\d{3})(\d{3})\d*$')


def entries(text):
    """(key, title, body) for each entry of a thematic lexicon."""
    for m in re.finditer(r'<ThemLex_Entry\b[^>]*\bKey="([^"]*)"[^>]*>(.*?)</ThemLex_Entry>', text, re.S):
        title = re.search(r'<Title>(.*?)</Title>', m[2], re.S)
        yield m[1], words(title[1]) if title else '', m[2]


def words(markup):
    text = TARGET.sub('', html.unescape(re.sub(r'<[^>]+>', '', markup or '')))
    return ' '.join(text.split())


def reference(code, hebrew):
    """A UBS verse code as (book, chapter, verse) in the 66 books, the Old Testament renumbered as in
    English; or ('Sirach', 21, 25) for a book outside them (marked by its name not being one of the
    66); None when it can't be read."""
    from server.library import ubs_reference
    m = CODE.match(code.strip())
    if not m:
        return None
    number = int(m[1])
    if number in OTHER_BOOKS:
        return OTHER_BOOKS[number], int(m[2]), int(m[3])
    return ubs_reference(f'{m[1]}{m[2]}{m[3]}', 'H', hebrew or {})


def cite(codes, hebrew, refs=None):
    """Verse codes (spaces between them, a hyphen for a range) as references to read: 'Genesis 7:2,
    8; Leviticus 11:2', 'Sirach 21:25'. Each in the 66 books is added to `refs` as (book, start,
    finish)."""
    from server.library import BOOKS, position
    groups = []  # [book and chapter, [verses]]
    for token in codes.split():
        ends = token.split('-')
        a = reference(ends[0], hebrew)
        b = reference(ends[-1], hebrew) if len(ends) > 1 else a
        if not a:
            continue
        if not b or b[0] != a[0]:
            b = a
        if refs is not None and a[0] in BOOKS:
            start = position(a[1], a[2] or 1)
            refs.append((a[0], start, max(start, position(b[1], b[2] or 999))))
        name = f'{a[0]} {a[1]}'
        if b[1] != a[1]:
            groups.append(['', [f'{name}:{a[2]}–{b[1]}:{b[2]}' if a[2] and b[2] else f'{name}–{b[1]}']])
            continue
        verses = str(a[2]) if a[2] else ''
        if b[2] > a[2] > 0:
            verses += f'–{b[2]}'
        if groups and groups[-1][0] == name:
            if verses and verses not in groups[-1][1]:
                groups[-1][1].append(verses)
        else:
            groups.append([name, [verses] if verses else []])
    return '; '.join(v[0] if not c else c + ':' + ', '.join(v) if v else c for c, v in groups)


def inline(markup, hebrew=None, refs=None):
    """A paragraph's markup as words: verse codes (`<s>`) as references, links and abbreviations
    as their words, pictures left out."""
    markup = re.sub(r'<Image\b[^>]*/>', '', markup or '')
    markup = re.sub(r'<s>([^<]*)</s>', lambda m: cite(m[1], hebrew, refs), markup)
    markup = re.sub(r'<br\s*/?>', '\n', markup)
    text = html.unescape(re.sub(r'<[^>]+>', '', markup))
    text = TARGET.sub('', text)
    text = re.sub(r'[ \t]+', ' ', text)
    return re.sub(r' ?\n ?', '\n', text).strip()


def lemma_strongs(folder):
    """{lemma: [Strong's numbers]} from the UBS Hebrew and Greek dictionaries (their lemmas as
    written there), for linking the handbooks' words to word studies."""
    out = {}
    for name in ['UBSHebrewDic-v0.9.4-en.JSON', 'UBSGreekNTDic-v1.1-en.JSON']:
        path = folder / 'UBS' / name
        if not path.exists():
            continue
        for entry in json.loads(path.read_text(encoding='utf-8-sig')):
            lemma = unicodedata.normalize('NFC', (entry.get('Lemma') or '').strip())
            for strong in entry.get('StrongCodes') or []:
                m = re.match(r'^([GH])(\d{1,4})$', strong)
                if lemma and m:
                    out.setdefault(lemma, []).append(f'{m[1]}{int(m[2]):04d}')
    return out


def article(body, hebrew, lemmas):
    """(text, refs, strongs) for one entry's body."""
    parts, refs, strongs = [], [], []
    intro = re.search(r'<Intro>(.*?)</Intro>', body, re.S)
    if intro and inline(intro[1]):
        parts.append(inline(intro[1], hebrew, refs))
    for section in re.findall(r'<Section\b[^>]*>(.*?)</Section>', body, re.S):
        block = []
        heading = re.search(r'<Heading>(.*?)</Heading>', section, re.S)
        title = words(heading[1]).strip(' :"') if heading else ''
        sub = re.search(r'<SubHeading>(.*?)</SubHeading>', section, re.S)
        if sub and words(sub[1]):
            title = f'{title}: {words(sub[1])}' if title else words(sub[1])
        for language, entry in re.findall(r'<LanguageSet\b[^>]*Language="([^"]*)"[^>]*>(.*?)</LanguageSet>', section, re.S):
            lemma = words((re.search(r'<Lemma>(.*?)</Lemma>', entry, re.S) or [None, ''])[1])
            translit = words((re.search(r'<Transliteration>(.*?)</Transliteration>', entry, re.S) or [None, ''])[1])
            cited = cite(' '.join(re.findall(r'<Reference>([^<]*)</Reference>', entry)), hebrew, refs)
            line = ' '.join(x for x in [f'{language}:', lemma, f'({translit})' if translit and translit != lemma else ''] if x)
            block.append(line + (f' — {cited}' if cited else ''))
            if language in ('Hebrew', 'Aramaic', 'Greek'):
                for name in re.split(r'\s*[,;/]\s*', lemma):
                    strongs += lemmas.get(unicodedata.normalize('NFC', name.strip()), [])
        paragraphs = [inline(p, hebrew, refs) for p in re.findall(r'<Paragraph>(.*?)</Paragraph>', section, re.S)]
        # A paragraph of rules ("———") only closes a section in the printed handbook.
        block += [p for p in paragraphs if p and not re.fullmatch(r'[—–\-\s.]*', p)]
        if block:
            label = [] if title.lower() in ('', 'reference', 'references') else [title]
            parts.append('\n\n'.join(label + block))
    if not parts:
        index = []
        for attrs, inner in re.findall(r'<IndexItem\b([^>]*?)(?:/>|>(.*?)</IndexItem>)', body, re.S):
            number = re.search(r'Number="([^"]*)"', attrs)
            description = re.search(r'Description="([^"]*)"', attrs)
            if number and description:
                index.append(f'{html.unescape(number[1])} {html.unescape(description[1])}')
            elif words(inner):
                index.append(words(inner))
        if index:
            parts.append('\n'.join(index))
    return '\n\n'.join(parts), list(dict.fromkeys(refs)), list(dict.fromkeys(strongs))


def load(db, folder, log, hebrew):
    count = 0
    lemmas = None
    for order, (sid, name, label, short) in enumerate(FILES):
        path = folder / 'UBS' / name
        if not path.exists():
            continue
        if lemmas is None:
            lemmas = lemma_strongs(folder)
        text = path.read_text(encoding='utf-8-sig')
        articles = refs = links = 0
        prefix = name.split('_')[0]
        for key, title, body in entries(text):
            if not title or key == '0':  # the handbook's own contents page
                continue
            content, found, strongs = article(body, hebrew, lemmas)
            if not content:
                continue
            cur = db.execute('INSERT INTO articles(source,key,title,text,refs) VALUES(?,?,?,?,?)',
                             (sid, f'{prefix}:{key}', title, content, len(found)))
            db.executemany('INSERT INTO article_refs(article,book,start,finish) VALUES(?,?,?,?)',
                           [(cur.lastrowid, *r) for r in found])
            db.executemany('INSERT INTO article_strongs VALUES(?,?)', [(cur.lastrowid, s) for s in strongs])
            articles += 1
            refs += len(found)
            links += len(strongs)
        db.execute('INSERT INTO sources VALUES(?,?,?,?,?,?,?)', (sid, 'dictionary', label, short, LICENCE, articles, ORDER + order))
        log(f'{label}: {articles:,} articles, {refs:,} references, {links:,} Hebrew and Greek words linked')
        count += 1
    return count
