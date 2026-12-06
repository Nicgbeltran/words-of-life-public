"""Pen sets and study arrangements the author made in the Mac or iPad app, for `wol setups` and the MCP
tool `study_setups` (docs/native-plan.md, "Moving between the Mac and the iPad").

A pen set keeps the drawing box's fountain pen, ball pen and highlighter colours and thicknesses
(and the eraser's sizes); a study arrangement keeps what's open for study: the commentaries or
books beside the text, the translation under each verse, the Greek and Hebrew under the text, and
the books open in the reader's tabs. Both are chosen by name on any device. The archive keeps them
in its `study_setups` section, which server.native writes beside its copy of the study
(study_setups.json); the web app's restore leaves the section alone. Change them with change_study
(`penSet`, `arrangement`, and `open` with an arrangement).
"""
import json
from pathlib import Path
from server import booknotes

FILE = 'study_setups.json'


def section(home):
    """The archive's study_setups, as server.native wrote it beside the study (empty when none)."""
    return booknotes.read(Path(home) / FILE)


def _contents(text):
    try:
        value = json.loads(text or '{}')
    except ValueError:
        return {}
    return value if isinstance(value, dict) else {}


def listing(home, removed=False):
    """Pen sets and arrangements by name (or the removed ones), each with what it holds."""
    data = section(home)

    def pick(rows, key):
        return sorted(({'id': r.get('id'), 'name': r.get('name') or '', key: _contents(r.get(key)),
                        'removed': bool(r.get('deleted_at')), 'updated_at': r.get('updated_at')}
                       for r in data.get(rows, []) or [] if bool(r.get('deleted_at')) == removed),
                      key=lambda r: r['name'].casefold())
    arrangements = pick('arrangements', 'setup')
    # The layouts each device kept as it closed (its newest five) aren't ones he named: apart, newest first.
    closed = sorted((a for a in arrangements if a['setup'].get('closed')), key=lambda a: a['updated_at'] or '', reverse=True)
    return dict(pen_sets=pick('pen_sets', 'pens'), arrangements=[a for a in arrangements if not a['setup'].get('closed')],
                closed_layouts=closed)


def describe_pens(pens):
    """"Fountain pen: ink, #1e40af, red (2.5/4/7) · …"."""
    parts = []
    for key, name in (('pen', 'Fountain pen'), ('ball', 'Ball pen'), ('marker', 'Highlighter')):
        tool = pens.get(key) or {}
        colours = ', '.join(tool.get('colors') or [])
        sizes = '/'.join(f'{s:g}' for s in tool.get('sizes') or [])
        if colours:
            parts.append(f'{name}: {colours}' + (f' ({sizes})' if sizes else ''))
    return ' · '.join(parts)


def layout_tiles(tiles):
    """(tiles, tabs) in a layout's `tiles` (the native app's Tiles, Model/Tiles.swift): its tiles
    holding a tab, and its tabs, each counted once, as the app keeps them (Tiles.normalize)."""
    seen, count = set(), 0

    def walk(node):
        nonlocal count
        if not isinstance(node, dict):
            return
        tile = node.get('tile')
        if isinstance(tile, dict):
            fresh = [t for t in tile.get('tabs') or [] if isinstance(t, str) and t and t not in seen]
            seen.update(fresh)
            count += 1 if fresh else 0
            return
        for child in node.get('children') or []:
            walk(child)

    if isinstance(tiles, dict):
        walk(tiles.get('root'))
    return count, len(seen)


def describe_setup(setup):
    """"matthew-henry beside the text · 2 more tabs · ESV under each verse · 1 book open".

    Since the tabs beside the text (docs/lanes/beside-tabs.md) a setup may keep every tab (`tabs`,
    those showing still in `beside`), which are unlinked, the sizes as shares, and `below`; and the
    layouts each device kept as it closed carry `closed` (device and time)."""
    parts = []
    if setup.get('closed'):
        parts.append(f"as {setup['closed'].get('device') or 'a device'} last closed")
    # Its tiles first, as the app's summary (lane tabs-fixes; walk TILES-13).
    tiles, tabs = layout_tiles(setup.get('tiles'))
    if tiles > 1 or tabs > 1:
        parts.append(('1 tile' if tiles == 1 else f'{tiles} tiles') + ', ' + ('1 tab' if tabs == 1 else f'{tabs} tabs'))
    if setup.get('besideOpen') and setup.get('beside'):
        parts.append(' and '.join(setup['beside']) + (' below the text' if setup.get('below') else ' beside the text'))
    waiting = [t for t in setup.get('tabs') or [] if t not in (setup.get('beside') or [])]
    if waiting:
        parts.append('1 more tab' if len(waiting) == 1 else f'{len(waiting)} more tabs')
    if setup.get('unlinked'):
        parts.append(', '.join(setup['unlinked']) + ' unlinked')
    if setup.get('parallel'):
        parts.append(f"{setup['parallel']} under each verse")
    if setup.get('interlinearMode') == 'english':
        # English order (the native app's reverse interlinear): the original under each English word.
        parts.append('Greek and Hebrew under each English word')
    elif setup.get('interlinear'):
        parts.append('Greek and Hebrew under the text')
    books = setup.get('books') or []
    if books:
        parts.append(', '.join(books) + ' open')
    return ' · '.join(parts) or 'The text alone'
