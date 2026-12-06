"""What a Greek word is built from, in plain words (lane word-parts): read from the derivation that
Abbott-Smith's entry gives in STEPBible's TBESG (CC BY 4.0), "(ά- neg., ὑποκρίνομαι)" or "(ἐκ-καλέω)",
or from a headword split by a hyphen ("ἐκ-τείνω"), or, for an adverb in -ως with neither, from its
adjective (ἐκτενῶς from ἐκτενής).

Each word gets up to two steps. A step is either one word it comes from (ἐκτενής ← ἐκτείνω) or its
parts (ἀ- + ὑποκρίνομαι); after a one-word step the next step says where that word comes from in turn,
so ἐκτενῶς reads "ἐκτενής fervent ← ἐκτείνω to stretch out". Each part has a plain gloss (prefixes from
the table below, other words from their own entry) and, where its lemma is found, its Strong's number.
Whatever doesn't parse cleanly ("(T, cl., -εία)", "(= καθ᾽ ὅ)") gets no row: nothing is guessed.

Whether the parts still carry the word's meaning is never worked out here: it comes only from the
checked list in shared/word-parts-checked.json.
"""
import difflib
import json
import re
import unicodedata
from pathlib import Path

CHECKED = Path(__file__).resolve().parent.parent / 'shared' / 'word-parts-checked.json'
VERDICTS = ('fit', 'aid')

# Prefixes and prepositions as parts of a word, keyed by their unaccented form: one gloss each, or two
# joined by "or" where the word decides (the checked reason says which, where it matters).
PREFIXES = {
    'α': 'not', 'αν': 'not', 'ανα': 'up or again', 'αντι': 'against or instead of', 'απο': 'away from',
    'αρχι': 'chief', 'δια': 'through', 'δυσ': 'hard or bad', 'εισ': 'into', 'εκ': 'out', 'εξ': 'out',
    'εν': 'in', 'επι': 'on', 'ευ': 'well', 'κατα': 'down', 'μετα': 'change or after', 'παρα': 'beside',
    'περι': 'around', 'προ': 'before', 'προσ': 'toward', 'συν': 'with', 'συμ': 'with', 'συλ': 'with',
    'υπερ': 'over', 'υπο': 'under', 'αμφι': 'around', 'νη': 'not',
}
# The prepositions as the lexicon spells them, with their entries: a prefix is found here, never by
# its letters (ἐξ folds to ἕξ, "six").
PREPOSITIONS = {
    'ανα': ('ἀνά', 'G0303'), 'αντι': ('ἀντί', 'G0473'), 'απο': ('ἀπό', 'G0575'), 'δια': ('διά', 'G1223'),
    'εισ': ('εἰς', 'G1519'), 'εκ': ('ἐκ', 'G1537'), 'εξ': ('ἐκ', 'G1537'), 'εν': ('ἐν', 'G1722'),
    'επι': ('ἐπί', 'G1909'), 'κατα': ('κατά', 'G2596'), 'μετα': ('μετά', 'G3326'), 'παρα': ('παρά', 'G3844'),
    'περι': ('περί', 'G4012'), 'προ': ('πρό', 'G4253'), 'προσ': ('πρός', 'G4314'), 'συν': ('σύν', 'G4862'),
    'συμ': ('σύν', 'G4862'), 'συλ': ('σύν', 'G4862'), 'υπερ': ('ὑπέρ', 'G5228'), 'υπο': ('ὑπό', 'G5259'),
}
# Notes inside a derivation that are neither a part nor its gloss.
SKIP = {'which see', 'q.v.', 'see'}
NOTES = {'cf', 'cf.', 'sc', 'sc.', 'al', 'al.', 'prop', 'prop.'}
# What the lexicon says an ἀ- is: "neg." or "priv." ("not"), "copul." ("together", ἀδελφός). An ἀ- or
# ἀν- with neither is left alone: ἀν- is as often ἀνά before a vowel (ἀν-άγω, "lead up").
# The ἀ- said by the lexicon is carried as its gloss behind this mark, which no inline gloss can have.
ALPHA_MARK = '\x00'
ALPHA = {'neg': 'not', 'neg.': 'not', 'priv': 'not', 'priv.': 'not', 'copul': 'together', 'copul.': 'together',
         'intens': 'very', 'intens.': 'very'}
GREEK = re.compile(r'^[Ͱ-Ͽἀ-῿᾽’\']+(-[Ͱ-Ͽἀ-῿]+)*-?$')
HEADWORD = re.compile(r'^\*\*([^*]+)\*\*')


def fold(text):
    """Greek without accents, breathings or case, final sigma as σ: how forms are matched."""
    text = unicodedata.normalize('NFD', text.lower())
    text = ''.join(c for c in text if not unicodedata.combining(c))
    return text.replace('ς', 'σ').replace('᾽', '').replace('’', '').replace("'", '').strip('-')


BREATHINGS = {'\u0313', '\u0314'}


def is_greek(token):
    return bool(token) and bool(GREEK.match(token))


def derivation(definition):
    """The derivation in brackets that opens the entry's second line, or None."""
    lines = definition.split('\n')
    if len(lines) < 2:
        return None
    m = re.match(r'^\(([^()]*)\)', lines[1].strip())
    return m[1] if m else None


def parse_derivation(text):
    """The parts a derivation names, as [(form, gloss or '')], or None when it isn't a clean list of
    Greek words: a note first ("T, cl."), an equation ("= καθ᾽ ὅ"), a source ("in Talmud"). The whole
    of it is read: a gloss after a part ("αἰχμή, a spear, ἁλίσκομαι, to be taken") doesn't end it;
    a note (LXX, Hebrew, a dialect) after the parts does; anything else unclear gives no row."""
    if re.search(r'\d', text):
        return None  # a verse cited ("ἐνδύνω, 2Ti.3:6"): another form of the word, not where it comes from
    # After a ";" comes a word further back ("ἀτενής, strained, intent; τείνω"), not another part.
    text = text.split(';')[0]
    segments = [s.replace('*', '').strip() for s in re.split(r',|\s\+\s', text) if s.replace('*', '').strip()]
    parts = []
    joined = None  # where the parts of a hyphened word ("ἀ-θάνατος") begin, until its gloss or the next part
    for seg in segments:
        tokens = seg.split()
        first = tokens[0]
        if fold(first.rstrip('.')) in NEGATIVE:  # "ἀ. neg."
            first = first.rstrip('.')
        if is_greek(first) and not first.startswith('-'):
            if fold(first) in NEGATIVE:
                said = next((ALPHA[t.lower()] for t in tokens[1:] if t.lower() in ALPHA), None)
                if not said:
                    return None
                parts.append((first, ALPHA_MARK + said))
                continue
            rest = ' '.join(t for t in tokens[1:] if t.lower() not in NOTES)
            if any(is_greek(t) for t in rest.split()) or '=' in rest:
                return None  # an equation or a second word in one segment ("κόλαφος = Att.")
            hyphened = first.rstrip('-').split('-')
            if len(hyphened) > 1 and all(is_greek(h) for h in hyphened):  # "ἐκ-καλέω"
                joined = len(parts)
                parts += [(h, '') for h in hyphened]
                continue
            else:
                # Words after the part are its gloss only when they are a plain gloss ("in Re" isn't).
                parts.append((first, rest if valid_gloss(rest) else ''))
                joined = None
        elif seg.lower() in SKIP:
            continue
        elif re.match(r'^in (the )?sense', seg):
            return None  # the part named only in some sense of it ("ἄγω, in sense, to weigh"): not shown
        elif not parts:
            return None
        elif joined is not None and (valid_gloss(seg) or (plain(seg) and say_short(seg))):
            # "ἀ-θάνατος, undying": the gloss is the whole word's, so it is one word, not "not + undying".
            parts[joined:] = [(''.join(f for f, _ in parts[joined:]), seg if valid_gloss(seg) else say_short(seg))]
            joined = None
        elif not parts[-1][1] and (valid_gloss(seg) or (plain(seg) and say_short(seg))):
            parts[-1] = (parts[-1][0], seg if valid_gloss(seg) else say_short(seg))  # "πέρα, beyond"
        elif valid_gloss(seg) and not parts[-1][1].startswith(ALPHA_MARK) and len(parts[-1][1].split(', ')) < 2:
            parts[-1] = (parts[-1][0], parts[-1][1] + ', ' + seg)  # a second sense: "νέμω, to deal out, distribute"
        elif FOLLOWING.match(seg) or re.search(r'[\u0590-\u05ff]', seg):
            break  # the derivation is over: what follows is about the LXX, a dialect, a reading
        else:
            return None
    return parts or None


# A gloss: a few plain English words, not a note ("in Re", "hence", "cf. …", "= Att.").
GLOSS_NOTE = re.compile(r'^(in|cf|see|of|hence|for|so|sc|al|i\.e|whence|which|from|than|but|and)\b')


def plain(text):
    """Plain English words only, not a note: a gloss, perhaps too long to show whole."""
    return bool(re.fullmatch(r"[a-z][a-z' -]*", text)) and not GLOSS_NOTE.match(text)


def valid_gloss(text):
    words = text.split()
    return bool(words) and len(words) <= 5 and bool(re.fullmatch(r"[a-z][a-z' -]*", text)) \
        and not GLOSS_NOTE.match(text)


# What may follow a derivation's parts and end it: the LXX, a dialect or reading, a comparison.
FOLLOWING = re.compile(r'^(hence|in LXX|LXX|cf|see|Att|Ion|Dor|cl\b|WH|T\b|R\b|Tr\b|Lat|Heb|Aram|Hellenistic|later|v\.)')


def headword_parts(definition):
    """A headword split by a hyphen ("**ἐκ-τείνω **", "**ἀν-υπόκριτος**"), as parts, or None."""
    m = HEADWORD.match(definition)
    if not m:
        return None
    head = m[1].strip().split(',')[0].strip()
    pieces = head.split('-')
    if len(pieces) != 2 or not all(is_greek(p) for p in pieces):
        return None
    first = fold(pieces[0])
    if first == 'αν' or (first == 'α' and fold(pieces[1])[:1] in 'αεηιουω'):
        return None
    if first == 'α':
        return [('ἀ-', ALPHA_MARK + 'not'), (pieces[1], '')]
    return [(pieces[0] + '-', ''), (pieces[1], '')] if first in PREFIXES else None


def spelled(text):
    """A word as the lexicon spells it, for matching: accents and breathings where they stand, final
    sigma as σ; its case kept (Χλόη, the woman, isn't χλόη, green grass)."""
    return unicodedata.normalize('NFD', text.strip()).replace('ς', 'σ').replace('᾽', '').replace('’', '')


def unbreathed(text):
    return ''.join(c for c in text if c not in BREATHINGS)


class Lexicon:
    """The Greek entries, findable by lemma as spelled (a deponent's -ομαι as -ω too)."""

    def __init__(self, entries, uses=None):
        self.entries = {s: e for s, e in entries.items() if s.startswith('G')}
        self.by_spelling, self.by_unbreathed, self.by_lemma = {}, {}, {}
        uses = uses or {}
        # The word the New Testament uses most where two are spelled alike; a plain number (G5259)
        # before a meaning-level one (G5259G) otherwise.
        order = lambda item: (-uses.get(item[0], 0), not item[0][-1:].isdigit(), item[0])
        for strong, e in sorted(self.entries.items(), key=order):
            for lemma in (e.get('lemma') or '').split(','):
                if not lemma.strip():
                    continue
                self.by_spelling.setdefault(spelled(lemma), strong)
                self.by_unbreathed.setdefault(unbreathed(spelled(lemma)), strong)
                if lemma.strip()[:1].islower():  # an adverb's adjective is never a name
                    self.by_lemma.setdefault(fold(lemma), strong)

    def present(self, strong):
        """The number as the lexicon has it (G5259, else its first meaning, G5259G), or None."""
        if not strong:
            return None
        if strong in self.entries:
            return strong
        return next((s for s in sorted(self.entries) if s[:5] == strong), None)

    def find(self, form):
        """The entry a form names, spelled as the lexicon spells it, accents where they stand (βυσσός,
        "depth", isn't βύσσος, "linen"); a form without its breathing (split from a headword:
        "οδεύω") matches without it; a deponent's -ομαι finds its -ω (ὑποκρίνομαι, ὑποκρίνω).
        Nothing for a look-alike: an unfound part shows no study rather than another word's."""
        key = spelled(form.rstrip('-'))
        index = self.by_spelling
        if not BREATHINGS & set(key):
            key, index = unbreathed(key), self.by_unbreathed
        for candidate in (key, key[:-4] + 'ω' if key.endswith('ομαι') else None):
            if candidate and candidate in index:
                return index[candidate]
        return None

    def adjective_of(self, strong):
        """An adverb in -ως's adjective (ἐκτενῶς → ἐκτενής), when exactly one is in the lexicon."""
        key = fold(self.entries[strong].get('lemma') or '')
        if not key.endswith('ωσ') or len(key) < 4:
            return None
        found = [self.by_lemma[k] for k in (key[:-2] + e for e in ('ησ', 'οσ', 'υσ')) if k in self.by_lemma]
        return found[0] if len(set(found)) == 1 else None


# The "not" prefixes: no word of their own, so no study to open; shown with their hyphen.
NEGATIVE = {'α': 'ἀ-', 'αν': 'ἀν-', 'νη': 'νη-'}


def own_sense(definition):
    """A part's own sense in Abbott-Smith, short: its sense 1 where the entry numbers its senses
    (κόπτω "to strike, smite", στέλλω "to set, place", whose later senses are the ones in bold; the
    bold part of sense 1 when it has one; a bold sense before the numbered ones first), else
    its first bold gloss (καθαίρω "to cleanse"). A sense 1 that only points to another word ("= Att.
    ἀποκρίνομαι") gives way to the first bold (ὑποκρίνομαι "to feign, pretend"). This is the word's own
    sense, not one use of it in the New Testament (δίκη is "custom", where STEPBible's brief gloss gives
    "condemnation"). Bold inside brackets is another word's (νόμος's "(νέμω, **to deal out**)") and is
    passed over. Nothing for a heading ("**of persons**"), a phrase from a verse ("your feet shod"), or a
    sense too long to say short: the part then takes STEPBible's brief gloss."""
    # The headword line first, except in an entry that starts straight in with its senses.
    body = definition.split('\n', 1)[1] if definition.startswith('**') and '\n' in definition else definition
    body = re.sub(r'\([^()]*\)', '', body)
    one = re.search(r'^\s*1\.\s*(.+)$', body, re.M)
    bold = re.search(r'\*\*([^*]+)\*\*', body)
    # A bold gloss before the numbered senses is the word's sense over all ("**to love**", then "1. Of
    # human affection…"); inside sense 1, its bold part ("of persons, things, **to come into being**").
    if one and not one[1].lstrip().startswith('=') and not (bold and bold.start() < one.start()):
        inner = re.search(r'\*\*([^*]+)\*\*', one[1])
        text = inner[1] if inner else re.split(r'[:;(]|\s\d\.|\bhence\b', one[1])[0]
        found = say_short(text)
        if found:
            return found
    return say_short(bold[1]) if bold else ''


def say_short(text):
    """A sense's words as one or two short glosses, or nothing."""
    senses = [t.strip().rstrip('.:;').strip() for t in re.split(r'[,;]', text)]
    senses = [t for t in senses if t and not LEAD.match(t) and not NOTE.search(t)
              and not re.search(r'[\u0370-\u03ff\u1f00-\u1fff]', t)]
    if not senses or not re.match(r'^[a-z]', senses[0]) or HEADING.match(senses[0]) \
            or any(PRONOUN.search(t) for t in senses):
        return ''
    first = next((t for t in senses if len(t.split()) <= 4), None) or short(senses[0])
    if not first:
        return ''
    rest = [t for t in senses if t != first and len(t.split()) <= 4]
    return first if not rest or len((first + ' ' + rest[0]).split()) > 5 else first + ', ' + rest[0]


# A sense's lead-in, not a sense ("primarily", "in military sense", "then generally", "hence").
LEAD = re.compile(r'^(primarily|prop\.?|properly|in |then\b|generally|hence|esp\.?|metaph|lit\.?|absol|c\.|w\.|'
                  r'objectively|subjectively|trans\.?$|intrans\.?$|pass\.?$|mid\.?$|act\.?$)', re.I)
# A grammar note or cross-reference, not a sense ("causal, with accusative", "righteous, as above", "cl").
NOTE = re.compile(r'^(causal|cl\b|most\b|freq|usually|chiefly|of\b|sc\b|trans\b|intrans\b|in-trans|seq\b|as\b|like\b|\()|\bas above\b|\bLat\b|\betc\b|'
                  r'\b(accusative|genitive|dative|infinitive|participle)\b', re.I)
HEADING = re.compile(r'^(of|with|before|as|Part|I)\b')
PRONOUN = re.compile(r'\b(your|his|her|their|my|our|thy)\b')
CUTS = ('by', 'or', 'with', 'from', 'as', 'upon')


def short(sense):
    """A long sense cut where a phrase begins ("to sacrifice by slaying a victim" is "to sacrifice"),
    or nothing when it can't be cut cleanly ("that which is used for measuring")."""
    words = sense.split()
    if len(words) <= 4:
        return sense
    for i, w in enumerate(words[2:5], 2):
        if w in CUTS:
            return ' '.join(words[:i])
    return ''


def part(lexicon, form, gloss=''):
    key = fold(form)
    if gloss.startswith(ALPHA_MARK):  # what the lexicon says the ἀ- is
        return {'part': NEGATIVE.get(key, form), 'strong': None, 'gloss': gloss[1:]}
    if key in PREFIXES:
        shown, strong = PREPOSITIONS.get(key, (form.rstrip('-'), None))
        return {'part': shown, 'strong': lexicon.present(strong), 'gloss': PREFIXES[key]}
    strong = lexicon.find(form)
    if strong and gloss and not set(re.findall(r'[a-z]+', gloss)) & set(re.findall(r'[a-z]+', (lexicon.entries[strong].get('gloss') or '').lower())):
        strong = None  # the derivation's own gloss names another word spelled alike (δοκός "opinion", not "a beam")
    shown = form.rstrip('-')
    lemma = (lexicon.entries[strong].get('lemma') or '').split(',')[0].strip() if strong else ''
    if lemma and fold(lemma) == fold(shown):  # split from a headword without its breathing ("συν-οδεύω")
        shown = lemma
    if not gloss and strong:
        entry = lexicon.entries[strong]
        gloss = own_sense(entry.get('definition') or '') or (entry.get('gloss') or '').split(': ')[0]
    return {'part': shown, 'strong': strong, 'gloss': gloss}


def privative(lemma, named):
    """Whether a word is ἀ- put on the word its derivation names: ἄδικος from δίκη, ἄφρων from φρήν
    (its next two letters the named word's first two; the named word starting with a consonant)."""
    w, n = fold(lemma.split(',')[0]), fold(named)
    return len(w) > 3 and len(n) > 2 and w[0] == 'α' and n[0] not in 'αεηιουω' and w[1:3] == n[:2]


def has_prefix(word, prefix):
    """Whether a word already begins with a prefix, its last vowel elided or not (ἀνίστημι has ἀνά)."""
    w, p = fold(word), fold(prefix)
    return w.startswith(p) or (len(p) > 1 and p[-1] in 'αειο' and w.startswith(p[:-1]))


def same_word(head, lemma):
    """Whether an entry's headword and its lemma are one word, perhaps in two forms (ὑποκρίνομαι and
    ὑποκρίνω, συν-ζάω and συζάω): mostly the same letters. A headword that isn't Greek (an entry
    opening with its gloss, "**to say**") says nothing either way."""
    head = head.strip().replace('-', '')
    if not head or not all(is_greek(t) for t in head.split()):
        return True
    return difflib.SequenceMatcher(None, fold(head), fold(lemma)).ratio() >= 0.6


def step_of(lexicon, strong):
    """The word's first step: [part] for one word it comes from, [part, part, …] for its parts."""
    entry = lexicon.entries.get(strong)
    if not entry:
        return None
    # An entry whose text is another word's (G0062 ἀγράμματος holds ἀγραυλέω's) says nothing of this one.
    head = HEADWORD.match(entry.get('definition') or '')
    if head and not same_word(head[1].split(',')[0].split('(')[0].replace('-', ''), (entry.get('lemma') or '').split(',')[0]):
        return None
    text = derivation(entry.get('definition') or '')
    found = parse_derivation(text) if text else None
    if found and len(found) > 1 and not found[0][1].startswith(ALPHA_MARK) and fold(found[0][0]) not in PREFIXES:
        # "(φυτόν, a plant, φύω)": φύω is where φυτόν comes from (φυτόν's own entry says so), not a
        # second part; it comes back as the next step.
        # Its own entry may say so; else a later word opening with its letters is its source.
        source = lexicon.find(found[0][0])
        named = parse_derivation(derivation(lexicon.entries[source].get('definition') or '') or '') if source else None
        if (named and any(spelled(f) == spelled(later) for f, _ in named for later, _ in found[1:])) \
                or any(fold(later)[:2] == fold(found[0][0])[:2] for later, _ in found[1:]):
            found = found[:1]
    head = headword_parts(entry.get('definition') or '')
    if not head and found and len(found) == 1 and privative(entry.get('lemma') or '', found[0][0]):
        # "ἄδικος (δίκη)": an ἀ- the derivation leaves unsaid, the rest of the word being the word named.
        head = [('ἀ-', ALPHA_MARK + 'not')]
    if head and found and len(found) == 1 and fold(found[0][0]) not in PREFIXES \
            and not has_prefix(found[0][0], head[0][0]):
        # "**ἀ-λάλητος**" with "(λαλέω)": the headword's prefix and the word it names.
        found = [head[0], found[0]]
    elif not found:
        found = head
    if not found and text is None:
        adjective = lexicon.adjective_of(strong)
        if adjective:
            found = [(lexicon.entries[adjective]['lemma'].split(',')[0].strip(), '')]
    if not found:
        return None
    parts = [part(lexicon, form, gloss) for form, gloss in found]
    if len(parts) == 1 and parts[0]['strong'] in (strong, strong[:5]):
        return None
    # A part with nothing to say in English (a variant spelling, a word outside the NT's lexicon)
    # would teach nothing: the step goes rather than show bare Greek.
    if any(not p['gloss'] for p in parts):
        return None
    if len(parts) == 1 and fold(parts[0]['part']) in PREFIXES:
        return None  # a prefix alone ("κατά, causative, …"): the word it was put on is missing
    return parts


def word_parts(entries, uses=None):
    """{strong: [step, …]} for every Greek entry with parts: one or two steps, as `step_of` says.
    `uses` (strong → times in the NT) settles words spelled alike."""
    lexicon = Lexicon(entries, uses)
    out = {}
    for strong in lexicon.entries:
        first = step_of(lexicon, strong)
        if not first:
            continue
        steps = [first]
        if len(first) == 1 and first[0]['strong']:
            nxt = step_of(lexicon, first[0]['strong'])
            if nxt and all(p['strong'] != strong for p in nxt):
                steps.append(nxt)
        out[strong] = steps
    return out


def checked(path=CHECKED):
    """The checked verdicts: {strong: (verdict, reason, source)}. A bad line is an error, not skipped."""
    if not Path(path).exists():
        return {}
    rows = json.loads(Path(path).read_text(encoding='utf-8'))['words']
    out = {}
    for row in rows:
        if row['verdict'] not in VERDICTS or not row['reason'].strip() or not row['source'].strip():
            raise ValueError(f'Bad checked verdict for {row.get("strong")}')
        out[row['strong']] = (row['verdict'], row['reason'].strip(), row['source'].strip())
    return out


SCHEMA = '''
    CREATE TABLE word_parts(strong TEXT, step INTEGER, ord INTEGER, part TEXT, part_strong TEXT, gloss TEXT);
    CREATE INDEX word_parts_strong ON word_parts(strong);
    CREATE TABLE word_parts_checked(strong TEXT PRIMARY KEY, verdict TEXT, reason TEXT, source TEXT);'''


def write(db, entries, path=CHECKED, uses=None):
    """Adds both tables to an open word-study database. A verdict is kept only for a word shown with
    parts (a tag with no row would say nothing); the others are counted in 'unshown', which the
    loader prints, since on the real lexicon each is a line of the list to fix."""
    parts = word_parts(entries, uses)
    verdicts = checked(path)
    unshown = sorted(s for s in verdicts if s not in parts)
    verdicts = {s: v for s, v in verdicts.items() if s in parts}
    db.executescript(SCHEMA)
    db.executemany('INSERT INTO word_parts VALUES(?,?,?,?,?,?)',
                   ((s, i, j, p['part'], p['strong'], p['gloss'])
                    for s, steps in parts.items() for i, step in enumerate(steps) for j, p in enumerate(step)))
    db.executemany('INSERT INTO word_parts_checked VALUES(?,?,?,?)', ((s, *v) for s, v in verdicts.items()))
    return {'parts': len(parts), 'checked': len(verdicts), 'unshown': unshown}
