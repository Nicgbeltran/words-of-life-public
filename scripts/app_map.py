"""The app map: every place in Words of Life and how you get from one to another.

    python3 scripts/app_map.py check             # the map agrees with itself and with the code (also in the Python suite)
    python3 scripts/app_map.py areas             # the eight areas, with how many places each holds
    python3 scripts/app_map.py show reader       # one place's card as text; --all for every way in and out
    python3 scripts/app_map.py show area:library # an area's places (a bare name finds a place before an area)
    python3 scripts/app_map.py route today word-study --on ipad  # the shortest way from one place to another
    python3 scripts/app_map.py touching Views/ReaderView.swift   # the places a file belongs to
    python3 scripts/app_map.py coverage          # screen files by where the map puts them, and the ones on no place yet
    python3 scripts/app_map.py build             # writes .local/app-map/index.html, the page to look at on this Mac
    python3 scripts/app_map.py build --publish   # writes .local/app-map/publish.html, the copy to publish

`docs/app-map.json` is the source: areas, places (its `sections`; a place's `kind` is its shape:
window, page, pane, sheet, popover, menu, toolbar, bar, settings), the links between them (the
control, gesture or shortcut that goes from one to the other), the modes and how many of the ways
into writing a note sit in each place.

Where a place is in the app is `sits`, one answer for each device it is on (lane map-window; the
rule sheet is in docs/lanes/map-window.md and the words in SITS_WORDS below), and `inside` is the
place or places it is drawn in. A place that is opened (a tab, a sheet, a pushed page) needs a link
to it; a part that is simply there (a bar on a page, the sidebar) needs none. There is no `parent`:
it meant both "drawn inside" and "opened from". `words` are search words the name and purpose lack.
The map's `code` names the place of each sidebar row (`SidebarPlan.Row`), iPhone tab (`PhoneTab`),
main tab (`Tiles.Tab`) and kind of page tab (`TabPage`), or says why it has none, and `check` reads
those four lists from the Swift source and fails when either side has one the other lacks. A lane that adds, moves or retires a screen changes it in the same landing
(docs/team.md › Done means), and the ux-integrator reviews pitches against it. The page is built
from scripts/app_map_page.html and holds only UI names, never Scripture or study text.

The map is checked against the code (lane map-levels): every file a place names exists, and every
Swift file under native/WordsOfLife's Views, iOS and Mac folders (the screens and their canvases)
is named by a place, or listed under the map's `helpers` (a shared part with no place of its own,
with why), or under `unplaced` (files nobody has placed yet). `unplaced` only shrinks:
tests/test_app_map.py holds the list as it stood when the check began, and nothing outside that
list may be on it, so a new screen file gets a place or a helper line in the landing that adds it
(and renaming an unplaced file means placing it).

A place's card also shows what is worked out, never kept twice: the decisions its words name, the
docs/code-map.md features that share its files (with their tests, and the UI test classes that
photograph it), and its builds (`builds` on a section; left out means his build and the public
edition alike, docs/glossary.md).

The author's page is the private artifact (link withheld). After a
change, `build --publish`, then publish the built file with the Artifact tool and that address as
`url`, so the same page updates instead of a new one being made. The page built by plain `build`
links each UI test class to the gate's contact sheet (.local/inventory/index.html, whose pictures
hold the QA study's Scripture); the published copy shows the names only.
"""
import difflib
import heapq
import json
import re
import subprocess
import sys
from collections import Counter, deque
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
DATA = ROOT / 'docs/app-map.json'
PAGE = ROOT / 'scripts/app_map_page.html'
NATIVE = ROOT / 'native/WordsOfLife'
CODE_MAP = ROOT / 'docs/code-map.md'
PLATFORMS = {'mac', 'ipad', 'iphone'}
PLATFORM_NAMES = {'mac': 'Mac', 'ipad': 'iPad', 'iphone': 'iPhone'}
# `kind` is a place's shape only; where it sits is `sits` (lane map-window).
KINDS = {'window', 'page', 'pane', 'sheet', 'popover', 'menu', 'toolbar', 'bar', 'settings', 'mode-surface'}
# Where a place sits, one value for each device it is on (docs/lanes/map-window.md has the rule sheet).
SITS_WORDS = {
    'window': 'a window of its own',
    'window-part': 'a part of the window, always there',
    'menu-bar': 'a menu of the menu bar',
    'main-tab': 'one of the main tabs',
    'tab': 'a tab in a tile’s strip',
    'column-tab': 'a column tab, following the Bible',
    'notes-part': 'one of the Notes tab’s own tabs and views',
    'part': 'drawn on the page',
    'over': 'opens over the page',
    'pushed': 'a page pushed over a tab, with Back',
    'beside-app': 'stands beside the whole app',
    'outside': 'outside the app',
}
PHONE_SITS_WORDS = {'main-tab': 'one of the bottom bar’s six tabs', 'tab': 'an open tab the {reading} tab pages through',
                    'column-tab': 'a tab of the column below the chapter'}


def phone_sits_words(m):
    """The iPhone's own words for where a place sits, naming the bottom bar's reading tab as the map's `code` does."""
    label = (((m.get('code') or {}).get('phoneTabs') or {}).get('bible') or {}).get('label') or 'Bible'
    return {k: v.replace('{reading}', label) for k, v in PHONE_SITS_WORDS.items()}


SITS = set(SITS_WORDS)
OPENED = {'main-tab', 'tab', 'column-tab', 'over', 'pushed', 'beside-app'}   # needs a link to it
THERE = {'window-part', 'menu-bar', 'notes-part', 'part'}                    # simply there: needs none
NO_INSIDE = {'window', 'outside'}
ONLY_ON = {'pushed': {'iphone'}, 'beside-app': {'ipad'}, 'menu-bar': {'mac', 'ipad'}}
ONLY_ON_WORDS = {'pushed': 'the iPhone’s only', 'beside-app': 'the iPad’s only', 'menu-bar': 'the Mac’s and the iPad’s only'}
KIND_SITS = {   # the shapes that may sit there; a shape left out may sit anywhere
    'window': {'window', 'outside'},
    'page': {'main-tab', 'tab', 'column-tab', 'pushed', 'over', 'notes-part'},
    'sheet': {'over', 'beside-app', 'main-tab', 'tab', 'pushed', 'outside'},
    'popover': {'over', 'tab', 'pushed', 'outside'},
    'menu': {'over', 'menu-bar', 'outside'},
    'bar': THERE, 'toolbar': THERE, 'mode-surface': THERE,
}
CODE_LISTS = ('sidebarRows', 'phoneTabs', 'mainTabs', 'tabPages')
CODE_FRAME = {'sidebarRows': 'sidebar', 'phoneTabs': 'phone-tabs'}     # the place that holds each list's controls
UP = '↑'    # after a place's id in a route's graph: the Notes tab as reached from below, one of its views showing
BACK = 'Back'   # the step out of a page pushed over a tab (the iPhone)
SCREEN_FOLDERS = ('Views', 'iOS', 'Mac')
BUILDS = ('his', 'public')
BUILD_NAMES = {'his': 'his build', 'public': 'public edition'}      # docs/glossary.md's words
BUILD_LABELS = {'his': 'Your build', 'public': 'Public edition'}   # the page, which speaks to the author


def load(path=None):
    return json.loads(Path(path or DATA).read_text())


def problems(m):
    """What is wrong inside the map itself (ids, parents, kinds, the shape of its lists)."""
    out = []
    areas = [a.get('id') for a in m.get('areas', [])]
    ids = [s.get('id') for s in m.get('sections', [])]
    out += [f'area id {a!r} is used twice' for a, n in Counter(areas).items() if n > 1]
    out += [f'section id {s!r} is used twice' for s, n in Counter(ids).items() if n > 1]
    out += [f"link {l.get('from')} -> {l.get('to')}: `onlyWhen` says in a few words when the control is there, or is left out"
            for l in m.get('links', []) if 'onlyWhen' in l and not (isinstance(l['onlyWhen'], str) and l['onlyWhen'].strip())]
    known = set(ids)
    for s in m.get('sections', []):
        sid = s.get('id')
        for field in ('id', 'name', 'area', 'kind', 'purpose'):
            if not s.get(field):
                out.append(f'section {sid!r} has no {field}')
        if s.get('area') not in areas:
            out.append(f'section {sid!r} is in unknown area {s.get("area")!r}')
        if s.get('kind') and s['kind'] not in KINDS:
            out.append(f'section {sid!r} has kind {s["kind"]!r}; use one of {sorted(KINDS)}')
        if s.get('kind') == 'column-tab':
            out.append(f"section {sid!r} has kind 'column-tab': kind is shape only (page or pane); `sits` says it is a column tab")
        if 'parent' in s:
            out.append(f'section {sid!r} still has `parent`: say where it sits (`sits`) and what it is drawn in '
                       '(`inside`), and give the place that opens it a link (docs/lanes/map-window.md)')
        if 'words' in s and (not isinstance(s['words'], list) or not s['words'] or len(s['words']) > 8
                             or not all(isinstance(w, str) and w.strip() for w in s['words'])):
            out.append(f'section {sid!r} words must be a short list of search words (leave it out for none)')
        if 'byItself' in s and (s['byItself'] is not True or not {sits_on(s, p) for p in s.get('platforms') or []} <= THERE):
            out.append(f'section {sid!r}: `byItself` is true or left out, and only for a part that shows by itself '
                       '(a banner, a status bar): no way passes through it')
        if not set(s.get('platforms') or []) or not set(s.get('platforms') or []) <= PLATFORMS:
            out.append(f'section {sid!r} platforms must be some of mac, ipad, iphone')
        if not isinstance(s.get('noteEntries', 0), int) or s.get('noteEntries', 0) < 0:
            out.append(f'section {sid!r} noteEntries must be a count')
        if 'builds' in s and (not s['builds'] or not set(s['builds']) <= set(BUILDS)):
            out.append(f'section {sid!r} builds must be some of {", ".join(BUILDS)} (leave it out for both)')
    by_id = {s.get('id'): s for s in m.get('sections', [])}
    seen_links = Counter()
    for i, l in enumerate(m.get('links', [])):
        for end in ('from', 'to'):
            if l.get(end) not in known:
                out.append(f'link {i} ({l.get("from")} -> {l.get("to")}) has unknown {end}')
        if not l.get('how'):
            out.append(f'link {i} ({l.get("from")} -> {l.get("to")}) doesn\'t say how')
        if not set(l.get('platforms') or ['mac']) <= PLATFORMS:
            out.append(f'link {i} has platforms outside mac, ipad, iphone')
        for end in ('from', 'to'):
            other = by_id.get(l.get(end))
            extra = [p for p in ('mac', 'ipad', 'iphone') if p in (l.get('platforms') or []) and other
                     and p not in (other.get('platforms') or [])]
            if extra:
                out.append(f'link {i} ({l.get("from")} -> {l.get("to")}) names {", ".join(extra)}, which {l[end]} is not on')
        seen_links[(l.get('from'), l.get('to'), l.get('how'))] += 1
    out += [f'{a} -> {b} is linked twice by the same control ({how!r}): keep one' for (a, b, how), n in seen_links.items() if n > 1]
    out += _sits_problems(m, by_id)
    for md in m.get('modes', []):
        if md.get('in') not in known:
            out.append(f'mode {md.get("id")!r} is in unknown section {md.get("in")!r}')
    for h in m.get('helpers', []):
        if not isinstance(h, dict) or not h.get('file') or not h.get('why'):
            out.append(f'helper {h!r} needs a file and why it has no place of its own')
    for f in m.get('unplaced', []):
        if not isinstance(f, str):
            out.append(f'unplaced holds {f!r}; it lists file paths')
    return out


def sits_on(s, device):
    """Where a place sits on a device (None when it doesn't say, or isn't on it)."""
    sits = s.get('sits')
    if device not in (s.get('platforms') or []):
        return None
    return sits.get(device) if isinstance(sits, dict) else sits


def inside_on(s, device):
    """The places a place is drawn in on a device."""
    inside = s.get('inside')
    if device not in (s.get('platforms') or []):
        return []
    if isinstance(inside, dict):
        inside = inside.get(device)
    return [inside] if isinstance(inside, str) else list(inside or [])


def _sits_problems(m, by_id):
    """`sits` and `inside` on every place, by the rule sheet; a way in for what is opened."""
    out = []
    linked_to = {l.get('to') for l in m.get('links', [])}
    for s in m.get('sections', []):
        sid, mine = s.get('id'), [p for p in ('mac', 'ipad', 'iphone') if p in (s.get('platforms') or [])]
        sits = s.get('sits')
        if not sits:
            out.append(f"section {sid!r} doesn't say where it sits (`sits`: one of {', '.join(sorted(SITS))})")
            continue
        if isinstance(sits, dict):
            lacking = [p for p in mine if p not in sits]
            if lacking or set(sits) - set(mine):
                out.append(f'section {sid!r} sits by device but not for {", ".join(lacking or sorted(set(sits) - set(mine)))}: '
                           'name exactly the devices it is on')
                continue
        values = {p: sits_on(s, p) for p in mine}
        bad = sorted({str(v) for v in values.values() if v not in SITS})
        if bad:
            out.append(f'section {sid!r} sits {bad[0]!r}; use one of {", ".join(sorted(SITS))}')
            continue
        for p, v in values.items():
            if v in ONLY_ON and p not in ONLY_ON[v]:
                out.append(f'section {sid!r} sits {v!r} on {p}, but {v!r} is {ONLY_ON_WORDS[v]}')
            # `kind` is the shape on the widest device a place is on: a page that is a tab on the Mac is a
            # sheet on the iPhone, and one word can't say both.
            if p == mine[0] and s.get('kind') in KIND_SITS and v not in KIND_SITS[s['kind']]:
                out.append(f'section {sid!r} is a {s["kind"]} but sits {v!r} on {p}: fix its kind (its shape on the '
                           'widest device it is on) or where it sits')
        for p, v in values.items():
            holders = inside_on(s, p)
            if v in NO_INSIDE:
                continue
            if not holders:
                out.append(f"section {sid!r} doesn't say what it is inside on {p} (`inside`: the place or places it is drawn in)")
                break
            for h in holders:
                if h not in by_id:
                    out.append(f'section {sid!r} is inside unknown place {h!r}')
                elif p not in (by_id[h].get('platforms') or []):
                    out.append(f'section {sid!r} is on {p}, but {h!r}, which it is inside, is not')
        opened = sorted({v for v in values.values() if v in OPENED})
        if opened and sid not in linked_to:
            out.append(f'section {sid!r} is opened ({", ".join(opened)}) but no link leads to it: give the place that opens it a link')
    for s in m.get('sections', []):      # a chain of `inside` must end
        for p in s.get('platforms') or []:
            seen, cur = set(), s.get('id')
            while cur in by_id:
                if cur in seen:
                    out.append(f'section {s.get("id")!r} is inside itself on {p}')
                    break
                seen.add(cur)
                cur = next(iter(inside_on(by_id[cur], p)), None)
    return list(dict.fromkeys(out))


def _swift_block(text, opener):
    """The lines of the Swift block that `opener` (a regex) opens, by brace depth, comments cut."""
    found = re.search(opener, text)
    if not found:
        return []
    depth, lines, opened = 0, [], False
    for line in text[found.start():].splitlines():
        code = line.split('//', 1)[0]
        lines.append(code)
        opened = opened or '{' in code
        depth += code.count('{') - code.count('}')
        if opened and depth <= 0:
            break
    return lines


def _swift_cases(lines):
    """The case names an enum's own lines declare (not a nested type's, not a switch's)."""
    out, depth = [], 0
    for code in lines:
        found = re.match(r'\s*(?:indirect\s+)?case\s+(.+)$', code)
        if found and depth == 1:
            names = re.sub(r'\([^)]*\)', '', found.group(1))
            if ':' not in names and not names.lstrip().startswith('.'):
                out += re.findall(r'(?:^|,)\s*`?(\w+)`?', names)
        depth += code.count('{') - code.count('}')
    return out


def _swift_switch(lines, opener):
    """case name -> value, for the `switch self` of the computed property that `opener` opens."""
    out = {}
    for code in _swift_block('\n'.join(lines), opener):
        found = re.match(r'\s*case\s+((?:\.\w+\s*,?\s*)+):\s*(.+?)\s*$', code)
        if found:
            for name in re.findall(r'\.(\w+)', found.group(1)):
                out[name] = found.group(2).lstrip('.')
    return out


def code_lists(native=None):
    """The code's own lists the map answers to: the sidebar's rows and groups (`SidebarPlan`), the
    iPhone's tabs (`PhoneTab`), the six main tabs (`Tiles.Tab`) and every kind of page tab (`TabPage`)."""
    native = Path(native or NATIVE)

    def read(name):
        path = native / name
        return path.read_text() if path.is_file() else ''

    plan, tiles, model, pages = (read(n) for n in ('Model/SidebarPlan.swift', 'Model/Tiles.swift', 'App/TilesModel.swift',
                                                   'Model/TabPages.swift'))
    row = _swift_block(plan, r'enum Row\b')
    return {'sidebarGroups': _swift_cases(_swift_block(plan, r'enum Group\b')),
            'sidebarRows': _swift_cases(row),
            'rowGroup': _swift_switch(row, r'var group\b'),
            'rowIsSection': [n for n, v in _swift_switch(row, r'var isSection\b').items() if v == 'true'],
            'rowOnPhoneTabs': [n for n, v in _swift_switch(row, r'var onPhoneTabs\b').items() if v == 'true'],
            'mainTabs': re.findall(r'static let (\w+) = "', '\n'.join(_swift_block(tiles, r'enum Tab\b'))),
            'phoneTabs': _swift_cases(_swift_block(model, r'enum PhoneTab\b')),
            'tabPages': _swift_cases(_swift_block(pages, r'enum TabPage\b'))}


def code_places(entry):
    """The place ids one entry of the map's `code` lists names: an id, a list of ids, or
    {"label": …, "place": …}; {"none": why} names none."""
    if isinstance(entry, dict):
        entry = entry.get('place')
    return [entry] if isinstance(entry, str) else list(entry or [])


def code_problems(m, native=None):
    """Where the map's `code` lists and the code's own disagree: a row or tab on one side only, an
    entry naming no known place and not saying why."""
    lists, known, out = code_lists(native), {s['id'] for s in m.get('sections', [])}, []
    for name in CODE_LISTS:
        mine = (m.get('code') or {}).get(name) or {}
        for case in lists[name]:
            if case not in mine:
                out.append(f"code.{name}: the code has {case!r} and the map doesn't: name its place, or "
                           '{"none": why} when it opens none')
        for case, entry in mine.items():
            if case not in lists[name]:
                out.append(f'code.{name}: {case!r} is not in the code any more: take it off')
            places = code_places(entry)
            out += [f'code.{name}: {case!r} names unknown place {p!r}' for p in places if p not in known]
            if not places and not (isinstance(entry, dict) and str(entry.get('none') or '').strip()):
                out.append(f"code.{name}: {case!r} has no place and doesn't say why ({{\"none\": why}})")
            frame = CODE_FRAME.get(name)        # a row or a bottom tab is a control: the map has its link
            if frame in known:
                linked = {l.get('to') for l in m.get('links', []) if l.get('from') == frame}
                out += [f'code.{name}: {case!r} opens {p!r}, but no link leads there from {frame!r}: add it'
                        for p in places if p in known and p != frame and p not in linked]
    return out


def _graph(m, device, start=None, every=False, sometimes=False):
    """place -> [(another place, how)] on one device. `how` is a link's control; None is no step at
    all: what is simply there on a place (a part of it), and what a place is in (never out of a
    sheet: what is under it can't be reached until it closes; and never from a part drawn on several
    pages, which would join pages that are not joined). Nothing leads on from a part that shows by
    itself (`byItself`: a banner, a status bar) unless the way starts there: he can't go and open it.
    The Notes tab shows one of its own tabs and views at a time, so going up into it (from one of
    them, or from a part of it) reaches the tab as it then stands (its id with `UP`): its links and
    its parts, not its views. A control that is there only sometimes (a link's `onlyWhen`) is left
    out unless `sometimes`; the iPad's menu bar needs a keyboard, so it is not simply there on the
    window and a link into it is a control that is there only sometimes (`every` keeps both, for
    what can be reached at all).
    Back out of a page pushed over a tab is a step (`BACK`); the window's
    own parts (the iPhone's bottom bar) are still there on it for nothing."""
    on = [s for s in m.get('sections', []) if device in (s.get('platforms') or [])]
    by_id = {s['id']: s for s in on}
    graph = {s['id']: [] for s in on}
    views = {s['id'] for s in on if sits_on(s, device) == 'notes-part'}
    tabbed = {h for v in views for h in inside_on(by_id[v], device)}

    def window_of(pid):
        seen = set()
        while pid in by_id and pid not in seen and sits_on(by_id[pid], device) != 'window':
            seen.add(pid)
            pid = next(iter(inside_on(by_id[pid], device)), None)
        return pid if pid in by_id and pid not in seen else None
    dead_ends = set() if every else {s['id'] for s in on if s.get('byItself') and s['id'] != start}
    for s in on:
        if sits_on(s, device) in THERE and (every or not _needs_keyboard(s, device)):
            for h in inside_on(s, device):
                if h in graph:
                    graph[h].append((s['id'], None))
    for s in on:
        holders = [h for h in inside_on(s, device) if h in graph]
        if sits_on(s, device) == 'pushed' and len(holders) == 1:
            graph[s['id']].append((holders[0], BACK))
            if window_of(s['id']):
                graph[s['id']].append((window_of(s['id']), None))
        elif sits_on(s, device) != 'over' and len(holders) == 1:
            graph[s['id']].append((holders[0] + UP if holders[0] in tabbed else holders[0], None))
    for l in m.get('links', []):
        if device in (l.get('platforms') or PLATFORMS) and l.get('from') in graph and l.get('to') in graph:
            only = l.get('onlyWhen') or (KEYBOARD if _needs_keyboard(by_id[l['to']], device) else '')
            if every or sometimes or not only:
                graph[l['from']].append((l['to'], l['how'] + (f' (only {only})' if only else '')))
    for up in sorted({to for edges in graph.values() for to, _ in edges if to.endswith(UP)}):
        graph[up] = [(to, how) for to, how in graph[up[:-1]] if how is not None or to not in views]
    for pid in dead_ends:
        graph[pid] = []
    return graph


KEYBOARD = 'with a keyboard attached'


def _needs_keyboard(s, device):
    """The iPad's menu bar: there only with a keyboard attached."""
    return device == 'ipad' and sits_on(s, device) == 'menu-bar'


def _reach(graph, starts, busy=None, rows=frozenset(), own=frozenset()):
    """The best way to each place from the starts: place -> (links, links that are neither on the
    place the way starts from nor a sidebar row or bottom tab, places passed, the place before it,
    how). One rule, which the page follows too: fewest links; then the way that leans most on what
    is in front of him (`own`: the starting place and what is there on it) and on the sidebar's rows
    and the iPhone's bottom tabs (`rows`: the (from, to) pairs the map's `code` lists name), which
    are always there; then fewest places passed; where two ways still tie, the one through the
    busier place (`busy`: how many links each place has), then the map's order."""
    busy = busy or {}
    best = {s: (0, 0, 0, None, None) for s in starts}
    heap, seq, done = [(0, 0, 0, 0, i, s) for i, s in enumerate(starts)], len(starts), set()
    while heap:
        links, other, hops, _, _, at = heapq.heappop(heap)
        if at in done:
            continue
        done.add(at)
        for to, how in graph[at]:
            cost = (links + (1 if how else 0), other + (1 if how and at not in own and (at, to) not in rows else 0), hops + 1)
            if to not in best or cost < best[to][:3]:
                best[to] = (*cost, at, how)
                heapq.heappush(heap, (*cost, -busy.get(to, 0), seq, to))
                seq += 1
    return best


def _own(m, device, start):
    """The starting place and what is there on it (its parts, and theirs)."""
    own, todo = {start}, [start]
    while todo:
        holder = todo.pop()
        for s in m.get('sections', []):
            if s['id'] not in own and device in (s.get('platforms') or []) and sits_on(s, device) in THERE \
                    and not _needs_keyboard(s, device) and holder in inside_on(s, device):
                own.add(s['id'])
                todo.append(s['id'])
    return frozenset(own)


def _busy(m):
    return Counter(l.get(end) for l in m.get('links', []) for end in ('from', 'to'))


def _rows(m):
    """(from, to) for each link that is a sidebar row or one of the iPhone's bottom tabs."""
    code = m.get('code') or {}
    return frozenset((frame, p) for name, frame in CODE_FRAME.items() for entry in (code.get(name) or {}).values()
                     for p in code_places(entry))


def route(m, start, goal, device='mac'):
    """The shortest way from one place to another on a device: [{from, to, how}], `how` None for
    what is simply there; [] when they are the same place; None when the map has no way. A control
    that is there only sometimes (`onlyWhen`) is on the way only when there is no other way."""
    for sometimes in (False, True):
        graph = _graph(m, device, start, sometimes=sometimes)
        if start not in graph or goal not in graph:
            return None
        best = _reach(graph, [start], _busy(m), _rows(m), _own(m, device, start))
        ends = [g for g in (goal, goal + UP) if g in best]
        if ends:
            break
    else:
        return None
    steps, at = [], min(ends, key=lambda g: best[g][:3])
    while at != start:
        *_, before, how = best[at]
        steps.append({'from': before.removesuffix(UP), 'to': at.removesuffix(UP), 'how': how})
        at = before
    return steps[::-1]


def route_text(m, start, goal, device='mac'):
    by_id = {s['id']: s for s in m['sections']}
    head = f"{by_id[start]['name']} → {by_id[goal]['name']} on the {PLATFORM_NAMES[device]}"
    way = route(m, start, goal, device)
    if way is None:
        return f'{head}: no way found in the map'
    count = sum(1 for s in way if s['how'])
    lines = [f"{head}: {count} step{'' if count == 1 else 's'}"]
    for s in way:
        a, b = by_id[s['from']], by_id[s['to']]
        if s['how']:
            lines.append(f"  {s['how']} → {b['name']}  [{b['id']}]")
        elif a['id'] in inside_on(b, device) and sits_on(b, device) in THERE:
            lines.append(f"  on {a['name']}: {b['name']}  [{b['id']}]")
        else:
            lines.append(f"  ({a['name']} is in {b['name']}  [{b['id']}])")
    return '\n'.join(lines)


def unreachable(m):
    """'<place> (<device>)' for each place no way leads to from a window or from outside the app."""
    out = []
    for device in ('mac', 'ipad', 'iphone'):
        graph = _graph(m, device, every=True)      # a banner's own links count here: they do lead there
        best = _reach(graph, [s['id'] for s in m['sections'] if sits_on(s, device) in NO_INSIDE])
        out += [f'{i} ({device})' for i in graph if not i.endswith(UP) and i not in best]
    return out


def view_files(native=None):
    """Every Swift file under Views/, iOS/ and Mac/ (the screens and their canvases), as the map
    names files (relative to native/WordsOfLife)."""
    native = Path(native or NATIVE)
    return sorted(p.relative_to(native).as_posix() for top in SCREEN_FOLDERS for p in (native / top).rglob('*.swift'))


def places_of_files(m):
    """file -> the ids of the places that name it."""
    out = {}
    for s in m.get('sections', []):
        for f in s.get('files') or []:
            out.setdefault(f, []).append(s['id'])
    return out


def coverage(m, native=None):
    """Where the map and the code disagree: a named file that isn't there, a screen file on no place."""
    native = Path(native or NATIVE)
    out = []
    placed = places_of_files(m)
    for f in sorted(placed):
        if not (native / f).is_file():
            out.append(f'{f} (named by {", ".join(placed[f])}) is not a file under native/WordsOfLife: '
                       'it was moved or removed, so fix the place')
    lists = {'helpers': [h.get('file') for h in m.get('helpers', []) if isinstance(h, dict)],
             'unplaced': [f for f in m.get('unplaced', []) if isinstance(f, str)]}
    for name, files in lists.items():
        out += [f'{f} is under {name} twice' for f, n in Counter(files).items() if n > 1]
        for f in sorted(set(files)):
            if not (native / f).is_file():
                out.append(f'{f} is under {name} but is not a file under native/WordsOfLife: take it off')
            if f in placed:
                out.append(f'{f} is under {name} and named by {", ".join(placed[f])}: take it off {name}')
    out += [f'{f} is under helpers and unplaced: keep one' for f in sorted(set(lists['helpers']) & set(lists['unplaced']))]
    known = set(placed) | set(lists['helpers']) | set(lists['unplaced'])
    for f in view_files(native):
        if f not in known:
            out.append(f"{f} is on no place: name it in its place's files (or add its place), or list it under "
                       'helpers with why. Never add it to unplaced')
    return out


def decisions_of(s):
    """The decision numbers a place's own words name."""
    text = f"{s.get('purpose', '')} {s.get('notes', '')}"
    found = set()
    for run in re.findall(r'[Dd]ecisions?\s+((?:\d+(?:\s*(?:,|and|or|–|-)\s*)?)+)', text):
        found.update(int(n) for n in re.findall(r'\d+', run))
    return sorted(found)


_PREFIX = {'M/': 'Model/', 'V/': 'Views/', 'A/': 'App/'}


def code_map_rows(path=None):
    """docs/code-map.md's table: each feature with its Swift files (as the map names them) and tests."""
    path = Path(path or CODE_MAP)
    rows = []
    if not path.is_file():
        return rows
    for line in path.read_text().splitlines():
        if not line.startswith('| '):
            continue
        cells = [c.strip() for c in line.strip().strip('|').split('|')]
        if len(cells) < 4 or cells[0] in ('Feature', '') or set(cells[0]) <= {'-', ' ', ':'}:
            continue
        files = set()
        for f in re.findall(r'`([^`\s]+\.swift)`', cells[1]):
            files.add(next((full + f[len(short):] for short, full in _PREFIX.items() if f.startswith(short)), f))
        if not files:
            continue
        tests = list(dict.fromkeys(re.findall(r'\b[A-Z][A-Za-z0-9]*Tests\b|\btest_\w+\.py', cells[-2])))
        name = re.sub(r'\*\*|`', '', cells[0])
        if len(name) > 96:
            name = name[:96].rsplit(' ', 1)[0].rstrip(',;:(') + '…'
        rows.append({'name': name, 'files': files, 'tests': tests})
    return rows


def features_of(s, rows, top=5, uses=None):
    """The code map's features that share files with a place, the closest first. A shared file
    counts for less the more features name it (a hub file such as ReaderView.swift is in dozens),
    and a feature far behind the closest one is left out, so a place isn't given its hub's features."""
    mine = set(s.get('files') or [])
    uses = uses or Counter(f for r in rows for f in r['files'])
    scored = [(sum(1 / uses[f] for f in mine & r['files']), -len(r['files']), -i, r) for i, r in enumerate(rows)]
    scored = sorted((x for x in scored if x[0]), key=lambda x: x[:3], reverse=True)
    return [r for score, *_, r in scored[:top] if score >= scored[0][0] / 4]


def derived(m, rows=None):
    """What each place's card adds from elsewhere: decisions, code-map features with tests, UI test classes."""
    rows = code_map_rows() if rows is None else rows
    uses = Counter(f for r in rows for f in r['files'])
    out = {}
    for s in m.get('sections', []):
        features = features_of(s, rows, uses=uses)
        shots = list(dict.fromkeys(t for f in features for t in f['tests'] if t.endswith('UITests')))
        out[s['id']] = {'decisions': decisions_of(s),
                        'features': [{'name': f['name'], 'tests': f['tests']} for f in features],
                        'shots': shots}
    return out


def builds_of(s):
    return list(s.get('builds') or BUILDS)


def find(m, name):
    """('section' | 'area', it) for an id or a name (`area:<id>` for an area whose id a place
    shares); or (None, the closest names)."""
    key = name.strip().lower()
    secs, areas = m.get('sections', []), m.get('areas', [])
    if key.startswith('area:'):
        key = key[5:].strip()
        hit = [a for a in areas if key in (a['id'].lower(), a['name'].lower())]
        return ('area', hit[0]) if hit else (None, [f"area:{a['id']}" for a in areas])
    for kind, items in (('section', secs), ('area', areas)):
        for x in items:
            if x['id'].lower() == key:
                return kind, x
    for kind, items in (('section', secs), ('area', areas)):
        hits = [x for x in items if x['name'].lower() == key]
        if len(hits) == 1:
            return kind, hits[0]
    hits = [x for x in secs if key in x['name'].lower() or key in x['id'].lower()]
    if len(hits) == 1:
        return 'section', hits[0]
    names = {x['id']: x for x in secs + areas}
    names.update({x['name'].lower(): x for x in secs + areas})
    close = [h['id'] for h in hits[:8]] or [names[n]['id'] for n in difflib.get_close_matches(key, list(names), n=6, cutoff=0.5)]
    return None, list(dict.fromkeys(close))


def _devices(platforms):
    return ', '.join(PLATFORM_NAMES[p] for p in ('mac', 'ipad', 'iphone') if p in (platforms or []))


def holds(m, pid):
    """[(a place drawn in this one, the ways it sits there)], in the map's order."""
    out = []
    for x in m['sections']:
        ways = {sits_on(x, p) for p in x.get('platforms') or [] if pid in inside_on(x, p)}
        if ways:
            out.append((x, ways))
    return out


def sits_text(m, s):
    """Where a place sits and what it is inside, in words; by device where they differ."""
    by_id = {x['id']: x for x in m['sections']}

    def one(device):
        sits = sits_on(s, device)
        words = (phone_sits_words(m) if device == 'iphone' else {}).get(sits) or SITS_WORDS.get(sits, 'not said yet')
        holders = [f"{by_id[h]['name']} [{h}]" for h in inside_on(s, device) if h in by_id]
        return words + (', inside ' + ' and '.join(holders) if holders else '')

    mine = [p for p in ('mac', 'ipad', 'iphone') if p in (s.get('platforms') or [])]
    said = {}
    for p in mine:
        said.setdefault(one(p), []).append(p)
    alone = ' (it shows by itself)' if s.get('byItself') else ''
    if len(said) == 1:
        return next(iter(said)) + alone
    return '; '.join(f'{_devices(ps)}: {text}' for text, ps in said.items()) + alone


def card(m, s, rows=None, every=False):
    """One place as text: what it is for, the ways in and out, what is inside it, its code."""
    by_id = {x['id']: x for x in m['sections']}
    area = next((a['name'] for a in m['areas'] if a['id'] == s['area']), s['area'])
    d = derived({'sections': [s]}, rows)[s['id']]
    cap = None if every else 10
    lines = [f"{s['name']}  [{s['id']}]",
             f"{area} · {s['kind']} · "
             f"{_devices(s.get('platforms'))} · {' and '.join(BUILD_NAMES[b] for b in builds_of(s))}",
             'Sits: ' + sits_text(m, s),
             '', s['purpose']]
    if s.get('notes'):
        lines += ['', 'Worth knowing: ' + s['notes']]

    def ways(title, links, end, arrow):
        if not links:
            lines.extend(['', f'{title}: none found'])
            return
        lines.extend(['', f'{title} ({len(links)}):'])
        for l in links[:cap]:
            other = by_id.get(l[end])
            only = '' if len(l.get('platforms') or PLATFORMS) == 3 else f" ({_devices(l['platforms'])})"
            lines.append(f"  {arrow} {other['name'] if other else '?'} [{l[end]}] · {l['how']}{only}")
        if cap and len(links) > cap:
            lines.append(f'  … {len(links) - cap} more (--all)')

    ways('How you get here', [l for l in m['links'] if l['to'] == s['id']], 'from', '←')
    ways('Where you can go', [l for l in m['links'] if l['from'] == s['id']], 'to', '→')
    held = holds(m, s['id'])
    for title, group in (('On it', [x for x, v in held if v & THERE]),
                         ('Opens over it', [x for x, v in held if v & {'over', 'beside-app'} and not v & THERE]),
                         ('In it', [x for x, v in held if not v & (THERE | {'over', 'beside-app'})])):
        if group:
            lines += ['', f'{title} ({len(group)}): ' + ', '.join(f"{x['name']} [{x['id']}]" for x in group)]
    if s.get('words'):
        lines += ['', 'Also found by: ' + ', '.join(s['words'])]
    modes = [md for md in m.get('modes', []) if md.get('in') == s['id']]
    if modes:
        lines += ['', 'Modes here: ' + ', '.join(md['name'] for md in modes)]
    if s.get('shows'):
        lines += ['', 'Shows: ' + ', '.join(s['shows'])]
    if s.get('noteEntries'):
        lines += ['', f"Ways to write a note here: {s['noteEntries']}"]
    if s.get('files'):
        lines += ['', 'Code (native/WordsOfLife/): ' + ', '.join(s['files'])]
    if d['decisions']:
        lines += ['', 'Decisions: ' + ', '.join(str(n) for n in d['decisions']) + '  (docs/decisions/)']
    if d['features']:
        lines += ['', 'From the code map (features sharing these files, with their tests):']
        lines += [f"  · {f['name']}" + (f" — {', '.join(f['tests'][:6])}" if f['tests'] else '') for f in d['features']]
    return '\n'.join(lines)


def area_links(m):
    """area -> [(another area, how many links lead there)], the most first."""
    area_of = {s['id']: s['area'] for s in m['sections']}
    counts = Counter((area_of[l['from']], area_of[l['to']]) for l in m['links']
                     if l['from'] in area_of and l['to'] in area_of and area_of[l['from']] != area_of[l['to']])
    out = {}
    for (a, b), n in sorted(counts.items(), key=lambda kv: -kv[1]):
        out.setdefault(a, []).append((b, n))
    return out


def area_card(m, a):
    """One area as text: its places by kind, and where its links lead."""
    names = {x['id']: x['name'] for x in m['areas']}
    secs = [s for s in m['sections'] if s['area'] == a['id']]
    lines = [f"{a['name']}  [area:{a['id']}] · {len(secs)} places", '', a.get('blurb', '')]
    leads = area_links(m).get(a['id'], [])
    if leads:
        lines += ['', 'Its links lead to: ' + ', '.join(f'{names[b]} ({n})' for b, n in leads[:5])]
    for kind in sorted({s['kind'] for s in secs}):
        group = [s for s in secs if s['kind'] == kind]
        lines += ['', f'{kind} ({len(group)}): ' + ', '.join(f"{s['name']} [{s['id']}]" for s in group)]
    return '\n'.join(lines)


def touching(m, file):
    """The places a file belongs to, by its path as the map names it, its repo path or its name."""
    wanted = file.strip().removeprefix('native/WordsOfLife/')
    placed = places_of_files(m)
    helpers = {h['file']: h['why'] for h in m.get('helpers', []) if isinstance(h, dict) and h.get('file')}
    known = set(placed) | set(helpers) | set(m.get('unplaced', []))
    paths = [f for f in sorted(known) if f == wanted or f.rsplit('/', 1)[-1] == wanted]
    by_id = {s['id']: s for s in m['sections']}
    lines = []
    for f in paths:
        if f in placed:
            lines.append(f'{f}: ' + ', '.join(f"{by_id[i]['name']} [{i}]" for i in placed[f]))
        elif f in helpers:
            lines.append(f'{f}: a shared part, on no place of its own ({helpers[f]})')
        else:
            lines.append(f'{f}: on no place yet (unplaced)')
    return lines


# The page's picture of the window: the places its frame is. Everything else in the picture is laid
# out from `sits`, `inside` and the code's own lists, so a new place appears by having data.
PICTURE = {'window': 'study-window', 'sidebar': 'sidebar', 'tiles': 'tiles', 'strip': 'reader-tabs',
           'phoneBar': 'phone-tabs', 'column': 'beside'}
# Main ways around: the page works each out from the links, on the chosen device (so none can drift).
WAYS = [('Write a note on a verse', ['study-window', 'reader', 'note-editor']),
        ('Take notes on a sermon', ['study-window', 'sermon-scroll']),
        ('Study a word', ['study-window', 'reader', 'word-study']),
        ('Read a commentary beside the Bible', ['study-window', 'reader', 'beside-commentary']),
        ('Study a whole book on a Study board', ['study-window', 'study-board']),
        ('Pray', ['study-window', 'prayer'])]
FIND_CHECKS = ('advent', 'column tab', 'sermon', 'word study', 'study board', 'prayer', 'trash', '⌥⌘c')


def _norm(text):
    return str(text or '').lower().replace('’', "'").replace('‘', "'")


def search(m, query):
    """The places a few words find, best first. One rule, which the page's Find follows too: the
    name, then where it sits said whole ("column tab"), then its search words (`words`), then what it is for, then the
    controls that lead to it, then its notes; ties in the map's order. A word matches at the start
    of a word."""
    toks = _norm(query).split()
    if not toks:
        return []

    def starts(tok):
        return re.compile(r'(^|[^a-z0-9])' + re.escape(tok)) if re.match(r'[a-z0-9]', tok) else None

    res, phrase = [starts(tok) for tok in toks], ' '.join(toks)
    whole = starts(phrase)

    def every(text):
        return all(r.search(text) if r else tok in text for tok, r in zip(toks, res))

    hows = {}
    for l in m.get('links', []):
        hows.setdefault(l.get('to'), []).append(l.get('how') or '')
    hits = []
    for i, s in enumerate(m.get('sections', [])):
        name, words = _norm(s['name']), _norm(' ¦ '.join(s.get('words') or []))
        said = [(phone_sits_words(m) if d == 'iphone' else {}).get(sits_on(s, d)) or SITS_WORDS.get(sits_on(s, d), 'not said yet')
                for d in ('mac', 'ipad', 'iphone') if d in (s.get('platforms') or [])]
        sits = _norm(' ¦ '.join(dict.fromkeys(said)))
        text = name
        if name == phrase:
            score = 100
        elif every(text):
            score = 70
        elif (whole.search(sits) if whole else phrase in sits):
            score = 60
        elif every(text := text + ' ¦ ' + words):
            score = 50
        elif every(text := text + ' ¦ ' + sits):
            score = 45
        elif every(text := text + ' ¦ ' + _norm(s.get('purpose'))):
            score = 30
        elif every(text := text + ' ¦ ' + _norm(' ¦ '.join(hows.get(s['id'], [])))):
            score = 20
        elif every(text + ' ¦ ' + _norm(s.get('notes'))):
            score = 10
        else:
            continue
        hits.append((-score, i, s))
    return [s for _, _, s in sorted(hits, key=lambda h: h[:2])]


def frame(m, native=None):
    """The sidebar as the code has it, for the page's picture: its groups in order, each row with
    the label the map gives it and the place or places it opens."""
    lists, rows = code_lists(native), (m.get('code') or {}).get('sidebarRows') or {}
    groups = []
    for g in lists['sidebarGroups']:
        mine = []
        for row in lists['sidebarRows']:
            if lists['rowGroup'].get(row) != g:
                continue
            entry = rows.get(row)
            said = entry if isinstance(entry, dict) else {}
            mine.append({'row': row, 'label': said.get('label') or row, 'places': code_places(entry),
                         'none': said.get('none') or '', 'heading': row in lists['rowIsSection']})
        groups.append({'id': g, 'name': g[:1].upper() + g[1:], 'rows': mine})
    return {'sidebar': groups}


def page_checks(m):
    """This script's own answers the page compares its finders with when it opens: each of the main
    ways on each device, and what a few searches find first."""
    by_id = {s['id']: s for s in m['sections']}
    routes = []
    for _, stops in WAYS:
        for device in ('mac', 'ipad', 'iphone'):
            if not all(s in by_id and device in by_id[s]['platforms'] for s in stops):
                continue
            for a, b in zip(stops, stops[1:]):
                way = route(m, a, b, device)
                routes.append({'from': a, 'to': b, 'device': device, 'path': None if way is None else [s['to'] for s in way]})
    return {'routes': routes, 'finds': [{'q': q, 'top': [s['id'] for s in search(m, q)[:3]]} for q in FIND_CHECKS]}


def main_checkout():
    common = Path(subprocess.run(['git', '-C', str(ROOT), 'rev-parse', '--git-common-dir'],
                                 capture_output=True, text=True).stdout.strip())
    return (common if common.is_absolute() else ROOT / common).resolve().parent


def build(out=None, inventory=None):
    """The page, with the map and what is worked out for each card inside it. `inventory` is the
    link to the gate's contact sheet, given only for the page that stays on this Mac."""
    m = load()
    found = problems(m) + coverage(m)
    if found:
        sys.exit('docs/app-map.json has problems:\n' + '\n'.join(found))
    names = {a['id']: a['name'] for a in m['areas']}
    m['derived'] = derived(m)
    m['areaLinks'] = {a: [[names[b], n] for b, n in leads[:5]] for a, leads in area_links(m).items()}
    m['buildNames'] = BUILD_LABELS
    m['sitsWords'], m['phoneSitsWords'] = SITS_WORDS, phone_sits_words(m)
    m['picture'], m['frame'], m['checks'] = PICTURE, frame(m), page_checks(m)
    m['rows'] = sorted(f'{a} {b}' for a, b in _rows(m))
    m['ways'] = [{'title': title, 'stops': stops} for title, stops in WAYS]
    m['unplacedSits'] = [s['id'] for s in m['sections'] if not s.get('sits')]
    m['generated'] = m.get('generated') or ''
    m['inventory'] = inventory
    data = json.dumps(m, ensure_ascii=False).replace('</', '<\\/')
    page = PAGE.read_text().replace('%%APP_MAP_DATA%%', data)
    out = Path(out) if out else main_checkout() / '.local/app-map/index.html'
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(page)
    return out


def main():
    args = sys.argv[1:]
    command = args[0] if args else 'check'
    if command == 'check':
        found = problems(load()) + coverage(load()) + code_problems(load())
        print('\n'.join(found) or 'docs/app-map.json agrees with itself and with the code')
        sys.exit(1 if found else 0)
    if command == 'build':
        rest = [a for a in args[1:] if a != '--publish']
        if '--publish' in args:
            print(build(rest[0] if rest else main_checkout() / '.local/app-map/publish.html'))
        elif rest:
            print(build(rest[0]))
        else:
            sheet = main_checkout() / '.local/inventory/index.html'
            print(build(inventory='../inventory/index.html' if sheet.is_file() else None))
        return
    m = load()
    if command == 'areas':
        for a in m['areas']:
            print(f"{a['id']:10} {sum(1 for s in m['sections'] if s['area'] == a['id']):3}  {a['name']}")
        return
    if command == 'coverage':
        views, placed = view_files(), places_of_files(m)
        helpers = [h['file'] for h in m.get('helpers', [])]
        unplaced = m.get('unplaced', [])
        print(f'{len(views)} screen files: {sum(1 for f in views if f in placed)} on a place, '
              f'{len(helpers)} shared parts, {len(unplaced)} on no place yet')
        print('\n'.join(f'  {f}' for f in unplaced))
        return
    if command == 'touching' and len(args) > 1:
        lines = touching(m, args[1])
        print('\n'.join(lines) or f'{args[1]} is not a file the map knows')
        sys.exit(0 if lines else 1)
    if command == 'find' and len(args) > 1:
        hits = search(m, ' '.join(args[1:]))
        for s in hits[:12]:
            print(f"{s['name']}  [{s['id']}]  {sits_text(m, s)}")
        if len(hits) > 12:
            print(f'… and {len(hits) - 12} more')
        if not hits:
            print('No place, control or word matches.')
        return
    if command == 'route' and len(args) > 2:
        rest = [a for a in args[1:] if a != '--on']
        device = args[args.index('--on') + 1].lower() if '--on' in args and args.index('--on') + 1 < len(args) else None
        rest = [a for a in rest if a.lower() != device] if device else rest
        if len(rest) != 2 or (device and device not in PLATFORMS):
            sys.exit('route <from> <to> [--on mac|ipad|iphone]   (quote a name of more than one word)')
        ends = [find(m, name) for name in rest]
        for name, (kind, it) in zip(rest, ends):
            if kind != 'section':
                print(f'No place is called {name!r}.' + (' Closest: ' + ', '.join(it) if kind is None and it else ''))
                sys.exit(1)
        a, b = ends[0][1], ends[1][1]
        shared = [p for p in ('mac', 'ipad', 'iphone') if p in a['platforms'] and p in b['platforms']]
        if device and device not in shared:
            print(f"{a['name']} and {b['name']} are not both on the {PLATFORM_NAMES[device]}")
            sys.exit(1)
        texts = {}
        for p in ([device] if device else shared):
            texts.setdefault(route_text(m, a['id'], b['id'], p).split(' on the ', 1)[1].split(':', 1)[1], []).append(p)
        for text, ps in texts.items():   # one answer when the devices agree
            print(f"{a['name']} → {b['name']} on the {_devices(ps).replace(', ', ' and the ')}:{text}")
        return
    if command == 'show' and len(args) > 1:
        name = ' '.join(a for a in args[1:] if a != '--all')
        kind, it = find(m, name)
        if kind == 'section':
            print(card(m, it, every='--all' in args))
        elif kind == 'area':
            print(area_card(m, it))
        else:
            print(f'No place or area is called {name!r}.' + (' Closest: ' + ', '.join(it) if it else ''))
            sys.exit(1)
        return
    sys.exit(__doc__)


if __name__ == '__main__':
    main()
