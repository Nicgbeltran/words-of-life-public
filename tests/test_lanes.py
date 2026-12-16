"""Lane pitches stay short and say where they stand (lane lane-checks, docs/lanes/lane-checks.md).

A pitch dated 2026-12-08 or later (the date in its title, as the templates write it), and any
pitch that says its track, has a `Status:` line and a `Track:` line (standard or deep) and is no
longer than its track allows: 40 lines for the half page (docs/lanes/TEMPLATE-standard.md), 100 for
the full pitch (docs/lanes/TEMPLATE.md), counted without blank lines and without the Review
section, which grows with each review. The 163 pitches from before are left as they are.
"""

import datetime
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
LANES = ROOT / 'docs' / 'lanes'
SINCE = datetime.date(2026, 12, 8)
CAPS = {'standard': 40, 'deep': 100}
TEMPLATES = {'TEMPLATE.md': 'deep', 'TEMPLATE-standard.md': 'standard'}
# The pitches whose title has no date, all from before the caps. A new pitch dates its title.
UNDATED = {
    'beside-tabs.md', 'bible-compare-links.md', 'lane1-note-layer.md', 'lane2-pencil-on-bible.md', 'lane3-maps.md',
    'lane4-study-margin.md', 'lane5-make-room.md', 'laneA-facing-page.md', 'n3-build-report.md', 'original-search.md',
    'passage-links.md', 'reverse-interlinear.md', 'w1-studies.md',
}


def dated(text):
    """The date in a pitch's title line, or None."""
    found = re.search(r'\d{4}-\d{2}-\d{2}', text.split('\n', 1)[0])
    try:
        return datetime.date.fromisoformat(found[0]) if found else None
    except ValueError:
        return None


def track(text):
    found = re.search(r'^Track:\s*\**\s*(\w+)', text, re.M)
    return found[1].lower() if found else None


def counted(text):
    """Its lines, without the blank ones and without the Review section."""
    lines, review = 0, False
    for line in text.splitlines():
        if line.startswith('## '):
            review = line.strip().lower() == '## review'
        if line.strip() and not review:
            lines += 1
    return lines


def problems(text):
    """What is wrong with one pitch; nothing for a pitch from before the caps that names no track."""
    when = dated(text)
    if track(text) is None and (when is None or when < SINCE):
        return []
    found = []
    if not re.search(r'^Status:\s*\S', text, re.M):
        found.append('no "Status:" line')
    if track(text) not in CAPS:
        found.append('no "Track: standard" or "Track: deep" line')
    elif counted(text) > CAPS[track(text)]:
        found.append(f'{counted(text)} lines, and a {track(text)} pitch has {CAPS[track(text)]} (blank lines and the Review section not counted): '
                     'cut it, or cut the lane smaller')
    return found


def pitch(track_line='Track: standard', status='Status: **pitch**', date='2026-12-08', body=10, review=0):
    lines = [f'# Lane made-up: a thing (pitch, {date})', '', status, track_line, '', '## Problem', '']
    lines += [f'Line {n}.' for n in range(body)]
    lines += ['', '## Review', ''] + [f'Round {n}.' for n in range(review)]
    return '\n'.join(line for line in lines if line is not None) + '\n'


class PitchRuleTests(unittest.TestCase):
    def test_a_new_pitch_needs_its_status_and_its_track(self):
        self.assertEqual(problems(pitch()), [])
        self.assertEqual(problems(pitch(status=None)), ['no "Status:" line'])
        self.assertEqual(problems(pitch(track_line=None)), ['no "Track: standard" or "Track: deep" line'])
        self.assertEqual(problems(pitch(track_line='Track: quick')), ['no "Track: standard" or "Track: deep" line'])
        self.assertEqual(problems(pitch(track_line='Track: **deep**')), [], 'bold as the template writes it')

    def test_a_standard_pitch_has_40_lines_and_a_deep_one_100(self):
        head = counted(pitch(body=0))
        self.assertEqual(problems(pitch(body=40 - head)), [])
        self.assertIn('41 lines, and a standard pitch has 40', problems(pitch(body=41 - head))[0])
        self.assertEqual(problems(pitch(track_line='Track: deep', body=100 - head)), [])
        self.assertIn('101 lines, and a deep pitch has 100', problems(pitch(track_line='Track: deep', body=101 - head))[0])

    def test_blank_lines_and_the_review_section_are_not_counted(self):
        self.assertEqual(problems(pitch(body=20, review=300)), [], 'reviews accumulate')
        spaced = pitch(body=20).replace('\n', '\n\n')
        self.assertEqual(counted(spaced), counted(pitch(body=20)))
        after = pitch(body=20, review=5) + '\n## Later\n\n' + '\n'.join(f'More {n}.' for n in range(30)) + '\n'
        self.assertNotEqual(problems(after), [], 'a section after Review is counted again')

    def test_a_pitch_from_before_is_left_alone_unless_it_names_its_track(self):
        old = pitch(track_line=None, status=None, date='2026-12-07', body=400)
        self.assertEqual(problems(old), [])
        self.assertEqual(problems(pitch(track_line=None, status=None, body=400).replace(' (pitch, 2026-12-08)', '')), [], 'no date reads as before')
        self.assertNotEqual(problems(pitch(date='2026-10-01', body=400)), [], 'naming a track takes on its cap')


class RealPitchTests(unittest.TestCase):
    def pitches(self):
        return [path for path in sorted(LANES.glob('*.md')) if path.name not in TEMPLATES]

    def test_every_pitch_since_the_caps_holds_to_them(self):
        wrong = {path.name: found for path in self.pitches() if (found := problems(path.read_text(encoding='utf-8')))}
        self.assertEqual(wrong, {})

    def test_a_new_pitch_dates_its_title(self):
        undated = {path.name for path in self.pitches() if dated(path.read_text(encoding='utf-8')) is None}
        self.assertEqual(undated - UNDATED, set(), 'write the title as the template does: "# Lane <name>: <what> (pitch, <date>)"')

    def test_this_lanes_own_pitch_is_held_to_the_half_page(self):
        text = (LANES / 'lane-checks.md').read_text(encoding='utf-8')
        self.assertEqual(track(text), 'standard', 'dated before the caps, so it is its Track line that holds it to them')
        self.assertEqual(problems(text), [])

    def test_each_template_fits_its_own_cap_when_filled_in(self):
        for name, its_track in TEMPLATES.items():
            text = (LANES / name).read_text(encoding='utf-8').replace('<date>', '2026-12-08')
            self.assertEqual(track(text), its_track, name)
            self.assertEqual(problems(text), [], f'{name}: its own guidance is longer than the pitch it asks for')
        standard = (LANES / 'TEMPLATE-standard.md').read_text(encoding='utf-8')
        for heading in ('## Problem', "## What he'll see", '## What he loses', '## Proof', '## Review date', '## Review'):
            self.assertIn(heading + '\n', standard)

    def test_the_skill_and_the_team_page_point_at_both_templates(self):
        for page in ('.claude/skills/wol-lane/SKILL.md', 'docs/team.md'):
            text = (ROOT / page).read_text(encoding='utf-8')
            self.assertIn('docs/lanes/TEMPLATE-standard.md', text, page)
            self.assertIn('docs/lanes/TEMPLATE.md', text, page)


if __name__ == '__main__':
    unittest.main()
