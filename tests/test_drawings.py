import io
import json
import sqlite3
import threading
import unittest
import urllib.error
import urllib.request
from contextlib import closing
from http.server import HTTPServer
import test_store as fixture
from server import cli
from server.app import Handler
from server.documents import study_document
from server.drafts import propose_edit, propose_note
from server.drawings import (check_drawing, dark_shade, dash_pieces, drawing_words, from_files, as_files, is_crop, pen_width, pencil_runs, references,
                             render_svg, save_drawing, stroke_runs, text_layout, text_lines)
from server.mcp import call_tool
from server.store import ARCHIVE_VERSION, SCHEMA_VERSION, connect, export_study, import_source, restore_study, save_note, write_archive


def sketch(**extra):
    return {'v': 1, 'width': 1000, 'height': 400, 'paper': 'lined',
            'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[10, 10, 0.2], [40.04, 20, 0.5], [80, 30.26, 0.9]]},
                        {'tool': 'marker', 'color': 'gold', 'size': 18, 'points': [[100, 100, 0.5], [300, 100, 0.5]]},
                        {'tool': 'pen', 'color': 'red', 'size': 3, 'points': [[500, 200, 0.5]]}], **extra}


def ref(ident):
    return f'![Handwritten note](drawing:{ident})'


class DrawingTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def test_drawings_are_checked_and_stored_canonically(self):
        clean = check_drawing(sketch())
        self.assertEqual(clean['strokes'][0]['points'][1], [40.0, 20, 0.5])
        self.assertEqual(clean['strokes'][0]['points'][2], [80, 30.3, 0.9])
        self.assertEqual(check_drawing(json.loads(json.dumps(clean))), clean)
        bad = [None, [], {**sketch(), 'v': 2}, {**sketch(), 'width': 800}, {**sketch(), 'height': 50}, {**sketch(), 'paper': 'dots'},
               {**sketch(), 'strokes': []}, {**sketch(), 'extra': 1},
               {**sketch(), 'strokes': [{'tool': 'spray', 'color': 'ink', 'size': 4, 'points': [[1, 1, 0.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': '#f00', 'size': 4, 'points': [[1, 1, 0.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 99, 'points': [[1, 1, 0.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': []}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[1, 500, 0.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[1, 1, 1.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[1, 1, float('nan')]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': True, 'points': [[1, 1, 0.5]]}]},
               {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [['1', 1, 0.5]]}]}]
        for drawing in bad:
            with self.subTest(drawing=str(drawing)[:80]), self.assertRaises(ValueError):
                check_drawing(drawing)
        many = {**sketch(), 'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 2, 'points': [[1, 1, 0.5]] * 5000}] * 81}
        with self.assertRaisesRegex(ValueError, 'too detailed'):
            check_drawing(many)

    def test_a_zone_page_keeps_ink_past_its_edge_and_never_clamps(self):
        # Lane study-board-zones (the native app's DrawingFormat.checkedZone): a zone page 400 by 300,
        # ink past every edge, read back unchanged; past one sheet round it, refused, never moved.
        zone = {'v': 1, 'width': 400, 'height': 300, 'paper': 'zone',
                'strokes': [{'tool': 'pen', 'color': 'ink', 'size': 4, 'points': [[-120, 50, 0.5], [210.3, 150, 0.5], [455, 320.5, 0.5]]}],
                'texts': [{'x': -50, 'y': 20, 'width': 200, 'size': 24, 'color': 'ink', 'text': 'Blessed'}],
                'shapes': [{'kind': 'rect', 'points': [[350, 250], [520, 250], [520, 380], [350, 380]], 'color': 'blue', 'size': 3}],
                'tapes': [{'color': 'gold', 'size': 24, 'points': [[100, 290], [100, 420]]}]}
        clean = check_drawing(zone)
        self.assertEqual([p[:2] for p in clean['strokes'][0]['points']], [[-120, 50], [210.3, 150], [455, 320.5]])
        self.assertEqual(clean['texts'][0]['x'], -50)
        self.assertEqual(clean['shapes'][0]['points'], zone['shapes'][0]['points'])
        self.assertEqual(clean['tapes'][0]['points'], [[100, 290], [100, 420]])
        self.assertEqual(check_drawing(json.loads(json.dumps(clean))), clean)
        far = json.loads(json.dumps(zone)); far['strokes'][0]['points'].append([12000.5, 10, 0.5])
        high = json.loads(json.dumps(zone)); high['shapes'][0]['points'][0] = [10, -24000.5]
        small = {**zone, 'width': 199}
        ordinary = {**zone, 'paper': 'plain', 'width': 1000}  # an ordinary page still refuses -120
        # The zone's papers (Keep all tools): lined, grid and dotted zones too; no other "zone-" name.
        for paper in ('zone-lined', 'zone-grid', 'zone-dotted'):
            self.assertEqual(check_drawing({**zone, 'paper': paper})['strokes'][0]['points'][0][:2], [-120, 50])
        for bad in (far, high, small, ordinary, {**zone, 'paper': 'zone-ruled'}):
            with self.subTest(bad=str(bad)[:60]), self.assertRaises(ValueError):
                check_drawing(bad)

    def test_brush_pencil_and_line_styles(self):
        # The native app's brush pen, pencil and dashed or dotted lines (2026-10-08): checked, kept
        # only when set (a solid stroke stays as before), and drawn as DrawingStyles.swift draws them.
        drawing = sketch()
        drawing['strokes'] += [
            {'tool': 'brush', 'color': 'blue', 'size': 4, 'points': [[10, 300, 0.1], [60, 300, 0.9]], 'dash': 'dashed'},
            {'tool': 'pencil', 'color': '#4b5563', 'size': 3, 'points': [[0, 50, 0.2], [10, 50, 0.25], [20, 50, 0.9], [30, 55, 0.9]]},
            {'tool': 'pen', 'color': 'ink', 'size': 2, 'points': [[0, 380, 0.5], [10, 380, 0.5], [20, 380, 0.5]], 'dash': 'dotted'},
        ]
        clean = check_drawing(drawing)
        self.assertEqual([s.get('dash') for s in clean['strokes']], [None, None, None, 'dashed', None, 'dotted'])
        self.assertEqual(list(clean['strokes'][3]), ['tool', 'color', 'size', 'points', 'dash'])  # the native app's key order
        self.assertNotIn('dash', json.dumps(clean['strokes'][:3]))
        self.assertEqual(check_drawing(json.loads(json.dumps(clean))), clean)
        for stroke in ({'tool': 'marker', 'color': 'gold', 'size': 9, 'points': [[1, 1, 0.5]], 'dash': 'dashed'},
                       {'tool': 'pencil', 'color': 'ink', 'size': 3, 'points': [[1, 1, 0.5]], 'dash': 'dotted'},
                       {'tool': 'pen', 'color': 'ink', 'size': 3, 'points': [[1, 1, 0.5]], 'dash': 'wavy'},
                       {'tool': 'pen', 'color': 'ink', 'size': 3, 'points': [[1, 1, 0.5]], 'dash': None},
                       {'tool': 'crayon', 'color': 'ink', 'size': 3, 'points': [[1, 1, 0.5]]}):
            with self.subTest(stroke=stroke), self.assertRaises(ValueError):
                check_drawing({**sketch(), 'strokes': [stroke]})
        # The brush follows pressure far more than the pen; the pencil a little.
        self.assertEqual(pen_width('brush', 4, 0), 0.32)
        self.assertAlmostEqual(pen_width('brush', 4, 1), 6.8)
        self.assertEqual((pen_width('pencil', 4, 0), pen_width('pencil', 4, 1)), (3.0, 5.0))
        # Widths round halves to even, as src/drawing.ts and DrawingStyles.swift do: 4.25 is drawn 4.
        hard = {'tool': 'brush', 'color': 'ink', 'size': 2.5, 'points': [[0, 0, 1], [10, 0, 1]]}
        self.assertEqual(stroke_runs(hard), (None, [(4.0, 'M0 0L10 0')]))
        # Dashes 2.5 sizes long every 5.5 sizes along the stroke, cut in proportion; dots every 2.5 sizes.
        line = {'tool': 'pen', 'color': 'ink', 'size': 2, 'points': [[0, 0, 0.5], [10, 0, 0.5], [20, 0, 0.5]], 'dash': 'dashed'}
        self.assertEqual(dash_pieces(line), [[[0, 0, 0.5], [5.0, 0.0, 0.5]], [[11.0, 0.0, 0.5], [16.0, 0.0, 0.5]]])
        self.assertEqual(dash_pieces(dict(line, dash='dotted')), [[[0, 0, 0.5]], [[5.0, 0.0, 0.5]], [[10, 0, 0.5]], [[15.0, 0.0, 0.5]], [[20, 0, 0.5]]])
        bend = {'tool': 'brush', 'color': 'ink', 'size': 1, 'points': [[0, 0, 0.2], [2, 0, 0.4], [2, 4, 0.8]], 'dash': 'dashed'}
        self.assertEqual(dash_pieces(bend), [[[0, 0, 0.2], [2, 0, 0.4], [2.0, 0.5, 0.45]], [[2.0, 3.5, 0.75], [2, 4, 0.8]]])
        self.assertEqual(dash_pieces(dict(line, dash=None)), [line['points']])
        # The pencil's runs keep a pressure to a tenth, each with its width and darkness.
        dot, runs = pencil_runs(clean['strokes'][4])
        self.assertIsNone(dot)
        self.assertEqual([(round(w, 4), a, len(p)) for w, a, p in runs], [(2.55, 0.42, 2), (3.15, 0.66, 2), (3.6, 0.84, 2)])
        self.assertEqual(pencil_runs({'tool': 'pencil', 'color': 'ink', 'size': 3, 'points': [[5, 5, 0.5]]})[0], (5, 5, 1.5, 0.6))
        svg = render_svg(clean)
        # The pencil: a soft line, then streaks to either side of it and along it, broken.
        self.assertIn('<path d="M0 50L10 50" stroke-width="2.55" stroke-opacity="0.19" stroke-linecap="round"/>', svg)
        self.assertIn('<path d="M0 49.3L10 49.3" stroke-width="0.87" stroke-opacity="0.23" stroke-dasharray="1.6 0.5 0.9 0.4 2.2 0.6 0.7 0.5"/>', svg)
        self.assertIn('<path d="M19.5 50.9L29.5 55.9" stroke-width="1.22" stroke-opacity="0.46" stroke-dasharray="2 0.6 0.8 0.5 1.4 0.4 0.6 0.7"/>', svg)
        self.assertEqual(svg.count('<circle cx="'), 1 + 5)  # the red dot, and five dots in the dotted line
        self.assertIn('<circle cx="15" cy="380" r="0.8" fill="#1f2a25" stroke="none"/>', svg)
        brush = svg[svg.index('stroke="#2f6fb5"'):]
        self.assertNotIn('opacity', brush[:brush.index('</g>')])  # the brush is as solid as a pen
        self.assertIn('<path d="M10 300L20 300"', brush)  # its first dash, 10 units long
        self.assertIn('<path d="M32 300L42 300"', brush)

    def test_pages_given_room_at_the_sides(self):
        # The native drawing box adds room on any side (2026-10-05): up to 6000 wide, points across it.
        wide = sketch(width=1600)
        wide['strokes'][2]['points'] = [[1500, 200, 0.5]]
        clean = check_drawing(wide)
        self.assertEqual((clean['width'], clean['strokes'][2]['points']), (1600, [[1500, 200, 0.5]]))
        self.assertTrue(render_svg(clean).startswith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1600 400" width="1600"'))
        self.assertEqual(check_drawing(sketch(width=6000))['width'], 6000)
        for width in (999, 6001, 1000.5, True, '1600', None):
            with self.subTest(width=width), self.assertRaisesRegex(ValueError, 'width'):
                check_drawing(sketch(width=width))
        past = sketch(width=1600)
        past['strokes'][2]['points'] = [[1700, 200, 0.5]]
        with self.assertRaisesRegex(ValueError, 'point'):
            check_drawing(past)

    def test_pages_grown_past_the_old_height(self):
        # The native app's lane tall-pages (2026-11-21): a page up to 24000 units tall (6000 before),
        # points and text boxes all the way down it; the width stays 6000 at most.
        tall = sketch(height=24000)
        tall['strokes'][2]['points'] = [[500, 23990, 0.5], [520, 24000, 0.5]]
        tall['texts'] = [{'x': 40, 'y': 8000, 'width': 300, 'size': 24, 'color': 'ink', 'text': 'Low on a long page', 'height': 9000}]
        clean = check_drawing(tall)
        self.assertEqual((clean['height'], clean['strokes'][2]['points'][-1], clean['texts'][0]['y'], clean['texts'][0]['height']),
                         (24000, [520, 24000, 0.5], 8000, 9000))
        self.assertTrue(render_svg(clean).startswith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 24000"'))
        self.assertEqual(check_drawing(json.loads(json.dumps(clean))), clean)
        for height in (99, 24001, 30000, 6000.5, True, '12000', None):
            with self.subTest(height=height), self.assertRaisesRegex(ValueError, 'height must be 100–24000'):
                check_drawing(sketch(height=height))
        past = sketch(height=12000)
        past['strokes'][2]['points'] = [[500, 12001, 0.5]]
        with self.assertRaisesRegex(ValueError, 'point'):
            check_drawing(past)
        with self.assertRaisesRegex(ValueError, 'width'):
            check_drawing(sketch(width=6001, height=24000))

    def test_svg_follows_pressure_theme_and_paper(self):
        drawing = check_drawing(sketch())
        dot, runs = stroke_runs(drawing['strokes'][0])
        self.assertIsNone(dot)
        self.assertGreater(runs[-1][0], runs[0][0])  # pressing harder draws a wider line
        self.assertEqual(stroke_runs(drawing['strokes'][1])[1], [(18, 'M100 100L300 100')])  # markers keep their width
        x, y, r = stroke_runs(drawing['strokes'][2])[0]  # a tap is a dot
        self.assertEqual((x, y, round(r, 4)), (500, 200, 1.2375))
        light, dark = render_svg(drawing), render_svg(drawing, 'dark')
        self.assertTrue(light.startswith('<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1000 400"'))
        self.assertIn('#1f2a25', light)
        self.assertIn('#e6ede8', dark)
        self.assertIn('fill="#fffdf8"', light)
        self.assertIn('M0 40H1000', light)  # lined paper
        self.assertIn('opacity="0.35"', light)
        self.assertNotIn('<script', light + dark)

    def test_custom_colours_from_the_native_presets(self):
        # The native app's colour presets keep any colour as lowercase hex (2026-10-05).
        drawing = check_drawing({**sketch(), 'strokes': [{'tool': 'pen', 'color': '#1e40af', 'size': 4, 'points': [[1, 1, 0.5]]},
                                                          {'tool': 'marker', 'color': '#f472b6', 'size': 20, 'points': [[5, 5, 0.5]]}]})
        self.assertEqual([s['color'] for s in drawing['strokes']], ['#1e40af', '#f472b6'])
        for bad in ['#1E40AF', '#1e40a', '1e40af', '#1e40afff', None, 7]:
            with self.assertRaisesRegex(ValueError, 'colour'):
                check_drawing({**sketch(), 'strokes': [{'tool': 'pen', 'color': bad, 'size': 4, 'points': [[1, 1, 0.5]]}]})
        # The same dark-paper shades as the native app (DrawingToolsTests) and src/drawing.ts.
        self.assertEqual([dark_shade(c) for c in ['#000000', '#1e40af', '#ca8a04', '#f472b6']],
                         ['#f2f2f2', '#92a7ec', '#fdd581', '#f472b6'])
        light, dark = render_svg(drawing), render_svg(drawing, 'dark')
        self.assertIn('stroke="#1e40af"', light)
        self.assertIn('stroke="#92a7ec"', dark)
        self.assertIn('stroke="#f472b6"', dark)

    def test_words_pasted_onto_the_page(self):
        # The native app pastes words onto the page (2026-10-06): a verse copied with its reference.
        words = 'Grace, and more grace, for all of it.\nExample 2:4 (NASB95)'
        pasted = sketch(texts=[{'x': 40, 'y': 60.04, 'width': 600, 'size': 24, 'color': 'ink', 'text': words}])
        clean = check_drawing(pasted)
        self.assertEqual(clean['texts'], [{'x': 40, 'y': 60.0, 'width': 600, 'size': 24, 'color': 'ink', 'text': words}])
        self.assertNotIn('texts', check_drawing(sketch()))  # left out when there are none
        self.assertEqual(check_drawing({**sketch(), 'strokes': [], 'texts': clean['texts']})['strokes'], [])  # words alone are enough
        text = clean['texts'][0]
        bad = [{**text, 'text': ''}, {**text, 'text': '  \n '}, {**text, 'text': 'x' * 5001}, {**text, 'size': 4}, {**text, 'size': 121},
               {**text, 'width': 39}, {**text, 'x': 1001}, {**text, 'y': 401}, {**text, 'color': 'mauve'}, {**text, 'extra': 1},
               {k: v for k, v in text.items() if k != 'size'}, {**text, 'x': float('nan')}, 'words']
        for t in bad:
            with self.subTest(text=str(t)[:60]), self.assertRaises(ValueError):
                check_drawing(sketch(texts=[t]))
        for drawing in [{**sketch(), 'strokes': [], 'texts': []}, sketch(texts={}), sketch(texts=[text] * 201)]:
            with self.subTest(drawing=str(drawing)[-40:]), self.assertRaises(ValueError):
                check_drawing(drawing)
        # Lines break between words at the box's width, as DrawingTexts does (Palatino's widths).
        self.assertEqual(text_lines({**text, 'width': 300}), ['Grace, and more grace, for', 'all of it.', 'Example 2:4 (NASB95)'])
        self.assertEqual(text_lines({**text, 'text': 'Unbreakablewordhere\n\nend', 'width': 100}),
                         ['Unbreak', 'ablewor', 'dhere', '', 'end'])
        self.assertEqual(drawing_words(clean), words)
        light, dark = render_svg(check_drawing(sketch(texts=[{**text, 'text': 'A < B & C\nExample 2:4'}]))), render_svg(clean, 'dark')
        self.assertIn('<tspan x="40" y="81.6">A &lt; B &amp; C</tspan><tspan x="40" y="111.6">Example 2:4</tspan>', light)
        self.assertIn('font-family="Palatino', light)
        self.assertIn('fill="#e6ede8"', dark)
        self.assertLess(light.index('<text'), light.index('<g fill="none"'))  # under the ink
        # The native archive writes drawings exactly as check_drawing does (StudyExport.serverJSON).
        native = ('{"v":1,"width":1000,"height":400,"paper":"lined","strokes":[{"tool":"pen","color":"ink","size":4.0,'
                  '"points":[[10.0,10.0,0.5],[20.0,20.0,0.5]]}],"texts":[{"x":40.0,"y":60.5,"width":600.0,"size":24.0,'
                  '"color":"ink","text":"Grace \\u201cand\\u201d peace \\u2014 \\u00e9t\\u00e9\\n\\"Quoted\\" \\\\ back\\tslash '
                  '\\ud83d\\ude00\\nExample 2:4 (NASB95)"}]}')
        self.assertEqual(json.dumps(check_drawing(json.loads(native)), separators=(',', ':')), native)
        # Through a note, the archive and a restore.
        ident = save_drawing(self.db, {'drawing': pasted})['id']
        note = save_note(self.db, {**self.anchor, 'body': ref(ident)})
        out = io.StringIO()
        cli.main(['--data-home', str(self.root / 'data'), 'note', note['id'][:8]], out, io.StringIO())
        self.assertIn('Pasted onto the page: Grace, and more grace, for all of it. / Example 2:4 (NASB95)', out.getvalue())
        export = export_study(self.db)
        archive = self.root / 'data/Archive'
        write_archive(self.db, archive)
        self.assertIn('Example 2:4 (NASB95)</tspan>', (archive / f'Drawings/{ident}.svg').read_text())
        target = connect(self.root / 'restored')
        try:
            import_source(target, self.source)
            restore_study(target, json.loads(json.dumps(export)))
            self.assertEqual(export_study(target)['drawings'], export['drawings'])
        finally:
            target.close()
        self.assertTrue(note['id'])

    def test_photo_box(self):
        # A photo put on the page (the native app's PagePhotos.swift, 2026-10-29): empty words and a
        # photo's uid, kept last; no words to search; drawn as a grey box (its bytes are in page_photos).
        photo = {'x': 40, 'y': 60, 'width': 300, 'size': 24, 'color': 'ink', 'text': '', 'padding': 0, 'height': 200,
                 'photo': '0b5c3f1e-1111-4222-8333-944455556666'}
        words = {'x': 40, 'y': 400, 'width': 300, 'size': 24, 'color': 'ink', 'text': 'Grace'}
        clean = check_drawing({**sketch(), 'strokes': [], 'texts': [photo, words]})
        self.assertEqual(list(clean['texts'][0]), ['x', 'y', 'width', 'size', 'color', 'text', 'padding', 'height', 'photo'])
        self.assertEqual(drawing_words(clean), 'Grace')
        self.assertIn('#ebebeb', render_svg(clean))
        for bad in ({**photo, 'photo': 'X'}, {**photo, 'photo': photo['photo'].upper()}, {**photo, 'text': 'Grace'},
                    {**photo, 'card': True}, {k: v for k, v in photo.items() if k != 'photo'}):
            with self.assertRaises(ValueError):
                check_drawing({**sketch(), 'strokes': [], 'texts': [bad]})

    def test_photo_crop(self):
        # A photo's crop (the native app's PhotoCrop.swift, 2026-10-31): x, y pairs 0-1 over the whole
        # photo, after the photo's uid; four corners only as a Rectangle; it must keep something.
        photo = {'x': 40, 'y': 60, 'width': 300, 'size': 24, 'color': 'ink', 'text': '', 'padding': 0, 'height': 200,
                 'photo': '0b5c3f1e-1111-4222-8333-944455556666'}
        rect = [0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.8]
        loop = [0.2, 0.2, 0.8, 0.25, 0.85, 0.7, 0.5, 0.9, 0.15, 0.6]
        for crop in (rect, loop):
            clean = check_drawing({**sketch(), 'strokes': [], 'texts': [{**photo, 'crop': crop}]})['texts'][0]
            self.assertEqual(list(clean)[-2:], ['photo', 'crop'])
            self.assertEqual(clean['crop'], crop)
        # Whole numbers come back as the native app writes them (0.0, 1.0).
        whole = check_drawing({**sketch(), 'strokes': [], 'texts': [{**photo, 'crop': [0, 0, 1, 0, 1, 0.5, 0, 0.5]}]})['texts'][0]
        self.assertEqual(json.dumps(whole['crop']), '[0.0, 0.0, 1.0, 0.0, 1.0, 0.5, 0.0, 0.5]')
        words = {'x': 40, 'y': 400, 'width': 300, 'size': 24, 'color': 'ink', 'text': 'Grace'}
        for bad in ({**photo, 'crop': rect[:-1]}, {**photo, 'crop': rect[:6]}, {**photo, 'crop': [0.9, 0.2, 0.1, 0.2, 0.1, 0.8, 0.9, 0.8]},
                    {**photo, 'crop': [0.1, 0.2, 0.9, 0.25, 0.9, 0.8, 0.1, 0.8]}, {**photo, 'crop': [v * 1.5 for v in rect]},
                    {**photo, 'crop': [0.1, 0.1, 0.3, 0.3, 0.5, 0.5, 0.7, 0.7, 0.9, 0.9]},  # a line: nothing inside
                    {**photo, 'crop': [0.5, 0.5, 0.51, 0.5, 0.51, 0.51, 0.5, 0.51]},  # under 2% across
                    {**photo, 'crop': [0.5] * 1002}, {**photo, 'crop': 'all'}, {**photo, 'crop': [True] * 8},
                    {**words, 'crop': rect}):
            with self.subTest(bad=bad.get('crop')), self.assertRaises(ValueError):
                check_drawing({**sketch(), 'strokes': [], 'texts': [bad]})
        # Exactly 0.04% of the photo is a crop, in whole ten-thousandths as the native app works it
        # (floating point put the two apart there); five decimals aren't.
        self.assertTrue(is_crop([0.08, 0.02, 0.1, 0.02, 0.1, 0.03, 0.1, 0.04, 0.08, 0.04]))
        self.assertFalse(is_crop([0.08, 0.02, 0.1, 0.02, 0.1, 0.03, 0.1, 0.0399, 0.08, 0.0399]))
        self.assertFalse(is_crop([0.1, 0.2, 0.9, 0.2, 0.9, 0.8, 0.1, 0.80001]))
        # The native archive writes it as check_drawing does (PhotoCropTests in the native app).
        native = ('{"v":1,"width":1000,"height":800,"paper":"plain","strokes":[],"texts":[{"x":40.0,"y":60.0,"width":300.0,"size":24.0,'
                  '"color":"ink","text":"","padding":0.0,"height":200.0,"photo":"0b5c3f1e-1111-4222-8333-944455556666",'
                  '"crop":[0.1,0.2,0.9,0.2,0.9,0.8,0.1,0.8]}]}')
        self.assertEqual(json.dumps(check_drawing(json.loads(native)), separators=(',', ':')), native)

    def test_photo_handles(self):
        # A photo's handles (the native app's TextBoxes.swift, lane photo-handles, 2026-12-06): a side
        # crops that edge with a Rectangle crop whose untouched edges are 0 and 1, and Rotate turns
        # the box. The native archive writes it as check_drawing does (PhotoHandlesTests).
        native = ('{"v":1,"width":1000,"height":800,"paper":"plain","strokes":[],"texts":[{"x":160.0,"y":100.0,"width":240.0,'
                  '"size":24.0,"color":"ink","text":"","padding":0.0,"angle":90.0,"height":200.0,'
                  '"photo":"0b5c3f1e-1111-4222-8333-c40900000077","crop":[0.2,0.0,1.0,0.0,1.0,1.0,0.2,1.0]}]}')
        self.assertEqual(json.dumps(check_drawing(json.loads(native)), separators=(',', ':')), native)
        photo = {'x': 100, 'y': 100, 'width': 300, 'size': 24, 'color': 'ink', 'text': '', 'padding': 0, 'height': 200,
                 'photo': '0b5c3f1e-1111-4222-8333-c40900000077'}
        # The edges a side handle can leave: exactly 2% kept, the top 5% of a tall screenshot, a turn
        # come round past 180, a box at the page's top left and one far down a grown page.
        for box in ({**photo, 'crop': [0, 0, 0.02, 0, 0.02, 1, 0, 1]}, {**photo, 'crop': [0, 0, 1, 0, 1, 0.05, 0, 0.05]},
                    {**photo, 'angle': -170}, {**photo, 'angle': 180}, {**photo, 'x': 0, 'y': 0},
                    {**photo, 'y': 23600, 'crop': [0, 0, 1, 0, 1, 0.8, 0, 0.8]}):
            with self.subTest(box=box):
                check_drawing({**sketch(), 'height': 24000, 'strokes': [], 'texts': [box]})
        with self.assertRaises(ValueError):
            check_drawing({**sketch(), 'strokes': [], 'texts': [{**photo, 'angle': 190}]})

    def test_text_box_styles(self):
        # GoodNotes' formatting for text boxes (2026-10-06): each key only when it isn't the default.
        base = {'x': 40, 'y': 60, 'width': 500, 'size': 28, 'color': 'blue', 'text': 'Grace and peace'}
        styled = {**base, 'font': 'modern', 'bold': True, 'italic': True, 'underline': True, 'strike': True, 'align': 'justify',
                  'spacing': 1.5, 'list': 'number', 'fill': '#fff3b0', 'border': 'ink', 'borderWidth': 2, 'radius': 12, 'padding': 20,
                  'shadow': True, 'angle': 12.5, 'height': 300, 'front': True, 'locked': True}
        clean = check_drawing({**sketch(), 'strokes': [], 'texts': [styled]})['texts'][0]
        self.assertEqual(list(clean), ['x', 'y', 'width', 'size', 'color', 'text', 'font', 'bold', 'italic', 'underline', 'strike', 'align',
                                       'spacing', 'list', 'fill', 'border', 'borderWidth', 'radius', 'padding', 'shadow', 'angle', 'height',
                                       'front', 'locked'])
        # Defaults are left out, so a plain box is stored as before.
        plain = {**base, 'font': 'classic', 'align': 'left', 'spacing': 1.25, 'angle': 0, 'borderWidth': 0, 'radius': 0, 'padding': 16}
        self.assertEqual(check_drawing({**sketch(), 'texts': [plain]})['texts'][0], base)
        for bad in [{'bold': False}, {'font': 'comic'}, {'align': 'middle'}, {'list': ''}, {'spacing': 0.5}, {'angle': 181},
                    {'height': -1}, {'fill': 'mauve'}, {'shadow': 1}, {'colour': 'ink'}, {'padding': 61}, {'radius': -1},
                    {'borderWidth': 21}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check_drawing({**sketch(), 'texts': [{**base, **bad}]})
        # The native archive writes them as check_drawing does (TextBoxesTests in the native app).
        native = ('{"v":1,"width":1000,"height":800,"paper":"plain","strokes":[],"texts":[{"x":40.0,"y":60.0,"width":500.0,"size":28.0,'
                  '"color":"blue","text":"Grace and peace","font":"modern","bold":true,"italic":true,"underline":true,"strike":true,'
                  '"align":"justify","spacing":1.5,"list":"number","fill":"#fff3b0","border":"ink","borderWidth":2.0,"radius":12.0,'
                  '"padding":20.0,"shadow":true,"angle":12.5,"height":300.0,"front":true,"locked":true}]}')
        self.assertEqual(json.dumps(check_drawing(json.loads(native)), separators=(',', ':')), native)
        # Laid out as the native app lays it out: lines, list markers, right alignment.
        lines = text_layout({**base, 'width': 300, 'size': 24, 'text': 'One two three four five six seven eight\n\nNext',
                             'list': 'bullet', 'align': 'right'})
        self.assertEqual([l['text'] for l in lines], ['One two three four five', 'six seven eight', '', 'Next'])
        self.assertEqual([l['marker'] for l in lines], ['•', None, None, '•'])
        self.assertEqual([round(l['baseline'], 1) for l in lines], [21.6, 51.6, 81.6, 111.6])
        # Drawn turned, bold and justified, its fill under its words, over the ink when in front.
        svg = render_svg(check_drawing({**sketch(), 'texts': [styled]}))
        self.assertIn('transform="rotate(12.5 ', svg)
        self.assertIn('font-weight="bold" font-style="italic" text-decoration="underline line-through"', svg)
        self.assertIn('fill="#fff3b0"', svg)
        self.assertIn('rx="12', svg)
        self.assertIn('stroke-width="2', svg)
        self.assertIn('text-anchor="end">1.</tspan>', svg)
        self.assertGreater(svg.index('<text'), svg.index('<g fill="none"'), 'in front of the ink')
        behind = render_svg(check_drawing({**sketch(), 'texts': [{**base, 'align': 'justify', 'width': 200,
                                                                   'text': 'Grace and peace to you all from God'}]}))
        self.assertIn('word-spacing="', behind)
        self.assertLess(behind.index('<text'), behind.index('<g fill="none"'), 'under the ink')

    def test_a_verse_number_hangs_beside_its_words(self):
        # A verse put on the page (PagePassage.swift, 2026-10-17): its number in the box's left margin,
        # in bold, the words and the reference under the last verse in line beside it.
        verse = {'x': 40, 'y': 56, 'width': 580, 'size': 23.3, 'color': '#000000', 'font': 'modern', 'spacing': 1.17, 'verseNumber': True,
                 'text': '13 Grace, and more grace, for all of it, and grace again for every day that comes after this one.\nExample 1:13 (NASB95)'}
        kept = check_drawing({**sketch(), 'texts': [verse]})['texts'][0]
        self.assertIs(kept['verseNumber'], True)
        for bad in (False, 1):  # stored only when set, as the other flags are
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check_drawing({**sketch(), 'texts': [{**verse, 'verseNumber': bad}]})
        # The same lines as VersesOnPageTests.testAVerseNumberHangsBesideItsWords in the native app.
        lines = text_layout(verse)
        self.assertEqual([l['text'] for l in lines], ['Grace, and more grace, for all of it, and grace again',
                                                      'for every day that comes after this one.', 'Example 1:13 (NASB95)'])
        self.assertEqual([l['marker'] for l in lines], ['13', None, None])
        self.assertEqual({round(l['x'], 2) for l in lines}, {37.28})
        # Without the flag the number is a word like any other; a first word that isn't a number doesn't hang.
        plain = {k: v for k, v in verse.items() if k != 'verseNumber'}
        self.assertEqual([l['marker'] for l in text_layout(plain)], [None, None, None])
        self.assertEqual(text_layout(plain)[0]['text'], '13 Grace, and more grace, for all of it, and grace again')
        self.assertEqual(text_layout({**verse, 'text': 'Grace first\nExample 1:13 (NASB95)'})[0]['marker'], None)
        self.assertEqual(text_layout({**verse, 'list': 'number'})[0]['marker'], '13', 'a list gives way to the verse')
        svg = render_svg(check_drawing({**sketch(), 'texts': [verse]}))
        self.assertIn('x="69.1" y="76" text-anchor="end" font-weight="bold">13</tspan>', svg)

    def test_shapes_tape_and_dotted_paper(self):
        # The native app's Shapes and Tape tools (2026-10-08): checked, canonical, left out when none.
        self.assertNotIn('shapes', check_drawing(sketch()))
        self.assertNotIn('tapes', check_drawing(sketch()))
        # Byte for byte what the native archive writes (TapeShapesTests.testTheArchiveWritesThemAsPythonDoes).
        native = ('{"v":1,"width":1000,"height":400,"paper":"dotted","strokes":[],"shapes":[{"kind":"ellipse","points":[[100.0,100.0],'
                  '[300.0,100.0],[300.0,200.0],[100.0,200.0]],"color":"blue","size":3.0,"fill":"#fef08a"},{"kind":"arrows","points":'
                  '[[400.0,50.0],[600.5,150.0]],"color":"red","size":4.0}],"tapes":[{"color":"#f9a8d4","pattern":"stripes","size":32.0,'
                  '"points":[[50.0,300.0],[500.0,300.0]]},{"color":"gold","size":30.0,"points":[[110.0,150.0],[290.0,150.0]]}]}')
        clean = check_drawing(json.loads(native))
        self.assertEqual(json.dumps(clean, separators=(',', ':')), native)
        # A page of tape and shapes alone is a drawing; an empty one isn't.
        self.assertEqual(check_drawing({**json.loads(native), 'shapes': []})['tapes'], clean['tapes'])
        with self.assertRaisesRegex(ValueError, 'Draw something'):
            check_drawing({**json.loads(native), 'shapes': [], 'tapes': []})
        shape = {'kind': 'rect', 'points': [[10, 10], [110, 10], [110, 60], [10, 60]], 'color': 'ink', 'size': 2}
        tape = {'color': 'blue', 'size': 20, 'points': [[10, 10], [200, 10]]}
        ok = check_drawing(sketch(shapes=[{**shape, 'size': 0, 'fill': 'gold'}, {**shape, 'kind': 'polygon', 'points': shape['points'][:3]}],
                                  tapes=[{**tape, 'pattern': ''}]))
        self.assertEqual(ok['shapes'][0], {**shape, 'size': 0, 'fill': 'gold'})
        self.assertEqual(ok['tapes'][0], tape, 'a solid tape keeps no pattern')
        bad = [{'shapes': [{**shape, 'kind': 'star'}]}, {'shapes': [{**shape, 'points': shape['points'][:3]}]},
               {'shapes': [{**shape, 'kind': 'line'}]}, {'shapes': [{**shape, 'size': 31}]}, {'shapes': [{**shape, 'size': 0}]},
               {'shapes': [{**shape, 'fill': 'mauve'}]}, {'shapes': [{**shape, 'kind': 'polyline', 'fill': 'gold'}]},
               {'shapes': [{**shape, 'points': [[10, 10, 0.5]] * 4}]}, {'shapes': [{**shape, 'points': [[10, 900]] * 4}]},
               {'shapes': [{**shape, 'angle': 4}]}, {'tapes': [{**tape, 'pattern': 'plaid'}]}, {'tapes': [{**tape, 'size': 2}]},
               {'tapes': [{**tape, 'points': [[10, 10]]}]}, {'tapes': [{**tape, 'hidden': True}]}, {'tapes': [{**tape, 'color': '#FFF'}]},
               {'shapes': {}}, {'tapes': [shape]}]
        for extra in bad:
            with self.subTest(extra=str(extra)[:90]), self.assertRaises(ValueError):
                check_drawing(sketch(**extra))
        # Drawn on the paper under everything (a fill as see-through as the highlighter), tape over
        # everything with its pattern; dotted paper as round dots where the grid's lines would cross.
        light, dark = render_svg(clean), render_svg(clean, 'dark')
        self.assertIn('stroke-width="4" stroke-linecap="round" fill="none"', light)
        self.assertIn('<path d="M40 40h0m40 0h0', light)
        self.assertIn('fill="#fef08a" fill-opacity="0.35"', light)
        self.assertIn('fill-opacity="0.45"', dark)
        self.assertIn('<pattern id="wol-tape-stripes"', light)
        self.assertNotIn('wol-tape-dots', light, 'only the patterns used')
        self.assertIn('stroke="url(#wol-tape-stripes)"', light)
        self.assertLess(light.index('fill-opacity="0.35"'), light.index('stroke="#f9a8d4"'), 'shapes under, tape over')
        arrows = light[light.index('stroke="#c0392b"') - 200:light.index('stroke="#c0392b"')]
        self.assertEqual(arrows.count('M'), 3, 'a line and a head at each end')
        inked = render_svg(check_drawing({**json.loads(native), 'strokes': sketch()['strokes']}))
        self.assertLess(inked.index('<g fill="none"'), inked.index('stroke="#f9a8d4"'), 'tape over the ink')
        self.assertGreater(inked.index('<g fill="none"'), inked.index('fill-opacity="0.35"'), 'shapes under the ink')

    def test_notes_keep_their_drawings_through_revisions_archive_and_restore(self):
        first = save_drawing(self.db, {'drawing': sketch()})['id']
        second = save_drawing(self.db, {'drawing': sketch(paper='grid')})['id']
        unsaved = save_drawing(self.db, {'drawing': sketch(paper='plain')})['id']  # inserted, never kept in a note
        with self.assertRaisesRegex(ValueError, 'never saved'):
            save_note(self.db, {**self.anchor, 'body': ref('00000000-0000-0000-0000-000000000000')})
        note = save_note(self.db, {**self.anchor, 'body': 'Before\n\n' + ref(first)})
        edited = save_note(self.db, {'id': note['id'], 'base_revision': note['revision'], 'body': 'Before\n\n' + ref(second)})
        self.assertNotEqual(note['revision'], edited['revision'])
        export = export_study(self.db)
        self.assertEqual(export['schema_version'], ARCHIVE_VERSION)
        self.assertEqual({d['id'] for d in export['drawings']}, {first, second})  # history keeps the first one
        archive = self.root / 'data/Archive'
        write_archive(self.db, archive)
        self.assertTrue((archive / f'Drawings/{first}.svg').read_text().startswith('<svg'))
        self.assertFalse((archive / f'Drawings/{unsaved}.svg').exists())
        note_file = (archive / f"Notes/{note['id']}.md").read_text()
        self.assertIn(f'![Handwritten note](../Drawings/{second}.svg)', note_file)
        self.assertEqual(from_files(as_files(ref(second))), ref(second))
        target = connect(self.root / 'restored')
        try:
            import_source(target, self.source)
            restore_study(target, json.loads(json.dumps(export)))
            self.assertEqual(export_study(target)['drawings'], export['drawings'])
            broken = json.loads(json.dumps(export))
            broken['drawings'] = broken['drawings'][:1]
            other = connect(self.root / 'broken')
            try:
                import_source(other, self.source)
                with self.assertRaisesRegex(ValueError, 'missing drawing'):
                    restore_study(other, broken)
                self.assertEqual(other.execute('SELECT COUNT(*) FROM notes').fetchone()[0], 0)  # nothing half-restored
            finally:
                other.close()
        finally:
            target.close()

    def test_documents_drafts_and_cli_handle_drawings(self):
        ident = save_drawing(self.db, {'drawing': sketch()})['id']
        note = save_note(self.db, {**self.anchor, 'body': 'Look:\n\n' + ref(ident)})
        doc = study_document(self.db, {'items': [{'type': 'note', 'id': note['id']}]})
        self.assertIn('![Handwritten note](data:image/svg+xml;base64,', doc['markdown'])
        self.assertIn(ref(ident), doc['sections'][0]['entries'][0]['body'])
        meta = dict(model='claude-test', request='Tidy the note')
        with self.assertRaisesRegex(ValueError, 'never saved'):
            propose_edit(self.db, dict(note_id=note['id'], body='x ' + ref('11111111-1111-1111-1111-111111111111'), **meta))
        with self.assertRaisesRegex(ValueError, 'never saved'):
            propose_note(self.db, dict(**self.anchor, body=ref('11111111-1111-1111-1111-111111111111'), **meta))
        propose_edit(self.db, dict(note_id=note['id'], body='Look again:\n\n' + ref(ident), **meta))
        home = str(self.root / 'data')
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', home, 'note', note['id'][:8], '--json'], out, io.StringIO()), 0)
        self.assertEqual([(d['id'], d['strokes']) for d in json.loads(out.getvalue())['drawings']], [(ident, 3)])
        out = io.StringIO()
        cli.main(['--data-home', home, 'note', note['id'][:8]], out, io.StringIO())
        self.assertIn(f'[handwritten drawing {ident}: 3 strokes', out.getvalue())
        out = io.StringIO()
        cli.main(['--data-home', home, 'note', note['id'], '--markdown'], out, io.StringIO())
        edited = self.root / 'note.md'
        edited.write_text(out.getvalue().replace('Look:', 'Look closely:'))
        out = io.StringIO()
        self.assertEqual(cli.main(['--data-home', home, 'import-note', str(edited), '--model', 'm', '--request', 'r', '--json'],
                                  out, io.StringIO()), 0)
        body = self.db.execute('SELECT body FROM drafts WHERE id=?', (json.loads(out.getvalue())['id'],)).fetchone()[0]
        self.assertEqual(body, 'Look closely:\n\n' + ref(ident))  # the file's picture link goes back to the drawing
        target = self.root / 'drawing.svg'
        self.assertEqual(cli.main(['--data-home', home, 'drawing', ident[:8], '-o', str(target)], io.StringIO(), io.StringIO()), 0)
        self.assertTrue(target.read_text().startswith('<svg'))
        result = call_tool(self.root / 'data', 'get_note', {'id': note['id']})['structuredContent']
        self.assertEqual(result['drawings'][0]['id'], ident)
        self.assertEqual(references(result['body']), [ident])

    def test_verse_cards_and_maps(self):
        # Verse cards (the native app's VerseCards.swift): "card" and "folded" are kept, only when
        # true, and a page that never had a card is stored as before.
        quote = lambda words, reference, y, **flags: {'x': 40, 'y': y, 'width': 900, 'size': 23.3, 'color': '#000000',
                                                      'text': f'{words}\n{reference} (NASB95)', **flags}
        texts = [quote('Grace and gracious words.', 'Example 1:4', 60, card=True, folded=True),
                 quote('Other words.', 'Romans 8:28', 300, card=True), quote('More words.', 'Titus 3:12–13', 500),
                 {'x': 40, 'y': 700, 'width': 300, 'size': 23.3, 'color': 'ink', 'text': 'See Acts 17:26 (NASB95) too'}]
        clean = check_drawing({**sketch(), 'height': 900, 'texts': texts})
        self.assertEqual([(t.get('card'), t.get('folded')) for t in clean['texts']], [(True, True), (True, None), (None, None), (None, None)])
        for bad in [{'card': False}, {'folded': 1}]:
            with self.subTest(bad=bad), self.assertRaises(ValueError):
                check_drawing({**sketch(), 'texts': [{**texts[2], **bad}]})
        native = ('{"v":1,"width":1000,"height":800,"paper":"plain","strokes":[],"texts":[{"x":40.0,"y":60.0,"width":500.0,"size":23.3,'
                  '"color":"#000000","text":"Words.\\nExample 1:4 (NASB95)","font":"modern","card":true,"folded":true}]}')
        self.assertEqual(json.dumps(check_drawing(json.loads(native)), separators=(',', ':')), native)
        # Which boxes quote a verse: Add to note's shape, not a reference typed in words.
        from server.drawings import verse_quote, verse_cards
        self.assertEqual(verse_quote('Words.\n1 Corinthians 13:4–7 (NASB95)')['reference'], '1 Corinthians 13:4–7')
        self.assertIsNone(verse_quote('Example 1:4 (NASB95)'))
        self.assertIsNone(verse_quote('Words.\nExample 1:4 (ESV)'))
        self.assertEqual([c['reference'] for c in verse_cards(clean)], ['Example 1:4', 'Romans 8:28', 'Titus 3:12–13'])
        # wol note and get_note list the cards and say the note is a map: Example (its own), Romans, Titus.
        ident = save_drawing(self.db, {'drawing': clean})['id']
        note = save_note(self.db, {**self.anchor, 'body': 'Why does God bring certain people?\n\n' + ref(ident)})
        result = call_tool(self.root / 'data', 'get_note', {'id': note['id']})['structuredContent']
        self.assertEqual(result['drawings'][0]['verse_cards'][0], dict(reference='Example 1:4', book='Example', card=True, folded=True))
        self.assertEqual(result['map'], dict(is_map=True, books=['Example', 'Romans', 'Titus']))
        out = io.StringIO()
        cli.main(['--data-home', str(self.root / 'data'), 'note', note['id'][:8]], out, io.StringIO())
        self.assertIn('Verses pasted: Example 1:4 (card, folded), Romans 8:28 (card), Titus 3:12–13', out.getvalue())
        self.assertIn('A map: verses from Example, Romans, Titus', out.getvalue())
        two = save_drawing(self.db, {'drawing': {**sketch(), 'texts': texts[:1]}})['id']
        small = save_note(self.db, {**self.anchor, 'body': ref(two)})
        self.assertFalse(call_tool(self.root / 'data', 'get_note', {'id': small['id']})['structuredContent']['map']['is_map'])

    def test_v6_upgrade_adds_drawings_with_a_backup(self):
        save_note(self.db, {**self.anchor, 'body': 'Keep me'})
        with self.db:
            self.db.execute('DROP TABLE drawings')
            self.db.execute('PRAGMA user_version=6')
        self.db.close()
        self.db = connect(self.root / 'data')
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], SCHEMA_VERSION)
        with closing(sqlite3.connect(self.root / 'data/before-drawings-upgrade.sqlite3')) as backup:
            self.assertEqual(backup.execute('PRAGMA user_version').fetchone()[0], 6)


class DrawingHttpTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp

    def tearDown(self):
        self.server.shutdown()
        self.server.server_close()
        self.thread.join()
        fixture.StoreTests.tearDown(self)

    def serve(self):
        self.server = HTTPServer(('127.0.0.1', 0), Handler)
        self.server.data_home = self.root / 'data'
        self.thread = threading.Thread(target=self.server.serve_forever, daemon=True)
        self.thread.start()
        return f'http://127.0.0.1:{self.server.server_port}/api/'

    def call(self, url, data=None, headers=None):
        request = urllib.request.Request(url, data=json.dumps(data).encode() if data is not None else None,
                                         headers={'Content-Type': 'application/json', 'X-Words-Of-Life': '1'} if headers is None else headers)
        try:
            response = urllib.request.urlopen(request)
        except urllib.error.HTTPError as e:
            response = e
        with response:
            return response.status, response.headers, response.read()

    def test_drawings_over_http(self):
        api = self.serve()
        status, _, body = self.call(api + 'drawings', {'drawing': sketch()})
        self.assertEqual(status, 200)
        ident = json.loads(body)['id']
        self.assertFalse((self.root / 'data/Archive/Drawings').exists())  # not study content until a note keeps it
        status, headers, svg = self.call(api + f'drawing.svg?id={ident}&theme=dark')
        self.assertEqual((status, headers['Content-Type']), (200, 'image/svg+xml'))
        self.assertIn('immutable', headers['Cache-Control'])
        self.assertIn(b'#e6ede8', svg)
        self.assertEqual(json.loads(self.call(api + f'drawing?id={ident}')[2])['paper'], 'lined')
        self.assertEqual(self.call(api + 'drawing?id=nope')[0], 400)
        self.assertEqual(self.call(api + 'drawings', {'drawing': {**sketch(), 'strokes': []}})[0], 400)
        self.assertEqual(self.call(api + 'drawings', {'drawing': sketch()}, {'Content-Type': 'application/json'})[0], 403)
        status, _, body = self.call(api + 'notes', {**self.anchor, 'body': ref(ident)})
        self.assertEqual(status, 200)
        self.assertTrue((self.root / f'data/Archive/Drawings/{ident}.svg').exists())


if __name__ == '__main__':
    unittest.main()
