"""The words docs/glossary.md says not to use don't spread in the app's UI strings.

docs/glossary.md › "Words not to use" lists two names found for one thing (Ink button and Pen,
Memorise and Memorize…). The app still has some of them; this is a ratchet: each word's count in
UI strings (the first string of Text, Label, Button, Toggle, Menu, Section, .help,
.accessibilityLabel, .navigationTitle, alerts) may fall but never rise. A new string uses the
glossary's word instead; when a count falls, lower BASELINE here to the new count.
"""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).parent.parent
SOURCES = ROOT / 'native/WordsOfLife'
UI_STRING = re.compile(r'\b(?:Text|Label|Button|Toggle|Menu|Section|Picker|help|accessibilityLabel|accessibilityHint|'
                       r'navigationTitle|alert|confirmationDialog|LocalizedStringKey)\(\s*"((?:[^"\\]|\\.)*)"')
# Longer names that contain a word not to use but are right (glossary.md says so in the Why cell).
FINE = {'drawing': ['drawing box'], 'Put back': ['Put back as built'], 'Open library': ['README › Open library']}
BASELINE = {'drawing': 7, 'Ink button': 0, 'Finger draws': 0, 'these marks': 0, 'Room to write': 0, 'commentary column': 0, 'Back to the drawing': 0, 'Simple tools': 1, 'Fold the page': 1, 'Flag': 0, 'Put back': 0}  # 2026-10-17, the first count; 'Flag' 0 since lane w1-frontdoor (the open questions' empty line); 'Put back' 0 since lane sermon-passages, 'these marks' 0 since lane Tidy strips; 'drawing' 7 since lane ni-ink (the wide row's "Clear the drawing" button went into its ⋯); 'Room to write' 0 and 'Fold the page' 1 since lane N3 (the facing page retired)


def words_not_to_use():
    text = (ROOT / 'docs/glossary.md').read_text()
    section = text.split('## Words not to use', 1)[1]
    rows = re.findall(r'^\|\s*([^|]+?)\s*\|\s*([^|]+?)\s*\|', section, re.M)
    return [(bad, good) for bad, good in rows if bad not in ("Don't say", '---') and not set(bad) <= set('-')]


def without_comments(source):
    """The Swift source with // and /* */ comments blanked (newlines kept), strings left as they are."""
    out, i, n, quote = [], 0, len(source), None
    while i < n:
        ch = source[i]
        if quote:
            out.append(ch)
            if ch == '\\' and i + 1 < n:
                out.append(source[i + 1])
                i += 2
                continue
            if source.startswith(quote, i):
                out.append(source[i + 1:i + len(quote)])
                i += len(quote)
                quote = None
                continue
            i += 1
            continue
        if source.startswith('"""', i):
            quote = '"""'
            out.append('"""')
            i += 3
            continue
        if ch == '"':
            quote = '"'
        elif source.startswith('//', i):
            end = source.find('\n', i)
            i = n if end == -1 else end
            continue
        elif source.startswith('/*', i):
            depth, j = 1, i + 2  # Swift's block comments nest
            while j < n and depth:
                if source.startswith('/*', j):
                    depth, j = depth + 1, j + 2
                elif source.startswith('*/', j):
                    depth, j = depth - 1, j + 2
                else:
                    j += 1
            out.append(''.join(c for c in source[i:j] if c == '\n'))
            i = j
            continue
        out.append(ch)
        i += 1
    return ''.join(out)


def ui_strings():
    for path in sorted(SOURCES.rglob('*.swift')):
        code = without_comments(path.read_text(errors='replace'))
        for m in UI_STRING.finditer(code):
            yield f'{path.relative_to(SOURCES)}:{code.count(chr(10), 0, m.start()) + 1}', m.group(1)


def count(bad, strings):
    pattern = re.compile(r'(?<![\w-])' + re.escape(bad) + r'(?![\w-])')
    found = []
    for where, s in strings:
        for fine in FINE.get(bad, []):
            s = s.replace(fine, '')
        if pattern.search(s):
            found.append(where)
    return found


class GlossaryTests(unittest.TestCase):
    def test_the_table_is_read(self):
        rows = dict(words_not_to_use())
        self.assertEqual(rows.get('Memorise'), 'Memorize')
        self.assertGreaterEqual(len(rows), 10)

    def test_counts_dont_rise(self):
        strings = list(ui_strings())
        rising, fallen = [], []
        for bad, good in words_not_to_use():
            found = count(bad, strings)
            allowed = BASELINE.get(bad, 0)
            if len(found) > allowed:
                rising.append(f'"{bad}" in {len(found)} UI strings (was {allowed}); say "{good}": {", ".join(found)}')
            elif len(found) < allowed:
                fallen.append(f'"{bad}": {allowed} -> {len(found)}')
        self.assertEqual(rising, [], 'docs/glossary.md › Words not to use')
        self.assertEqual(fallen, [], 'Fewer than before: lower BASELINE in tests/test_glossary.py to match')

    def test_comments_dont_count_and_calls_can_span_lines(self):
        # Codex's review of 9f1ff60: a commented-out Text counted, a Text( with its string on the
        # next line didn't.
        code = without_comments('// Text("Memorise")\n/* Label("Memorise") */\nlet a = Text(\n    "Finger ink")\nlet b = "// not a comment"'
                                '\n/* outer /* inner */ Text("Memorise") */')
        found = [m.group(1) for m in UI_STRING.finditer(code)]
        self.assertEqual(found, ['Finger ink'])
        self.assertIn('"// not a comment"', code)

    def test_a_new_string_with_a_word_not_to_use_is_caught(self):
        strings = [('A.swift:1', 'Tap the Ink button'), ('B.swift:2', 'Open the drawing box'), ('C.swift:3', 'Memorized')]
        self.assertEqual(count('Ink button', strings), ['A.swift:1'])
        self.assertEqual(count('drawing', strings), [])
        self.assertEqual(count('Memorise', strings), [])


if __name__ == '__main__':
    unittest.main()
