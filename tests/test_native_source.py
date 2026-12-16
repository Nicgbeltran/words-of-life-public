import bisect
import re
import unittest
from pathlib import Path

SOURCES = Path(__file__).parent.parent / 'native/WordsOfLife'


class N3MigrationSourceTests(unittest.TestCase):
    def test_leaf_note_lookups_resolve_only_copies_of_the_requested_uid(self):
        source = (SOURCES/'Model/StudyActions.swift').read_text()
        lookup = source.split('func note(_ uid: String)', 1)[1].split('func mark(', 1)[0]
        self.assertIn('NoteRows.resolved(try noteRows(uid))', lookup)
        self.assertNotIn('fetch(Note.self', lookup)

    def test_launch_holds_leaf_work_until_the_first_reader(self):
        app = (SOURCES/'WordsOfLifeApp.swift').read_text()
        self.assertTrue('model.defersLeafStartup = true' in app, 'Launch must hold N3 work before watchSync')
        self.assertLess(app.index('model.defersLeafStartup = true'), app.index('model.watchSync()'))
        self.assertIn('await model.finishLeafStartup()', app)
        session = (SOURCES/'Model/LeafSession.swift').read_text()
        startup = session.split('func finishLeafStartup()', 1)[1].split('func leafBlocks(', 1)[0]
        self.assertLess(startup.index('Task.sleep'), startup.index('.index('))
        self.assertLess(startup.index('.index('), startup.index('defersLeafStartup = false'))
        # The gate (2026-10-31): leaves and their mention badges held back from the first layout
        # built the chapter a second time just after launch (0.6-1 s of the iPad's main thread).
        # Only the move waits; ending the wait redraws nothing, and nothing observes the flag.
        self.assertNotIn('writingRevision', startup)
        # The real-study trial (2026-11-01): a cancelled window task, or a launch with no window,
        # must still start the move. Nothing returns before the wait ends, and a timer and the
        # lifecycle maintenance end it when no window does.
        finish = startup.split(' async {', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('catch { return }', finish)
        self.assertNotIn('Task.isCancelled', finish)
        self.assertIn('endLeafDeferral()', finish)
        self.assertIn('model.endLeafDeferralIfDue()', app)
        self.assertLess(app.index('model.defersLeafStartup = true'), app.index('model.endLeafDeferralIfDue()'))
        lifecycle = (SOURCES/'Model/PrayerLifecycle.swift').read_text().split('func lifecycleMaintenance(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('endLeafDeferralIfDue(at: date)', lifecycle)
        self.assertNotIn('defersLeafStartup', session.split('func leafBlocks(', 1)[1].split('\n    }\n', 1)[0])
        model = (SOURCES/'App/AppModel.swift').read_text()
        self.assertNotIn('defersLeafStartup', model.split('func textInputs(', 1)[1].split('func take(', 1)[0])
        self.assertIn('@ObservationIgnored var defersLeafStartup', model)
        # Nor is the chapter built for the window's first, widthless pass (rooms follow the width),
        # nor laid out whole after every text view update for the Pencil's yes/no.
        reader = (SOURCES/'Views/ReaderView.swift').read_text().split('private func page(beside:', 1)[1].split('private var glossKey', 1)[0]
        self.assertIn('if pageHasWidth || geometry.size.width > 2 * Self.side {', reader)
        touches = (SOURCES/'Views/ScriptureInkView.swift').read_text().split('func takeTouches(in view: UITextView)', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('targets()', touches)
        self.assertIn('writing?.hasTargets', touches)

    def test_background_move_filters_handwriting_in_bulk_and_yields_before_capture(self):
        source = (SOURCES/'Model/LeafMigration.swift').read_text().split('func moveLeavesInBackground(', 1)[1]
        self.assertIn('let handwritten = Set(', source)
        self.assertIn('handwritten.contains($0.uid)', source)
        loop = source.split('for uid in uids {', 1)[1]
        self.assertLess(loop.index('await Task.yield()'), loop.index('actions.leafInput('))

    def test_the_selection_menu_keeps_mains_first_page_and_puts_new_leaf_last(self):
        # The edit menu pages on iOS: Greek Under (decision 121), Make Room and Cross References
        # (decision 105) and the word study stay on its first page as on main; New Leaf After
        # comes last (gate 2026-11-01: an earlier slot pushed Make Room, then Hebrew, off it).
        source = (SOURCES/'Views/ReaderView.swift').read_text()
        menu = source.split('wordMenu: {', 1)[1].split('},', 1)[0]
        order = ['historyVerseMenu', 'greekUnderMenu', 'roomMenu', 'crossReferenceMenu', 'wordMenu', 'clauseMenu', 'leafMenu']
        positions = [menu.index('model.' + name + '(') for name in order]
        self.assertEqual(positions, sorted(positions))

    def test_migration_uses_only_deterministic_single_element_drops(self):
        source = (SOURCES/'Model/LeafMigration.swift').read_text()
        self.assertIn('for element in step.removed.sorted()', source)
        self.assertIn('["leaf-drop", note.uid, step.uid, element]', source)
        for retired in ('RemovalBatch', 'dropBatchUID', 'removalBatches', 'refineRemovals', 'leaf-drop-regroup'):
            self.assertNotIn(retired, source)

    def test_completed_move_precedes_hold_and_coverage_checks(self):
        source = (SOURCES/'Model/LeafMigration.swift').read_text()
        read = source.split('func noteHandwritingMoved',1)[1].split('func moveNoteHandwriting',1)[0]
        self.assertIn('leafMoveCompleted',read)
        self.assertLess(read.index('leafMoveCompleted'), read.index('replay.covers'))
        self.assertIn('"leaf-moved/"',source)
        self.assertNotIn('LeafMigration.replay(',read)

    def test_legacy_copy_proof_is_retained_without_read_time_replay(self):
        source = (SOURCES/'Model/LeafMigration.swift').read_text()
        self.assertIn('fetch(WorkInProgress.self)', source)
        self.assertIn('"leaf-copy-proof"', source)
        self.assertIn('var elementsByDrawing:', source)
        read = source.split('func noteHandwritingMoved', 1)[1].split('func moveNoteHandwriting', 1)[0]
        self.assertNotIn('LeafMigration.replay(', read)

    def test_completed_leaf_redirect_keeps_legacy_separate_and_waits_for_stored_baseline(self):
        entry=(SOURCES/'Model/LeafEntry.swift').read_text().split('func redirectMovedDrawing()',1)[1].split('func saveLeafAsNewNote',1)[0]
        self.assertIn('guard let root =',entry)
        self.assertIn('request.legacyOnly = true',entry)
        self.assertIn('guard let stored = actions.drawing(replacing)',entry)
        self.assertNotIn('moveLeavesInBackground()',entry)
        self.assertIn('return false',entry)
        source=(SOURCES/'App/AppModel.swift').read_text()
        self.assertEqual(source.count('guard redirectMovedDrawing() else { return false }'),2)

    def test_live_leaf_removals_share_one_row_per_replacement_owner(self):
        source = (SOURCES/'Model/WritingLeaves.swift').read_text()
        self.assertIn('appendLeafRemovals', source)
        self.assertIn('let remaining = Set(removal.elementIDs).subtracting(ids)', source)


class N3DataSafetyFixSourceTests(unittest.TestCase):
    def test_redirect_baseline_comes_from_the_stored_drawing(self):
        source = (SOURCES / 'Model/LeafEntry.swift').read_text().split('func redirectMovedDrawing()', 1)[1].split('func saveLeafAsNewNote', 1)[0]
        self.assertIn('actions.drawing(replacing)', source)
        self.assertNotIn('LeafMigration.elements(initial', source)

    def test_canonical_exclusion_requires_copy_evidence(self):
        source = (SOURCES / 'Model/WritingPieces.swift').read_text()
        self.assertIn('copiedIDs', source)
        self.assertNotIn('for p in ordered + ancestrySources where p.migratedLeaf', source)
        migration = (SOURCES / 'Model/LeafMigration.swift').read_text()
        self.assertIn('copiedLeafElements', migration)

    def test_failed_leaf_backup_cleans_its_own_target(self):
        source = (SOURCES / 'Model/Store.swift').read_text().split('static func copyBeforeLeaves(', 1)[1].split('static func n2Marker', 1)[0]
        self.assertIn('defer', source)
        self.assertIn('removeItem(at: target)', source)

    def test_unreadable_geometry_is_kept_in_the_archive(self):
        source = (SOURCES / 'Model/StudyExport.swift').read_text()
        self.assertNotIn("A copied leaf's page space cannot be read; the previous archive is kept", source)
        archive = (SOURCES / 'Model/WritingArchive.swift').read_text()
        self.assertIn('page_geometry_raw', archive)

# `x?.y = f(x)` and `x?.y.append(f(x))` start changing `x` before the right-hand side runs, so
# reading `x` there is a simultaneous access, which Swift stops with a crash. The native app quit
# that way while a note was typed (2026-10-04, NotesPane's editor binding). Build the new value
# first (`guard var e = x …; e.y = f(e); x = e`), as AppModel.editorText does.
OPTIONAL_CHANGE = re.compile(
    r'(?P<root>(?<![\w.$])[A-Za-z_][\w.]*)\?\.[\w.?]*?'
    r'(?:\s*[-+*/]?=(?!=)\s*(?P<value>.+)'
    r'|\.(?:append|insert|remove\w*|merge|formUnion|sort|replace\w*)\((?P<args>.*)\))')


def conflicting_changes(line):
    """The root a line changes through `?.` while also reading it, or None."""
    code = line.split('//', 1)[0]
    for m in OPTIONAL_CHANGE.finditer(code):
        rest = m.group('value') or m.group('args') or ''
        if re.search(r'(?<![\w.$])' + re.escape(m.group('root')) + r'(?!\w)', rest):
            return m.group('root')
    return None


# A text view made with `init(usingTextLayoutManager:)` starts without Swift's property initial
# values (on iOS that initializer skips them): each stored value is zero bytes until something sets
# it, a lazy value's store included. Zero bytes are nil only for an Optional closure or class
# reference. For a number, a Bool or a struct they're a value: `var measure: CGFloat?` reads 0, not
# nil, and `lazy var count = 5` reads 0 (checked with swiftc, 2026-10-12). A `let` given a value
# never has it, and a closure, array or string given a default is no value at all, a crash at first
# use (the reader's ink layer, 2026-10-06; the note editor's, 2026-10-09). So in such a class each
# stored value is a zero (false, 0, .zero), an Optional closure or class reference (no default, or
# nil), a lazy class instance, or set in the class's `startClean()`, which the code making the view
# calls on the next line. A class with a `startClean()` sets every stored `var` there, so a value
# added later isn't missed (2026-10-12, ChapterText's QuotingTextView).
MADE_WITHOUT_DEFAULTS = re.compile(r'(?:\blet\s+(?P<variable>\w+)\s*=\s*)?\b(?P<name>[A-Z]\w*)\(usingTextLayoutManager:')
DECLARATION = re.compile(
    r'^\s*(?P<mods>(?:(?:@\w+|private|fileprivate|internal|public|open|final|weak|unowned|lazy|static|class|override)'
    r'(?:\(set\))?\s+)*)(?P<kind>let|var)\s+(?P<name>\w+)(?P<rest>.*)$')
ZERO = re.compile(r'false|0|0\.0|(?:\w+)?\.zero')
CLOSURE = re.compile(r'(?:@\w+\s+)*\(.*\)\s*(?:async\s+)?(?:throws\s+)?->.+')
# Framework classes these views keep (PlatformColor is NSColor or UIColor). Classes only: an Optional
# struct's zero bytes are a value, not nil.
FRAMEWORK_CLASSES = {'NSObject', 'NSView', 'UIView', 'NSColor', 'UIColor', 'PlatformColor', 'NSPasteboard', 'UIPasteboard'}
STARTS_RIGHT = ('Start every stored value right: a zero (false, 0, .zero) for a number, Bool or struct; an Optional '
                'closure or class reference; a lazy class instance; anything else, and every var of a class that has '
                'one, set in its startClean() (QuotingTextView). Not an Optional number: its zero bytes are 0, not nil.')


def code_of(line):
    return line.split('//', 1)[0]


def members(lines, start):
    """(index, code) of each line directly inside the braces opened at line `start`."""
    depth, opened = 0, False
    for number in range(start, len(lines)):
        code = code_of(lines[number])
        if depth == 1:
            yield number, code
        depth += code.count('{') - code.count('}')
        opened = opened or depth > 0
        if opened and depth <= 0:
            return


def stored_values(lines, start):
    """(index, name, let or var, modifiers, type, default or None) of each stored value the class at
    line `start` declares for its instances (not static ones, overrides or computed ones)."""
    for number, code in members(lines, start):
        m = DECLARATION.match(code)
        if not m or re.search(r'\b(?:static|class|override)\b', m['mods']):
            continue
        rest = m['rest']
        brace, equals = rest.find('{'), rest.find('=')
        if equals >= 0 and (brace < 0 or equals < brace):
            spelled, value = rest[:equals], rest[equals + 1:].strip()
            if not value.startswith('{'):
                value = value.split('{', 1)[0].strip()  # `= 0 {` before its didSet
        else:
            spelled, value = rest if brace < 0 else rest[:brace], None
            following = code_of(lines[number + 1]) if number + 1 < len(lines) else ''
            if brace >= 0 and not re.match(r'\s*(?:didSet|willSet)\b', rest[brace + 1:] + ' ' + following):
                continue  # computed
        yield number, m['name'], m['kind'], m['mods'], spelled.strip().lstrip(':').strip(), value


def nil_in_zero_bytes(spelled, mods, references):
    """Whether an Optional spelled so is nil in zero bytes, as only a closure's or a class reference's is."""
    if re.search(r'\b(?:weak|unowned)\b', mods):
        return True
    if not spelled.endswith(('?', '!')):
        return False
    wrapped = spelled[:-1].strip()
    if wrapped.startswith('(') and wrapped.endswith(')'):
        wrapped = wrapped[1:-1].strip()
    return bool(CLOSURE.fullmatch(wrapped)) or wrapped in references


def starts_right(value_entry, references):
    """Whether a stored value's zero bytes are the value it should start with."""
    _, _, _, mods, spelled, value = value_entry
    if re.search(r'\blazy\b', mods):  # its store is an Optional of its type
        made = re.fullmatch(r'([A-Z]\w*)(?:\(.*\)|\.\w+)', value or '')
        return (spelled or (made and made[1])) in references
    if value is None or value == 'nil':
        return nil_in_zero_bytes(spelled, mods, references)
    return not value.startswith('{') and bool(ZERO.fullmatch(value))


def started_clean(lines, start):
    """The names the class at line `start` sets in its `startClean()`, or None when it has none."""
    for number, code in members(lines, start):
        if re.search(r'\bfunc\s+startClean\s*\(\s*\)', code):
            return {m[1] for _, line in members(lines, number)
                    for m in [re.match(r'\s*(?:self\.)?(\w+)\s*=(?!=)', line)] if m}
    return None


def skipped_in(lines, start, references):
    """Line numbers of the stored values of the class at line `start` that wouldn't start right."""
    clean = started_clean(lines, start)
    found = []
    for value_entry in stored_values(lines, start):
        number, name, kind, mods = value_entry[:4]
        if clean is not None and kind == 'var' and not re.search(r'\blazy\b', mods):
            right = name in clean
        else:
            right = starts_right(value_entry, references) or (clean is not None and name in clean)
        if not right:
            found.append(number + 1)
    return found


def class_starts(lines, name):
    return [n for n, line in enumerate(lines) if re.search(r'\bclass\s+' + re.escape(name) + r'\b', code_of(line))]


def classes_declared(texts):
    """The app's own classes, and the framework's these views keep."""
    return FRAMEWORK_CLASSES | {name for text in texts for line in text.splitlines()
                                for name in re.findall(r'\b(?:class|actor)\s+([A-Z]\w*)', code_of(line))}


def defaults_skipped(source, name, references=None):
    """Line numbers, in `source`, of stored values a `class name` made without initial values would get wrong."""
    lines = source.splitlines()
    references = classes_declared([source]) if references is None else references
    return [number for start in class_starts(lines, name) for number in skipped_in(lines, start, references)]


def configuration(lines, number):
    """The branch of each `#if` open at line `number` it's in, as {line of the #if: branch}."""
    branches = []
    for index, line in enumerate(lines[:number]):
        directive = line.strip()
        if directive.startswith('#if'):
            branches.append([index, 0])
        elif directive.startswith('#else') and branches:  # #else and #elseif
            branches[-1][1] += 1
        elif directive.startswith('#endif') and branches:
            branches.pop()
    return dict(map(tuple, branches))


def made_without_defaults(files):
    """(path, index, variable or None, path of its class, the class's line) for each view made with
    `init(usingTextLayoutManager:)`: the class of that name compiled with it (the Mac's QuotingTextView
    is made with `init(frame:)`, which runs initial values, and isn't the iPad's)."""
    for path, text in files.items():
        lines = text.splitlines()
        for number, line in enumerate(lines):
            for m in MADE_WITHOUT_DEFAULTS.finditer(code_of(line)):
                where = configuration(lines, number)
                for other, other_text in files.items():
                    other_lines = other_text.splitlines()
                    for start in class_starts(other_lines, m['name']):
                        there = configuration(other_lines, start)
                        if other != path or all(where[k] == there[k] for k in where.keys() & there.keys()):
                            yield path, number, m['variable'], other, start


def unclean_starts(files):
    """(path, line number) of each view whose class has a `startClean()` that isn't called on the line
    after the one making it, before anything else touches the view."""
    found = []
    for path, number, variable, other, start in made_without_defaults(files):
        if started_clean(files[other].splitlines(), start) is None:
            continue
        lines = files[path].splitlines()
        following = next((code_of(line).strip() for line in lines[number + 1:] if code_of(line).strip()), '')
        if not variable or following != f'{variable}.startClean()':
            found.append((path, number + 1))
    return found


# A SwiftData predicate or sort on a generic type's protocol requirement (`#Predicate<T> { $0.uid … }`
# in `func f<T: SomeProtocol>`) names the protocol's getter once Release specializes the generic, and
# SwiftData stops the app: "Couldn't find \PrayerReminderPolicy.<computed …>". 0.69.0 (74) quit at
# every launch that way on 2026-10-13 (PrayerSchemaAPI.prayerVersions); Debug builds and tests passed.
# Fetch the type and filter in memory, or write the predicate on the concrete model type.
GENERIC_PARAMETER = re.compile(r'<\s*([A-Z]\w*)\s*:\s*[A-Z]')


def generic_queries(text):
    """`#Predicate<T>` / `SortDescriptor(\\T.…)` lines where T is a generic parameter in the file."""
    names = set(GENERIC_PARAMETER.findall(text))
    hits = []
    for number, line in enumerate(text.splitlines(), 1):
        code = line.split('//', 1)[0]
        for name in names:
            if re.search(r'#Predicate<\s*' + name + r'\s*>', code) or re.search(r'SortDescriptor\(\s*\\' + name + r'\.', code):
                hits.append((number, name))
    return hits


# The guards below read Swift a little more closely than a line at a time: comments and string
# literals are blanked (a brace or a word in them isn't code; offsets and line numbers stay as they
# were), and each bracket knows where it closes.
SWIFT_NOISE = re.compile(r'"""[\s\S]*?"""|#+"[^\n]*?"#+|#+/[^\n]*?/#+|"(?:\\.|[^"\\\n])*"|//[^\n]*|/\*[\s\S]*?\*/')
TYPE_DECLARATION = re.compile(r'\b(struct|class|enum|extension|actor)\s+([A-Za-z_][\w.]*)[^{;=]*\{')
KEYWORDS = {'func', 'var', 'let', 'init', 'subscript', 'override', 'final', 'private', 'fileprivate', 'public', 'static'}


class Swift:
    """One Swift file as code: `code` is its text with comments and strings blanked."""
    _read = {}

    @classmethod
    def of(cls, text):
        if text not in cls._read:
            cls._read[text] = cls(text)
        return cls._read[text]

    def __init__(self, text):
        self.text = text
        self.lines = text.split('\n')
        self.code = SWIFT_NOISE.sub(lambda m: '\n'.join(' ' * len(part) for part in m.group().split('\n')), text)
        self.closing, self.opening, self.marks, stack = {}, {}, [], []
        for m in re.finditer(r'[{}()\[\]]', self.code):
            i = m.start()
            self.marks.append(i)
            if m.group() in '{([':
                stack.append(i)
            elif stack:
                o = stack.pop()
                self.closing[o], self.opening[i] = i, o
        self.newlines = [m.start() for m in re.finditer('\n', self.code)]
        self._types = None

    def line(self, i):
        """The line number (from 1) of offset i."""
        return bisect.bisect_left(self.newlines, i) + 1

    def text_line(self, i):
        return self.lines[self.line(i) - 1]

    def enclosing(self, i, since=0):
        """Offsets of the brackets open around offset i, innermost first, back to offset `since`."""
        found, k = [], bisect.bisect_left(self.marks, i) - 1
        while k >= 0 and self.marks[k] >= since:
            j = self.marks[k]
            if j in self.opening:  # a closed pair before i: skip it whole
                k = bisect.bisect_left(self.marks, self.opening[j]) - 1
                continue
            if self.code[j] in '{([':
                found.append(j)
            k -= 1
        return found

    def head(self, o):
        """What a `{` at o follows, back to the brace or semicolon before it (`var body: some View `)."""
        start = max(self.code.rfind('{', 0, o), self.code.rfind('}', 0, o), self.code.rfind(';', 0, o)) + 1
        return self.code[start:o]

    def callee(self, o):
        """The name a `(` at o calls (`.frame`, `TodayPage`, `max`), or ''."""
        m = re.search(r'(\.?[A-Za-z_]\w*)\s*$', self.code[max(0, o - 80):o])
        return m.group(1) if m else ''

    def body(self, start):
        """(open, close) of the first {…} at or after `start`."""
        o = self.code.find('{', start)
        return (o, self.closing[o]) if o in self.closing else None

    def closures_after(self, close):
        """The trailing closures, labelled or not, after a call's `)` at `close`."""
        found, k = [], close + 1
        while (m := re.compile(r'[ \t]*(?:\w+[ \t]*:[ \t]*)?\{').match(self.code, k)) and m.end() - 1 in self.closing:
            o = m.end() - 1
            found.append((o, self.closing[o]))
            k = self.closing[o] + 1
        return found

    def braces_in(self, start, end):
        """The outermost {…} pairs between start and end."""
        found, k = [], start
        while (k := self.code.find('{', k, end)) >= 0 and k in self.closing:
            found.append((k, self.closing[k]))
            k = self.closing[k] + 1
        return found

    def types(self):
        """(kind, name, open, close) of each type and extension declared in the file."""
        if self._types is None:
            self._types = []
            for m in TYPE_DECLARATION.finditer(self.code):
                o = m.end() - 1
                if m.group(2) not in KEYWORDS and o in self.closing:
                    self._types.append((m.group(1), m.group(2), o, self.closing[o]))
        return self._types

    def own(self, region):
        """Whether an offset is in the type at `region`, not in a type nested in it."""
        o, c = region
        nested = [(a, b) for _, _, a, b in self.types() if o < a < c]
        return lambda p: o < p < c and not any(a < p < b for a, b in nested)

    def chain(self, i):
        """(start, base, modifiers) of the expression a modifier at offset i (its `.`) is applied to:
        the view it starts from and the modifiers before i, closures' insides left out."""
        code, lines, line, j = self.code, [], [], i - 1
        while j >= 0:
            ch = code[j]
            if j in self.opening:  # a bracket closed before i: kept whole, a closure's inside left out
                o = self.opening[j]
                line.append('{}' if ch == '}' else code[o:j + 1])
                j = o - 1
                continue
            if ch in '{([':  # the block or the call the expression is in
                break
            if ch == '\n':
                text = ''.join(reversed(line)).strip()
                if text and not text.startswith(('.', '#')):
                    return j + 1, text, '\n'.join(reversed(lines))
                lines.append(text)
                line = []
            else:
                line.append(ch)
            j -= 1
        return j + 1, ''.join(reversed(line)).strip(), '\n'.join(reversed(lines))


def parsed(files, *words):
    """(path, Swift) for each file whose text has one of `words` (the others aren't read), each read once a run."""
    return [(path, Swift.of(text)) for path, text in files.items() if any(word in text for word in words)]


def assignments(code, start, end, names):
    """(name, offset, right-hand side) of each `name =` (or `self.name +=`) between start and end."""
    for m in re.compile(r'(?<![\w.$])(?:self\.)?(\w+)\s*[-+*/]?=(?!=)([^\n;]*)').finditer(code, start, end):
        if m.group(1) in names:
            yield m.group(1), m.start(1), m.group(2)


def waived(sw, offsets, word):
    """Whether a line at one of the offsets says why the rule doesn't apply (`// offered-space: …`)."""
    return any(re.search(r'//\s*' + word + r':\s*\S', sw.text_line(i)) for i in offsets)


# A view chose its layout from a size it measured of itself, and each choice changed what it
# measured: SwiftUI's layout went round forever and the iPad stopped answering. The drawing box
# chose its toolbar from its own measured width (0.66.1; it flipped between 721 and 899 points when
# its window was resized, fixed in 2fcc548), and Today chose one or two columns from its scroll
# view's measured width (0.66.4, fixed in 22d2cae). The check is a heuristic: in one view, a @State
# written from a measurement of content (an onGeometryChange without a flexible frame before it, a
# GeometryReader in a background or overlay, a size preference read with onPreferenceChange) and
# read where the view's layout is chosen (an if, a switch or a ternary's condition, a frame or
# padding, a view's initializer), in the body or a view-building property or function, not in an
# action. A measurement is of the space offered when a `.frame(minWidth: 0, maxWidth: .infinity)`
# (the same for a height) comes before it in its chain, or the chain starts from a GeometryReader or
# a NavigationSplitView; a ScrollView's content is as long as it is along the scroll, whatever the
# scroll view's frame, so only reads inside the scroll view count for it. Proved on 2fcc548^
# (DrawingSheet.boxWidth) and 22d2cae^ (TodayView.width), each passing at its fix. Run over every
# version of every file in Git, it finds those two, four more that were fixed later as real bugs
# (ReaderView.pageWidth in bde02d9, ReaderView's and ReadingPane's room in badc0cd, TipCard.width in
# 72c8f4c), the two in MEASURED_LAYOUT_KNOWN, and nothing else (MemoryPage's focus preference is a
# Bool, which it sees when the PreferenceKey's file is read with it).
MEASURED_LAYOUT = ('Choose the layout from the space the parent offers, never from a size the view measured of itself: an '
                   'outer GeometryReader, a .frame(minWidth: 0, maxWidth: .infinity) before onGeometryChange (both bounds; '
                   'minHeight/maxHeight for a height), a Layout or ViewThatFits (DrawingSheet.layout, TodayView, ReaderView; '
                   'docs/ipad-reliability.md). If it is safe, say why on the line: // offered-space: <why>')
STATE = re.compile(r'@State\b[^\n]*?\bvar\s+(\w+)')
GREEDY = re.compile(r'(?:return\s+)?(?:GeometryReader|NavigationSplitView)\b')
FLEXIBLE = {'w': re.compile(r'\.frame\((?=[^()]*\bminWidth:\s*0(?:\.0)?\s*[,)])(?=[^()]*\bmaxWidth:\s*\.infinity\b)'),
            'h': re.compile(r'\.frame\((?=[^()]*\bminHeight:\s*0(?:\.0)?\s*[,)])(?=[^()]*\bmaxHeight:\s*\.infinity\b)')}
IN_BACKGROUND = re.compile(r'\.(?:background|overlay)\s*(?:\((?:[^()]|\([^()]*\))*\))?\s*[({]\s*$')
GEOMETRIC = re.compile(r'\bCG(?:Float|Size|Rect|Point)\b|\bDouble\b|\bFloat\b|\bAnchor\b|\bEdgeInsets\b|\.zero\b')
SIZING = {'.frame', '.padding', '.navigationSplitViewColumnWidth', '.aspectRatio', '.containerRelativeFrame'}
PLACING = {'.position', '.offset', '.scaleEffect', '.rotationEffect', '.opacity', '.shadow', '.blur', '.zIndex'}
NOT_A_VIEW = re.compile(r'CG[A-Z]|(?:Double|Float|Int|String|Angle|UnitPoint|Set|Array|Dictionary|Optional|Text)$')
ACTION = re.compile(r'(?:\.(?:on[A-Z]\w*|task|gesture|simultaneousGesture|highPriorityGesture)\b'
                    r'(?:\s*\((?:[^()]|\([^()]*\))*\))?|\b(?:action|perform)\s*:|\bButton\b(?:\s*\((?:[^()]|\([^()]*\))*\))?'
                    r'|\bwithAnimation\b(?:\s*\([^()]*\))?|\bDispatchQueue\.main\.\w+(?:\s*\([^()]*\))?'
                    r'|\bTask\b(?:\s*\([^()]*\))?)\s*$')
DECLARING = re.compile(r'\b(?:func|init|subscript)\b|\bvar\s+\w+\s*:')


def axes(measure):
    """'w', 'h' or 'wh': what a geometry closure reads."""
    w, h = bool(re.search(r'\bwidth\b', measure)), bool(re.search(r'\bheight\b', measure))
    return 'w' if w and not h else 'h' if h and not w else 'wh'


def preference_sizes(files):
    """{name: whether its value is a size} of each PreferenceKey declared."""
    sizes = {}
    for _, sw in parsed(files, 'PreferenceKey'):
        for kind, name, o, c in sw.types():
            if kind == 'struct' and re.search(r'\bPreferenceKey\b', sw.code[sw.code.rfind('\n', 0, o):o]):
                sizes[name] = bool(GEOMETRIC.search(sw.code[o:c].split('reduce', 1)[0]))
    return sizes


def measurements(sw, region, states, sizes):
    """(state, offset written, offsets to leave out, only reads inside this range or None) for each
    state of the view at `region` written from a measured size of content rather than the offer."""
    code, (o, c) = sw.code, region
    for m in re.compile(r'\.onGeometryChange\s*\(').finditer(code, o, c):
        close = sw.closing.get(m.end() - 1)
        if close is None:
            continue
        closures = sw.braces_in(m.end(), close) + sw.closures_after(close)
        if not closures:
            continue
        end = closures[-1][1]
        start, base, modifiers = sw.chain(m.start())
        measured = axes(code[closures[0][0]:closures[0][1]])
        if GREEDY.match(base) or all(FLEXIBLE[a].search(base + '\n' + modifiers) for a in measured):
            continue
        inside = None
        around = sw.enclosing(start, o)
        if around and code[around[0]] == '{':
            scroll = re.search(r'\bScrollView\s*(\((?:[^()]|\([^()]*\))*\))?\s*$', sw.head(around[0]))
            if scroll and measured == ('w' if '.horizontal' in (scroll.group(1) or '') else 'h'):
                inside = (around[0], sw.closing[around[0]])
        a, b = closures[-1] if len(closures) > 1 else closures[0]
        for name, at, _ in assignments(code, a, b, states):
            yield name, at, (m.start(), end), inside
    for m in re.compile(r'\.onPreferenceChange\s*\(\s*(\w+)\.self').finditer(code, o, c):
        if not sizes.get(m.group(1), True):
            continue  # not a size (a Bool for focus)
        paren = code.find('(', m.start())
        close = sw.closing.get(paren)
        if close is None:
            continue
        end = (sw.closures_after(close) or [(close, close)])[-1][1]
        for name, at, _ in assignments(code, paren, end, states):
            yield name, at, (m.start(), end), None
    for m in re.compile(r'\bGeometryReader\s*\{\s*(\w+)\s+in\b').finditer(code, o, c):
        if not IN_BACKGROUND.search(code[max(0, m.start() - 200):m.start()]) or not sw.body(m.start()):
            continue  # an outer GeometryReader reads the space offered
        a, b = sw.body(m.start())
        derived = {m.group(1)}
        for let in re.compile(r'\blet\s+(\w+)\s*(?::[^=\n]*)?=([^\n]*)').finditer(code, a, b):
            if re.search(r'\b(?:' + '|'.join(derived) + r')\b', let.group(2)):
                derived.add(let.group(1))
        for change in re.compile(r'\.onChange\s*\(\s*of:([^)]*)\)[^{]*\{\s*(?:(\w+)\s*,\s*)?(\w+)\s+in\b').finditer(code, a, b):
            if re.search(r'\b(?:' + '|'.join(derived) + r')\b', change.group(1)):
                derived.update(n for n in change.groups()[1:] if n)
        for name, at, value in assignments(code, a, b, states):
            if re.search(r'\b(?:' + '|'.join(derived) + r')\b', value):
                yield name, at, (m.start(), b), None


def builds_views(sw, at, since):
    """Whether offset `at` is in view-building code (a body, a `some View` property or function),
    not in an action (onTapGesture, onChange, a Button's action, a Task)."""
    for b in sw.enclosing(at, since):
        if sw.code[b] != '{':
            continue
        head = sw.head(b)
        if ACTION.search(head):
            return False
        if DECLARING.search(head):
            return 'View' in head
    return False


def chooses_layout(sw, at, since):
    """Whether a read at offset `at` picks views or sizes: an if, guard or switch condition, a
    ternary's condition, a frame or padding, or an argument a view is made with."""
    code = sw.code
    callees = []
    for b in sw.enclosing(at, since):
        if code[b] == '{':
            break
        callees.append(sw.callee(b))
    if any(c in PLACING for c in callees):
        return False  # moves what's drawn, not its size
    if any(c in SIZING or (c[:1].isupper() and not NOT_A_VIEW.search(c)) for c in callees):
        return True
    line = code[code.rfind('\n', 0, at) + 1:at]
    after = code[at:code.find('\n', at)]
    return bool(re.match(r'\s*\}?\s*(?:else\s+)?(?:if|guard|switch)\b[^{]*$', line) or re.search(r'\s\?\s', after))


def measured_layouts(files):
    """(path, view, state, line read, line measured) for each layout choice read from a measured size."""
    sizes = preference_sizes(files)
    found = []
    for path, sw in parsed(files, 'onGeometryChange', 'onPreferenceChange', 'GeometryReader'):
        code = sw.code
        for kind, view, o, c in sw.types():
            if kind != 'struct':
                continue
            own = sw.own((o, c))
            states = {m.group(1) for m in STATE.finditer(code, o, c) if own(m.start())}
            for state, written, measuring, inside in list(measurements(sw, (o, c), states, sizes)) if states else []:
                if not own(written):
                    continue
                names, left_out = {state}, [measuring]
                grew = True
                while grew:  # computed values and lets made from it (`wide`, `sideWidth`)
                    grew = False
                    pattern = re.compile(r'\b(?:' + '|'.join(names) + r')\b')
                    for d in re.compile(r'\bvar\s+(\w+)\s*:\s*([^={}\n]+?)\s*\{').finditer(code, o, c):
                        body = sw.body(d.end() - 1)
                        if d.group(1) not in names and own(d.start()) and 'View' not in d.group(2) and body \
                                and pattern.search(code, body[0], body[1]):
                            names.add(d.group(1)); left_out.append(body); grew = True
                    for d in re.compile(r'\blet\s+(\w+)\s*(?::[^=\n]*)?=([^\n]*)').finditer(code, o, c):
                        if d.group(1) not in names and own(d.start()) and pattern.search(d.group(2)):
                            names.add(d.group(1)); left_out.append((d.start(), d.end())); grew = True
                reads = []
                # Not a write, and not an argument's label (`.frame(width: 80)`).
                for r in re.compile(r'(?:(?<![\w$.])|(?<=self\.))(?:' + '|'.join(names) + r')\b(?!\s*[-+*/]?=(?!=)|:)').finditer(code, o, c):
                    at = r.start()
                    if not own(at) or any(a <= at <= b for a, b in left_out) or (inside and not inside[0] < at < inside[1]):
                        continue
                    if re.search(r'\b(?:var|let)\s+$', code[max(0, at - 12):at]):
                        continue
                    if builds_views(sw, at, o) and chooses_layout(sw, at, o):
                        reads.append(at)
                if reads and not waived(sw, [written] + reads, 'offered-space'):
                    found.append((path, view, state, sw.line(reads[0]), sw.line(written)))
    return found


# A tap on the middle of the selection bar's # (Add reference) opened the verse's note instead: on
# the iPad (iOS 26.5) a button whose content shape was a rounded rectangle took a touch on its
# middle line as a touch on the control about 24 points to its right, or on none (0.71.1, fixed in
# 06450dd: PillButtonStyle, RailChip and the Left-off card, two of them through `let shape =
# RoundedRectangle(…)` and `.contentShape(shape)`). Proved on 06450dd^ (Theme.swift, SidebarParts.swift,
# TodayPage.swift), passing at 06450dd; over every version in Git it finds only those three.
ROUNDED_SHAPE = re.compile(r'\bRoundedRectangle\b|\bUnevenRoundedRectangle\b|\.rect\s*\(\s*(?:cornerRadius|cornerRadii|cornerSize|'
                           r'topLeadingRadius|topTrailingRadius|bottomLeadingRadius|bottomTrailingRadius)\b|\.buttonBorder\b'
                           r'|\.roundedRectangle\b|\bContainerRelativeShape\b|\.containerRelative\b')
ROUNDED = ('A control\'s contentShape is Rectangle() or Capsule(), whatever its drawn corners: a rounded rectangle sent '
           'touches on its middle line to the control beside it (PillButtonStyle, docs/ipad-reliability.md)')


def rounded_content_shapes(files):
    """(path, line) of each contentShape given a rounded rectangle, directly or through a name."""
    found = []
    for path, sw in parsed(files, 'contentShape'):
        code = sw.code
        for m in re.finditer(r'\.contentShape\s*\(', code):
            close = sw.closing.get(m.end() - 1)
            if close is None:
                continue
            shape = code[m.end():close].strip()
            shape = re.sub(r'^\.(?:interaction|dragPreview|contextMenuPreview|hoverEffect|accessibility|focusEffect)\s*,\s*', '', shape)
            shape = re.sub(r'\s*,\s*eoFill:.*$', '', shape)
            if re.fullmatch(r'(?:self\.)?\w+', shape):  # a name: what its own type or block sets it to
                shape = shape_named(sw, shape.split('.')[-1], m.start(), local=not shape.startswith('self.')) or ''
            if ROUNDED_SHAPE.search(shape):
                found.append((path, sw.line(m.start())))
    return found


def shape_named(sw, name, at, local=True):
    """What a name used at offset `at` is set to: a let or var in a block around the use (the nearest
    before it), else a property of the type it's in (wherever it's declared), else None (a parameter)."""
    code = sw.code
    around = [(o, c) for _, _, o, c in sw.types() if o < at < c]
    o, c = around[-1] if around else (-1, len(code))
    own = sw.own((o, c)) if around else (lambda p: True)
    blocks = set(sw.enclosing(at, max(o, 0)))
    nearest = property_value = None
    for d in re.compile(r'\b(?:let|var)\s+' + re.escape(name) + r'\b\s*(?::[^=\n{]*)?(?:=|\{)\s*(?:return\s+)?([^\n]*)').finditer(code, max(o, 0), c):
        if not own(d.start()):
            continue
        inner = (sw.enclosing(d.start(), max(o, 0)) or [-1])[0]
        if inner == o:
            property_value = property_value or d.group(1)
        elif local and inner in blocks and d.start() < at:
            nearest = d.group(1)
    return nearest or property_value


# A PKCanvasView that was its own delegate recursed until the stack ran out, on the first stroke in
# a page canvas (lane 4 of Written on the Page, 0.77.0; fixed before it reached Git with a separate
# delegate object, WritingCanvas.Watcher). No commit has the bug, so the check is proved on a sample
# in test_the_canvas_delegate_check_catches_a_canvas_that_is_its_own_delegate.
OWN_DELEGATE = ('Never make a PKCanvasView its own delegate (a stack overflow on the first stroke): give it a separate '
                'delegate object, as WritingCanvas.Watcher and BibleInkCanvas.Watcher are')


def canvas_classes(files):
    """Names of the classes that are PKCanvasViews, through any subclass."""
    declared = [(m.group(1), m.group(2)) for text in files.values()  # a literal first, so it's quick
                for m in re.finditer(r'class\s+(\w+)\s*:\s*(?:\w+\.)?(\w+)', text) if not text[m.start() - 1:m.start()].isalnum()]
    names = {'PKCanvasView'}
    while (more := {name for name, parent in declared if parent in names} - names):
        names |= more
    return names - {'PKCanvasView'}


def self_delegating_canvases(files):
    """(path, line) of each canvas made its own delegate: `delegate = self` in a PKCanvasView
    subclass (not in a type nested in it), or `canvas.delegate = canvas` anywhere."""
    canvases = canvas_classes(files)
    found = []
    if canvases:
        for path, sw in parsed(files, *canvases):
            code = sw.code
            for kind, name, o, c in sw.types():
                if kind in ('class', 'extension') and name.split('.')[-1] in canvases:
                    own = sw.own((o, c))
                    for m in re.compile(r'(?<![\w.])(?:(?:self|super)\s*\.\s*)?delegate\s*=\s*self\b(?!\s*\.)').finditer(code, o, c):
                        if own(m.start()):
                            found.append((path, sw.line(m.start())))
    for path, text in files.items():
        for m in re.finditer(r'\.\s*delegate\s*=\s*(\w+)\b(?!\s*[.(])', text) if '.delegate' in text else []:  # a literal first: quick
            receiver = re.search(r'(?<![\w.])(\w+)\s*$', text[max(0, m.start() - 80):m.start()])
            if not receiver or receiver.group(1) != m.group(1) or m.group(1) == 'self':
                continue
            sw = Swift.of(text)  # in code, not a comment
            if sw.code[m.start():m.end()] == m.group() and is_canvas(sw, m.group(1), m.start(), canvases):
                found.append((path, sw.line(m.start())))
    return sorted(set(found))


def is_canvas(sw, name, at, canvases):
    """Whether `name`, at offset `at`, is known to be a PKCanvasView: from its nearest declaration before
    it (`let c = PKCanvasView(…)`, `let c: Ink`, `… as! Ink`, `let me = self` in a canvas class, a parameter)."""
    nearest = None
    for pattern in (r'\b(?:let|var)\s+NAME\s*:\s*(?:\w+\.)*(\w+)',
                    r'\b(?:let|var)\s+NAME\s*=[^\n]*?\bas[!?]?\s+(?:\w+\.)*(\w+)',
                    r'\b(?:let|var)\s+NAME\s*=\s*(?:\w+\.)*(\w+)\s*\(',
                    r'\b(?:let|var)\s+NAME\s*=\s*(self)\b',
                    r'[(,]\s*(?:\w+\s+)?NAME\s*:\s*(?:inout\s+)?(?:\w+\.)*(\w+)'):
        for m in re.compile(pattern.replace('NAME', re.escape(name))).finditer(sw.code, 0, at):
            if nearest is None or m.start() > nearest[0]:
                nearest = (m.start(), m.group(1))
    if nearest is None:
        return False
    kind = nearest[1]
    if kind == 'self':
        around = [type_name for kind_of, type_name, o, c in sw.types() if kind_of in ('class', 'extension') and o < nearest[0] < c]
        kind = around[-1].split('.')[-1] if around else ''
    return kind in canvases | {'PKCanvasView'}


# The app hung when the toolbar's Ink was tapped with the chapter holding the keyboard: turning
# selection off inside SwiftUI's updateUIView made the text view resign first responder, which
# asked SwiftUI's graph for the next responder in the middle of its update (AG::Graph::print_cycle;
# 2026-10-15, fixed in aa1d0a8 by doing it on the next main-queue turn). The change was in
# Coordinator.showInk, which updateUIView calls, so the check follows the update's calls to
# functions in the same file. Proved on aa1d0a8^ (ChapterText.swift: showInk's `view.isSelectable = !active`),
# passing at aa1d0a8; over every version in Git it finds only showInk and the fields in RESPONDER_KNOWN.
# What runs later isn't read: a closure kept or handed on as a callback (`quoting.turn = { … }`,
# `UIAction { … }`), nor the functions it calls; blocks (if, for, defer) and closures given to something
# that runs them there and then (forEach, performWithoutAnimation) are. A view's saved selection put back
# after its text was replaced (which reset it) is left alone: the words selected don't change.
RESPONDER = ('Never change first-responder state or the selection synchronously inside updateUIView/updateNSView (or a '
             'function it calls): do it on the next main-queue turn, DispatchQueue.main.async { [weak view] in … } '
             '(ChapterText showInk; docs/ipad-reliability.md)')
RESPONDER_CHANGE = re.compile(r'\b(?:becomeFirstResponder|resignFirstResponder|makeFirstResponder|setSelectedRange)\s*\('
                              r'|(?<!let )(?<!var )\b(?:isSelectable|selectedRange|selectedTextRange|selectedRanges)\s*=(?!=)')
NEXT_TURN = re.compile(r'(?:\bDispatchQueue\.main\.async(?:After)?\s*(?:\((?:[^()]|\([^()]*\))*\))?|\bRunLoop\.main\.perform'
                       r'(?:\s*\([^()]*\))?|\bOperationQueue\.main\.addOperation|\bTask\s*(?:\((?:[^()]|\([^()]*\))*\))?)\s*$')
BLOCK = re.compile(r'(?:\}\s*)?(?:if|else|guard|for|while|repeat|switch|do|catch|defer)\b')
RUNS_IT_NOW = {'forEach', 'map', 'compactMap', 'flatMap', 'filter', 'reduce', 'sorted', 'sort', 'first', 'last', 'contains',
               'allSatisfy', 'min', 'max', 'removeAll', 'firstIndex', 'lastIndex', 'performWithoutAnimation', 'withAnimation',
               'withTransaction', 'autoreleasepool', 'withExtendedLifetime', 'animate', 'transition', 'performAndWait',
               'enumerateAttribute', 'enumerateAttributes'}


def statement(head):
    """The statement a `{` ends, from what it follows: the last line, with the lines it was broken over."""
    lines = [line.strip() for line in head.strip().split('\n')]
    k = len(lines) - 1
    while k > 0 and (lines[k].startswith(('&&', '||', ',', '.', '?', ':')) or lines[k - 1].endswith((',', '&&', '||', '(', '='))):
        k -= 1
    return ' '.join(lines[k:])


def runs_now(sw, b):
    """Whether the {…} at b runs when the code around it does: a block, or a closure given to
    something that runs it there and then; not a closure kept, handed on, or sent to the next turn."""
    head = sw.head(b)
    if NEXT_TURN.search(head):
        return False
    said = statement(head)
    if BLOCK.match(said):
        return True
    callee = re.search(r'(\w+)\s*(?:\((?:[^()]|\([^()]*\))*\)\s*|\(\s*(?:\w+\s*:\s*)?)?$', said)
    return bool(callee) and callee.group(1) in RUNS_IT_NOW


def responder_changes_in_updates(files):
    """(path, line, update function, function the change is in) for each first-responder or
    selection change run synchronously by a representable's update."""
    found = []
    for path, sw in parsed(files, 'updateUIView', 'updateNSView'):
        code = sw.code
        functions = {}  # name: the bodies of the functions of that name in the file
        for m in re.finditer(r'\bfunc\s+(\w+)\s*(?:<[^>{]*>)?\s*\(', code):
            close = sw.closing.get(m.end() - 1)
            body = sw.body(close) if close is not None else None
            if body and re.fullmatch(r'\s*(?:async\s*)?(?:re)?(?:throws\s*)?(?:->[^{}]*?)?(?:where[^{}]*)?', code[close + 1:body[0]]):
                functions.setdefault(m.group(1), []).append(body)

        def later(at, since):
            """Whether offset `at` runs after the function at `since` has returned (a callback, the next turn)."""
            return any(code[b] == '{' and b > since and not runs_now(sw, b) for b in sw.enclosing(at, since))

        def restores(m, since):
            """The same view's selection, saved in this function, put back after its text was replaced
            (or restyled, which moves it): the words selected stay as they were."""
            if not m.group().startswith(('selected', 'setSelected')):
                return False
            line = code[code.rfind('\n', 0, m.start()) + 1:m.start()]
            receiver = re.search(r'(\w+(?:\s*\??\.\s*\w+)*)\s*\??\.\s*$', line)
            if not receiver:
                return False
            view = re.escape(receiver.group(1)).replace(r'\.', r'\s*\??\.\s*')
            end = sw.closing.get(m.end() - 1, m.end()) if m.group().endswith('(') else code.find('\n', m.end())
            value = code[m.end():end]
            for save in re.compile(r'\blet\s+(\w+)\s*=[^\n]*?(?<![\w.])' + view + r'\s*\??\.\s*selected(?:Text)?Ranges?\b').finditer(code, since, m.start()):
                names = {save.group(1)}
                for let in re.compile(r'\blet\s+(\w+)\s*(?::[^=\n]*)?=([^\n]*)').finditer(code, save.end(), m.start()):
                    if re.search(r'\b(?:' + '|'.join(names) + r')\b', let.group(2)):
                        names.add(let.group(1))
                replaced = re.compile(r'(?<![\w.])' + view + r'\s*\??\.\s*(?:(?:text|attributedText|string)\s*=(?!=)|(?:textStorage\s*\??\.\s*)?'
                                      r'(?:setAttributedString|replaceCharacters|restyle)\s*\()').search(code, save.end(), m.start())
                if replaced and re.search(r'\b(?:' + '|'.join(names) + r')\b', value):
                    return True
            return False

        for update in [n for n in functions if re.fullmatch(r'update(?:UI|NS)View(?:Controller)?', n)]:
            seen, queue = set(), [(update, b) for b in functions[update]]
            while queue:
                name, (o, c) = queue.pop()
                if (o, c) in seen:
                    continue
                seen.add((o, c))
                for m in RESPONDER_CHANGE.finditer(code, o, c):
                    if not later(m.start(), o) and not restores(m, o):
                        found.append((path, sw.line(m.start()), update, name, sw.text_line(m.start()).strip()))
                for m in re.compile(r'(?<![\w])(\w+)\s*\(').finditer(code, o, c):
                    if m.group(1) in functions and not later(m.start(), o):
                        queue += [(m.group(1), b) for b in functions[m.group(1)]]
    return sorted(set(found))


# Every synced model must go to CloudKit (docs/native-plan.md decision 5; the container runs in
# CloudKit's Development environment, so a new field syncs without a schema deploy): every stored
# value optional or given a default, no unique attribute, and relationships optional with an
# inverse. A model that breaks it stops the store from opening with CloudKit. The models have kept it
# since 36cce9e and no commit broke it, so the check is proved on a sample in
# test_the_cloudkit_check_catches_unsafe_models; SermonRecordTests checks the built schema too, but
# only when the Swift tests run.
CLOUDKIT = ('Every @Model is CloudKit-safe: each stored value optional or given a default, no @Attribute(.unique) or '
            '#Unique, relationships optional with an inverse on one side (docs/native-plan.md decision 5)')
MEMBER = re.compile(r'(?m)^[ \t]*(?P<attributes>(?:@\w+(?:\((?:[^()]|\([^()]*\))*\))?\s+|(?:public|private|fileprivate|internal|'
                    r'final|static|class|nonisolated|override|lazy|weak|unowned)(?:\(set\))?\s+)*)(?P<kind>var|let)\s+'
                    r'(?P<name>\w+)\b(?P<rest>[^\n]*)')


def model_classes(files):
    """(path, Swift, name, open, close) of each @Model class."""
    for path, sw in parsed(files, '@Model'):
        for m in re.finditer(r'@Model\b[\s\S]{0,80}?\bclass\s+(\w+)[^{]*\{', sw.code):
            o = m.end() - 1
            if o in sw.closing:
                yield path, sw, m.group(1), o, sw.closing[o]


def model_values(files):
    """{(model, property): (path, Swift, offset, attributes, type, optional, defaulted)} of each value
    a @Model stores (not static, @Transient or computed ones), and (path, line, model) of each #Unique."""
    stored, unique = {}, []
    for path, sw, model, o, c in model_classes(files):
        code = sw.code
        for m in MEMBER.finditer(code, o, c):
            if sw.enclosing(m.start('kind'), o)[:1] != [o]:
                continue  # in a function, or a type nested in the model
            attributes, rest = m.group('attributes'), m.group('rest')
            if re.search(r'\b(?:static|class)\b|@Transient\b', attributes):
                continue
            brace, equals = rest.find('{'), rest.find('=')
            if brace >= 0 and (equals < 0 or brace < equals):
                inner = sw.body(m.start('rest') + brace)
                if not inner or not re.match(r'\s*(?:didSet|willSet)\b', code[inner[0] + 1:inner[1]]):
                    continue  # computed
                equals = -1  # an `=` in its didSet isn't a default
            spelled = rest[:equals if equals >= 0 else brace if brace >= 0 else len(rest)].strip().lstrip(':').strip()
            optional = bool(re.search(r'[?!]$|^Optional<', spelled))
            stored[(model, m.group('name'))] = (path, sw, m.start('kind'), attributes, spelled, optional, equals >= 0)
        unique += [(path, sw.line(m.start()), model) for m in re.compile(r'#Unique\b').finditer(code, o, c)]
    return stored, unique


def cloudkit_problems(files):
    """(path, line, model, problem) for each part of a @Model that CloudKit can't take."""
    stored, unique = model_values(files)
    names = {name for _, _, name, _, _ in model_classes(files)}
    for path, line, model in unique:
        yield path, line, model, '#Unique'
    for (model, name), (path, sw, at, attributes, spelled, optional, defaulted) in stored.items():
        line = sw.line(at)
        attribute = re.search(r'@Attribute\s*\(([^)]*(?:\([^)]*\)[^)]*)*)\)', attributes)
        if attribute and re.search(r'\.unique\b', attribute.group(1)):
            yield path, line, model, f'{name} is unique'
        target = re.sub(r'^Optional<|[?!>\[\]\s]', '', spelled)
        relationship = re.search(r'@Relationship\b(?:\s*\(((?:[^()]|\([^()]*\))*)\))?', attributes)
        if relationship or target in names:
            if relationship and re.search(r'\bdeleteRule\s*:\s*\.deny\b', relationship.group(1) or ''):
                yield path, line, model, f'{name} has deleteRule .deny, which CloudKit can\'t take'
            if not optional:
                yield path, line, model, f'{name} is a relationship that isn\'t optional'
            inverse = relationship and 'inverse:' in (relationship.group(1) or '')
            back = any(other == target and re.search(r'@Relationship\b[^@]*\binverse:\s*\\' + model + r'\.' + name + r'\b', a)
                       for (other, _), (_, _, _, a, _, _, _) in stored.items())
            if not inverse and not back:
                yield path, line, model, f'{name} is a relationship with no inverse'
        elif not optional and not defaulted:
            yield path, line, model, f'{name} has no default'


# Sites on HEAD (2026-10-17) that break a rule above but haven't been seen to hang. They're kept
# here rather than fixed because a native change needs the release gate; each is a finding to fix.
# Take an entry out when its site is fixed: the tests fail while an entry matches nothing.
MEASURED_LAYOUT_KNOWN = {
    ('Views/NotesPane.swift', 'StudyDesk', 'height'):
        'measured after .frame(maxWidth: .infinity, maxHeight: .infinity) with no minHeight: 0, so a column taller than '
        'its offer feeds YourWriting\'s cap (0.42 of it) back into its own height; converges, not seen to hang',
    ('Views/WordStudyViews.swift', 'WordStudyPage', 'width'):
        'measured after .frame(maxWidth: .infinity) with no minWidth: 0, so a page wider than its offer picks its '
        'columns, side width and padding from its own width; not seen to loop',
}
RESPONDER_KNOWN = {
    ('iOS/MemoryInkCanvas.swift', 'if !focused && view.isFirstResponder { view.resignFirstResponder() }'):
        'Memory\'s whole-passage words field (MemoryFullWordsField) gives the keyboard up inside updateUIView',
}
_NATIVE = {}


def native_sources():
    """{path under native/WordsOfLife: text} of the app's Swift, read once a run."""
    if not _NATIVE:
        _NATIVE.update({str(p.relative_to(SOURCES)): p.read_text() for p in sorted(SOURCES.rglob('*.swift'))})
    return _NATIVE


class NativeSourceTests(unittest.TestCase):
    """Crash patterns found in the native app, kept out of its Swift sources."""

    def test_n4_navigation_waits_for_lift_and_async_box_close(self):
        root = (SOURCES / "Views/RootView.swift").read_text()
        self.assertIn('.onChange(of: model.drawing == nil)', root)
        self.assertIn('model.openQueuedSermonScroll()', root)
        for name, signature in (("App/LibraryTab.swift", "func select(_ tab: ReaderTab)"),
                                ("App/TabPagesModel.swift", "func openPage(_ page: TabPage"),
                                ("App/TabPagesModel.swift", "func returnToSearch(_ search: SearchReturn)"),
                                ("App/TilesModel.swift", "func showBible()"),
                                ("App/TilesModel.swift", "func showReading()")):
            source = (SOURCES / name).read_text()
            body = source[source.index(signature):].split('\n    }', 1)[0]
            self.assertIn('guard canLeaveSermonScroll(', body, name + ' can discard an unfinished lift')

    def test_n4_failed_lift_rolls_back_its_new_leaf(self):
        source = (SOURCES / "Model/SermonScrollPieces.swift").read_text()
        for name in ("writeSermonLeaf", "writeSermonText"):
            body = source[source.index("func " + name + "("):].split('\n    }', 1)[0]
            self.assertLess(body.index('do {'), body.index('let leaf = try sermonWritingLeaf'),
                            name + ' leaves an empty pending leaf when preparation throws')
            self.assertIn('context.rollback()', body)

    def test_n4_scroll_writes_guard_history_and_keep_lift_recovery(self):
        path = SOURCES / "Model/SermonScrollPieces.swift"
        self.assertTrue(path.exists(), "N4's guarded scroll writes and lift recovery are missing")
        source = path.read_text()
        for name in ("writeSermonInk", "writeSermonLeaf", "writeSermonText", "startSermonScroll", "sermonLeaf", "placeUnplacedSermonLeaf", "dropInSermon", "removeSermonDrop"):
            start = source.index("func " + name + "(")
            end = source.find("\n    }", start)
            self.assertIn("try requireHistoryNow()", source[start:end], name)
        self.assertIn("SermonScrollPencil", source)
        self.assertIn("pencils: pencils", source)
        self.assertIn("Task.detached", source)
        self.assertIn("try saveWaiting()", source)
        self.assertIn("sourceRecordUID: sourceID", source)
        self.assertIn("[session, $0.resource, $0.book", source)
        view = (SOURCES / "Views/SermonScroll.swift").read_text() + (SOURCES / "Views/SermonScrollBoard.swift").read_text()
        self.assertIn("pencilBegun", view)
        self.assertIn("stroke.path.creationDate", view)
        self.assertNotIn("try? StrokeOps.prepare", view)
        self.assertIn('kind: "verse"', source)

    def test_text_sizes_step_along_one_ladder(self):
        # Lane Smaller type (2026-11-05): the Bible's and books' sizes go down to 8 points along
        # ReaderType's ladder; no hard-coded floor (13, 14) or step is left in a menu or panel.
        import re
        for path in sorted(SOURCES.rglob('*.swift')):
            text = path.read_text()
            for match in re.finditer(r'(?:bookFontSize|model\.fontSize)\s*=\s*(?:max|min)\(|(?:bookFontSize|model\.fontSize)\s*[-+]\s*[12]\b', text):
                self.fail(f'{path.relative_to(SOURCES)}: a size change outside ReaderType: {match.group(0)}')
        # Labels (headings, verse numbers, Greek rows) never stand over the text: their floors go
        # through ReaderType.least, not a fixed max(9…14, size).
        for name in ['Views/ChapterText.swift', 'Views/ReverseInterlinear.swift', 'Views/BookText.swift', 'Model/PageMargins.swift']:
            text = (SOURCES / name).read_text()
            for match in re.finditer(r'max\((?:9|1[0-4]), \(?(?:style\.)?(?:fontSize|size)\b', text):
                self.fail(f'{name}: a label floor above small text: {match.group(0)}')
        commands = (SOURCES / 'App/StudyCommands.swift').read_text()
        self.assertIn('model.stepReadingSize(larger: true)', commands)
        self.assertIn('model.stepReadingSize(larger: false)', commands)
        book = (SOURCES / 'Views/BookReader.swift').read_text()
        self.assertEqual(book.count('{ typefaces }'), 2, "both book menus offer the typeface")

    def test_reader_type_and_mark_read_contract(self):
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        commands = (SOURCES / 'App/StudyCommands.swift').read_text()
        end = (SOURCES / 'Views/ChapterEndCard.swift').read_text()
        with self.subTest('shared Scripture size'):
            model = (SOURCES / 'App/AppModel.swift').read_text()
            self.assertIn('ScriptureType.size(fontSize, metrics: scriptureTypeMetrics)', model)
            layout = model.split('func layout(_ chapter:', 1)[1].split('struct TextInputs', 1)[0]
            self.assertNotIn('self.fontSize', layout)
            self.assertIn('self.scriptureFontSize', layout)
            self.assertIn('.modifier(ScriptureTypeEnvironment())', (SOURCES / 'Views/RootView.swift').read_text())
            # The facing page went with N3 and N4; the sermon scroll lays out Scripture at its size too.
            for name in ['Views/ReaderView.swift', 'Views/SermonScrollLayout.swift']:
                self.assertNotIn('model.fontSize', (SOURCES / name).read_text())
        with self.subTest('head'):
            self.assertNotIn('readButton', reader)
        with self.subTest('study shortcut'):
            self.assertRegex(commands, r'Button\(model.isReadToday \? "Read Today \(Take Back\)" : "Mark Read"\)[^\n]*\n\s*\.keyboardShortcut\("r", modifiers: \[\.command, \.shift\]\)')
        with self.subTest('wide iPad'):
            more = reader.split('private func readerMoreMenu', 1)[1].split('/// The bar', 1)[0]
            self.assertRegex(more, r'else if condensed \{ chapterActions \} else \{ markReadAction \}')
            self.assertIn('Read Today (Take Back)', reader.split('private var markReadAction', 1)[-1])
        with self.subTest('end card'):
            self.assertIn('Label("Mark Read"', end)
            self.assertIn('model.markReadToday()', end)
        with self.subTest('retired names'):
            for name in ['Views/ReaderView.swift', 'App/StudyCommands.swift']:
                text = (SOURCES / name).read_text()
                for retired in ['Mark Chapter Read', '"Mark read"', 'Take Back “Read Today”', 'Read today (click to take it back)']:
                    self.assertNotIn(retired, text)


    def test_ink_highlighters_explicitly_take_no_meaning(self):
        # The Pen's highlighter must never inherit the selection bar's last meaning.
        for name, start, end in [('App/BookPen.swift', 'private func highlightBook(', 'scriptureInk.undo.append'),
                                 ('Model/ScriptureInk.swift', 'func highlightWithInk(', '// Joined to its note')]:
            source = (SOURCES / name).read_text()
            section = source[source.index(start):]
            section = section[:section.index(end)]
            self.assertIn('meaning: nil', section, name + ' silently inherits a highlight meaning')

    def test_highlights_shown_are_read_through_live_marks(self):
        # Lane N2: a removed highlight is kept (Mark.removedAt) and never shown, drawn, restyled,
        # reviewed, counted or found. Every reader of the highlights goes through
        # StudyActions.liveMarks (MarkVersions.swift); only that file, the archive and the importer
        # read the rows themselves.
        allowed = {'Model/MarkVersions.swift', 'Model/StudyExport.swift', 'Model/Importers.swift'}
        offenders = []
        for path in SOURCES.rglob('*.swift'):
            rel = str(path.relative_to(SOURCES))
            if rel in allowed:
                continue
            text = path.read_text()
            if 'fetch(Mark.self' in text or 'FetchDescriptor<Mark>' in text:
                offenders.append(rel)
        self.assertEqual(offenders, [], 'a bare Mark fetch outside liveMarks: removed highlights would show')

    def test_the_generic_query_check_catches_the_launch_crash(self):
        old = ('func prayerVersions<T: PrayerVersionRecord>(_ type: T.Type, targetUID: String? = nil) throws -> [T] {\n'
               '    if let targetUID { all = try prayerRead(type, #Predicate<T> { $0.targetUID == targetUID }) }\n')
        self.assertEqual(generic_queries(old), [(2, 'T')])
        concrete = 'func f<T: PersistentModel>() {}\nlet p = #Predicate<Note> { $0.uid == id }\n'
        self.assertEqual(generic_queries(concrete), [])

    def test_no_swiftdata_queries_on_generic_types(self):
        found = []
        for path in sorted(SOURCES.rglob('*.swift')):
            found += [f'{path.relative_to(SOURCES.parent)}:{n} ({name})' for n, name in generic_queries(path.read_text())]
        self.assertEqual(found, [], 'SwiftData can\'t query a generic type\'s protocol key paths in Release: filter in memory')

    def swift_lines(self):
        for path in sorted(SOURCES.rglob('*.swift')):
            for number, line in enumerate(path.read_text().splitlines(), 1):
                yield path.relative_to(SOURCES.parent), number, line

    def test_the_check_catches_the_crash_it_was_written_for(self):
        old = ('set: { model.editing?.body = DrawingFormat.restoringPlaceholders($0, ids: '
               'DrawingFormat.references(in: model.editing?.body ?? "")) }))')
        self.assertEqual(conflicting_changes(old), 'model.editing')
        self.assertEqual(conflicting_changes('model.editing?.tags.append(model.editing?.anchor.book ?? "")'), 'model.editing')
        for safe in ['controller?.changes += 1', 'paper?.frame = CGRect(x: 0, y: 0, width: width, height: height)',
                     'model.editing?.body = "constant"', 'if model.editing?.body == model.editing?.original { }',
                     'e.body = DrawingFormat.removing(uid, from: e.body)']:
            self.assertIsNone(conflicting_changes(safe), safe)

    def test_no_change_through_optional_chaining_reads_what_it_changes(self):
        found = [f'{path}:{number}: {line.strip()}' for path, number, line in self.swift_lines() if conflicting_changes(line)]
        self.assertEqual(found, [], 'Build the new value first, then assign it (see AppModel.editorText)')

    def test_the_default_check_catches_values_a_text_view_would_skip(self):
        source = '\n'.join([
            'final class MarginLayer: UIView {}',             # 1
            'final class Quoting: UITextView {',             # 2
            '    var quote: () -> Bool = { false }',          # 3: no function at all
            '    let ink = InkLayer()',                       # 4: never set
            '    var spacing: CGFloat = 4',                   # 5: 0, not 4
            '    var names: [String] = []',                   # 6: no array at all
            '    var m: CGFloat? = nil',                      # 7: 0, not nil
            '    var n: CGFloat?',                            # 8: 0, not nil
            '    var range: NSRange?',                        # 9: {0, 0}, not nil
            '    lazy var count = 5',                         # 10: 0, never made
            '    var measure: CGFloat? {',                    # 11: 0, not nil
            '        didSet { setNeedsLayout() }',
            '    }',
            '    var onKey: ((String) -> Void)?',
            '    var turn: ((Int) -> Void)? = nil',
            '    var debugTargets: (() -> [String: NSRange])?',
            '    var tint: PlatformColor?',
            '    weak var owner: Owner?',
            '    lazy var marginLayer = MarginLayer()',
            '    lazy var pasteboard = UIPasteboard.general',
            '    private var laid = CGSize.zero',
            '    var paged = false',
            '    var gutter: CGFloat = 0 {',
            '        didSet { let x = 4 }',
            '    }',
            '    var liveText: String { text ?? "" }',
            '    override var keyCommands: [UIKeyCommand]? {',
            '        let commands = [UIKeyCommand]()',
            '        return commands',
            '    }',
            '    static var shared = Quoting()',
            '    func f() { let y = 5 }',
            '}',
            'let outside = 3',
        ])
        self.assertEqual(defaults_skipped(source, 'Quoting'), [3, 4, 5, 6, 7, 8, 9, 10, 11])

    def test_a_start_clean_sets_every_var(self):
        source = '\n'.join([
            'final class Quoting: UITextView {',             # 1
            '    var quote: (() -> Bool)?',
            '    var paged = false',                          # 3: zero, but not in startClean
            '    var measure: CGFloat? {',
            '        didSet { setNeedsLayout() }',
            '    }',
            '    var spacing: CGFloat = 4',
            '    var lineSpacing: CGFloat?',                  # 8: added later, not in startClean
            '    let names: [String] = []',                   # 9: a let can't be set
            '    lazy var ink = InkLayer()',                  # 10: not a class this source knows
            '    lazy var count = 5',
            '    func startClean() {',
            '        quote = nil',
            '        measure = nil',
            '        self.spacing = 4',
            '        #if DEBUG',
            '        count = 5',
            '        #endif',
            '    }',
            '}',
        ])
        self.assertEqual(defaults_skipped(source, 'Quoting'), [3, 8, 9, 10])

    def test_the_start_check_finds_a_view_used_before_its_start_clean(self):
        source = '\n'.join([
            '#if os(macOS)',
            'final class Quoting: NSTextView {',
            '    var measure: CGFloat? = nil',
            '}',
            'func make() { let view = Quoting(frame: .zero) }',
            '#else',
            'final class Quoting: UITextView {',
            '    var measure: CGFloat?',
            '    func startClean() {',
            '        measure = nil',
            '    }',
            '}',
            'func makeClean() -> UITextView {',
            '    let view = Quoting(usingTextLayoutManager: false)',  # 14: started clean
            '    // That initializer skips initial values.',
            '    view.startClean()',
            '    return view',
            '}',
            'func makeLate() -> UITextView {',
            '    let view = Quoting(usingTextLayoutManager: false)',  # 20: touched first
            '    view.isEditable = false',
            '    view.startClean()',
            '    return view',
            '}',
            'func makeBare() -> UITextView {',
            '    let view = Quoting(usingTextLayoutManager: false)',  # 26: never started clean
            '    return view',
            '}',
            '#endif',
        ])
        files = {'Quoting.swift': source}
        made = list(made_without_defaults(files))
        # Only the iPad's class: the Mac's (line 2) is made with init(frame:), and skips nothing.
        self.assertEqual({start + 1 for *_, start in made}, {7})
        self.assertEqual(unclean_starts(files), [('Quoting.swift', 20), ('Quoting.swift', 26)])

    def swift_files(self):
        return {path: path.read_text() for path in sorted(SOURCES.rglob('*.swift'))}

    def test_text_views_made_without_initial_values_start_every_value_right(self):
        files = self.swift_files()
        references = classes_declared(files.values())
        classes = sorted({(other, start) for _, _, _, other, start in made_without_defaults(files)})
        declared = {code_of(files[path].splitlines()[start]).strip() for path, start in classes}
        self.assertIn('final class QuotingTextView: UITextView {', declared)
        self.assertNotIn('final class QuotingTextView: NSTextView {', declared)  # made with init(frame:)
        found = [f'{path.relative_to(SOURCES.parent)}:{number}: {files[path].splitlines()[number - 1].strip()}'
                 for path, start in classes for number in skipped_in(files[path].splitlines(), start, references)]
        self.assertEqual(found, [], STARTS_RIGHT)

    def test_text_views_with_a_start_clean_are_started_clean_where_made(self):
        files = self.swift_files()
        cleaned = [(path, number) for path, number, _, other, start in made_without_defaults(files)
                   if started_clean(files[other].splitlines(), start) is not None]
        self.assertIn('Views/ChapterText.swift', {str(path.relative_to(SOURCES)) for path, _ in cleaned})
        found = [f'{path.relative_to(SOURCES.parent)}:{number}' for path, number in unclean_starts(files)]
        self.assertEqual(found, [], 'Call view.startClean() on the line after making the view, before anything '
                                    'else touches it (ChapterText.makeUIView)')

    def test_no_fatal_errors_outside_unused_initializers(self):
        # A fatalError at launch (the study store once had one) stops the app at every start.
        found = [f'{path}:{number}: {line.strip()}' for path, number, line in self.swift_lines()
                 if 'fatalError(' in line.split('//', 1)[0] and 'init?(coder' not in line]
        self.assertEqual(found, [])

    def test_prayer_relink_rows_render_heading_snapshots_without_fetching(self):
        source = (SOURCES / 'Views/PrayerJoinViews.swift').read_text()
        sheet = source.split('struct PrayerRelinkSheet: View {', 1)[1].split('struct PrayerPassageSheet:', 1)[0]
        # heading(anchor) fetches the SermonSession for sermon-page notes. Keeping that call
        # out of rendering avoids registering a SwiftData dependency on every row's body.
        rendering = sheet.split('.task(id:', 1)[0]
        self.assertNotIn('model.heading(', rendering)
        self.assertIn('Text(candidate.heading)', rendering)

    def test_prayer_event_controls_do_not_depend_on_a_request(self):
        source = (SOURCES / 'Views/PrayerHandViews.swift').read_text()
        row = source.split('struct PrayerHandRow: View {', 1)[1].split('struct PrayerRequestRow:', 1)[0]
        controls = row.split('private var recordedEventControls: some View {', 1)[1]
        self.assertIn('if let event = row.recordedEvent', controls)
        self.assertNotIn('row.item', controls)
        self.assertIn('row.canCorrectPrayedDay', controls)
        self.assertIn('row.canRestorePrayedRecord', controls)
        self.assertRegex(row, r'\}\s+recordedEventControls\s+\}')

    def test_the_bible_map_body_never_fetches(self):
        # Lane daily-plain (W1-41): the map's counts are worked out in a task once per change; its
        # body (1,189 cells) only draws them. chapterCounts() fetched every note and mark per redraw.
        source = (SOURCES / 'Views/TodayView.swift').read_text()
        bible_map = source.split('struct BibleMap: View {', 1)[1].split('\nstruct ', 1)[0]
        body = bible_map.split('var body: some View {', 1)[1].split('.frontTask(id:', 1)[0]
        self.assertNotIn('chapterCounts(', body)
        self.assertNotIn('context.fetch', body)
        self.assertNotIn('mapTitle(', body)

    def test_use_this_card_version_is_off_when_it_would_change_nothing(self):
        # Lane old-findings (R4): with one saved version that the card below already matches, the
        # button did nothing and said nothing. Off, with its reason; never hidden (it would come and go
        # under his typing). The saved group stands some 800 points above the card's other buttons at
        # the largest text, out of a UI test's reach, so the condition is held here.
        sheet = (SOURCES / 'Views/PrayerPeopleSheet.swift').read_text()
        self.assertIn('let same = heads.count <= 1 && card == head.value && base == head.id', sheet)
        self.assertIn('Button("Use this card version") { card = head.value; base = head.id }.disabled(same)', sheet)
        self.assertIn('if same { Text("This is the only saved version, and the card below already matches it.")', sheet)

    def test_a_boundary_statements_writing_is_kept_by_its_panel(self):
        # Lane boundary-escape: on the iPad a hardware key's Escape built the statement sheet's contents
        # again, and an editor keeping its writing in its own @State came back empty (the typed words
        # gone, then closed unasked). The panel that presents it keeps the draft.
        views = (SOURCES / 'Views/PrayerBoundaryViews.swift').read_text()
        editor = views.split('private struct PrayerBoundaryEditor: View {', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('@Binding var draft: PrayerBoundaryDraft', editor)
        self.assertNotIn('@State private var value', editor)
        panel = views.split('struct PrayerBoundaryPanel: View {', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('@State private var draft = PrayerBoundaryDraft()', panel)
        self.assertIn('draft: $draft', panel)

    def test_the_bible_maps_squares_arent_buttons_of_their_own(self):
        # Lane old-findings: 1,189 small buttons 10 points apart took each other's taps, so a square
        # opened the chapter after it (Micah 6 opened Micah 7; DailyPlainUITests'
        # testABibleMapSquareSaysItsChapterAndOpensIt failed on that). The map takes one tap and
        # works the square out from where it fell.
        source = (SOURCES / 'Views/TodayView.swift').read_text()
        bible_map = source.split('struct BibleMap: View {', 1)[1].split('\nstruct ', 1)[0]
        body = bible_map.split('var body: some View {', 1)[1].split('.frontTask(id:', 1)[0]
        self.assertIsNone(re.search(r'\bButton\s*[({]', body), 'a square is a shape, not a Button')
        self.assertIn('SpatialTapGesture(coordinateSpace: .named(Self.space))', body)
        self.assertIn('square(at: tap.location)', body)
        self.assertIn('.accessibilityAction { open(row.book, cell.chapter) }', body)

    def test_today_opens_with_its_chips_and_jumps_by_measured_tops(self):
        # W1-41: Read's anchor holds the chips, or Today opens with them under the iPhone's bar where
        # a tap goes to the bar; the page isn't laid out until it has a width (a zero-width pass made
        # it some 12,000 points tall); on iOS a chip's jump goes to its section's measured top, because
        # the scroll proxy left the page where it was for Pray and Review.
        page = (SOURCES / 'Views/TodayPage.swift').read_text()
        read = page.split('TodayNavigationBar()', 1)[1].split('Rectangle()', 1)[0]
        self.assertIn('.todayAnchor(.read)', read)
        self.assertIn('DailyReviewCard().todayAnchor(.review)', page)
        self.assertIn('PrayerHandCard().todayAnchor(.pray)', page)
        today = (SOURCES / 'Views/TodayView.swift').read_text().split('struct TodayView: View {', 1)[1].split('\n/// ', 1)[0]
        self.assertIn('if geometry.size.width > 0', today)
        self.assertIn('position.scrollTo(y: top)', today)

    def test_prayer_saved_hand_label_and_settings_render_from_snapshots(self):
        source = (SOURCES / 'Views/PrayerHandViews.swift').read_text()
        hand = source.split('struct PrayerHandCard: View {', 1)[1].split('struct PrayerHandRow:', 1)[0]
        self.assertIn('hand.savedTimeZoneLabel', hand)
        sheet = (SOURCES / 'Views/PrayerSettingsSheet.swift').read_text()
        self.assertNotIn('model.actions.prayerSettings()', sheet)
        self.assertIn('@State private var settings: Prayers.Settings?', sheet)
        self.assertIn('settings = loaded', sheet)

    def test_unknown_prayer_name_dismissal_does_not_confirm_the_hint(self):
        source = (SOURCES / 'Views/PrayerJoinViews.swift').read_text()
        presenter = source.split('struct PrayerLinkPresenter:', 1)[1].split('private struct PrayerLinkNameSheet:', 1)[0]
        self.assertNotRegex(presenter, r'needsName\s*=\s*false')
        self.assertIn('model.cancelPrayerPerson()', presenter)

    def test_the_mac_window_has_no_row_above_the_tabs_and_writing_pages_stay_built(self):
        # Decision 118: the strips are the Mac window's top (no title or toolbar row, the sidebar's
        # button the first strip's), and a page that holds writing is never let go while the window
        # is open, so closing a tab or applying a layout can't lose what's typed (Codex, plan round 2).
        root = (SOURCES / 'Views/RootView.swift').read_text()
        # The window toolbar stays, empty and clear: hiding it hid the title bar's container and the
        # traffic lights with it, from 0.91 until 2026-10-21.
        for source in SOURCES.rglob('*.swift'):
            self.assertNotIn('.toolbar(.hidden, for: .windowToolbar)', source.read_text(), source.name)
        self.assertIn('.modifier(ClearWindowToolbar())', root)
        self.assertIn('.toolbar(removing: .title)', root)
        self.assertIn('.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)', root)
        self.assertIn('.toolbar(removing: .sidebarToggle)', root)
        self.assertIn('.windowStyle(.hiddenTitleBar)', (SOURCES / 'WordsOfLifeApp.swift').read_text())
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        held = tiles.split('static func holdsWriting', 1)[1].split('\n    }', 1)[0]
        for page in ('"bible-page"', 'Tiles.Tab.study', 'Tiles.Tab.today', 'Tiles.Tab.prayer', 'Tiles.Tab.memory'):
            self.assertIn(page, held)
        self.assertIn('kept.formUnion', tiles)
        # No SwiftUI gesture over a tile's page: over UIKit's views (the Pencil's canvas, the margin's
        # glosses, the text's links) it took or delayed their touches (release gate, 2026-10-19).
        pages = tiles.split('private func pages(', 1)[1].split('static func page(of', 1)[0]
        self.assertNotIn('Gesture(', pages)
        self.assertNotIn('onTapGesture', pages)

    def test_a_tiles_page_is_cut_to_its_frame_so_no_scroll_pocket_lies_on_its_strip(self):
        # 2026-11-19 (native/AGENTS.md, The Mac window): a page's scroll view reaches up under the title
        # bar and has a scroll pocket there, 32 points right on the tile's strip, the page in front of
        # the strip. The cut to the page's frame is all that keeps the pocket (whose blur made the task tracker's
        # view tabs unusable) and what scrolls under it off the tabs: `mac-pocket-probe.sh --unclipped`
        # reads EXPOSED without it. And the window stays without a toolbar item of its own.
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        pages = tiles.split('private func pages(', 1)[1].split('static func page(of', 1)[0]
        self.assertRegex(pages, r'\.frame\(width: frame\.width, height: max\(0, frame\.height - band\)\)\s*\.modifier\(TilePageClip\(\)\)\s*\.offset\(')
        clip = tiles.split('private struct TilePageClip', 1)[1].split('\n}\n', 1)[0]
        debug, rest = clip.split('func body', 1)[1].split('#else', 1)
        self.assertIn('#if DEBUG && os(macOS)', debug)
        self.assertIn('if Self.unclipped { content } else { content.clipped() }', debug)
        self.assertIn('content.clipped()', rest)
        root = (SOURCES / 'Views/RootView.swift').read_text()
        columns = root.split('private var columns: some View', 1)[1].split('struct LibrarySidebar', 1)[0]
        self.assertNotIn('ToolbarItem', columns)
        self.assertIn('toolbarPocketStep', (SOURCES / 'App/DebugScene.swift').read_text())

    def test_a_mac_tab_drag_is_a_drag_session_begun_on_the_press_with_the_window_unmovable(self):
        # 0.91.1: the strips stand in the title bar's height, where the window server took a tab's
        # drag for a move of the window (the author, 2026-10-19). Real drags (native/tools/mac-drag.swift)
        # found the one way the app gets it: the window unmovable while the pointer is on a tab, and
        # a drag session begun on the press itself. Its pasteboard holds the app's own type only, so
        # a tab let go over a note never types its name into it.
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        watcher = tiles.split('private struct TileClickWatcher', 1)[1].split('\n#endif', 1)[0]
        press = watcher.split('addLocalMonitorForEvents', 1)[1].split('private func begin', 1)[0]
        self.assertIn('window.isMovable = false', press)
        self.assertIn('self.begin(tab, at: point, with: event)', press)
        self.assertIn('beginDraggingSession(with:', watcher)
        self.assertIn('let movable = tab(at: point) == nil', watcher)
        self.assertIn('.activeAlways', watcher)
        # Only the part of a tab that shows takes a press: a scrolled-off face under the + or the
        # sidebar's button never swallows its click (Codex, 2026-10-19).
        self.assertIn('drag?.shownFaces', watcher.split('private func tab(at', 1)[1].split('override func', 1)[0])
        self.assertNotIn('forType: .string', watcher)
        self.assertIn('forType: TileClickWatcher.pasteboardType', watcher)
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        face = tabs.split('private struct TabFace:', 1)[1].split('/// Right or Below in Move to a New Tile', 1)[0]
        self.assertIn('drag.hover(id, inside)', face)
        # The drop zones over the front pages (zIndex 1), where they were hidden in 0.91.1; the
        # dragged tab's face above them (lane Tab drag: the block after it is DraggedTab's, no
        # longer the iPad's pill).
        self.assertIn('.zIndex(2)', tiles.split('DropZone(drag:', 1)[1].split('DraggedTab(', 1)[0])

    def test_a_tab_held_any_length_of_time_still_lifts(self):
        # Lane tab-hold-drag: "hold a tab and simply drag and drop it". A hold past half a second was
        # the system menu's alone, and no move lifted the tab.
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        lift = tabs[tabs.index('private struct TabLift'):tabs.index('/// A tab\'s slide while another is dragged')]
        self.assertNotIn('>= TabLift.menuAt', lift)
        self.assertIn('return held.isHeld', lift)
        # A hold that fails is told, so no tab stays raised; a menu already let go of stays.
        self.assertIn('if isHeld, !letGo, !carrying { onEvent(.cancelled) }', lift)
        # One list of rows, for the system's menu and a finger's.
        self.assertEqual(tabs.count('Button("Close Tab")') + tabs.count('item("Close Tab")'), 1)

    def test_a_tab_strip_holds_steady_and_closed_arrivals_stay_in_the_models_defaults(self):
        # Lane tabs-fixes' branch review: a lift must keep its pan when the strip starts or stops
        # scrolling (a flip between two layouts rebuilt the face and left the drag set). Since lane
        # Tidy strips (decision 134) the tabs are one scroll whatever their room (`StripRoom`), so the
        # faces are never rebuilt as it flips, and TabLift only reads `scrolls` as a pan begins. The
        # closed arrivals list lives in the model's own defaults, never UserDefaults.standard (a
        # test's suite in tests, so a test run can't touch the app's list).
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        strip = tabs[tabs.index('struct TileStrip'):tabs.index('private var sidebarButton')]
        self.assertNotIn('if scrolls {', strip)
        self.assertNotIn('if room.scrolls {', strip)
        self.assertEqual(tabs.count('TabFace(id: id, tile: tile'), 1, 'one ForEach of faces, in one scroll')

        model = (SOURCES / 'App/TilesModel.swift').read_text()
        arrivals = model[model.index('static let closedArrivalsKey'):model.index('/// A new window\'s tiles')]
        self.assertNotIn('.standard', arrivals)
        self.assertIn('defaults.', arrivals)
        for path in ('App/TilesModel.swift', 'App/BookSession.swift'):
            text = (SOURCES / path).read_text()
            self.assertNotRegex(text, r'Self\.(keepClosedArrival|closedArrivals)\(', path)

    def test_where_a_dragged_tab_lands_is_one_pure_answer_drawn_above_the_pages(self):
        # Lane Tab drop zones: the view and the tests ask one question (Tiles.drop, Model/TileDrop.swift),
        # with the place before it (held past its border, no flicker); the strip's place is read from
        # the faces as they stood (the gap never moves it); the zone takes no touches; a drop outside
        # the window opens a work's window, never over another of the app's windows.
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        self.assertIn('shown.drop(at:', tiles)
        self.assertIn('previous: drag.target', tiles)
        self.assertIn('drag.startFaces.isEmpty ? drag.faces : drag.startFaces', tiles)
        self.assertNotIn('func target(at', tiles)
        zone = tiles.split('private struct DropZone', 1)[1].split('/// The lines between tiles', 1)[0]
        self.assertIn('.allowsHitTesting(false)', zone)
        self.assertIn('NSApp.windows.contains', tiles)
        self.assertIn('model.leavesWindow(tab)', tiles)

    def test_a_tabs_face_is_worked_out_from_its_strip_never_measured_inside_the_scroll(self):
        # Lane Tab drag, the real-mouse run: a tab measured from inside its strip's scroll view kept a
        # place and width from an earlier layout while the strip drew it elsewhere, and a drop on a
        # lone tab read that. Its face follows from the scroll's frame and the widths the strip draws.
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        self.assertNotIn('drag.faces[id] =', tabs)
        self.assertNotIn('drag.shownFaces[id] =', tabs)
        self.assertIn('.scroll = $0', tabs)
        self.assertIn('.widths = room.widths', tabs)
        self.assertIn('StripRoom.faces(tabs:', (SOURCES / 'Views/TilesView.swift').read_text())

    def test_a_dragged_tab_is_the_tab_itself_riding_in_its_strip(self):
        # Lane Tab drag (docs/lanes/tab-drag.md): what moves is the tab's own face (TabFaceLook, the
        # strip's drawing), never a pill: the iPad's Label under the finger and the Mac's hand-drawn
        # image are retired, the face left behind isn't drawn at 35% (its place closes up), the face
        # takes no touch, and where it rides is one pure answer (Tiles.travel). Its place closes by
        # opacity and offsets only: the face holding the pan is never rebuilt (lane tabs-fixes).
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        self.assertNotIn('Label(model.title(of: ReaderTab(id: moving)', tiles)
        self.assertNotIn('rectangle.on.rectangle', tiles)
        self.assertNotIn('private static func image(_ name: String', tiles)
        dragged = tiles.split('private struct DraggedTab', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('TabFaceLook(', dragged)
        self.assertIn('.allowsHitTesting(false)', dragged)
        self.assertIn('shown.travel(at:', tiles)
        self.assertIn('func travel(at point: CGPoint, grab: CGPoint', (SOURCES / 'Model/TileDrop.swift').read_text())
        face = tabs.split('private struct TabFace:', 1)[1].split('/// Right or Below in Move to a New Tile', 1)[0]
        self.assertNotIn('0.35', face)
        self.assertIn('TabFaceLook(id: id', face)
        self.assertIn('.opacity(drag.leftRow.contains(id) ? 0 : 1)', face)
        self.assertIn('Gap(x: drag.slides[id] ?? 0)', tabs)
        # The Mac's session begins clear (the app draws the face over the tiles) and shows the
        # tab's picture only off them.
        watcher = tiles.split('private struct TileClickWatcher', 1)[1].split('\n#endif', 1)[0]
        self.assertIn('contents: NSImage(size: face.size)', watcher)
        self.assertIn('enumerateDraggingItems', watcher)

    def test_the_words_tab_has_no_second_word_study_pane(self):
        files = native_sources()
        for name, source in files.items():
            for retired in ('wordTrail', 'takesWordStudies', 'WordStudyStop', 'WordStudyInTab', 'wordtab='):
                self.assertNotIn(retired, source, name + ' still owns the retired word-study pane')
        self.assertIn('OriginalWordsSection(place: place)', files['Views/ResearchTabs.swift'])

    def test_word_links_use_the_popup_except_inside_reference_tabs(self):
        files = native_sources()
        model = files['App/WordStudyModel.swift']
        self.assertIn('func openWordLink', model)
        self.assertIn('case .reference(let root)? = TabPage(id: tabID), root.kind == .word', model)
        self.assertIn('model.openWordLink(item, at: at, from: id)', files['Views/TabPageViews.swift'])
        self.assertIn('pagePush.word(item, nil)', files['Views/LibraryViews.swift'])
        self.assertIn('pagePush.word(item, nil)', files['Views/VaultViews.swift'])
        self.assertNotIn('NavigationLink(value: ReferenceData.Item(kind: .word', files['Views/LibraryViews.swift'])
        self.assertNotIn('NavigationLink(value: WordPlace', files['Views/SyntaxViews.swift'])
        self.assertIn('WordStudyLink', files['Views/SheetParts.swift'])

    def test_push_links_fall_back_to_navigation_links(self):
        # Lane speed-audit-4: PushLink is the one link by value in the Views; in the Mac Library tab a push
        # button, everywhere else SwiftUI's NavigationLink. A tree-wide replace once rewrote its own fallback
        # into itself (a stack overflow on every link outside that tab, found in review 2026-11-07).
        files = native_sources()
        stack = files['Views/LibraryStack.swift']
        self.assertEqual(stack.count('NavigationLink(value: value) { label() }'), 2)
        self.assertNotIn('PushLink(value: value)', stack)
        self.assertIn('model.pushLibrary(AnyHashable(value))', stack)
        for name, text in files.items():
            if name.startswith('Views/') and name != 'Views/LibraryStack.swift':
                self.assertNotIn('NavigationLink(value:', text, name)
        page = files['Views/LibraryPage.swift']
        self.assertIn('LibraryStepView(step: step, pop: pop).id(step).modifier(BeneathStep(beneath: i < depth - 1))', page)
        self.assertIn('LibraryPage().modifier(BeneathStep(beneath: depth > 0))', page)

    def test_a_persons_chips_are_buttons_that_open_one_page_each(self):
        # Lane old-findings, W1: several links by value in one row of a List all fire on one tap on the
        # iPad, so a dictionary's chip on a person's or place's page pushed every dictionary's article
        # (Hitchcock's on top, eight Backs deep), and a related person's chip every one of the row. The
        # chips are buttons that open one page through the page's own closures.
        files = native_sources()
        chips = files['Views/LibraryViews.swift'].split('struct ArticlesNamed: View', 1)[1].split('\n}\n', 1)[0]
        sections = files['Views/StudyPanels.swift'].split('private func entitySections(', 1)[1].split('private func notesSection(', 1)[0]
        for name, text in (('ArticlesNamed', chips), ('entitySections', sections)):
            self.assertNotIn('PushLink', text, name)
            self.assertNotIn('NavigationLink', text, name)
        self.assertIn('Button { open(.article(a.id)) }', chips)
        self.assertIn('ArticlesNamed(name: item.name, open: pushPage)', sections)
        self.assertIn('Button { pushRelated(other) }', sections)
        # Onto the stack the page is in: a tab's or the popup's (pagePush), the Mac Library tab's, else its own.
        self.assertIn('if let pagePush { pagePush.page(page) }', sections)
        self.assertIn('else if libraryPushes { model.pushLibrary(AnyHashable(page)) }', sections)
        self.assertIn('else { openedPage = page }', sections)
        self.assertIn('model.pagePaths[pageTab, default: NavigationPath()].append(other)', sections)

    def test_dictionary_labels_come_from_the_library(self):
        # Lane dictionary-names: the static label knows only the hand-kept list, so a dictionary added
        # later showed its id ("quest-articles") on the badges, chips and the word study's card. Screens
        # and models ask the library (`openLibrary.dictionaryName`), which falls back to `sources`; the
        # static one is left to DebugScene's summary.
        files = native_sources()
        static = sorted(path for path, text in files.items()
                        if 'OpenLibrary.dictionaryName(' in text and path != 'Model/OpenLibrary.swift')
        self.assertEqual(static, ['App/DebugScene.swift'])
        for path in ('Views/LibraryViews.swift', 'Views/WordStudyViews.swift', 'Model/Citations.swift', 'Model/AskLibrarySearch.swift'):
            self.assertIn('openLibrary.dictionaryName(' if path != 'Model/Citations.swift' else 'library.dictionaryName(', files[path], path)

    def test_in_this_verse_isnt_coloured_as_a_passage_link(self):
        # Lane old-findings, W2: the word study's "In this verse" label is the verse the study was
        # opened from, not a link, so it doesn't take a passage link's colour.
        learner = native_sources()['Views/WordStudyLearnerViews.swift']
        section = learner.split('struct WordInThisVerseSection: View', 1)[1].split('\n}\n', 1)[0]
        self.assertNotIn('ContentKind.crossReference.color', section)
        self.assertIn('Text(here.label + "  ").font(Theme.label).foregroundColor(Theme.muted)', section)

    def test_greek_search_gives_the_try_examples_back_and_its_placeholder_is_one(self):
        # Lane old-findings, W3: the empty field's placeholder is the first Try example (one constant, so
        # it can't go back to a search that finds nothing), a cleared field is no search (the examples
        # come back), and the opening's query fills the field once, not each time the view comes back.
        files = native_sources()
        self.assertIn('static let examples = [placeholder,', files['Model/OriginalSearch.swift'])
        view = files['Views/OriginalSearchViews.swift']
        self.assertNotIn('G25 aorist imperative in John', view)
        self.assertIn('TextField(OriginalSearch.placeholder, text: $text)', view)
        body = view.split('struct OriginalSearchView: View', 1)[1].split('private var field:', 1)[0]
        appear = body.split('.onAppear {', 1)[1].split('\n        }\n', 1)[0]
        self.assertIn('guard !filled else { return }', appear)
        self.assertNotIn('request.query.isEmpty', appear)
        cleared = body.split('.onChange(of: text) {', 1)[1].split('\n        }\n', 1)[0]
        self.assertIn('request = Request(query: "", filter: .init())', cleared)
        # The same words asked again after the field was cleared open afresh: the page stays built
        # while its tab is open, so each ask is counted into the page's identity (the review's find).
        setter = (SOURCES / 'App/TabPagesModel.swift').read_text().split('var originalSearch: OriginalSearch.Opening? {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('originalAsks += 1', setter)
        self.assertIn('.id("\\(opening.id)#\\(model.originalAsks)")', (SOURCES / 'Views/TabPageViews.swift').read_text())

    def test_the_word_popup_uses_the_app_side_and_hands_over_its_model_stack(self):
        files = native_sources()
        popup = files['Views/WordStudyPopup.swift']
        # The app's room beside the box is a model value the box sets, not a preference gathered at the
        # root through the whole window at every update (lane speed-audit-9).
        self.assertIn('let appRoom = model.wordStudyAppRoom', popup)
        self.assertNotIn('overlayPreferenceValue', popup)
        self.assertIn('model.wordStudyAppRoom = room', files['Views/DrawingBeside.swift'])
        self.assertIn('beside ? CGRect(', files['Views/DrawingBeside.swift'])
        self.assertIn('width: appWidth, height: height) : nil', files['Views/DrawingBeside.swift'])
        self.assertIn('model.dismissWordStudySheet(presentation.id)', popup)
        self.assertIn('wordStudyPopup?.sheetToken == token', files['App/WordStudyModel.swift'])
        self.assertIn('model.setWordStudyCompact(compact)', popup)
        self.assertIn('var path = NavigationPath()', files['App/WordStudyModel.swift'])
        self.assertNotIn('@State private var path', popup)

    def test_word_popup_escape_is_scoped_and_does_not_take_pencil_input(self):
        files = native_sources()
        popup = files['Views/WordStudyPopup.swift']
        self.assertNotIn('.keyboardShortcut(.cancelAction)', popup)
        for required in ('event.window === window', 'window.attachedSheet == nil', 'UIKeyCommand.inputEscape',
                         'cancelsTouchesInView = false', 'delaysTouchesBegan = false',
                         'override func canPrevent', 'override func canBePrevented'):
            self.assertIn(required, popup)
        # Lane leaf-tabs: a box in a tab of its own (a sermon's or a leaf's) never takes Escape.
        self.assertIn('model.wordStudyPopup?.ownsEscape == true || inTab ? nil : .cancelAction', files['Views/DrawingSheet.swift'])
        self.assertIn('private var inTab: Bool { live.sermonUID != nil || live.leafTab != nil }', files['Views/DrawingSheet.swift'])
        done = files['Views/DrawingSheet.swift'].split('private var doneButton:', 1)[1].split('private var doneTitle:', 1)[0]
        self.assertIn('#if os(iOS)', done)
        self.assertIn('#else', done)
        self.assertIn('.keyboardShortcut(inTab ? nil : .cancelAction)', done, 'the Mac attached sheet keeps its own Escape')

    def test_ipad_word_popup_owns_a_real_keyboard_responder_and_yields_to_the_box(self):
        popup = native_sources()['Views/WordStudyPopup.swift']
        ios = popup.split('private struct WordStudyEscape: UIViewRepresentable', 1)[1]
        self.assertIn('override var canBecomeFirstResponder: Bool { ownsEscape }', ios)
        self.assertIn('override var keyCommands: [UIKeyCommand]?', ios)
        self.assertIn('@objc func wolWordStudyEscape(_ command: UIKeyCommand)', ios)
        focus = ios.split('func updateKeyboardFocus()', 1)[1].split('func uninstallCommand()', 1)[0]
        self.assertLess(focus.index('DispatchQueue.main.async'), focus.index('self.becomeFirstResponder()'))
        for required in ('window.isKeyWindow', 'self.ownsEscape', 'self.hasPresentedChild',
                         'self.isFirstResponder', 'self.resignFirstResponder()', 'self.keepsPopupInput'):
            self.assertIn(required, focus)
        self.assertIn('model?.wordStudyPopup?.id == popupID', ios, 'a queued old popup cannot steal keyboard focus')
        self.assertIn('return touchedPopupInput === input', ios)
        self.assertNotIn('bounds.contains(input.convert', ios, 'a covered editor is not popup input')
        self.assertIn('Self.ancestor(of: touch.view)', ios)
        self.assertIn('if keyboardOwnership != ownsEscape', ios, 'do not reclaim a popup field on every redraw')
        self.assertIn('target.becomeFirstResponder()', focus, 'give the box its keyboard if PencilKit has not taken it yet')
        self.assertIn('WOL_WORD_POPUP_ESCAPE_TRACE', ios)

    def test_word_studies_open_over_the_window_until_explicitly_promoted(self):
        files = native_sources()
        route = files['App/TabPagesModel.swift']
        study = files['App/WordStudyModel.swift']
        self.assertIn('if item.kind == .word', route)
        self.assertIn('wordStudyPopup', route)
        setter = route.split('var studying:', 1)[1].split('var vaultOpening:', 1)[0].split('set {', 1)[1]
        self.assertLess(setter.index('if let popup = wordStudyPopup'), setter.index('if item.kind == .word'),
                        'a person or place picked inside the popup joins Back too')
        self.assertNotIn('studyColumn.takesWordStudies', study)
        self.assertNotIn('openPage(.reference', study.split('func openWordStudyInNewTab', 1)[0])
        popup = files['Views/WordStudyPopup.swift']
        for forbidden in ('NSWindow(', 'NSPanel(', 'openWindow', 'onGeometryChange'):
            self.assertNotIn(forbidden, popup)
        self.assertIn('GeometryReader', popup)
        for identifier in ('wordStudyPopup', 'wordStudyPopup.close', 'wordStudyPopup.openInNewTab',
                           'wordStudyPopup.back', 'wordStudyPopup.dim'):
            self.assertIn('"' + identifier + '"', popup)
        root = files['Views/RootView.swift']
        self.assertIn('private var content: AnyView', root)
        self.assertIn('.modifier(WordStudyPopupHost())', root.split('var body: some View', 1)[0],
                      'join the popup host through AnyView before RootView’s long modifier chain')

    def test_regular_word_popup_hides_navigation_bars_on_its_pages_only(self):
        files = native_sources()
        popup = files['Views/WordStudyPopup.swift']
        self.assertIn('WordStudyPopupContent(state: popup, hidesNavigationBar: true)', popup)
        self.assertIn('.modifier(WordStudyPopupNavigationBar(hidden: hidesNavigationBar))', popup)
        self.assertIn('hidingNavigationBar: hidesNavigationBar', popup)
        self.assertIn('WordStudyPopupContent(state: popup, hidesNavigationBar: false)', files['Views/StudyPanels.swift'])
        parts = files['Views/SheetParts.swift'].split('struct WordStudyPopupNavigationBar:', 1)[1]
        self.assertIn('#if os(iOS)', parts)
        self.assertIn('if hidden', parts)
        self.assertIn('content.toolbar(.hidden, for: .navigationBar)', parts)
        destinations = files['Views/StudyPanels.swift'].split('func referenceDestinations(', 1)[1].split('struct ReferencePage:', 1)[0]
        self.assertIn('hidingNavigationBar: Bool = false', destinations)
        self.assertEqual(destinations.count('.modifier(WordStudyPopupNavigationBar(hidden: hidingNavigationBar))'), 4)
        self.assertIn('.navigationTitle(item.kind == .word ? "Word study" : item.name)', files['Views/StudyPanels.swift'])

    def test_destinations_outside_the_word_popup_close_it_before_navigation(self):
        files = native_sources()
        routes = (
            ('App/TabPagesModel.swift', 'func openPage(', 'tiles.open('),
            ('App/TabPagesModel.swift', 'var libraryOpening:', 'if openInReader(page)'),
            ('App/TabPagesModel.swift', 'var facsimileOpening:', 'tiles.replace('),
            ('App/TabPagesModel.swift', 'func openFromLibrary(', 'tiles.select('),
            ('App/BookSession.swift', 'func openBook(', 'switch placement'),
            ('App/LibraryTab.swift', 'func open(_ work: Catalog.Work', 'switch work.opens'),
            ('App/LibraryTab.swift', 'func openInBackground(', 'tiles.open('),
            ('App/LibraryTab.swift', 'func showFrontLibrary()', 'tiles.open('),
            ('App/LibraryTab.swift', 'func select(_ tab: ReaderTab)', 'switch tab'),
            ('App/AppModel.swift', 'func show(_ ref: PassageRef,', 'if search != nil || !bibleOnScreen'),
            ('App/AppModel.swift', 'func showBeside(', 'besideColumns ='),
            ('App/PassageTabs.swift', 'func openPassageTab(', 'tiles.open('),
            ('Model/BesideTabs.swift', 'func openBesideTab(', 'besideTabs.open('),
        )
        for name, opening, navigation in routes:
            before_navigation = files[name].split(opening, 1)[1].split(navigation, 1)[0]
            self.assertIn('closeWordStudyPopup()', before_navigation, name + ': ' + opening)

    def test_an_open_search_keeps_its_live_results_for_back(self):
        tiles = native_sources()['Views/TilesView.swift']
        built = tiles.split('private func builtPages(', 1)[1].split('// MARK:', 1)[0]
        self.assertIn('if model.tiles.contains(TabPage.search.id), !out.contains(TabPage.search.id)', built)
        self.assertIn('out.append(TabPage.search.id)', built)

    def test_promoting_a_word_popup_resets_the_reused_reference_tabs_path(self):
        study = native_sources()['App/WordStudyModel.swift']
        promote = study.split('func openWordStudyInNewTab()', 1)[1].split('/// Opens the study', 1)[0]
        self.assertIn('pagePaths[page.id] = NavigationPath()', promote)
        self.assertLess(promote.index('pagePaths[page.id] = NavigationPath()'), promote.index('openPage(page)'))

    def test_every_page_that_was_a_sheet_is_a_tab_on_the_mac_and_the_ipad(self):
        # Lane Every tab (docs/lanes/every-tab.md): Search, a word study, the vault, a Library page,
        # Drafts, Sermons I heard, Ready for Sunday and Ask my notes open as tabs; their sheets are the
        # iPhone's only (bound to the *Sheet state, which only the iPhone sets). A tab this app doesn't
        # know is kept and named, never read as the Bible's.
        files = native_sources()
        root = files['Views/RootView.swift']
        for gone in ('sheet(isPresented: $model.searching)', 'sheet(item: $model.studying', 'sheet(item: $model.vaultOpening)',
                     'sheet(isPresented: $model.browsingVault)', 'sheet(item: $model.libraryOpening)',
                     'sheet(isPresented: $model.reviewingDrafts)', 'sheet(isPresented: $model.browsingSermons)'):
            self.assertNotIn(gone, root)
        pages = files['App/TabPagesModel.swift']
        for flag in ('var searching: Bool', 'var studying: ReferenceData.Item?', 'var libraryOpening: OpenLibrary.Page?',
                     'var reviewingDrafts: Bool', 'var browsingSermons: Bool', 'var showingReadiness: Bool', 'var askingNotes: Bool'):
            self.assertIn(flag, pages)
        self.assertGreaterEqual(pages.count('if Device.isPhone'), 9, 'every page keeps its sheet on the iPhone only')
        tab = files['App/TilesModel.swift'].split('extension ReaderTab {', 1)[1].split('\n}', 1)[0]
        self.assertIn('else { self = .unknown(id) }', tab)
        self.assertNotIn('?? .bible', files['App/TabPagesModel.swift'])
        # A page's tab never relies on staying built: a topic study's unsaved words are kept per window
        # in recovery files (Codex, plan rounds 1-4), as Clippings' comments are.
        held = files['Views/TilesView.swift'].split('static func holdsWriting', 1)[1].split('\n    }', 1)[0]
        self.assertNotIn('TabPage', held)
        guide = files['Views/GuideViews.swift']
        self.assertIn('StudyDrafts.field(Store.folder', guide)
        self.assertIn('StudyDrafts.guide(Store.folder', guide)
        # Words typed over a field another window has since changed are refused, field by field
        # (Codex, branch review): never a save that rebases onto the newer text unseen.
        topics = files['Model/TopicStudies.swift']
        self.assertIn('if let expectedTitle, study.title != expectedTitle { throw TopicStudies.ChangedElsewhere() }', topics)
        self.assertIn('if let expectedIntroduction, study.introduction != expectedIntroduction { throw TopicStudies.ChangedElsewhere() }', topics)
        self.assertIn('host: host', guide)
        # The base a save is checked against is the text the field shows, taken when it's shown, never
        # at the first keystroke (Codex, branch round 2).
        self.assertIn('expectedTitle: over ? nil : titleBase', guide)
        self.assertIn('expectedIntroduction: over ? nil : introductionBase', guide)
        self.assertNotIn('titleFrom', guide)
        # In a page's tab, a page opened from it goes onto the tab's own stack (Back on the Mac).
        self.assertIn('.environment(\\.pagePush, PagePush(', files['Views/TabPageViews.swift'])

    def test_the_columns_things_are_tabs_on_the_mac_and_the_ipad(self):
        # Lane Every tab, E3: the column beside the text is the iPhone's only; on the Mac and the
        # iPad a commentary, Every work, handwriting, an outline and the tapped word are tabs (since
        # lane S1 beside the iPad's drawing box too: the tiles stand there, no column in the reader).
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        shows = reader.split('static func besideShows', 1)[1].split('\n    }', 1)[0]
        self.assertIn('!AppModel.columnsAreTabs else { return false }', shows)
        self.assertNotIn('columnInReader', reader)
        self.assertIn('model.linkedColumnShowing', reader)
        columns = (SOURCES / 'App/ColumnTabs.swift').read_text()
        self.assertIn('static var columnsAreTabs: Bool { !Device.isPhone }', columns)
        # Layouts keep the column in their own fields, with places in the tiles: no second copy
        # of a layout's commentaries (data safety 4).
        setups = (SOURCES / 'Model/StudySetups.swift').read_text()
        self.assertIn('Self.columnsAreTabs ? Self.withColumnPlaces(tiles) : tiles', setups)
        self.assertIn('if Self.columnsAreTabs { useWithColumnTabs(setup); return }', setups)
        # The device's own column is brought over once, under a key, never from a missing tab.
        self.assertIn('store.set(true, forKey: Self.columnsBroughtKey)', columns)

    def test_prayer_page_consumes_the_route_and_owns_the_name_prompt(self):
        page = (SOURCES / 'Views/PrayerViews.swift').read_text()
        window = (SOURCES / 'App/StudyWindows.swift').read_text()
        # One showingPrayer: since the tiles (decision 118) it's the active tile's, in TilesModel.swift.
        model = (SOURCES / 'App/AppModel.swift').read_text() + (SOURCES / 'App/TilesModel.swift').read_text()
        self.assertEqual(len(re.findall(r'var showingPrayer\s*[:=]', model)), 1)
        self.assertIn('route: model.prayerRoute, clearFilter: model.clearPrayerFilter', page)
        self.assertIn('.modifier(PrayerLinkPresenter())', page)
        self.assertNotIn('.modifier(PrayerLinkPresenter())', window)
        self.assertIn('PrayerHandCard(route: route)', page)
        self.assertIn('PrayerWall(snapshot: filtered', page)
        self.assertIn('snapshot?.filtered(for: route)', page)
        self.assertIn('Button("Clear filter", action: clearFilter)', page)

    def test_prayer_joins_use_shared_snapshots_and_rows_do_not_fetch_while_rendering(self):
        joins = (SOURCES / 'Views/PrayerJoinViews.swift').read_text()
        editors = (SOURCES / 'Views/PrayerJoinedEditors.swift').read_text()
        self.assertNotIn('model.actions.prayer(item.id)', joins)
        self.assertNotIn('model.actions.prayerPeople()', joins)
        self.assertIn('snapshot?.itemsByUID[item.id]', joins)
        self.assertIn('snapshot?.people', editors)
        rows = (SOURCES / 'Views/QuestionViews.swift').read_text()
        row_rendering = rows.split('struct QuestionRow: View {', 1)[1].split('.frontTask(id:', 1)[0]
        self.assertNotIn('Self.place(item, model: model)', row_rendering)
        thumbnail_rendering = rows.split('struct QuestionThumbnail: View {', 1)[1].split('.frontTask(id:', 1)[0]
        self.assertNotIn('model.actions.drawing(', thumbnail_rendering)
        answers = rows.split('private var answerLines:', 1)[1].split('private var actions:', 1)[0]
        self.assertNotIn('model.actions.note(', answers)
        self.assertNotIn('model.heading(', answers)

    def test_library_search_fields_query_after_a_pause_not_in_their_body(self):
        # The topic and article fields ran their SQLite search in the view's body, on the main
        # actor, at every keystroke and every redraw (wol-1015-topic-search-in-body). They search
        # in a .task(id:) after a pause, on a worker (OpenLibrary.topicsNamed, articlesTitled).
        views = (SOURCES / 'Views/LibraryViews.swift').read_text()
        for name, query in (('TopicSearchField', 'findTopics('), ('ArticleSearchField', 'findArticles(')):
            field = views.split(f'struct {name}: View {{', 1)[1].split('\nstruct ', 1)[0]
            self.assertFalse(query in field, f'{name} runs {query}) itself')
            self.assertTrue('.task(id:' in field and 'LatestSearch.run(' in field, f'{name} searches after a pause')
        # The Library's one search names subjects and topics the same way (lane Topics, 2026-10-20).
        page = (SOURCES / 'Views/LibraryPage.swift').read_text()
        self.assertFalse('findTopics(' in page or 'subjects.named(' in page, 'the Library page looks up subjects or topics in its body')
        self.assertTrue('namedLater(' in page and 'topicsNamed(' in page and 'LatestSearch.run(' in page,
                        'the Library page looks up subjects and topics after a pause, on a worker')

    def test_search_and_library_lookups_run_after_a_pause_not_in_their_body(self):
        # Lane reader-fixes (W1-15, wol-1015-library-body-queries): the Search page searched the
        # Bible on the main actor and named its topics in its body, again at every redraw; the
        # Library page looked inside the books and worked out the works citing a passage in its
        # body; a dictionary's or an index's page filtered its entries in its body at every
        # keystroke; the Journeys list read every route in its body. Each runs in a .task(id:)
        # through LatestSearch, on a worker, and keeps its last answer until a newer one is ready.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        search = root.split('struct SearchSheet: View {', 1)[1].split('\nstruct ', 1)[0].split('\n#if', 1)[0]
        for query in ('findTopics(', 'model.library.search('):
            self.assertFalse(query in search, f'the Search page runs {query}) on the main actor')
        self.assertTrue('.task(id:' in search and 'LatestSearch.run(' in search, 'the Search page searches on a worker')
        page = (SOURCES / 'Views/LibraryPage.swift').read_text()
        library = page.split('struct LibraryPage: View {', 1)[1].split('\nstruct ', 1)[0]
        for query in ('classicBooks.search(', 'commentariesOn(model', 'worksCiting(model'):
            self.assertFalse(query in library, f'the Library page runs {query}) on the main actor')
        work = page.split('struct LibraryWorkPage: View {', 1)[1].split('\nstruct ', 1)[0]
        self.assertFalse('openLibrary.entries(' in work, "a work's page filters its entries in its body")
        self.assertTrue('LatestSearch.run(' in work, "a work's page filters its entries after a pause, on a worker")
        atlas = (SOURCES / 'Views/AtlasViews.swift').read_text()
        journeys = atlas.split('struct JourneyList: View {', 1)[1].split('\nstruct ', 1)[0]
        self.assertFalse('Atlas.routes(' in journeys, 'the Journeys list reads every route in its body')

    def test_reader_fixes_branch_review_holds(self):
        # The branch review of lane reader-fixes (2026-10-22). P2-1: the Library page showed "Nothing
        # here" for a passage's first look-up, and the last passage's works for a new one, while
        # its works were being found. P2-3: the Search page didn't search the same words again when
        # submitted again. P2-4: the Journeys page said "Journeys" twice.
        page = (SOURCES / 'Views/LibraryPage.swift').read_text()
        library = page.split('struct LibraryPage: View {', 1)[1].split('\nstruct ', 1)[0]
        self.assertFalse('citing?.works ?? []' in library, "a passage shows another passage's works, or none, while looking")
        self.assertTrue('citing?.key == passage.formatted' in library, "a passage's works are its own")
        root = (SOURCES / 'Views/RootView.swift').read_text()
        search = root.split('struct SearchSheet: View {', 1)[1].split('\nstruct ', 1)[0].split('\n#if', 1)[0]
        self.assertFalse('.task(id: searched)' in search or 'words != answered' in search, 'the same words submitted again search again')
        atlas = (SOURCES / 'Views/AtlasViews.swift').read_text()
        self.assertFalse('PageSection(title: "Journeys"' in atlas, 'the Journeys page names itself once')
        # Round 2: the Search tab coming back (its state kept) doesn't search again what it answered,
        # and a passage's look-up that fails stops its spinner and says so.
        self.assertTrue('searches != answeredSearch' in search, 'the Search tab reappearing searches its words again')
        self.assertTrue('Couldn’t look this passage up' in library and 'citingFailed' in library,
                        "a failed look-up of a passage's works spins for ever")

    def test_ask_my_notes_matches_its_words_on_a_worker(self):
        # wol-1016-ask-search-worker: Ask's search ran the notes list's whole search (every note's,
        # highlight's and prayer's words put together and matched) on the main actor for each
        # question. It reads the study into a snapshot of plain values once after each change
        # (AppModel.searchSnapshot) and matches each question's words on a worker.
        ask = (SOURCES / 'Model/AskMyNotes.swift').read_text()
        search = ask.split('final class StudyNotesSearch: AskSearching {', 1)[1].split('\n    /// Search by meaning for these words', 1)[0]
        for call in ('notesMatching(', 'highlightsMatching(', 'allPrayers()'):
            self.assertFalse(call in search, f'Ask my notes runs {call}) on the main actor')
        self.assertTrue('searchSnapshot()' in search and 'LatestSearch.onWorker' in search, 'Ask matches a snapshot on a worker')

    def test_handwriting_export_and_search_by_meaning_stay_off_the_main_actor(self):
        # The export sheet drew the whole file on the main actor (wol-1015-handwriting-export-main-thread):
        # HandwritingExport.make draws it on a worker. Search by meaning showed an older search's
        # answer over a newer one's (wol-1015-meaning-search-stale-result): LatestSearch.run keeps
        # only the search still wanted. Both behaviours are tested in Swift (HandwritingExportTests,
        # LatestSearchTests); these views aren't in that test target.
        sheet = (SOURCES / 'Views/HandwritingExportSheet.swift').read_text()
        self.assertFalse('Export.file(' in sheet, 'the export sheet draws the file on the main actor')
        self.assertTrue('Export.prepared(' in sheet, 'the export sheet makes the file with HandwritingExport.make')
        meaning = (SOURCES / 'Views/MeaningViews.swift').read_text()
        self.assertTrue('LatestSearch.run(' in meaning, 'search by meaning keeps only the newest search')
        self.assertFalse('found = try await' in meaning, 'search by meaning shows whatever search finished last')


    def test_the_export_sheet_saves_and_prints_the_file_it_made(self):
        # The choices stay live while a long file is drawn; the sheet saved the finished bytes under the
        # format picked since (PDF bytes as a .png) and printed on the paper picked since
        # (wol-1015-export-sheet-options-race). It goes by the choices the file was made with.
        sheet = (SOURCES / 'Views/HandwritingExportSheet.swift').read_text()
        self.assertNotIn('contentType: options.format.contentType', sheet, 'Save… takes the kind of file from the picker')
        printing = sheet.split('private func printSheets', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('options.', printing.replace('made.options', ''), 'Print… reads the choices as they are now')
        self.assertIn('.disabled(making)', sheet.split('Picker("Format"', 1)[1].split('Text(options.format.detail)', 1)[0],
                      'the format can change while the file is made')

    def test_the_layout_check_catches_the_drawing_box_and_today(self):
        # The drawing box before 2fcc548 and Today before 22d2cae, cut down; then each as it was fixed.
        box = '\n'.join([
            'struct DrawingSheet: View {',
            '    @State private var boxWidth: CGFloat = 1000',
            '    var body: some View {',
            '        VStack(spacing: 0) {',
            '            header',
            '            toolbar',
            '        }',
            '        .background(Theme.window)',
            '        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { boxWidth = $0 }',  # 9
            '    }',
            '    private var toolbar: some View {',
            '        VStack {',
            '            if boxWidth >= 860 { wideRow } else if boxWidth >= 720 { oneRow } else { narrowRows }',  # 13
            '        }',
            '    }',
            '}',
        ])
        today = '\n'.join([
            'struct TodayView: View {',
            '    @State private var width: CGFloat = 0',
            '    var body: some View {',
            '        ScrollView {',
            '            TodayPage(width: width)',  # 5
            '        }',
            '        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }',  # 7
            '        .background(Theme.window)',
            '    }',
            '}',
        ])
        self.assertEqual(measured_layouts({'DrawingSheet.swift': box}), [('DrawingSheet.swift', 'DrawingSheet', 'boxWidth', 13, 9)])
        self.assertEqual(measured_layouts({'TodayView.swift': today}), [('TodayView.swift', 'TodayView', 'width', 5, 7)])
        fixed_box = box.replace('        .background(Theme.window)', '        .frame(minWidth: 0, maxWidth: .infinity)\n        .background(Theme.window)')
        fixed_today = today.replace('        ScrollView {\n            TodayPage(width: width)\n        }',
                                    '        GeometryReader { geometry in\n            ScrollView { TodayPage(width: geometry.size.width) }\n        }')
        self.assertEqual(measured_layouts({'DrawingSheet.swift': fixed_box, 'TodayView.swift': fixed_today}), [])
        # Only maxWidth: a page wider than its offer still measures itself (WordStudyPage).
        self.assertEqual(len(measured_layouts({'DrawingSheet.swift': box.replace('.background(Theme.window)', '.frame(maxWidth: .infinity)')})), 1)

    def test_the_layout_check_tells_measured_content_from_the_space_offered(self):
        source = '\n'.join([
            'struct Pills: View {',                                   # measured from a background: caught
            '    @State private var tall = false',
            '    var body: some View {',
            '        content',
            '            .background { GeometryReader { geo in Color.clear.onAppear { tall = geo.size.height > 300 } } }',  # 5
            '            .frame(height: tall ? 300 : nil)',             # 6
            '    }',
            '}',
            'struct HeightKey: PreferenceKey {',
            '    static var defaultValue: CGFloat = 0',
            '    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }',
            '}',
            'struct FocusKey: PreferenceKey {',
            '    static var defaultValue = false',
            '    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = nextValue() }',
            '}',
            'struct Rows: View {',                                     # a size preference: caught
            '    @State private var height: CGFloat = 0',
            '    @State private var focused = false',
            '    private var compact: Bool { focused }',
            '    var body: some View {',
            '        VStack { rows }',
            '            .onPreferenceChange(HeightKey.self) { height = $0 }',  # 23
            '            .onPreferenceChange(FocusKey.self) { focused = $0 }',  # a Bool, not a size
            '            .frame(height: height)',                     # 25
            '            .padding(compact ? 0 : 8)',
            '    }',
            '}',
            'struct Fitted: View {',                                   # a scroll view fit to its content: fine
            '    @State private var cardsHeight: CGFloat = 0',
            '    @State private var menuWidth: CGFloat = 0',
            '    @State private var width: CGFloat = 0',
            '    var body: some View {',
            '        ScrollView {',
            '            cards()',
            '                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { cardsHeight = $0 }',
            '        }',
            '        .frame(height: min(cardsHeight, 400))',
            '        GeometryReader { geo in',
            '            let half = menuWidth / 2',
            '            Menu().onGeometryChange(for: CGFloat.self) { $0.size.width } action: { menuWidth = $0 }',
            '                .position(x: half * 2 > geo.size.width ? geo.size.width / 2 : half, y: 0)',
            '        }',
            '        Row()',
            '            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }',
            '            .frame(width: 80)',
            '            .onTapGesture { if width > 300 { open() } }',
            '    }',
            '}',
            'struct Root: View {',                                     # the split view fills the window
            '    @State private var window = CGSize.zero',
            '    var body: some View {',
            '        NavigationSplitView { Sidebar() } detail: { Detail() }',
            '            .onGeometryChange(for: CGSize.self) { $0.size } action: { window = $0 }',
            '            .navigationSplitViewColumnWidth(window.width > 900 ? 400 : 300)',
            '    }',
            '}',
            'struct Waived: View {',
            '    @State private var width: CGFloat = 0',
            '    var body: some View {',
            '        Row(compact: width < 300)  // offered-space: Row lays out at a fixed width whatever compact is',
            '            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }',
            '    }',
            '}',
        ])
        self.assertEqual(measured_layouts({'Views.swift': source}),
                         [('Views.swift', 'Pills', 'tall', 6, 5), ('Views.swift', 'Rows', 'height', 25, 23)])

    def test_no_layout_chosen_from_a_measured_size(self):
        found = {(str(path), view, state): (read, written) for path, view, state, read, written in measured_layouts(native_sources())}
        new = [f'WordsOfLife/{path}:{read}: {view}.{state} chooses the layout, measured at line {written}'
               for (path, view, state), (read, written) in sorted(found.items()) if (path, view, state) not in MEASURED_LAYOUT_KNOWN]
        self.assertEqual(new, [], MEASURED_LAYOUT)
        self.assertEqual(sorted(set(MEASURED_LAYOUT_KNOWN) - set(found)), [],
                         'Fixed, or moved: take it off MEASURED_LAYOUT_KNOWN in tests/test_native_source.py')

    def test_the_content_shape_check_catches_the_rounded_pill_and_card(self):
        # PillButtonStyle and the Left-off card before 06450dd, then the shapes that hit-test where drawn.
        source = '\n'.join([
            'struct PillButtonStyle: ButtonStyle {',
            '    func makeBody(configuration: Configuration) -> some View {',
            '        let shape = RoundedRectangle(cornerRadius: Theme.controlRadius, style: .continuous)',
            '        return configuration.label',
            '            .background(fill, in: shape)',
            '            .contentShape(shape)',                                                          # 6
            '    }',
            '}',
            'struct LeftOffCard: View {',
            '    private var card: some Shape { RoundedRectangle(cornerRadius: 8) }',
            '    var body: some View {',
            '        Button { open() } label: { words }',
            '            .contentShape(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))',  # 13
            '        Text("a").contentShape(.rect(cornerRadius: 8))',                                    # 14
            '        Text("b").contentShape(.interaction, UnevenRoundedRectangle(topLeadingRadius: 4))',  # 15
            '        Text("c").contentShape(card)',                                                      # 16
            '        // .contentShape(RoundedRectangle(cornerRadius: 4)) is a comment',
            '        Text("d").contentShape(Rectangle())',
            '        Text("e").contentShape(Capsule())',
            '        Text("f").contentShape(.interaction, Rectangle())',
            '        Text("g").contentShape(Circle())',
            '        Text("h").contentShape(.rect)',
            '    }',
            '}',
        ])
        self.assertEqual(rounded_content_shapes({'Theme.swift': source}), [('Theme.swift', n) for n in (6, 13, 14, 15, 16)])

    def test_the_content_shape_check_reads_a_name_in_its_own_type(self):
        # A name is what its own view (or the block it's used in) says, even declared after its use;
        # another view's `shape` is nothing to do with it (Codex's review of 5049ba6).
        source = '\n'.join([
            'struct Chip: View {',
            '    var body: some View {',
            '        let shape = RoundedRectangle(cornerRadius: 6)',
            '        Text("a").background(shape.fill(.red)).contentShape(Rectangle())',
            '    }',
            '}',
            'struct Row: View {',
            '    var body: some View {',
            '        Text("b").contentShape(shape)',                     # its own rectangle: fine
            '    }',
            '    private var shape: Rectangle { Rectangle() }',
            '}',
            'struct Card: View {',
            '    var body: some View {',
            '        Text("c").contentShape(shape)',                     # 15: its own, declared below
            '    }',
            '    private var shape: some Shape { RoundedRectangle(cornerRadius: 4) }',
            '}',
            'struct Pill: View {',
            '    let shape: AnyShape',
            '    var body: some View {',
            '        let shape = RoundedRectangle(cornerRadius: 4)',
            '        Text("d").contentShape(shape)',                     # 23: the local one, not the property
            '    }',
            '}',
        ])
        self.assertEqual(rounded_content_shapes({'Views.swift': source}), [('Views.swift', 15), ('Views.swift', 23)])

    def test_no_rounded_content_shapes(self):
        found = [f'WordsOfLife/{path}:{line}' for path, line in rounded_content_shapes(native_sources())]
        self.assertEqual(found, [], ROUNDED)

    def test_the_canvas_delegate_check_catches_a_canvas_that_is_its_own_delegate(self):
        # Lane 4's page canvas, as it was before WritingCanvas.Watcher (it never reached Git), and others.
        source = '\n'.join([
            'final class WritingCanvas: PKCanvasView, PKCanvasViewDelegate {',
            '    override init(frame: CGRect) {',
            '        super.init(frame: frame)',
            '        delegate = self',                                    # 4: the stack overflow
            '        let tap = UITapGestureRecognizer()',
            '        tap.delegate = self',                                # a tap's delegate: fine
            '    }',
            '    private final class Lane: UIScrollView {',
            '        func start() { delegate = self }',                   # a nested scroll view: fine
            '    }',
            '}',
            'final class FacingCanvas: WritingCanvas {',
            '    func reset() { self.delegate = self }',                  # 13: a canvas through a subclass
            '}',
            'extension WritingCanvas {',
            '    func again() { super.delegate = self }',                 # 16
            '}',
            'final class TypingBox: UITextView, UITextViewDelegate {',
            '    init() { super.init(frame: .zero, textContainer: nil); delegate = self }',  # not a canvas: fine
            '}',
            'func make(watcher: Watcher) {',
            '    let canvas = PKCanvasView()',
            '    canvas.delegate = canvas',                               # 23
            '    canvas.delegate = watcher',
            '    // canvas.delegate = canvas in a comment',
            '}',
        ])
        self.assertEqual(self_delegating_canvases({'Canvas.swift': source}), [('Canvas.swift', n) for n in (4, 13, 16, 23)])

    def test_the_canvas_delegate_check_needs_a_canvas_in_code(self):
        # Only a receiver that is a PKCanvasView (or a subclass) counts, and never in a comment (Codex's
        # review of 5049ba6: a text view made its own delegate, and a block comment, were reported).
        source = '\n'.join([
            'final class Note: UITextView, UITextViewDelegate {',
            '    func start() { let view = self; view.delegate = view }',  # a text view: fine
            '}',
            'final class Ink: PKCanvasView {',
            '    func start() { let me = self; me.delegate = me }',        # 5
            '}',
            '/* canvas.delegate = canvas, in a block comment */',
            'func make(_ given: Ink, scroll: UIScrollView) {',
            '    let canvas = PKCanvasView(frame: .zero)',
            '    canvas.delegate = canvas',                               # 10
            '    given.delegate = given',                                 # 11
            '    scroll.delegate = scroll',                               # a scroll view: fine
            '    let typed = makeView() as! Ink',
            '    typed.delegate = typed',                                 # 14
            '    let unknown = makeView()',
            '    unknown.delegate = unknown',                             # not known to be a canvas
            '}',
        ])
        self.assertEqual(self_delegating_canvases({'Canvas.swift': source}), [('Canvas.swift', n) for n in (5, 10, 11, 14)])

    def test_no_canvas_is_its_own_delegate(self):
        files = native_sources()
        # Lane N1 retired WritingCanvas and renamed BibleInkCanvas: the page's one canvas is PageCanvas.
        self.assertTrue({'PageCanvas'} <= canvas_classes(files))
        found = [f'WordsOfLife/{path}:{line}' for path, line in self_delegating_canvases(files)]
        self.assertEqual(found, [], OWN_DELEGATE)

    def test_the_responder_check_catches_the_ink_hang(self):
        # ChapterText before aa1d0a8, cut down: updateUIView calls showInk, which turns selection off.
        old = '\n'.join([
            'struct ChapterText: UIViewRepresentable {',
            '    func updateUIView(_ view: UITextView, context: Context) {',
            '        if let quoting = view as? QuotingTextView { context.coordinator.showInk(ink, in: quoting) }',
            '    }',
            '    final class Coordinator: NSObject, UITextViewDelegate {',
            '        func showInk(_ ink: ChapterInk?, in view: QuotingTextView) {',
            '            let active = ink?.active ?? false',
            '            if view.isSelectable == active { view.isSelectable = !active }',  # 8
            '        }',
            '    }',
            '}',
        ])
        self.assertEqual(responder_changes_in_updates({'ChapterText.swift': old}),
                         [('ChapterText.swift', 8, 'updateUIView', 'showInk', 'if view.isSelectable == active { view.isSelectable = !active }')])
        fixed = old.replace('            if view.isSelectable == active { view.isSelectable = !active }', '\n'.join([
            '            if view.isSelectable == active {',
            '                DispatchQueue.main.async { [weak view] in',
            '                    guard let view, view.isSelectable == active else { return }',
            '                    view.isSelectable = !active',
            '                }',
            '            }',
        ]))
        self.assertEqual(responder_changes_in_updates({'ChapterText.swift': fixed}), [])

    def test_the_responder_check_leaves_changes_made_later_or_kept(self):
        source = '\n'.join([
            'struct Field: UIViewRepresentable {',
            '    func updateUIView(_ field: UITextField, context: Context) {',
            '        if focused { field.becomeFirstResponder() }',           # 3
            '        Task { @MainActor in field.resignFirstResponder() }',
            '        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { field.becomeFirstResponder() }',
            '    }',
            '    func focus(_ field: UITextField) { field.becomeFirstResponder() }',  # not called from the update
            '}',
            'struct Words: UIViewRepresentable {',
            '    func updateUIView(_ view: UITextView, context: Context) {',
            '        let selection = view.selectedRange',
            '        view.text = text',
            '        view.selectedRange = selection',                       # put back after the text changed
            '        jump(view)',
            '    }',
            '    private func jump(_ view: UITextView) {',
            '        view.selectedRange = NSRange(location: 0, length: 0)',  # 17: moved
            '    }',
            '}',
            'struct Page: NSViewRepresentable {',
            '    func updateNSView(_ view: NSTextView, context: Context) {',
            '        view.window?.makeFirstResponder(view)',                # 22
            '    }',
            '}',
        ])
        self.assertEqual([(line, update, function) for _, line, update, function, _ in responder_changes_in_updates({'F.swift': source})],
                         [(3, 'updateUIView', 'updateUIView'), (17, 'updateUIView', 'jump'), (22, 'updateNSView', 'updateNSView')])

    def test_the_responder_check_leaves_callbacks_that_run_later(self):
        # ChapterText's `quoting.turn` is kept and runs on a swipe, not in the update (Codex's review of
        # 5049ba6): a closure stored or handed on as a callback isn't read, nor what it calls. Blocks
        # (if, for, defer) and closures run there and then (forEach, performWithoutAnimation) are.
        source = '\n'.join([
            'struct ChapterText: UIViewRepresentable {',
            '    func updateUIView(_ view: UITextView, context: Context) {',
            '        if let quoting = view as? QuotingTextView {',
            '            quoting.turn = { [weak view, coordinator = context.coordinator] direction in',
            '                if let view { view.becomeFirstResponder(); coordinator.turn(direction, in: view) }',
            '            }',
            '            quoting.onKey = { _ in context.coordinator.focus(view) }',
            '            button.addAction(UIAction { _ in view.resignFirstResponder() }, for: .touchUpInside)',
            '            observer = NotificationCenter.default.addObserver(forName: .x, object: nil, queue: .main) { _ in',
            '                view.resignFirstResponder()',
            '            }',
            '            quoting.subviews.forEach { $0.resignFirstResponder() }',          # 12: runs now
            '            UIView.performWithoutAnimation { view.becomeFirstResponder() }',  # 13: runs now
            '        }',
            '        defer { view.isSelectable = true }',                                  # 15: at the update's end
            '    }',
            '    final class Coordinator {',
            '        func turn(_ direction: Int, in view: UITextView) { view.resignFirstResponder() }',
            '        func focus(_ view: UITextView) { view.becomeFirstResponder() }',
            '    }',
            '}',
        ])
        self.assertEqual([line for _, line, *_ in responder_changes_in_updates({'ChapterText.swift': source})], [12, 13, 15])

    def test_the_selection_exemption_is_only_for_a_restore_after_new_text(self):
        # Only the same view's saved selection put back after its text was replaced is kept. Before
        # (Codex's review of 5049ba6) any earlier new text let a later change through: ChapterText's
        # deselection without its main-queue hop passed. AppKit's setSelectedRange counts too.
        source = '\n'.join([
            'struct Chapter: UIViewRepresentable {',
            '    func updateUIView(_ view: UITextView, context: Context) {',
            '        if changed {',
            '            let selected = reveal ?? view.selectedRange',
            '            view.attributedText = layout.text',
            '            view.selectedRange = selected',                                   # put back: fine
            '        }',
            '        if deselect {',
            '            view.selectedRange = NSRange(location: view.selectedRange.location, length: 0)',  # 9
            '        }',
            '        let other = note.selectedRange',
            '        view.text = text',
            '        view.selectedRange = other',                                          # 13: another view's
            '        let caret = view.selectedRange',
            '        view.text = text',
            '        let place = min(caret.location, length)',
            '        view.selectedRange = NSRange(location: place, length: 0)',            # the caret put back: fine
            '    }',
            '}',
            'struct Page: NSViewRepresentable {',
            '    func updateNSView(_ view: NSTextView, context: Context) {',
            '        let selection = view.selectedRange()',
            '        view.string = text',
            '        view.setSelectedRange(selection)',                                    # put back: fine
            '        view.setSelectedRange(NSRange(location: 0, length: 0))',              # 25
            '    }',
            '}',
        ])
        self.assertEqual([line for _, line, *_ in responder_changes_in_updates({'Chapter.swift': source})], [9, 13, 25])

    def test_no_responder_changes_inside_updates(self):
        found = responder_changes_in_updates(native_sources())
        new = [f'WordsOfLife/{path}:{line}: {text} ({update} → {function})' for path, line, update, function, text in found
               if (str(path), text) not in RESPONDER_KNOWN]
        self.assertEqual(new, [], RESPONDER)
        self.assertEqual(sorted(set(RESPONDER_KNOWN) - {(str(path), text) for path, _, _, _, text in found}), [],
                         'Fixed, or changed: take it off RESPONDER_KNOWN in tests/test_native_source.py')

    def test_the_cloudkit_check_catches_unsafe_models(self):
        source = '\n'.join([
            '@Model',
            'final class Good {',
            '    var uid: String = ""',
            '    var note: String?',
            '    @Attribute(.allowsCloudEncryption) var body: String = ""',
            '    @Attribute(.externalStorage) var data: Data = Data()',
            '    @Transient var cache: [String: Int]',
            '    var computed: Int { 1 }',
            '    static var shared: Int',
            '    @Relationship(deleteRule: .nullify, inverse: \\Folder.goods) var folder: Folder?',
            '    var count: Int = 0 { didSet { changed = true } }',
            '    init(uid: String) { self.uid = uid; var local: Int }',
            '}',
            '@Model final class Folder {',
            '    var goods: [Good]?',
            '    var name = ""',
            '}',
            '@Model',
            'final class Bad {',
            '    var uid: String',                                    # 20
            '    @Attribute(.unique) var key: String = ""',           # 21
            '    @Attribute(.unique, originalName: "k")',
            '    var key2: String = ""',                              # 23
            '    @Relationship var tags: [Tag] = []',                 # 24
            '    var owner: Folder?',                                 # 25
            '    var total: Int { didSet { changed = true } }',       # 26
            '    #Unique<Bad>([\\.uid])',                             # 27
            '}',
            '@Model final class Tag { var name: String = "" }',
        ])
        self.assertEqual(sorted((line, model, problem) for _, line, model, problem in cloudkit_problems({'Models.swift': source})), [
            (20, 'Bad', 'uid has no default'),
            (21, 'Bad', 'key is unique'),
            (23, 'Bad', 'key2 is unique'),
            (24, 'Bad', 'tags is a relationship that isn\'t optional'),
            (24, 'Bad', 'tags is a relationship with no inverse'),
            (25, 'Bad', 'owner is a relationship with no inverse'),
            (26, 'Bad', 'total has no default'),
            (27, 'Bad', '#Unique'),
        ])

    def test_the_cloudkit_check_rejects_a_deny_delete_rule(self):
        # CloudKit can't take `.deny` (Codex's review of 5049ba6); the other rules can.
        source = '\n'.join([
            '@Model final class Folder {',
            '    var items: [Item]?',
            '    var kept: [Item]?',
            '}',
            '@Model',
            'final class Item {',
            '    @Relationship(deleteRule: .deny, inverse: \\Folder.items) var folder: Folder?',   # 7
            '    @Relationship(deleteRule: .nullify, inverse: \\Folder.kept) var keeper: Folder?',
            '}',
        ])
        self.assertEqual([(line, model, problem) for _, line, model, problem in cloudkit_problems({'Models.swift': source})],
                         [(7, 'Item', 'folder has deleteRule .deny, which CloudKit can\'t take')])

    def test_every_model_is_cloudkit_safe(self):
        files = native_sources()
        stored, _ = model_values(files)
        # The check reads the models (so it can't pass by reading nothing).
        self.assertGreaterEqual(len({model for model, _ in stored}), 60)
        self.assertEqual(stored[('Note', 'uid')][4:], ('String', False, True))
        self.assertEqual(stored[('Note', 'highlightUID')][4:], ('String?', True, False))
        self.assertNotIn(('Note', 'anchor'), stored)  # computed
        found = [f'WordsOfLife/{path}:{line}: {model}.{problem}' for path, line, model, problem in cloudkit_problems(files)]
        self.assertEqual(found, [], CLOUDKIT)

    def test_one_library_and_books_in_tabs(self):
        """Decision 115: the Library is a tab, and a reader work never opens first in a sheet. The
        book shelf's six names, the Open library page and Remove from Reading (which deleted a
        reading place) stay gone; a classic book's or Spurgeon's page asked for as a library page
        is routed to its reader tab."""
        files = native_sources()
        gone = re.compile(r'\b(struct BookShelfSheet|choosingBook|struct LibraryBrowsePage|case browse|func forgetReading|'
                          r'Remove from Reading|struct ReadingTabs)\b')
        found = [f'WordsOfLife/{path}:{n}' for path, text in files.items()
                 for n, line in enumerate(text.splitlines(), 1) if gone.search(line)]
        self.assertEqual(found, [], 'the Library tab replaced these (docs/lanes/library.md)')
        # A Library page asked for opens as its tab since lane Every tab (App/TabPagesModel.swift).
        model = files['App/TabPagesModel.swift']
        start = model.index('var libraryOpening: OpenLibrary.Page?')
        self.assertIn('openInReader(page)', model[start:start + 900], 'library pages that are a reader work open in its tab')
        tab = files['App/LibraryTab.swift']
        for case in ('case .book(let book, let section, let at):', 'case .sermon(let id, let at):'):
            self.assertIn(case, tab)
        # Reading places are never deleted to take a book off the list: Finished keeps them.
        session = files['App/BookSession.swift']
        self.assertIn('StudyActions.mergeFinish(into: place, from: extras)', session)
        self.assertEqual(session.count('context.delete('), 1, 'only the duplicate cleanup deletes a place copy')


    def test_what_is_drawn_on_the_band_takes_the_bands_colours(self):
        """docs/lanes/olive.md, O4: under a binding with a cover (Olive) the tab strips sit on its
        plate. Whatever is drawn straight on that band (the sidebar button, the active tile's
        sign, the tip on dragging tabs, the Sermon pill, Hide Other Tiles, +, the band's rule)
        takes Theme's band colours, so none of it is the accent on the plate, where it is lost.
        A new control in a strip fails here until it does."""
        files = native_sources()
        tabs = files['Views/BookTabs.swift']
        starts = [(m.start(), m.group(1)) for m in re.finditer(
            r'^(?:private |fileprivate )?(?:struct|enum|final class|class|extension) (\w+)', tabs, re.MULTILINE)]
        bodies = {name: tabs[a:b] for (a, name), (b, _) in zip(starts, starts[1:] + [(len(tabs), '')])}
        allowed = {'Theme.band', 'Theme.bandAccent', 'Theme.bandMuted', 'Theme.bandFaint', 'Theme.bandWash',
                   'Theme.bandRule', 'Theme.bandScheme'}
        for name in ('TileStrip', 'DragTabsTip', 'TilePill', 'HideOtherTilesButton'):
            used = set(re.findall(r'Theme\.\w+', bodies[name]))
            self.assertEqual(used - allowed, set(), f'{name} is drawn on the band: Theme.band* only')
        self.assertIn('.environment(\\.colorScheme, Theme.bandScheme(scheme))', bodies['TileStrip'],
                      "the active tile's sign shows its pale side on a cover")
        theme = files['Views/Theme.swift']
        self.assertIn('static var onCover: Bool { LookChoice.shared.currentBinding.cover && !Device.isPhone }', theme,
                      'the iPhone keeps the Background')
        # The Bible's margin is the band too, and nothing else: the Background stays the paper of
        # Today, the Library, Prayer and Memory (a green Background is the pitch's no-go).
        users = sorted(path for path, text in files.items() if re.search(r'Theme\.band\b', text))
        self.assertEqual(users, ['Views/BookTabs.swift', 'Views/ReaderView.swift'])
        self.assertIn('AnyShapeStyle(Theme.band)', files['Views/ReaderView.swift'])
        # Behind the iPad's status bar the Background stays: its dark clock can't be read on the plate.
        self.assertIn('.safeAreaInset(edge: .top, spacing: 0) { AcrossDevicesBanner() }', files['Views/RootView.swift'])
        self.assertNotIn('.background(Theme.band)', files['Views/RootView.swift'])
        # The stitched edge is the cover's, on the sidebar's plate only (O3).
        self.assertIn('.background { if Theme.onCover { CoverStitch()', files['Views/RootView.swift'])
        # A place to let a tab go on a strip is drawn on the band as well, refused or not, and what
        # crosses the band takes a colour that reads on it: a tile line and its handle, the count
        # on a dragged tab (the branch review: each was lost on the plate).
        tiles = files['Views/TilesView.swift']
        self.assertIn('refused ? (onStrip ? Theme.bandRefused : Color.secondary) : onStrip ? Theme.bandAccent : Theme.accent', tiles)
        self.assertIn('if Theme.onCover, !onStrip {', tiles, "a place over a tile keeps a pale line inside its outline")
        cut = [m.start() for m in re.finditer(r'^(?:private )?struct \w+', tiles, re.MULTILINE)]
        part = lambda name: next(tiles[a:b] for a, b in zip(cut, cut[1:] + [len(tiles)])
                                 if tiles[a:].startswith((f'private struct {name}:', f'struct {name}:')))
        lines = part('TileLines')
        self.assertEqual(set(re.findall(r'Theme\.\w+', lines)), {'Theme.lineLit', 'Theme.lineRest', 'Theme.lineHandle', 'Theme.lineCasing'},
                         'a tile line crosses the band: Theme.line* only')
        for word in ('.secondary', '.white', '.black', 'Color.gray', '.primary'):
            self.assertNotIn(word, lines, 'a tile line names no colour of its own')
        self.assertIn('.foregroundStyle(Theme.onAccent)', part('DraggedTab'))
        self.assertNotIn('.foregroundStyle(.white)', part('DraggedTab'))
        self.assertIn('static var lineCasing: Color? { coverColors?.casing }', theme)
        # Without a cover each is what it always was, and the label on the page's paper never takes a band colour.
        self.assertIn('static var lineLit: Color { bandAccent }', theme)
        self.assertIn('static var lineHandle: Color { onCover ? bandFaint : faint.opacity(0.75) }', theme)
        self.assertIn('let words = refused ? Color.secondary : Theme.accent', tiles)
        self.assertIn('(refused ? Theme.bandRefused : Theme.bandAccent).opacity(0.6)', tiles, 'a refused place stays grey inside too')
        self.assertIn('static var lineRest: Color { onCover ? bandFaint.opacity(0.55) : rule }', theme)
        self.assertIn('static var bandRefused: Color { onCover ? bandMuted : .secondary }', theme)

    def test_the_binding_replaced_the_green(self):
        """docs/lanes/binding.md: the binding chosen in Reader options is the accent, and the
        background is Theme.window. The study's old green and the sage rail are written nowhere,
        so no view keeps flashing green under Oxblood; Binding and Background are only in the Aa."""
        files = native_sources()
        old = re.compile(r'#(315e4a|9fcaae|cdd5ca|b3c0b4|dfe8e1|2c3a31|e8e5de)\b', re.IGNORECASE)
        found = [f'WordsOfLife/{path}:{n}' for path, text in files.items()
                 for n, line in enumerate(text.splitlines(), 1) if old.search(line)]
        self.assertEqual(found, [], 'the binding replaced these (Model/ReadingLook.swift, BookBinding)')
        theme = files['Views/Theme.swift']
        for name in ('static var accent: Color', 'static var accentWash: Color', 'static var rail: Color', 'static var window: Color'):
            self.assertIn(name, theme, 'Theme keeps its names, following the choice')
        chosen = [path for path, text in files.items() if 'BindingSwatch(' in text or 'BackdropSwatch(' in text]
        self.assertEqual(sorted(chosen), ['Views/ReadingLookViews.swift'], 'Binding and Background only in the Aa')
        # Text laid out once and kept (the chapter, a book's page, English order's lines) never bakes
        # the accent in: it takes Theme.platformAccent when drawn, or doesn't use the accent at all
        # (Codex, binding-b1-r1: an open book and Strong's numbers kept the old binding).
        for path in ('Views/ChapterText.swift', 'Views/BookText.swift', 'Views/ReverseInterlinear.swift'):
            self.assertNotIn('palette.platform(palette.accent)', files[path], path)
        self.assertIn('let green = Theme.platformAccent', files['Views/BookText.swift'])
        self.assertNotIn('#2f7d4f', files['Views/PassagePicker.swift'], "the picker's Go takes the binding")
        # What the sidebar presents takes the window's scheme back, not its rows' dark one.
        self.assertIn('.environment(\\.windowColorScheme, scheme)', files['Views/RootView.swift'])
        for path in ('Views/OrganizeViews.swift', 'Views/ReferenceSyncViews.swift'):
            text = files[path]
            self.assertEqual(text.count('.windowScheme()'), text.count('.sheet(') + text.count('.popover('), path)
        sync = files['Views/AcrossDevicesViews.swift']
        line = sync[sync.index('struct StudySyncLine'):sync.index('struct ReadinessRow')]
        self.assertEqual(line.count('.windowScheme()'), line.count('.popover('), 'StudySyncLine')
        foot = files['Views/RootView.swift']
        self.assertIn('PrayerStudyImportReview(review: review).windowScheme()', foot)
        # B2: the pages and the tiles sit on the background's texture, the drawing box on its flat
        # colour (Notes and Ink keep their paper); the active tile shows by its front tab's ribbon,
        # never a tinted strip too (one sign for one mode).
        flat = [f'WordsOfLife/{path}:{n}' for path, text in files.items()
                for n, line in enumerate(text.splitlines(), 1)
                if '.background(Theme.window)' in line and not path.startswith('Views/Drawing')]
        self.assertEqual(flat, [], 'pages sit on Theme.deskStyle')
        tabs = files['Views/BookTabs.swift']
        self.assertNotIn('Theme.accentWash.opacity(0.7) : Theme.window', tabs)
        self.assertIn('Swallowtail().fill(ribbon)', tabs)
        # Lane Olive: a tab's ribbon and its index tint read one source, so a Bible's is the binding's
        # in both.
        self.assertIn('case .bible, .bibleTab: .binding', tabs)
        self.assertIn('case .binding: Theme.ribbon', tabs)
        # Codex, binding-b2-r1: the marks take their kind's colour as the ribbon does; the sign stays
        # in sight when a long strip scrolls; the iPhone's Browse sits on the background too.
        mark = tabs[tabs.index('@ViewBuilder private var mark'):tabs.index('/// A tab under a finger that')]
        self.assertNotIn('.font(.system(size: 11)).foregroundStyle(Theme.accent)', mark)
        strip = tabs[tabs.index('struct TileStrip'):tabs.index('private var sidebarButton')]
        self.assertIn('TabFace.ribbon(of:', strip)
        self.assertIn('Device.isPhone ? AnyShapeStyle(Theme.deskStyle) : AnyShapeStyle(Theme.rail)', files['Views/RootView.swift'])

    def test_iphone_is_tabs_not_folded_columns(self):
        """docs/lanes/iphone-tabs-dock.md (amending decision 117): the iPhone gets its own always-visible
        6-tab bottom bar (PhoneRoot / PhoneBottomBar), chosen by the device, never by the window's width
        (an iPad in Slide Over is compact too); the tabs follow the app model's own state; and FlowLayout
        never reports more width than it was offered (a wide pill once pushed Today past both edges of
        the iPhone's screen)."""
        files = native_sources()
        root = files['Views/RootView.swift']
        self.assertIn('if Device.isPhone { AnyView(PhoneRoot()) }', root)
        self.assertIn('userInterfaceIdiom == .phone', files['Model/Device.swift'])
        phone = files['Views/PhoneRoot.swift']
        self.assertIn('struct PhoneBottomBar: View', phone)
        self.assertIn('PhoneBottomBar()', phone)
        for tab in ('"Today"', '"Reader"', '"Tabs"', '"Notes"', '"Library"', '"Browse"'):
            self.assertIn(tab, phone)
        self.assertNotIn('title: "Bible"', phone, 'the iPhone\'s second tab is Reader: it pages through every '
                         'open Bible, commentary, book and sermon, not Bibles alone (the author, 2026-12-05)')
        self.assertNotIn('title: "More"', phone, 'More is the selection bar\'s and the head\'s menu (glossary)')
        self.assertNotIn('Tab("More"', phone, 'More is the selection bar\'s and the head\'s menu (glossary)')
        self.assertNotIn('tabBarMinimizeBehavior(.onScrollDown)', phone)
        book_tabs = files['Views/BookTabs.swift']
        self.assertIn('PhoneTabDropDelegate', book_tabs)
        self.assertIn('model.reorderPhoneTab(', book_tabs)
        # Lane iphone-tabs-reorder: a finished drag is counted once, where the drag ends (on a card
        # or beside one), never per card passed over; the count is a fixed catalog case.
        self.assertIn('model.finishPhoneTabReorder(from: before)', book_tabs)
        self.assertEqual(book_tabs.count('onEnd: { endDrag() }'), 2, 'a card and the room around the cards both end a drag')
        # A card held and let go, or dragged onto the bottom bar, tells no delegate (no performDrop,
        # no dropExited; seen in a simulator, 2026-12-05), so nothing may mark the dragged card: a
        # faded card stayed faded. And nothing is counted, and no starting order taken, where a card
        # hands over its dragged item: that runs again each time the card is drawn in a drag (14
        # counts for one drag in the same simulator).
        self.assertNotIn('.opacity(draggingID', book_tabs)
        self.assertNotIn('fadedID', book_tabs)
        delegate = book_tabs.split('private struct PhoneTabDropDelegate: DropDelegate {', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('func dropEntered(info: DropInfo) {\n        onBegin()', delegate)
        self.assertNotIn('func dropExited', delegate, 'not called when the drag leaves for the bottom bar: nothing may wait on it')
        on_drag = book_tabs.split('tabCard(tab, selected: tab == front)', 1)[1].split('.onDrop(', 1)[0]
        self.assertIn('.onDrag {', on_drag)
        for word in ('endDrag', 'finishPhoneTabReorder', 'orderBeforeDrag = tabs', 'orderBeforeDrag = model'):
            self.assertNotIn(word, on_drag)
        self.assertEqual(book_tabs.count('onBegin: { beginDrag() }'), 2)
        self.assertIn('if orderBeforeDrag == nil { orderBeforeDrag = model.phoneReadingTabs.map(\\.id) }', book_tabs)
        # The way to reorder without a drag (the lane's integrator review, 2026-12-05): each card
        # carries Move Up and Move Down as accessibility actions, each only with a neighbour that
        # way, on the title (the card is a container VoiceOver doesn't stop on); and the icon-only
        # sort button says what it does.
        card = book_tabs.split('private func tabCard(_ tab: ReaderTab, selected: Bool) -> some View {', 1)[1].split('\n    }\n', 1)[0]
        actions = card.split('.accessibilityActions {', 1)[1].split('Text(TabOverview.detail(tab, model: model))', 1)[0]
        self.assertIn('if canMoveUp {\n                            Button("Move Up") {', actions)
        self.assertIn('if canMoveDown {\n                            Button("Move Down") {', actions)
        self.assertIn('model.movePhoneTab(tab, by: -1)', actions)
        self.assertIn('model.movePhoneTab(tab, by: 1)', actions)
        self.assertIn('let canMoveUp = model.phoneTabNeighbour(of: tab, step: -1) != nil', card)
        self.assertIn('let canMoveDown = model.phoneTabNeighbour(of: tab, step: 1) != nil', card)
        self.assertIn('.accessibilityLabel("Sort Tabs by Kind")\n                    .accessibilityIdentifier("phone.tabs.sort")', book_tabs)
        tiles_model = (SOURCES / 'App/TilesModel.swift').read_text()
        move = tiles_model.split('func movePhoneTab(_ tab: ReaderTab, by step: Int) -> Bool {', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(move.index('let before = phoneReadingTabs.map(\\.id)'), move.index('reorderPhoneTab(tab.id, to: neighbour.id)'))
        self.assertLess(move.index('reorderPhoneTab(tab.id, to: neighbour.id)'), move.index('finishPhoneTabReorder(from: before)'),
                        'a move is counted once, as a drag let go is')
        self.assertEqual(tiles_model.count('FeatureUse.count(.phoneTabsReorder)'), 1)
        self.assertNotIn('FeatureUse.count(', tiles_model.split('func reorderPhoneTab(', 1)[1].split('\n    }', 1)[0],
                         'the cards move while the drag is going: a move is not a finished reorder')
        book_reader = files['Views/BookReader.swift']
        self.assertIn('.tabViewStyle(.page(indexDisplayMode: .never))', book_reader)
        flow = files['Views/StudyPanels.swift']
        self.assertIn('CGSize(width: min(widest, width), height: y + line)', flow)
        # Today lays out at exactly the width it's given.
        self.assertIn('.frame(width: inner, alignment: .leading)', files['Views/TodayPage.swift'])

    def test_the_memory_ink_page_keeps_its_own_undo_history(self):
        """Memory's canvas undoes only its own strokes (the gap crawl, 2026-10-20: Calibrate
        handwriting's Undo took another view's action from the window's history and crashed)."""
        source = (SOURCES / "iOS/MemoryInkCanvas.swift").read_text()
        self.assertIn("override var undoManager: UndoManager? { ownUndo }", source,
                      "MemoryInkCanvas.Canvas must own its UndoManager, never the window's")

    def test_the_ink_layer_never_places_its_marks_from_inside_a_placing(self):
        """Placing a mark lays the text out, the Mac's text view grows, and its setFrameSize asks the
        ink layer to place its marks again from inside TextKit: a fresh reader with ink nested that
        until the stack overflowed (lane ink-relayout, 2026-10-22). ScriptureInkLayer.relayout
        refuses to re-enter and runs the asked-for placing later, on the main queue; and no mark is
        placed before the text has a real width (InkGeometry.hasWidth)."""
        source = (SOURCES / "Views/ScriptureInkView.swift").read_text()
        layer = source[source.index("final class ScriptureInkLayer"):]
        relayout = re.search(r'\n    func relayout\(\) \{(?P<body>.*?)\n    \}\n', layer, re.S)
        self.assertIsNotNone(relayout, "ScriptureInkLayer.relayout()")
        body = relayout.group('body')
        self.assertRegex(body, r'^\s*guard !relayingOut else \{\s*relayoutAgain = true\s*return\s*\}\s*relayingOut = true',
                         'relayout begins by refusing to re-enter (relayingOut), noting the ask (relayoutAgain)')
        self.assertRegex(body, r'defer \{\s*relayingOut = false\s*if relayoutAgain \{\s*relayoutAgain = false\s*'
                               r'DispatchQueue\.main\.async \{ \[weak self\] in self\?\.relayout\(\) \}',
                         'the asked-for placing runs on the main queue after this one, never inside it')
        self.assertRegex(source, r'func place\(verse: Int, offset: Int\)[^{]*\{\s*guard hasWidth,',
                         'InkGeometry.place gives no placement before the text has a real width')

    def test_debug_seeds_write_only_to_a_scratch_study(self):
        """Debug steps that write made-up records or readings check Store.isScratch (a WOL_STORE_DIR apart from
        the study's folder, sync off), never only that WOL_STORE_DIR is set: that let draftseed
        write into the real study or a synced one (Codex, 2026-10-20)."""
        files = sorted((SOURCES / "App").glob("DebugScene*.swift")) + [
            SOURCES / name for name in ("App/DebugSermonExtras.swift", "App/SermonModel.swift",
                                        "Model/StudyWorkflows.swift",  # the workflow layout fixture
                                        "Model/PageWritingSession.swift", "Model/MarkReading.swift")]  # made-up readings
        for path in files:
            for condition in re.finditer(r'\b(guard|if)\b[^{]*\{', path.read_text()):
                text = condition.group(0)
                if 'environment["WOL_STORE_DIR"]' in text:
                    self.assertIn("Store.isScratch", text, f"{path.name}: guard with Store.isScratch")
        startup = (SOURCES / "Model/StoreStartup.swift").read_text()
        self.assertIn("isScratch = !sync", startup)
        # Steps that start a plan write a ReadingPlan, so they refuse anything but a scratch study
        # (lane daily-plain's branch review: daybyday and booksplan had no check at all).
        daily = (SOURCES / "App/DebugScene+Daily.swift").read_text()
        for step in ('"daybyday"', '"booksplan="', '"mywords-seed"'):
            case = daily.split(step, 1)[1].split("case ", 1)[0]
            self.assertIn("guard Store.isScratch", case, f"{step} must check Store.isScratch first")

    INK_QUERY = re.compile(r'(?:fetch\((?:ScriptureInk|PageWriting)\.self,\s*|FetchDescriptor<(?:ScriptureInk|PageWriting)>\(predicate:\s*)'
                           r'#Predicate\s*\{([^}]*)\}')

    @classmethod
    def ink_queries_without_resource(cls, files):
        """Queries over ink or page writing by place (book, chapter) that don't name the text."""
        for path, text in files.items():
            for found in cls.INK_QUERY.finditer(text):
                body = found.group(1)
                if re.search(r'\.(book|chapter)\b', body) and '.resource' not in body:
                    yield f'{path}:{text.count(chr(10), 0, found.start()) + 1}: {body.strip()}'

    def test_the_ink_check_catches_a_query_without_its_text(self):
        made_up = {'X.swift': 'let a = fetch(ScriptureInk.self, #Predicate { $0.book == book && $0.chapter == chapter })\n'
                              'let b = fetch(PageWriting.self, #Predicate { $0.uid == uid })\n'
                              'let c = fetch(PageWriting.self, #Predicate { $0.book == b && $0.resource == r })\n'}
        self.assertEqual(list(self.ink_queries_without_resource(made_up)), ['X.swift:1: $0.book == book && $0.chapter == chapter'])

    def test_every_query_over_ink_or_page_writing_names_its_text(self):
        """Ink and page writing are on books' pages too (lane Pen on books): a commentary's John 3 is
        book John, chapter 3, so a query by place that leaves out `resource` mixes the two."""
        found = list(self.ink_queries_without_resource({path.name: path.read_text() for path in sorted(SOURCES.rglob('*.swift'))}))
        self.assertEqual(found, [], 'name `resource` (NASB95 for the Bible) in every query over ScriptureInk or PageWriting by place')

    def test_a_drawing_box_opens_only_when_none_is_open(self):
        # Lane S1: on the iPad the whole app stands beside the open drawing box, so anything in it
        # that opened another box (Your handwriting's Edit, Write on page) would put a new request in
        # the box's place: the box is built again (`.id(request.id)`) and what's written since its
        # last save is lost. Every `drawing = DrawingRequest(` sits behind a check: the open box
        # itself, or a new note's (canReplaceEditor refuses one while the box is open).
        guards = ('drawing == nil', 'drawing != nil', 'canReplaceEditor', 'newNote(')
        for path in sorted(SOURCES.rglob('*.swift')):
            if path.name.startswith('DebugScene') or path.name.startswith('Debug'):
                continue
            lines = path.read_text().split('\n')
            for i, line in enumerate(lines):
                if not re.search(r'drawing = (AppModel\.)?DrawingRequest\(', line):
                    continue
                start = next((j for j in range(i, -1, -1) if re.match(r'\s*(private |static |@discardableResult )*func ', lines[j])), 0)
                body = '\n'.join(lines[start:i + 1])
                self.assertTrue(any(g in body for g in guards), f'{path.name}:{i + 1} opens a drawing box without checking for an open one')
        root = (SOURCES / 'Views/RootView.swift').read_text()
        # The app and the box in one view on the iPad: never a branch of its own for the box.
        self.assertIn('else { AnyView(DrawingBeside { AppColumns() }) }', root)
        beside = (SOURCES / 'Views/DrawingBeside.swift').read_text()
        self.assertIn('DrawingSheet(request: request)\n                        .id(request.id)', beside)

    def test_room_above_moves_the_page_all_at_once(self):
        # The words move at once, the marks a frame later, PencilKit's ink once drawn: "moving the question
        # box to a random spot and then it coming back" (2026-11-04). No UI test sees a frame; filmed once.
        canvas = (SOURCES / "iOS/PencilCanvas.swift").read_text()
        shift = canvas[canvas.index("func shift(dx: Double, dy: Double)"):canvas.index("// MARK: Pasting words")]
        self.assertLess(shift.index("holdPicture()"), shift.index("extras.shiftTexts"))
        self.assertIn("held.isUserInteractionEnabled = false", shift)
        self.assertIn("letPictureGo()", canvas[canvas.index("func canvasViewDidFinishRendering"):])

    def test_closing_a_sermons_own_page_reads_no_notes_handwriting(self):
        # Every note's handwriting, read in the reader's body, was three-quarters of End sermon's freeze.
        entry = (SOURCES / "Model/LeafEntry.swift").read_text()
        self.assertIn('pageChanged(ink: false, strokesOnly: request.sermonUID != nil && !page.hasPrefix("sermon-page/"))', entry)

    def test_a_save_encodes_only_the_strokes_it_hasnt_seen(self):
        # Every stroke on the page encoded again at each pause froze the next word (0.58 s of 0.75 s on a page
        # of 450 strokes, 2026-11-05: "I write and it adds it like 3-4 second later").
        leaves = (SOURCES / "Model/WritingLeaves.swift").read_text()
        self.assertIn("WritingBodies.strokes(d.strokes).map { WritingElement(id:", leaves)
        # A page's bodies are asked for together (lane ipad-2x), and only the ones not kept are worked out.
        pieces = (SOURCES / "Model/WritingPieces.swift").read_text()
        together = pieces[pieces.index("static func strokes(_ list: [DrawingData.Stroke]) -> [String] {"):]
        together = together[:together.index("static func canvases(")]
        self.assertIn("lookUp(list.count) { strokes.body(for: list[$0]) }", together)
        self.assertIn("let missing = bodies.indices.filter { bodies[$0] == nil }", together)
        self.assertIn("workOut(missing.count)", together)
        self.assertIn("strokes.keep(made[n], for: list[i])", together)
        self.assertIn("WritingBodies.canvas(element) { uncachedCanvasBody($0) }", leaves)
        self.assertNotIn("leafBaseline = WritingElement.encode(live.leafBaseline)", (SOURCES / "Views/DrawingSheet.swift").read_text())

    def test_a_sermon_pages_save_is_decided_off_the_main_actor_and_reads_its_rows_once(self):
        # Lane speed-audit: the page was converted on the main actor to decide whether to save, then again on
        # the worker; writeLeaf fetched the leaf's pieces three times per save; every save dropped the study's
        # writing caches, so the next page turn replayed every change row (about 11,000 on his).
        sheet = (SOURCES / "Views/DrawingSheet.swift").read_text()
        start = sheet.index("private func saveLeafAtLift() async {")
        body = sheet[start:sheet.index("private func checkpoint() async {", start)]
        self.assertNotIn("controller.modified(current", body)
        self.assertIn("DrawingController.modified(made, from: initial", body)
        leaves = (SOURCES / "Model/WritingLeaves.swift").read_text()
        self.assertIn("let rows = writingPieces(place: leaf.uid)", leaves)
        self.assertEqual(leaves.count("announceWritingSave(place: leaf.uid)"), 2, "both leaf save paths announce their rows")
        self.assertIn("announceWritingSave(place: writing.uid)", (SOURCES / "Model/StrokeOps.swift").read_text())
        self.assertIn("if cacheable, let known = cache.pages[leaf.uid] { return known }", leaves)
        self.assertIn("private func buildLeafPages(_ leaf: WritingLeaf, pieces rows: [WritingPiece]?)", leaves)
        conversion = (SOURCES / "Model/PencilConversion.swift").read_text()
        self.assertIn("final class LoadedStrokes: @unchecked Sendable", conversion)

    def test_the_box_and_the_glosses_dont_fetch_or_place_again_per_stroke_or_click(self):
        # Lane speed-audit: the sermon row fetched its sermon in the body at every stroke; the glosses' key
        # carried the selection, so every click placed every gloss again and hosted a new column.
        sheet = (SOURCES / "Views/DrawingSheet.swift").read_text()
        self.assertNotIn("let sermon = model.actions.sermon(sermonUID)", sheet)
        glosses = (SOURCES / "Views/MarginGlosses.swift").read_text()
        self.assertNotIn('|\\(mark)")', glosses)
        self.assertIn("margin.refresh = { shown in (shown as? GlossHost)?.select(selected) }", glosses)
        self.assertIn("else if let new, let shown { new.refresh(shown) }", (SOURCES / "Views/ScriptureInkView.swift").read_text())

    def test_no_shadow_round_the_writing_page(self):
        # The author, 2026-11-05: "if the shadow effect takes a lot of memory to do, remove it I don't really care
        # for it and if it makes things harder and slower I want it gone".
        for name in ("Views/DrawingSheet.swift", "Views/SermonScroll.swift", "Views/DrawingBeside.swift"):
            self.assertNotIn(".shadow(", (SOURCES / name).read_text(), name)
        self.assertNotIn("layer.shadowOpacity", (SOURCES / "iOS/CanvasTools.swift").read_text())

    def test_the_pages_strokes_are_never_read_once_per_stroke(self):
        # `PKDrawing.strokes` hands back a copy of every stroke on the page at each read. Read inside a loop
        # over the chosen strokes (`canvas.drawing.strokes[$1]`), a full page's selection froze the page when a
        # lasso's loop closed and again when its move was put down (0.6 s each in the simulator, 2026-11-21: "if
        # there are verses AND writings, they often freeze for a while before moving"). Read it into a `let` first.
        once_per_stroke = re.compile(r"drawing\.strokes(\[|\.indices\.contains)")
        for path in sorted(SOURCES.rglob("*.swift")):
            for number, line in enumerate(path.read_text().splitlines(), 1):
                self.assertIsNone(once_per_stroke.search(line), f"{path.name}:{number} reads the whole page per stroke: {line.strip()}")

    def test_a_lasso_move_goes_straight_to_the_moved_page_and_its_picture_never_fades(self):
        # Given the page as it was and then the page as moved, PencilKit drew the ink back in its old place and
        # left it there while the verse boxes stood in their new one (the author's picture, 2026-11-21; the bench's
        # `inkShownError` read 0.82 two seconds after such a move, 0.06 given the moved page alone).
        tools = (SOURCES / "iOS/CanvasTools.swift").read_text()
        put = tools.split("private func putDown(holdingPicture: Bool = true) {", 1)[1].split("\n    /// ", 1)[0]
        self.assertNotIn("canvas.drawing = before\n                setDrawing(", put)
        self.assertEqual(put.count("canvas.drawing = before"), 1, "only a move that moved nothing puts the page back as it was")
        # The picture that follows the drag is a layer of its own: shown, hidden or given its picture outside a
        # transaction without actions, it fades over a quarter of a second, and the ink is cut out of the canvas
        # the moment it's lifted (so it blinked).
        self.assertEqual(tools.count("overlay.lifted.contents = "), 1, "the lifted picture is set in setLiftedPicture alone")
        helper = tools.split("private func setLiftedPicture(_ picture: CGImage?) {", 1)[1].split("}", 1)[0]
        self.assertIn("CATransaction.setDisableActions(true)", helper)
        for line in tools.splitlines():
            if "overlay.lifted.isHidden = " in line:
                self.assertTrue(line.startswith("            "), line)
        shown = tools.split("// Shown at once, never faded in", 1)[1].split("overlay.lifted.isHidden = false", 1)[0]
        self.assertIn("CATransaction.setDisableActions(true)", shown)
        # And the canvas tells the tools when it has drawn its page: the held picture waits for that.
        canvas = (SOURCES / "iOS/PencilCanvas.swift").read_text()
        self.assertIn("extras.pageDrawn()", canvas.split("func canvasViewDidFinishRendering(_ canvasView: PKCanvasView) {", 1)[1].split("\n        }", 1)[0])

    def test_the_ipads_sermon_scroll_is_a_tab_never_a_cover(self):
        # The author, 2026-11-02: "the sermon button, when I click to write IS FULL SCREEN!!! why? It should
        # not be at all." N4 gave the iPad a cover where the Mac had a tab.
        # Since lane sermon-box the tab holds the drawing box, on the Mac and iPad.
        box = (SOURCES / 'Model/SermonBox.swift').read_text()
        self.assertIn('guard !Device.isPhone else { return }\n        openPage(.sermonScroll(uid))', box)
        pages = (SOURCES / 'Views/TabPageViews.swift').read_text()
        self.assertIn('case .sermonScroll(let uid): SermonBoxTab(sermonUID: uid)', pages)
        root = (SOURCES / 'Views/RootView.swift').read_text()
        self.assertNotIn('SermonScrollPresentation', root)

    def test_a_sermon_has_one_host_and_every_tool(self):
        # The author, 2026-11-03: "I want ALL back". One canvas on a request: the tab, never the sheet or
        # the box beside the app too, and neither of their bindings can end the tab's box.
        # Lane leaf-tabs: the one test is `boxHostedByPage` (a sermon's tab, a leaf's tab, a board on screen),
        # so a leaf's tab is kept from the sheet and the box beside the app by the same line.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        self.assertIn('.sheet(item: Binding(get: { model.boxHostedByPage(model.drawing) ? nil : model.drawing },', root)
        self.assertIn('set: { if !model.boxHostedByPage(model.drawing) { model.drawing = $0 } }', root)
        beside = (SOURCES / 'Views/DrawingBeside.swift').read_text()
        self.assertIn('let request = model.drawing.flatMap { $0.sermonUID == nil ? $0 : nil }', beside)
        self.assertIn('.flatMap { model.boxHostedByPage($0) ? nil : $0 }', beside)
        hosted = (SOURCES / 'Model/BoardWriting.swift').read_text().split('func boxHostedByPage(', 1)[1].split('\n    }', 1)[0]
        self.assertIn('request.sermonUID != nil || request.leafTab != nil', hosted)
        entry = (SOURCES / 'Model/LeafEntry.swift').read_text()
        self.assertNotIn('openSermonScroll', entry)
        for name in ('App/SermonModel.swift', 'App/SermonCaptureModel.swift', 'Model/SermonResume.swift', 'Views/PageWritingViews.swift',
                     'Views/SermonPage.swift', 'Views/RootView.swift', 'Model/ClaudeOps.swift', 'App/LibraryTab.swift'):
            self.assertNotIn('openSermonScroll', (SOURCES / name).read_text(), name)

    def test_a_canvas_not_loaded_is_never_saved(self):
        # It reads empty, and saved it would take every stroke off the page (data-safety review F2).
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        finish = sheet.split('private func finishBox()', 1)[1].split('if pageBlank', 1)[0]
        self.assertIn('guard controller.loaded else { return }', finish)
        save = sheet.split('private func saveNow(', 1)[1].split('controller.surface != nil', 1)[0]
        self.assertIn('guard controller.loaded else { return false }', save)
        # Lane leaf-tabs: and only this request's own canvas is read (a box that parked a moment ago is still
        # built), for a sermon's page and a leaf's alike.
        box = (SOURCES / 'Model/SermonBox.swift').read_text()
        self.assertIn('guard let controller = ownController(request), controller.loaded, let surface = controller.surface', box)
        self.assertNotIn('guard let controller = activeDrawing', box)
        tabs = (SOURCES / 'Model/BoxTabs.swift').read_text()
        park = tabs.split('private func saveLeafBoxToMove(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('guard controller.loaded, let surface = controller.surface else {', park)
        self.assertLess(park.index('guard controller.loaded'), park.index('surface.drawing('))

    def test_a_leaf_he_writes_on_is_its_own_tab(self):
        # Lane leaf-tabs (the author, 2026-12-05: "leaves should act like independent tabs, just like sermons
        # do right now"). The rules that must hold every time, by the lines that hold them.
        tabs = (SOURCES / 'Model/BoxTabs.swift').read_text()
        entry = (SOURCES / 'Model/LeafEntry.swift').read_text()
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        model = (SOURCES / 'App/AppModel.swift').read_text()
        # One host a request: decided as it is set, never on the iPhone, a sermon's page or a board's.
        host = tabs.split('func leafTabHost(for request: DrawingRequest) -> String? {', 1)[1].split('\n    }\n', 1)[0]
        for part in ('Device.isPhone', 'request.sermonUID', 'request.boardUID'):
            self.assertIn(part, host, part)
        for name in ('Model/LeafEntry.swift', 'Model/DrawingRecovery.swift', 'Model/UnfinishedWork.swift'):
            self.assertIn('leafTab', (SOURCES / name).read_text(), name)
        # A canvas is only ever read as its own request's: a parked page's box, still built, is never the next page's.
        self.assertIn('controller.requestID = request.id', tabs)
        self.assertIn('model.boxAppeared(controller, request: request)', sheet)
        self.assertNotIn('model.activeDrawing = controller', sheet)
        self.assertIn('boxRequestChanged(from: oldValue)', model)
        # A late save lands only on the request it was taken from.
        keep = entry.split('func keepLeafDrawing(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('for id: UUID? = nil', entry.split('func keepLeafDrawing(', 1)[1].split('{', 1)[0])
        self.assertIn('drawing?.id != id', keep)
        for call in ('keepLeafDrawing(data, close: false, for: request.id)',):
            self.assertGreaterEqual(sheet.count(call), 2, call)
        self.assertIn('private var isOpen: Bool { model.drawing?.id == request.id }', sheet)
        # One leaf is never live in two windows, and a page still arriving is never opened blank.
        self.assertIn('BoxTabState.writer(of:', entry)
        self.assertIn('still arriving', entry)
        # A page being written always has its tab, and a tab's close on a live page is Done.
        self.assertIn('keepLiveBoxTab(from: oldValue)', model)
        close = (SOURCES / 'App/LibraryTab.swift').read_text()
        shut = close.split('func close(_ tab: ReaderTab', 1)[1].split('tiles.close(', 1)[0]
        self.assertIn('guard closeLeafTab(tab.id) else { return }', shut)
        # The iPhone's page stays its full screen.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        self.assertIn('.fullScreenCover(item: Binding(get: { Self.drawsBeside || model.sermonScrollUID != nil ? nil : model.drawing }', root)
        # The ways in over a live page (the branch's ux-integrator review): the Sermon button parks it, Write by
        # hand stays in the selection bar and the Study menu, and the app's messages still show beside its tab.
        capture = (SOURCES / 'App/SermonCaptureModel.swift').read_text()
        button = capture.split('func sermonButton() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('if drawing?.leafTab != nil { guard parkLeafBox(saying: true) else { return } }', button)
        self.assertIn('let byHand = notes || model.drawing?.leafTab != nil', (SOURCES / 'Views/ReaderView.swift').read_text())
        self.assertIn('(model.drawing != nil && model.drawing?.leafTab == nil)', (SOURCES / 'App/StudyCommands.swift').read_text())
        self.assertIn('model.sermonBoxInTab != nil || model.drawing?.leafTab != nil, let message = model.message', root)
        # A waiting sermon's tab says what a waiting leaf's says, with the same button.
        sermon_tab = (SOURCES / 'Views/SermonBoxTab.swift').read_text()
        self.assertIn('model.writeInSermonTabInstead(sermonUID)', sermon_tab)
        self.assertNotIn('Finish it with Done, and this sermon opens here', sermon_tab)
        # A page with nothing written since it opened is never saved as it goes behind (Write by hand's verses alone).
        move = tabs.split('private func saveLeafBoxToMove(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('guard request.hasUnsavedRecovery || controller.questionsChanged || controller.modified(data, from: request.initial) else { return true }', move)
        # A page left live in its tab all day doesn't hold the archive Claude reads back for good: a minute's
        # pause writes it (never the minute's cap, which could land under a stroke).
        self.assertIn('if drawing?.leafTab != nil { return UserActivity.idle >= Self.archiveIdleBesideALeafTab }', model)
        # The branch's data-safety review: a canvas still loading is never read as the page before a page switch or
        # a box set aside for a board; a closed window frees its leaf; a blank first page leaves no recovery copy.
        self.assertIn('if let controller = own, controller.surface != nil, !controller.loaded {', entry)
        self.assertIn('if let controller = own, controller.surface != nil, !controller.loaded {', (SOURCES / 'Model/BoardWriting.swift').read_text())
        windows = (SOURCES / 'App/StudyWindows.swift').read_text()
        self.assertIn('first.windowClosedWithBox()', windows)
        self.assertIn('own.windowClosedWithBox()', windows)
        park = tabs.split('func parkLeafBox(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('DrawingCheckpoint.clear(in: continuity.folder, slot: slot)\n            closeDrawingBox()', park)
        # This lane's recovery copies live where the model keeps them: never `Store.folder`, which in the Mac's test
        # host is the study's own folder.
        self.assertNotIn('Store.folder', tabs)
        # So for the box's other closes in the model (a board's close, a sermon's park, a leaf's page switch): the
        # Mac's unit tests ran them against the installed app's recovery copy (data-safety, branch round 3).
        for name in ('BoardWriting', 'SermonBox', 'LeafEntry'):
            model_file = (SOURCES / f'Model/{name}.swift').read_text()
            self.assertIn('DrawingCheckpoint.clear(in: continuity.folder, slot: slot)', model_file, name)
            self.assertNotIn('DrawingCheckpoint.clear(in: Store.folder', model_file, name)
        # The branch's second ux review: Write Here Instead is never a dead button over a page with no tab to park
        # in (a board's, the sheet's, the pane's), and a waiting tab asks once when its leaf arrives, not at every
        # change (a refusal's alert would repeat).
        self.assertIn("else { guard saveAndCloseOpenBox(said: nil) else { return } }", tabs.split('func writeInLeafTabInstead(', 1)[1].split('\n    }\n', 1)[0])
        self.assertIn('if let open = drawing, open.sermonUID != uid, open.leafTab != nil || open.sermonUID != nil {',
                      tabs.split('func writeInSermonTabInstead(', 1)[1].split('\n    }\n', 1)[0])
        leaf_tab = (SOURCES / 'Views/LeafBoxTab.swift').read_text()
        self.assertIn('if here, !leafHere, front, mine == nil, model.drawing == nil { openIfFree() }', leaf_tab)
        # A window that closed doesn't open its tab's page by itself and take the leaf from the windows still open.
        self.assertIn('guard now || (boxTabPick == tab && !boxTabs.windowGone) else { return }', tabs)
        self.assertIn('boxTabs.windowGone = true\n        if drawing?.leafTab != nil { parkLeafBox() }', tabs)
        # Its UI class runs in the gate.
        gate = (SOURCES.parent / 'tools/release-gate.sh').read_text()
        self.assertIn('add hooks empty LeafTabsUITests', gate)

    def test_a_leaf_page_is_never_left_unsaved_for_long(self):
        # The branch review: a pause with no limit lost up to the recovery copy's age in a crash; a window
        # closed or the Mac quit within the pause lost the stroke; a lasso's held strokes were saved mid-drag.
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        # Lane w1-ink: the autosave's clock lives in the stroke watcher (its task id unchanged), its loop here.
        self.assertIn('.task(id: "autosave \\(controller.changes) \\(key)") { await autosaveLoop() }', sheet)
        pause = sheet.split('private func autosaveLoop() async {', 1)[1].split('await saveLeafAtLift()', 1)[0]
        self.assertIn('Self.leafSaveMost', pause)
        self.assertIn('while DrawingSaving.leafSaveWaits(lassoMoving: controller.lassoMoving', pause)
        gone = sheet.split('.onDisappear {', 1)[1].split('controller.generation += 1', 1)[0]
        self.assertIn('keepLeafPageNow()', gone)
        self.assertIn('NSApplication.willTerminateNotification)) { _ in keepLeafPageNow() }', sheet)

    def test_the_gates_speed_checks_stay_fixed_and_private(self):
        # "why you are so terrible at knowing before release how slow the app is", 2026-11-03: limits that
        # followed the app's own time, on a study a tenth of his. These must not drift back.
        speed = (SOURCES.parent / 'UITests/SpeedUITests.swift').read_text()
        self.assertNotIn('baseline', speed.split('private func judge', 1)[1].split('WOL_SPEED_RECORD', 1)[1].lower())
        for limit in re.findall(r'static let (\w+Limit) = ', speed):
            self.assertIn('limit: Self.' + limit + ')', speed, limit + ' is never judged')
        gate = (SOURCES.parent / 'tools/release-gate.sh').read_text()
        self.assertIn('speed_checks "${SIMS[0]}" || status=1', gate)
        # The massive board's 1.5 s moved here from the landing's gate (the author, 2026-12-13): the same number, and
        # the gate still builds the board and opens it again.
        self.assertIn('static let massiveBoardOpenLimit = 1.5\n', speed)
        self.assertIn('testOpeningTheMassiveBoardOnTheIPad', gate)
        self.assertEqual((SOURCES.parent / 'UITests/StudyBoardZonesUITests.swift').read_text().count('MassiveBoard.reopen('), 1)
        step = gate.split('speed_attempt() {', 1)[1].split('# MARK: The queue', 1)[0]
        self.assertIn('SPEED_HOME="$SPEED_PRIVATE/$$"', step)
        self.assertIn('-resultBundlePath "$SPEED_HOME/', step, "his study stays out of the results")
        self.assertIn('speed_wipe', step.split('speed_checks() {', 1)[1])
        before_keep = gate.split('cleanup() {', 1)[1].split('WOL_GATE_KEEP', 1)[0]
        self.assertIn('speed_wipe', before_keep, 'a killed run deletes its copy, kept simulators too')
        self.assertIn('sweep_private_studies', gate.split('# MARK: The run', 1)[1])
        self.assertIn('real study', speed.split('private func study', 1)[1].split('return store', 1)[0])
        # Nothing of the meter ships.
        meter = (SOURCES / 'Model/SpeedMeter.swift').read_text()
        self.assertTrue(meter.startswith('#if DEBUG') and meter.rstrip().endswith('#endif'))

    def test_no_word_of_his_reaches_the_timing_log(self):
        # Timing and names only (lane real-use-timing): nothing of his can be passed in.
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        screen = (SOURCES / 'Model/TimingScreen.swift').read_text()
        for func in re.findall(r'static func action\(([^)]*)\)', log):
            self.assertNotRegex(func, r':\s*(any )?String\b', 'an action is never a String')
        self.assertEqual(set(re.findall(r'case (named|feature|opened)\((\w+)\)', log)),
                         {('named', 'StaticString'), ('feature', 'FeatureCatalog'), ('opened', 'TimingScreen')})
        for switch in screen.split('init(_ ')[1:]:
            body = switch.split('\n    }\n', 1)[0]
            self.assertNotIn('default:', body, 'a new kind of tab has to be named here')
        code = '\n'.join(line for line in screen.split('\n') if not line.strip().startswith('//'))
        for hole in ('.id', 'String(describing', '\\(', '.resource', '.title'):
            self.assertNotIn(hole, code.replace('activeFront.flatMap(ReaderTab.init(id:))', ''), hole)
        self.assertIn('hw.', log, "the hardware's model, never a Mac's own name")
        self.assertNotIn('Device.name', log)

    def test_the_timing_log_costs_nothing_idle_and_stays_out_of_the_touch_path(self):
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        for hole in ('Timer(', 'Timer.', 'addGestureRecognizer', 'UIGestureRecognizer', 'addLocalMonitor', 'method_exchange', 'sendEvent'):
            self.assertNotIn(hole, log.replace('FirstFrame.handedOver', ''), hole)
        self.assertIn('qos: .utility', log, 'files are written off the main thread')
        self.assertIn('startup.opensTheStudy && !isDebug && !isSimulator', log)
        self.assertNotIn('SwiftData', log)

    def test_a_launchs_phases_are_names_written_in_the_source(self):
        # Lane launch-phases: where a launch's time went rides in the timing log, so the same rule holds:
        # names and numbers only, nothing passed in as words.
        phases = (SOURCES / 'Model/LaunchPhases.swift').read_text()
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        for name, arguments in re.findall(r'static func (\w+)(?:<T>)?\(([^)]*)\)', phases):
            self.assertNotRegex(arguments, r':\s*(any )?String\b', f'{name} never takes a String')
        names = re.findall(r'\n        var name: String \{\n            switch self \{\n(.*?)\n            \}\n        \}', phases, re.S)
        self.assertEqual(len(names), 5, 'marks, spans, counts, facts and how a launch ended')
        for body in names:
            self.assertNotIn('default:', body, 'a new case has to be named here')
            for line in body.split('\n'):
                self.assertRegex(line, r'^\s+case \.\w+: "[A-Za-z0-9][A-Za-z0-9 ._,-]{0,39}"$', 'a name the reader lets through, written here')
        for hole in ('Timer(', 'Timer.', 'SwiftData', 'UserDefaults', 'String(describing', 'import SwiftUI', 'import UIKit', 'import AppKit'):
            self.assertNotIn(hole, phases, hole)
        # Every use gives a case, never a value worked out.
        used = 0
        for path in SOURCES.rglob('*.swift'):
            for call in re.findall(r'LaunchPhases\.(?:mark|begin|span|fact|count)\(([^)]*)', path.read_text()):
                if path.name == 'LaunchPhases.swift' or call.startswith('before:'):
                    continue
                used += 1
                self.assertRegex(call, r'^\.\w+(, [\w.]+|, \{ \w+\()?$', f'{path.name}: {call}')  # a case; then a count, or the work timed
        self.assertGreater(used, 25)
        # What a launch reached is kept and read back off the main thread, and only as cases and numbers.
        for func in ('beginLaunch', 'keepLaunch', 'launchReached'):
            body = log.split(f'func {func}()', 1)[1].split('\n        }\n', 1)[0]
            self.assertIn('queue.async', body, func)
        self.assertIn('for mark in Mark.allCases { if let at = number(ph[mark.name])', phases)
        # The asking for the file's write dispatches to the log's queue: never done inside the table's lock, and
        # the flag that says a launch is being timed is read under it (a worker asks too).
        self.assertNotIn('nonisolated(unsafe)', phases)
        for body in re.findall(r'table\.withLock \{(.*?)\n        \}\n', phases, re.S):
            self.assertNotRegex(body, r'keep(er)?\??\(\)', 'nothing of another\'s runs inside the lock')
        self.assertGreaterEqual(len(re.findall(r'\n        \}\n        keep\?\(\)\n', phases)), 5, 'asked for with the lock let go')
        # Two things `try?` can't catch: a dictionary of unique keys traps on two alike, JSON raises on what isn't a number.
        self.assertNotIn('uniqueKeysWithValues', phases)
        self.assertEqual(log.count('JSONSerialization.isValidJSONObject(row)'), 2, 'the row and the file')
        self.assertIn('guard value.isFinite, value >= 0', phases)
        self.assertIn('nonisolated static let prewarmed: Bool', log, 'the environment is read once')
        # The two places only an iPhone or iPad build compiles.
        self.assertIn('LaunchPhases.mark(.staged)', (SOURCES / 'WordsOfLifeApp.swift').read_text())
        canvas = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        self.assertIn('let phase = LaunchPhases.begin(.canvas)', canvas)
        self.assertIn('defer { LaunchPhases.end(phase); LaunchPhases.mark(.canvas) }', canvas)
        self.assertIn('$0.isASCII && ($0.isNumber || $0 == ".")', log, "a version read back from the file is digits and dots")

    def test_the_store_is_read_ahead_only_before_anything_opens_it(self):
        # Closing a handle on a file drops every POSIX lock the process has on it, SQLite's too (lane ipad-2x).
        store = (SOURCES / 'Model/Store.swift').read_text()
        body = store[store.index('static func makeContainer('):]
        self.assertLess(body.index('readAhead(url)'), body.index('copyBeforeSchemaChange('))
        self.assertLess(body.index('readAhead(url)'), body.index('ModelContainer('))
        calls = [(p.name, line) for p in SOURCES.rglob('*.swift') for line in p.read_text().splitlines()
                 if 'readAhead(' in line and 'func readAhead' not in line]
        self.assertEqual([('Store.swift', '        readAhead(url)')], calls)

    def test_the_launchs_phases_change_nothing_the_launch_does(self):
        # Instrumentation only: the app's first lines run in the order they did, each mark after its step.
        app = (SOURCES / 'WordsOfLifeApp.swift').read_text()
        order = ['TimingLog.start()', 'Store.makeContainer()', 'LaunchPhases.mark(.store)', 'HandwritingIndex.current = ', 'Store.openLibrary()',
                 'LaunchPhases.mark(.library)', 'AppModel(library: library', 'LaunchPhases.mark(.model)', 'model.holdLaunch()', 'model.warmWriting()',
                 'LaunchPhases.mark(.warm)', 'model.defersLeafStartup = true', 'LaunchPhases.mark(.ready)', '_model = State(initialValue: model)\n    }\n\n    var body']
        places = [app.find(step) for step in order]
        self.assertNotIn(-1, places, order[places.index(-1)] if -1 in places else '')
        self.assertEqual(places, sorted(places))
        session = (SOURCES / 'Model/PageWritingSession.swift').read_text()
        self.assertLess(session.find('LaunchPhases.span(.leaves) { leafBlocks('), session.find('LaunchPhases.span(.marks) { actions.sermonMarkBlocks('))
        self.assertIn('session.leaves = (leavesKey, leaves + marks)', session)

    def test_a_chapters_sermon_marks_ask_who_could_mark_it_before_reading_the_writing(self):
        # Lane launch-speed: every chapter's first layout built the study-wide reading to learn that no sermon
        # stands on it (`marks`, 3.8 s or more of an iPad launch). The rows are asked first; and what they are
        # asked must stay a superset of what the study's writing would mark (its data-safety review).
        marks = (SOURCES / 'Model/SermonScrollPieces.swift').read_text()
        asked = marks.split('    func sermonMarkBlocks(book: String, chapter: Int, length:', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('guard sermonMarkCandidates(book: book, chapter: chapter) else { return [] }', asked)
        self.assertLess(asked.find('sermonMarkCandidates('), asked.find('sermonMarkBlocksOfTheStudy('))
        for read in ('acceptedLeaf', 'LeafMigrationCache', 'WritingRule', 'readableWritingPieces'):
            self.assertNotIn(read, asked, 'nothing study-wide before the candidates are asked')
        candidates = marks.split('    func sermonMarkCandidates(', 1)[1].split('\n    }\n', 1)[0]
        # Every row that could mark the chapter, as the context has them (unsaved rows too); a failed read says yes.
        # Since lane journal only those rows are read (the leaves kept at the chapter, the sermons whose main
        # passage is there), never every leaf and every sermon at each turn of the page: a journal leaf a day
        # would have made that thousands of rows. Unsaved and edited rows are added as they are now.
        self.assertNotIn('context.fetch(FetchDescriptor<WritingLeaf>())', candidates)
        self.assertNotIn('context.fetch(FetchDescriptor<SermonSession>())', candidates)
        self.assertIn('FetchDescriptor<WritingLeaf>(predicate: #Predicate { $0.book == book && $0.chapter == chapter })', candidates)
        self.assertIn('FetchDescriptor<SermonSession>(predicate: #Predicate { $0.passageBook == book && $0.passageChapter == chapter })', candidates)
        self.assertIn('context.insertedModelsArray + context.changedModelsArray', candidates)
        self.assertIn('$0.sessionUID != nil && $0.book == book && $0.chapter == chapter', candidates)
        self.assertIn('} catch { return true }', candidates)
        for narrower in ('resolved(', 'removedAt', 'deletedAt', 'fetchCount', 'includePendingChanges', 'placeKind', 'LeafMigrationCache', 'try?'):
            self.assertNotIn(narrower, candidates, 'the candidates are never narrowed: a superset by construction')
        # The page asks through the door that asks first.
        session = (SOURCES / 'Model/PageWritingSession.swift').read_text()
        self.assertIn('actions.sermonMarkBlocks(book: chapter.book', session)
        self.assertNotIn('sermonMarkBlocksOfTheStudy', session)

    def test_the_reading_the_first_layout_left_is_built_in_steps_before_the_upkeep(self):
        # What a plain chapter's first layout no longer builds is not left to land whole on the first pass that
        # asks after the frame: four steps, each its own pass (`MainSteps`), ahead of the launch's upkeep.
        hold = (SOURCES / 'Model/LaunchHold.swift').read_text()
        follow = hold.split('launchFollowUp = Task { @MainActor in', 1)[1].split('\n        }\n', 1)[0]
        order = ['await readWritingInSteps()', 'await MainSteps.begin()', 'lifecycleMaintenance(force: true)', 'MainSteps.ended()', 'refreshSystemSurfaces()']
        places = [follow.find(step) for step in order]
        self.assertNotIn(-1, places)
        self.assertEqual(places, sorted(places))
        steps = hold.split('    func readWritingInSteps() async {', 1)[1].split('\n    }\n', 1)[0]
        self.assertEqual(steps.count('await step {'), 5, 'the index, the changes, the reading, the rule sources, the walk')
        self.assertLess(steps.find('acceptedLeafRuleSources()'), steps.find('sermonShownPieces()'))
        self.assertIn('await MainSteps.step {', steps)
        self.assertIn('!actions.context.hasChanges', steps)
        self.assertNotIn('Task.sleep', steps, "a short sleep doesn't give the window a turn")
        # Their spans in the launch's record.
        leaves = (SOURCES / 'Model/LeafMigration.swift').read_text()
        self.assertIn('let phase = LaunchPhases.begin(.index)', leaves)
        self.assertEqual(leaves.count('LaunchPhases.span(.reading) {'), 2, 'the reading and its rule sources')
        # The reading builds the index before it fetches its rows: the index counts first, and an arrival is
        # dropped by a count that moved (a batch between the fetch and the count was counted and never read).
        read = leaves.split('    func acceptedLeafReading() ->', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(read.find('_ = LeafMigrationCache.of(self.context).index(self)'), read.find('self.readableWritingPieces()'))
        self.assertNotIn(-1, [read.find('_ = LeafMigrationCache.of(self.context).index(self)')])

    def test_which_files_are_missing_is_kept_only_from_a_scan_that_finished(self):
        # Lane launch-speed's data-safety review: an open error or a lock read as "none missing" and was kept,
        # so a missing file would be read (and trap) for the rest of the launch. And the worker's rules.
        files = (SOURCES / 'Model/DrawingFiles.swift').read_text()
        self.assertIn('return step == SQLITE_DONE ? .read(found) : .failed', files)
        self.assertIn('sqlite3_busy_timeout(db, busyTimeout)', files)
        asked = files.split('    static func missing(at url: URL, table: String, column: String = "ZDATA") -> Set<String> {', 1)[1].split('\n    }\n', 1)[0]
        failed = asked.split('case .failed:', 1)[1]
        self.assertNotIn('found.known[key] =', failed, 'a scan that did not finish is never kept as an answer')
        self.assertEqual(asked.count('found.known[key] = '), 2, 'kept when read through, and for a store with no such table')
        # A store that stays locked is waited on three times, not at every ask.
        self.assertIn('guard found.failed[key, default: 0] < failedScansAllowed else { return [] }', asked)
        self.assertIn('static let failedScansAllowed = 3', files)
        self.assertIn('let key = url.path + "#" + table', asked)
        # One lock that gives its waiter's priority to its holder, held through the scan: whoever asks waits for the answer.
        self.assertIn('OSAllocatedUnfairLock(initialState: Found())', files)
        self.assertNotIn('NSLock', files)
        self.assertIn('found.withLockUnchecked { found in', asked)
        begin = files.split('    static func begin(_ container: ModelContainer) {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('Task.detached(priority: .userInitiated) {', begin)
        worker = begin.split('Task.detached(priority: .userInitiated) {', 1)[1]
        for hole in ('container', 'context', 'ModelContext'):
            self.assertNotIn(hole, worker, 'only the store\'s URL crosses to the worker')
        app = (SOURCES / 'WordsOfLifeApp.swift').read_text()
        order = ['Store.makeContainer()', 'DrawingFiles.begin(container)', 'AppModel(library: library', 'model.warmAliases()', 'model.warmWriting()',
                 'DrawingFiles.missing(in: container.mainContext)']
        places = [app.find(step) for step in order]
        self.assertNotIn(-1, places)
        self.assertEqual(places, sorted(places), 'begun once the store is open, asked for after')
        # The books that are one book: the worker's map or the asker's own, never a default and nothing kept between launches.
        hold = (SOURCES / 'Model/LaunchHold.swift').read_text()
        self.assertIn('private let made = OSAllocatedUnfairLock(initialState: Value?.none)', hold)
        books = (SOURCES / 'App/BookSession.swift').read_text()
        self.assertIn('aliasWarm.value { Catalog.aliasMap(shelf: shelf) }', books)
        warm = hold.split('    func warmAliases() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('Catalog.aliasMap(shelf: ReadingShelf(classic: classic, vault: vault, library: library, sermons: sermons))', warm)
        for hole in ('write(', 'UserDefaults', 'LaunchCache'):
            self.assertNotIn(hole, warm)

    def test_a_launch_out_of_sight_says_so(self):
        # A launch built with the app not in front has no launch time, but leaves where its time went, and what a
        # launch cut short leaves says it was in the background (the iPad's three rows of 2026-11-22 couldn't).
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        self.assertIn('launch("launch-background", Date().timeIntervalSince(from), phases: LaunchPhases.report())', log)
        body = log.split('    static func windowBody() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(body.find('if !sawWindow, outOfSight { LaunchPhases.fact(.background) }'), body.find('LaunchPhases.mark(.window)'))
        self.assertIn('if !sawWindow, outOfSight { LaunchPhases.fact(.background) }', body)
        self.assertIn('let phases = launching || !reached.marks.isEmpty ? reached : nil', log)
        reader = (SOURCES.parent.parent / 'server/timing.py').read_text()
        self.assertIn("background=launches(rows, 'launch-background')", reader)

    def test_only_a_stroke_he_wrote_is_logged_as_one(self):
        # The real iPad, 2026-11-09: PencilKit reports a change when a page is loaded too, so a 3.34 s
        # freeze at launch read as "drawing box.stroke".
        canvas = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        def body(name):
            return canvas.split(f'func {name}(', 1)[1].split('\n        }\n', 1)[0]
        self.assertNotIn('TimingLog', body('canvasViewDrawingDidChange'))
        for used in ('canvasViewDidBeginUsingTool', 'canvasViewDidEndUsingTool'):
            self.assertIn('TimingLog.action("drawing box.stroke")', body(used), used)

    def test_the_box_in_a_tab_keeps_its_keys_to_itself(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertNotIn('.keyboardShortcut("v", modifiers: .command)', sheet)
        self.assertNotIn('.keyboardShortcut("z", modifiers: .command)', sheet)
        self.assertNotIn('.keyboardShortcut("s", modifiers: .command)', sheet)

    def test_the_ipads_sidebar_never_moves_the_tabs(self):
        # The author, 2026-11-02: "I click the side button and suddenly close it again and the tabs are all
        # different". It slides over the tiles, so their room never changes when it opens.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        self.assertIn('.navigationSplitViewStyle(.prominentDetail)', root)

    def test_nothing_runs_on_a_worker_past_its_caller(self):
        # A detached task doesn't hear of its caller's cancelling: each revision left another whole
        # read of the study's handwriting running (14 at once, 5.9 GB, lane ipad-repair).
        search = (SOURCES / 'Model/LatestSearch.swift').read_text()
        self.assertIn('withTaskCancellationHandler', search)

    def test_a_save_reads_prayer_only_when_it_touched_prayer(self):
        life = (SOURCES / 'Model/PrayerLifecycle.swift').read_text()
        self.assertIn('if self.keepsArchive, affectsPrayer || affectsAvailability {', life)

    def test_the_notes_tab_beside_the_drawing_box_is_only_its_line(self):
        # Lane S1 (docs/reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md):
        # beside the iPad's drawing box the Notes tab shows only the line naming the note being
        # written: its pages, live there, made an AttributeGraph cycle that hung the app.
        notes = (SOURCES / 'Views/NotesPane.swift').read_text()
        self.assertIn('if !boxWrites { chapterColumn }', notes)

    def test_a_selection_reported_inside_the_text_views_update_waits_a_turn(self):
        # Lane S1 (docs/reliability/a-selection-set-inside-the-text-views-update-lane-s1-2026-10-24.md):
        # set inside the iPad's chapter text view's update, the selection made an AttributeGraph cycle
        # beside the drawing box; it waits a turn, and only the latest report lands, and only if
        # nothing set the selection meanwhile (a reveal queued earlier, the model).
        chapter = (SOURCES / 'Views/ChapterText.swift').read_text()
        self.assertIn('ChapterTextUpdate.depth += 1\n        defer { ChapterTextUpdate.depth -= 1 }', chapter)
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        self.assertIn('guard ChapterTextUpdate.reports == report, model.selection == was else { return }', reader)

    def test_the_condensed_head_never_drops_the_chapter_arrows(self):
        # Lane reader-nav, W1-74: both tours lost the next chapter because the condensed head's
        # narrower layouts dropped ‹ › while Back showed. Every layout of the condensed head keeps
        # them; the Bible's chip and Back's words go first.
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        self.assertEqual(condensed_head_problems(reader), [])
        # Self-test: main before the lane (a layout with only the title and Back) fails.
        self.assertTrue(condensed_head_problems('''
    private func condensedHeader(_ plan: PageRoom.Plan) -> some View {
                ViewThatFits(in: .horizontal) {
                    AnyView(HStack { title(24); steps; backButton(.short) })
                    AnyView(HStack { title(20); backButton(.icon) })
                }
                headToolsCompact
        '''))

    def test_the_iphone_reaches_its_reading(self):
        # Lane reader-phone + lane iphone-tabs-dock: the iPhone bottom bar never shrinks on scroll
        # (amending decision 152's 8a); the picker takes a bookmark off by its uid, never by an index
        # into a list that re-sorts; the iPhone's selection row has Cross refs, Copy with reference
        # and Clear selection.
        phone = (SOURCES / 'Views/PhoneRoot.swift').read_text()
        self.assertIn('PhoneBottomBar()', phone)
        self.assertNotIn('tabBarMinimizeBehavior(.onScrollDown)', phone)
        nav = (SOURCES / 'Model/ReaderNavigation.swift').read_text()
        self.assertIn('static func minimizes(_ tab: PhoneTab) -> Bool { false }', nav)
        picker = (SOURCES / 'Views/PassagePicker.swift').read_text()
        marks = picker[picker.index('private var bookmarkList'):picker.index('// MARK: What the grids mark')]
        self.assertNotIn('.onDelete', marks)
        self.assertEqual(marks.count('[uid = b.uid] in model.removeBookmark(uid)'), 2)
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        self.assertIn('AnyView(oneRow(anchor, notes: notes, level: .phone, original: original))', reader)
        for name in ('.accessibilityIdentifier("selection-copy")', '.accessibilityIdentifier("selection-clear")',
                     'if roomy || phone, !book, model.reference.hasCrossrefs'):
            self.assertIn(name, reader)

    def test_the_chapter_keeps_its_sideways_place_when_its_offset_is_set(self):
        # Lane side-margins: with the writing margins on, the chapter's text view scrolls sideways too.
        # Code that moves it up or down keeps where it is sideways (or goes to the text centred, homeX);
        # an x of 0 would throw the page to its left margin. iOS's offsets and the Mac's clip scrolls.
        text = (SOURCES / 'Views/ChapterText.swift').read_text()
        import re
        for call in re.findall(r'setContentOffset\(([^\n]*)\)', text):
            self.assertNotIn('.zero', call, call)
            self.assertNotRegex(call, r'CGPoint\(x: 0[,)]', call)
        for call in re.findall(r'clip\.scroll\(to: ([^\n]*)\)', text):
            self.assertNotRegex(call, r'NSPoint\(x: 0[,)]', call)
        self.assertNotIn('view.scroll(.zero)', text)
        # Lock to the Text holds it at home whatever moves it: the Mac's clip and iOS's offset.
        self.assertIn('final class LockingClip: NSClipView', text)
        self.assertIn('final class PageScroller: UIScrollView', text)
        self.assertIn('let moves = page > shown + 0.5 && !locked', text)
        # The sideways scroller never takes the Pencil, whatever the Reader option (the branch review).
        ink = (SOURCES / 'Views/ScriptureInkView.swift').read_text()
        self.assertIn('let types = pan.allowedTouchTypes.filter { $0.intValue != UITouch.TouchType.pencil.rawValue }', ink)
        # Only he moves it sideways: until a move by hand it stays at home, whatever code scrolls it.
        self.assertIn('final class HandScroller: NSScroller', text)

    def test_the_mac_chapter_keeps_the_systems_scroll_bars_at_the_tiles_edges(self):
        # Lane scroll-bars (2026-12-05, the author: "bad glitch of the placement of the scroll bar"): a
        # scroller subclass that doesn't call itself compatible with overlay scrollers makes AppKit
        # give its whole scroll view the always-drawn bars, on a Mac set to show them only while
        # scrolling; and a bottom content inset (the chapter's end room) insets the bars too, so the
        # sideways bar lay across the page that far above the tile's bottom. Every NSScroller subclass
        # says it is compatible, and the end room is set only by setEndRoom, which puts the bars back.
        import re
        for path in sorted(SOURCES.rglob('*.swift')):
            source = path.read_text()
            for found in re.finditer(r'class (\w+): NSScroller \{', source):
                body = source[found.end():].split('\n        }\n', 1)[0]
                self.assertIn('override class var isCompatibleWithOverlayScrollers: Bool { true }', body,
                              f'{found.group(1)} in {path.name}')
        text = (SOURCES / 'Views/ChapterText.swift').read_text()
        mac = text[text.index('final class ChapterScrollView: NSScrollView'):text.index('func makeNSView(context: Context) -> NSScrollView')]
        room = mac[mac.index('func setEndRoom(_ room: CGFloat)'):].split('\n        }\n', 1)[0]
        self.assertIn('scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: -room, right: 0)', room)
        update = text[text.index('func update(_ scroll: NSScrollView, coordinator: Coordinator)'):text.index('static func bringNearTop(')]
        self.assertIn('(scroll as? ChapterScrollView)?.setEndRoom(paged ? 0 : endRoom)', update)
        self.assertNotIn('scroll.contentInsets = ', update)

    def test_the_margin_keeps_its_width_with_no_glosses(self):
        # Lane Cross refs in the column (decision 178): the cross references left the margin, so most
        # chapters have no glosses. The margin must keep its width anyway, or margin writing and the
        # text's line breaks would move (the data-safety review's pin): always the glosses' gutter,
        # never left out for an empty chapter, and no cross-reference gloss back in it.
        glosses = (SOURCES / 'Views/MarginGlosses.swift').read_text()
        margin = glosses[glosses.index('static func margin('):glosses.index('struct MarginGlossColumn')]
        self.assertIn('ChapterMargin(gap: PageRoom.glossGap, width: PageRoom.glossGutter', margin)
        self.assertNotIn('isEmpty', margin)
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        body = reader[reader.index('private func glossMargin('):].split('\n    }\n', 1)[0]
        self.assertNotIn('isEmpty', body)
        self.assertNotIn('crossReferences', (SOURCES / 'Model/GlossReading.swift').read_text())
        self.assertNotIn('case crossReferences', (SOURCES / 'Model/PageMargins.swift').read_text())

    def test_the_app_model_keeps_its_view_keys_in_its_own_defaults(self):
        # Lane gate-evidence: `location`, `recent`, `lastChapters` and `recentVerses` go through the
        # defaults the model is given (`.standard` in the app), never `UserDefaults.standard` itself,
        # so another test process can't move a test's answer.
        found = []
        for path in sorted(SOURCES.rglob('*.swift')):
            for number, line in enumerate(path.read_text().splitlines(), 1):
                if 'UserDefaults.standard' not in line:
                    continue
                for key in ('location', 'recent', 'lastChapters', 'recentVerses'):
                    if f'forKey: "{key}"' in line:
                        found.append(f'{path.relative_to(SOURCES)}:{number} {key}')
        self.assertEqual(found, [])

    def test_an_unasked_question_is_kept_in_its_tab_file_never_in_preferences(self):
        # Lane ask-unfinished-question (W2-06): Ask my notes' question being typed goes to its tab's
        # StudyDrafts file, never to preferences (@AppStorage, UserDefaults) or a synced model.
        source = (SOURCES / "Views/AskMyNotesViews.swift").read_text()
        self.assertIn("StudyDrafts.keepAsk(", source)
        self.assertIn("StudyDrafts.ask(Store.folder, slot: model.slot, host: host)", source)
        found = [line.strip() for line in source.splitlines()
                 if 'question' in line and ('@AppStorage' in line or 'UserDefaults' in line or '@SceneStorage' in line)]
        self.assertEqual(found, [])

    def test_a_qa_launch_never_opens_the_real_study(self):
        """StoreStartup decides before storage opens (lane safety, 2026-10-22): a Release build given
        WOL_STORE_DIR is refused, and on the Mac a copy that isn't the installed app and has no Debug
        scratch store is refused; a refused launch's folder is a temporary one with sync off. The
        WOL_ prefix is never the test for QA intent (WOL_GREEN and WOL_IPAD are his shell's)."""
        source = (SOURCES / "Model/StoreStartup.swift").read_text()
        self.assertEqual(qa_launch_rule_problems(source), [])
        # Self-test: main's startup before the lane (Release ignored WOL_STORE_DIR and opened the
        # study; any WOL_* key let a build-folder copy open it) fails the check.
        before = '''
            return !installed && !environment.keys.contains { $0.hasPrefix("WOL_") }
            isStrayCopy = isMac && StrayCopy.isStray(bundlePath: bundlePath, home: home, environment: environment)
            let testFolder = isDebug ? environment["WOL_STORE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) } : nil
            folder = isStrayCopy ? temporaryDirectory.appendingPathComponent("wol-stray-" + scratchID, isDirectory: true)
                : testFolder ?? productionFolder
            let sync = cloudSync && !isStrayCopy && environment["WOL_LOCAL_ONLY"] != "1"
        '''
        self.assertGreaterEqual(len(qa_launch_rule_problems(before)), 3, qa_launch_rule_problems(before))

    def test_the_librarys_search_row_follows_the_room_offered_not_the_device_alone(self):
        """Lane old-findings, T1: the Library's page in a narrow tile on the Mac or the iPad showed the
        wide search row (its View picker and Sort menu keep their own widths, about 500 points), so the
        page was centred and cut off at the left. The folded row is chosen from the width the page is
        offered (`width`, kept after the flexible frame), on any device; never by `Device.isPhone`
        alone, and never from a size the row measured of itself. The heading's "Sort: …" follows it."""
        def problems(page):
            found = []
            library = page.split('struct LibraryPage: View {', 1)[-1].split('\nstruct ', 1)[0]
            row = library.split('private var searchRow: some View {', 1)[-1].split('\n    }\n', 1)[0]
            if 'if folded { phoneSearchRow } else { wideSearchRow }' not in row:
                found.append('the search row is not chosen by `folded`')
            if 'Device.isPhone' in row:
                found.append('the search row asks the device')
            if 'static func foldsSearchRow(width: CGFloat, phone: Bool = Device.isPhone) -> Bool { phone || width < foldedBelow }' not in library:
                found.append('`foldsSearchRow` is not the phone or a width under `foldedBelow`')
            if 'private var folded: Bool { Self.foldsSearchRow(width: width) }' not in library:
                found.append('`folded` is not worked out from the kept `width`')
            if not re.search(r'\.frame\(minWidth: 0, maxWidth: \.infinity[^\n]*\)\n\s*\.onGeometryChange\(for: CGFloat\.self\) \{ \$0\.size\.width \} action: \{ width = \$0 \}', library):
                found.append('`width` is not the room offered (a flexible frame before onGeometryChange)')
            heading = library.split('private func heading(', 1)[-1].split('\n    }\n', 1)[0]
            if 'if folded { Text("Sort: ' not in heading or 'Device.isPhone' in heading:
                found.append('the heading\'s Sort does not follow `folded`')
            return found
        self.assertEqual(problems((SOURCES / 'Views/LibraryPage.swift').read_text()), [])
        # Self-test: main's page before the lane (the wide row unless an iPhone) fails the check.
        before = '''
struct LibraryPage: View {
    private var searchRow: some View {
        @Bindable var model = model
        return Group {
            if Device.isPhone { phoneSearchRow } else { wideSearchRow }
        }
    }

    private func heading(_ count: Int, sort: Catalog.Sort) -> some View {
                if Device.isPhone { Text("Sort: \\(sort.name)").font(.caption).foregroundStyle(Theme.faint) }
    }
}
'''
        self.assertGreaterEqual(len(problems(before)), 4, problems(before))


def qa_launch_rule_problems(source):
    """What's missing from StoreStartup's rule that a QA launch never opens the real study."""
    code = '\n'.join(code_of(line) for line in source.splitlines())
    problems = []
    if re.search(r'hasPrefix\(\s*"WOL_"\s*\)', code):
        problems.append('the WOL_ prefix is not QA intent: name the store (WOL_STORE_DIR), not the prefix')
    refuses = re.search(r'(?P<rule>if asked != nil.+?)let refuses = refusal != nil\s*isStrayCopy = refuses', code, re.S)
    if not refuses:
        problems.append('decide the refusal first, then `let refuses = refusal != nil` and isStrayCopy from it')
    else:
        rule = refuses.group('rule')
        if not re.search(r'if asked != nil && !isDebug \{\s*refusal = \.releaseStore', rule):
            problems.append('a Release build given WOL_STORE_DIR must be refused, never open the study')
        if not re.search(r'else if isTheStudy \{\s*refusal = \.theStudy', rule):
            problems.append("a Debug WOL_STORE_DIR that is the study's folder must be refused")
        if not re.search(r'isMac && testFolder == nil && !StrayCopy\.isInstalled\(', rule):
            problems.append('on the Mac, only the installed app or a Debug scratch store opens a study')
    if not re.search(r'isTheStudy = named\.map \{ !Self\.apart\(\$0, from: productionFolder\) \}', code):
        problems.append("a scratch store is the study when it isn't apart from the study's folder (links followed)")
    if not re.search(r'folder = refuses \? temporaryDirectory', code):
        problems.append("a refused launch's folder is a temporary one, apart from the study")
    if not re.search(r'let sync = cloudSync && !refuses', code):
        problems.append('a refused launch never syncs')
    if not re.search(r'!\(isSimulator && isDebug\)', code):
        problems.append("a simulator's Debug run without a scratch store keeps sync off")
    return problems


class LeavesSourceTests(unittest.TestCase):
    def test_standalone_leaf_prepares_its_context_without_opening_the_notes_tab(self):
        source = (SOURCES / 'Model/LeafEntry.swift').read_text()
        opened = source.split('func openLeaf(', 1)[1].split('func openNoteLeaf(', 1)[0]
        self.assertNotIn('newNote(on: leaf.anchor)', opened)
        self.assertIn('canReplaceEditor(', opened)
        self.assertIn('notebookUID: nil, tags: []', opened)


    def test_copy_carries_observed_source_ids_and_their_erase_ancestry(self):
        source = (SOURCES / 'Model/LeafEntry.swift').read_text()
        self.assertIn('copiedLeafAncestry', source)
        self.assertIn('replaces: copyAncestry', source)
        self.assertNotIn('copied.filter', source, 'copy rows stay stored while source erases hide them')

    def test_leaf_overflow_keeps_source_width_without_rescaling_the_pen(self):
        source = (SOURCES / 'Model/StrokeOps.swift').read_text()
        paginate = source.split('static func paginateLeaf(', 1)[1].split('static func prepare(', 1)[0]
        self.assertIn('LeafContinuation.page(source: first.uid', paginate)
        self.assertNotIn('s.size *=', paginate)
        self.assertNotIn('space.pages.filter', paginate)

    def test_leaf_routing_does_not_accept_negative_format_coordinates(self):
        source = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        routing = source.split('func destination(start:', 1)[1].split('for (verse, gap)', 1)[0]
        self.assertIn('a.leafUID == nil ? s : 0', routing)

    def test_global_reread_keeps_its_container_until_the_batch_finishes(self):
        source = (SOURCES / 'Model/MarkLabel.swift').read_text()
        reading = source.split('func rereadMarks(', 1)[1].split('func adoptLeafMarkReading(', 1)[0]
        self.assertIn('Task<Void, Never>', reading)
        self.assertIn('withExtendedLifetime(container)', reading)
        tests = (SOURCES.parent / 'Tests/MarkReadingReviewTests.swift').read_text()
        batch = tests.split('func testGlobalRereadIncludesLeafFlagsWithoutLegacyDrawingIDs()', 1)[1].split('func testOwnSaveOfDifferentInk', 1)[0]
        self.assertIn('await batch.value', batch)
        self.assertIn('withExtendedLifetime(f.container)', batch)


    def test_page_shifts_track_leaf_stroke_replacements_and_restore_snapshots(self):
        mac = (SOURCES / 'Mac/MouseCanvas.swift').read_text().split('func shift(dx:')[1].split('var isEmpty:')[0]
        ios = (SOURCES / 'iOS/PencilCanvas.swift').read_text().split('func shift(dx:')[1].split('// MARK: Pasting')[0]
        self.assertIn('leafObjectsEdited', mac)
        self.assertIn('leafSnapshot', mac)
        self.assertIn('leafObjectsEdited', ios)
        self.assertIn('setDrawing(', ios)
        self.assertNotIn('target.shift(', ios)
        setter = (SOURCES / 'iOS/PencilCanvas.swift').read_text().split('func setDrawing(', 1)[1].split('func perform(', 1)[0]
        self.assertEqual(setter.count('clampingToPage: false'), 2, 'the box updates its width after shifting')

    def test_leaf_continuations_are_new_source_scale_pages_with_contiguous_origins(self):
        ops = (SOURCES / 'Model/StrokeOps.swift').read_text()
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        layer = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        self.assertNotIn('fitsLeafScale', ops)
        self.assertIn('continuationOf', leaves)
        self.assertIn('PageWritings.roomOffsets', layer)
        self.assertIn('continuationOf', (SOURCES / 'Model/LeafSession.swift').read_text())

    def test_continuation_paper_cannot_cover_an_earlier_lifts_ink(self):
        layer = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        self.assertIn('background: block.leafContinuationOf == nil', layer)
        picture = (SOURCES / 'Model/LeafPicture.swift').read_text()
        self.assertIn('background: background', picture)

    def test_failed_leaf_typing_outlives_its_removed_layer_and_retries_without_a_timer(self):
        layer = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        field = layer.split('final class TypingField:', 1)[1]
        self.assertIn('unsaved[ObjectIdentifier(self)] = self', field)
        self.assertIn('static func retryUnsaved()', field)
        for name in ('Views/PageWritingViews.swift', 'App/BookPen.swift'):
            self.assertIn('[container = model.context.container]', (SOURCES / name).read_text())

    def test_leaf_typing_waits_for_a_successful_save_before_finishing(self):
        layer = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        begin = layer.split('func beginLeafTyping(', 1)[1].split('fileprivate func laneClicked(', 1)[0]
        self.assertIn('field.canFinish', begin)
        session = (SOURCES / 'Model/LeafSession.swift').read_text()
        self.assertIn('LeafContinuation', session)

    def test_writing_session_is_owned_by_its_window_not_a_recycled_object_address(self):
        model = (SOURCES / 'App/AppModel.swift').read_text()
        session = (SOURCES / 'Model/PageWritingSession.swift').read_text()
        self.assertTrue('let pageWritingSession = PageWritingSession()' in model, 'the window must own its session')
        self.assertNotIn('static var sessions: [ObjectIdentifier:', session)
        self.assertNotIn('PageWritingSession.of(self)', session)

    def test_leaf_text_continues_by_rendered_lines_and_keeps_old_overflow_visible(self):
        session = (SOURCES / 'Model/LeafSession.swift').read_text()
        self.assertIn('LeafContinuation.textParts', session)
        self.assertIn('DrawingTexts.lines', session)
        page = (SOURCES / 'Model/PageWriting.swift').read_text()
        shown = page.split('if block.leafContinues {', 1)[1].split('}', 1)[0]
        self.assertIn('block.leafLowest', shown)

    def test_inline_leaf_eraser_removes_ids_without_rebuilding_an_empty_canvas(self):
        ops = (SOURCES / 'Model/StrokeOps.swift').read_text()
        self.assertIn('removeLeafStrokes', ops)

    def test_leaf_overflow_is_prepared_before_bounded_encoding(self):
        source = (SOURCES / 'Model/StrokeOps.swift').read_text()
        conversion = (SOURCES / 'Model/PencilConversion.swift').read_text()
        self.assertIn('leafParts', source)
        self.assertIn('paginateLeaf', source)
        self.assertIn('clampingToPage: false', source)
        self.assertIn('clampingToPage', conversion)
        self.assertIn('lease.added = leases.flatMap', source)
        self.assertIn('pages: parts.map', source)

    def test_leaf_layout_consumes_its_activation_line_only_when_another_page_arrives(self):
        source = (SOURCES / 'Model/PageWriting.swift').read_text()
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertIn('WritingLeaves.pageHeight', source)
        self.assertIn('last: block.leafLast', source)
        self.assertIn('last: index == pages.count - 1', leaves)

    def test_leaf_height_layout_uses_its_prepared_extent_without_decoding_ink(self):
        source = (SOURCES / 'Model/PageWriting.swift').read_text().split('static func shownHeight(', 1)[1].split('if block.place == .room', 1)[0]
        self.assertNotIn('DrawingFormat.decode', source)
        self.assertIn('lowest: block.leafLowest', source)
        session = (SOURCES / 'Model/LeafSession.swift').read_text()
        # The page's bounds come with its bytes, worked out once per value (lane speed-audit, encodedLeafPage).
        self.assertIn('leafLowest: encoded.bounds.map { Double($0.maxY) }', session)
        self.assertIn('WritingLeaves.bounds(drawing))', (SOURCES / 'Model/WritingLeaves.swift').read_text().split('func encodedLeafPage', 1)[1])

    def test_writing_lane_fit_counts_textkits_line_fragment_padding(self):
        margins = (SOURCES / 'Model/PageMargins.swift').read_text()
        chapter = (SOURCES / 'Views/ChapterText.swift').read_text()
        # Lane side-margins retired the lane's fold (250, 170, then none as the text neared its least):
        # the margins keep one width at every tile width and the page moves sideways instead.
        self.assertIn('static let marginWidth: CGFloat = 300', margins)
        self.assertNotIn('laneWidths', margins)
        self.assertNotIn('narrowLane', margins)
        self.assertIn('view.textContainer?.lineFragmentPadding = PageRoom.lineFragmentPadding', chapter)
        self.assertIn('view.textContainer.lineFragmentPadding = PageRoom.lineFragmentPadding', chapter)

    def test_room_controls_do_not_ceil_an_exact_line_up_from_roundoff(self):
        source = (SOURCES / 'Model/PageWriting.swift').read_text().split('static func roomControlLines(')[1].split('/// A height')[0]
        self.assertIn('lines.nextDown', source)

    def test_leaf_canonical_exclusions_are_ancestry_roots_including_withheld_legacy_elements(self):
        rule = (SOURCES / 'Model/WritingPieces.swift').read_text()
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertIn('ancestrySources:', rule)
        self.assertIn('excluded.contains(id)', rule)
        self.assertIn('leaf-copy-seed/', leaves)
        self.assertNotIn('replay.steps.flatMap', leaves)
        self.assertIn('existing[id] != nil || observed.contains(id)', leaves)

    def test_leaf_geometry_does_not_store_display_trailing_padding(self):
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        drawing = leaves.split('static func drawing(')[1].split('struct Page:')[0]
        self.assertNotIn('DrawingFormat.lineGap', drawing)
        self.assertIn('DrawingFormat.maxHeight', drawing)
        height = leaves.split('static func pageHeight(', 1)[1].split('static func stack(', 1)[0]
        self.assertIn('lineHeight / max(scale,', height, 'display trailing room belongs in stack')

    def test_flag_question_ops_resolve_live_pages_before_legacy_fallback(self):
        ops = (SOURCES / 'Model/ClaudeOps.swift').read_text().split('case "flagQuestion":')[1].split('case "labelQuestion":')[0]
        self.assertIn('actions.notePages(n)', ops)
        self.assertIn('leafQuestionMarks', ops)
        self.assertIn('leaf: leaf, page: drawing', ops)

    def test_export_handwriting_ops_select_live_leaf_page_ids(self):
        ops = (SOURCES / 'Model/ClaudeOps.swift').read_text().split('case "exportHandwriting":')[1].split('default:')[0]
        self.assertIn('actions.notePages(note)', ops)
        self.assertNotIn('DrawingFormat.references(in: actions.body(note))', ops)

    def test_page_reference_preserves_every_positive_leaf_scale(self):
        reference = (SOURCES / 'Model/PageWriting.swift').read_text().split('static func reference(')[1].split('/// A drawing kept')[0]
        self.assertNotIn('max(em, 1)', reference)
        self.assertIn('em > 0', reference)

    def test_inline_leaf_undo_keeps_ids_and_its_own_removal_leases(self):
        queue = (SOURCES / 'Model/StrokeOps.swift').read_text()
        self.assertIn('case undoLeaf(', queue)
        self.assertIn('leafUndo', queue)
        undo = (SOURCES / 'Model/ScriptureInk.swift').read_text().split('if case let .leaf(uid, page) = change.target', 1)[1].split('guard let record', 1)[0]
        self.assertIn('.undoLeaf(', undo)
        self.assertNotIn('.restore(change.removed', undo)

    def test_leaf_moved_state_uses_first_completion_before_unmoved_graph_coverage(self):
        source = (SOURCES / 'Model/LeafMigration.swift').read_text().split('func noteHandwritingMoved(', 1)[1].split('func moveNoteHandwriting(', 1)[0]
        self.assertIn('replay.covers(', source)
        self.assertLess(source.index('completed.contains(note.uid)'), source.index('replay.covers('))

    def test_leaf_flag_words_change_only_when_the_box_revision_changed(self):
        source = (SOURCES / 'Model/Questions.swift').read_text().split('func recordLeafQuestions(', 1)[1]
        self.assertIn('mark.labelRevision != before.labelRevision', source)
        self.assertIn('flag.wordOrigin != "user"', source)

    def test_both_leaf_save_paths_keep_geometry_even_without_new_elements(self):
        source = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertEqual(source.count('made.pageGeometryJSON = geometry?.json'), 2)
        self.assertEqual(source.count('!fresh.isEmpty || geometry != nil'), 2)

    def test_leaf_recognition_prepares_and_adopts_live_page_leases(self):
        reading = (SOURCES / 'Model/MarkLabel.swift').read_text()
        self.assertIn('func questionLeases(onLeaf', reading)
        self.assertIn('markReadingSnapshot(flag)', reading)
        self.assertIn('adoptLeafMarkReading(', (SOURCES / 'Model/LeafEntry.swift').read_text())
        self.assertIn('controller.adoptSavedMarks(', reading)
        self.assertIn('self.source?.elements == source?.elements', reading)
        self.assertIn('lease.removedAt = flag.removedAt ?? leaf.removedAt', reading)
        words = (SOURCES / 'Views/MarkWordsViews.swift').read_text()
        self.assertIn('model.actions.markReadingSnapshot(flag)', words)
        self.assertNotIn('current.map(MarkLabel.Lease.init)', words)

    def test_leaf_loops_are_stored_and_resolved_with_their_elements(self):
        source = (SOURCES / 'Model/Questions.swift').read_text()
        leaf = source.split('func recordLeafQuestions(', 1)[1]
        self.assertIn('flag.outline = Questions.outlineText(mark.outline)', leaf)
        self.assertIn('func resolvedMark(', source)

    def test_unsupported_leaf_geometry_withholds_every_piece_of_the_page(self):
        source = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertIn('func unsupportedLeafPages(', source)
        self.assertIn('!blocked.contains(page)', source)

    def test_all_room_controls_start_from_the_shown_extent(self):
        source = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        self.assertEqual(source.count('PageWritings.roomControlLines(block, lineEms: lineEms)'), 3)

    def test_note_box_ui_tests_use_kept_ink_while_typing_across_a_save(self):
        ui_dir = SOURCES.parent / 'UITests'
        for file in ui_dir.glob('*.swift'):
            source = file.read_text()
            self.assertNotIn('!status().hasPrefix("Saved")', source, file.name)
            self.assertNotIn('(json()["replacing"] as? String).map { $0 !=', source, file.name)
        ui = (ui_dir / 'DrawingSavingUITests.swift').read_text()
        typing = ui.split('func testTypedWordsKeepTheirSpaceAndTheDrawingsPlaceholder()', 1)[1]
        self.assertLess(typing.index('typeAtEnd(" and "'), typing.index('write(app, at: 0.47)'))
        self.assertIn('waitForKeptStroke(after: whileTypingKeptCount)', typing)
        self.assertIn('assertLastKeptStrokeMatchesPage()', typing)
        self.assertIn('typeAtEnd("true", then: "God is good and true")', typing)

    def test_autosave_ui_checks_saved_ink_instead_of_a_retired_drawing_replacement(self):
        source = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('dump.keptStrokes = controller.baseline ?? []', source)
        ui = (SOURCES.parent / 'UITests/DrawingSavingUITests.swift').read_text()
        self.assertIn('firstKeptCount', ui)
        self.assertNotIn('(json()["replacing"] as? String).map { $0 != first }', ui)

    def test_leaf_history_snapshots_keep_ids_and_restore_only_owned_removals(self):
        controller = (SOURCES / 'App/DrawingController.swift').read_text()
        self.assertNotIn('private var leafEdits:', controller)
        self.assertIn('leafHistory.reconcileNative(snapshot)', controller)
        mac = (SOURCES / 'Mac/StrokeTools.swift').read_text()
        self.assertIn('LeafCanvasSnapshot?', mac)
        writing = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertIn('history.ownedRemovals', writing)
        self.assertIn('action: "restore"', writing)
        snapshot = (SOURCES / 'Model/LeafWritingHistory.swift').read_text().split('@MainActor final class', 1)[0]
        self.assertIn('var replacements: [String: [String]]', snapshot)
        self.assertIn('decodeIfPresent', snapshot)
        mac = (SOURCES / 'Mac/MouseCanvas.swift').read_text()
        getter = mac.split('var page: StrokeTools.Page {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('leafHistory.pageSnapshot', getter)
        self.assertNotIn('controller?.leafSnapshot(', getter)

    def test_note_thumbnails_reader_and_editor_exports_share_live_pages(self):
        for file in ('Views/NotesPane.swift', 'Views/HandwritingReader.swift', 'Views/HandwritingExportSheet.swift'):
            self.assertIn('notePages(', (SOURCES / file).read_text(), file)
        source = (SOURCES / 'App/AppModel.swift').read_text().split('func editDrawing(', 1)[1]
        self.assertIn('leafDrawingRoot(note.uid, drawing: uid) ?? actions.leafPages(leaf).first', source)
        self.assertNotIn('roots[uid] ?? uid', source)

    def test_standalone_leaf_captures_its_own_recovery_context(self):
        source = (SOURCES / 'Model/LeafEntry.swift').read_text()
        self.assertIn('leafEditingContext:', source)
        self.assertIn('request.leafEditingContext ?? editing', source)

    def test_copied_page_geometry_is_archived_with_its_piece(self):
        self.assertIn('pageGeometryJSON', (SOURCES / 'Model/WritingPieces.swift').read_text())
        self.assertIn('page_geometry', (SOURCES / 'Model/WritingArchive.swift').read_text())
        docs = (SOURCES.parent.parent / 'docs/claude-ops.md').read_text()
        self.assertIn('page_geometry', docs)
        self.assertIn('not an op input', docs)

    def test_bring_back_earlier_never_writes_a_rooms_deliberate_height(self):
        source = (SOURCES / 'Model/PageWriting.swift').read_text()
        restore = source.split('func bringBackEarlier(', 1)[1].split('func type(', 1)[0]
        self.assertIn('if writing.kind == .margin {', restore)
        self.assertLess(restore.index('if writing.kind == .margin {'), restore.index('writing.height ='))

    def test_leaf_copy_removes_selected_lineages_legacy_links_before_new_revision(self):
        source = (SOURCES / 'Model/LeafEntry.swift').read_text()
        copy = source.split('func saveLeafAsNewNote(', 1)[1].split('func keepLeafDrawing(', 1)[0]
        self.assertIn('snapshot.roots[link].map', copy)
        self.assertIn('actions.handwritingPageUID($0, root: root)', copy)
        self.assertLess(copy.index('snapshot.roots[link].map'), copy.index('actions.newNote('))

    def test_both_box_undo_routes_track_leaf_ancestry(self):
        mac = (SOURCES / 'Mac/MouseCanvas.swift').read_text()
        history = mac.split('func undo()', 1)[1].split('func clear()', 1)[0]
        self.assertEqual(history.count('leafObjectsRestored('), 2)
        ios = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        history = ios.split('func undo()', 1)[1].split('func clear()', 1)[0]
        self.assertEqual(history.count('leafObjectsRestored('), 2)
        self.assertIn('let before =', history)

    def test_box_conversion_explicitly_links_all_converted_strokes_on_both_platforms(self):
        for file in ('Mac/StrokeTools.swift', 'iOS/CanvasTools.swift'):
            source = (SOURCES / file).read_text()
            conversion = source.split('case .replaceHandwriting(let text):', 1)[1].split('case .verseCards', 1)[0]
            self.assertIn('leafHandwritingConverted(', conversion, file)

    def test_inline_leaf_commit_recomputes_combined_bounds_with_original_dimensions(self):
        source = (SOURCES / 'Model/StrokeOps.swift').read_text()
        commit = source.split('private func commit(', 1)[1].split('} catch let error', 1)[0]
        self.assertIn('actions.leafPages(leaf)', commit)
        self.assertIn('original: original', commit)
        rebuild = 'drawing = WritingLeaves.drawing(WritingLeaves.elements(drawing), original: drawing)'
        self.assertIn(rebuild, commit)
        for assignment in ('drawing.strokes +=', 'drawing.strokes ='):
            tail = commit.split(assignment, 1)[1]
            self.assertLess(tail.index(rebuild), tail.index('actions.writeLeaf('))

    def test_done_and_save_keep_empty_leaf_edits_before_closing(self):
        source = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        finish = source.split('private func finishBox()', 1)[1].split('private func takePageOut()', 1)[0]
        self.assertIn('if pageBlank, !emptyLeafEdit', finish)
        save = source.split('private func saveNow(', 1)[1].split('static var autosaveScale:', 1)[0]
        self.assertIn('!pageBlank || emptyLeafEdit', save)

    def test_leaf_typing_uses_the_layers_departure_lifecycle_and_captured_handler(self):
        source = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        self.assertIn('func beginLeafTyping(', source)
        begin = source.split('func beginLeafTyping(', 1)[1].split('fileprivate func laneClicked(', 1)[0]
        self.assertIn('typing = field', begin)
        self.assertIn('let onLeaf = spec.onLeaf', begin)
        self.assertIn('onLeaf(.type(', begin)
        self.assertIn('layer.beginLeafTyping(', source)

    def test_leaf_picture_cache_includes_displayed_and_drawing_dimensions(self):
        source = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        picture = source.split('private func drawPicture()', 1)[1].split('func strokesUnder(', 1)[0]
        key = picture.split('let key =', 1)[1].split('\n', 1)[0]
        for dimension in ('bounds.width', 'bounds.height', 'block.leafWidth'):
            self.assertIn(dimension, key)

    def test_handwritten_status_reads_a_live_note_leaf_without_needing_a_body_link(self):
        source = (SOURCES / 'App/AppModel.swift').read_text()
        status = source.split('var addsToHandwriting: Bool {', 1)[1].split('func marksInChapter()', 1)[0]
        self.assertIn('WritingLeaves.noteUID', status)
        self.assertIn('removedAt == nil', status)

    def test_note_leaf_flags_skip_removed_leaves_before_legacy_fallback(self):
        source = (SOURCES / 'Model/Questions.swift').read_text()
        flags = source.split('for f in mine.sorted(', 1)[1].split('guard let index = drawings.firstIndex', 1)[0]
        self.assertIn('guard leaf.removedAt == nil else { continue }', flags)

    def test_leaf_migration_has_its_own_checked_backup_before_open(self):
        source = (SOURCES / 'Model/Store.swift').read_text()
        self.assertIn('Study.n3-backup', source)
        self.assertLess(source.index('n3Backup ='), source.index('ModelContainer(for:'))

    def test_leaf_piece_reads_keep_n2s_missing_external_file_guard(self):
        for relative in ('Model/WritingLeaves.swift', 'Model/LeafMigration.swift'):
            source = (SOURCES / relative).read_text()
            self.assertNotIn('fetch(WritingPiece.self).map(WritingRule.piece)', source)
        # Leaves read pieces through the kept reading (docs/reliability/leaf-elements-replay-at-launch-2026-11-01.md),
        # which reads them with the guard.
        # Since lane journal a leaf's readers take the reading as the rule's sources (`acceptedLeafRuleSources`),
        # which is built on it; neither file fetches every piece bare.
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertTrue('acceptedLeafReading()' in leaves or 'acceptedLeafRuleSources()' in leaves)
        self.assertNotIn('fetch(WritingPiece.self)', leaves)
        migration = (SOURCES / 'Model/LeafMigration.swift').read_text()
        sources = migration.split('func acceptedLeafRuleSources()', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('acceptedLeafReading()', sources)
        reading = migration.split('func acceptedLeafReading()', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('readableWritingPieces()', reading)
        source = (SOURCES / 'Model/WritingPieces.swift').read_text()
        self.assertIn('func readableWritingPieces()', source)

    def test_room_snapshots_and_export_defaults_read_live_pieces(self):
        source = (SOURCES / 'Model/PageWriting.swift').read_text()
        snapshot = source.split('func keepEarlier(', 1)[1].split('private func earlierEvents', 1)[0]
        self.assertIn('bytes ?? drawnDrawing(writing)', snapshot)
        default = source.split('static func exportRows(', 1)[1].split('let iso', 1)[0]
        self.assertIn('drawnDrawing', default)

    def test_leaf_pages_use_the_shared_piece_drawability_rule(self):
        source = (SOURCES / 'Model/WritingPieces.swift').read_text()
        self.assertIn('p.placeKind == "leaf"', source)
        self.assertIn('p.space == "drawing-1000"', source)

    def test_leaf_canvas_fixes_page_and_scale_when_a_stroke_begins(self):
        route = (SOURCES / 'Views/ScriptureInkView.swift').read_text()
        self.assertIn('case let .leaf(', route)
        self.assertIn('drawingEm', route)
        ops = (SOURCES / 'Model/StrokeOps.swift').read_text()
        self.assertIn('case leaf(', ops)
        self.assertIn('case newRoom(', ops)

    def test_history_room_picture_keeps_width_from_its_visible_pieces(self):
        source = (SOURCES / 'Model/HistorySession.swift').read_text()
        self.assertIn('drawing.width = max(1000, min(DrawingFormat.maxWidth,', source)


    def test_history_leaf_snapshot_never_decodes_a_missing_external_piece(self):
        source = (SOURCES / 'Model/HistoryStore.swift').read_text()
        self.assertIn('missing.contains(p.uid) ? WritingRule.Piece', source)
        # One copy of each leaf, as ever; since lane journal the study's leaves without a journal day's own
        # (`studyLeafRows`), which history never shows on a chapter.
        self.assertRegex(source, r'WritingLeaves\.resolved\((Self\.historyHoldsJournal \? )?fetch\(WritingLeaf\.self\)')

    def test_leaf_history_controls_use_leaf_ids_and_readonly_modes_hide_removed_menu(self):
        # Lane margin-writing: a leaf's versions open from the page's Earlier Versions… row, by the
        # leaf's own uid, and nothing puts a history control on the page while he writes.
        places = (SOURCES / 'Model/PageVersions.swift').read_text()
        self.assertIn('actions.historyPlacesWithEarlier(Set(writings.map(\\.uid) + leaves.map(\\.uid)))', places)
        self.assertIn('.init(id: leaf.uid, title: HistoryPagePlaces.leafTitle(', places)
        removed = (SOURCES / 'Views/LeafViews.swift').read_text()
        self.assertIn('if model.historyIsNow, !leaves.isEmpty', removed)


    def test_no_history_corner_on_the_page_and_no_history_check_under_the_pen(self):
        # The author, 2026-12-05: the ↺ "would be at the top bar for all the chapter and NOT something
        # just there auto generated", and margin writing was laggy: every stroke kept asked which of
        # the page's places had an earlier version, only to show that arrow (lane margin-writing).
        layer = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        for gone in ('historyButton', 'history.earlier.place', 'bringBackEarlier', 'b.earlier', 'arrow.counterclockwise'):
            self.assertNotIn(gone, layer, gone)
        # What builds the page's blocks asks history nothing: only the list does, when he opens it.
        for file in ('Model/PageWritingSession.swift', 'Model/LeafSession.swift', 'App/BookPen.swift',
                     'Model/StrokeOps.swift', 'Views/ScriptureInkView.swift'):
            text = (SOURCES / file).read_text()
            for gone in ('historyPlacesWithEarlier', 'withEarlierWriting(', 'bringBackEarlier(uid'):
                self.assertNotIn(gone, text, f'{file}: {gone}')
        # The row is where Read Fresh is: Reader options, the View menu, the iPhone's chapter menu, a book's options.
        for file, call in (('Views/ReadingLookViews.swift', 'model.openPageVersions()'),
                           ('App/StudyCommands.swift', 'model.openPageVersions(book: model.currentBook)'),
                           ('Views/ReaderView.swift', 'model.openPageVersions()'),
                           ('Views/BookReader.swift', 'model.openPageVersions(book: session)')):
            self.assertIn('Button("Earlier Versions…") { ' + ('model.readerOptionsOpen = false; ' if 'ReadingLook' in file else '') + call + ' }',
                          (SOURCES / file).read_text(), file)
        # Both of a book's option menus have it: the iPhone's (`phoneTools`) has no View menu to fall back on.
        self.assertEqual((SOURCES / 'Views/BookReader.swift').read_text().count('Button("Earlier Versions…") { model.openPageVersions(book: session) }'), 2)
        # A page stroke and Add to note are named in the timing log, with their work.
        ops = (SOURCES / 'Model/StrokeOps.swift').read_text()
        self.assertIn('TimingLog.action("page.stroke")', ops.split('    func add(_ op: StrokeOp) {', 1)[1].split('\n    }\n', 1)[0])
        self.assertIn('TimingWork.add(.strokeKeep, since: began)', ops.split('    private func commit(', 1)[1].split('\n    }\n', 1)[0])
        model = (SOURCES / 'App/AppModel.swift').read_text()
        add = model.split('    func addSelectionToNote(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('TimingLog.action("note.add")', add)
        self.assertIn('TimingWork.add(.addToNote, since: began)', add)
        inputs = model.split('    func textInputs(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('TimingWork.add(.inputs, since: began)', inputs)

    def test_inline_leaves_and_removed_leaves_are_available_on_books_too(self):
        source = (SOURCES / 'App/BookPen.swift').read_text()
        self.assertIn('leafBlocks(', source)
        self.assertIn('newLeafOnBook', source)
        view = (SOURCES / 'Views/LeafViews.swift')
        self.assertTrue(view.exists())
        self.assertIn('Removed (', view.read_text())

    def test_removed_leaves_belong_to_the_shared_chapter_page_including_tiles(self):
        source = (SOURCES / 'Views/ReaderView.swift').read_text()
        page = source.split('private func pageContent(', 1)[1].split('private func chapterText(', 1)[0]
        entry = 'RemovedLeaves(book: chapter.book, chapter: chapter.chapter)'
        self.assertIn(entry, page, 'tiles use the embedded chapter page and need the same restore entry')
        self.assertEqual(source.count(entry), 1, 'one restore entry per chapter reader')
        self.assertNotRegex(page, r'if[^\n]*embedded[^\n]*RemovedLeaves', 'embedded readers must keep the restore entry')

    def test_removed_leaves_observe_study_changes_before_fetching_even_when_empty(self):
        source = (SOURCES / 'Views/LeafViews.swift').read_text()
        removed = source.split('struct RemovedLeaves: View {', 1)[1].split('struct LeafRemovalDialog:', 1)[0]
        body = removed.split('var body: some View {', 1)[1]
        self.assertIn('_ = model.revision', body, 'plain fetches do not observe the first removal or last restoration')
        self.assertLess(body.index('_ = model.revision'), body.index('model.actions.leaves('))

    def test_facing_page_and_fixed_room_sizes_are_retired(self):
        for relative in ('Model/FacingPage.swift', 'Views/FacingPageView.swift'):
            self.assertFalse((SOURCES / relative).exists(), relative)
        for relative in ('Model/PageWriting.swift', 'Views/ReaderView.swift', 'App/StudyCommands.swift'):
            source = (SOURCES / relative).read_text()
            self.assertNotIn('roomAmounts', source)
            self.assertNotIn('Make Room of a Size', source)


class HandwritingFindingSourceTests(unittest.TestCase):
    def test_handwriting_ui_runner_records_its_compiled_contract(self):
        ui = (SOURCES.parent / 'UITests/HandwritingFindingUITests.swift').read_text()
        self.assertIn('static let evidenceContract = "N6 UI runner: scoped All; coordinate reference tap; portrait phone"', ui)
        setup = ui.split('override func setUpWithError()', 1)[1].split('override func tearDown()', 1)[0]
        self.assertIn('XCTContext.runActivity(named: Self.evidenceContract)', setup)
        self.assertIn('XCTAttachment(string: Self.evidenceContract)', setup)
        self.assertIn('.keepAlways', setup)
        self.assertIn('activity.add(receipt)', setup)

    def test_handwriting_all_ui_queries_only_the_presented_results(self):
        views = (SOURCES / 'Views/HandwritingRefs.swift').read_text()
        all_results = views.split('struct HandwritingAllResults:', 1)[1].split('struct HandwritingResultRow:', 1)[0]
        self.assertIn('.accessibilityElement(children: .contain)', all_results)
        self.assertIn('.accessibilityIdentifier("handwriting.allResults")', all_results)
        ui = (SOURCES.parent / 'UITests/HandwritingFindingUITests.swift').read_text()
        flow = ui.split('func testSearchAllFilterOpenAndCorrect()', 1)[1].split('func testReferenceDenial', 1)[0]
        self.assertIn('allResults.buttons["handwriting.result"]', flow)
        self.assertIn('allResults.buttons["handwriting.correct"]', flow)
        self.assertIn('allResults.staticTexts["handwriting.count"]', flow)
        self.assertNotIn('app.buttons["handwriting.result"].firstMatch.waitForNonExistence', flow)

    def test_dotted_reference_ui_uses_a_real_tap_and_respects_phone_orientation(self):
        ui = (SOURCES.parent / 'UITests/HandwritingFindingUITests.swift').read_text()
        dotted = ui.split('func testDottedReferenceOpensFromTheExistingLeafEditor()', 1)[1].split('func testConfirmTwice', 1)[0]
        self.assertNotIn('dotted.isHittable', dotted, 'virtual accessibility elements may lack a UIKit hit point')
        self.assertIn('dotted.frame.intersection', dotted)
        self.assertIn('.withOffset(', dotted)
        self.assertIn('handwriting.confirmLink', dotted)
        landscape = ui.split('func testLandscapeKeepsSearchAndFiltersReachable()', 1)[1]
        self.assertIn('let canRotate = UIDevice.current.userInterfaceIdiom == .pad', landscape)
        self.assertIn('if canRotate {', landscape)
        self.assertIn('iPhone is portrait-only', landscape)

    def test_handwriting_all_is_presented_outside_the_lazy_search_list(self):
        source = (SOURCES / 'Views/RootView.swift').read_text()
        search = source.split('struct SearchSheet:', 1)[1].split('struct BibleSearchHelp:', 1)[0]
        self.assertIn('@State private var allHandwriting: HandwritingSearchRequest?', search)
        outer = search.split('.sheetSize(minWidth: 460, minHeight: 420)', 1)[1]
        self.assertIn('.sheet(item: $allHandwriting)', outer)
        self.assertIn('HandwritingAllResults(query: request.query, whereBook: request.whereBook', outer)
        group = (SOURCES / 'Views/HandwritingRefs.swift').read_text().split('struct HandwritingAllResults:', 1)[0]
        self.assertNotIn('.sheet(', group)
        self.assertIn('showAll(.init(query: query, whereBook: whereBook))', group)

    def test_grouped_search_uses_its_answer_for_handwriting_after_notes(self):
        source = (SOURCES / 'Views/RootView.swift').read_text()
        search = source.split('struct SearchSheet:', 1)[1].split('struct BibleSearchHelp:', 1)[0]
        notes = search.index('AnyView(notesSection)')
        handwriting = search.index('AnyView(HandwritingSearchGroup(query: Library.query(answer.searched).notesQuery, whereBook: answer.place, opened: leave, showAll:')
        meaning = search.index('if Meaning.available', notes)
        self.assertLess(notes, handwriting)
        self.assertLess(handwriting, meaning)
        self.assertNotIn('HandwritingSearchGroup(query: searched, whereBook: model.filter.book', search)
        for required in ('AnyView(booksSection)', 'AnyView(bibleSection)', 'search.field', 'search.count'):
            self.assertIn(required, search)
        self.assertIn('search.scope', (SOURCES / 'Views/TabPageViews.swift').read_text())

    def test_handwriting_correction_starts_with_the_complete_piece(self):
        source = (SOURCES / 'Views/HandwritingRefs.swift').read_text()
        sheet = source.split('struct PieceHandwritingCorrectionSheet:', 1)[1].split('struct HandwritingReferenceConfirmation:', 1)[0]
        self.assertNotIn('text = hit.text', sheet)
        self.assertIn('handwritingCorrectionDraft', sheet)

    def test_book_handwriting_navigation_and_glow_use_the_book_page(self):
        source = (SOURCES / 'App/HandwritingSearch.swift').read_text()
        self.assertIn('Reading.PageID', source)
        self.assertIn('openBook(', source)
        book = (SOURCES / 'App/BookPen.swift').read_text()
        self.assertIn('ink.handwriting =', book)
        self.assertIn('handwritingDecorations', book)

    def test_search_normalizes_handwriting_words_like_your_notes(self):
        source = (SOURCES / 'Views/RootView.swift').read_text()
        self.assertIn('HandwritingSearchGroup(query: Library.query(answer.searched).notesQuery, whereBook: answer.place', source)

    def test_handwriting_list_buttons_and_native_leaf_targets_are_independent(self):
        source = (SOURCES / 'Views/HandwritingRefs.swift').read_text()
        self.assertIn('.buttonStyle(.borderless).accessibilityIdentifier("handwriting.all")', source)
        self.assertIn('.buttonStyle(.borderless).accessibilityIdentifier("handwriting.correct")', source)
        self.assertIn('.buttonStyle(.borderless).accessibilityIdentifier("handwriting.reference")', source)
        overlay = (SOURCES / 'Views/HandwritingDecoration.swift').read_text()
        self.assertIn('HandwritingTapElement(accessibilityContainer: host)', overlay)
        self.assertIn('host.accessibilityElements', overlay)
        self.assertIn('host.subviews', overlay)
        self.assertNotIn('canvas.accessibilityElements =', overlay)
        self.assertIn('isOpaque = false', overlay)

    def test_handwriting_ui_seed_uses_checked_page_geometry(self):
        seed = (SOURCES / 'App/DebugScene+HandwritingFinding.swift').read_text()
        self.assertIn('SyntheticHandwriting.findingPage()', seed)
        self.assertIn('piece.pageGeometryJSON = WritingLeaves.Geometry(drawing).json', seed)
        fixture = (SOURCES / 'Model/SyntheticHandwriting.swift').read_text().split('static func findingPage()', 1)[1].split('static func written(', 1)[0]
        self.assertIn('DrawingFormat.checked', fixture)
        self.assertIn('height: 1000', fixture)
        self.assertIn('stroke.tool = "brush"', fixture, 'font contours retain their control points through the native canvas')

    def test_index_cost_distinguishes_window_memory_from_process_lifetime(self):
        source = (SOURCES.parent / 'Tests/PieceHandwritingIndexTests.swift').read_text()
        for label in ('baseline_rss_bytes', 'window_peak_rss_bytes', 'index_peak_increment_bytes', 'whole_process_lifetime_peak_rss_bytes'):
            self.assertIn(label, source)

    def test_place_index_has_worker_and_visible_element_contract(self):
        source = (SOURCES / 'Model/PieceHandwritingStore.swift').read_text()
        for required in ('actor PieceHandwritingStore', 'place_reads', 'line_elements', 'inputHash', 'WritingRule.shown', 'Task.checkCancellation()', 'Thread.isMainThread'):
            self.assertIn(required, source)
        self.assertNotIn('PKStrokeRecognizer', source)

    def test_handwriting_search_runs_query_on_worker(self):
        source = (SOURCES / 'Views/HandwritingRefs.swift').read_text()
        self.assertIn('LatestSearch.run', source)
        self.assertIn('LatestSearch.onWorker', source)
        for label in ('Your handwriting', 'All ', 'Correct…', 'Not a reference'):
            self.assertIn(label, source)
        for label in ('On the text', 'Margins', 'Rooms', 'Leaves', 'Sermons'):
            self.assertIn(label, (SOURCES / 'Model/PieceHandwritingStore.swift').read_text())

    def test_search_strips_are_worker_rasters_not_drawing_views(self):
        for name in ('HandwritingRefs.swift', 'HandwritingViews.swift'):
            source = (SOURCES / 'Views' / name).read_text()
            self.assertNotIn('DrawingCard(', source)
            self.assertNotIn('DrawingPicture(', source)
            self.assertIn('LatestSearch.onWorker', source)
            self.assertIn('HandwritingStrip', source)
        store = (SOURCES / 'Model/PieceHandwritingStore.swift').read_text()
        strip = store.split('struct HandwritingStrip:', 1)[1].split('actor PieceHandwritingStore', 1)[0]
        self.assertIn('precondition(!Thread.isMainThread)', strip)
        self.assertIn('HandwritingExport.paint', strip)

    def test_leaf_reference_taps_stay_native_and_leave_pencil_to_the_canvas(self):
        source = (SOURCES / 'Views/HandwritingDecoration.swift').read_text()
        leaf = source.split('struct HandwritingLeafGlow:', 1)[1]
        for required in ('controller.writing', 'controller.saving.inStudy', 'HandwritingTapRegions', 'allowedTouchTypes', 'touch.type == .direct', 'drawingGestureRecognizer.require(toFail: tap)'):
            self.assertIn(required, leaf)
        self.assertNotIn('.gesture(', leaf)
        self.assertNotIn('simultaneousGesture', leaf)
        self.assertIn('handwritingTapView', (SOURCES / 'iOS/PencilCanvas.swift').read_text())

    def test_changed_reference_overlay_is_not_skipped_with_changed_ink(self):
        source = (SOURCES / 'Views/ScriptureInkView.swift').read_text()
        only_marks = source.split('let onlyMarks =', 1)[1].split('let changed =', 1)[0]
        self.assertIn('new.handwriting == ink.handwriting', only_marks)
        self.assertIn('new.active == ink.active', only_marks)

    def test_choices_and_piece_corrections_are_archived(self):
        self.assertIn('ReferenceChoice.self', (SOURCES / 'Model/Models.swift').read_text())
        for name in ('StudyExport.swift', 'Importers.swift', 'PrayerStudyImportContract.swift'):
            self.assertIn('reference_choices', (SOURCES / 'Model' / name).read_text())
        self.assertIn('piece_id', (SOURCES / 'Model/StudyExport.swift').read_text())
        self.assertIn('legacyLines(uid)', (SOURCES / 'Model/StudyExport.swift').read_text(), 'new piece OCR is not archived')
        self.assertIn('case "referenceChoice":', (SOURCES / 'Model/ClaudeOps.swift').read_text())


class ListeningLifetimeSourceTests(unittest.TestCase):
    def test_weak_study_lease_drains_framework_temporaries_before_return(self):
        source = (SOURCES / 'Model/StudyContextAccess.swift').read_text()
        self.assertIn('autoreleasepool {', source)
        self.assertIn('withExtendedLifetime(container)', source)

    def test_delayed_playback_state_does_not_own_swiftdata_objects(self):
        player = (SOURCES / 'App/AudioPlayer.swift').read_text()
        source = player.split('struct SermonSource {', 1)[1].split('private(set) var sermonSource', 1)[0]
        tracker = (SOURCES / 'Model/SermonRecording.swift').read_text().split('final class ListeningPlayback {', 1)[1]
        for state in (source, tracker):
            self.assertNotRegex(state, r'\b(?:let|var)\s+\w+\s*:\s*(?:StudyActions|ModelContext|SermonSession|SermonRecording|ListeningSpan)\b')
        access = (SOURCES / 'Model/StudyContextAccess.swift').read_text()
        self.assertIn('weak var container: ModelContainer?', access)
        self.assertIn('weak var context: ModelContext?', access)
        self.assertIn('withExtendedLifetime(container)', access)

    def test_every_player_observer_rejects_retired_sources(self):
        player = (SOURCES / 'App/AudioPlayer.swift').read_text()
        observers = player.split('private func observe(', 1)[1].split('private func stopObserving()', 1)[0]
        self.assertEqual(observers.count('self.sourceID == request'), 4,
                         'KVO, failure, time and end delivery must each check their original source')
        self.assertEqual(observers.count('self.player?.currentItem === item'), 4)

    def test_sermon_listen_prepares_source_before_showing_bar_and_preloads_recheck(self):
        # One listen entry since decision 175: the sermon page's Listen, each ▶︎ and Listen from 12:34.
        self.assertIn('model.listenToSermon(sermon)', (SOURCES / 'Views/SermonPage.swift').read_text())
        row = (SOURCES / 'App/SermonListening.swift').read_text()
        listen = row.split('func listenToSermon(_ sermon:', 1)[1].split('func listenToSermon(_ uid:', 1)[0]
        self.assertLess(listen.index('AudioPlayer.shared.listen(to: source'), listen.index('listening = true'))
        self.assertNotIn('Task {', listen)
        bar = (SOURCES / 'Views/AudioViews.swift').read_text()
        self.assertIn('await player.preload(chapter)', bar)
        self.assertIn('player.listen(to: recent)', bar)
        player = (SOURCES / 'App/AudioPlayer.swift').read_text()
        preload = player.split('func preload(', 1)[1].split('func listen(', 1)[0]
        self.assertLess(preload.index('guard !hasSource, !starting'), preload.index('await load('))

    def test_audio_menu_and_import_review_use_the_tested_model_rules(self):
        bar = (SOURCES / 'Views/AudioViews.swift').read_text()
        self.assertIn('ForEach(player.menuItems)', bar)
        self.assertIn('case .sleepTimer: sleepItems', bar)
        self.assertIn('AudioMenu.endMessage(title: player.sourceTitle)', bar)
        review = (SOURCES / 'Views/PrayerStudyImportReview.swift').read_text()
        self.assertIn('resolution.description', review)
        self.assertNotIn('Conflicting · local version kept', review)
        self.assertNotIn('Import missing records', review)

    def test_replacement_seek_uses_the_playback_audio_session_setup(self):
        player = (SOURCES / 'App/AudioPlayer.swift').read_text()
        seek = player.split('func seek(to seconds:', 1)[1].split('func step(', 1)[0]
        self.assertIn('if success && playing { play() }', seek)
        play = player.split('func play() {', 1)[1].split('func pause()', 1)[0]
        self.assertIn('prepareAudioSession()', play)
        self.assertIn('setCategory(.playback, mode: .spokenAudio)', player)
        self.assertIn('setActive(true)', player)


def condensed_head_problems(source):
    """Every layout in the condensed head's ViewThatFits keeps the chapter arrows (W1-74)."""
    start = source.find('private func condensedHeader(')
    if start < 0:
        return ['no condensedHeader']
    body = source[start:source.find('headToolsCompact', start)]
    layouts = body.split('AnyView(')[1:]
    if not layouts:
        return ['no layouts in the condensed head']
    return [f'layout {i + 1} drops ‹ ›' for i, layout in enumerate(layouts) if 'steps' not in layout]


def slim_head_problems(source):
    """Every layout in a slim tile's head keeps the chapter arrows, Forward and the chapter's map (lane tiles-slim)."""
    start = source.find('private func slimHeader(')
    if start < 0:
        return ['no slimHeader']
    body = source[start:source.find('headTools.environment', start)]
    layouts = body.split('AnyView(')[1:]
    if not layouts:
        return ['no layouts in the slim head']
    problems = []
    for i, layout in enumerate(layouts):
        for part in ('steps', 'forwardButton', 'backButton', 'slimMap'):
            if part not in layout:
                problems.append(f'layout {i + 1} drops {part}')
    return problems


class TilesSlimSourceTests(unittest.TestCase):
    def test_a_slim_head_keeps_its_arrows_forward_and_map(self):
        self.assertEqual(slim_head_problems((SOURCES / 'Views/ReaderView.swift').read_text()), [])

    def test_slim_is_decided_by_the_frames_with_the_keyboard_ignored(self):
        tiles = (SOURCES / 'Views/TilesView.swift').read_text()
        self.assertIn('keyboardUp && roomAtRest != .zero ? shown.frames(in: roomAtRest) : frames', tiles)
        self.assertIn('if !keyboardUp { roomAtRest = room }', tiles)

    def test_the_slim_selection_bar_adds_no_layout_to_measure(self):
        reader = (SOURCES / 'Views/ReaderView.swift').read_text()
        rows = reader.split('private func rows(', 1)[1].split('private func info(', 1)[0]
        # The phone's two rows and the four levels, each then once more with the book's short name, last
        # (lane xref-popup: reached only when no row with the whole reference fits).
        self.assertEqual(rows.split('Device.isPhone', 1)[1].count('AnyView(oneRow'), (2 + 1) + (4 + 1), 'the phone\'s rows and the levels')
        self.assertEqual(rows.count('abbreviated: true'), 2, 'one short-name row each, after the others')
        self.assertIn('styles(anchor, inline: tileSlim)', rows)

    def test_the_slim_back_to_writing_is_the_bars(self):
        sermon = (SOURCES / 'Views/SermonCapture.swift').read_text()
        button = sermon.split('struct SermonButton', 1)[1].split('// MARK: The passage editor', 1)[0]
        self.assertIn('model.resumeSermonCapture(going)', button)
        self.assertIn('"sermonReaderBarWrite"', button)
        self.assertIn('"sermonReaderBarTitle"', button)
        self.assertIn('model.sermonStrip(going, reading: false)', button)


class SchemaWaveSourceTests(unittest.TestCase):
    def test_round_three_note_state_remembers_what_was_stamped_before_legacy_edits(self):
        code = (SOURCES / 'Model/Models.swift').read_text().split('final class Note {', 1)[1].split('final class NoteRevision', 1)[0]
        self.assertIn('var stateDeleted: Bool?', code)
        self.assertIn('stateDeleted != (deletedAt != nil)', code)
        action = (SOURCES / 'Model/StudyActions.swift').read_text().split('func trash(_ note:', 1)[1].split('// Highlights', 1)[0]
        self.assertIn('stateDeleted = !restore', action)
        resolver = (SOURCES / 'Model/NoteRows.swift').read_text()
        self.assertIn('copies.max { order($0) < order($1) }', resolver)
        self.assertIn('stateDeleted.map { $0 != (removedAt != nil) }', resolver)
        self.assertLess(resolver.index('if a.changeUID'), resolver.index('if a.legacy'),
                        'Legacy edits only win within the same full stamp')
        self.assertLess(resolver.index('if a.legacy'), resolver.index('if a.removed !='),
                        'A legacy Restore must win its stamp before the conservative removal tie-break')
        for path in ('Model/NoteRows.swift', 'Model/StudyExport.swift', 'Model/PrayerStudyImportContract.swift'):
            self.assertIn('"state_deleted"', (SOURCES / path).read_text(), path)

    def test_round_two_legacy_reservation_includes_removed_rows_and_concurrent_copies(self):
        code = (SOURCES / 'Model/NoteAttachments.swift').read_text()
        guard = code.split('func checkLegacyPlace(', 1)[1].split('private func setAttachment', 1)[0]
        self.assertNotIn('deletedAt == nil', guard, 'A removed place still reserves its legacy identity')
        self.assertIn('Restore', guard)
        self.assertIn('by: \\.legacyPlace', code, 'Offline collisions must resolve before live filtering')
        state = code.split('private func setAttachment', 1)[1].split('enum NoteAttachments', 1)[0]
        self.assertIn('$0.legacyPlace == row.legacyPlace', state)

    def test_round_two_note_trash_and_restore_have_portable_ordered_state(self):
        code = (SOURCES / 'Model/Models.swift').read_text().split('final class Note {', 1)[1].split('final class NoteRevision', 1)[0]
        for field in ('var stateVersion: Int = 0', 'var stateChangedAt: Date?', 'var stateChangeUID: String = ""'):
            self.assertIn(field, code)
        resolver = (SOURCES / 'Model/NoteRows.swift').read_text()
        self.assertIn('effectiveStateVersion', resolver)
        action = (SOURCES / 'Model/StudyActions.swift').read_text().split('func trash(_ note:', 1)[1].split('// Highlights', 1)[0]
        self.assertIn('effectiveStateVersion', action)
        self.assertIn('stateVersion = version', action)
        for key in ('state_version', 'state_changed_at', 'state_change_id'):
            self.assertIn('"' + key + '"', (SOURCES / 'Model/StudyExport.swift').read_text())
            self.assertIn('"' + key + '"', resolver)
        self.assertIn('NoteRows.importState', (SOURCES / 'Model/Importers.swift').read_text())

    def test_round_two_bulk_filing_and_undo_update_all_note_copies(self):
        code = (SOURCES / 'Model/Organizing.swift').read_text()
        bulk = code.split('func file(_ items:', 1)[1].split('/// Tags every item', 1)[0]
        filing, undo = bulk.split('func refile(', 1)
        for action in (filing, undo):
            self.assertIn('try changeNoteMetadata(item.uid)', action)
        helper = (SOURCES / 'Model/HistoryStore.swift').read_text().split('func changeNoteMetadata(', 1)[1].split('func historyField(_ attachment:', 1)[0]
        self.assertIn('try noteRows(uid)', helper)
        self.assertIn('for copy in copies { update(copy) }', helper)
        self.assertEqual(helper.count('NoteRows.resolved(copies)'), 2)
        self.assertEqual(helper.count('keepHistoryField('), 2)

    def test_review_legacy_place_collision_is_checked_on_attach_and_restore(self):
        code = (SOURCES / 'Model/NoteAttachments.swift').read_text()
        self.assertGreaterEqual(code.count('try checkLegacyPlace('), 2)
        self.assertIn('anchor.firstChapter', code)

    def test_review_note_duplicates_resolve_before_predicates_and_export(self):
        code = (SOURCES / 'Model/StudyActions.swift').read_text()
        self.assertIn('func fetch(_ type: Note.Type', code)
        self.assertIn('NoteRows.resolved', code)
        self.assertIn('predicate.evaluate', code)
        self.assertIn('NoteRows.resolved(try all(Note.self))', (SOURCES / 'Model/StudyExport.swift').read_text())
        self.assertIn('try changeNoteMetadata(note.uid)', code)
        helper = (SOURCES / 'Model/HistoryStore.swift').read_text().split('func changeNoteMetadata(', 1)[1].split('func historyField(_ attachment:', 1)[0]
        self.assertIn('for copy in copies { update(copy) }', helper)
        self.assertIn('private func unlink(_ markUID: String) throws', (SOURCES / 'Model/Highlights.swift').read_text(),
                      'Logical-note read resolution must not reduce the physical copies updated by highlight removal')

    def test_review_cross_chapter_highlight_restore_checks_first_chapter(self):
        self.assertIn('sameWords(candidate.anchor.firstChapter)', (SOURCES / 'Model/Importers.swift').read_text())

    def test_review_source_refresh_protects_continuations(self):
        code = (SOURCES / 'Model/Importers.swift').read_text().split('static func take(', 1)[0]
        self.assertGreaterEqual(code.count('$0.endChapter ?? $0.chapter'), 2)
        self.assertNotIn('deletedAt == nil', code)

    def test_review_usage_is_not_fresh_restore_occupancy(self):
        code = (SOURCES / 'Model/PrayerStudyImportContract.swift').read_text()
        self.assertIn('ObjectIdentifier(FeatureUse.self)', code)
        self.assertIn('try freshRestoreIsEmpty(context)', code)
        self.assertIn('try freshRestoreIsEmpty(context)', (SOURCES / 'Model/Importers.swift').read_text())

    def test_review_phone_uses_only_your_writing_note_menu(self):
        code = (SOURCES / 'Views/NotesPane.swift').read_text().split('if !compactWriting', 1)[0]
        self.assertNotIn('Menu {', code)
        self.assertNotIn('model.noteOnChapter()', code)

    def test_review_writing_target_checks_continuation_overlap(self):
        code = (SOURCES / 'App/WritingInto.swift').read_text().split('func showsOn(', 1)[1].split('return false', 1)[0]
        self.assertIn('note.anchor.overlaps(', code)
        self.assertIn('$0.overlaps(', code)

    def test_review_side_by_side_is_not_counted_as_compare(self):
        self.assertNotIn('FeatureUse.count(.compareTranslations)', (SOURCES / 'Views/RenderingsSideBySide.swift').read_text())
        self.assertIn('FeatureUse.count(.compareTranslations)', (SOURCES / 'Views/LibraryViews.swift').read_text())

    def test_writing_menus_stay_outside_fitting_on_every_platform(self):
        # Lane w1-navigation (S7, F5): one + Note menu, the column's one way to start a note; never
        # inside a fitting layout and nothing measured (repeated sizing of a Menu can stall layout).
        code = (SOURCES / 'Views/YourWriting.swift').read_text()
        heading = code.split('// MARK: The heading', 1)[1].split('private func noteMenu', 1)[0]
        self.assertEqual(heading.count('noteMenu('), 1, 'One + Note menu in the heading, the same on every platform')
        self.assertRegex(heading, r'noteMenu\(short: Device\.isPhone\)\s*\.fixedSize\(horizontal: true, vertical: true\)')
        self.assertNotIn('ViewThatFits', heading, 'No fitting layout measures the + Note menu')
        for measuring in ('GeometryReader', 'onGeometryChange'):
            self.assertNotIn(measuring, heading, 'Menu sizing must not feed observed layout state')
        for gone in ('handButton', 'noteButton', 'NoteAttachmentHereButton'):
            self.assertNotIn(gone, code, f'{gone}: the pen button and the Attach row went into + Note')

    def test_plus_note_is_one_menu_holding_every_start(self):
        # Lane w1-navigation (S7): + Note's title names the place, then Typed, By Hand, Attach a Note
        # Here… (the chooser's one name, glossary) and No Passage Yet; the empty chapter is a hint only.
        code = (SOURCES / 'Views/YourWriting.swift').read_text()
        menu = code.split('private func noteMenu', 1)[1].split('/// New notes and highlights go in this notebook', 1)[0]
        self.assertIn('YourWritingStart.title(place: place?.name, chapter: chapterName)', menu)
        for item in ('"Typed"', '"By Hand"', '"Attach a Note Here…"', '"No Passage Yet"'):
            self.assertIn(item, menu)
        self.assertIn('NoteAttachmentChooser(target: target)', code)
        self.assertIn('.accessibilityIdentifier("yourWriting.newNote")', menu)
        self.assertIn('.accessibilityLabel("Add a note")', menu)
        self.assertNotIn('"A Note on \\(chapterName)"', code, 'the label named the chapter while a verse was selected')
        empty = (SOURCES / 'Views/FirstUseViews.swift').read_text().split('struct ChapterEmptyActions', 1)[1].split('\n}\n', 1)[0]
        self.assertNotIn('Button', empty, 'the empty chapter keeps a hint, never a fifth note entry (CROSS-LANE.md)')
        self.assertIn('+ Note', empty)

    def test_note_editor_writes_first_and_files_after(self):
        # Lane w1-navigation (S8, F12): the words come before File in…, and Save note shows only
        # while there's something to save (never a disabled one beside "Saved").
        editor = (SOURCES / 'Views/NotesPane.swift').read_text().split('struct NoteEditorView', 1)[1].split('struct FilingRow', 1)[0]
        words = editor.index('LiveNoteEditor(text:')
        self.assertGreater(editor.index('FilingRow()'), words, 'notebook and tags below the words')
        self.assertEqual(editor.count('FilingRow()'), 1)
        save = editor.split('private func saveButton', 1)[1].split('var body: some View', 1)[0]
        self.assertIn('NoteEditorFooter.shows(isUnsaved: editing.isUnsaved, draft: editing.draftUID != nil) != .saved', save)
        self.assertIn('model.saveNoteEndingTarget()', save, 'the save path is unchanged')
        self.assertIn('.keyboardShortcut(.return, modifiers: .command)', save)
        filing = (SOURCES / 'Views/NotesPane.swift').read_text().split('struct FilingRow', 1)[1].split('struct TagChip', 1)[0]
        self.assertIn('FileIn.isOpen(chosen: fileInOpen, pendingTags: TagEntry.names(in: newTag))', filing,
                      'the fold is held open while a typed tag waits')
        self.assertIn('store: AppModel.viewDefaults', filing, 'the fold is per-device view state, never the study')
        # The saves by themselves, keyed on the editor, are untouched.
        self.assertIn('model.autosaveNote(id: editing.id)', editor)

    def test_sidebar_follows_its_plan_and_keeps_every_row(self):
        # Lane w1-navigation (S4, F6, F24): SidebarPlan is the one list of the sidebar's rows (and the
        # iPhone's Browse); a row drawn outside it, or an old identifier dropped, fails here.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        sidebar = root.split('struct LibrarySidebar: View', 1)[1].split('struct TrashSheet', 1)[0]
        self.assertIn('ForEach(SidebarPlan.Group.allCases)', sidebar)
        self.assertIn('private func row(_ r: SidebarPlan.Row) -> AnyView', sidebar)
        # Every identifier in the sidebar is the plan's (none written as a literal there).
        self.assertIsNone(re.search(r'accessibilityIdentifier\("[^"]*\.sidebar"\)', sidebar),
                          'a sidebar row identifier goes in SidebarPlan.Row.id')
        plan = (SOURCES / 'Model/SidebarPlan.swift').read_text()
        rows = plan.split('enum Row: String', 1)[1].split('var group: Group', 1)[0]
        cases = re.findall(r'case ([a-zA-Z, ]+)\n', rows)
        names = [n.strip() for line in cases for n in line.split(',')]
        self.assertLess(names.index('library'), names.index('clippings'), 'Clippings no longer first: Read comes first')
        self.assertEqual(names[0], 'today')
        # Every case is drawn by row(_:).
        for name in names:
            self.assertIn(f'case .{name}:', sidebar, f'{name} has no drawing in LibrarySidebar.row(_:)')
        # The old identifiers: `clippings.sidebar`, `memory.sidebar`, `library.sidebar` and
        # `search.sidebar` are the plan's default (rawValue + ".sidebar"); My words and Layouts named.
        for old in ('clippings', 'memory', 'library', 'search'):
            self.assertIn(old, names)
        self.assertIn('default: rawValue + ".sidebar"', plan)
        self.assertIn('"mywords.sidebar"', plan)
        self.assertIn('"layouts.menu"', plan)
        organize = (SOURCES / 'Views/OrganizeViews.swift').read_text()
        self.assertIn('rail.new.notebook', organize)
        self.assertIn('rail.new.study', sidebar)
        # Housekeeping folds, remembered per device; a sync line in trouble shows above it.
        self.assertIn('@AppStorage("railHousekeeping", store: AppModel.viewDefaults)', sidebar)
        self.assertIn('HousekeepingSections(open: $housekeepingOpen, phone: phone, row: row)', sidebar)
        parts = (SOURCES / 'Views/SidebarParts.swift').read_text()
        house = parts.split('struct HousekeepingSections: View', 1)[1].split('extension Section', 1)[0]
        self.assertIn('SidebarPlan.aboveFold(trouble: trouble)', house)
        self.assertIn('alert: !trouble.isEmpty', house)
        # Groups joined through AnyView (the 1 MB Release stack rule).
        self.assertIn('private func groupView(_ group: SidebarPlan.Group) -> AnyView', sidebar)

    def test_only_housekeeping_reads_the_sync_ledger(self):
        # Review (w1-navigation): the ledger moves at every save and sync event; read in the
        # sidebar's body it rebuilt every row, count and fetch. Only Housekeeping's own view reads it.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        sidebar = root.split('struct LibrarySidebar: View', 1)[1].split('struct TrashSheet', 1)[0]
        self.assertNotIn('pulse.ledger', sidebar)
        self.assertNotIn('ReferenceSyncStatus', sidebar)
        parts = (SOURCES / 'Views/SidebarParts.swift').read_text()
        house = parts.split('struct HousekeepingSections: View', 1)[1].split('extension Section', 1)[0]
        self.assertIn('model.pulse.ledger.headline(', house)
        self.assertIn('ReferenceSyncStatus.shared.trouble', house)
        # One fold for Housekeeping, none for the groups: the Mac's sidebar List gives each section a
        # Hide/Show of its own unless told not to.
        fixed = parts.split('extension Section where Parent: View, Content: View, Footer: View', 1)[1].split('// MARK: end', 1)[0]
        self.assertIn('collapsible(false)', fixed)
        self.assertEqual(house.count('.railFixed()'), 2, 'the strip above the fold and Housekeeping itself')
        self.assertIn('.railFixed()', root.split('private func groupView', 1)[1].split('private func placeMenu', 1)[0])
        # VoiceOver hears the warning the orange mark shows.
        self.assertIn('.accessibilityLabel(alert ? "\\(title), needs you" : title)', parts)

    def test_changes_not_his_keep_no_passing_tab(self):
        # Review (w1-navigation): Claude's ops, notes shared in and a sermon's listening keep no
        # passing place tab; restored passing tabs get the grace.
        tabs = (SOURCES / 'App/PlaceTabs.swift').read_text()
        keep = tabs.split('func keepPassingPlaceActedIn', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('changesNotHis == 0', keep)
        take = (SOURCES / 'Model/ClaudeOps.swift').read_text().split('static func take(', 1)[1].split('let fm = FileManager.default', 1)[0]
        self.assertIn('model.changesNotHis += 1', take)
        self.assertIn('defer { model.changesNotHis -= 1 }', take)
        share = (SOURCES / 'Model/NoteShareInbox.swift').read_text().split('func takeSharedNotes()', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('notByHim { changed() }', share)
        self.assertIn('self.notByHim { self.changed() }', (SOURCES / 'App/SermonListening.swift').read_text())
        session = (SOURCES / 'App/BookSession.swift').read_text()
        self.assertIn('passingRestored()', session.split('func restoreTabs()', 1)[1].split('\n    }\n', 1)[0])

    def test_sidebar_places_open_through_open_place(self):
        # Lane w1-navigation (S3, F7): a place's row opens through openPlace (its tab passes unless
        # kept); menu commands and keys keep their own calls. Passing marks are view state.
        root = (SOURCES / 'Views/RootView.swift').read_text()
        sidebar = root.split('private func row(_ r: SidebarPlan.Row) -> AnyView', 1)[1].split('private var readingBooks', 1)[0]
        for place in ('today', 'library', 'drafts', 'memory', 'prayer', 'myWords', 'search', 'topicGuide', 'clippings', 'readiness', 'trash'):
            self.assertIn(f'model.openPlace(.{place})', sidebar, place)
        self.assertIn('Button("Open in New Tab") { model.openPlace(place, newTab: true) }', root)
        tabs = (SOURCES / 'App/PlaceTabs.swift').read_text()
        self.assertIn('guard canLeaveSermonScroll(to: page) else { return }', tabs, "a sermon's tab that won't let go keeps the tiles")
        self.assertIn('if let tab = ReaderTab(id: old) { close(tab) }', tabs, 'replaced as its × closes it (Undo Close Tab)')
        session = (SOURCES / 'App/BookSession.swift').read_text()
        save = session.split('func saveTabs()', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(save.index('guard Self.keepsViewSettings else { return }'), save.index('".passing"'),
                        'a debug copy never writes the passing marks')
        commands = (SOURCES / 'App/StudyCommands.swift').read_text()
        self.assertNotIn('openPlace(', commands, 'menu commands open kept tabs, as always')
        menu = (SOURCES / 'Views/BookTabs.swift').read_text()
        self.assertIn('"Let the Next Place Use This Tab"', menu, "a place tab never shows the look-up's wording")

    def test_feature_catalog_matches_the_readers_catalog_and_all_69_ways(self):
        import json
        code = (SOURCES / 'Model/FeatureUse.swift').read_text().split('enum FeatureCatalog:', 1)[1].split('\n}', 1)[0]
        cases = re.findall(r'case\s+\w+\s*=\s*"([^"]+)"', code)
        rows = json.loads((SOURCES.parents[1] / 'shared/feature-catalog.json').read_text())['features']
        self.assertEqual(len(cases), len(set(cases)))
        self.assertEqual(set(cases), {row['id'] for row in rows})
        self.assertEqual(len(rows), len(cases))
        self.assertTrue(all(type(row['counted']) is bool for row in rows))
        self.assertTrue({f'note.way.{n}' for n in range(1, 70)} <= set(cases))
        self.assertFalse(any(value.startswith('_') for value in cases), 'Internal start markers are never catalog features')

    def test_feature_count_api_accepts_only_catalog_cases(self):
        path = SOURCES / 'Model/FeatureUse.swift'
        self.assertTrue(path.exists(), 'W2-11 needs its production FeatureUse/FeatureCatalog implementation')
        code = path.read_text()
        signatures = re.findall(r'func\s+count\s*\(([^)]*)\)', code)
        self.assertTrue(signatures)
        self.assertTrue(all(re.fullmatch(r'\s*_\s+\w+\s*:\s*FeatureCatalog\s*', s) for s in signatures), signatures)
        self.assertNotRegex(code, r'func\s+count\s*<', 'No generic or free-text overload')
        for file in SOURCES.rglob('*.swift'):
            for argument in re.findall(r'FeatureUse\.count\s*\(([^)]+)\)', file.read_text()):
                self.assertRegex(argument.strip(), r'^\.[A-Za-z_]\w*$', f'{file}: content cannot enter the catalog')

    def test_feature_writer_owns_a_background_context_and_flushes_on_background(self):
        path = SOURCES / 'Model/FeatureUse.swift'
        self.assertTrue(path.exists())
        code = path.read_text()
        self.assertRegex(code, r'actor\s+FeatureUseRecorder|@ModelActor')
        self.assertNotIn('.mainContext', code)
        self.assertRegex(code, r'ModelContext\(|@ModelActor')
        self.assertRegex((SOURCES / 'WordsOfLifeApp.swift').read_text(), r'(?s)background.{0,1000}(FeatureUse|featureUse)')

    def test_tail_words_are_encrypted_and_all_tail_fields_travel_together(self):
        source = (SOURCES / 'Model/Models.swift').read_text()
        attachments = (SOURCES / 'Model/NoteAttachments.swift').read_text()
        for name, code in [('Note', source), ('Draft', source), ('NoteAttachment', attachments)]:
            body = code.split(f'final class {name} {{', 1)[1].split('\n}', 1)[0]
            for word in ('tailQuote', 'tailContextAfter'):
                self.assertRegex(body, rf'@Attribute\(\.allowsCloudEncryption\)\s+var {word}:\s*String\s*=\s*""', name)
            for field in ('endChapter', 'endVerse', 'endVerseOffset'):
                self.assertRegex(body, rf'var {field}:\s*Int\?', name)
            self.assertRegex(body, r'var tailSourceHashesJSON:\s*String\s*=\s*"\[\]"', name)

    def test_no_closed_range_uses_a_cross_chapter_end(self):
        pattern = re.compile(r'\b(?:\w+\.)?(?:start|startVerse)\s*\.\.\.\s*(?:\w+\.)?(?:endChapter|endVerse)\b')
        self.assertIsNotNone(pattern.search('anchor.start...anchor.endVerse'))
        self.assertIsNone(pattern.search('anchor.start...anchor.end'))
        for file in SOURCES.rglob('*.swift'):
            self.assertIsNone(pattern.search(file.read_text()), str(file))

    def test_no_passage_ui_uses_the_approved_names_and_drawing_finish_handoff(self):
        writing = (SOURCES / 'Views/YourWriting.swift').read_text()
        notes = (SOURCES / 'Views/NotesPane.swift').read_text()
        commands = (SOURCES / 'App/StudyCommands.swift').read_text()
        drawing = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('"No Passage Yet"', writing)
        self.assertIn('"No passage yet"', notes)
        self.assertIn('"New Note With No Passage"', commands)
        self.assertRegex(drawing, r'(?si)(noPassage|withoutPassage).{0,1600}finishBox|finishBox.{0,1600}(noPassage|withoutPassage)')

    def test_drawing_no_passage_shortcut_reaches_its_window_through_uikit(self):
        drawing = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('.modifier(DrawingCommandFocus())', drawing,
                      'The scene menu alone does not deliver the shortcut from the drawing box')
        bridge = (SOURCES / 'iOS/DrawingCommandFocus.swift').read_text()
        self.assertIn('UIKeyCommand(title: "New Note With No Passage"', bridge)
        self.assertIn('modifierFlags: [.command, .alternate, .shift]', bridge)
        self.assertIn('controller.addKeyCommand(newNoteCommand)', bridge,
                      'Install on the text fields and canvas ancestor, not a background sibling')
        self.assertIn('commandController?.removeKeyCommand(newNoteCommand)', bridge)
        self.assertIn('static func dismantleUIView', bridge)
        self.assertIn('weak var model: AppModel?', bridge)
        self.assertIn('responder.active', bridge)
        self.assertIn('window.isKeyWindow', bridge)
        self.assertIn('window.windowScene?.activationState == .foregroundActive', bridge)
        self.assertIn('model.drawing != nil', bridge)
        self.assertIn('FeatureUse.count(.noteWay51)', bridge)
        self.assertIn('model.newNoteWithoutPassage()', bridge)
        self.assertNotIn('finishDrawing(', bridge, 'The command queues through finishBox; it never saves a drawing itself')
        self.assertNotIn('first: AppModel', bridge, 'A drawing command belongs to its own window')

class CommentaryTemplatesSourceTests(unittest.TestCase):
    """Lane Commentary templates (decision 263)."""

    def test_the_template_showing_is_each_devices_choice_never_the_study(self):
        app = (SOURCES / 'App/AppModel.swift').read_text()
        line = next(l for l in app.splitlines() if 'var commentaryTemplate:' in l)
        self.assertIn('AppModel.viewDefaults.string(forKey: "everyWorkTemplate")', line)
        self.assertIn('AppModel.viewDefaults.set(commentaryTemplate, forKey: "everyWorkTemplate")', app)
        for path in SOURCES.rglob('*.swift'):
            text = path.read_text()
            for bad in ('UserDefaults.standard.set(commentaryTemplate', '@AppStorage("everyWorkTemplate")'):
                self.assertNotIn(bad, text, f'{path.name}: the device choice goes through viewDefaults')

    def test_a_removed_template_is_never_written_back(self):
        # Writes refuse a removed or unknown uid; only New and Your order's first write insert a record.
        order = (SOURCES / 'Model/CommentaryOrder.swift').read_text()
        setter = order.split('func setCommentaryOrder(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('That template was removed', setter)
        self.assertIn('No such template', setter)
        self.assertEqual(order.count('context.insert('), 4, 'Your order\'s first write, New, rename of an unkept Your order, the import')


class TrialCountersSourceTests(unittest.TestCase):
    """Lane trial-counters: each feature on trial is counted by one call, in the action its use completes in."""

    # case: (raw value, file, the function the one call is in)
    SITES = {
        'ownBookAdd': ('ownBook.add', 'Model/OwnBooks+Actions.swift', 'func addOwnBook('),
        'readAloudStart': ('readAloud.start', 'Model/ReadAloudListening.swift', 'func startReadingAloud('),
        'boardZoneAdd': ('board.zone.add', 'Model/StudyBoardZones.swift', 'func addBoardZone('),
        'boardPinFromBar': ('board.pin.fromBar', 'App/BoardPin.swift', 'func pinNow('),
        'boardZoneTap': ('board.zone.tap', 'Views/StudyBoardViews.swift', 'private func finishZoneDraft('),
        'boardCardSized': ('board.card.sized', 'Views/StudyBoardViews.swift', 'private func finishCardSize('),
        'planAllDays': ('plan.allDays', 'Model/TrialUses.swift', 'mutating func open('),
        'bibleProjectListen': ('bibleProject.listen', 'Model/TrialUses.swift', 'func openWebLink('),
        'sideMarginOpen': ('margin.side.open', 'Model/TrialUses.swift', 'static func moved('),
        'journalDayOpen': ('journal.day.open', 'App/JournalModel.swift', 'func openJournalDay('),
        'boardTextCard': ('board.textcard.made', 'Model/BoardTextCard.swift', 'func keep('),
        'boardPinTyped': ('board.pin.typed', 'App/BoardPin.swift', 'func pinTyped('),
        'boardPlacedAtTap': ('board.placed.atTap', 'App/BoardPin.swift', 'func landed('),
    }

    @staticmethod
    def body(code, head):
        """A function's text: from its line to the closing brace at that line's indent."""
        at = code.index(head)
        line = code.rfind('\n', 0, at) + 1
        indent = len(code[line:at]) - len(code[line:at].lstrip(' '))
        return code[line:code.index('\n' + ' ' * indent + '}\n', at)]

    def test_each_trial_is_counted_by_one_call_in_its_action(self):
        import json
        swift = (SOURCES / 'Model/FeatureUse.swift').read_text()
        rows = {row['id']: row['counted'] for row in json.loads((SOURCES.parents[1] / 'shared/feature-catalog.json').read_text())['features']}
        for case, (raw, path, head) in self.SITES.items():
            self.assertIn(f'case {case} = "{raw}"', swift, case)
            self.assertIs(rows.get(raw), True, raw)
            call = f'FeatureUse.count(.{case})'
            found = {str(f.relative_to(SOURCES)): f.read_text().count(call) for f in SOURCES.rglob('*.swift') if call in f.read_text()}
            self.assertEqual(found, {path: 1}, f'{raw} is counted once, in {path}')
            self.assertEqual(self.body((SOURCES / path).read_text(), head).count(call), 1, f'{raw} is counted in {head}')

    def test_a_trial_counts_where_its_use_completes(self):
        body = lambda path, head: self.body((SOURCES / path).read_text(), head)
        # A book: after its record is made and saved, past the same file's early return.
        book = body('Model/OwnBooks+Actions.swift', 'func addOwnBook(')
        self.assertLess(book.index('return uid'), book.index('if saving { try context.save() }'))
        self.assertLess(book.index('if saving { try context.save() }'), book.index('FeatureUse.count(.ownBookAdd)'))
        # A zone: after the board has it.
        zone = body('Model/StudyBoardZones.swift', 'func addBoardZone(')
        self.assertLess(zone.index('try updateStudyBoard(board, zones: zones)'), zone.index('FeatureUse.count(.boardZoneAdd)'))
        # Read aloud: only once the player has taken the text; the player's own readAloud (the next chapter read on,
        # the bar's Next) counts nothing, and his two starts are the only callers.
        listening = (SOURCES / 'Model/ReadAloudListening.swift').read_text()
        start = self.body(listening, 'func startReadingAloud(')
        self.assertLess(start.index('guard player.isReading(text.place) else { return }'), start.index('FeatureUse.count(.readAloudStart)'))
        self.assertEqual(listening.count('startReadingAloud('), 3, 'Listen on a chapter, Listen on a book page, and the function')
        self.assertNotIn('player.readAloud(', listening.replace(start, ''), 'his starts go through startReadingAloud')
        self.assertNotIn('FeatureUse.count', (SOURCES / 'App/AudioPlayer.swift').read_text())
        # A journal day: after the box was asked to open, and only when this call opened it.
        journal = body('App/JournalModel.swift', 'func openJournalDay(')
        self.assertLess(journal.index('openSermonBox(record)'), journal.index('FeatureUse.count(.journalDayOpen)'))
        self.assertRegex(journal, r'if !asked, [^\n]*\{ FeatureUse\.count\(\.journalDayOpen\) \}')
        for path in ('Model/SermonBox.swift', 'Model/LaunchBox.swift', 'Model/SermonResume.swift', 'Views/JournalPage.swift'):
            self.assertNotIn('journalDayOpen', (SOURCES / path).read_text(), f'{path}: a launch or a tab opens the box without a count')
        # A Listen link: only BibleProject's, and the link still opens whatever it is.
        link = body('Model/TrialUses.swift', 'func openWebLink(')
        self.assertIn('open(url)', link)
        self.assertIn('if Self.isBibleProject(url) { FeatureUse.count(.bibleProjectListen) }', link)

    def test_no_trial_count_is_in_a_view_or_a_repeated_callback(self):
        today = (SOURCES / 'Views/TodayView.swift').read_text()
        self.assertNotIn('FeatureUse.count', today)
        self.assertIn('Button("All days") { days.open() }', today)
        self.assertIn('.sheet(isPresented: $days.showing) { PlanDaysSheet(', today)
        sheet = today.split('struct PlanDaysSheet: View {', 1)[1].split('\n}\n', 1)[0]
        self.assertNotIn('AllDaysDoor', sheet); self.assertNotIn('.open()', sheet)
        door = self.body((SOURCES / 'Model/TrialUses.swift').read_text(), 'mutating func open(')
        self.assertLess(door.index('guard !showing else { return }'), door.index('FeatureUse.count(.planAllDays)'))
        reader = (SOURCES / 'Views/BookReader.swift').read_text()
        self.assertNotIn('FeatureUse.count', reader)
        self.assertIn('case .web(let url):\n            model.openWebLink(url) { openURL($0) }', reader)
        # The side margins: the rule decides once per move, from where it began and where it rests. The
        # watchers hear a drag's or a live scroll's two ends, never a scroll event between them.
        uses = (SOURCES / 'Model/TrialUses.swift').read_text()
        moved = self.body(uses, 'static func moved(')
        self.assertLess(moved.index('guard opened(from: start, to: end, home: home) else { return }'), moved.index('FeatureUse.count(.sideMarginOpen)'))
        self.assertEqual(uses.count('SideMarginUse.moved('), 2, 'the iPad\'s drag and the Mac\'s live scroll, each at its end')
        self.assertIn('func scrollViewWillEndDragging(', uses)
        self.assertIn('NSScrollView.didEndLiveScrollNotification', uses)
        for hole in ('scrollViewDidScroll', 'didLiveScrollNotification', 'boundsDidChangeNotification', 'scrollWheel', 'layoutSubviews'):
            self.assertNotIn(hole, uses, hole)
        text = (SOURCES / 'Views/ChapterText.swift').read_text()
        self.assertNotIn('FeatureUse.count', text)
        self.assertNotIn('SideMarginUse', text, 'the page only hands its scroller to the watch')
        self.assertEqual(text.count('SideMarginWatch'), 3, 'one watch on the Mac\'s scroll view and one on the iPad\'s scroller')
        self.assertIn('delegate = marginWatch', text)
        self.assertIn('scroll.marginWatch = SideMarginWatch(scroll)', text)


class N5RoundTwoSourceTests(unittest.TestCase):
    def test_meaning_picker_does_not_clear_palette_from_programmatic_filter_changes(self):
        source = (SOURCES / 'Views/NotesPane.swift').read_text()
        self.assertNotRegex(source, r'\.onChange\(of: model\.filter\.meaning\)\s*\{[^}]*palette\s*=')
        self.assertRegex(source, r'Picker\("Meaning", selection: Binding\(')

    def test_highlight_ui_queries_use_supported_containing_overloads(self):
        for name in ['HighlightStylesUITests.swift', 'HighlightMeaningsUITests.swift']:
            source = (SOURCES.parent / 'UITests' / name).read_text()
            self.assertNotIn('.containing(chip)', source)

class N7ReviewSourceTests(unittest.TestCase):
    def test_history_note_cards_use_the_projected_words_adapter(self):
        for name, card in [('Views/YourWriting.swift', 'struct WritingCard:'), ('Views/NotesPane.swift', 'struct NoteCard:')]:
            source = (SOURCES / name).read_text().split(card, 1)[1]
            if 'struct ' in source:
                source = source.split('\nstruct ', 1)[0]
            self.assertIn('model.noteCardWords(note.uid)', source)
            self.assertNotIn('lookup.words[note.uid]', source)

    def test_history_owner_gate_does_not_own_sync_or_background_drains(self):
        source = (SOURCES / 'App/AppModel.swift').read_text()
        sync = source.split('private func syncEvent(', 1)[1].split('func reconcileImportedMarks()', 1)[0]
        self.assertIn('try reconcileImportedMarks()', sync)
        self.assertIn('try maintenanceActions.reconcileMarks()', source)
        migration = source.split('func moveWritingInBackground()', 1)[1].split('private var movingWriting', 1)[0]
        self.assertIn('let actions = maintenanceActions', migration)
        queue = (SOURCES / 'Model/StrokeOps.swift').read_text()
        self.assertIn('self.actions = actions.maintenance', queue)

    def test_ops_refuse_history_before_any_drain(self):
        source = (SOURCES / 'Model/ClaudeOps.swift').read_text()
        entry = source.split('static func run(_ object:', 1)[1].split('// MARK: Values', 1)[0]
        self.assertIn('guard model.historyIsNow', entry)
        self.assertLess(entry.index('guard model.historyIsNow'), entry.index('model.drainPageWritingChecked()'))

    def test_remote_change_observers_never_make_core_data_wait(self):
        # A block observer given a queue makes the poster wait for it, and Core Data posts remote
        # changes from its own threads: main-queue observers per container hung N7's Mac suite
        # with 511 blocked threads. Observe with queue nil and hop to the main thread yourself.
        for path in SOURCES.rglob('*.swift'):
            code = path.read_text()
            for match in re.finditer(r'addObserver\(\s*forName:\s*\.NSPersistentStoreRemoteChange[^)]*?queue:\s*([^,)\s]+)', code):
                self.assertEqual(match.group(1), 'nil', f'{path.name}: remote-change observer on a queue')

    def test_retired_history_undo_names_are_absent_from_app_and_views(self):
        for folder in ['App', 'Views']:
            for path in (SOURCES / folder).rglob('*.swift'):
                source = path.read_text()
                for retired in ['historyPlaceUndo', 'historyNoteUndo', 'historyHighlightUndo']:
                    self.assertNotIn(retired, source, str(path))

    def test_views_open_new_drawings_through_checked_model_entry(self):
        notes = (SOURCES / 'Views' / 'NotesPane.swift').read_text()
        self.assertIn('model.beginDrawing()', notes)
        for path in (SOURCES / 'Views').rglob('*.swift'):
            self.assertNotRegex(path.read_text(), r'\bmodel\.drawing\s*=\s*(?:AppModel\.DrawingRequest|DrawingRequest|\.init)\s*\(', str(path))


class N3RoundTwelveSourceTests(unittest.TestCase):
    def test_leaf_replay_lifetime_test_owns_its_gate(self):
        source = (SOURCES.parent / 'Tests/LeafMigrationTests.swift').read_text()
        self.assertNotIn('ListeningTestGate', source)
        self.assertIn('private actor LeafReplayTestGate', source)
        for assertion in ('XCTAssertNil(released', 'await gate.release()', 'XCTAssertFalse(model.studyAccess.isAvailable)'):
            self.assertIn(assertion, source)

    def test_reader_has_one_word_menu_with_history_and_leaves(self):
        source = (SOURCES / 'Views/ReaderView.swift').read_text()
        self.assertEqual(source.count('wordMenu:'), 1)
        menu = source.split('wordMenu:', 1)[1].split('ink:', 1)[0]
        self.assertIn('model.historyVerseMenu(for:', menu)
        self.assertIn('model.leafMenu(for:', menu)

    def test_bring_back_receipt_and_undo_keep_removal_source(self):
        source = (SOURCES / 'Model/HistoryActions.swift').read_text()
        self.assertIn('"sourceRecord": removal.sourceRecordUID ?? NSNull()', source)
        undo = source.split('func undoPlaceBringBack(', 1)[1]
        self.assertIn('sourceRecordUID: sourceRecord', undo)
        self.assertIn('recorded.sourceRecordUID', undo)


class IPadFreezesSourceTests(unittest.TestCase):
    """Lane ipad-freezes (2026-12-05): the iPad's 3 s and 8 s stalls were every note's handwriting read again inside
    the chapter's layout (docs/reliability/the-ipads-3-s-and-8-s-stalls-2026-12-05.md)."""

    def test_a_note_written_on_a_leaf_is_answered_before_every_writing_piece_is_fetched(self):
        moved = swift_member((SOURCES / 'Model/LeafMigration.swift').read_text(), 'func noteHandwritingMoved(_ note: Note) -> Bool {')
        own = moved.index('if !stored.contains(where: { !DrawingFormat.references(in: $0.body).isEmpty }) { return true }')
        self.assertLess(own, moved.index('readableWritingPieces()'),
                        "the note's own history first: the fetch of every piece ran once per handwritten note")

    def test_the_mentions_never_read_dropped_handwriting_inside_the_layout(self):
        model = (SOURCES / 'App/AppModel.swift').read_text()
        mentions = swift_member(model, 'func noteMentions() -> [String: [Daily.Passage]] {')
        self.assertLess(mentions.index('holdDroppedWords()'), mentions.index('drawingWords(in: body, note: note)'),
                        'the words as last read stand in before any note is read')
        hold = swift_member(model, 'private func holdDroppedWords() -> Bool {')
        self.assertIn('settleDroppedWordsSoon()', hold, 'and the check that reads them again is asked for')
        self.assertIn('signature: []', hold, 'never taken for current words')
        # The words are kept where they are dropped, so another reader going first can't put the read back.
        words = model.split('func drawingWords(in body', 1)[1].split('drawingWordsCache: [String', 1)[0]
        self.assertIn('wordsDropped[uid] = words.text', words)
        # The stand-in is never written for the next launch.
        self.assertIn('guard mentionWords == nil,', swift_member(model, 'func keepMentionWords(in folder: URL = Store.folder) {'))

    def test_the_study_wide_reads_are_named_and_the_inventory_is_built_in_steps(self):
        pieces = swift_member((SOURCES / 'Model/WritingPieces.swift').read_text(), 'func readableWritingPieces() -> [WritingPiece] {')
        self.assertIn('TimingWork.span(.writingPieces)', pieces)
        model = (SOURCES / 'App/AppModel.swift').read_text()
        self.assertIn('TimingWork.add(.handwritingWords, since: began)', model)
        self.assertIn('TimingWork.span(.questions)', (SOURCES / 'App/KeptReads.swift').read_text())
        search = (SOURCES / 'App/HandwritingSearch.swift').read_text()
        self.assertIn('TimingWork.span(.handwritingIndex) { buildHandwritingInventory() }', search)
        decorations = swift_member((SOURCES / 'Views/HandwritingDecoration.swift').read_text(), 'func prepareHandwritingDecorations() async {')
        self.assertIn('await handwritingInventoryPaced()', decorations)
        self.assertNotIn('handwritingInventory()', decorations, 'never in one block after a change')


class N3LandingBlockerSourceTests(unittest.TestCase):
    def test_note_search_passes_the_note_and_skips_empty_drawing_work(self):
        source = (SOURCES / 'App/AppModel.swift').read_text()
        self.assertIn('drawingWords(in body: String, note: Note?', source)
        self.assertIn('guard !references.isEmpty || ownLeaf != nil else { return "" }', source)
        self.assertIn('noteDrawingCache', source)
        for start, end in [('func noteMentions()', '@ObservationIgnored var noteAttachmentCache'),
                           ('private func noteSearchable(', '/// One chapter')]:
            body = source.split(start, 1)[1].split(end, 1)[0]
            self.assertIn('drawingWords(in: body, note: note)', body)
            self.assertNotIn('drawingWords(in: body, noteUID:', body)

    def test_leaf_typing_uses_its_captured_destination_without_a_margin_anchor(self):
        source = (SOURCES / 'Views/PageWritingLayer.swift').read_text()
        body = source.split('func beginLeafTyping(', 1)[1].split('fileprivate func laneClicked', 1)[0]
        self.assertNotIn('spec?.at != nil', body)
        self.assertIn('onLeaf(.type(leaf, page, point, words))', body)
        self.assertIn('field.canFinish', body)
        self.assertIn('spec?.leafTypingAllowed == true', body)
        self.assertIn('leafTypingAllowed: historyIsNow', (SOURCES / 'Views/PageWritingViews.swift').read_text())

    def test_loaded_leaf_ink_keeps_saved_bodies_and_canvas_copy(self):
        controller = (SOURCES / 'App/DrawingController.swift').read_text()
        body = controller.split('var canvasLeafBaseline:', 1)[1].split('func leafSnapshot', 1)[0]
        self.assertNotIn('result.body =', body)
        canvas = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        self.assertIn('PencilConversion.LoadedStrokes', canvas)
        strokes = canvas.split('func strokes() -> [DrawingData.Stroke]', 1)[1].split('/// Room added above', 1)[0]
        self.assertGreaterEqual(strokes.count('loadedStrokes.strokes('), 2,
                                'Both live saves and asynchronous recovery must use the exact loaded bodies')



class SystemExtensionsSourceTests(unittest.TestCase):
    """Lane system-extensions (decision 176): the extensions never touch the study, the Today widget
    only reads, and only the real app reads the real group container's shared notes."""

    def test_the_extensions_link_no_study_models(self):
        folder = SOURCES.parent / 'SystemExtensions'
        found = []
        for path in sorted(folder.glob('*.swift')):
            code = path.read_text()
            for word in ('import SwiftData', 'StudyActions', 'ModelContext', 'ModelContainer'):
                if word in code:
                    found.append(f'{path.name}: {word}')
        self.assertEqual(found, [])

    def test_the_today_widget_writes_nothing(self):
        for name in ('TodayWidget.swift', 'TodayWidgetsMac.swift'):
            code = (SOURCES.parent / 'SystemExtensions' / name).read_text()
            self.assertNotIn('.write(', code, name)
            self.assertNotIn('removeItem', code, name)
        snapshot = (SOURCES / 'Model/TodayWidgetSnapshot.swift').read_text()
        self.assertNotIn('.write(', snapshot, 'the shared snapshot type only reads; the app writes it')

    def test_only_the_real_app_reads_the_real_shared_notes(self):
        code = (SOURCES / 'Model/NoteShareInbox.swift').read_text()
        body = code.split('var noteShareFolder: URL? {', 1)[1].split('\n    }', 1)[0]
        real = body.index('NoteShareInbox.groupFolder')
        self.assertIn('if keepsArchive && Self.keepsViewSettings { return NoteShareInbox.groupFolder }', body)
        self.assertLess(body.index('isStoredInMemoryOnly'), real, 'a study kept only in memory takes no shared notes')
        self.assertNotIn('groupFolder', body[real + len('NoteShareInbox.groupFolder'):])
        publishing = (SOURCES / 'Model/TodayWidgetPublishing.swift').read_text()
        self.assertIn('guard keepsArchive && Self.keepsViewSettings', publishing.split('func publishTodayWidget', 1)[1])


class FastLaunchSourceTests(unittest.TestCase):
    """Lane fast-launch, 2026-11-03: "it also takes SO LONG to open, all on a black screen."
    docs/reliability/slow-launch-on-black-2026-11-03.md."""

    def test_the_launch_screen_is_parchment_not_black(self):
        project = (SOURCES.parent/'project.yml').read_text()
        self.assertNotIn('UILaunchScreen: {}', project, 'an empty launch screen is a black one')
        screen = project.split('UILaunchScreen:', 1)[1].split('UIApplicationSceneManifest:', 1)[0]
        self.assertIn('UIColorName: LaunchParchment', screen)
        self.assertIn('UIImageName: LaunchMark', screen)
        colors = (SOURCES/'Assets.xcassets/LaunchParchment.colorset/Contents.json').read_text()
        self.assertIn('"dark"', colors, 'the dark look has its own parchment')
        self.assertEqual(len(re.findall(r'"color-space"', colors)), 2)
        self.assertTrue((SOURCES/'Assets.xcassets/LaunchMark.imageset/Contents.json').exists())

    def test_nothing_heavy_runs_in_init(self):
        app = (SOURCES/'WordsOfLifeApp.swift').read_text()
        init = app.split('init() {', 1)[1].split('var body: some Scene', 1)[0]
        self.assertNotIn('lifecycleMaintenance', init, 'the prayer lists read every stroke: after the first frame')
        self.assertIn('model.holdLaunch()', init)
        self.assertLess(init.index('model.holdLaunch()'), init.index('model.watchSync()'))
        # The Mac's archive snapshot waits for the hold's end too.
        self.assertIn('await model.afterLaunchHold()', init[init.index('NativeArchive.schedule(container.mainContext)') - 120:])
        # A launch that opens no window still ends the hold, as the leaf wait's does.
        hold = (SOURCES/'Model/LaunchHold.swift').read_text()
        start = hold.split('func holdLaunch(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('Task.sleep', start)
        self.assertIn('endLaunchHold()', start)
        # What the views' first tasks and appearances call waits too.
        lifecycle = (SOURCES/'Model/PrayerLifecycle.swift').read_text()
        self.assertIn('guard !launchHeld else { return }', lifecycle.split('func lifecycleMaintenance(', 1)[1].split('\n    }\n', 1)[0])
        self.assertIn('guard !launchHeld else { return }', lifecycle.split('func loadTodaySummary(', 1)[1].split('\n    }\n', 1)[0])
        routes = (SOURCES/'Model/PrayerSystemRoutes.swift').read_text()
        self.assertIn('guard !launchHeld else { return }', routes.split('func loadPrayerSurfacePresentation(', 1)[1].split('\n    }\n', 1)[0])
        self.assertIn('guard !launchHeld else { return }', routes.split('func refreshSystemSurfaces(', 1)[1].split('\n    }\n', 1)[0])
        gloss = (SOURCES/'Views/MarginGlosses.swift').read_text().split('func load(_ model: AppModel', 1)[1]
        self.assertLess(gloss.index('await model.afterLaunchHold()'), gloss.index('model.lookup()'))

    def test_the_daily_backup_waits_for_a_quiet_moment_and_never_for_long(self):
        lifecycle = (SOURCES/'Model/PrayerLifecycle.swift').read_text()
        maintenance = lifecycle.split('func lifecycleMaintenance(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('takes:', maintenance, 'its snapshot holds the main actor: not while he uses the app')
        app = (SOURCES/'WordsOfLifeApp.swift').read_text()
        background = app.split('if phase == .background {', 1)[1].split('\n                    }\n', 1)[0]
        self.assertIn('model.takeDueBackup()', background)
        hold = (SOURCES/'Model/LaunchHold.swift').read_text()
        self.assertIn('beginBackgroundTask', hold.split('func takeDueBackup()', 1)[1].split('\n    }\n', 1)[0])
        # The Mac's scene doesn't go to the background on quitting (the data-safety review's P1).
        quitting = app.split('NSApplication.willTerminateNotification', 1)[1].split('#endif', 1)[0]
        self.assertIn('model.takeDueBackupOnQuitting()', quitting)
        self.assertIn('isOverdue ||', lifecycle.split('func check(', 1)[1].split('\n    }\n', 1)[0])
        # SwiftData stays on its actor: the launch's warm-up sends only bytes to its worker.
        self.assertNotIn('ModelContext(', hold.split('func warmWriting()', 1)[1].split('\n    }\n', 1)[0])

    def test_the_first_chapter_reads_no_handwriting(self):
        model = (SOURCES/'App/AppModel.swift').read_text()
        mentions = model.split('func noteMentions()', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('mentionWords', mentions, "last launch's words until the handwriting has been read")
        self.assertIn('mentionWordsSettled', model.split('func textInputs(', 1)[1].split('let marks =', 1)[0],
                      'the chapter hears when the words came out different')
        self.assertIn('mentionWordsSettled', model.split('func searchSnapshot()', 1)[1].split('studyScans', 1)[0])
        # Every other caller of drawingWords stays truthful: only noteMentions reads the kept words.
        self.assertNotIn('mentionWords', model.split('func drawingWords(in body', 1)[1].split('drawingWordsCache: [String', 1)[0])

    def test_a_hidden_page_reads_nothing_after_a_save(self):
        # Lane speed-audit-12: a page behind its tile's front keeps what it read, so a save doesn't wait for it.
        reader = (SOURCES/'Views/ReaderView.swift').read_text()
        self.assertIn('hiddenLayout.value(front: tileFront', reader.split('private func chapterText(', 1)[1].split('ChapterTextView(', 1)[0])
        today = (SOURCES/'Views/TodayPage.swift').read_text()
        self.assertIn('hiddenPlaces.value(front: tileFront', today)
        self.assertIn('TodayColumns(columns: Self.columns(inner), front: tileFront)', today)
        self.assertIn('if front { cache = Cache() }', (SOURCES/'Model/TodayColumnBreaks.swift').read_text())
        self.assertIn('if tileFront { removed }', (SOURCES/'Views/LeafViews.swift').read_text())
        # The sidebar's row takes the kept count; the readiness page itself reads now.
        self.assertIn('readinessFacts(keptMissing: true)', (SOURCES/'Views/AcrossDevicesViews.swift').read_text())
        self.assertIn('model.railCount(NoteFilter(), notesOnly: true)', (SOURCES/'Views/RootView.swift').read_text())
        organize = (SOURCES/'Views/OrganizeViews.swift').read_text()
        self.assertEqual(organize.count('model.railCount('), 3)
        self.assertNotIn('model.count(', organize)
        self.assertIn('model.sermonRailCards()', (SOURCES/'Views/SermonPage.swift').read_text())

    def test_todays_lists_wait_while_today_is_hidden(self):
        # Lane speed-audit-13: the preparation doesn't run on behind a page he has left.
        views = (SOURCES/'Views/QuestionViews.swift').read_text()
        self.assertIn('questionsKeptPaced(showing: { showing.now })', views)
        self.assertIn('questionsKeptPaced(purpose: .action, showing: { showing.now })', views)
        self.assertEqual(views.count('.onChange(of: tileFront, initial: true) { _, front in showing.now = front }'), 2)
        # One wait for presses over the whole run, not one per leaf (51 on his study).
        kept = (SOURCES/'App/KeptReads.swift').read_text()
        self.assertEqual(kept.count('roomToPrepare(showing: showing, patience: &patience)'), 2)
        self.assertEqual(kept.count('var patience = 1.0'), 1)
        # A launch's first handwriting reading keeps the short wait.
        self.assertIn('first ? AppModel.warmIdle : AppModel.inventoryIdle', (SOURCES/'Model/HandwritingIndex.swift').read_text())

    def test_the_gate_never_runs_more_than_four_simulators(self):
        # The author, 2026-11-08: eight filled the swap and left the Mac slow for hours. A number set by hand is capped too.
        gate = (SOURCES.parent / 'tools/release-gate.sh').read_text()
        count = gate.split('simulator_count() {', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('[ $n -gt 4 ] && n=4', count)
        self.assertNotIn('echo "$WOL_GATE_SIMULATORS"', count, 'a number set by hand goes through the cap')

    def test_what_the_first_frame_doesnt_need_waits_for_it(self):
        # Lane speed-audit-17: with a Bible to show, the chapter records and the writing's move wait for the first frame.
        app = (SOURCES/'WordsOfLifeApp.swift').read_text()
        self.assertIn('if !hasBible { model.buildLibraryFromSync() }', app)
        self.assertIn('await model.afterLaunchHold()', app)
        # Claude's waiting ops come after the vault's read: anchored first, they'd keep a chapter from its repair.
        mac = app.split('let takeFromClaude = {', 1)[1]
        self.assertLess(mac.index('model.importVault()'), mac.index('takeFromClaude()'))
        self.assertEqual(app.count('model.takeOps()'), 1)
        model = (SOURCES/'App/AppModel.swift').read_text()
        move = model.split('func moveWritingInBackground()', 1)[1].split('movingWriting = false }', 1)[1]
        self.assertTrue(move.lstrip().startswith('// After the first frame'), 'the move waits for the first frame')
        self.assertIn('await self.afterLaunchHold()', move.split('ensureFirstVersions', 1)[0])


class TallPagesSourceTests(unittest.TestCase):
    """Lane tall-pages (2026-11-21): the tallest page is 24,000 units, and the old 6,000 still does three
    jobs that every stored page depends on. Each is held here, so the next constant change can't undo one."""

    def body(self, path, start, end):
        return (SOURCES/path).read_text().split(start, 1)[1].split(end, 1)[0]

    def test_the_join_and_the_bands_stay_on_the_old_limit(self):
        leaves = (SOURCES/'Model/WritingLeaves.swift').read_text()
        self.assertIn('static let limit = Double(DrawingFormat.oldMaxHeight)', leaves)
        self.assertNotIn('static let limit = Double(DrawingFormat.maxHeight)', leaves)
        form = (SOURCES/'Model/DrawingFormat.swift').read_text()
        self.assertIn('static let maxHeight = 24_000', form)
        self.assertIn('static let oldMaxHeight = 6000', form)
        self.assertIn('static let maxWidth = 6000', form, 'the width stays')
        for name in ('maxStrokes = 10_000', 'maxPoints = 400_000', 'maxTexts = 200'):
            self.assertIn('static let ' + name, form, 'no-go: these limits stay')

    def test_a_pages_height_from_its_ink_never_clamps_with_the_tallest_page_alone(self):
        # A page that never grew reads at most 6,000 from its ink's outline: read to 24,000, a full page
        # whose last stroke ends on the join read 6,002, the box opened it that tall and saved it so.
        drawing = self.body('Model/WritingLeaves.swift', 'static func drawing(_ elements: [WritingElement]', 'static func readHeight(')
        self.assertIn('d.height = readHeight(d, outline: box.map { Double($0.maxY) })', drawing)
        self.assertNotIn('maxHeight', drawing)
        read = self.body('Model/WritingLeaves.swift', 'static func readHeight(', 'static func ownLowest(')
        tall = 'guard d.height > old || own > Double(old) else { return max(d.height, old) }'
        self.assertIn('let old = DrawingFormat.oldMaxHeight', read)
        self.assertIn(tall, read)
        self.assertEqual(read.count('DrawingFormat.maxHeight'), 1)
        self.assertLess(read.index(tall), read.index('DrawingFormat.maxHeight'), 'the tallest page only for a tall page')
        self.assertIn('ceil(own)', read.split(tall, 1)[1], "a tall page's height is its elements' own coordinates, never the outline")
        own = self.body('Model/WritingLeaves.swift', 'static func ownLowest(', 'static func isTall(')
        self.assertNotIn('bounds', own, 'never an outline')
        # The Python reader's mirror.
        python = (SOURCES.parent.parent / 'server/leaves.py').read_text()
        self.assertNotIn('min(6000', python)
        self.assertIn('height=_read_height(', python)
        height = python.split('def _read_height(', 1)[1].split('\ndef ', 1)[0]
        self.assertIn('OLD_MAX_HEIGHT', height)
        self.assertLess(height.index('OLD_MAX_HEIGHT'), height.index('min(MAX_HEIGHT'))
        drawings = (SOURCES.parent.parent / 'server/drawings.py').read_text()
        self.assertIn('MAX_HEIGHT = 24000', drawings)
        self.assertIn('OLD_MAX_HEIGHT = 6000', drawings)
        self.assertIn('MAX_WIDTH = 6000', drawings)
        self.assertNotIn('<= 6000', drawings.split('def check_drawing(', 1)[1].split('\ndef ', 1)[0])

    def test_all_three_readers_lay_a_continuation_out_at_its_parents_join(self):
        writing = (SOURCES/'Model/PageWriting.swift').read_text()
        shown = writing.split('static func shownHeight(', 1)[1].split('static func inkEms(', 1)[0]
        offsets = writing.split('static func roomOffsets(', 1)[1].split('static func roomShownHeight(', 1)[0]
        for reader in (shown, offsets):
            self.assertNotIn('LeafContinuation.limit', reader)
            self.assertIn('leafJoin', reader)
        scroll = (SOURCES/'Views/SermonScrollLayout.swift').read_text()
        self.assertNotIn('LeafContinuation.limit', scroll)
        self.assertIn('LeafContinuation.join(height: p.drawing.height)', scroll)
        self.assertIn('var leafJoin: Double = LeafContinuation.limit', writing, 'its own field, not Block.height')
        for path, start in (('Model/LeafSession.swift', 'func leafBlocks('), ('Model/HistorySession.swift', 'func historyBlocks(')):
            blocks = (SOURCES/path).read_text().split(start, 1)[1].split('\n    }\n', 1)[0]
            self.assertIn('leafJoin: LeafContinuation.join(height: drawing.height)', blocks, path)

    def test_overflow_is_split_by_the_pages_reach_and_the_parents_height_is_carried(self):
        ops = (SOURCES/'Model/StrokeOps.swift').read_text()
        paginate = ops.split('static func paginateLeaf(', 1)[1].split('static func prepare(', 1)[0]
        self.assertIn('reach = space.reach', paginate)
        self.assertIn('LeafContinuation.grown(geometry, reach: reach)', paginate)
        space = ops.split('private func leafStrokeSpace(', 1)[1].split('private func currentBytes(', 1)[0]
        self.assertIn('reach: LeafContinuation.reach(height: source.height', space)
        commit = ops.split('if let parts = prepared.leafParts {', 1)[1].split('prepared.leafUndo', 1)[0]
        self.assertIn('drawing.height = max(drawing.height, part.geometry.height)', commit)
        sermon = (SOURCES/'Model/SermonScrollPieces.swift').read_text()
        lift = sermon.split('func writeSermonLeaf(', 1)[1].split('func writeSermonText(', 1)[0]
        self.assertIn('reach: sermonWritingReach(', lift)
        self.assertIn('part.geometry.height != geometry.height', lift, 'an empty parent part still keeps its new height')
        typed = sermon.split('func writeSermonText(', 1)[1].split('private func sermonWritingLeaf(', 1)[0]
        self.assertIn('LeafContinuation.textParts(box, reach: reach)', typed)
        self.assertIn('piece.pageGeometryJSON = sourceGeometry.json', typed)
        leaf = (SOURCES/'Model/LeafSession.swift').read_text().split('func typeOnLeaf(', 1)[1].split('extension LeafContinuation', 1)[0]
        self.assertIn('LeafContinuation.textParts(typed, reach: reach)', leaf)
        self.assertIn('LeafContinuation.grown(geometry, reach: reach).height', leaf)
        self.assertNotIn('/ LeafContinuation.limit', leaf, 'the page index comes from the reach, not from 6,000 alone')

    def test_rooms_and_margin_ink_stay_within_the_old_limit(self):
        # An older build re-encodes a whole room clamped to 6,000 at any stroke: a room past it would be flattened.
        writing = (SOURCES/'Model/PageWriting.swift').read_text()
        clamped = writing.split('static func clamped(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('Double(DrawingFormat.oldMaxHeight)', clamped)
        self.assertNotIn('DrawingFormat.maxHeight', clamped)
        self.assertIn('static func encoded(_ strokes: [DrawingData.Stroke], cap: Int = DrawingFormat.oldMaxHeight)', writing)
        self.assertIn('static func asKept(_ strokes: [DrawingData.Stroke], cap: Int = DrawingFormat.oldMaxHeight)', writing)
        ops = (SOURCES/'Model/StrokeOps.swift').read_text()
        kept = ops.split('static func kept(', 1)[1].split('static func paginateLeaf(', 1)[0]
        self.assertIn('height: DrawingFormat.oldMaxHeight', kept)
        self.assertNotIn('DrawingFormat.maxHeight', kept)
        # The two leaf callers pass the tallest page, so the reader's eraser matches a stroke below 6,000.
        self.assertIn('PageWritings.asKept([s], cap: DrawingFormat.maxHeight)', ops)
        current = ops.split('private func currentBytes(', 1)[1].split('private func commit(', 1)[0]
        self.assertIn('cap: DrawingFormat.maxHeight', current)
        migration = (SOURCES/'Model/WritingMigration.swift').read_text().split('private func drawnDrawingUncached(', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('DrawingFormat.maxHeight', migration)
        layer = (SOURCES/'Views/PageWritingLayer.swift').read_text()
        self.assertNotIn('DrawingFormat.maxHeight', layer.split('static func laneStrokes(', 1)[1].split('\n    }\n', 1)[0])
        self.assertNotIn('DrawingFormat.maxHeight', layer.split('func strokes(_ drawing: PKDrawing, em: CGFloat)', 1)[1].split('\n    }\n', 1)[0])

    def test_a_page_starts_within_the_old_limit(self):
        self.assertNotIn('DrawingFormat.maxHeight', (SOURCES/'Model/SermonTemplates.swift').read_text())
        passage = (SOURCES/'Model/PagePassage.swift').read_text()
        page = passage.split('static func versePage(', 1)[1].split('static func addedVerses(', 1)[0]
        self.assertIn('bottom: Double(DrawingFormat.oldMaxHeight)', page)
        self.assertNotIn('DrawingFormat.maxHeight', page)
        crop = (SOURCES/'Model/PhotoCrop.swift').read_text().split('static func cropped(', 1)[1].split('// MARK: Drawing', 1)[0]
        self.assertIn('roomY = Double(DrawingFormat.oldMaxHeight)', crop, "a photo's size fits a page as it starts")
        self.assertIn('Double(DrawingFormat.maxHeight) - 1 - pad - kept.height', crop, 'where it stands follows the page')

    def test_the_box_grows_a_page_only_when_its_lowest_ink_moves_down(self):
        pad = (SOURCES/'iOS/PencilCanvas.swift').read_text()
        changed = pad.split('func canvasViewDrawingDidChange(', 1)[1].split('\n        }\n', 1)[0]
        self.assertIn('DrawingFormat.room(below: lowest, was: before, own: ownLowestPastFoot(strokes), height: tools.height)', changed)
        # Lane w1-ink: one stroke written reads that stroke alone, by the same rule (DrawingFormat.roomAfterAppend).
        self.assertIn('DrawingFormat.roomAfterAppend(strokeLowest: lowest, strokeOwn: own, was: before, height: tools.height)', changed)
        own = pad.split('private func ownLowestPastFoot(', 1)[1].split('\n        }\n', 1)[0]
        self.assertIn('$0.renderBounds.maxY > foot', own, 'only the strokes whose outline is past the foot are read')
        read = pad.split('private func ownLowest(', 1)[1].split('\n        }\n', 1)[0]
        self.assertIn('loadedStrokes.strokes(', read, 'as the saves read them: a loaded stroke exactly as kept')
        self.assertIn('clampingToPage: false', read)
        self.assertIn('lowestInk = max(before ?? lowest, lowest)', changed, 'the lowest it has been: a lasso lift put back is not ink moved down')
        self.assertNotIn('lowestInk = nil', changed)
        self.assertNotIn('DrawingFormat.room(below: Double(bounds.maxY), height:', changed)
        self.assertLess(pad.index('lowestInk = shown.strokes.isEmpty'), pad.index('canvas.drawing = shown'),
                        "set from the loaded page before the canvas takes it: the load's own change must not grow it")
        self.assertIn('lowestInk = lowestInk.map { $0 + dy }', pad, 'room above moves the ink with the page')
        mac = (SOURCES/'Mac/MouseCanvas.swift').read_text().split('private func growToFit(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('was: past.last.flatMap(Self.lowest)', mac)
        self.assertIn('own: WritingLeaves.ownLowest(next.drawing)', mac, 'an own coordinate below the foot always gets room')
        sheet = (SOURCES/'Views/DrawingSheet.swift').read_text()
        self.assertIn('DrawingFormat.canAddRoom(side, width: tools.width, height: tools.height, continues: pageContinues)', sheet)
        # Room at open, where it is safe: never for a page with a continuation, never past the old limit for a page that never grew.
        self.assertIn('DrawingFormat.roomAtOpen(inkFoot: DrawingFormat.inkFoot(initial.strokes), height: initial.height, continues: continues)', sheet)
        form = (SOURCES/'Model/DrawingFormat.swift').read_text().split('static func roomAtOpen(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('guard let inkFoot, !continues else { return height }', form)
        self.assertIn('height > oldMaxHeight ? maxHeight : oldMaxHeight', form)

    def test_the_lifted_picture_keeps_inside_its_budget(self):
        lift = (SOURCES/'iOS/CanvasTools.swift').read_text().split('private func lift(', 1)[1].split('setLiftedPicture(image.cgImage)', 1)[0]
        self.assertIn('DrawingFormat.pictureScale(', lift)
        # No side past Metal's largest texture: PencilKit aborts the app there (2026-11-22).
        fmt = (SOURCES/'Model/DrawingFormat.swift').read_text()
        self.assertIn('maxSide / max(w, h)', fmt)
        self.assertIn('static let pictureMaxSide = 8_000.0', fmt)
        self.assertIn('picture.image(from: box, scale: scale)', lift)

    def test_the_words_for_a_long_page_and_no_new_term(self):
        passage = (SOURCES/'Model/PagePassage.swift').read_text()
        for words in ('This page is as long as a page gets. Pages › New Page carries on.',
                      'This page is as long as a page gets. Leaf pages › New Page carries on.',
                      'This page is as long as it gets. Done, then start another page for the rest.'):
            self.assertIn(words, passage)
        every = {p: p.read_text() for p in SOURCES.rglob('*.swift')}
        self.assertEqual([str(p) for p, text in every.items() if 'space this build cannot draw' in text], [])
        self.assertEqual(sum(text.count('This page was made on a newer version of Words of Life. Update this device to open it.') for text in every.values()), 1)
        boxes = [str(p) for p, text in every.items() if 'holds as many text boxes' in text]
        self.assertEqual([Path(p).name for p in boxes], ['PagePassage.swift'], 'one place says it: PagePassage.fullOfBoxes')
        # "Tall page" is the code's word, never one he reads: no string says it, nor the glossary.
        said = re.compile(r'"[^"\n]*\btall pages?\b[^"\n]*"', re.IGNORECASE)
        for path, text in every.items():
            for line in text.splitlines():
                if not line.lstrip().startswith('//'):
                    self.assertIsNone(said.search(line), f'{path.name}: {line.strip()}')
        self.assertNotIn('tall page', (SOURCES.parent.parent / 'docs/glossary.md').read_text().lower())



class XrefPopupSourceTests(unittest.TestCase):
    """Lane xref-popup (the author, 2026-11-27): a cross reference previews first, never a tab at once,
    and Show in a Tab in the preview opens it by the one rule; the selection bar names the book."""

    def test_cross_references_preview_before_any_tab(self):
        every = {p.name: p.read_text() for p in SOURCES.rglob('*.swift')}
        for name in ('ColumnCrossRefs.swift', 'StudyPanels.swift', 'TSKViews.swift', 'PassageLinks.swift', 'PassagePreview.swift'):
            self.assertNotIn('openPassageBeside(', every[name], f'{name} opens a cross reference as a tab on the first tap')
        self.assertNotIn('var beside:', every['PassageLinks.swift'], 'PassageLinkActions.beside is retired: tab, through the preview')
        self.assertIn('Label("Show in a Tab", systemImage: "sidebar.right")', every['PassagePreview.swift'])
        self.assertNotIn('"Show in Tab"', ''.join(every.values()), 'one name: Show in a Tab')
        # Show in a Tab takes the word tab's rule (never over a sermon's writing), not a rule of its own.
        tabs = every['PassageTabs.swift'].split('func showPassageInTab(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('tilesShowing(TabPage.passage(target.id).id, inColumn: true)', tabs)

    def test_the_selection_bar_names_the_book(self):
        bar = (SOURCES/'Views/ReaderView.swift').read_text().split('struct SelectionBar', 1)[1].split('private func oneRow(', 1)[0]
        info = bar.split('private func info(', 1)[1]
        self.assertIn('Text(Self.label(anchor, abbreviated: abbreviated))', info)
        self.assertNotIn('Text(Self.short(anchor))', info)



def swift_member(source, opening):
    """The text of a Swift member from `opening` (its declaration up to its `{`) to its matching closing brace."""
    start = source.index(opening)
    i = source.index('{', start)
    depth = 0
    for j in range(i, len(source)):
        if source[j] == '{':
            depth += 1
        elif source[j] == '}':
            depth -= 1
            if depth == 0:
                return source[start:j + 1]
    raise AssertionError('unbalanced ' + opening)


class InkSpeedSourceTests(unittest.TestCase):
    """Lane w1-ink (audit S14): a stroke in the drawing box reads nothing of the page on the main thread."""

    def test_nothing_the_box_body_shows_reads_or_compares_the_page(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        shown = ['private var doneTitle: String {', 'private var closesOnly: Bool {', 'private var saveSummary: DrawingSaveState.Summary? {',
                 'private var shownInkToKeep: Bool {', 'private var shownEmptyLeafEdit: Bool {', '@ViewBuilder private var saveStatusNow: some View {',
                 'private var doneButtonNow: some View {']
        for opening in shown:
            member = swift_member(sheet, opening)
            for hole in ('hasInkToKeep', 'current', '.modified(', 'emptyLeafEdit', 'pageDiffers', 'drawing(width'):
                found = re.search(r'(?<![A-Za-z])' + re.escape(hole), member.replace('shownEmptyLeafEdit', '').replace('shownInkToKeep', ''))
                self.assertIsNone(found, f'{opening} reaches {hole}: what is shown takes the last comparison')
        # Done and the status are scopes of their own, so a stroke works them out without the box.
        self.assertIn('BoxStrokeScope { doneButtonNow }', swift_member(sheet, 'private var doneButton: some View {'))
        self.assertIn('BoxStrokeScope { saveStatusNow }', swift_member(sheet, 'private var saveStatus: some View {'))

    def test_only_the_stroke_watcher_hears_each_stroke(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        watcher = swift_member(sheet, 'private var strokeWatcher: some View {')
        self.assertIn('BoxStrokeScope {', watcher)
        for heard in re.finditer(r'\.(onChange\(of:|task\(id:)[^\n]*controller\.changes', sheet):
            self.assertIn(heard.group(0), watcher, 'a stroke is heard by the stroke watcher alone, not the box: ' + heard.group(0))
        self.assertEqual(len(re.findall(r'\.task\(id:[^\n]*controller\.changes', watcher)), 2, 'the copy and the autosave clocks keep their ids')
        self.assertIn('.id(controller.changes)', swift_member(sheet, 'private var doneButtonNow: some View {'))

    def test_a_save_waits_for_the_stroke_under_way_and_the_room_reads_one_stroke(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('DrawingSaving.leafSaveWaits(', swift_member(sheet, 'private func autosaveLoop() async {'))
        canvas = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        change = swift_member(canvas, 'func canvasViewDrawingDidChange(_ canvas: PKCanvasView) {')
        self.assertLess(change.index('DrawingFormat.roomAfterAppend('), change.index('drawing.bounds'), 'one stroke first, the whole page only otherwise')
        mac = (SOURCES / 'Mac/MouseCanvas.swift').read_text()
        self.assertIn('var strokeUnderWay: Bool', mac)

    def test_timing_spans_are_names_written_in_the_source(self):
        work = (SOURCES / 'Model/TimingWork.swift').read_text()
        names = swift_member(work, 'var name: String {')
        cases = re.findall(r'case \.(\w+): "([a-z -]+)"', names)
        self.assertGreater(len(cases), 20)
        self.assertNotIn('\\(', names)
        self.assertNotIn('String(', work)
        self.assertNotIn('default:', names)
        # One list of names: every launch span is mapped onto a TimingWork case, with no default.
        mapping = swift_member(work, 'init(_ span: LaunchPhases.Span) {')
        self.assertNotIn('default:', mapping)
        launch = (SOURCES / 'Model/LaunchPhases.swift').read_text()
        spans = swift_member(launch, 'enum Span: Int, CaseIterable, Sendable {')
        for span in re.findall(r'case \.(\w+): "', spans):
            self.assertIn(f'case .{span}: self = .{span}', mapping, span)
        self.assertIn('TimingWork.span(TimingWork(span), work)', swift_member(launch, 'static func span<T>(_ span: Span, _ work: () throws -> T) rethrows -> T {'))

    def test_a_save_matches_the_page_without_hashing_whole_bodies(self):
        # Lane w1-ink: hashing every body whole, three matches a save, was most of a full page's save.
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        match = swift_member(leaves, 'static func matchingCanvas(_ wanted: [WritingElement], among available: [WritingElement]) -> [WritingElement] {')
        self.assertIn('BodyKey(', match)
        self.assertNotIn('+ "|" +', match)
        key = swift_member(leaves, 'func hash(into hasher: inout Hasher) {')
        self.assertNotIn('body', key, 'the hash takes the fingerprint, never the whole body')
        pieces = (SOURCES / 'Model/WritingPieces.swift').read_text()
        self.assertIn('KeptBodies<BodyKey>', pieces)

    def test_the_zoom_window_is_given_the_whole_page(self):
        # Review of lane w1-ink: the strip writes its whole drawing back onto the page, so it is always handed the
        # whole page; a one-stroke hand-over needs a driven test (erase, Undo, Redo, lasso, a strip stroke) first.
        tools = (SOURCES / 'iOS/CanvasTools.swift').read_text()
        handover = swift_member(tools, 'func mainDrawingChanged() {')
        self.assertIn('panel.canvas.drawing = canvas.drawing', handover)
        self.assertNotIn('.append(', handover)
        self.assertNotIn('mainDrawingChanged(appended', (SOURCES / 'iOS/PencilCanvas.swift').read_text())

    def test_the_ink_benchs_limits_mean_what_they_say(self):
        # Review of lane w1-ink: the gate's SpeedMeter writes no stall under TimingLog.felt (0.05 s), so a limit under
        # it failed on any stall; and a 95th of one run's 15 strokes was its slowest. Pooled strokes, honest names.
        speed = (SOURCES.parent / 'UITests/SpeedUITests.swift').read_text()
        felt = float(re.search(r'static let felt: TimeInterval = ([0-9.]+)', (SOURCES / 'Model/TimingLog.swift').read_text()).group(1))
        for name in ('fullPageStroke95Limit', 'fullPageSlowestPauseLimit', 'fullPageSlowestToolLimit'):
            limit = float(re.search(r'static let ' + name + r' = ([0-9.]+)', speed).group(1))
            self.assertGreaterEqual(limit, felt, name + ' is under the stall the gate can see')
        ink = swift_member(speed, 'func testInkOnAFullPage() throws {')
        self.assertIn('Self.percentile(allStrokes, 0.95)', ink)
        self.assertNotIn('percentile(perStroke', speed)
        self.assertNotIn('percentile(perPause', speed)

    def test_every_guard_runs_when_the_file_is_run_alone(self):
        # Review of lane w1-ink: guards after `unittest.main()` ran under discover but not `python3 tests/test_native_source.py`.
        text = Path(__file__).read_text()
        tail = text.split("\nif __name__ == '__main__':", 1)[1]
        self.assertIsNone(re.search(r'^(class|def) ', tail, re.M), 'a class or helper after the main block is skipped when the file is run alone')


class LaunchBoxAndNamedWorkTests(unittest.TestCase):
    """Lane w1-launch-sermon (S15–S17): no drawing box before the first frame, a new build's words kept warm, the
    iPhone's stalls named."""

    # The code that reads the words in handwriting, as hashed when `MentionWords.readingVersion` was last set. When
    # this fails, the words may now read differently: bump `readingVersion` in Model/LaunchHold.swift (last launch's
    # kept words are then read again once) and put the new hash and version here.
    # 2026-12-05, lane ipad-freezes: the hash moved and the version didn't. `AppModel.drawingWords(in:note:)` gained
    # a span, a counter and the dropped words kept for the mentions' stand-in; what it reads and returns is the same,
    # so last launch's kept words still hold (a bump would make the next launch read every note's handwriting cold).
    # Lane journal, the same day, changed one more line of it: the leaves it looks through for a note's own are read
    # without a journal day's (`studyLeafRows`), which have no note and were always dropped by the next line. The
    # words read are the same, so the version stays and no device reads everything again.
    # 2026-12-10, lane app-2x-speed: `AppModel.drawingWords(in:note:)` now calls `actions.leafTypedWords(leaf)`
    # instead of `actions.leafPages(leaf)`, skipping PencilKit stroke decoding on stroke-only leaves while returning
    # the exact same typed words. What it reads and returns is identical, so the version stays 1.
    READING = {'version': 1, 'hash': '373dce68db797acf'}

    @staticmethod
    def unit(text, signature):
        body = text.split(signature, 1)[1].split('\n    }\n', 1)[0]
        lines = []
        for line in body.split('\n'):
            code = re.sub(r'\s+//.*$', '', line).strip()
            if code and not code.startswith('//'):
                lines.append(' '.join(code.split()))
        return '\n'.join(lines)

    def reading_units(self):
        import hashlib
        texts = (SOURCES / 'Model/DrawingTexts.swift').read_text()
        actions = (SOURCES / 'Model/StudyActions.swift').read_text()
        model = (SOURCES / 'App/AppModel.swift').read_text()
        units = [self.unit(texts, '    static func words(_ d: DrawingData) -> String {'),
                 self.unit(actions, '    func drawingWords(_ uid: String) -> String? {'),
                 self.unit(model, '    func drawingWords(in body: String, note: Note? = nil) -> String {')]
        return hashlib.sha256('\n--\n'.join(units).encode()).hexdigest()[:16]

    def test_a_change_to_how_words_are_read_bumps_the_reading_version(self):
        hold = (SOURCES / 'Model/LaunchHold.swift').read_text()
        version = int(re.search(r'static let readingVersion = (\d+)', hold).group(1))
        self.assertEqual(version, self.READING['version'],
                         'readingVersion changed: put the new version and the hash this test prints here')
        self.assertEqual(self.reading_units(), self.READING['hash'],
                         'the code that reads words in handwriting changed: bump MentionWords.readingVersion in '
                         f'Model/LaunchHold.swift and set READING here to its version and {self.reading_units()!r}')
        # Kept by the reading, never by build again.
        self.assertNotIn('currentBuild', hold)
        model = (SOURCES / 'App/AppModel.swift').read_text()
        self.assertIn('MentionWords(reading: MentionWords.readingVersion', model)
        self.assertIn('if kept.readsAsNow { drawingWordsCache = kept.drawings }', model)

    def test_no_drawing_box_in_the_launchs_first_build(self):
        tab = (SOURCES / 'Views/SermonBoxTab.swift').read_text().split('struct SermonPagesMenu', 1)[0]
        self.assertNotIn('openSermonBox(', tab, "a sermon's tab opens its box only through openSermonTabWhenFree")
        self.assertIn('model.openSermonTabWhenFree(sermonUID)', tab)
        # The whole waiting page is the control (a stroke anywhere on it opens the page, as the decision says).
        waiting = tab.split('@ViewBuilder private var waiting: some View {', 1)[1].split('\n    }\n', 1)[0]
        button = waiting.split('Button { model.openSermonTabWhenFree(sermonUID, now: true) } label: {', 1)[1].split('} else {', 1)[0]
        self.assertIn('Text("Opening the page…")', button)
        self.assertIn('.contentShape(Rectangle())', button)
        self.assertIn('.accessibilityIdentifier("sermon.openingPage")', button)
        self.assertIn('.frame(maxWidth: .infinity, maxHeight: .infinity)', tab.split('private func waitingFace', 1)[1].split('\n    }\n', 1)[0])
        recovery = (SOURCES / 'Model/DrawingRecovery.swift').read_text()
        recover = recovery.split('    func recoverDrawing(folder: URL = Store.folder) {', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(recover.find('if launchHeld {'), recover.find('drawing = request'), 'held: the request waits')
        self.assertIn('keepRecoveredForLaunch(request, folder: folder)', recover)
        for word in ('drawing you', 'inserted'):
            self.assertNotIn(word, recovery.split('extension AppModel {', 1)[1], 'glossary: handwritten page, finished')
        hold = (SOURCES / 'Model/LaunchHold.swift').read_text()
        end = hold.split('    func endLaunchHold() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(end.find('openWaitingBox()'), end.find('for go in waiting { go.resume() }'), 'the recovered page first')
        self.assertLess(end.find('await readWritingInSteps()'), end.find('launchStepsDone()'), 'the sermon box after the reading')
        self.assertIn('launchBox.waits = true', hold.split('    func holdLaunch(', 1)[1].split('\n    }\n', 1)[0])
        model = (SOURCES / 'App/AppModel.swift').read_text()
        # Every way the open request is set goes through `drawingIs` (lane ipad-2x: the box's own saves tell only the box).
        self.assertIn('set { withMutation(keyPath: \\.drawing) { drawingIs(newValue) } }', model)
        self.assertEqual(model.count('drawingHeld = '), 1, 'set in drawingIs alone')
        did = model.split('    private func drawingIs(_ request: DrawingRequest?) {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('drawingHeld = request', did)
        self.assertIn('setWaitingRecoveryAsideIfAnotherBoxOpens(drawing)', did, 'set aside before another box writes')

    def test_the_apps_own_work_is_named_without_ending_the_launch(self):
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        own = log.split('    static func ownWork(_ work: TimingWork) {', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('acted', own, "the app's own work isn't his")
        self.assertNotIn('endLaunch', own, "and doesn't end a launch's measure")
        # w1-wave merge: one list of names. The app's own work is named by lane ink's TimingWork cases (`app.<name>`),
        # never by a second scheme of strings.
        self.assertIn('case .own(let work): "app." + work.name', log)
        work = swift_member((SOURCES / 'Model/TimingWork.swift').read_text(), 'var name: String {')
        cases = set(re.findall(r'case \.(\w+): "', work))
        names = set()
        for path in SOURCES.rglob('*.swift'):
            text = path.read_text()
            self.assertNotIn('TimingLog.appWork(', text, path.name)
            names.update(re.findall(r'TimingLog\.ownWork\(\.(\w+)\)', text))
        self.assertTrue(names)
        self.assertLessEqual(names, cases)

    def test_the_readers_own_actions_are_named(self):
        text = (SOURCES / 'Views/ChapterText.swift').read_text()
        ios = text.split('final class Coordinator: NSObject, UITextViewDelegate', 1)[1]
        self.assertIn('func scrollViewWillBeginDragging(_ scrollView: UIScrollView) { TimingLog.action("reader.scroll") }', ios)
        self.assertIn('TimingLog.action("reader.page turn")', ios.split('@objc func swiped(', 1)[1].split('\n        }\n', 1)[0])
        self.assertIn('TimingLog.action("text.select")', ios.split('func textViewDidChangeSelection(', 1)[1].split('\n        }\n', 1)[0])
        tiles = (SOURCES / 'App/TilesModel.swift').read_text()
        self.assertIn('TimingLog.action("phone tab.switch")', tiles.split('    var phoneTab: PhoneTab {', 1)[1].split('\n    }\n', 1)[0])



class SermonNotesSourceTests(unittest.TestCase):
    """Lane w1-launch-sermon (S10–S13): the start line, the passage beside, one Done, the end card, the drawer."""

    def test_the_passage_beside_holds_nothing_that_made_lane_s1s_cycle(self):
        beside = (SOURCES / 'Views/SermonCaptureBeside.swift').read_text()
        code = '\n'.join(line for line in beside.split('\n') if not line.strip().startswith('//'))
        for hole in ('ChapterTextView', 'TextField', '.focused', 'selection =', 'TextEditor', 'UIViewRepresentable'):
            self.assertNotIn(hole, code, hole)
        notes = (SOURCES / 'Views/NotesPane.swift').read_text()
        self.assertIn('if !boxWrites { chapterColumn }', notes)
        self.assertIn('SermonCaptureBeside(sermonUID: sermon)', notes)
        # Set from a tap or a Return, never in a view's body.
        capture = (SOURCES / 'App/SermonCaptureModel.swift').read_text()
        self.assertIn('sermonBesideGoes(sermon.uid, to: ref)', capture.split('func goWhileWriting(', 1)[1].split('\n    }\n', 1)[0])

    def test_the_start_lines_skip_is_never_squeezed_away(self):
        # Seen on the iPad simulator (2026-11-28): Skip 0 points wide beside the chips' scroll, so it couldn't be tapped.
        capture = (SOURCES / 'Views/SermonCapture.swift').read_text()
        line = capture.split('struct SermonStartLine: View {', 1)[1].split('\n    private var speakerField', 1)[0]
        skip = line.split('Button("Skip")', 1)[1].split('.accessibilityIdentifier("sermonStart.skip")', 1)[0]
        self.assertIn('.fixedSize()', skip)
        self.assertIn('line.fixedSize(horizontal: true, vertical: false)', line)
        # The whole line only where the width offered holds it (a 600-point tile spilled it past both edges).
        fits = line.split('ViewThatFits(in: .horizontal) {', 1)[1].split('\n                }', 1)[0]
        self.assertIn('line.fixedSize(horizontal: true, vertical: false)', fits)
        self.assertIn('ScrollView(.horizontal, showsIndicators: false) { line }', fits)
        self.assertIn('SermonStartLine(sermonUID: sermon.uid, narrow: narrow, said: { words in withAnimation { note = words } })\n                    .layoutPriority(1)', capture)

    def test_one_done_on_a_sermon_page_with_end_sermon_in_its_menu(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertNotIn('EndSermonButton', sheet, "the head's End sermon pill moved into Done's menu")
        self.assertIn('SermonDoneMenu { endSermon() }', sheet)
        self.assertIn('if closesOnly, live.sermonUID == nil { return "Close" }', sheet)
        notebook = (SOURCES / 'Views/SermonNotebook.swift').read_text()
        menu = notebook.split('struct SermonDoneMenu: View {', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('.accessibilityIdentifier("endSermon")', menu)
        self.assertIn('.accessibilityIdentifier("doneMenu")', menu)
        self.assertIn('struct EndSermonButton: View', notebook, "the sermon page's header keeps its own")

    def test_the_sermons_tabs_are_a_drawer_over_the_page(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertNotIn('sermonPanelCard', sheet, 'no panel pushing the page down')
        self.assertIn('.overlay(alignment: .topTrailing) { sermonDrawer }', sheet)
        # AnyView: it hangs off the box's main body, whose deep generic type overflowed the main stack in Release (0.71.1).
        self.assertNotIn('@ViewBuilder private var sermonDrawer', sheet)
        drawer = sheet.split('private var sermonDrawer: AnyView {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('private func drawerContent(_ tab: SermonTab, sermonUID: String) -> AnyView {', sheet)
        # Its width after the card, which fills what it's offered: otherwise the drawer covers the whole page.
        self.assertLess(drawer.index('.studyCard(.sermon'), drawer.index('.frame(width: Device.isPhone ? nil : min(340'))
        for gesture in ('Gesture', '.onTapGesture', 'simultaneousGesture'):
            self.assertNotIn(gesture, drawer)
        tabs = (SOURCES / 'Model/SermonTabs.swift').read_text()
        # A sermon's five and a journal day's (lane journal: the same drawer on a day's page, without "the sermon's").
        self.assertIn('var drawerHint: String { drawerHint(journal: false) }', tabs)
        body = tabs.split('func drawerHint(journal: Bool) -> String {', 1)[1].split('\n    }\n', 1)[0]
        hints = re.findall(r'case \(\.(\w+), (\w+)\): "([^"]*)"', body)
        for tab in ('text', 'points', 'questions', 'prayer', 'actions'):
            for journal in ('false', 'true'):
                self.assertTrue(any(t == tab and j in (journal, '_') for t, j, _ in hints), (tab, journal))
        for _, journal, hint in hints:
            self.assertLessEqual(len(hint), 80, hint)
            if journal == 'true':
                self.assertNotIn('sermon', hint.lower(), 'a journal day is no sermon')

    def test_the_end_card_takes_no_return_from_other_fields_and_says_kept_under(self):
        # Not modal: a window's default button on the Mac takes Return pressed in Search or Go to too.
        card = (SOURCES / 'Views/SermonEndCard.swift').read_text()
        self.assertNotIn('.keyboardShortcut(.defaultAction)', card)
        self.assertIn('Kept under Sermons I heard', card)
        self.assertNotIn('Kept in Sermons I heard', card, "one wording, as Done's menu says")
        self.assertIn('model.keepSermonMainPoint(card.sermonUID, words, loaded: loaded)', card, 'kept on the revision it loaded')
        # Only a keep that worked moves the base on; a refusal waits for Keep mine after it (Codex's review, 2026-11-28).
        keep = card.split('    private func keep() {', 1)[1].split('\n    }\n', 1)[0]
        refused = keep.split('} else {', 1)[1]
        self.assertNotIn('loaded =', refused)
        self.assertIn('Button("Use mine as the main point") { keepMine() }', card)
        self.assertIn('model.keepMainPointBeside(card.sermonUID, words)', refused, 'refused words go in the study at once')
        # Its words not yet kept are kept on the device as typed, and come back at the next launch.
        self.assertIn('.onChange(of: mainPoint) { _, words in noteUnkept(words) }', card)
        # The start line: Skip keeps first and stays while a field is refused; going away says a refused field's words.
        capture = (SOURCES / 'Views/SermonCapture.swift').read_text()
        skip = capture.split('    private func skip() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(skip.index('keepTitle()'), skip.index('model.skipStartLine(sermonUID)'))
        self.assertIn('guard !titleChangedElsewhere, !speakerChangedElsewhere else { return }', skip)
        gone = capture.split('.onDisappear {', 1)[1].split('}', 1)[0]
        self.assertIn('sayRefused()', gone)
        app = (SOURCES / 'WordsOfLifeApp.swift').read_text()
        self.assertLess(app.index('model.recoverUnsavedNote()'), app.index('model.recoverEndCard()'))
        self.assertIn('other.recoverEndCard()', (SOURCES / 'App/AppModel.swift').read_text())
        notebook = (SOURCES / 'Views/SermonNotebook.swift').read_text()
        self.assertNotIn('"More for Done"', notebook, "no second 'More' (the selection bar's menu)")

    def test_the_end_card_reads_and_keeps_in_one_study_and_the_reading_card_asks_todays_top_as_drawn(self):
        # w1-wave review, finding 1: the card read from any After the sermon study but wrote only to one under way.
        notes = (SOURCES / 'Model/SermonNotes.swift').read_text()
        keep = notes.split('    func keepSermonMainPoint(', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('afterSermonRun(uid) ?? actions.startWorkflow', keep)
        self.assertIn('guard let run = mainPointRun(uid) else {', keep)
        self.assertIn('if hasAfterSermonRun(uid) {', keep, 'a new study only when the sermon has none at all')
        self.assertIn('guard let run = mainPointRun(uid),', notes.split('func loadedSermonMainPoint(', 1)[1].split('\n    }\n', 1)[0])
        # Findings 4 and 5: the reading card's "plan offer above" is the slot's answer, read at its turn, never in a body.
        today = (SOURCES / 'Views/TodayView.swift').read_text()
        card = today.split('struct ReadingCard: View {', 1)[1].split('\n    private var startMenu', 1)[0]
        self.assertIn('let offering = model.todayTopOffer() == .planOffer', card)
        self.assertIn('model.noteTodaySermonReview()', card.split('.frontTask(id: "sermon-review-slot', 1)[1])
        body = card.split('var body: some View {', 1)[1].split('.frontTask(', 1)[0]
        self.assertNotIn('sermonReviewOffer()', body)

    def test_the_lanes_shared_lines_carry_its_marker(self):
        for name, word in (('Views/ChapterText.swift', '"reader.scroll"'), ('Views/ChapterText.swift', '"reader.page turn"'),
                           ('App/TilesModel.swift', '"phone tab.switch"')):
            text = (SOURCES / name).read_text()
            self.assertNotIn('(w1-launch)', text)
            at = text.index(word)
            near = text[max(0, text.rfind('\n', 0, at - 200)):text.find('\n', at)]
            self.assertIn('// w1-launch-sermon', near, name + ' ' + word)

    def test_the_start_line_replaces_the_invitation_and_is_the_rows_one_passage_field(self):
        capture = (SOURCES / 'Views/SermonCapture.swift').read_text()
        self.assertNotIn('Add title, speaker, passage', capture)
        line = capture.split('struct SermonStartLine: View {', 1)[1].split('\n}\n', 1)[0]
        self.assertEqual(line.count('.accessibilityIdentifier("sermonGoTo")'), 1, 'its Passage is the Go to & cite field')
        self.assertNotIn('.defaultFocus', line, 'nothing takes focus by itself')
        self.assertIn('.frame(height: SermonPassageRow.height)', line, "the row's height never changes")
        row = capture.split('struct SermonPassageRow: View, Equatable {', 1)[1].split('\n    private var field: some View {', 1)[0]
        self.assertIn('if let sermon, model.showsStartLine(sermon) {', row)


class BookPageSourceTests(unittest.TestCase):
    """Lane w1-bookpage: a book's outline is append-only, and the overview reads only the Bible's notes."""

    def test_the_overview_reads_only_nasb95_notes_and_marks(self):
        page = (SOURCES/'Model/BookPage.swift').read_text()
        # The study Bible is StudyBible.id (decision 219); a #Predicate takes it as a local copy.
        notes = page.split('func bookNotes(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('let bible = StudyBible.id', notes)
        self.assertIn('$0.resource == bible', notes)
        self.assertIn('$0.resource == StudyBible.id', page.split('static func notesByChapter(', 1)[1].split('\n    }\n', 1)[0])
        whole = (SOURCES/'Views/WholeBookView.swift').read_text()
        self.assertIn('bible = StudyBible.id', whole)
        self.assertIn('$0.resource == bible', whole.split('liveMarks(', 1)[1].split('\n', 1)[0])

    def test_nothing_deletes_an_outline_version(self):
        every = '\n'.join(p.read_text() for p in SOURCES.rglob('*.swift'))
        for name in ('BookPageOutline.swift', 'BookPageArchive.swift', 'ClaudeOps+BookPage.swift'):
            text = next(SOURCES.rglob(name)).read_text()
            self.assertNotIn('context.delete', text, f'{name} must only append versions')
        self.assertNotRegex(every, r'delete\([^)]*BookOutlineEntry')

    def test_the_pages_keep_their_buttons_ids(self):
        # An id on a container replaces its children's (seen on the iPad: every column of the chart
        # read "bookchart.page", so Select and the columns couldn't be found). It must contain them.
        for name, page_id in (('BookChartView.swift', 'bookchart.page'), ('BookPageView.swift', 'bookoverview.page')):
            text = (SOURCES/'Views'/name).read_text()
            before = text.split(f'.accessibilityIdentifier("{page_id}")', 1)[0].rstrip().rsplit('\n', 1)[-1]
            self.assertIn('.accessibilityElement(children: .contain)', before, name)

    def test_read_and_studied_is_the_bible_maps_rows(self):
        # Review: it used the accent and its own labels, a second Bible map rather than the map's rows.
        sections = (SOURCES/'Views/BookPageSections.swift').read_text()
        read = sections.split('struct BookReadSection', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('BibleMap.readShades', read)
        self.assertIn('BibleMap.noteShades', read)
        self.assertIn('"Notes & highlights"', read)
        self.assertIn('"Reading"', read)
        self.assertNotIn('Theme.accent', read)
        today = (SOURCES/'Views/TodayView.swift').read_text()
        for label in ('Text("Reading")', 'Text("Notes & highlights")'):
            self.assertIn(label, today, 'the map still names its colourings so')

    def test_book_page_iphone_ways_close_or_push_in_the_sheet(self):
        # Review: Whole Book moved the Bible behind the iPhone's sheet and swapped the sheet's root;
        # the picker's line opened the page's sheet while the picker's sheet was still going.
        whole = (SOURCES/'Views/WholeBookView.swift').read_text()
        self.assertIn('model.leaveBookPage { model.goTo(', whole)
        self.assertNotIn('model.openBookOverview(', whole)
        self.assertIn('BookPartLink(book: book, part: .chart)', whole)
        line = (SOURCES/'Views/BookPageSections.swift').read_text().split('struct BookPagePickerLine', 1)[1].split('\n}\n', 1)[0]
        self.assertIn('asyncAfter(deadline: .now() + 0.35) { model.openBookOverview(', line)
        self.assertIn('choose Note.', (SOURCES/'Views/BookPageSections.swift').read_text())

    def test_outline_menus_save_a_title_being_typed_first(self):
        # Review P1: a menu doesn't take a field's focus, so Join and Ungroup ran before the typed
        # title was saved, and the late save brought the removed item back.
        view = (SOURCES/'Views/BookPageOutlineView.swift').read_text()
        change = view.split('private func change(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('save(ending: false)', change.split('try work()', 1)[0])
        ungroup = view.split('Button("Ungroup")', 1)[1].split('ungroupDivision', 1)[0]
        self.assertIn('save(ending: false)', ungroup)

    def test_book_page_parts_have_one_name(self):
        page = (SOURCES/'Model/BookPage.swift').read_text()
        for name in ('"Book Overview"', '"Whole Book"', '"Book Chart"'):
            self.assertIn(name, page)
        every = '\n'.join(p.read_text() for p in SOURCES.rglob('*.swift'))
        for retired in ('"Read whole"', '"Romans chart"', 'Save this window as'):
            self.assertNotIn(retired, every)


class TopicStudyHeadingSourceTests(unittest.TestCase):
    """Lane w1-doctrine: a topic study's headings are never deleted for good (removing one sets
    `removedAt` and keeps its items to restore), and the Doctrine page's body reads no reference file."""

    def test_no_heading_is_ever_deleted(self):
        files = native_sources()
        found = [f'{path}:{n}' for path, text in files.items() for n, line in enumerate(text.splitlines(), 1)
                 if re.search(r'\.delete\((heading|h|record)\b', line) and ('Heading' in text or 'heading' in line)]
        self.assertEqual(found, [], 'remove a heading with removeHeading (removedAt), never context.delete')
        outline = files['Model/TopicStudies+Outline.swift']
        self.assertNotIn('.delete(', outline)
        self.assertIn('heading.removedAt = .now', outline)
        self.assertNotIn('.delete(', files['Model/ClaudeOps+TopicStudies.swift'])

    def test_the_doctrine_page_reads_on_a_worker(self):
        views = native_sources()['Views/DoctrineViews.swift']
        self.assertIn('LatestSearch.onWorker { Doctrine.Loaded.read(', views)
        for reader in ('SQLiteReader(', 'OpenLibrary(folder', 'Subjects(folder', 'Facsimiles(folder'):
            self.assertNotIn(reader, views, 'the body never opens a reference file')

    def test_the_doctrine_page_button_opens_its_own_tab(self):
        # Review (2026-11-28): a PushLink pushed the page into the guide's stack (the whole tiles column on
        # the Mac); libraryOpening opens a look-up tab, and the same subject again brings it forward.
        subjects = native_sources()['Views/SubjectViews.swift']
        self.assertIn('model.libraryOpening = .doctrine(subject.id)', subjects)
        self.assertNotIn('PushLink(value: OpenLibrary.Page.doctrine', subjects)

    def test_show_all_and_context_lines_are_paced(self):
        sources = native_sources()
        doctrine = sources['Views/DoctrineViews.swift']
        outline = sources['Views/TopicStudyOutlineViews.swift']
        self.assertIn('MainSteps.step', doctrine)
        self.assertIn('Button("Show all \\(here.proofs.count)") { allProofs = true }', doctrine)
        self.assertIn('MainSteps.step', outline)
        self.assertIn('TopicStudies.contextToRead(items, have: Set(context.keys))', outline)



class StudyBoardZonesSourceTests(unittest.TestCase):
    """Lane study-board-zones: the zone path never clamps a point, and a board's leaves stay out of the
    Bible's leaf, mark and ink queries (docs/lanes/study-board-zones.md › Data safety 2 and 9)."""

    def test_the_zone_path_never_clamps(self):
        fmt = (SOURCES/'Model/DrawingFormat.swift').read_text()
        zone = fmt.split('static func checkedZone(', 1)[1].split('static func round1', 1)[0]
        shapes = (SOURCES/'Model/DrawingShapes.swift').read_text().split('static func checkedZone(', 1)[1].split('// MARK: Geometry', 1)[0]
        tape = (SOURCES/'Model/DrawingTape.swift').read_text().split('static func checkedZone(', 1)[1].split('// MARK: Geometry', 1)[0]
        for name, body in (('DrawingFormat', zone), ('DrawingShapes', shapes), ('DrawingTape', tape)):
            with self.subTest(name):
                self.assertNotIn('clamp', body)
                self.assertNotRegex(body, r'\b(min|max)\(\s*[^)]*p\[[01]\]', 'a point is checked, never moved into range')
        ink = (SOURCES/'Model/BoardInk.swift').read_text()
        self.assertNotIn('clamp', ink.replace('never clamped', '').replace('nothing here clamps', ''))

    def test_board_leaves_stay_out_of_bible_queries(self):
        leaves = (SOURCES/'Model/WritingLeaves.swift').read_text()
        bible = leaves.split('func leaves(resource: String = StudyBible.id', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('$0.resource == resource', bible, "the Bible's leaves are fetched by their resource, so a board: leaf never comes")
        for path in ('Model/PageWriting.swift', 'Model/ScriptureInk.swift', 'Views/ChapterText.swift'):
            with self.subTest(path):
                self.assertNotIn('"board:', (SOURCES/path).read_text())
                self.assertNotIn('StudyBoards.resource', (SOURCES/path).read_text())

    def test_a_zone_page_never_grows_or_clamps_as_he_writes(self):
        # Nothing grows by itself on a zone (his rule for space, 2026-11-30): the box's one growth path and
        # the iPad's room at open both ask DrawingFormat.growsByItself, which is false for every zone paper.
        sheet = (SOURCES/'Views/DrawingSheet.swift').read_text()
        grow = sheet.split('controller.grow = { height in', 1)[1].split('\n            }\n', 1)[0]
        self.assertIn('guard DrawingFormat.growsByItself(tools.paper) else { return }', grow)
        self.assertIn('DrawingFormat.growsByItself(initial.paper)', sheet.split('DrawingFormat.roomAtOpen(', 1)[0][-400:])
        fmt = (SOURCES/'Model/DrawingFormat.swift').read_text()
        self.assertIn('static func growsByItself(_ paper: String) -> Bool { !isZone(paper) }', fmt)
        # The iPad's saves read a zone's ink unclamped; the Mac's mouse is never clamped on a zone's page.
        pad = (SOURCES/'iOS/PencilCanvas.swift').read_text()
        self.assertEqual(pad.count('clampingToPage: !DrawingFormat.isZone(tools.paper)'), 1)
        self.assertIn('let clamping = !DrawingFormat.isZone(tools.paper)', pad)
        mac = (SOURCES/'Mac/MouseCanvas.swift').read_text()
        self.assertIn('if zone { return [at.x / scale, at.y / scale, 0.5] }', mac)

    def test_the_board_hosts_one_box_and_connect_has_one_name(self):
        board = (SOURCES/'Views/StudyBoardViews.swift').read_text()
        self.assertEqual(board.count('DrawingSheet(request:'), 1, "the board hosts the app's one drawing box, no canvas of its own")
        self.assertNotIn('"Connect Cards"', board)
        self.assertIn('"Cancel Arrow" : "Connect"', board)


class NoSystemUndoOverThePageSourceTests(unittest.TestCase):
    def test_bible_text_turns_off_the_systems_undo_controls(self):
        # Decision 242: the Bible's text holds the keyboard, so iPadOS's floating undo bar and its
        # three-finger undo pop-up came up over the page as he wrote.
        text = (SOURCES/'Views/ChapterText.swift').read_text()
        ios = text.split('final class QuotingTextView: UITextView {', 1)[1]
        self.assertIn('override var editingInteractionConfiguration: UIEditingInteractionConfiguration { .none }', ios)
        self.assertIn('view.inputAssistantItem.leadingBarButtonGroups = []', text)
        self.assertIn('view.inputAssistantItem.trailingBarButtonGroups = []', text)


class JournalSourceTests(unittest.TestCase):
    """Lane journal (docs/lanes/journal.md › Proof, Source guards): a journal day is a sermon record whose uid
    names a day, and a year of it is tens of thousands of pieces. So its lists never read a piece or ink, no
    study-wide pass reads every piece or every sermon record without saying why, the one test for "is this a
    journal day" is `JournalDays.isJournal`, nothing of the journal runs before the launch's hold, the SWORD
    headings stay small unlocked text boxes, and a day's page never becomes the sermon he's in."""

    # What reads a page's writing or ink. The Journal page, Today's line and the lists behind them name none.
    INK_READS = ('writingPieces(', 'sermonPieces(', 'leafPages(', 'leafElements(', 'PKDrawing', 'elementList')

    # Every read of the pieces with no predicate, by file: how many, and why each may stand. A new one fails
    # here until it is scoped (by place, by session, `studyWritingPieces()`) or given its reason.
    BARE_PIECE_READS = {
        'Model/LeafMigration.swift': (1, "countWriting: a count of every piece (fetchCount), no row read"),
        'Model/WritingPieces.swift': (1, "studyWritingPieces' fallback, only when the store refuses the read that leaves the journal's "
                                         "out; the journal's are dropped from it at once"),
        'Model/WritingArchive.swift': (1, "the archive's import: every uid already here, so no row comes in twice"),
        'Model/WritingMigration.swift': (1, "writingRows(withoutJournal: false), the archive's: every piece goes out; the launch's move "
                                            "passes true"),
        'Model/StudyExport.swift': (1, "the archive's paced read: every piece goes out"),
        'Model/HistoryStore.swift': (1, "historySnapshot behind historyHoldsJournal, which is false"),
    }

    # Every read of the sermon records with no predicate outside JournalDays.swift and SermonRecord.swift (whose
    # three doors are sermons(), journalDays() and everySession()), by file.
    UNSCOPED_SERMON_READS = {
        'Model/NoteAttachmentsLookup.swift': (1, "an attachment's sermon is named by its record's displayTitle, a journal day's "
                                                 "included (it reads Journal, 2 December 2026)"),
    }

    # The files that may name JournalDays.prefix, and why: a store's predicate can't call isJournal.
    PREFIX_USERS = {
        'Model/JournalDays.swift': "its own: isJournal, uid(_:), day(of:), and the fetches of journalDays and journalFirstPassages",
        'Model/SermonRecord.swift': "sermons(): journal days left out in the fetch itself",
        'Model/WritingPieces.swift': "JournalWriting's predicates: the pieces and leaves without (or of) the journal",
        'Model/SermonScrollPieces.swift': "sermonMarkCandidates: the journal's pieces left out in the fetch",
        'Model/ClaudeOps.swift': "sermon(_:) refuses a reference that is a start of the prefix",
        'Model/ClaudeOps+Journal.swift': "the same refusal, and reading the day from a reference",
    }

    @staticmethod
    def body(source, head):
        """The braces of the declaration whose head begins with `head`, as code (comments and strings blanked)."""
        sw = Swift.of(source)
        at = sw.text.find(head)
        assert at >= 0, head
        o = sw.code.find('{', at)
        return sw.code[o:sw.closing[o] + 1]

    @staticmethod
    def calls(sw, pattern):
        """(offset, the arguments as code) of each call matching `pattern`, which ends at its opening bracket."""
        return [(m.start(), sw.code[m.end():sw.closing[m.end() - 1]]) for m in re.finditer(pattern, sw.code) if m.end() - 1 in sw.closing]


    def test_the_quick_save_is_never_taken_from_a_recovered_box(self):
        # The lane's data-safety review (P1): a box reopened from its recovery copy, or continued from another
        # device, opens on the unsaved page while its baseline is the saved one. "Only new strokes since the page
        # it opened on" told of a page the baseline didn't describe brought an erased stroke back and lost the
        # one written since. The gate is here; writeLeaf's sample of strokes is the backstop.
        entry = (SOURCES / 'Model/LeafEntry.swift').read_text()
        self.assertIn('let appendedTo = quick && request.leafNoteUID == nil && !request.hasUnsavedRecovery ? request.initial : nil', entry)
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('quickAppends = (request.boardUID != nil || request.journal != nil) && !request.hasUnsavedRecovery', sheet)
        leaves = (SOURCES / 'Model/WritingLeaves.swift').read_text()
        self.assertIn('if baseline.map(\\.kind) == order, WritingLeaves.strokesMatch(previous.strokes, baseline: baseline) {', leaves)
    def test_the_journal_page_and_todays_line_never_read_pieces_or_ink(self):
        sources = native_sources()
        for path in ('Views/JournalPage.swift', 'Views/JournalTodayLine.swift'):
            code = Swift.of(sources[path]).code
            for read in self.INK_READS + ('fetch(', 'FetchDescriptor<', 'actions.context'):
                with self.subTest(path=path, read=read):
                    self.assertNotIn(read, code)
        model = sources['App/JournalModel.swift']
        heads = ('private func journalLists()', 'private func journalRows(of days: [SermonSession], today: String, passages: [String: String])',
                 'func journalWrittenDays()', 'func journalTodayState()', 'func journalTrash()', 'func journalRows() -> [JournalRow]')
        for head in heads:
            body = self.body(model, head)
            for read in self.INK_READS + ('fetch(', 'FetchDescriptor<'):
                with self.subTest(head=head, read=read):
                    self.assertNotIn(read, body)
        # What they do read: the days' records and their passages, each in one fetch for both lists (lane journal-speed).
        self.assertIn('actions.journalDayLists()', self.body(model, heads[0]))
        self.assertIn('actions.journalFirstPassages()', self.body(model, heads[0]))
        self.assertNotIn('passages(of:', self.body(model, heads[0]), 'a read per day: one grouped fetch serves the list')
        self.assertNotIn('passages(of:', self.body(model, heads[1]))
        self.assertIn('actions.journalDayState(today)', self.body(model, heads[3]))
        days = sources['Model/JournalDays.swift']
        for head in ('private func journalRecords()', 'func journalDayState(_ day: String)',
                     'func journalFirstPassages()'):
            body = self.body(days, head)
            for read in self.INK_READS + ('WritingPiece', 'WritingLeaf', 'WritingChange'):
                with self.subTest(head=head, read=read):
                    self.assertNotIn(read, body)
            self.assertIn('#Predicate', body, head + ': scoped in the fetch, by the uid or its prefix')

    def test_no_read_of_every_piece_without_its_reason(self):
        found = {}
        for path, sw in parsed(native_sources(), 'WritingPiece'):
            bare = [at for at, args in self.calls(sw, r'\bfetch\(') if args.strip() == 'WritingPiece.self']
            bare += [at for at, args in self.calls(sw, r'FetchDescriptor<WritingPiece>\(') if 'predicate' not in args]
            if bare:
                found[path] = sorted(sw.text_line(at).strip() for at in bare)
        allowed = {path: count for path, (count, _) in self.BARE_PIECE_READS.items()}
        self.assertEqual({path: len(lines) for path, lines in found.items()}, allowed,
                         'Every piece read with no predicate: scope it (studyWritingPieces(), a place, a session), or add it to '
                         'BARE_PIECE_READS with why it may read a journal of 70,000 pieces a year.\n' + '\n'.join(
                             f'{path}: {line}' for path, lines in sorted(found.items()) for line in lines))
        # The reasons, held: the archive's read is the default and the launch's move asks for the other; History's is off.
        sources = native_sources()
        self.assertIn('let every = withoutJournal ? studyWritingPieces() : fetch(WritingPiece.self)', sources['Model/WritingMigration.swift'])
        self.assertIn('actions.writingRows(withoutJournal: true)', sources['App/AppModel.swift'])
        self.assertIn('static let historyHoldsJournal = false', sources['Model/HistoryStore.swift'])
        self.assertIn('Self.historyHoldsJournal ? fetch(WritingPiece.self) : studyWritingPieces()', sources['Model/HistoryStore.swift'])
        rows = self.body(sources['Model/WritingPieces.swift'], 'func studyWritingPieces() -> [WritingPiece]')
        self.assertLess(rows.index('JournalWriting.studyRows(context)'), rows.index('fetch(WritingPiece.self)'), 'the scoped read first; every row only when it is refused')
        # The scoped read in two steps the index serves (lane journal-speed): identifiers from the index on session and
        # note, then those rows by identifier, which come as saved; no sort on the model's properties (0.43 s a read on
        # 20,000 rows: the plain launch's freeze 2.3 s to 3.1 s in the five-year timing's round 3).
        scoped = self.body(sources['Model/WritingPieces.swift'], 'static func studyRows(_ context: ModelContext) throws -> [WritingPiece]')
        self.assertIn('context.fetchIdentifiers(FetchDescriptor<WritingPiece>(predicate: outside()))', scoped)
        self.assertIn('#Predicate { ids.contains($0.persistentModelID) }', scoped)
        self.assertNotIn('.sorted', scoped)
        self.assertIn('.filter { !$0.isJournalDays }', rows)
        self.assertIn('context.fetchCount(FetchDescriptor<WritingPiece>())', sources['Model/LeafMigration.swift'])

    def test_sermon_records_are_read_through_their_doors_or_by_a_predicate(self):
        found = {}
        for path, sw in parsed(native_sources(), 'SermonSession'):
            if path in ('Model/JournalDays.swift', 'Model/SermonRecord.swift'):
                continue
            reads = [(at, args) for at, args in self.calls(sw, r'\bfetch\(') if args.strip().startswith('SermonSession.self')]
            reads += self.calls(sw, r'FetchDescriptor<SermonSession>\(')
            bare = [at for at, args in reads if '#Predicate' not in args and 'predicate' not in args]
            if bare:
                found[path] = sorted(sw.text_line(at).strip() for at in bare)
        allowed = {path: count for path, (count, _) in self.UNSCOPED_SERMON_READS.items()}
        self.assertEqual({path: len(lines) for path, lines in found.items()}, allowed,
                         'A read of every sermon record: go through sermons(), journalDays() or everySession(), scope it by a '
                         'predicate, or add it to UNSCOPED_SERMON_READS with why (a journal day is one of those rows).\n' + '\n'.join(
                             f'{path}: {line}' for path, lines in sorted(found.items()) for line in lines))
        # The three doors themselves.
        days = native_sources()['Model/JournalDays.swift']
        self.assertIn('func everySession() -> [SermonSession] { JournalDays.onePerUID(fetch(SermonSession.self)) }', days)
        record = native_sources()['Model/SermonRecord.swift']
        sermons = self.body(record, 'func sermons(inTrash: Bool = false) -> [SermonSession]')
        self.assertIn('!$0.uid.starts(with: prefix)', sermons, 'journal days are left out in the fetch itself')
        self.assertIn('rows.removeAll { $0.isJournalDay }', sermons)
        self.assertIn('JournalDays.resolved(fetch(SermonSession.self, #Predicate<SermonSession> { $0.uid == uid }))', record)

    def test_is_journal_is_the_one_test_for_a_journal_day(self):
        sources = native_sources()
        uncommented = {path: re.sub(r'//[^\n]*', '', text) for path, text in sources.items()}
        literal = [path for path, text in uncommented.items() if '"journal-"' in text]
        self.assertEqual(literal, ['Model/JournalDays.swift'], 'the prefix is written once, in JournalDays')
        self.assertEqual(uncommented['Model/JournalDays.swift'].count('"journal-"'), 1)
        asked = re.compile(r'(?:hasPrefix|starts)\(\s*(?:with:\s*)?(?:"journal-"|JournalDays\.prefix)\s*\)')
        for path, text in uncommented.items():
            with self.subTest(path):
                self.assertIsNone(asked.search(text), 'ask JournalDays.isJournal(_:), never the prefix')
        days = uncommented['Model/JournalDays.swift']
        self.assertIn('static func isJournal(_ uid: String) -> Bool { uid.hasPrefix(prefix) }', days)
        self.assertEqual(days.count('hasPrefix(prefix)'), 1, 'isJournal alone tests the prefix')
        users = sorted(path for path, text in uncommented.items() if 'JournalDays.prefix' in text)
        self.assertEqual(users, sorted(self.PREFIX_USERS), 'JournalDays.prefix is for a store predicate (which cannot call isJournal) and '
                         "Claude's refusal; anything else asks isJournal. A new user is added to PREFIX_USERS with its reason.")
        # Where the prefix is bound for a predicate, the predicate is all it is for.
        for path in ('Model/SermonRecord.swift', 'Model/WritingPieces.swift', 'Model/SermonScrollPieces.swift'):
            text = uncommented[path]
            with self.subTest(path):
                self.assertEqual(text.count('JournalDays.prefix'), text.count('let prefix = JournalDays.prefix'))
                self.assertIn('starts(with: prefix)', text)
        # Python's one test is server/journal.py's is_journal: no other reader of sermon rows tests the prefix itself.
        server = SOURCES.parent.parent / 'server'
        journal = (server / 'journal.py').read_text()
        self.assertIn("def is_journal(uid):", journal)
        self.assertIn("JOURNAL_PREFIX = 'journal-'", journal)
        for path in sorted(server.glob('*.py')):
            if path.name == 'journal.py':
                continue
            code = re.sub(r'#[^\n]*', '', path.read_text())
            with self.subTest(path.name):
                self.assertNotRegex(code, r"startswith\(\s*['\"]journal-", 'ask journal.is_journal')
                self.assertNotIn('JOURNAL_PREFIX', code, 'ask journal.is_journal')

    def test_nothing_of_the_journal_runs_before_the_launch_hold(self):
        sources = native_sources()
        # The clock that turns the day at 3 a.m. waits for the hold before its first look.
        clock = self.body(sources['App/JournalModel.swift'], 'private func startJournalClock()')
        self.assertIn('await self?.afterLaunchHold()', clock)
        self.assertLess(clock.index('afterLaunchHold()'), clock.index('while !Task.isCancelled'))
        self.assertLess(clock.index('afterLaunchHold()'), clock.index('journalDayCheck()'))
        # journalToday (which starts the clock) reads the clock's day and no row.
        today = self.body(sources['App/JournalModel.swift'], 'var journalToday: String')
        for read in ('actions.', 'fetch(', 'journalRows', 'journalTodayState'):
            self.assertNotIn(read, today)
        # Today's line: read in a front task, after the hold; until then it says "Write…".
        line = Swift.of(sources['Views/JournalTodayLine.swift']).code
        self.assertEqual(line.count('journalTodayState()'), 1)
        self.assertIn('.frontTask(', line)
        task = line.split('.frontTask(', 1)[1]
        self.assertLess(task.index('await model.afterLaunchHold()'), task.index('model.journalTodayState()'))
        for early in ('.onAppear', '.task {', '.task(', 'init('):
            self.assertNotIn(early, line, 'the line reads nothing before its front task')
        # The Journal page: its lists are read in one place, a task that waits for the hold and takes its turn.
        page = Swift.of(sources['Views/JournalPage.swift']).code
        load = self.body(sources['Views/JournalPage.swift'], 'private func load()')
        for read in ('model.journalRows()', 'model.journalWrittenDays()', 'model.journalTrash()'):
            self.assertEqual(page.count(read), 1, read)
            self.assertIn(read, load)
        self.assertEqual(page.count('load()'), 2, 'declared, and called from the task alone')
        task = page.split('.task(id: key)', 1)[1].split('\n    }\n', 1)[0]
        self.assertLess(task.index('await model.afterLaunchHold()'), task.index('load()'))
        self.assertLess(task.index('await MainSteps.begin()'), task.index('load()'))
        self.assertIn('FrontTaskKey.key(front: front', page, 'a hidden page reads nothing')

    def test_the_sword_headings_are_small_unlocked_text_boxes(self):
        days = native_sources()['Model/JournalDays.swift']
        # Every printed line (a SWORD heading, a line of the FASTER Scale check-in) is made by `printedBox`.
        boxes = self.body(days, 'static func printedBox(_ text: String, top: Double, size: Double) -> DrawingData.Text')
        # Not locked (the lasso carries a heading down with the writing under it), no panel or band behind them
        # (a text box takes every tap on it: a panel was the whole first screen), each as wide as its words.
        for word in ('locked', 'fill', 'height', 'Shape', 'band'):
            with self.subTest(word):
                self.assertNotIn(word, boxes)
        self.assertIn('text.count', boxes, 'as wide as its words')
        self.assertIn('t.bold = true', boxes)
        for maker in ('static func swordBoxes() -> [DrawingData.Text]', 'static func fasterBoxes() -> [DrawingData.Text]'):
            made = self.body(days, maker)
            self.assertIn('printedBox(', made)
            for word in ('locked', 'fill', 'DrawingData.Text('):
                self.assertNotIn(word, made, maker)
        every = self.body(days, 'static func headingBoxes() -> [DrawingData.Text]')
        # The SWORD headings first: a box's id is its place in the list. The check-in on his own edition only.
        self.assertIn('swordBoxes() + (printsFaster ? fasterBoxes() : [])', every)
        self.assertIn('static var printsFaster: Bool { !StudyBible.isPublicEdition }', days)
        start = self.body(days, 'static func startPage(paper: String = "plain") -> DrawingData')
        self.assertIn('texts: headingBoxes()', start)
        for more in ('shapes', 'tapes', 'locked'):
            self.assertNotIn(more, start)
        blank = self.body(days, 'static func blankPage(paper: String = "plain") -> DrawingData')
        self.assertNotIn('texts', blank, 'a later page of the day has nothing printed')
        self.assertIn('static let headings = ["Scripture", "Wait", "Observe", "Request", "Dedicate"]', days)
        self.assertIn('static let band = 600.0', days)
        self.assertIn('static let height = DrawingFormat.oldMaxHeight', days)

    def test_a_journal_day_never_becomes_the_sermon_he_is_in(self):
        sources = native_sources()
        # enterSermon itself refuses a journal uid, before anything else.
        enter = self.body(sources['App/SermonModel.swift'], 'func enterSermon(_ uid: String)')
        self.assertIn('guard !JournalDays.isJournal(uid) else { return }', enter)
        self.assertLess(enter.index('JournalDays.isJournal(uid)'), enter.index('sermonUID = uid'))
        # And the box doesn't ask: a day is neither begun nor entered by being opened.
        box = sources['Model/SermonBox.swift']
        open_box = self.body(box, 'func openSermonBox(_ given: SermonSession')
        self.assertEqual(open_box.count('enterSermon('), 1)
        self.assertEqual(open_box.count('startSermonScroll('), 1)
        sw = Swift.of(box)
        guard = sw.text.index('if !sermon.isJournalDay {', sw.text.index('func openSermonBox(_ given: SermonSession'))
        o = sw.code.index('{', guard)
        guarded = sw.code[o:sw.closing[o] + 1]
        self.assertIn('enterSermon(sermon.uid)', guarded)
        self.assertIn('actions.startSermonScroll(sermon)', guarded)
        self.assertIn('let starting = !sermon.isJournalDay && sermon.startedAt == nil', open_box)
        self.assertIn('if journalDay == nil { noteStartLine(sermon) }', open_box)
        # The journal's own code opens a day through openJournalDay and the box, never as a sermon.
        for path in ('App/JournalModel.swift', 'Views/JournalPage.swift', 'Views/JournalTodayLine.swift'):
            code = Swift.of(sources[path]).code
            for call in ('enterSermon(', 'openSermon(', 'startSermon(', 'resumeSermonCapture('):
                with self.subTest(path=path, call=call):
                    self.assertNotIn(call, code)
        opened = self.body(sources['App/JournalModel.swift'], 'func openJournalDay(_ day: String? = nil)')
        self.assertIn('try actions.ensureJournalDay(wanted)', opened)
        self.assertIn('openSermonBox(record)', opened)


class FasterStatsSourceTests(unittest.TestCase):
    """Lane faster-stats (docs/lanes/faster-stats.md › Proof, Source guards): the statistics are worked out,
    never kept in the study, and a period of journal days is thousands of pieces. So the page reads nothing
    itself, the Journal page's row only opens it (and shows no figure), the reader runs after the launch's
    hold and off the main thread, and every read of the pieces is scoped."""

    READS = ('writingPieces(', 'leafPages(', 'leafElements(', 'PKDrawing', 'elementList', 'fetch(', 'FetchDescriptor<',
             'actions.context', 'fetchCount(')

    def test_the_page_reads_nothing_itself(self):
        code = Swift.of(native_sources()['Views/FasterStatsPage.swift']).code
        for read in self.READS:
            with self.subTest(read=read):
                self.assertNotIn(read, code)
        self.assertIn('await model.afterLaunchHold()', code, 'nothing of the journal before the launch hold')
        self.assertIn('model.refreshFasterStats(', code)
        self.assertIn('guard front, model.showsFasterStats', code, 'only in front, on his edition, with the file')

    def test_the_journal_pages_row_only_opens_the_page(self):
        code = Swift.of(native_sources()['Views/JournalPage.swift']).code
        self.assertIn('Button { model.showFasterStats() }', code)
        self.assertIn('if model.showsFasterStats {', code, 'absent, not dimmed, on the public edition or without the file')
        for name in ('fasterCheckIns', 'FasterStats.summary', 'refreshFasterStats'):
            with self.subTest(name=name):
                self.assertNotIn(name, code, 'the Journal page counts nothing')

    def test_the_reader_scopes_every_read_and_decodes_off_the_main_thread(self):
        code = Swift.of(native_sources()['Model/FasterCheckIns.swift']).code
        self.assertNotIn('FetchDescriptor<WritingPiece>()', code, 'never every piece')
        self.assertNotIn('elementList', code, "never through PieceElements' table, which a period of days would fill")
        self.assertNotIn('leafElements(', code, "never through the leaf cache, which would keep every day's page")
        self.assertIn('await WritingRule.onDeepStack', code, 'the decode and the rule on a worker')
        # The pieces have no index: every read of them walks the table (over a second with five years of journal,
        # timed 2026-12-05), so none is made on the main actor. The worker's context only reads.
        self.assertNotIn('actions.context.fetch', code, 'no read of the pieces or the changes on the main actor')
        self.assertNotIn('JournalWriting.count(in:', code, "the main actor's count of the journal's pieces walks the table")
        self.assertIn('context.autosaveEnabled = false', code)
        for name in ('check', 'newestRow', 'touched', 'rows', 'pieceRows'):
            with self.subTest(worker=name):
                self.assertRegex(code, r'nonisolated (private )?static func ' + name + r'\(')
        self.assertIn('DrawingFiles.missingPieces(in: context)', code, "a piece whose file is missing is never read")
        self.assertNotIn('context.insert(', code)
        self.assertNotIn('context.save(', code)
        self.assertNotIn('context.delete(', code)
        # Its second review (2026-12-05): the checks above passed with a walk moved back to the main actor
        # under another spelling. So: the main context is named once (to match the study), one context is
        # made (the worker's), each walk is begun in one place and only through `onWorker` (one at a time,
        # none for a refresh already replaced), and nothing is ever written through any context here.
        self.assertEqual(code.count('actions.context'), 1, "the main context is named once, to match the study's container")
        self.assertIn('actions.context.container === container', code)
        self.assertEqual(code.count('ModelContext('), 1, "one context is made here: the worker's")
        for call in ('Self.check(', 'Self.rows(', 'Self.offMain('):
            with self.subTest(once=call):
                self.assertEqual(code.count(call), 1)
        self.assertRegex(code, r'await onWorker\(mine, container, \{ Self\.check\(')
        self.assertRegex(code, r'await onWorker\(mine, container\) \{ context -> Read\? in\s+guard let rows = Self\.rows\(chunk, context\)')
        self.assertRegex(code, r'guard mine == self\.generation else \{ return nil \}\s+return await Self\.offMain\(container, work\)')
        self.assertNotRegex(code, r'(context|\$0)\.(insert|save|delete|rollback|transaction)\b', 'the reader writes through no context')
        for name in ('writingPieces(', 'writingChanges(', 'leafPages('):
            with self.subTest(main_actor_read=name):
                self.assertNotIn(name, code, "the study's own reads of the pieces run on the main actor")
        # A read that throws is never kept as "nothing there", and the next check never asks from earlier.
        self.assertIn('guard let read = read ?? nil', code)
        self.assertIn('max(Date.now, kept.checked ?? .distantPast)', code)

    def test_the_public_edition_never_restores_the_tab(self):
        pages = native_sources()['Model/TabPages.swift']
        self.assertIn('case ("faster", 1) where JournalDays.printsFaster: self = .fasterStats', pages)


class PrintedVerseSourceTests(unittest.TestCase):
    """Lane printed-verse (2026-12-05): the older commentaries print the verse before each note, and
    a note is shown from the writer's first words wherever a commentary's note is shown. One memo
    answers for every place, so the same note never reads two ways."""

    SHOWN = {
        'Model/CommentTextMemo.swift': 'PrintedVerseMemo.shared.parts(',       # the linked tab, Verse by Verse, the Library's panel
        'Views/BesideViews.swift': 'PrintedVerseMemo.shared.parts(',          # its As printed row and its quotation
        'Views/LibraryViews.swift': 'PrintedVerseMemo.shared.parts(',
        'Views/CommentaryInFull.swift': 'PrintedVerseMemo.shared.parts(',     # the Commentary tab, and Every source's note in full
        'Views/CommentaryCompareSheet.swift': 'PrintedVerseMemo.shared.parts(',
        'Views/EveryWorkViews.swift': 'PrintedVerseMemo.shared.opening(',     # a card's opening words
        'Views/VerseGlanceViews.swift': 'PrintedVerseMemo.shared.opening(',   # At a glance's lines
        'Model/GlossReading.swift': 'PrintedVerse.opening(',                  # the margin's gloss (off the main actor)
    }

    def test_every_place_that_shows_a_commentary_note_asks_for_its_parts(self):
        for name, call in self.SHOWN.items():
            self.assertIn(call, (SOURCES / name).read_text(), f"{name} shows a commentary's note: it must ask PrintedVerse for its parts")

    def test_the_commentary_tab_asks_for_both_its_row_and_its_words(self):
        """One file holds two askers: the note's As printed row, and CommentaryMemo's words."""
        source = (SOURCES / 'Views/CommentaryInFull.swift').read_text()
        self.assertGreaterEqual(source.count('PrintedVerseMemo.shared.parts('), 2)
        memo = source[source.index('final class CommentaryMemo'):]
        self.assertIn('PrintedVerseMemo.shared.parts(', memo, "CommentaryMemo's words start at the writer's")

    def test_the_source_text_reaches_the_model_feeds_whole(self):
        """Where they differ, a card's sorting and the lemma heads read the source's own text."""
        for name in ('Model/Differences.swift', 'Model/EveryWork.swift', 'Model/CommentaryText.swift'):
            self.assertNotIn('PrintedVerse', (SOURCES / name).read_text(), name)

    def test_quote_and_keep_take_the_note_as_it_is_shown(self):
        """The Commentary tab's Quote in a note and Keep as clipping gave the work's text whole
        while the column showed the note alone (the branch review, 2026-12-05)."""
        source = (SOURCES / 'Views/CommentaryInFull.swift').read_text()
        self.assertNotIn('words: c.text', source, 'quote and keep the note without the reprinted verse')
        self.assertIn('PrintedVerseMemo.shared.note(', source)

    def test_as_printed_closes_when_its_row_takes_another_note(self):
        """Entries are kept by their place in the list, so a row's state would follow the place
        to the next chapter's note."""
        source = (SOURCES / 'Views/PrintedVerseViews.swift').read_text()
        self.assertIn('.onChange(of: printed) { _, _ in open = false }', source)

    def test_as_printed_says_whether_the_verse_is_shown(self):
        source = (SOURCES / 'Views/PrintedVerseViews.swift').read_text()
        self.assertIn('.accessibilityValue(open ? "shown" : "hidden")', source)
        self.assertIn('.accessibilityIdentifier("asPrinted")', source)
        self.assertNotIn('AppStorage', source, 'As printed is closed at first and never saved')



class JournalSpeedSourceTests(unittest.TestCase):
    """Lane journal-speed (docs/lanes/journal-speed.md): the pieces are indexed, the fingerprint names indexes, and
    the archive reads a journal day's own pieces on a worker, between the study's pieces and the changes, never
    taking a failed read for none."""

    def test_the_pieces_are_indexed_by_session_and_place(self):
        source = (SOURCES / 'Model/WritingPieces.swift').read_text()
        # The session's index carries the note, so whether a row is a journal day's own is read from the index alone.
        # The chapter's answers whether a sermon could mark a page (lane ipad-2x, docs/lanes/ipad-2x.md).
        self.assertIn('#Index<WritingPiece>([\\.sessionUID, \\.noteUID], [\\.placeUID], [\\.sessionUID, \\.pageUID], [\\.uid], [\\.book, \\.chapter])', source)
        self.assertNotIn('#Unique', source, 'CloudKit keeps no unique values')

    def test_the_launchs_move_reads_the_writing_again_only_when_it_changed(self):
        # Each read is every piece and change in the study; read again at every pause, the move read them about 14
        # times at each launch with nothing changed between (2.7 s in one freeze on five years of journal).
        model = (SOURCES / 'App/AppModel.swift').read_text()
        move = model.split('func moveWritingInBackground()', 1)[1].split('private var movingWriting', 1)[0]
        self.assertIn('if context.hasChanges || movingWritingStamp != rowsStamp { rows = nil }', move)
        self.assertEqual(move.count('rows = nil'), 1, 'the rows are dropped in one place, by that rule')
        self.assertIn('private var movingWritingStamp: String { stamp(of: ["WritingPiece", "WritingChange"]) }', model)

    def test_the_journal_page_reads_its_records_once_and_lists_days_as_he_scrolls(self):
        journal = (SOURCES / 'App/JournalModel.swift').read_text()
        self.assertIn('func journalTrash() -> [JournalRow] { journalLists().trash }', journal)
        self.assertIn('let days = actions.journalDayLists()', journal)
        self.assertIn('stamp(of: ["SermonSession", "SermonPassage"]) + "|\\(syncImports)|" + today', journal,
                      'a day trashed or restored on another device moves no save count here')
        imports = (SOURCES / 'App/AppModel.swift').read_text().split('private func applySyncImport() {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('syncImports += 1', imports)
        page =(SOURCES / 'Views/JournalPage.swift').read_text()
        self.assertIn('ForEach(contents.earlier.prefix(earlierShown))', page)
        self.assertIn('.onAppear { earlierShown += Self.earlierStep }', page)
        step = int(page.split('static let earlierStep = ', 1)[1].split('\n', 1)[0])
        self.assertLessEqual(step, 30, 'each row given is built as the page comes forward')
        warm = (SOURCES / 'App/KeptReads.swift').read_text().split('func warmReads() async {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('{ _ = self.journalRows() },', warm, 'the quiet moment reads the lists, not the tap')
        days = (SOURCES / 'Model/JournalDays.swift').read_text()
        words = days.split('private static func words(', 1)[1].split('\n    }\n', 1)[0]
        self.assertNotIn('DateFormatter()', words, 'a formatter for each heading was most of the list\'s read')

    def test_the_fingerprint_names_each_models_indexes(self):
        source = (SOURCES / 'Model/Store.swift').read_text()
        body = source.split('static func fingerprint(_ schema: Schema) -> String {', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('entity.indices', body, 'an index added takes the copy before the migration')

    def test_the_archive_reads_the_journal_on_a_worker_in_order(self):
        source = (SOURCES / 'Model/StudyExport.swift').read_text()
        paced = source.split('static func snapshotPaced(', 1)[1].split('    static func journalPieces(', 1)[0]
        self.assertNotIn('actions.fetch(WritingPiece.self)', paced, 'no main-actor fetch of every piece')
        study = paced.index('let every = actions.studyWritingPieces()')
        journal = paced.index('guard let journalPieces = await journal(context.container, lost) else {')
        changes = paced.index('let changes = actions.fetch(WritingChange.self)')
        self.assertLess(study, journal)
        self.assertLess(journal, changes, "the changes after the journal's pieces: none older than them")
        spoiled = paced[journal:changes]
        self.assertIn('throw Spoiled()', spoiled, 'a read that gave nothing spoils the try')
        self.assertIn('capture.pieces += journalPieces', paced)

    def test_the_journal_read_only_reads(self):
        source = (SOURCES / 'Model/StudyExport.swift').read_text()
        body = source.split('nonisolated static func journalPieces(', 1)[1].split('    /// Explicit exports', 1)[0]
        self.assertIn('reading.autosaveEnabled = false', body)
        self.assertNotRegex(body, r'reading\.(insert|save|delete|rollback|transaction)\b')
        self.assertIn('else { return nil }', body, 'a failed whole read is nil, never no pieces')
        self.assertNotIn('?? []', body)

    def test_no_test_opens_a_mirrored_store(self):
        """A test that opens a store never turns on iCloud for it: test data would sync into his study."""
        tests = SOURCES.parent / 'Tests'
        for path in sorted(tests.glob('*.swift')):
            text = path.read_text()
            opens = 'ModelContainer(' in text or 'makeContainer' in text
            mirrored = 'WOL_SYNC' in text or '.private(' in text
            self.assertFalse(opens and mirrored, path.name)


class BoardFillAndPanSourceTests(unittest.TestCase):
    """Lane board-fill-pan (the author, 2026-12-07): "why so much empty space for whiteboard, why can't I move
    unless pen is clicked off, I like how in the sermon, I can move with the pen option still enabled"."""

    def test_the_board_is_drawn_outside_the_library_pages_scroll_view(self):
        lib = (SOURCES / 'Views/LibraryViews.swift').read_text()
        view = lib.split('struct LibraryPageView: View {', 1)[1].split('\nstruct PageHeader', 1)[0]
        body = view.split('    var body: some View {', 1)[1]
        first_board = body.index('StudyBoardPage(initialBoardUID:')
        self.assertLess(first_board, body.index('ScrollView {'),
                        'a GeometryReader inside a vertical ScrollView only gets its least height')
        branch = body[first_board:].split('} else {', 1)[0]
        self.assertIn('maxHeight: .infinity', branch)
        self.assertIn('.ignoresSafeArea(.keyboard', branch)

    def test_the_board_canvas_takes_the_rest_of_the_height(self):
        board = (SOURCES / 'Views/StudyBoardViews.swift').read_text()
        canvas = board.split('private func canvasView(', 1)[1].split('static func boundaryPoint', 1)[0]
        self.assertNotIn('.frame(minHeight: 540)', canvas)
        self.assertIn('maxHeight: .infinity', canvas)

    def test_a_finger_that_does_not_write_pans_instead_of_moving_the_writing(self):
        board = (SOURCES / 'Views/StudyBoardViews.swift').read_text()
        touched = board.split('private func zoneTouched(', 1)[1].split('private func follow(', 1)[0]
        began = touched.split('case .began:', 1)[1].split('case .moved:', 1)[0]
        self.assertNotIn('guard t.inks, Self.inkModes.contains(tools.mode) else { return writeAt(', began)
        self.assertIn('fingerPan', began)
        self.assertIn('boardFingerPan(', touched)

    def test_the_zone_canvas_pans_the_board(self):
        controller = (SOURCES / 'App/DrawingController.swift').read_text()
        self.assertIn('var boardPanBy', controller)
        pencil = (SOURCES / 'iOS/PencilCanvas.swift').read_text()
        self.assertIn('boardPanned', pencil)
        self.assertIn('boardPanBy', pencil)
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('controller.boardPanBy = host.panBy', sheet)

    def test_the_mac_scroll_pans_the_board_while_writing(self):
        board = (SOURCES / 'Views/StudyBoardViews.swift').read_text()
        self.assertIn('BoardScrollMonitor', board)


class SidebarPromptOnceSourceTests(unittest.TestCase):
    """The author, 2026-12-15: "it is on a loop telling me to make new". In a List a presenting modifier on sections
    (or a Group of them) is one on every row and heading: New notebook opened again for each. The sidebar's List
    presents instead (LibrarySidebar)."""

    def test_the_sidebars_sections_present_nothing_themselves(self):
        views = {
            'Views/OrganizeViews.swift': 'struct OrganizeSidebarSections: View',
            'Views/SermonPage.swift': 'struct SermonsSidebarSection: View',
            'Views/SidebarParts.swift': 'struct HousekeepingSections: View',
        }
        for path, opening in views.items():
            body = swift_member((SOURCES / path).read_text(), opening)
            for presenter in ('.sheet(', '.alert(', '.confirmationDialog(', '.popover(', '.fileImporter(', '.fileExporter('):
                self.assertNotIn(presenter, body, f'{opening}: present from LibrarySidebar\'s List, once')


class BoardCardShapeSourceTests(unittest.TestCase):
    """Lane board-card-shape (the author, 2026-12-07): "Why is it that it resizes as I resize? let me size it and
    it stays that way". A card laid out at `width * zoom` with fixed-point type re-wrapped its text."""

    def card(self):
        board = (SOURCES / 'Views/StudyBoardViews.swift').read_text()
        return board.split('private func boardCardView(', 1)[1].split('// MARK: - Writing on the board', 1)[0]

    def test_a_card_is_laid_out_in_board_units_then_scaled(self):
        card = self.card()
        self.assertNotIn('card.width) * zoom', card)
        self.assertNotIn('.frame(width: CGFloat(card.width)', card, 'laid out at the usual width (lane board-card-grip)')
        self.assertIn('.frame(width: CGFloat(StudyBoards.cardBase), alignment: .leading)', card)
        self.assertIn('.scaleEffect(zoom * CGFloat(StudyBoards.cardScale(card.width)))', card)
        self.assertIn('DragGesture(coordinateSpace: .global)', card, 'a drag in the view\'s points, not the scaled card\'s')

    def test_a_cards_type_has_fixed_sizes(self):
        card = self.card()
        for dynamic in ('.font(.caption', '.font(.callout', '.font(.reading(', '.font(.body'):
            self.assertNotIn(dynamic, card, 'text that follows the text size changes the card\'s shape')
        self.assertIn('fixedSize: CardType.body', card)

    def test_arrows_scale_the_measured_card_by_the_zoom(self):
        board = (SOURCES / 'Views/StudyBoardViews.swift').read_text()
        self.assertIn('let fromSize = cardScreenSize(shown(from))', board)
        self.assertIn('let toSize = cardScreenSize(shown(to))', board)
        size = board.split('private func cardScreenSize(', 1)[1].split('\n    }', 1)[0]
        self.assertIn('zoom * CGFloat(StudyBoards.cardScale(card.width))', size)


class BoardCardGripSourceTests(unittest.TestCase):
    """Lane board-card-grip (the author, 2026-12-07): "let me size it and it stays that way"; a corner grip scales
    a card like a photo, kept in `width`."""

    def board(self):
        return (SOURCES / 'Views/StudyBoardViews.swift').read_text()

    def test_the_grip_is_beside_the_card_never_scaled_inside_it(self):
        board = self.board()
        card = board.split('private func boardCardView(', 1)[1].split('// MARK: - Writing on the board', 1)[0]
        self.assertNotIn('cardGrip', card)
        self.assertNotIn('ZoneKnob', card)
        grip = board.split('private func cardGrip(', 1)[1].split('private func finishCardSize(', 1)[0]
        self.assertIn('@GestureState private var gripDrag', board)
        self.assertIn('.updating($gripDrag)', grip, 'a cancelled drag leaves no preview and writes nothing')
        self.assertIn('DragGesture(minimumDistance: 3, coordinateSpace: .global)', grip)
        self.assertIn('.highPriorityGesture(', grip)

    def test_grips_only_where_the_card_takes_touches(self):
        board = self.board()
        shows = board.split('private func gripsShow(', 1)[1].split('\n    }', 1)[0]
        # Lane board-finger-cards: under Book notes the grips show too once fingers scroll (a finger sizes the card
        # through the canvas's card recognizer); where fingers draw they stay hidden.
        for rule in ('!Device.isPhone', '!settingUpZones', 'connectingFromCardID == nil', '(!hosted || inZone || !fingerInks)'):
            self.assertIn(rule, shows)
        canvas = board.split('private func canvasView(', 1)[1].split('static func boundaryPoint', 1)[0]
        self.assertIn('let gripsAllowed = gripsShow(hosted: hosted, inZone: inZone, fingerInks: fingerInks)', canvas)
        self.assertIn('if gripsAllowed, let stored = cardMap[card.id], gripShows(stored, geo.size) {', canvas)
        self.assertEqual(canvas.count('cardGrip('), 1)

    def test_a_grip_is_drawn_right_after_its_own_card(self):
        canvas = self.board().split('private func canvasView(', 1)[1].split('static func boundaryPoint', 1)[0]
        cards = canvas.split('ForEach(cards.map(shown)', 1)[1].split('// Live curved arrows layer', 1)[0]
        self.assertLess(cards.index('boardCardView(card, on: board)'), cards.index('cardGrip(stored, on: board)'),
                        'a card drawn later covers an earlier card\'s grip, for touches and drawing')

    def test_a_size_is_written_once_and_only_when_it_changed(self):
        finish = self.board().split('private func finishCardSize(', 1)[1].split('\n    }\n', 1)[0]
        self.assertIn('guard to.width != card.width || to.height != card.height || to.x != card.x else { return }', finish)
        model = (SOURCES / 'Model/StudyBoard.swift').read_text()
        resize = model.split('func resizeStudyBoardCard(', 1)[1].split('func moveStudyBoardCard(', 1)[0]
        self.assertEqual(resize.count('updateStudyBoard('), 1)
        self.assertIn('guard allCards[idx].width != width else { return }', resize)
        self.assertNotIn('.x =', resize, 'sized about its centre: zones carry the cards whose centre they hold')
        self.assertNotIn('.y =', resize)

    def test_the_drawn_size_is_held_in_range(self):
        model = (SOURCES / 'Model/StudyBoard.swift').read_text()
        scale = model.split('static func cardScale(', 1)[1].split('\n    }', 1)[0]
        self.assertIn('width.isFinite', scale)
        self.assertIn('cardWidths.lowerBound', scale)

    def test_claude_can_size_a_card(self):
        ops = (SOURCES / 'Model/ClaudeOps+StudyBoards.swift').read_text()
        self.assertIn('"resizeStudyBoardCard",', ops.split('static let studyBoardOpNames', 1)[1].split(']', 1)[0])
        self.assertIn('resizeStudyBoardCard', (SOURCES.parent.parent / 'server/mcp.py').read_text())
        self.assertIn('resizeStudyBoardCard', (SOURCES.parent.parent / 'docs/claude-ops.md').read_text())


class SQLiteCloseOnceSourceTests(unittest.TestCase):
    """A SQLite handle is closed once. A second sqlite3_close on a freed handle can land on a connection another
    thread opened at the same address (SwiftData's), and SQLite aborts the app: the own-books index closed its
    handle by hand before the rename and again in its defer (the gate's xctest crashes of 2026-12-07)."""

    def test_no_function_closes_a_handle_its_defer_closes(self):
        import re
        found = []
        for path in sorted(SOURCES.rglob('*.swift')):
            text = path.read_text()
            for m in re.finditer(r'defer \{ *sqlite3_close(?:_v2)?\((\w+)\) *\}', text):
                rest = text[m.end():]
                end = re.search(r'\n    (?:@\w+ )*(?:(?:static|private|fileprivate|public|internal|final|override|nonisolated) )*func ', rest)
                body = rest[:end.start()] if end else rest
                if re.search(r'sqlite3_close(?:_v2)?\(%s\)' % re.escape(m.group(1)), body):
                    found.append(f"{path.relative_to(SOURCES)}:{text[:m.start()].count(chr(10)) + 1}")
        self.assertEqual(found, [], 'a handle closed by its defer is closed again later in the same function')


class BoardAddVersesSourceTests(unittest.TestCase):
    """Lane board-add-verses (the author, 2026-12-07: "adding verses SUCKS SO HARD"): the board's Pin field reads typed
    verses, and cards land where he last tapped the board (the landing point)."""

    def board(self):
        return (SOURCES / 'Views/StudyBoardViews.swift').read_text()

    def body(self, code, head):
        return TrialCountersSourceTests.body(code, head)

    def test_a_tap_keeps_its_one_meaning(self):
        # E1: the landing point is set beside writeAt, never instead of it, and only where the zone is Book notes.
        touched = self.board().split('private func zoneTouched(', 1)[1].split('private func follow(', 1)[0]
        self.assertEqual(touched.count('writeAt('), 3, 'the finger tap, the ink tap and the stroke kept: each still moves the writing')
        self.assertEqual(touched.count('landingTapped('), 2, 'a finger tap and a short ink tap on Book notes')
        for branch in touched.split('landingTapped(')[1:]:
            self.assertIn('writeAt(', branch.split('\n        }', 1)[0], 'the tap still moves the writing to Book notes')
        self.assertEqual(len(re.findall(r'zone == nil \{ landingTapped\(', touched)), 2, 'never from a tap on a zone')
        canvas = self.board().split('private func canvasView(', 1)[1].split('static func boundaryPoint', 1)[0]
        tap = canvas.split('SpatialTapGesture()', 1)[1].split('MagnificationGesture', 1)[0]
        self.assertIn('if settingUpZones', tap)
        self.assertIn('connectingFromCardID == nil', tap, 'never in Connect')
        self.assertIn('boardClicked(', tap)
        # Lane board-text-boxes: a click on open board means one thing: a double click a text card, then the end of
        # typing, then letting go of a card, and only then the landing point.
        clicked = self.body(self.board(), 'private func boardClicked(')
        order = [clicked.index(x) for x in ('clickedAgain(', 'typing.cardID != nil', 'selectedCardID != nil', 'landingTapped(')]
        self.assertEqual(order, sorted(order))

    def test_a_selected_cards_keys_reach_it(self):
        # Found by hand on the Mac, 2026-12-15: its Delete key sends U+007F, not SwiftUI's .delete; and a focus asked for in
        # the turn that selects a card is dropped, so only the catcher asks, once it can take the keys.
        board = self.board()
        catcher = board.split('private func cardKeyCatcher(', 1)[1].split('// MARK', 1)[0].split('private func ', 1)[0]
        self.assertIn('KeyEquivalent("\\u{7F}")', catcher)
        self.assertIn('Task { @MainActor in cardKeys = true }', catcher)
        self.assertEqual(board.count('cardKeys = true'), 2)

    def test_a_new_board_starts_with_no_book(self):
        # Branch review, 2026-12-15: a board's book can't be taken off again, so none is guessed from the page he's on.
        board = self.board()
        new = board.split('newBoardTitle = ""', 1)[1].split('showingNewBoard = true', 1)[0]
        self.assertIn('newBoardBook = ""', new)
        self.assertNotIn('model.location', new)
        self.assertIn('if !bookPicked { newBoardBook = StudyBoards.bookNamed(newBoardTitle)', board)

    def test_the_landing_point_ends_with_the_board_and_is_never_stored(self):
        # E2: it ends when the board closes or changes, belongs to one board, and lives only in the view's model.
        board = self.board()
        self.assertGreaterEqual(board.count('model.boardLanding = nil'), 3, 'onDisappear, the picker, a change of board')
        disappear = board.split('.onDisappear {', 1)[1].split('\n            }', 1)[0]
        self.assertIn('model.boardLanding = nil', disappear)
        changed = board.split('.onChange(of: currentBoard?.uid)', 1)[1].split('\n            }', 1)[0]
        self.assertIn('model.boardLanding = nil', changed)
        for f in SOURCES.rglob('*.swift'):
            text = f.read_text()
            for line in text.splitlines():
                if 'boardLanding' in line:
                    for store in ('@AppStorage', '@SceneStorage', 'defaults.set', 'UserDefaults'):
                        self.assertNotIn(store, line, f'{f.name}: the landing point is view state only')
        tools = (SOURCES / 'iOS/CanvasTools.swift').read_text()
        tapped = tools.split('@objc private func pageTapped(', 1)[1].split('\n    }\n', 1)[0]
        self.assertEqual(tapped.count('boardTapped?('), 1)
        last = tapped.rsplit('} else if', 1)[1]
        self.assertIn('boardTapped?(', last, 'only in the last branch: a tap that meant nothing else')
        self.assertIn('!hasSelection', last, 'not a tap that only lets go of a lasso selection')
        self.assertEqual(board.count('tapped: {'), 1, 'only Book notes\' host passes the tap on')
        host = board.split('private func boxHost(', 1)[1].split('// MARK:', 1)[0]
        self.assertIn('seeThrough: true', host.split('tapped: {', 1)[0].rsplit('return BoardBoxHost(', 1)[1])
        self.assertIn('boardTapped', (SOURCES / 'App/DrawingController.swift').read_text())
        self.assertIn('controller.boardTapped = host.tapped', (SOURCES / 'Views/DrawingSheet.swift').read_text())

    def test_the_counters_count_where_the_use_completes(self):
        # E3: a typed Return counts once its cards are written; a card at the landing point once it is placed there.
        pin = (SOURCES / 'App/BoardPin.swift').read_text()
        typed = self.body(pin, 'func pinTyped(')
        self.assertLess(typed.index('actions.pinTyped('), typed.index('guard let batch'))
        self.assertLess(typed.index('guard let batch'), typed.index('FeatureUse.count(.boardPinTyped)'))
        landed = self.body(pin, 'func landed(')
        self.assertLess(landed.index('boardLanding?.last ='), landed.index('FeatureUse.count(.boardPlacedAtTap)'))

    def test_the_verse_one_fallback_is_gone(self):
        pin = (SOURCES / 'App/BoardPin.swift').read_text()
        self.assertNotIn('selection?.start ?? 1', pin)
        self.assertNotIn('guard !fromBar else { return nil }', pin)
        board = self.board()
        self.assertNotIn('currentPassageLabel', board)
        self.assertNotIn('% 4) * 260', board, 'Add Note Card: the landing point, else the middle of the view')
        self.assertIn('StudyBoards.noteSpot(', board)

    def test_one_return_writes_one_row(self):
        model = (SOURCES / 'Model/BoardZonesPin.swift').read_text()
        many = self.body(model, 'func addStudyBoardCards(')
        self.assertEqual(many.count('updateStudyBoard('), 1)
        batch = self.body(model, 'func pinPassages(')
        self.assertNotIn('addStudyBoardCard(', batch, 'no write per card')
        self.assertNotIn('addBoardZone(', batch, 'zone leaves inserted unsaved, then one write')
        self.assertLess(batch.index('maxCardsPerBoard'), batch.index('addStudyBoardCards('), 'the cap first')
        caps = (SOURCES / 'Model/StudyBoard.swift').read_text()
        self.assertIn('|| liveCards <= baseLiveCards', caps)
        self.assertIn('|| liveArrows <= baseLiveArrows', caps)

    def test_the_box_keys_stand_aside_while_the_field_has_focus(self):
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        keys = sheet.split('var keysHere: Bool {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('model.boardFieldFocused', keys)
        self.assertIn('model.boardFieldFocused', self.board())

    def test_claude_has_no_landing_point(self):
        for f in SOURCES.glob('Model/ClaudeOps*.swift'):
            text = f.read_text()
            for name in ('boardLanding', 'boardViewCentre', 'placing(for:'):
                self.assertNotIn(name, text, f'{f.name}: Claude keeps place: "chapter"')
        ops = (SOURCES / 'Model/ClaudeOps+StudyBoards.swift').read_text()
        self.assertNotIn('never a zone made', ops)

    def test_the_problem_line_takes_no_layout(self):
        board = self.board()
        line = board.split('studyBoard.pinProblem', 1)[0].rsplit('.overlay(', 1)[1]
        self.assertIn('.allowsHitTesting(false)', board.split('studyBoard.pinProblem', 1)[1][:400] + line)
        self.assertIn('accessibilityLabel("Type verses to pin")', board)
        self.assertIn('pinWidth < 600', board, 'its own row below 600 points of the board\'s outer width')


    # Branch review (2026-12-10), the three confirmed findings.
    def test_going_back_to_writing_lets_go_of_the_pin_field(self):
        # 1: a stroke, a tap on the board or the Pen turned on puts the field's keyboard away, so the box's keys
        # (lasso Delete, Undo, Cut, Paste) work on the ink again.
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        stroke = self.body(sheet, 'private func strokeHappened(')
        self.assertIn('if model.boardFieldFocused { model.boardFieldAway += 1 }', stroke)
        self.assertIn('var boardFieldAway = 0', (SOURCES / 'App/AppModel.swift').read_text())
        board = self.board()
        away = board.split('.onChange(of: model.boardFieldAway)', 1)[1].split('\n', 1)[0]
        self.assertIn('pinFocused = false', away)
        self.assertIn('pinFocused = false', self.body(board, 'private func writeAt('))
        self.assertIn('pinFocused = false', self.body(board, 'private func landingTapped('))
        pen = self.body(board, 'private func penButton(')
        turning_on = pen.split('} else {', 1)[1].split('} label:', 1)[0]
        self.assertIn('pinFocused = false', turning_on, 'the Pen turned on')

    def test_the_landing_point_ends_only_when_its_cross_leaves_the_view(self):
        # 2: decided by the pure StudyBoards.landingLeavesView (BoardAddVersesTests), from the pan and zoom before
        # the change and after it.
        board = self.board()
        centre = self.body(board, 'private func noteViewCentre(')
        self.assertIn('StudyBoards.landingLeavesView(', centre)
        self.assertNotIn('.contains(onScreen)', centre, 'not merely out of view: it may be below after a cascade')
        self.assertIn('.onChange(of: BoardView(pan: pan, zoom: zoom)) { old, _ in', board)

    def test_every_toolbar_button_stays_whole(self):
        # 3: never drop or bury a tool. One row with the field when it all fits, else the field on its own row and
        # the buttons wrapping: no horizontal scroll to hide Connect, Set Up Zones or the Pen behind.
        toolbar = self.body(self.board(), 'private func toolbar(for board: StudyBoard)')
        self.assertIn('ViewThatFits(in: .horizontal)', toolbar)
        self.assertIn('FlowLayout(', toolbar)
        self.assertNotIn('ScrollView(.horizontal', toolbar)
        self.assertIn('Device.isPhone || pinWidth < 600', toolbar, 'the iPhone and a narrow board: the field on its own row')

    # Re-check of 0a63f5ea (2026-12-10).
    def test_a_lasso_and_a_first_stroke_elsewhere_let_go_of_the_pin_field(self):
        # 1: an iPad lasso sets controller.selected without a change; the box watches it too.
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        watcher = self.body(sheet, 'private var strokeWatcher: some View')
        self.assertIn('.onChange(of: controller.selected)', watcher)
        selected = watcher.split('.onChange(of: controller.selected)', 1)[1].split('\n', 1)[0]
        self.assertIn('model.boardFieldFocused', selected)
        self.assertIn('model.boardFieldAway += 1', selected)
        # 2: a first stroke kept in another zone skips writeAt, so it drops the field's focus itself.
        touched = self.board().split('private func zoneTouched(', 1)[1].split('private func boardFingerPan(', 1)[0]
        kept = touched.split('guard StudyBoards.isInk(stroke, zoom: zoom) else {', 1)[1].split('}', 1)[1].split('model.writeOnBoard(board, zone: ink.zone, firstStroke: stroke)', 1)[0]
        self.assertIn('pinFocused = false', kept, 'ink kept in another zone')

    def test_the_landing_point_compares_against_the_view_it_last_saw(self):
        # 3: 100% sets zoom and pan together; one handler on both, from the view before the change.
        board = self.board()
        self.assertIn('.onChange(of: BoardView(pan: pan, zoom: zoom)) { old, _ in', board)
        self.assertNotIn('.onChange(of: pan) { old, _ in', board)
        self.assertNotIn('.onChange(of: zoom) { old, _ in', board)

    def test_a_mode_line_never_moves_the_toolbar(self):
        # 4: the orange line of Connect and Set Up Zones is out of what ViewThatFits measures and the wrapping rows:
        # a no-layout overlay like the problem line.
        board = self.board()
        buttons = self.body(board, 'private func toolbarButtons(')
        for words in ('Tap where the arrow starts', 'Setting up zones', 'Now tap where it ends'):
            self.assertNotIn(words, buttons)
        toolbar = self.body(board, 'private func toolbar(for board: StudyBoard)')
        self.assertIn('.overlay(alignment: .bottomTrailing) { modeLine }', toolbar)
        mode = self.body(board, 'private var modeLine: some View')
        self.assertIn('Setting up zones', mode)
        self.assertIn('.frame(height: 0, alignment: .top)', mode)
        self.assertIn('.allowsHitTesting(false)', mode)
        self.assertIn('studyBoard.settingUpZones', mode)


class BoardFingerCardsSourceTests(unittest.TestCase):
    """Lane board-finger-cards (the author, 2026-12-10, "y1 yes"; decision 265): with the Pen on, a finger moves and sizes
    Study Board cards on the iPad while the Pencil keeps writing everywhere. Finger and Pencil are told apart in a
    recognizer, never in a hit test (the N1 incident), and the card path never touches ink."""

    def body(self, code, head):
        return TrialCountersSourceTests.body(code, head)

    def pencil(self):
        return (SOURCES / 'iOS/PencilCanvas.swift').read_text()

    def board(self):
        return (SOURCES / 'Views/StudyBoardViews.swift').read_text()

    def install(self):
        return self.body(self.pencil(), 'func installBoardCards(')

    def test_the_card_recognizer_takes_fingers_only(self):
        code = self.pencil()
        self.assertIn('final class BoardCardGesture: UIGestureRecognizer', code)
        install = self.install()
        setup = install.split('let card = BoardCardGesture(', 1)[1].split('canvas.addGestureRecognizer(card)', 1)[0]
        self.assertIn('card.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]', setup)
        self.assertNotIn('.pencil', setup, 'the Pencil never reaches the card recognizer: it writes over cards as before')
        gesture = self.body(code, 'final class BoardCardGesture: UIGestureRecognizer')
        self.assertIn('override func canPrevent(', gesture, 'it never prevents PencilKit\'s drawing')

    def test_the_wait_chain(self):
        install = self.install()
        self.assertIn('canvas.panGestureRecognizer.require(toFail: card)', install, 'the scroll waits only on a card')
        self.assertIn('extras.pageTapRecognizer.require(toFail: card)', install, 'a card move never also sets the landing point')
        self.assertIn('card.require(toFail: fingers)', install, 'a chosen text box or lasso selection wins')

    def test_it_is_installed_only_on_a_boards_box(self):
        code = self.pencil()
        make = self.body(code, 'func makeUIView(context: Context) -> Host')
        self.assertNotIn('BoardCardGesture(', make)
        update = self.body(code, 'func updateUIView(_ host: Host, context: Context)')
        self.assertIn('installBoardCards(', update.split('controller.boardFit != nil', 1)[1][:400])

    def test_it_is_on_only_where_fingers_scroll_under_book_notes(self):
        update = self.body(self.pencil(), 'func updateUIView(_ host: Host, context: Context)')
        line = [l for l in update.splitlines() if 'let cardsWanted =' in l]
        self.assertEqual(len(line), 1)
        for term in ('seeThrough', 'controller.boardFit != nil', 'PadPenGestures.fingersScroll(policy: policy)'):
            self.assertIn(term, line[0])
        self.assertIn('if card.isEnabled != cardsWanted', update, 'a real toggle cancels a drag: only on a change')

    def test_never_during_a_stroke_and_cancelled_when_the_pencil_writes(self):
        code = self.pencil()
        should = self.body(code, 'func gestureRecognizerShouldBegin(')
        branch = should.split('if gesture === boardCardRecognizer {', 1)[1].split('}', 1)[0]
        self.assertIn('!strokeUnderWay', branch)
        self.assertIn('controller.boardCardDragged != nil', branch)
        began = self.body(code, 'func canvasViewDidBeginUsingTool(')
        self.assertIn('cancelCard()', began)
        gesture = self.body(code, 'final class BoardCardGesture: UIGestureRecognizer')
        self.assertIn('override func reset()', gesture, 'a drag that never ended puts its card back')

    def test_the_pencil_clock_cannot_be_prevented_and_notes_the_lift(self):
        code = self.pencil()
        clock = self.body(code, 'final class PencilClock: UIGestureRecognizer')
        self.assertIn('override func canPrevent(_ preventedGestureRecognizer: UIGestureRecognizer) -> Bool { false }', clock)
        self.assertIn('override func canBePrevented(by preventingGestureRecognizer: UIGestureRecognizer) -> Bool { false }', clock)
        for phase in ('touchesBegan', 'touchesMoved', 'touchesEnded', 'touchesCancelled'):
            self.assertIn('stamp(', clock.split(f'override func {phase}(', 1)[1].split('override func', 1)[0], phase)
        self.assertNotIn('state = .began', clock, 'it never begins')
        install = self.install()
        self.assertIn('[NSNumber(value: UITouch.TouchType.pencil.rawValue)]', install.split('PencilClock(', 1)[1].split('addGestureRecognizer', 1)[0])
        self.assertIn('controller.cancelHeldCard()', install, 'its touch-down cancels a held card on both paths')
        self.assertIn('UIHoverGestureRecognizer', install)
        controller = (SOURCES / 'App/DrawingController.swift').read_text()
        cancel = self.body(controller, 'func cancelHeldCard(')
        self.assertIn('boardCardCancel?()', cancel)
        self.assertIn('cardGestureCancel?()', cancel)

    def test_path_b_reads_the_pencil_the_count_and_the_radius(self):
        writing = (SOURCES / 'Views/StudyBoardWriting.swift').read_text()
        send = self.body(writing, 'private func send(')
        for read in ('t.majorRadius', 'pencilDown:', 'fingers:', 'token:'):
            self.assertIn(read, send)
        self.assertIn('event.allTouches', send)
        reset = self.body(writing, 'override func reset()')
        self.assertIn('send(.cancelled', reset, 'a touch the catcher loses still ends: its ink kept, its card put back')

    def test_no_hit_test_reads_a_touchs_type(self):
        files = list((SOURCES / 'iOS').glob('*.swift')) + [SOURCES / 'Views/StudyBoardWriting.swift']
        for f in files:
            code = f.read_text()
            for head in ('func point(inside', 'func hitTest('):
                start = 0
                while (at := code.find(head, start)) != -1:
                    # The function's braces matched from its first `{` (one-line bodies included).
                    o = code.index('{', at)
                    depth, k = 0, o
                    while True:
                        depth += {'{': 1, '}': -1}.get(code[k], 0)
                        if depth == 0:
                            break
                        k += 1
                    self.assertNotIn('.type', code[o:k], f'{f.name}: a hit test can\'t tell the Pencil from a finger (N1)')
                    start = at + len(head)

    def test_the_card_path_never_touches_ink(self):
        board = self.board()
        for head in ('private func fingerOnCard(', 'private func finishCardMove(', 'private func cardTouch(', 'private func cardsOnScreen('):
            body = self.body(board, head)
            for ink in ('writeAt(', 'writeOnBoard(', 'setDrawing', 'addStrokes', 'surface', 'firstInk'):
                self.assertNotIn(ink, body, f'{head} {ink}')

    def test_one_move_write_and_it_skips_a_tiny_move(self):
        board = self.board()
        self.assertEqual(len(re.findall(r'\bmoveStudyBoardCard\(', board)), 1, 'one move write (removeStudyBoardCard aside)')
        move = self.body(board, 'private func finishCardMove(')
        self.assertIn('moveStudyBoardCard(', move)
        self.assertIn('BoardCardTouch.moved(', move, 'the 0.5-unit rule, before rounding')
        self.assertIn('boardError = error.localizedDescription', move, 'failures said, never a silent try?')
        card = board.split('private func boardCardView(', 1)[1].split('// MARK: - Writing on the board', 1)[0]
        self.assertIn('finishCardMove(', card, 'the Pen-off drag writes through the same function')
        self.assertNotIn('try? model.actions.moveStudyBoardCard', board)
        finger = self.body(board, 'private func fingerOnCard(')
        self.assertIn('finishCardMove(', finger)
        self.assertIn('finishCardSize(', finger)
        self.assertIn('FeatureUse.count(.boardCardMovedPenOn)', finger)
        self.assertIn('lastPencilAt', finger, 'a lift after the Pencil touched writes nothing')

    def test_only_book_notes_hands_the_canvas_its_cards(self):
        board = self.board()
        self.assertEqual(board.count('cardAt: {'), 1)
        host = board.split('private func boxHost(', 1)[1].split('// MARK:', 1)[0]
        book = host.rsplit('return BoardBoxHost(', 1)[1]
        self.assertIn('seeThrough: true', book)
        self.assertIn('cardAt: {', book)
        self.assertIn('cardDragged: {', book)
        sheet = (SOURCES / 'Views/DrawingSheet.swift').read_text()
        self.assertIn('controller.boardCardAt = host.cardAt', sheet)
        self.assertIn('controller.boardCardDragged = host.cardDragged', sheet)
        gone = sheet.split('.onDisappear { controller.boardPanBy = nil', 1)[1].split('\n', 1)[0]
        self.assertIn('controller.boardCardAt = nil', gone)

    def test_one_rule_and_one_finger_rule(self):
        pad = (SOURCES / 'iOS/PenGesturesPad.swift').read_text()
        self.assertIn('static func fingersScroll(policy: PKCanvasViewDrawingPolicy) -> Bool', pad)
        code = self.pencil()
        should = self.body(code, 'func gestureRecognizerShouldBegin(')
        self.assertIn('PadPenGestures.fingersScroll(policy: canvas.drawingPolicy)', should)
        self.assertNotIn('UIPencilInteraction.prefersPencilOnlyDrawing', should)
        board = self.board()
        inks = board.split('private var fingerInks: Bool {', 1)[1].split('\n    }', 1)[0]
        self.assertIn('!PadPenGestures.fingersScroll(policy:', inks)
        self.assertIn('BoardCardTouch.mayTake(', self.body(code, 'final class BoardCardGesture: UIGestureRecognizer'))
        self.assertIn('BoardCardTouch.mayTake(', board.split('private func zoneTouched(', 1)[1].split('private func follow(', 1)[0])
        self.assertIn('BoardCardTouch.hit(', self.body(board, 'private func cardTouch('))

    def test_the_zone_catchers_route_by_touch(self):
        board = self.board()
        touched = board.split('private func zoneTouched(', 1)[1].split('private func follow(', 1)[0]
        self.assertIn('touchRouter.route(', touched)
        self.assertNotIn('movedThisTouch', board, 'one ink owner by token, not one flag for every catcher')
        self.assertIn('touchRouter.cancelFinger()', board)
        changed = board.split('.onChange(of: model.drawing?.id) { _, _ in', 1)[1].split('\n        }', 1)[0]
        self.assertIn('clearCardPreviews()', changed, 'no stuck preview when the writing moves or the box closes')



class BoardFingerCardsReviewSourceTests(unittest.TestCase):
    """Lane board-finger-cards, branch review 2026-12-10: three findings. (1) A palm first, then the Pencil on the same
    zone's catcher dropped the whole stroke (the catcher heard one touch only). (2) The hover guard worked only over Book
    notes' canvas (hover is hit-tested), so with the tip over a catcher a palm could take a card. (3) A card dragged under
    Book notes snapped back when the finger passed over a text box, photo, verse card, tape, lasso box or loop."""

    def writing(self):
        return (SOURCES / 'Views/StudyBoardWriting.swift').read_text()

    def pencil(self):
        return (SOURCES / 'iOS/PencilCanvas.swift').read_text()

    def board(self):
        return (SOURCES / 'Views/StudyBoardViews.swift').read_text()

    def body(self, code, head):
        return TrialCountersSourceTests.body(code, head)

    def test_the_catcher_hears_several_touches_and_follows_the_pencil(self):
        catcher = self.body(self.writing(), 'final class Catcher: UIView')
        self.assertIn('isMultipleTouchEnabled = true', catcher, 'a palm resting first must not keep the Pencil off the catcher')
        self.assertNotIn('isMultipleTouchEnabled = false', catcher)
        stroke = self.body(self.writing(), 'final class Stroke: UIGestureRecognizer')
        self.assertIn('requiresExclusiveTouchType = false', stroke,
                      'UIKit must hand the Pencil over while a palm rests: by default a recognizer hears only its first touch\'s type')
        began = self.body(stroke, 'override func touchesBegan(')
        self.assertIn('followed.began(', began, 'the catcher decides by CatcherTouches (Model, unit-tested)')
        self.assertNotIn('guard tracking == nil, let t = touches.first', stroke)
        self.assertIn('followed.moved(', self.body(stroke, 'override func touchesMoved('))
        self.assertIn('followed.ended(', self.body(stroke, 'override func touchesEnded('))
        self.assertIn('followed.ended(', self.body(stroke, 'override func touchesCancelled('))
        self.assertIn('followed.reset()', self.body(self.writing().split('final class Stroke', 1)[1], 'override func reset('))

    def test_hover_is_heard_over_every_catcher_and_read_as_one(self):
        catcher = self.body(self.writing(), 'final class Catcher: UIView')
        self.assertIn('UIHoverGestureRecognizer(', catcher, 'each catcher hears the Pencil hovering over it')
        self.assertIn('UITouch.TouchType.pencil.rawValue', catcher)
        self.assertIn('BoardPencilHover.shared.catcher(', self.writing())
        self.assertIn('BoardPencilHover.shared.canvas(ObjectIdentifier(', self.pencil(), 'each canvas keeps its own flag')
        self.assertIn('hovering: BoardPencilHover.shared.anywhere', self.pencil(), 'Book notes\' card recognizer reads hover anywhere')
        self.assertIn('hovering: BoardPencilHover.shared.anywhere', self.board(), 'the catchers\' cards read hover anywhere')
        for code in (self.pencil(), self.board()):
            self.assertNotIn('.pencilHovering', code, 'no guard reads the canvas-only flag')

    def test_a_view_that_leaves_its_window_takes_its_hover_with_it(self):
        # UIKit may never send the end of a hover to a view that's gone: a flag left on would keep every finger off every
        # card until the Pencil next hovered.
        canvas = self.body(self.pencil(), 'final class QuietCanvas: PKCanvasView')
        catcher = self.body(self.writing(), 'final class Catcher: UIView')
        for view, call in ((canvas, 'BoardPencilHover.shared.canvas('), (catcher, 'BoardPencilHover.shared.catcher(')):
            self.assertIn('override func willMove(toWindow newWindow: UIWindow?)', view)
            leaves = self.body(view + '\n', 'override func willMove(toWindow newWindow: UIWindow?)')
            self.assertIn('super.willMove(toWindow: newWindow)', leaves)
            self.assertIn('if newWindow == nil { ' + call + 'ObjectIdentifier(self).hashValue, false) }', leaves)

    def test_the_object_on_top_counts_only_at_touch_down(self):
        gesture = self.body(self.pencil(), 'final class BoardCardGesture: UIGestureRecognizer')
        self.assertIn('private func allowed(_ t: UITouch, _ event: UIEvent, down: Bool)', gesture)
        self.assertIn('objectOnTop: c.objectOnTop, down: down', gesture)
        self.assertIn('allowed(t, event, down: true)', self.body(gesture, 'override func touchesBegan('))
        self.assertIn('allowed(t, event, down: false)', self.body(gesture, 'override func touchesMoved('))

    def test_a_watcher_for_the_pencil_hears_only_the_pencil(self):
        # A recognizer that took a resting palm first would not be handed the Pencil (requiresExclusiveTouchType's default).
        code = self.pencil()
        self.assertIn('allowedTouchTypes = [NSNumber(value: UITouch.TouchType.pencil.rawValue)]', self.body(code, 'final class PencilWatcher: UIGestureRecognizer'))

    def test_a_fingers_stroke_the_pencil_took_over_is_set_aside_never_moving_the_writing(self):
        board = self.board()
        touched = board.split('private func zoneTouched(', 1)[1].split('private func boardFingerPan(', 1)[0]
        aside = self.body(touched, 'func setInkAside()')
        self.assertIn('model.boardStrokesAside.append(', aside)
        self.assertIn('StudyBoards.isInk(', aside, 'a resting palm is dropped')
        for moves in ('writeAt(', 'writeOnBoard(', 'landingTapped(', 'keepBoardStrokesAside', 'keepFirstBoardStroke'):
            self.assertNotIn(moves, aside, 'the Pencil is down: nothing moves the writing, nothing is saved')
        self.assertIn('case .setInkAside: setInkAside()', touched)
        self.assertIn('StudyBoards.isInk(', self.body(touched, 'func inkEnded(lost: Bool)'), 'one rule for what a stroke is')
        # Kept when the Pencil lifts (on a catcher, or on the canvas by its clock), and on every way the board closes.
        self.assertIn('if !t.pencilDown { model.keepBoardStrokesAside() }', touched)
        self.assertIn('pencilLifted: { model.keepBoardStrokesAside() }', board)
        self.assertEqual(board.count('pencilLifted: { model.keepBoardStrokesAside() }'), 2, 'a zone and Book notes')
        self.assertIn('controller.boardPencilLifted = host.pencilLifted', (SOURCES / 'Views/DrawingSheet.swift').read_text())
        self.assertIn('boardPencilLifted?()', self.pencil())
        self.assertIn('keepBoardStrokesAside()', self.body(board, 'private func leaveWriting('))
        self.assertIn('if phase != .active { model.keepBoardStrokesAside() }', board)
        self.assertIn('keepBoardStrokesAside()', board.split('.onChange(of: model.drawing?.id) { _, _ in', 1)[1].split('}', 1)[0])
        gone = board.split('.onDisappear {', 1)[1].split('model.boardOnScreen = nil', 1)[0]
        self.assertIn('keepBoardStrokesAside()', gone)
        writing = (SOURCES / 'Model/BoardWriting.swift').read_text()
        for head in ('func writeOnBoard(', 'func saveAndCloseOpenBox(', 'func leaveBoardWriting('):
            self.assertIn('keepBoardStrokesAside()', self.body(writing, head), head)
        # And drawn meanwhile.
        self.assertIn('model.boardStrokesAside', self.body(board, 'private func boxHost('))

    def test_a_finished_pan_never_leaves_the_board_moving(self):
        pan = self.body(self.board(), 'private func boardFingerPan(')
        self.assertIn('if ended { dragPan = .zero }', pan, 'a pan opened in a zone may close once Book notes is written in')


class GateCausesSourceTests(unittest.TestCase):
    """Lane gate-causes: the mended causes of the gate's false failures, kept mended."""
    UI = SOURCES.parent / 'UITests'

    def ui(self, name):
        return (self.UI / (name + '.swift')).read_text()

    def test_every_class_the_gate_runs_lets_the_keyboard_notice_pass(self):
        # A new simulator's first key brings "... Keyboard Detected", and XCUITest's own handler fails looking for its
        # Cancel. One helper answers for that notice alone and taps nothing.
        helper = self.ui('KeyboardPrompt')
        self.assertIn('alert.label.contains("Keyboard Detected")', helper)
        code = '\n'.join(line for line in helper.split('\n') if not line.strip().startswith('//'))
        self.assertNotIn('.tap', code)
        self.assertNotIn('return true', code)
        gate = (SOURCES.parent / 'tools/release-gate.sh').read_text()
        run = set(re.findall(r'^\s*add \w+ \w+ (\w+UITests)', gate, re.M))
        self.assertGreater(len(run), 30, "the gate's items are found")
        pressing = 0
        for file in self.UI.glob('*.swift'):
            source = file.read_text()
            if file.name != 'KeyboardPrompt.swift':
                self.assertNotIn('Keyboard Detected")', source, file.name + ': its own copy of the helper')
            if 'typeKey(' in source and run & set(re.findall(r'class (\w+): XCTestCase', source)):
                pressing += 1
                self.assertIn('letKeyboardPromptPass()', source, file.name + ' presses a key in the gate')
        self.assertGreater(pressing, 15)

    def test_the_stack_check_reads_the_installed_app_and_never_forgives_a_wrong_size(self):
        gate = self.ui('ReleaseGate')
        check = swift_member(gate, 'static func checkIPadStack(')
        self.assertLess(check.index('$0 != oneMegabyte'), check.index('Thread.sleep'), 'a wrong size fails before any wait')
        self.assertIn('static let oneMegabyte: UInt64 = 0x100000', gate)
        self.assertIn('within seconds: TimeInterval = 30', check)
        stacks = swift_member(gate, 'private static func appMainStacks()')
        self.assertIn('deviceData()', stacks, "from the device's own data folder, not folders up from the runner")
        self.assertIn('info["CFBundleIdentifier"] as? String == AppIdentity.bundleID', stacks)
        self.assertNotIn('Build/Products', gate, 'never the built product')
        self.assertIn('if isRunning { try checkIPadStack() }', gate)
        self.assertIn('try ReleaseGate.checkIPadStack()', self.ui('ReleaseGateUITests'))

    def test_the_today_test_says_whether_barnes_is_beside_it(self):
        today = self.ui('TodayNavigationUITests')
        self.assertIn('for commentary in ["NO", "YES"]', today)
        self.assertIn('"-columnBroughtIntoTiles", commentary == "YES" ? "NO" : "YES"', today)
        self.assertIn('static let columnsBroughtKey = "columnBroughtIntoTiles"', (SOURCES / 'App/ColumnTabs.swift').read_text())
        self.assertIn('if commentary == "NO", orientation == .landscapeLeft {', today)
        barnes = today.split('if commentary == "YES" {', 1)[1].split('}', 1)[0]
        self.assertIn('XCTAssertTrue(app.descendants(matching: .any)["tab.page:column/barnes"]', barnes)

    def test_the_speed_tests_touch_the_screen_without_xcuitest_reading_the_page(self):
        # Before a touch XCUITest looks for alerts in every app in front, which reads every stroke on the canvas: 4 s
        # before each stroke on the journal's full day, measured as the app's freeze (2026-12-13).
        speed = self.ui('SpeedUITests')
        self.assertEqual(speed.count('"com.apple.springboard"'), 1, 'one way to the screen')
        quiet = swift_member(speed, 'private func quietScreen(')
        self.assertIn('"com.apple.springboard"', quiet)
        self.assertIn('screen.setValue(true, forKey: "doesNotHandleUIInterruptions")', quiet)
        self.assertIn('XCTFail(', quiet)
        self.assertEqual(speed.count('quietScreen().coordinate('), 4)

    def test_the_timing_log_reads_one_clock(self):
        log = (SOURCES / 'Model/TimingLog.swift').read_text()
        self.assertEqual(log.count('systemUptime'), 1)
        clock = swift_member(log, 'private static var uptime: TimeInterval {')
        self.assertRegex(clock, r'(?s)#if DEBUG\n\s*if let clockForTest.*?#endif\n\s*return ProcessInfo')
        self.assertIn('nonisolated static let felt: TimeInterval = 0.05', log)
        debug = log.split('static var clockForTest: TimeInterval?', 1)
        self.assertGreater(debug[0].rindex('#if DEBUG'), debug[0].rindex('#endif'), 'a debug build only')

    def test_reading_handwriting_stops_before_it_looks_for_what_waits(self):
        index = swift_member((SOURCES / 'Model/HandwritingIndex.swift').read_text(), 'func catchUp(')
        last = index.split('places = nextPlaces\n', 1)[1].split('for next in waiting(model) {', 1)[0]
        self.assertIn('guard !Task.isCancelled, !paused else { return }', last)


if __name__ == '__main__':
    unittest.main()
