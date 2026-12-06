"""Verse numbering across Bible traditions, from STEPBible's TVTMS ("Translators Versification
Traditions with Methodology for Standardisation", Tyndale House Cambridge, CC BY 4.0): the Hebrew,
Latin (Vulgate, Douay), Greek (Septuagint, Brenton) and English numberings of every passage they
differ in, with the tests that tell which one a Bible follows.

TVTMS isn't an offset table: each of its rules says "in a Bible where these tests are true (Psalm
9 has a verse 30, Psalm 22's last verse is 6 …), this verse is that verse in the standard (KJV)
numbering". So a text is mapped by running every rule's tests on the text itself:

    rules = versification.read(path)            # the file's expanded section, once
    bible = versification.Bible(verses)         # {(BOOK, chapter, verse, sub): text}
    found = versification.standardize(bible, rules)
    found[('PSA', 22, 1, '')] -> Placement(standard=[('PSA', 23, 1)], action='Renumber verse', kind='Latin+Greek')

Books are USFM codes (PSA, 1SA, ESG …). A verse's `sub` is a lettered addition ('' for the verse
itself, 'a' for Brenton's 35a, TVTMS's 35!a or 35.1). A psalm title is verse 0. Verses no rule
speaks to keep their numbers. The standard is the KJV's numbering, with its Apocrypha for the
books outside the 66 (Greek Esther's additions as Esther 10:4–16:24, the Letter of Jeremiah as
Baruch 6, the Song of the Three as its own book).

The tables are reference data, not code: `read` takes the downloaded file (server.bibles DOWNLOADS,
pinned to a commit), never kept in Git.
"""
import re
from dataclasses import dataclass, field
from pathlib import Path

ATTRIBUTION = ('Versification: STEPBible.org’s TVTMS (Tyndale House, Cambridge), CC BY 4.0, '
               'github.com/STEPBible/STEPBible-Data')
# Where server.bibles DOWNLOADS puts it, under the data folder (pinned to a commit there).
PATH = ('STEPBible/Versification/TVTMS - Translators Versification Traditions with Methodology for Standardisation '
        'for Eng+Heb+Lat+Grk+Others - STEPBible.org CC BY.txt')
_cache = {}
# TVTMS's book codes are SIL/Paratext's in mixed case; these few differ from USFM's.
SPECIAL = {'4ES': '2ES', 'ADE': 'ESG', 'LJE': 'LJE', 'PS2': 'PS2'}
REF = re.compile(r'^([0-9]?[A-Za-z][A-Za-z0-9]{1,3})\.([0-9A-Z]+|Title):(\d+|Title|TextBeforeV1)?'
                 r'(?:([.!])([0-9a-z]+))?(\*)?$')


def book_code(word):
    code = word[:3].upper()
    return SPECIAL.get(code, code)


def sub_letter(index):
    """1 -> 'a', 2 -> 'b', 27 -> 'aa' (TVTMS's numbered subverses as Brenton's letters)."""
    if index <= 0:
        return ''
    letters = ''
    while index:
        index, rest = divmod(index - 1, 26)
        letters = chr(97 + rest) + letters
    return letters


def sub_index(sub):
    """'a' -> 1, 'aa' -> 27, '' -> 0."""
    value = 0
    for ch in sub:
        value = value * 26 + ord(ch) - 96
    return value


@dataclass(frozen=True)
class Ref:
    book: str
    chapter: object  # an int, or a letter for Greek Esther's lettered chapters (A–F)
    verse: int       # 0 for a psalm title (TVTMS's ":Title")
    sub: str = ''    # '' the verse, 'a' its first lettered addition …
    base: bool = False  # ".0" / "!0": only the verse's own text, without its additions


def parse_ref(text, default_book=None, default_chapter=None):
    """`Gen.32:1`, `Psa.22:Title`, `Exo.28:29!b`, `1Ki.2:35.1`, `Est.C:30`, or a bare `32:1` after
    a book given. None for what isn't one (NoVerse, Absent …)."""
    text = text.strip().rstrip('*')
    if not text:
        return None
    if default_book and not re.match(r'^[0-9]?[A-Za-z]', text):
        text = f'{default_book}.{text}'
    elif default_book and re.match(r'^\d+$', text) and default_chapter is not None:
        text = f'{default_book}.{default_chapter}:{text}'
    m = REF.match(text)
    if not m:
        return None
    word, chapter, verse, mark, sub, _ = m.groups()
    chapter = int(chapter) if chapter.isdigit() else chapter
    if verse in (None, 'Title', 'TextBeforeV1'):
        verse = 0
    else:
        verse = int(verse)
    letter, base = '', False
    if sub is not None:
        if sub.isdigit():
            letter, base = sub_letter(int(sub)), int(sub) == 0
        elif sub.isalpha():
            letter = sub
        else:
            return None  # a form like 10:22!a1 isn't used for mapping
    return Ref(book_code(word), chapter, verse, letter, base)


def parse_refs(text):
    """A standard reference that may be several: `Gen.5:32; 6:1`, `Exo.36:8-34`, `Gen.2:25-3:1`,
    `Est.1:1; 11:2-12; 12:1-6` -> [Ref]. Absent, NoVerse and the like give []."""
    text = text.strip()
    if not text or text.startswith(('Absent', 'NoVerse')) or '[' in text:
        return []
    out = []
    book = chapter = None
    for part in re.split(r'[;,]\s*', text):
        part = part.strip()
        if not part:
            continue
        first, _, last = part.partition('-')
        if re.match(r'^[0-9]?[A-Za-z]', first):
            ref = parse_ref(first)
        elif ':' in first and book:
            ref = parse_ref(f'{book}.{first}')
        elif book and chapter is not None and first.strip().isdigit():
            ref = Ref(book, chapter, int(first))
        else:
            ref = None
        if not ref:
            continue
        book, chapter = ref.book, ref.chapter
        out.append(ref)
        if last:
            last = last.strip()
            if ':' in last:
                c2, _, v2 = last.partition(':')
                end_chapter, end_verse = int(c2), int(re.match(r'\d+', v2)[0]) if re.match(r'\d+', v2) else None
            else:
                end_chapter, end_verse = chapter, int(re.match(r'\d+', last)[0]) if re.match(r'\d+', last) else None
            if end_verse is None or not isinstance(chapter, int):
                continue
            if end_chapter == chapter:
                out.extend(Ref(book, chapter, v) for v in range(ref.verse + 1, end_verse + 1))
            else:  # into the next chapter: the rest of this one isn't known here, so only its start
                out.extend(Ref(book, end_chapter, v) for v in range(1, end_verse + 1))
            chapter = end_chapter
    return out


@dataclass
class Rule:
    kind: str           # TVTMS's SourceType: Latin, Greek, Eng-KJV+Hebrew …
    source: Ref
    standard: list      # [Ref]; empty when the verse has no standard place
    action: str         # Keep verse, Renumber verse, Concatenation, MergedPrev verse …
    tests: list         # [Test]
    ancient: str = ''   # "(Hebrew=22:2 • Latin=21:2 • Greek=21:2)"


@dataclass
class Test:
    left: list          # [(Ref, multiplier)] summed, or one Ref for Exist/Last
    op: str             # Exist, NotExist, Last, <, >
    right: list = field(default_factory=list)


def parse_test(text):
    text = text.strip()
    if not text:
        return None
    m = re.match(r'^(.+?)=(Exist|NotExist|Last)$', text)
    if m:
        ref = parse_ref(m[1])
        return Test([(ref, 1)], m[2]) if ref else None
    m = re.match(r'^(.+?)([<>])(.+)$', text)
    if not m:
        return None

    def side(expr):
        terms = []
        for term in expr.split('+'):
            term = term.strip()
            factor = 1
            if '*' in term and term.rsplit('*', 1)[1].isdigit():
                term, factor = term.rsplit('*', 1)[0], int(term.rsplit('*', 1)[1])
            ref = parse_ref(term)
            if not ref:
                return None
            terms.append((ref, factor))
        return terms

    left, right = side(m[1]), side(m[3])
    return Test(left, m[2], right) if left and right else None


def read(path):
    """The rules of TVTMS's expanded section, in the file's order."""
    lines = Path(path).read_text(encoding='utf-8-sig').split('\n')
    try:
        start = next(i for i, line in enumerate(lines) if line.startswith('#DataStart(Expanded)'))
        end = next(i for i, line in enumerate(lines) if line.startswith('#DataEnd(Expanded)'))
    except StopIteration:
        raise ValueError(f'{path} has no expanded TVTMS section') from None
    rules = []
    for line in lines[start + 1:end]:
        cells = line.split('\t')
        if len(cells) < 4 or not line.strip() or line.startswith(("'", '#')) or cells[0] == 'SourceType':
            continue
        source = parse_ref(cells[1])
        if not source:
            continue
        tests = []
        ok = True
        for part in (cells[8] if len(cells) > 8 else '').split('&'):
            if not part.strip():
                continue
            test = parse_test(part)
            if test is None:
                ok = False
                break
            tests.append(test)
        if not ok:
            continue
        rules.append(Rule(cells[0].strip(), source, parse_refs(cells[2]), cells[3].strip(), tests,
                          cells[7].strip() if len(cells) > 7 else ''))
    return rules


def cached(folder):
    """The rules from the data folder's TVTMS file, read once; None when it isn't downloaded."""
    path = Path(folder) / PATH
    if not path.exists():
        return None
    key = (str(path), path.stat().st_mtime)
    if key not in _cache:
        _cache.clear()
        _cache[key] = read(path)
    return _cache[key]


def canonical(ref):
    """A standard place, Esther named as the 66 books and the Apocrypha name its parts: Esther
    1:1–10:3 is Esther (EST), the KJV's 10:4–16:24 the Additions to Esther (ESG)."""
    book, chapter, verse = ref
    if book in ('EST', 'ESG') and isinstance(chapter, int):
        return ('EST' if chapter < 10 or chapter == 10 and verse <= 3 else 'ESG', chapter, verse)
    return ref


class Bible:
    """One text's verses, as TVTMS's tests see them: `verses` is {(BOOK, chapter, verse, sub): text},
    verse 0 being a psalm title (or any text before verse 1)."""

    def __init__(self, verses):
        self.verses = {k: t for k, t in verses.items() if t and t.strip()}
        self.last, self.subs = {}, {}
        for book, chapter, verse, sub in self.verses:
            if verse:
                self.last[(book, chapter)] = max(self.last.get((book, chapter), 0), verse)
            self.subs.setdefault((book, chapter, verse), set()).add(sub_index(sub))
        self._words = {}

    def exists(self, ref):
        subs = self.subs.get((ref.book, ref.chapter, ref.verse))
        if not subs:
            return False
        return sub_index(ref.sub) in subs if ref.sub else True

    def words(self, ref):
        key = (ref.book, ref.chapter, ref.verse, ref.sub, ref.base)
        if key not in self._words:
            if ref.sub or ref.base:
                text = self.verses.get((ref.book, ref.chapter, ref.verse, ref.sub), '')
            else:
                text = ' '.join(self.verses.get((ref.book, ref.chapter, ref.verse, sub_letter(i)), '')
                                for i in sorted(self.subs.get((ref.book, ref.chapter, ref.verse), ())))
            self._words[key] = len(text.split())
        return self._words[key]

    def check(self, test):
        ref = test.left[0][0]
        if test.op == 'Exist':
            return self.exists(ref)
        if test.op == 'NotExist':
            return not self.exists(ref)
        if test.op == 'Last':
            return self.last.get((ref.book, ref.chapter)) == ref.verse
        left = sum(self.words(r) * f for r, f in test.left)
        right = sum(self.words(r) * f for r, f in test.right)
        return left < right if test.op == '<' else left > right


@dataclass
class Placement:
    standard: list      # [(BOOK, chapter, verse)]: where its text belongs in the standard numbering
    action: str
    kind: str
    ancient: str = ''


# The traditions a text can follow, and the words in TVTMS's SourceType names that belong to each
# (a SourceType like "Eng-KJV+Hebrew+Latin" belongs to three).
TRADITIONS = {'english': ('Eng', 'English'), 'hebrew': ('Hebrew',), 'latin': ('Latin', '3Latin'),
              'greek': ('Greek', 'Grk', 'Brenton', 'Benton')}


def follows(kind, tradition):
    """True when a rule's SourceType is one a text of this tradition can follow. Without this,
    tests written to tell Greek Bibles apart can happen to hold for an English one (the KJV's
    Philippians 1:16–17 would be swapped)."""
    if tradition is None or kind == 'AllBibles':
        return True
    words = TRADITIONS[tradition]
    return any(part.strip().startswith(words) for part in kind.split('+'))


def standardize(bible, rules, books=None, tradition=None):
    """{(BOOK, chapter, verse, sub): Placement} for the verses of `bible` whose numbering differs
    from the standard's (or that a rule otherwise places), by the first rule of its tradition
    ('english', 'hebrew', 'latin' or 'greek') whose tests all hold. `books` limits it to those
    books. A verse without one keeps its number."""
    found, own = {}, set()
    for rule in rules:
        s = rule.source
        if books is not None and s.book not in books or not follows(rule.kind, tradition):
            continue
        key = (s.book, s.chapter, s.verse, s.sub)
        # A rule for a verse's own text (Esther 1:1!0) wins over one for it with its additions
        # (Esther 1:1 as 1:1 and 11:2–12:6), as Brenton prints the additions as verses of their own.
        if key in own or key in found and not s.base or not bible.exists(s):
            continue
        if not all(bible.check(t) for t in rule.tests):
            continue
        standard = [(r.book, r.chapter, r.verse) for r in rule.standard if isinstance(r.chapter, int)]
        found[key] = Placement(standard, rule.action, rule.kind, rule.ancient)
        if s.base:
            own.add(key)
    return found


def place(bible, rules, books=None, tradition=None):
    """Every verse of the text at its standard place: {(BOOK, chapter, verse, sub): ((BOOK, chapter,
    verse) or None, action)}. A verse copied from elsewhere (Brenton's 1 Kings 2:35a–o repeat
    chapters 3–9) and one without a standard place get None."""
    found = standardize(bible, rules, books, tradition)
    out = {}
    for key in bible.verses:
        book = key[0]
        if books is not None and book not in books:
            continue
        p = found.get(key)
        if p is None:
            # A lettered addition no rule places stays with its verse.
            out[key] = ((book, key[1], key[2]), 'Keep verse')
        elif p.action.startswith('CopiedFrom') or not p.standard:
            out[key] = (None, p.action)
        else:
            out[key] = (p.standard[0], p.action)
    return out
