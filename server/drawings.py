"""Handwritten drawings in notes: the stroke format, its checks, and SVG rendering.

A drawing is immutable once saved. A note's text refers to it on a line of its own,
`![Handwritten note](drawing:<id>)`, so each note revision keeps the drawing it had,
and editing a drawing saves a new one and a new revision. src/drawing.ts is the
browser's copy of the format and of the rendering (keep the two in step).

Format (version 1), in a virtual space 1000 units wide, or wider (to 6000) when the native app's
drawing box was given room at the sides, and up to 24000 tall (MAX_HEIGHT; 6000 until the native
app's lane tall-pages, 2026-11-21, which older builds and the browser's drawing box still stop at):
  {"v": 1, "width": 1000-6000, "height": 100-24000, "paper": "plain"|"lined"|"grid"|"dotted",
   "strokes": [{"tool": "pen"|"brush"|"pencil"|"marker", "color": <COLORS key or "#rrggbb">, "size": 1-60,
                "points": [[x, y, pressure 0-1], ...], "dash": "dashed"|"dotted" (pen and brush only, when set)}],
   "texts": [{"x": 0-width, "y": 0-height, "width": 40-6000, "size": 8-120, "color": <as strokes>,
              "text": <1-5000 characters>}]}
"texts" (text boxes from the native app, 2026-10-06: pasted, such as a verse copied with its
reference, or typed with its Text tool) is left out when there are none; a drawing needs a stroke or
a text. A text is a box `width` wide with its top left at x, y, its words `size` high, broken
between words to the box's width (text_lines; DrawingTexts in the native app breaks lines the same
way). GoodNotes' formatting follows, each key only when it isn't the default: "font" (classic, the
default, is Palatino; modern, Helvetica Neue; technical, Menlo), "bold", "italic", "underline",
"strike" (true), "align" (center, right, justify), "spacing" (line height in sizes, 0.8-3, 1.25 by
default), "list" (bullet, number), "fill" and "border" (colours), "borderWidth" (0-20, 0: no
outline), "radius" (round corners, 0-100), "padding" (room inside the box's edge, 0-60, 16 by
default), "shadow" (true), "angle" (degrees clockwise about its centre), "height" (its least
height), "front" (over the ink) and "locked"; "card" and "folded" (true) on a verse quote the native app
shows as a verse card, folded to its reference (VerseCards.swift; here it draws as the plain box it is);
"verseNumber" (true) on a verse put on the page (PagePassage.swift, 2026-10-17): the words' first word
is the verse's number, drawn in bold in the box's left margin beside them. "photo" (a lowercase
uuid, 2026-10-29) is a photo put on the page (the native app's PagePhotos.swift): its words are empty,
and the archive's `page_photos` holds its bytes; here it draws as an empty grey box. "crop" (2026-10-31)
on a photo is what of it shows (the native app's PhotoCrop.swift): x, y pairs from 0 to 1 across and
down the whole photo, four corners for a Rectangle, five or more points for a Freehand loop.
GoodNotes' other pens (native app, 2026-10-08): "brush" is a pen whose width follows pressure far
more; "pencil" is graphite, darker and a little wider as it's pressed, drawn grainy and see-through
(pencil_runs, pencil_svg); "dash" draws a pen or brush stroke as dashes or dots along it
(dash_pieces), its points kept whole. DrawingStyles.swift in the native app draws them the same way.
"shapes" and "tapes" (the native app's Shapes and Tape tools, 2026-10-08), each left out when there
are none: a shape is {"kind", "points": [[x, y], ...], "color" (its outline's), "size" (the outline's
width, 0-30; 0 for none), "fill" (a closed shape's colour, only when it has one)}. A framed kind (rect,
ellipse, triangle, diamond) has the four corners of its frame, top left first, clockwise (an ellipse
fills its frame, a triangle's apex is the middle of its top, a diamond's corners the middles of its
sides); a polygon 3-200 corners; a polyline 2-200 points; a line, arrow (a head at its end) or
arrows (a head at each end) its two ends. Shapes lie on the paper under everything else; a fill is as
see-through as the highlighter. A tape is {"color", "pattern" (stripes, dots or grid; left out when
solid), "size" (the strip's width, 4-120), "points": [[x, y], ...] (2-2000, along its middle)}; tapes
lie over everything and hide it (the native app reveals one with a tap; pictures show it down).
Dotted paper has a dot where grid paper's lines would cross.
"""
import json
import math
import re
import uuid

from server.text_widths import CODES, WIDTHS

WIDTH = 1000  # the usual page; the browser's drawing box makes only these
MAX_WIDTH = 6000
# The tallest page (the native app's DrawingFormat.maxHeight), and the tallest before lane tall-pages
# (its oldMaxHeight): a leaf page's height read from its ink stays within the old one unless the page
# is tall (server/leaves.py), and a continuation page joins a parent that never grew at it.
MAX_HEIGHT = 24000
OLD_MAX_HEIGHT = 6000
TOOLS = {'pen', 'brush', 'pencil', 'marker'}
# Line styles, and the tools that take one (the native app's dashed and dotted pens).
DASHES, DASHED_TOOLS = {'dashed', 'dotted'}, {'pen', 'brush'}
# A dash and the gap after it, along the stroke, in sizes; dots are a dash's step apart.
DASH_ON, DASH_OFF, DOT_STEP = 2.5, 3.0, 2.5
# The pencil's grain over each run's soft line (drawn at PENCIL_BASE of its darkness): streaks
# along it, each (how far to one side, in widths; part of its width; part of its darkness; dashes
# in page units), as paper's grain breaks up graphite.
PENCIL_BASE = 0.45
PENCIL_GRAIN = ((-0.28, 0.34, 0.55, (1.6, 0.5, 0.9, 0.4, 2.2, 0.6, 0.7, 0.5)),
                (0, 0.4, 0.5, (0.9, 0.7, 1.8, 0.4, 0.6, 0.5, 1.2, 0.6)),
                (0.28, 0.34, 0.55, (2.0, 0.6, 0.8, 0.5, 1.4, 0.4, 0.6, 0.7)))
PAPERS = {'plain', 'lined', 'grid', 'dotted'}
# A study board's zone page or open area (the native app's lane study-board-zones, DrawingFormat.zonePaper):
# blank paper no older build knows, checked by its own path. Its size is the zone's (200-6000 by 100-24000)
# and its ink may stand anywhere within one sheet round it (past its edge, left of it, above it): kept where
# it was drawn, never clamped; a point past that is refused.
ZONE_PAPER = 'zone'
# A zone's papers: blank, or lined, grid or dotted (the author, 2026-11-30, "Keep all tools"); none known to an older build.
ZONE_PAPERS = {'zone', 'zone-lined', 'zone-grid', 'zone-dotted'}
ZONE_WIDTHS = (200, 6000)
ZONE_REACH_X = (-6000, 12000)
ZONE_REACH_Y = (-24000, 48000)
# Each colour has a light-paper and a dark-paper shade; "ink" is the theme's own ink.
COLORS = {
    'ink': ('#1f2a25', '#e6ede8'),
    'blue': ('#2f6fb5', '#82b4ec'),
    'red': ('#c0392b', '#f08b7f'),
    'green': ('#2f7d4f', '#82cf9d'),
    'gold': ('#d9a900', '#e3c25a'),
    'purple': ('#7b4fb3', '#bb9de8'),
}
PAPER_COLORS = {'light': ('#fffdf8', '#e3e8e1'), 'dark': ('#1d2723', '#33413b')}
# Any other colour, from the native app's colour presets (2026-10-05), as lowercase hex.
CUSTOM_COLOR = re.compile(r'#[0-9a-f]{6}')
MAX_STROKES, MAX_POINTS = 10000, 400000
MAX_TEXTS, MAX_TEXT_LENGTH = 200, 5000
SHAPE_FRAMED, SHAPE_LINES = {'rect', 'ellipse', 'triangle', 'diamond'}, {'line', 'arrow', 'arrows'}
SHAPE_KINDS = SHAPE_FRAMED | SHAPE_LINES | {'polygon', 'polyline'}
MAX_SHAPES, MAX_SHAPE_POINTS = 500, 200
TAPE_PATTERNS = {'stripes', 'dots', 'grid'}
MAX_TAPES, MAX_TAPE_POINTS = 500, 2000
DOT_RADIUS = 2
LINE_GAP = 40
# Pasted texts: lines 1.25 sizes apart, the first baseline 0.9 sizes down (DrawingTexts.swift).
TEXT_LINE_HEIGHT, TEXT_BASELINE = 1.25, 0.9
TEXT_FONTS = {
    'classic': "Palatino, 'Palatino Linotype', 'Book Antiqua', Georgia, serif",
    'modern': "'Helvetica Neue', Helvetica, Arial, sans-serif",
    'technical': "Menlo, Consolas, 'DejaVu Sans Mono', monospace",
}
TEXT_FONT = TEXT_FONTS['classic']
TEXT_ALIGNS, TEXT_LISTS = {'left', 'center', 'right', 'justify'}, {'bullet', 'number'}
# Each text key in canonical order, with its default (left out when it has it).
TEXT_STYLE = (('font', 'classic'), ('bold', False), ('italic', False), ('underline', False), ('strike', False), ('align', 'left'),
              ('spacing', 1.25), ('list', ''), ('fill', None), ('border', None), ('borderWidth', 0), ('radius', 0), ('padding', 16),
              ('shadow', False), ('angle', 0), ('height', None), ('front', False), ('locked', False), ('card', False),
              ('folded', False), ('verseNumber', False), ('photo', None), ('crop', None))
PHOTO_ID = re.compile(r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}')
CROP_MOST_POINTS = 500


def is_crop(crop):
    """A photo's crop as the native app's PhotoCrop.isValid takes it: x, y pairs from 0 to 1 across
    and down the whole photo, each to 4 decimals, four points only as a Rectangle (top left, top
    right, bottom right, bottom left), at most 500 points, keeping at least 2% across and down and an
    outline round 0.04% of the photo (not a line or a point). The sizes are worked in whole
    ten-thousandths, exactly, as the native app works them, so the two never round apart."""
    if not isinstance(crop, list) or len(crop) % 2 or not 8 <= len(crop) <= 2 * CROP_MOST_POINTS:
        return False
    if not all(isinstance(v, (int, float)) and not isinstance(v, bool) and math.isfinite(v) and 0 <= v <= 1
               and round(v * 10000) / 10000 == v for v in crop):
        return False
    xs, ys = crop[0::2], crop[1::2]
    if len(crop) == 8 and not (ys[0] == ys[1] and ys[2] == ys[3] and xs[0] == xs[3] and xs[1] == xs[2]
                               and xs[0] < xs[1] and ys[0] < ys[3]):
        return False
    ux, uy = [round(v * 10000) for v in xs], [round(v * 10000) for v in ys]
    twice = sum(ux[i] * uy[(i + 1) % len(ux)] - ux[(i + 1) % len(ux)] * uy[i] for i in range(len(ux)))
    # 2% is 200 ten-thousandths; 0.04% of the photo is 0.0004 x 10^8, twice over for the formula.
    return max(ux) - min(ux) >= 200 and max(uy) - min(uy) >= 200 and abs(twice) >= 80000
TEXT_LENGTHS = {'borderWidth': 20, 'radius': 100, 'padding': 60}
# The fonts' advance widths, per 1000 of the size (server/text_widths.py, measured with CoreText).
FONT_WIDTHS = {key: dict(zip(CODES, widths)) for key, widths in WIDTHS.items()}
REFERENCE = re.compile(r'!\[([^\]\n]*)\]\(drawing:([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\)')
FILE_REFERENCE = re.compile(r'!\[([^\]\n]*)\]\(\.\./Drawings/([0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12})\.svg\)')


def number(value, low, high, what):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value) or not low <= value <= high:
        raise ValueError(f'Drawing {what} is out of range')
    return value


def check_drawing(data):
    """Return a canonical copy of a drawing, or raise ValueError saying what is wrong."""
    if not isinstance(data, dict) or set(data) - {'v', 'width', 'height', 'paper', 'strokes', 'texts', 'shapes', 'tapes'}:
        raise ValueError('Not a drawing')
    if data.get('v') != 1:
        raise ValueError('Unsupported drawing version')
    paper = data.get('paper', 'plain')
    zone = paper in ZONE_PAPERS
    width = data.get('width')
    if zone:
        if type(width) is not int or not ZONE_WIDTHS[0] <= width <= ZONE_WIDTHS[1]:
            raise ValueError("A zone's page must be 200–6000 wide")
    elif type(width) is not int or not WIDTH <= width <= MAX_WIDTH:
        raise ValueError('Drawing width must be 1000–6000')
    height = data.get('height')
    if type(height) is not int or not 100 <= height <= MAX_HEIGHT:
        raise ValueError(f'Drawing height must be 100–{MAX_HEIGHT}')
    if not zone and paper not in PAPERS:
        raise ValueError('Unknown drawing paper')
    # Where a point or a box's corner may stand: on the page, or (a zone's) anywhere in its reach.
    xs, ys = (ZONE_REACH_X, ZONE_REACH_Y) if zone else ((0, width), (0, height))
    strokes = data.get('strokes')
    texts, shapes, tapes = data.get('texts', []), data.get('shapes', []), data.get('tapes', [])
    if not all(isinstance(x, list) for x in (strokes, texts, shapes, tapes)) or not (strokes or texts or shapes or tapes):
        raise ValueError('Draw something first')
    if len(strokes) > MAX_STROKES:
        raise ValueError(f'A drawing holds up to {MAX_STROKES:,} strokes')
    clean, total = [], 0
    for s in strokes:
        if not isinstance(s, dict) or set(s) - {'tool', 'color', 'size', 'points', 'dash', 't'}:
            raise ValueError('Not a drawing stroke')
        if s.get('tool') not in TOOLS or not is_color(s.get('color')):
            raise ValueError('Unknown drawing tool or colour')
        if 'dash' in s and (s['dash'] not in DASHES or s['tool'] not in DASHED_TOOLS):
            raise ValueError('Unknown drawing line style')
        size = round(number(s.get('size'), 1, 60, 'stroke size'), 1)
        points = s.get('points')
        if not isinstance(points, list) or not 1 <= len(points) <= 5000:
            raise ValueError('A stroke needs 1–5,000 points')
        total += len(points)
        if total > MAX_POINTS:
            raise ValueError('This drawing is too detailed to save; split it into two')
        kept = []
        for p in points:
            if not isinstance(p, list) or len(p) != 3:
                raise ValueError('Not a drawing point')
            kept.append([round(number(p[0], *xs, 'point'), 1), round(number(p[1], *ys, 'point'), 1),
                         round(number(p[2], 0, 1, 'pressure'), 2)])
        stroke = dict(tool=s['tool'], color=s['color'], size=size, points=kept)
        if 'dash' in s:
            stroke['dash'] = s['dash']
        if 't' in s and s['t'] is not None:
            stroke['t'] = round(number(s['t'], 0, 86400, 'stroke time'), 2)
        clean.append(stroke)
    drawing = dict(v=1, width=width, height=height, paper=paper, strokes=clean)
    if len(texts) > MAX_TEXTS:
        raise ValueError(f'A drawing holds up to {MAX_TEXTS} pasted texts')
    words = []
    for t in texts:
        if not isinstance(t, dict) or not {'x', 'y', 'width', 'size', 'color', 'text'} <= set(t) \
                or set(t) - {'x', 'y', 'width', 'size', 'color', 'text'} - {k for k, _ in TEXT_STYLE}:
            raise ValueError('Not a drawing text')
        if not is_color(t['color']):
            raise ValueError('Unknown drawing text colour')
        text = t['text']
        if 'photo' in t:
            # A photo put on the page (the native app's PagePhotos.swift): no words, a photo's uid.
            if text != '' or not isinstance(t['photo'], str) or not PHOTO_ID.fullmatch(t['photo']) \
                    or t.get('card') or t.get('verseNumber'):
                raise ValueError('Not a drawing photo')
            # Its crop (the native app's PhotoCrop.swift), if any.
            if 'crop' in t and not is_crop(t['crop']):
                raise ValueError('Not a photo crop')
        elif 'crop' in t:
            raise ValueError('Not a photo crop')
        elif not isinstance(text, str) or not 1 <= len(text) <= MAX_TEXT_LENGTH or not text.strip():
            raise ValueError(f'A pasted text needs 1–{MAX_TEXT_LENGTH:,} characters')
        clean = dict(x=round(number(t['x'], *xs, 'text position'), 1), y=round(number(t['y'], *ys, 'text position'), 1),
                     width=round(number(t['width'], 40, MAX_WIDTH, 'text width'), 1),
                     size=round(number(t['size'], 8, 120, 'text size'), 1), color=t['color'], text=text)
        for key, default in TEXT_STYLE:
            if key not in t:
                continue
            value = t[key]
            if isinstance(default, bool):
                if value is not True:
                    raise ValueError('Unknown drawing text style')
            elif key == 'font':
                if value not in TEXT_FONTS:
                    raise ValueError('Unknown drawing text style')
            elif key == 'align':
                if value not in TEXT_ALIGNS:
                    raise ValueError('Unknown drawing text style')
            elif key == 'list':
                if value not in TEXT_LISTS:
                    raise ValueError('Unknown drawing text style')
            elif key == 'photo':
                pass  # checked with the words above
            elif key == 'crop':
                value = [float(v) for v in value]  # checked with the photo above
            elif key in ('fill', 'border'):
                if not is_color(value):
                    raise ValueError('Unknown drawing text style')
            elif key == 'spacing':
                value = round(number(value, 0.8, 3, 'text spacing'), 2)
            elif key == 'angle':
                value = round(number(value, -180, 180, 'text angle'), 1)
            elif key == 'height':
                value = round(number(value, 0, MAX_HEIGHT, 'text height'), 1)
            elif key in TEXT_LENGTHS:
                value = round(number(value, 0, TEXT_LENGTHS[key], 'text ' + key), 1)
            if value != default:
                clean[key] = value
        words.append(clean)
    if words:
        drawing['texts'] = words
    if len(shapes) > MAX_SHAPES or len(tapes) > MAX_TAPES:
        raise ValueError(f'A drawing holds up to {MAX_SHAPES} shapes and {MAX_TAPES} tapes')
    if shapes:
        drawing['shapes'] = [check_shape(s, width, height, xs, ys) for s in shapes]
    if tapes:
        drawing['tapes'] = [check_tape(t, width, height, xs, ys) for t in tapes]
    return drawing


def check_points(points, width, height, low, high, what, xs=None, ys=None):
    if not isinstance(points, list) or not low <= len(points) <= high:
        raise ValueError(f'A drawing {what} has the wrong number of points')
    xs, ys = xs or (0, width), ys or (0, height)
    kept = []
    for p in points:
        if not isinstance(p, list) or len(p) != 2:
            raise ValueError('Not a drawing point')
        kept.append([round(number(p[0], *xs, 'point'), 1), round(number(p[1], *ys, 'point'), 1)])
    return kept


def check_shape(s, width, height, xs=None, ys=None):
    """A shape (DrawingShapes in the native app): its kind, points, outline and fill, canonical."""
    if not isinstance(s, dict) or not {'kind', 'points', 'color', 'size'} <= set(s) or set(s) - {'kind', 'points', 'color', 'size', 'fill'}:
        raise ValueError('Not a drawing shape')
    kind = s['kind']
    if kind not in SHAPE_KINDS or not is_color(s['color']):
        raise ValueError('Unknown drawing shape')
    low, high = ((4, 4) if kind in SHAPE_FRAMED else (2, 2) if kind in SHAPE_LINES
                 else (3, MAX_SHAPE_POINTS) if kind == 'polygon' else (2, MAX_SHAPE_POINTS))
    points = check_points(s['points'], width, height, low, high, 'shape', xs, ys)
    size = round(number(s['size'], 0, 30, 'shape outline'), 1)
    closed = is_closed(kind)
    clean = dict(kind=kind, points=points, color=s['color'], size=size)
    if 'fill' in s:
        if not closed or not is_color(s['fill']):
            raise ValueError('Unknown drawing shape fill')
        clean['fill'] = s['fill']
    if not (size > 0 or (closed and 'fill' in clean)):
        raise ValueError('A drawing shape needs an outline or a fill')
    return clean


def check_tape(t, width, height, xs=None, ys=None):
    """A tape (DrawingTape in the native app): its colour, pattern, width and points, canonical."""
    if not isinstance(t, dict) or not {'color', 'size', 'points'} <= set(t) or set(t) - {'color', 'pattern', 'size', 'points'}:
        raise ValueError('Not a drawing tape')
    pattern = t.get('pattern', '')
    if not is_color(t['color']) or (pattern != '' and pattern not in TAPE_PATTERNS):
        raise ValueError('Unknown drawing tape')
    clean = dict(color=t['color'])
    if pattern:
        clean['pattern'] = pattern
    clean['size'] = round(number(t['size'], 4, 120, 'tape width'), 1)
    clean['points'] = check_points(t['points'], width, height, 2, MAX_TAPE_POINTS, 'tape', xs, ys)
    return clean


def is_closed(kind):
    return kind in SHAPE_FRAMED or kind == 'polygon'


def is_color(color):
    return isinstance(color, str) and (color in COLORS or CUSTOM_COLOR.fullmatch(color) is not None)


def dark_shade(color):
    """A custom colour's dark-paper shade: the same hue, a dark colour made light enough to read
    (DrawingFormat.darkShade in the native app, darkShade in src/drawing.ts)."""
    r, g, b = (int(color[i:i + 2], 16) / 255 for i in (1, 3, 5))
    high, low = max(r, g, b), min(r, g, b)
    light = (high + low) / 2
    if light >= 0.6:
        return color
    d = high - low
    sat = 0 if d == 0 else d / (1 - abs(2 * light - 1))
    hue = 0.0
    if d > 0:
        if high == r:
            hue = math.fmod((g - b) / d, 6)
        elif high == g:
            hue = (b - r) / d + 2
        else:
            hue = (r - g) / d + 4
        hue = math.fmod(hue * 60 + 360, 360)
    light = 0.95 - light * 0.5
    c = (1 - abs(2 * light - 1)) * sat
    x = c * (1 - abs(math.fmod(hue / 60, 2) - 1))
    m = light - c / 2
    r1, g1, b1 = ((c, x, 0) if hue < 60 else (x, c, 0) if hue < 120 else (0, c, x) if hue < 180
                  else (0, x, c) if hue < 240 else (x, 0, c) if hue < 300 else (c, 0, x))
    return '#' + ''.join(f'{min(255, max(0, math.floor((v + m) * 255 + 0.5))):02x}' for v in (r1, g1, b1))


def stroke_color(color, dark):
    if color in COLORS:
        return COLORS[color][1 if dark else 0]
    if CUSTOM_COLOR.fullmatch(color or ''):
        return dark_shade(color) if dark else color
    return COLORS['ink'][1 if dark else 0]


def save_drawing(db, data):
    drawing = check_drawing(data.get('drawing'))
    ident = str(uuid.uuid4())
    from server.store import now  # store imports this module
    with db:
        db.execute('INSERT INTO drawings(id,data,created_at) VALUES(?,?,?)',
                   (ident, json.dumps(drawing, separators=(',', ':')), now()))
    return dict(id=ident)


def load_drawing(db, ident):
    row = db.execute('SELECT data FROM drawings WHERE id=?', (ident,)).fetchone()
    if not row:
        raise ValueError('Drawing not found')
    return json.loads(row[0])


def references(body):
    return [m[2] for m in REFERENCE.finditer(body or '')]


def check_references(db, body):
    """Every drawing a note's text refers to must already be saved."""
    for ident in references(body):
        if not db.execute('SELECT 1 FROM drawings WHERE id=?', (ident,)).fetchone():
            raise ValueError('This note refers to a drawing that was never saved. Insert the drawing again.')


def as_files(body):
    """Note text for the Archive: drawings point at Archive/Drawings/<id>.svg next to the Notes folder."""
    return REFERENCE.sub(lambda m: f'![{m[1]}](../Drawings/{m[2]}.svg)', body or '')


def from_files(body):
    """The reverse of as_files, for note files edited outside the app."""
    return FILE_REFERENCE.sub(lambda m: f'![{m[1]}](drawing:{m[2]})', body or '')


def pen_width(tool, size, pressure):
    # A pen's line follows pressure, a brush's far more, a pencil's a little; a marker keeps its
    # width. Mouse and trackpad report 0.5.
    if tool == 'pen':
        return size * (0.35 + 0.95 * pressure)
    if tool == 'brush':
        return size * (0.08 + 1.62 * pressure)
    if tool == 'pencil':
        return size * (0.75 + 0.5 * pressure)
    return size


def dash_pieces(stroke):
    """The point lists a stroke is drawn as: its own points when solid; a list for each dash of a
    dashed line; one point for each dot of a dotted line. Measured along the points as straight
    segments, each cut's point (and pressure) in proportion between two (DrawingFormat.pieces)."""
    pts, dash = stroke['points'], stroke.get('dash')
    if not dash or len(pts) < 2:
        return [pts]
    along = [0.0]
    for a, b in zip(pts, pts[1:]):
        dx, dy = b[0] - a[0], b[1] - a[1]
        along.append(along[-1] + math.sqrt(dx * dx + dy * dy))
    length = along[-1]
    if length <= 0:
        return [pts]
    segment = 0

    def point(at):
        nonlocal segment
        while segment < len(pts) - 2 and along[segment + 1] < at:
            segment += 1
        a, b, span = pts[segment], pts[segment + 1], along[segment + 1] - along[segment]
        t = min(1, max(0, (at - along[segment]) / span)) if span > 0 else 0
        return [a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t]

    out, k = [], 0
    if dash == 'dotted':
        step = DOT_STEP * stroke['size']
        while k * step <= length and len(out) < 20000:
            out.append([point(k * step)])
            k += 1
        return out
    on, period, following = DASH_ON * stroke['size'], (DASH_ON + DASH_OFF) * stroke['size'], 0
    while k * period < length and len(out) < 20000:
        start = k * period
        end = min(start + on, length)
        piece = [point(start)]
        while following < len(pts) and along[following] <= start:
            following += 1
        while following < len(pts) and along[following] < end:
            piece.append(pts[following])
            following += 1
        piece.append(point(end))
        out.append(piece)
        k += 1
    return out


def tenth(value):
    return math.floor(value * 10 + 0.5) / 10


def pencil_alpha(pressure):
    return 0.3 + 0.6 * pressure


def pencil_runs(stroke):
    """The pencil's runs, kept together while the pressure (to a tenth) stays the same, each
    (width, darkness, points); a single point is a dot (x, y, radius, darkness)."""
    pts, size = stroke['points'], stroke['size']
    if len(pts) == 1:
        p = tenth(pts[0][2])
        return (pts[0][0], pts[0][1], max(0.5, pen_width('pencil', size, p)) / 2, pencil_alpha(p)), []
    runs, last = [], None
    for a, b in zip(pts, pts[1:]):
        p = tenth((a[2] + b[2]) / 2)
        if runs and p == last:
            runs[-1][2].append(b)
        else:
            runs.append((max(0.5, pen_width('pencil', size, p)), round(pencil_alpha(p), 2), [a, b]))
        last = p
    return None, runs


def fmt2(value):
    return f'{value:.2f}'.rstrip('0').rstrip('.')


def beside(points, distance):
    """A line `distance` to one side of the points (to the left of the way they go), each point
    moved along the line's normal there (from its neighbours)."""
    out = []
    for i, p in enumerate(points):
        a, b = points[max(0, i - 1)], points[min(len(points) - 1, i + 1)]
        tx, ty = b[0] - a[0], b[1] - a[1]
        length = math.sqrt(tx * tx + ty * ty)
        nx, ny = (-ty / length, tx / length) if length > 0 else (0.0, 0.0)
        out.append([p[0] + nx * distance, p[1] + ny * distance, p[2]])
    return out


def pencil_svg(stroke, color):
    """Graphite: each run a soft line, round-ended, with broken streaks along it for grain."""
    dot, runs = pencil_runs(stroke)
    group = [f'<g fill="none" stroke="{color}" stroke-linejoin="round">']
    if dot:
        group.append(f'<circle cx="{fmt(dot[0])}" cy="{fmt(dot[1])}" r="{fmt(max(dot[2], 0.5))}" fill="{color}" '
                     f'fill-opacity="{fmt2(dot[3] * 0.8)}" stroke="none"/>')
    for width, alpha, points in runs:
        group.append(f'<path d="{smooth_path(points)}" stroke-width="{fmt2(width)}" stroke-opacity="{fmt2(alpha * PENCIL_BASE)}" '
                     f'stroke-linecap="round"/>')
        for side, part, shade, dashes in PENCIL_GRAIN:
            group.append(f'<path d="{smooth_path(beside(points, side * width))}" stroke-width="{fmt2(width * part)}" '
                         f'stroke-opacity="{fmt2(alpha * shade)}" stroke-dasharray="{" ".join(fmt2(v) for v in dashes)}"/>')
    return ''.join(group) + '</g>'


def stroke_runs(stroke):
    """Split a stroke into runs of equal (quantised) width, each an SVG path; a single point is a dot.

    Returns (dot, runs): dot is (x, y, radius) or None; runs is a list of (width, path).
    """
    pts, tool, size = stroke['points'], stroke['tool'], stroke['size']
    if len(pts) == 1:
        x, y, p = pts[0]
        return (x, y, pen_width(tool, size, p) / 2), []
    runs = []
    for i in range(len(pts) - 1):
        w = (pen_width(tool, size, pts[i][2]) + pen_width(tool, size, pts[i + 1][2])) / 2
        w = max(0.5, round(w * 2) / 2)
        if runs and runs[-1][0] == w:
            runs[-1][1].append(pts[i + 1])
        else:
            runs.append((w, [pts[i], pts[i + 1]]))
    return None, [(w, smooth_path(points)) for w, points in runs]


def fmt(value):
    return f'{value:.1f}'.rstrip('0').rstrip('.')


def smooth_path(points):
    # Quadratic curves through the midpoints between samples: smooth, and exact at both ends.
    d = f'M{fmt(points[0][0])} {fmt(points[0][1])}'
    for a, b in zip(points[1:-1], points[2:]):
        d += f'Q{fmt(a[0])} {fmt(a[1])} {fmt((a[0] + b[0]) / 2)} {fmt((a[1] + b[1]) / 2)}'
    return d + f'L{fmt(points[-1][0])} {fmt(points[-1][1])}'



def font_key(t):
    return t.get('font', 'classic') + ('-bold' if t.get('bold') else '') + ('-italic' if t.get('italic') else '')


def text_width(s, size, key='classic'):
    widths = FONT_WIDTHS[key]
    other = 602 if key.startswith('technical') else 500
    return sum(widths.get(ord(c), other) for c in s) * size / 1000


def text_indent(t):
    """How far a list's paragraphs sit in from the box's left edge, behind their markers; a verse's
    words a little further, behind its number (DrawingTexts.indent)."""
    return 1.6 * t['size'] if t.get('verseNumber') else 1.3 * t['size'] if t.get('list') else 0


VERSE_NUMBER = re.compile(r'[0-9]{1,3}')


def text_layout(t):
    """A text's lines as DrawingTexts.lines lays them out: dicts of text, baseline (from its top), x
    (from its left), width, gap (extra after each space, justified) and marker (a list's, or a verse's
    number)."""
    size, key = t['size'], font_key(t)
    spacing = t.get('spacing', TEXT_LINE_HEIGHT)
    indent = text_indent(t)
    room = max(1, t['width'] - indent)
    space = text_width(' ', size, key)
    out, number = [], 0
    for index, paragraph in enumerate(t['text'].split('\n')):
        lines, line, line_width, words = [], '', 0.0, 0
        all_words = [w for w in paragraph.split(' ') if w]
        # A verse's number hangs beside its words: the first paragraph's first word, when it's one.
        verse = None
        if t.get('verseNumber') and index == 0 and all_words and VERSE_NUMBER.fullmatch(all_words[0]):
            verse = all_words.pop(0)
        for word in all_words:
            w = text_width(word, size, key)
            if line and line_width + space + w <= room:
                line, line_width, words = line + ' ' + word, line_width + space + w, words + 1
                continue
            if line:
                lines.append((line, line_width, words))
            rest = word
            while w > room and len(rest) > 1:
                piece = ''
                for c in rest:
                    if piece and text_width(piece + c, size, key) > room:
                        break
                    piece += c
                lines.append((piece, text_width(piece, size, key), 1))
                rest = rest[len(piece):]
                w = text_width(rest, size, key)
            line, line_width, words = rest, w, 1
        lines.append((line, line_width, words))
        empty = not paragraph.strip(' ')
        if not empty:
            number += 1
        for i, (text, w, count) in enumerate(lines):
            x, gap, align = indent, 0.0, t.get('align', 'left')
            if align == 'center':
                x += (room - w) / 2
            elif align == 'right':
                x += room - w
            elif align == 'justify' and i < len(lines) - 1 and count > 1:
                gap = max(0, room - w) / (count - 1)
            marker = None
            if i == 0 and not empty:
                listed = None if t.get('verseNumber') else '•' if t.get('list') == 'bullet' else f'{number}.' if t.get('list') == 'number' else None
                marker = verse or listed
            out.append(dict(text=text, x=x, width=w, gap=gap, marker=marker))
    first = (TEXT_BASELINE + (spacing - TEXT_LINE_HEIGHT) / 2) * size
    for i, line in enumerate(out):
        line['baseline'] = first + i * spacing * size
    return out


def text_lines(t):
    """A text's lines: broken greedily between words to its width (a word too long for the box
    between its letters), each newline starting a line. DrawingTexts.lines in the native app."""
    return [line['text'] for line in text_layout(t)]


def text_svg(t, dark):
    """A text box as SVG: its Textbox Style (shadow, fill, outline), then its words; turned about
    its centre (DrawingTexts.draw in the native app)."""
    size = t['size']
    lines = text_layout(t)
    spacing = t.get('spacing', TEXT_LINE_HEIGHT)
    height = max(len(lines) * spacing * size, t.get('height') or 0)
    pad = t.get('padding', 16)
    bx, by, bw, bh = t['x'] - pad, t['y'] - pad, t['width'] + 2 * pad, height + 2 * pad
    radius = max(0, min(t.get('radius', 0), bh / 2, bw / 2))
    cx, cy = t['x'] + t['width'] / 2, t['y'] + height / 2
    turn = f' transform="rotate({fmt(t["angle"])} {fmt(cx)} {fmt(cy)})"' if t.get('angle') else ''
    parts = [f'<g{turn}>']
    shape = f'x="{fmt(bx)}" y="{fmt(by)}" width="{fmt(bw)}" height="{fmt(bh)}" rx="{fmt(radius)}"'
    if t.get('shadow'):
        for k in (1, 2, 3):
            drop = 0.06 * size * k
            parts.append(f'<rect x="{fmt(bx - drop / 3)}" y="{fmt(by + drop)}" width="{fmt(bw + 2 * drop / 3)}" height="{fmt(bh)}" '
                         f'rx="{fmt(radius)}" fill="#000" fill-opacity="{0.16 if dark else 0.07}"/>')
        if not t.get('fill'):
            parts.append(f'<rect {shape} fill="{PAPER_COLORS["dark" if dark else "light"][0]}"/>')
    if t.get('fill'):
        parts.append(f'<rect {shape} fill="{stroke_color(t["fill"], dark)}"/>')
    if t.get('border') and t.get('borderWidth'):
        parts.append(f'<rect {shape} fill="none" stroke="{stroke_color(t["border"], dark)}" stroke-width="{fmt(t["borderWidth"])}"/>')
    if 'photo' in t:
        # A photo's bytes are in the archive's page_photos, not here: its place, as a grey box.
        parts.append(f'<rect {shape} fill="{"#3a3a3a" if dark else "#ebebeb"}"/></g>')
        return ''.join(parts)
    style = (' font-weight="bold"' if t.get('bold') else '') + (' font-style="italic"' if t.get('italic') else '')
    decoration = ' '.join(d for d, on in (('underline', t.get('underline')), ('line-through', t.get('strike'))) if on)
    if decoration:
        style += f' text-decoration="{decoration}"'
    spans = []
    for line in lines:
        y = fmt(t['y'] + line['baseline'])
        if line['marker']:
            bold = ' font-weight="bold"' if t.get('verseNumber') and not t.get('bold') else ''
            spans.append(f'<tspan x="{fmt(t["x"] + text_indent(t) - 0.35 * size)}" y="{y}" text-anchor="end"{bold}>{line["marker"]}</tspan>')
        if line['text']:
            gap = f' word-spacing="{fmt(line["gap"])}"' if line['gap'] else ''
            spans.append(f'<tspan x="{fmt(t["x"] + line["x"])}" y="{y}"{gap}>{xml_text(line["text"])}</tspan>')
    parts.append(f'<text font-family="{TEXT_FONTS[t.get("font", "classic")]}" font-size="{fmt(size)}" '
                 f'fill="{stroke_color(t["color"], dark)}"{style} xml:space="preserve">{"".join(spans)}</text></g>')
    return ''.join(parts)


def shape_corners(s):
    """The corners a framed or polygonal shape is drawn through (DrawingShapes.corners)."""
    p = s['points']

    def mid(a, b):
        return ((a[0] + b[0]) / 2, (a[1] + b[1]) / 2)
    if s['kind'] == 'triangle':
        return [mid(p[0], p[1]), tuple(p[2]), tuple(p[3])]
    if s['kind'] == 'diamond':
        return [mid(p[0], p[1]), mid(p[1], p[2]), mid(p[2], p[3]), mid(p[3], p[0])]
    return [tuple(q) for q in p]


def ellipse_points(s, count=72):
    """The ellipse inside a frame, as points round it (DrawingShapes.ellipsePoints)."""
    p = s['points']
    m = ((p[0][0] + p[2][0]) / 2, (p[0][1] + p[2][1]) / 2)
    u = ((p[1][0] - p[0][0]) / 2, (p[1][1] - p[0][1]) / 2)
    w = ((p[3][0] - p[0][0]) / 2, (p[3][1] - p[0][1]) / 2)
    return [(m[0] + u[0] * math.cos(t) + w[0] * math.sin(t), m[1] + u[1] * math.cos(t) + w[1] * math.sin(t))
            for t in (k / count * 2 * math.pi for k in range(count))]


def arrow_head(tip, start, size):
    """An arrow's two barbs' ends at `tip` (DrawingShapes.head)."""
    dx, dy = tip[0] - start[0], tip[1] - start[1]
    length = math.hypot(dx, dy)
    if not length:
        return tip, tip
    h = min(max(14, size * 4.5), length * 0.45)
    ux, uy = dx / length, dy / length
    a = math.radians(28)
    turned = [(ux * math.cos(b) - uy * math.sin(b), ux * math.sin(b) + uy * math.cos(b)) for b in (a, -a)]
    return tuple((tip[0] - t[0] * h, tip[1] - t[1] * h) for t in turned)


def shape_outline(s):
    """The outline as polylines, closed ones ending where they began (DrawingShapes.outline)."""
    p = [tuple(q) for q in s['points']]
    kind = s['kind']
    if kind == 'ellipse':
        ring = ellipse_points(s)
        return [ring + ring[:1]]
    if kind == 'polyline':
        return [p]
    if kind in SHAPE_LINES:
        out = [[p[0], p[1]]]
        if kind != 'line':
            a, b = arrow_head(p[1], p[0], s['size'])
            out.append([a, p[1], b])
        if kind == 'arrows':
            a, b = arrow_head(p[0], p[1], s['size'])
            out.append([a, p[0], b])
        return out
    c = shape_corners(s)
    return [c + c[:1]]


def poly_path(points, close=False):
    d = f'M{fmt(points[0][0])} {fmt(points[0][1])}' + ''.join(f'L{fmt(x)} {fmt(y)}' for x, y in points[1:])
    return d + ('Z' if close else '')


def shape_svg(s, dark):
    """A shape as SVG: its fill (as see-through as the highlighter), then its outline."""
    parts = []
    if s.get('fill'):
        loop = ellipse_points(s) if s['kind'] == 'ellipse' else shape_corners(s)
        parts.append(f'<path d="{poly_path(loop, True)}" fill="{stroke_color(s["fill"], dark)}" fill-opacity="{0.45 if dark else 0.35}"/>')
    if s['size'] > 0:
        cap, join = ('butt', 'miter') if is_closed(s['kind']) else ('round', 'round')
        d = ''.join(poly_path(line) for line in shape_outline(s))
        parts.append(f'<path d="{d}" fill="none" stroke="{stroke_color(s["color"], dark)}" stroke-width="{fmt(s["size"])}" '
                     f'stroke-linecap="{cap}" stroke-linejoin="{join}"/>')
    return ''.join(parts)


# Tape patterns: white over the tape's colour, fixed to the page (DrawingTape.draw).
TAPE_PATTERN_SVG = {
    'stripes': '<pattern id="wol-tape-stripes" width="7.07" height="10" patternUnits="userSpaceOnUse" patternTransform="rotate(45)">'
               '<rect width="2.5" height="10" fill="#fff" fill-opacity="0.42"/></pattern>',
    'dots': '<pattern id="wol-tape-dots" width="10" height="10" patternUnits="userSpaceOnUse">'
            '<circle cx="5" cy="5" r="1.8" fill="#fff" fill-opacity="0.42"/></pattern>',
    'grid': '<pattern id="wol-tape-grid" width="10" height="10" patternUnits="userSpaceOnUse">'
            '<path d="M0 5H10M5 0V10" stroke="#fff" stroke-opacity="0.42" stroke-width="1.5"/></pattern>',
}


def tape_svg(t, dark):
    """A tape, down (hiding what's under it): its colour, and its pattern over it."""
    d = poly_path(t['points'])
    look = f'fill="none" stroke-width="{fmt(t["size"])}" stroke-linecap="butt" stroke-linejoin="round"'
    out = f'<path d="{d}" {look} stroke="{stroke_color(t["color"], dark)}"/>'
    if t.get('pattern'):
        out += f'<path d="{d}" {look} stroke="url(#wol-tape-{t["pattern"]})"/>'
    return out


def paper_svg(paper, width, height, rule):
    """The paper's lines, grid or dots (round ends of lines with no length: one dot each)."""
    if paper == 'dotted':
        across = len(range(LINE_GAP, width, LINE_GAP))
        rows = [f'M{LINE_GAP} {y}h0' + f'm{LINE_GAP} 0h0' * (across - 1) for y in range(LINE_GAP, height, LINE_GAP)] if across else []
        return (f'<path d="{"".join(rows)}" stroke="{rule}" stroke-width="{DOT_RADIUS * 2}" stroke-linecap="round" fill="none"/>'
                if rows else '')
    lines = [f'M0 {y}H{width}' for y in range(LINE_GAP, height, LINE_GAP)]
    if paper == 'grid':
        lines += [f'M{x} 0V{height}' for x in range(LINE_GAP, width, LINE_GAP)]
    return f'<path d="{"".join(lines)}" stroke="{rule}" stroke-width="1" fill="none"/>'


def drawing_words(drawing):
    """All the words pasted into a drawing, a blank line between texts."""
    return '\n\n'.join(t['text'] for t in drawing.get('texts', []) if 'photo' not in t)


# A verse quote's last line, as Add to note writes it (VerseCards.swift `referenceLine`).
VERSE_QUOTE = re.compile(r'^((?:[1-3] )?[A-Z][A-Za-z]+(?: (?:of )?[A-Z][A-Za-z]+)*) (\d{1,3}):(\d{1,3})(?:\s?[–-]\s?(\d{1,3}))? \(NASB95\)$')
MAP_BOOKS = 3  # books (with the note's own) that make a page of verse quotes a map (VerseMaps.least)


def verse_quote(text):
    """The verse a text box quotes ({book, chapter, start, end, reference}), or None: words, then a
    line naming one passage and NASB95, as the native app's Add to note and Copy write them."""
    lines = text.split('\n')
    while lines and not lines[-1].strip():
        lines.pop()
    if len(lines) < 2:
        return None
    match = VERSE_QUOTE.match(lines[-1].strip())
    if not match or not '\n'.join(lines[:-1]).strip():
        return None
    book, chapter, start, end = match[1], int(match[2]), int(match[3]), int(match[4] or match[3])
    if chapter < 1 or start < 1 or end < start:
        return None
    return dict(book=book, chapter=chapter, start=start, end=end,
                reference=f'{book} {chapter}:{start}' + (f'–{end}' if end != start else ''))


def verse_cards(drawing):
    """The page's verse quotes, each with whether it shows as a card and whether that's folded."""
    found = []
    for t in drawing.get('texts', []):
        quote = verse_quote(t['text'])
        if quote:
            found.append(dict(reference=quote['reference'], book=quote['book'], card=bool(t.get('card')), folded=bool(t.get('folded'))))
    return found


def map_books(cards, own_book=None):
    """The books a note's verse quotes come from, its own verse's book first (VerseMaps.books)."""
    books = [own_book] if own_book else []
    for c in cards:
        if c['book'] not in books:
            books.append(c['book'])
    return books


def xml_text(s):
    return s.replace('&', '&amp;').replace('<', '&lt;').replace('>', '&gt;')


def render_svg(drawing, theme='light'):
    dark = theme == 'dark'
    paper, rule = PAPER_COLORS['dark' if dark else 'light']
    width, height = drawing['width'], drawing['height']
    parts = [f'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {width} {height}" width="{width}" height="{height}">',
             f'<rect width="{width}" height="{height}" fill="{paper}"/>']
    if drawing['paper'] != 'plain':
        parts.append(paper_svg(drawing['paper'], width, height, rule))
    tapes = drawing.get('tapes', [])
    patterns = sorted({t['pattern'] for t in tapes if t.get('pattern')})
    if patterns:
        parts.append('<defs>' + ''.join(TAPE_PATTERN_SVG[p] for p in patterns) + '</defs>')
    # Shapes lie on the paper under everything else.
    parts += [shape_svg(s, dark) for s in drawing.get('shapes', [])]
    # Text boxes lie on the paper, under the ink, unless brought to the front.
    texts = drawing.get('texts', [])
    parts += [text_svg(t, dark) for t in texts if not t.get('front')]
    for stroke in drawing['strokes']:
        color = stroke_color(stroke['color'], dark)
        if stroke['tool'] == 'pencil':
            parts.append(pencil_svg(stroke, color))
            continue
        opacity = f' opacity="{0.45 if dark else 0.35}"' if stroke['tool'] == 'marker' else ''
        group = [f'<g fill="none" stroke="{color}" stroke-linecap="round" stroke-linejoin="round"{opacity}>']
        # A dashed or dotted line, as its pieces.
        for points in dash_pieces(stroke):
            dot, runs = stroke_runs(dict(stroke, points=points))
            if dot:
                group.append(f'<circle cx="{fmt(dot[0])}" cy="{fmt(dot[1])}" r="{fmt(max(dot[2], 0.5))}" fill="{color}" stroke="none"/>')
            group += [f'<path d="{d}" stroke-width="{fmt(w)}"/>' for w, d in runs]
        parts.append(''.join(group) + '</g>')
    parts += [text_svg(t, dark) for t in texts if t.get('front')]
    # Tape over everything, hiding it.
    parts += [tape_svg(t, dark) for t in tapes]
    return ''.join(parts) + '</svg>'
