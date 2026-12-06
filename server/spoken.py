"""Scripture spoken in a sermon transcript: "Luke chapter nine, verses thirty-seven to fifty", "Romans 8, 28",
"First Peter one twenty-two", "chapter 18 of Ezekiel verse 30", "verse 17 of Hebrews 13", and a bare "verse 23"
after a named chapter, each checked against NASB95's verse counts.

scripts/chapel_transcribe.py lists what it finds in each Example Chapel note it writes (whisper's words, with the passage
the church lists for the message). server/vault.py adds what it finds in the YouTube transcripts' captions to
the references their ingest listed; those sermons seldom name the passage they preach, so there a bare verse
number counts only where the verse is read around it (quoted).
"""
import functools
import os
import re
import sqlite3
from pathlib import Path

from server.library import BOOKS


def alternation(words):
    """A pattern matching any of the words (lower case), as a tree of their shared beginnings: it matches what
    `a|b|…` longest first would, without trying every word at every position."""
    tree = {}
    for word in words:
        node = tree
        for ch in word:
            node = node.setdefault(ch, {})
        node[''] = {}

    def pattern(node):
        branches = [re.escape(ch) + pattern(child) for ch, child in sorted(node.items()) if ch]
        if not branches:
            return ''
        body = branches[0] if len(branches) == 1 else '(?:' + '|'.join(branches) + ')'
        return f'(?:{body})?' if '' in node else body
    return pattern(tree)


ORDINALS = {'first': '1', '1st': '1', 'second': '2', '2nd': '2', 'third': '3', '3rd': '3', 'one': '1', 'two': '2', 'three': '3'}
NAMES = sorted({b for b in BOOKS} | {'Psalm', 'Song of Songs'}, key=len, reverse=True)
BOOK_WORDS = alternation({re.sub(r'^[123] ', '', n).lower() for n in NAMES})
# Spoken references as captions write them (numbers already turned into digits): "Romans 8:28",
# "Romans 8, 28", "Romans 8.28", "Romans 8 28", "Romans 8, verse 28", "Luke, chapter 9, verses 37 to 50", "First Corinthians 13
# verse 4"; a chapter alone only with the word "chapter".
SPOKEN = re.compile(r'\b(?:(first|second|third|1st|2nd|3rd|[123])\s+)?(' + BOOK_WORDS + r'),?\s+'
                    r'(?:(chapter)\s+(\d{1,3})(?:[,.]?\s*(?:and\s+)?(?:verses?|v\.)\s*(\d{1,3}))?|(\d{1,3})(?:\s*:\s*|,\s*|\.(?=\d)|[,.]?\s*(?:verses?)\s+|\s+)(\d{1,3})(?!\d))'
                    r'(?:\s*(?:to|through|-|–)\s*(\d{1,3})\b(?!\s*:))?', re.I)  # not "2:1 to 3:11"'s 3
UNITS = {w: i for i, w in enumerate('zero one two three four five six seven eight nine ten eleven twelve thirteen fourteen fifteen '
                                    'sixteen seventeen eighteen nineteen'.split())}
TENS = {w: 10 * i for i, w in enumerate('_ _ twenty thirty forty fifty sixty seventy eighty ninety'.split()) if i >= 2}
NUMBER_WORDS = re.compile(r'\b(?:(?:a|one)\s+hundred(?:\s+and)?\s*)?(?:' + alternation(TENS) + r'(?:[\s-]' + alternation(
    w for w in UNITS if UNITS[w] < 10 and w != 'zero') + r')?|' + alternation(UNITS) + r')\b|\b(?:a|one)\s+hundred\b', re.I)
LIST = re.compile(r'\s*,?\s*(?:and\s+)?(\d{1,3})\b')  # the next number in a list ("Genesis 1, 2, and 3")
# A number straight after "Book N N" in captions ("James 1 15 4 15"), but not "one who…" turned into a digit.
RUN_ON = re.compile(r'\s*[,:]?\s*(?!1\s+[a-z])\d')
BARE = re.compile(r'\bverses?\s+(\d{1,3})(?:\s*(?:to|through|-|–)\s*(\d{1,3})\b)?', re.I)
# "We're going to be in Luke five": a book and a number with no verse names the chapter being preached,
# for the bare verse numbers after it, but isn't a reference itself (it could be "John 3 times").
NAMED = re.compile(r'\b(?:(first|second|third|1st|2nd|3rd|[123])\s+)?(' + BOOK_WORDS + r'),?\s+(\d{1,3})\b(?!\s*:)', re.I)
# "We're going to be in chapter 4" (or "chapter 61 verse 2"): the listed passage's book when the chapter
# is in it, else the book just named, else the series' ("The Gospel of Luke").
CHAPTER = re.compile(r'\bchapter\s+(\d{1,3})(?:[,.]?\s*(?:and\s+)?(?:verses?|v\.)\s*(\d{1,3})(?:\s*(?:to|through|-|–)\s*(\d{1,3})\b)?)?', re.I)
# "Chapter 18 of Ezekiel, verse 30", "chapter 3 of the book of Malachi".
OF_BOOK = re.compile(r'\bchapter\s+(\d{1,3})\s+of\s+(?:the\s+book\s+of\s+)?(?:(first|second|third|1st|2nd|3rd|[123])\s+)?(' + BOOK_WORDS
                     + r')\b(?:[,.]?\s*(?:and\s+)?(?:verses?|v\.)\s*(\d{1,3})(?:\s*(?:to|through|-|–)\s*(\d{1,3})\b)?)?', re.I)
# The verse first: "verse 17 of Hebrews 13", "verses 4 to 6 of Philippians chapter 3", "verse 6 of chapter 4 of
# 2nd Corinthians"; and without a book, "verse 13 of chapter 8" (taken as "chapter 8 verse 13").
VERSE_OF = re.compile(r'\bverses?\s+(\d{1,3})(?:\s*(?:to|through|-|–)\s*(\d{1,3}))?\s+of\s+(?:chapter\s+(\d{1,3})\s+of\s+)?(?:the\s+book\s+of\s+)?'
                      r'(?:(first|second|third|1st|2nd|3rd|[123])\s+)?(' + BOOK_WORDS + r')\b(?:,?\s+(?:chapter\s+)?(\d{1,3})\b(?!\s*:))?', re.I)
VERSE_OF_CHAPTER = re.compile(r'\bverses?\s+(\d{1,3})(?:\s*(?:to|through|-|–)\s*(\d{1,3}))?\s+of\s+chapter\s+(\d{1,3})\b', re.I)
# The first word of every book's name, lower case ("song" for the Song of Solomon), and the other words a
# reference can start with.
FIRST_WORDS = frozenset(re.sub(r'^[123] ', '', n).split()[0].lower() for n in NAMES)
MARKERS = frozenset({'chapter', 'verse', 'verses'})
BOOK_NAMED = re.compile(r'\b(?:(first|second|third|1st|2nd|3rd|[123])\s+)?(' + BOOK_WORDS + r')\b', re.I)
CONTEXT = 600  # seconds a named chapter stays the one bare verse numbers belong to
RECENT = 90  # seconds a chapter just named (or read from) takes bare verses outside the listed passage
# A listed passage, as the church gives one for a message or a title names one: "Luke 8:22-39",
# "2 Kings 8:1-10:36", "Genesis 14", "Mark 14:62".
LISTED = re.compile(r'(?:([123])\s*)?(' + BOOK_WORDS + r')\s+(\d{1,3})(?::(\d{1,3}))?(?:\s*[-–]\s*(?:(\d{1,3}):)?(\d{1,3}))?', re.I)


def digits(text):
    """Number words as digits ("chapter nine, verses thirty-seven to fifty" → "chapter 9, verses 37 to 50"),
    up to a hundred and ninety-nine; anything else stays as it was."""
    def value(m):
        words = re.split(r'[\s-]+', m[0].lower())
        total = 100 if 'hundred' in words else 0
        for w in words:
            total += UNITS.get(w, 0) if w not in ('a', 'one') or 'hundred' not in words else 0
            total += TENS.get(w, 0)
        return str(total) if total or m[0].lower() == 'zero' else m[0]
    return NUMBER_WORDS.sub(value, text)


def book_of(ordinal, name):
    """A canonical book from a spoken name ("first Corinthians" → 1 Corinthians), or None."""
    number = ORDINALS.get((ordinal or '').lower(), ordinal or '')
    wanted = (number + ' ' if number else '') + name.lower()
    for book in BOOKS:
        if book.lower() == wanted or (book == 'Psalms' and wanted == 'psalm'):
            return book
    return None


def verse_counts(home=None):
    """{(book, chapter): verses} from your NASB95 (the Words of Life study), to check what was heard."""
    path = Path(home or os.environ.get('WORDS_OF_LIFE_HOME', Path.home() / 'Library/Application Support/Words of Life')) / 'study.sqlite3'
    if not path.exists():
        return {}
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        return {(b, c): n for b, c, n in db.execute("SELECT book,chapter,MAX(verse) FROM verses WHERE resource='NASB95' GROUP BY book,chapter")}
    finally:
        db.close()


def verse_texts(home=None):
    """{(book, chapter): {verse: text}} of your NASB95, for checking that a verse is read where its number is said."""
    path = Path(home or os.environ.get('WORDS_OF_LIFE_HOME', Path.home() / 'Library/Application Support/Words of Life')) / 'study.sqlite3'
    texts = {}
    if not path.exists():
        return texts
    db = sqlite3.connect(f'file:{path}?mode=ro', uri=True)
    try:
        for b, c, v, t in db.execute("SELECT book,chapter,verse,text FROM verses WHERE resource='NASB95' AND missing=0"):
            texts.setdefault((b, c), {})[v] = t
    finally:
        db.close()
    return texts


def exists(counts, book, chapter, verse=None, last=None):
    """True when the chapter (and verses) are in NASB95 (`counts`, from verse_counts); without the
    study, any chapter up to 150."""
    if not counts:
        return 1 <= chapter <= 150
    n = counts.get((book, chapter))
    return bool(n) and all(v is None or 1 <= v <= n for v in (verse, last))


def listed(text, counts):
    """(book, chapter, verse or None, end chapter, end verse or None) for a passage written at the start
    of `text` ("Luke 3:23-4:13", "Genesis 1-2", "Psalms 19:1–14"), or None."""
    m = LISTED.match((text or '').strip().split('\n')[0].strip())
    book = m and book_of(m[1], m[2])
    if not book:
        return None
    chapter, verse = int(m[3]), int(m[4]) if m[4] else None
    if m[5]:
        end_chapter, end_verse = int(m[5]), int(m[6])
    elif m[6]:
        end_chapter, end_verse = (chapter, int(m[6])) if verse else (int(m[6]), None)  # "Genesis 1-2": chapters
    else:
        end_chapter, end_verse = chapter, verse
    if (end_chapter, end_verse or 999) < (chapter, verse or 0) or not (exists(counts, book, chapter, verse) and exists(counts, book, end_chapter, end_verse)):
        return None
    return book, chapter, verse, end_chapter, end_verse


def passage_label(passage):
    book, chapter, verse, end_chapter, end_verse = passage
    name = 'Psalm' if book == 'Psalms' else book
    if verse is None:
        return f'{name} {chapter}' + (f'–{end_chapter}' if end_chapter != chapter else '')
    if end_chapter != chapter:
        return f'{name} {chapter}:{verse}–{end_chapter}:{end_verse}'
    return f'{name} {chapter}:{verse}' + (f'–{end_verse}' if end_verse and end_verse != verse else '')


def passage_chapters(passage, verse, counts):
    """The passage's chapters a bare verse number can be in ("verse 3" of Luke 5:36-6:11 is in 6)."""
    book, chapter, first, end_chapter, last = passage
    return [c for c in range(chapter, end_chapter + 1) if (c != chapter or not first or verse >= first)
            and (c != end_chapter or not last or verse <= last) and exists(counts, book, c, verse)]


def sermon_book(*names):
    """The book a series or title is on ("The Gospel of Luke" → Luke, "1 Peter - Final Instructions"
    → 1 Peter), or None."""
    for name in names:
        for m in BOOK_NAMED.finditer(name or ''):
            book = book_of(m[1], m[2])
            if book:
                return book
    return None


def references(segments, counts, passage=None, book=None, verses=None):
    """[(book, chapter, verse or None, seconds, last verse or None)] spoken in the transcript, the
    first mention of each. A bare "verse 23" or "verses 23 to 27" in the passage listed for the message
    belongs to it; any other to the chapter just named or read from ("Isaiah 61", "Romans chapter 8",
    or "chapter 4" of the book being preached), or named in the past ten minutes (of the passage's book,
    when there is one). `segments` are [(start seconds, end seconds, text)]; `counts` NASB95's verse
    counts (verse_counts); `book` is the series' book.

    With `verses` ((book, chapter) → {verse: NASB95 text}), a bare verse number, or a chapter and verse
    without a book, counts only where the verse is read or quoted around it, and goes to whichever chapter
    in play it is read from: for captions of sermons whose text is seldom named (see quoted)."""
    return [ref for ref, _ in heard(segments, counts, passage, book, verses)]


# Words that say nothing about which verse is read: the commonest English words, the Bible's and a sermon's.
COMMON = frozenset('''about above after again against all also although among and another any are around because been before
being between both but can cannot come comes coming could did does doing done down each even ever every for from had has
have having her here hers herself him himself his how into its itself just let lets like made make many may more most much
must never not now off once only other ought our ours out over own same say says said saying shall she should some such
than that the their theirs them themselves then there therefore these they thing things this those though through thus too
under unto until upon very was way well were what when where whether which while who whom whose why will with within
without would yet you your yours yourself thee thou thy thine hath doth art behold verily lord god jesus christ verse verses
chapter book text read reading look see gonna wanna going get got know think mean means really right yeah okay people man
men one two three first second paul talk talking little great good day tell told want wants'''.split())
QUOTED = 3  # quoted() a verse must reach: three of its telling words around its number, or two together
AROUND = (12, 45)  # words before and after the number that are searched for them


@functools.lru_cache(maxsize=4096)
def stems(text):
    """A text's telling words in order, cut to five letters so "serving" meets "service" and "sins" "sin"."""
    return tuple(w[:5] for w in re.findall(r"[a-z]+", text.lower()) if len(w) > 2 and w not in COMMON)


def phrase(said, read, shared):
    """True when two of the shared words come together (a word or two apart, in the same order) in both."""
    def pairs(words):
        return {(a, b) for i, a in enumerate(words) for b in words[i + 1:i + 3] if a in shared and b in shared and a != b}
    return not pairs(said).isdisjoint(pairs(read))


def quoted(around, chapter, verse, last=None):
    """How well the words around a verse number (`around`, stems()) read the verses (the first three of a
    range): the telling words they share, and one more when two of them come together in both, as a
    quotation keeps them."""
    if not chapter:
        return 0
    read = sum((stems(chapter.get(v, '')) for v in range(verse, min(last or verse, verse + 2) + 1)), ())
    shared = set(around) & set(read)
    return len(shared) + (len(shared) >= 2 and phrase(around, read, shared))


def heard(segments, counts, passage=None, book=None, verses=None):
    """references(), each with the words it was heard in: [((book, chapter, verse, seconds, last), words)]."""
    seen, found, context, history = set(), [], None, []
    book = passage[0] if passage else book
    check = lambda *a: exists(counts, *a)
    texts = [None] * len(segments)

    def text_of(i):
        """Segment i's words with the numbers as digits (worked out only where needed)."""
        if texts[i] is None:
            texts[i] = digits(segments[i][2])
        return texts[i]

    def add(named, chapter, verse, start, last, words):
        key = (named, chapter, verse)
        if key not in seen:
            seen.add(key)
            found.append(((named, chapter, verse, start, last), words))

    def within(start, seconds):
        return context and start - context[2] <= seconds

    def set_context(named, chapter, start):
        nonlocal context
        context = (named, chapter, start)
        history.append(context)

    def recent(start):
        """(book, chapter) named or read from in the past ten minutes, the latest first."""
        out = []
        for b, c, at in reversed(history):
            if start - at > CONTEXT:
                break
            if (b, c) not in out:
                out.append((b, c))
        return out

    def best(choices, verse, last, i, pos):
        """Of the chapters in play, the one whose verses are read (or quoted) around where the number is said
        (character `pos` of segment `i`), or None."""
        choices = [c for c in dict.fromkeys(choices) if check(*c, verse, last)]
        if not choices:
            return None
        said = text_of(i)
        after = said[pos:] + ' ' + (text_of(i + 1) if i + 1 < len(texts) else '')
        around = stems(' '.join(said[:pos].split()[-AROUND[0]:] + after.split()[:AROUND[1]]))
        score, _, chosen = max((quoted(around, verses(*c), verse, last), -n, c) for n, c in enumerate(choices))
        return chosen if score >= QUOTED else None

    for i, (start, _, text) in enumerate(segments):
        # Most paragraphs name no book, chapter or verse, and have nothing to hear; the book patterns (a long
        # alternation) needn't run where no book is named.
        named_words = set(re.findall(r'[a-z]+', text.lower()))
        books_named = not FIRST_WORDS.isdisjoint(named_words)
        if not books_named and MARKERS.isdisjoint(named_words):
            continue
        spoken = text_of(i)
        events, verse_first = [], []  # "verse 17 of Hebrews 13": the book patterns leave its words alone
        for m in VERSE_OF.finditer(spoken) if books_named else ():
            named, chapter = book_of(m[4], m[5]), m[3] or m[6]
            verse = int(m[1])
            last = int(m[2]) if m[2] and int(m[2]) > verse else None
            if named and chapter and check(named, int(chapter), verse, last):
                verse_first.append(m.span())
                events.append((m.start(), 'spoken', (named, int(chapter), verse, last), m[0]))
        for m in VERSE_OF_CHAPTER.finditer(spoken):
            if not any(a <= m.start() < b for a, b in verse_first):
                verse_first.append(m.span())
                verse = int(m[1])
                events.append((m.start(), 'chapter', (int(m[3]), verse, int(m[2]) if m[2] else None), m[0]))
        taken = list(verse_first)
        apart = lambda m: not any(a <= m.start() < b or m.start() <= a < m.end() for a, b in verse_first)
        for m in SPOKEN.finditer(spoken) if books_named else ():
            named = book_of(m[1], m[2])
            if not named or not apart(m):
                continue
            chapter = int(m[4] or m[6])
            verse = int(m[5] or m[7]) if (m[5] or m[7]) else None
            if m[6] and not re.search(r':|\.\d|verse', m[0], re.I):
                if verses and RUN_ON.match(spoken, m.end()):
                    continue  # "James 1 15 4 15", "Proverbs 10 11:12" unpunctuated: which numbers go together is a guess
                more = LIST.match(spoken, m.end())
                if not m[8] and more and verse == chapter + 1 and int(more[1]) == verse + 1:
                    continue  # "Genesis 1, 2, and 3": chapters, not a verse
            last = int(m[8]) if m[8] and verse is not None and int(m[8]) > verse else None
            if check(named, chapter, verse, last):
                taken.append(m.span())
                events.append((m.start(), 'spoken', (named, chapter, verse, last), m[0]))
        for m in OF_BOOK.finditer(spoken) if books_named else ():
            named = book_of(m[2], m[3])
            verse = int(m[4]) if m[4] else None
            last = int(m[5]) if m[5] and verse is not None and int(m[5]) > verse else None
            if named and apart(m) and check(named, int(m[1]), verse, last):
                taken.append(m.span())
                events.append((m.start(), 'spoken', (named, int(m[1]), verse, last), m[0]))
        for m in CHAPTER.finditer(spoken):
            if not any(a <= m.start() < b for a, b in taken):
                taken.append(m.span())
                events.append((m.start(), 'chapter', (int(m[1]), int(m[2]) if m[2] else None, int(m[3]) if m[3] else None), m[0]))
        for m in NAMED.finditer(spoken) if books_named else ():
            named = book_of(m[1], m[2])
            if named and not any(a <= m.start() < b for a, b in taken) and check(named, int(m[3])):
                events.append((m.start(), 'named', (named, int(m[3])), m[0]))
        for m in BARE.finditer(spoken):
            if not any(a <= m.start() < b for a, b in taken):
                events.append((m.start(), 'bare', (int(m[1]), int(m[2]) if m[2] else None), m[0]))
        for pos, kind, what, words in sorted(events, key=lambda e: e[0]):
            if kind == 'spoken':
                named, chapter, verse, last = what
                add(named, chapter, verse, start, last, words)
                set_context(named, chapter, start)
            elif kind == 'named':
                set_context(*what, start)
            elif kind == 'chapter':
                chapter, verse, last = what
                last = last if last and verse and last > verse else None
                if passage and passage[1] <= chapter <= passage[3]:
                    named = passage[0]  # "chapter 4, verse 9" of the passage being preached
                elif within(start, RECENT) or within(start, CONTEXT) and not book:
                    named = context[0]  # "Isaiah 61 … chapter 61 verse 2"
                else:
                    named = book
                if verses and verse:
                    # Of the books in play, the one whose verse is read here ("chapter 10 verse 12 …"
                    #  is Hebrews, though a psalm was quoted since).
                    choices = ([(passage[0], chapter)] if passage and passage[1] <= chapter <= passage[3] else []) + [
                        (b, chapter) for b, _ in recent(start)] + ([(book, chapter)] if book else [])
                    chosen = best(choices, verse, last, i, pos)
                    if chosen:
                        add(chosen[0], chapter, verse, start, last, words)
                        set_context(chosen[0], chapter, start)
                    elif named and check(named, chapter):
                        set_context(named, chapter, start)
                elif named and check(named, chapter, verse, last):
                    if verse:
                        add(named, chapter, verse, start, last, words)
                    set_context(named, chapter, start)
            else:
                verse, last = what[0], what[1] if what[1] and what[1] > what[0] else None
                chapters = passage_chapters(passage, verse, counts) if passage else []
                if chapters:  # in the passage, whatever else was mentioned on the way
                    choices = [context[:2]] if context and context[0] == passage[0] and context[1] in chapters else []
                    choices += [(passage[0], c) for c in chapters]
                elif within(start, RECENT) or within(start, CONTEXT) and (not passage or context[0] == passage[0]):
                    choices = [context[:2]]
                else:
                    choices = []
                if verses:
                    # Captions: only where the verse is read or quoted around the number, from the chapters in play.
                    chosen = best(choices + recent(start), verse, last, i, pos)
                    choices = [chosen] if chosen else []
                for named, chapter in choices:
                    if check(named, chapter, verse, last):
                        add(named, chapter, verse, start, last, words)
                        set_context(named, chapter, start)
                        break
    return found
