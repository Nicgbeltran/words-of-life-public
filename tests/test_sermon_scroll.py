"""N4's executable source/adapter contracts; synthetic data only."""
import json
import unittest
from pathlib import Path
from types import SimpleNamespace
from tests import test_store as fixture

ROOT = Path(__file__).resolve().parents[1]


class SermonScrollSourceTests(unittest.TestCase):
    def test_passage_presenter_keeps_one_identity_when_the_scroll_header_reflows(self):
        source=(ROOT/'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        header=source.split('private func header(',1)[1].split('private func passageButton',1)[0]
        self.assertNotIn('ViewThatFits(',header)
        self.assertIn('AnyLayout',header)
        self.assertEqual(header.count('passageButton(sermon)'),1)
        self.assertIn('header(sermon, width: width)',source)
        self.assertIn('content(width: offered.size.width)',source)

    def test_ios_passage_editor_is_presented_by_the_stable_scroll_root(self):
        source=(ROOT/'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        root=source.split('var body: some View',1)[1].split('private func content(',1)[0]
        self.assertIn('#if os(iOS)',root)
        self.assertIn('.sheet(isPresented: $passages)',root)
        self.assertIn('NavigationStack',root)
        chip=source.split('private func passageButton',1)[1].split('private func goField',1)[0]
        # UIKit must not anchor the editor to a control inside the reflowing header.
        self.assertIn('#if os(macOS)',chip)
        self.assertIn('.popover(isPresented: $passages',chip.split('#if os(macOS)',1)[1].split('#endif',1)[0])
        header=source.split('private func header(',1)[1].split('private func passageButton',1)[0]
        self.assertNotIn('.sheet(',header)

    def test_reusable_passage_editor_does_not_force_its_hosts_presentation_style(self):
        source=(ROOT/'native/WordsOfLife/Views/SermonCapture.swift').read_text()
        editor=source.split('struct SermonPassagesEditor:',1)[1].split('struct SermonPassagesField:',1)[0]
        self.assertNotIn('.presentationCompactAdaptation(.popover)',editor)
        # The older drawing-box caller still explicitly keeps its chip popover.
        capture=source.split('private func editor(',1)[1].split('///',1)[0]
        self.assertIn('.presentationCompactAdaptation(.popover)',capture)

    def test_interactive_sermon_journeys_use_real_windows_instead_of_screenshot_scaling(self):
        source=(ROOT/'native/UITests/SermonBoxUITests.swift').read_text()
        self.assertNotIn('launchEnvironment["WOL_WINDOW"]',source)
        self.assertIn('SermonScrollWindow.resize',source)
        self.assertIn('UIDevice.current.userInterfaceIdiom == .pad',source)
        self.assertIn('SermonScrollWindow.multitasking("fullScreenApps")',source)

    def test_real_sermon_windows_restore_full_screen_even_when_windowing_was_already_on(self):
        for filename in ('SermonBoxUITests.swift','SermonWayBackUITests.swift'):
            source=(ROOT/'native/UITests'/filename).read_text()
            with self.subTest(file=filename):
                self.assertIn('usedWindowing = true',source)
                self.assertIn('if usedWindowing { _ = SermonScrollWindow.multitasking("fullScreenApps") }',source)
                self.assertIn('SermonScrollWindow.resize',source)

    def test_strokes_and_typing_capture_the_displayed_leaf_and_page_geometry(self):
        layout=(ROOT/'native/WordsOfLife/Views/SermonScrollLayout.swift').read_text()
        target=layout.split('func target(',1)[1].split('extension SermonScrollBoardLayout',1)[0]
        source=(ROOT/'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        self.assertIn('leafUID: block.leaf',target)
        self.assertIn('geometry: block.pageGeometry',target)
        text=source.split('func captureText()',1)[1].split('private var typingTarget',1)[0]
        self.assertIn('leafUID: target.leafUID',text)
        self.assertIn('geometry: target.geometry',text)

    def test_lifted_strokes_route_by_their_whole_path_on_mac_and_ios(self):
        # Review round 6: a stroke's top alone chose its block, so a path leaving the block
        # (the 20-pt margin, past the right edge, an ascender into the verse above) was
        # converted into negative or >1000 page units that no write can keep.
        view=(ROOT/'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        finish=view.split('func finish(',1)[1].split('static func normalized(',1)[0]
        self.assertIn('layout.route(top:',finish)
        self.assertIn('SermonScrollBoardLayout.bounds(stroke.points)',finish)
        pencil=view.split('func pencil(',1)[1].split('#endif',1)[0]
        self.assertIn('layout.route(top: top, bounds:',pencil)
        self.assertNotIn('layout.target(top, model: model, session: begun.0.session) ?? begun\n            captured.0.erasing = begun.0.erasing',pencil)
        layout=(ROOT/'native/WordsOfLife/Views/SermonScrollLayout.swift').read_text()
        route=layout.split('func route(',1)[1].split('private func words(',1)[0]
        for check in ('bounds.minX >= atTop.1.frame.minX','bounds.maxX <= atTop.1.frame.maxX','bounds.minY >= atTop.1.frame.minY'):
            self.assertIn(check,route)
        self.assertNotIn('clamp',route.lower())
        # Round 7: ink only on a verse the path reaches or nearly does, never 80 ems away.
        words=layout.split('private func words(',1)[1].split('static func normalized(',1)[0]
        self.assertIn('$0.frame.intersects(near)',words)
        # One measure on iOS: the top is the path's own highest point, as on the Mac.
        self.assertIn('path.min { $0[1] < $1[1] }',pencil)
        self.assertLess(pencil.index('let path ='),pencil.index('let top ='))

    def test_scroll_column_is_capped_so_the_finest_pen_is_a_size_the_format_keeps(self):
        # 1000 page units over at most 1000 points: a 1-point pen (DrawingTools' least) is >= 1 unit,
        # so a thin pen on a wide Mac or a landscape iPad is ordinary writing, never kept aside.
        layout=(ROOT/'native/WordsOfLife/Views/SermonScrollLayout.swift').read_text()
        self.assertIn('static let maxColumn: CGFloat = 1000',layout)
        prepare=layout.split('func prepare(',1)[1].split('func target(',1)[0]
        self.assertIn('Self.columnWidth(offeredWidth)',prepare)
        self.assertNotIn('CGRect(x: 20,',prepare,'every block (pages, gaps, printed verses) takes the one centred column')
        # Pages, gaps, printed verses, and the ▶︎ rows above stretches (decision 175).
        self.assertEqual(prepare.count('CGRect(x: left, y: y, width: width'),4)
        tools=(ROOT/'native/WordsOfLife/Model/DrawingTools.swift').read_text()
        for name in ('penRange','ballRange','pencilRange'):
            least=float(tools.split('static let '+name+' = ',1)[1].split('...',1)[0])
            self.assertGreaterEqual(least,1.0,name+' offers a pen finer than the capped column keeps')

    def test_verse_ink_is_drawn_by_one_overlay_above_every_cell(self):
        # Review round 8: a verse's ink drawn in its own cell was painted over by the next cell's
        # paper, and the stacking changed with the scroll direction on iOS.
        board=(ROOT/'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        cell=board.split('final class SermonScrollCell:',1)[1].split('final class SermonScrollInkOverlay',1)[0]
        self.assertNotIn('InkStrokesLayer',cell)
        self.assertNotIn('ScriptureInkLayer.strokes(',cell)
        self.assertIn('insertSubview(cell, belowSubview: inkOverlay)',board)
        self.assertNotIn('insertSubview(cell, belowSubview: canvas)',board)
        self.assertIn('inkOverlay.show(layout.blocks',board)
        erase=board.split('func erased(by path',1)[1].split('func take(',1)[0]
        self.assertIn('for verse in layout.blocks where verse.text != nil',erase)

    def test_ink_begun_on_the_words_is_decided_by_where_it_began(self):
        layout=(ROOT/'native/WordsOfLife/Views/SermonScrollLayout.swift').read_text()
        route=layout.split('func route(',1)[1].split('private func words(',1)[0]
        self.assertLess(route.index('if begun.0.words {'),route.index('bounds.minX >= atTop.1.frame.minX'))

    def test_round9_kept_strokes_stack_and_one_touch_is_one_undo(self):
        pieces=(ROOT/'native/WordsOfLife/Model/SermonScrollPieces.swift').read_text()
        kept=pieces.split('func writeSermonKeptAside(',1)[1].split('func startSermonScroll(',1)[0]
        # Each kept stroke goes below what its page already shows, never over an earlier one.
        self.assertIn('leafElements(leaf, page: page)',kept)
        self.assertIn('SermonScrollKeep.placed(s, top:',kept)
        board=(ROOT/'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        erase=board.split('private func swept(',1)[1].split('func erased(by path',1)[0]
        self.assertEqual(erase.count('input.erase('),1,'one eraser touch is one undo step')
        overlay=board.split('final class SermonScrollInkOverlay',1)[1].split('final class SermonScrollBoard',1)[0]
        self.assertIn('chapters[key] ??',overlay,'each chapter\'s ink is fetched once per layout')
        self.assertIn('func reveal(',overlay)
        visible=board.split('func visible()',1)[1].split('func pencil(',1)[0]
        self.assertIn('inkOverlay.reveal(',visible)
        layout=(ROOT/'native/WordsOfLife/Views/SermonScrollLayout.swift').read_text()
        route=layout.split('func route(',1)[1].split('private func words(',1)[0]
        self.assertIn('atTop.1.id == begun.1.id',route)

    def test_a_stroke_its_place_cannot_keep_never_holds_the_queue(self):
        source=(ROOT/'native/WordsOfLife/Model/SermonScrollPieces.swift').read_text()
        flush=source.split('func flush() -> Bool',1)[1].split('func erase(',1)[0]
        self.assertIn('SermonScrollKeep.problem(next)',flush)
        self.assertLess(flush.index('SermonScrollKeep.problem(next)'),flush.index('writeSermonLeaf('))
        self.assertIn('writeSermonKeptAside(sermon, stroke: next',flush)
        # Round 7: a stroke already written any of the three ways is never written again.
        self.assertLess(flush.index('sermonStrokeWritten(next.uid)'),flush.index('SermonScrollKeep.problem(next)'))
        for name in ('func writeSermonLeaf(','func writeSermonKeptAside('):
            body=source.split(name,1)[1].split('\n    }',1)[0]
            self.assertIn('sermonStrokeWritten(',body,name)
        written=source.split('func sermonStrokeWritten(',1)[1].split('\n    }',1)[0]
        self.assertIn('"sermon-lift/"',written); self.assertIn('"sermon-kept/"',written)
        keep=source.split('enum SermonScrollKeep',1)[1].split('/// Accepted PencilKit bytes',1)[0]
        # The same checks the writes run, never a second copy of their limits.
        self.assertIn('StrokeOps.paginateLeaf(',keep)
        self.assertIn('ScriptureInks.checked(',keep)
        kept=source.split('func writeSermonKeptAside(',1)[1].split('func startSermonScroll(',1)[0]
        self.assertIn('try requireHistoryNow()',kept)
        self.assertIn('context.rollback()',kept)
        self.assertIn('SermonScrollKeep.line(',kept)

    def test_recovered_writing_loads_only_into_its_own_sermons_scroll(self):
        source=(ROOT/'native/WordsOfLife/Model/SermonScrollPieces.swift').read_text()
        recover=source.split('func recover(in folder',1)[1].split('private func checkpoint()',1)[0]
        self.assertNotIn('pending = recovery.strokes',recover)
        self.assertIn('$0.session == session',recover)
        self.assertIn('$0.target.session == session',recover)
        checkpoint=source.split('private func checkpoint()',1)[1].split('func saveText()',1)[0]
        self.assertIn('waiting.strokes',checkpoint,'another sermon\'s waiting writing would be dropped from the copy')

    def test_trashed_sermon_scroll_and_refused_chip_are_not_dead_ends(self):
        view=(ROOT/'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        missing=view.split('sermon.deletedAt == nil else {',1)[1].split('return AnyView(VStack(spacing: 0)',1)[0]
        self.assertIn('model.closeMissingSermonScroll()',missing)
        root=view.split('var body: some View',1)[1].split('private func content(',1)[0]
        self.assertIn('sermonPassagesProblem',root)
        source=(ROOT/'native/WordsOfLife/Model/SermonScrollPieces.swift').read_text()
        close=source.split('func closeMissingSermonScroll()',1)[1].split('func showSermonsPage(',1)[0]
        self.assertIn('setAside(session: uid)',close)
        self.assertNotIn('flushSermonScroll?()',close)

    def test_older_device_route_moved_to_the_sermons_tab(self):
        tab = (ROOT / 'native/WordsOfLife/Views/SermonBoxTab.swift').read_text()
        self.assertIn('.accessibilityIdentifier("leaf.olderDevice")',tab)
        self.assertIn('guard let old = model.actions.legacyNoteDrawings(item.note).first',tab)

    def test_phone_sermon_requests_leave_their_menu_callback_before_presenting(self):
        reader = (ROOT / 'native/WordsOfLife/Views/ReaderView.swift').read_text()
        phone = reader.split('private var phoneBarActions:', 1)[1].split('private var chapterActions:', 1)[0]
        self.assertIn('DispatchQueue.main.async { [weak model] in model?.sermonButton() }', phone)
        root = (ROOT / 'native/WordsOfLife/Views/RootView.swift').read_text()
        self.assertNotIn('.confirmationDialog("Sermon now"', root, 'no question between the button and the page')

    def test_mac_editor_is_anchored_to_its_chip_and_rejected_submit_keeps_focus(self):
        source = (ROOT / 'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        chip = source.split('private func passageButton', 1)[1].split('private func goField', 1)[0]
        self.assertIn('.popover(isPresented: $passages, attachmentAnchor: .rect(.bounds), arrowEdge: .top)', chip)
        field = (ROOT / 'native/WordsOfLife/Views/SermonCapture.swift').read_text().split('struct SermonPassagesField:', 1)[1]
        self.assertIn('.onSubmit { commit(keepingFocus: true) }', field)
        self.assertIn('if keepingFocus', field)
        self.assertIn('DispatchQueue.main.async', field)
        self.assertIn('if presented { focused = true }', field)

    def test_scroll_printed_cells_have_a_clear_background(self):
        source = (ROOT / 'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text().split('final class SermonScrollCell:', 1)[1]
        self.assertIn('isOpaque = false', source)
        self.assertIn('backgroundColor = .clear', source)

    def test_scroll_container_identifier_does_not_replace_control_identifiers(self):
        source = (ROOT / 'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        # SwiftUI propagates an ancestor's identifier onto the text field and buttons on iOS.
        self.assertNotIn('.accessibilityIdentifier("sermonScroll")', source)
        self.assertIn('scroll.setAccessibilityIdentifier("sermonScroll")', source)
        self.assertIn('scroll.accessibilityIdentifier = "sermonScroll"', source)
        for identifier in ('sermonGoTo', 'sermonScrollPage', 'sermonScrollDone', 'sermonMainPassage', 'sermonScrollFinger'):
            self.assertIn(f'.accessibilityIdentifier("{identifier}")', source)
        for identifier in ('sermonScrollPen', 'sermonScrollHighlighter', 'sermonScrollEraser', 'sermonScrollLasso'):
            self.assertIn(f'id: "{identifier}"', source)

    def test_sermon_page_ui_opens_the_box_rather_than_the_retired_scroll(self):
        source = (ROOT / 'native/UITests/SermonPageUITests.swift').read_text()
        self.assertNotIn('sermonScrollDone', source)
        self.assertNotIn('app.buttons["sermonScrollPage"]', source)
        self.assertIn('app.buttons["saveAndClose"]', source)
        self.assertIn('app.buttons["sermonPageBackToWriting"]', source)

    def test_resume_ui_checks_reader_after_done_closes_the_tab(self):
        source = (ROOT / 'native/UITests/SermonExtrasUITests.swift').read_text()
        resume = source.split('func testTheResumeCardContinuesTheSermon()', 1)[1]
        self.assertIn('done.tap()', resume)
        self.assertLess(resume.index('done.tap()'), resume.index('"the reader isn\'t'))
        self.assertIn('back.tap()', resume)

    def test_scroll_finger_button_exposes_its_selected_state(self):
        source = (ROOT / 'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        self.assertIn('Button { model.scriptureInk.fingerDraws.toggle() }', source)
        self.assertIn('.accessibilityAddTraits(model.scriptureInk.fingerDraws ? .isSelected : [])', source)
        self.assertIn('.accessibilityValue(model.scriptureInk.fingerDraws ? "On" : "Off")', source)

    def test_scroll_keeps_the_full_passage_editor(self):
        source = (ROOT / 'native/WordsOfLife/Views/SermonScroll.swift').read_text()
        self.assertIn('SermonPassagesEditor(sermon: sermon)', source)
        self.assertIn('sermonScrollGo(chip.passage.formatted', source)

    def test_scroll_has_native_host_and_single_canvas(self):
        path = ROOT / 'native/WordsOfLife/Views/SermonScroll.swift'
        self.assertTrue(path.exists(), 'Sermon now needs its scroll')
        source = path.read_text() + (ROOT / 'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        self.assertIn('PageCanvas()', source)
        self.assertIn('NSViewRepresentable', source)
        self.assertIn('UIViewRepresentable', source)
        self.assertNotIn('.gesture(', source)

    def test_sermon_migration_has_checked_backup(self):
        self.assertTrue('Study.n4-backup' in (ROOT / 'native/WordsOfLife/Model/Store.swift').read_text())

    def test_writing_into_is_not_restored_or_used_as_a_target(self):
        source = (ROOT / 'native/WordsOfLife/App/WritingInto.swift').read_text()
        self.assertFalse('defaults.set(writingInto' in source)
        self.assertTrue('var noteForNewWriting: String? { nil }' in source)


class SermonScrollReadTests(unittest.TestCase):
    setUp = fixture.StoreTests.setUp
    tearDown = fixture.StoreTests.tearDown

    def test_both_sermon_command_spellings_render_the_scroll(self):
        import io
        from server import cli
        self.seed()
        for spelling in ('my-sermons','sermon'):
            with self.subTest(command=spelling):
                out,err=io.StringIO(),io.StringIO()
                self.assertEqual(cli.main(['--data-home',str(self.root/'data'),spelling,self.sermon_id,'--scroll'],out,err),0,err.getvalue())
                self.assertIn('"scroll"',out.getvalue())
                result=json.loads(out.getvalue())
                self.assertIn('scroll',result['sermon'])
                self.assertEqual([s['id'] for s in result['sermon']['scroll']['stretches']],['drop-a','drop-b'])

    def test_scroll_start_and_drops_compare_mixed_timestamp_precision(self):
        from server import native, sermon_scroll
        self.seed()
        sermon = self.study['sermon_study']['sermons'][0]
        sermon['started_at'] = '2026-10-05T10:01:00.123Z'
        pieces = self.study['writing_pieces']
        a = next(p for p in pieces if p['id'] == 'drop-a')
        b = next(p for p in pieces if p['id'] == 'drop-b')
        a['created_at'] = '2026-10-05T10:01:00.123456789Z'
        b['created_at'] = '2026-10-05T10:01:00.123Z'
        self.study['writing_pieces'] = [a, b]
        native.write_book_study(self.root / 'data', self.study)
        scroll = sermon_scroll.read(self.root / 'data', sermon)
        self.assertEqual(scroll['started_at'], sermon['started_at'])
        self.assertEqual([s['id'] for s in scroll['stretches']], ['drop-b', 'drop-a'])

    def test_local_sermon_move_is_not_a_new_note_copy(self):
        from server import leaves
        stroke = dict(tool='pen', color='blue', size=4, points=[[100, 40, .5], [150, 60, .5]])
        other = dict(stroke, points=[[200, 40, .5], [250, 60, .5]])
        elements = [dict(id='x', kind='stroke', body=stroke), dict(id='z', kind='stroke', body=other)]
        def piece(uid, note, values, replaces):
            return dict(id=uid, note_id=note, place_id='shared-leaf', place_kind='leaf', space='drawing-1000',
                        session_id='session', page_id='page', elements=values, replaces=replaces,
                        page_geometry=dict(width=1300, height=700, paper='grid'))
        moved = dict(id='moved-x', kind='stroke', body=other)
        study = dict(sermon_study=dict(sermons=[dict(id='session')], notes=[dict(id='legacy')]),
            writing_leaves=[dict(id='shared-leaf', kind='sermon', session_id='session', resource='NASB95',
                                 book='Example', chapter=1, after_verse=2)],
            writing_pieces=[piece('original', 'legacy', elements, {}), piece('move', None, [moved], {'moved-x': ['x']})],
            writing_changes=[dict(id='erase-z', place_id='shared-leaf', action='remove', element_ids=['z']),
                             dict(id='move-x', place_id='shared-leaf', action='remove', element_ids=['x'], by_piece='move')])
        page = leaves.project(study, session='session')[0]['pages'][0]
        self.assertEqual(page['elements'], [moved])
        self.assertEqual((page['width'], page['height']), (1300, 700))
        self.assertEqual(page['bounds'], [198, 38, 252, 62])
        self.assertEqual(page['elements'][0]['body']['size'] * 650 / page['width'], 2)

    def test_shared_sermon_leaf_excludes_only_proven_copy_seeds(self):
        import hashlib
        from server import leaves
        for shared in (False, True):
            with self.subTest(shared_drawing=shared):
                a = '00000001-0000-0000-0000-000000000001'
                b = a if shared else '00000002-0000-0000-0000-000000000001'
                drawing = dict(v=1, width=1300, height=700, paper='grid', strokes=[
                    dict(tool='pen', color='red', size=8, points=[[40, 40.1, .5], [52, 50.1, .5]])])
                def page(note, root):
                    return 'sermon-page/' + hashlib.sha256((note + chr(1) + root).encode()).hexdigest()
                original = next(leaves._legacy_elements(drawing, 'original-note', a))
                copied = next(leaves._legacy_elements(drawing, 'copy-note', b))
                def piece(uid, note, root, elements, source):
                    return dict(id=uid, note_id=note, place_id='shared-leaf', place_kind='leaf', space='drawing-1000',
                                session_id='session', page_id=page(note, root), elements=elements, source_record_id=source,
                                page_geometry=dict(width=1300, height=700, paper='grid'))
                study = dict(
                    sermon_study=dict(sermons=[dict(id='session')],
                        notes=[dict(id=n, resource='session:session', revision=n+'-head') for n in ('original-note', 'copy-note')],
                        revisions=[dict(id=n+'-head', note_id=n, body=f'![Page](drawing:{root})')
                                   for n, root in [('original-note', a), ('copy-note', b)]]),
                    drawings=[dict(id=root, data=drawing) for root in {a, b}],
                    writing_leaves=[dict(id='shared-leaf', kind='sermon', session_id='session', resource='NASB95', book='Example', chapter=1, after_verse=2)],
                    writing_pieces=[piece('original', 'original-note', a, [original], 'leaf-revision/original-note-head'),
                                    piece('copy', 'copy-note', b, [copied], 'leaf-revision/copy-note-head')],
                    writing_changes=[dict(id='erase', place_id='shared-leaf', action='remove', element_ids=[original['id']])])
                result = leaves.project(study, session='session')[0]
                kept = next(p for p in result['pages'] if p['id'] == page('copy-note', b))
                self.assertEqual(kept['elements'], [] if shared else [copied])
                if not shared:
                    self.assertEqual((kept['width'], kept['height']), (1300, 700))
                    self.assertEqual(kept['bounds'], [36, 36.1, 56, 54.1])
                    self.assertEqual(kept['elements'][0]['body']['size'] * 650 / kept['width'], 4)
                # Fresh sermon writing is not a copy merely because it looks like the seed.
                fresh = dict(copied, id='fresh-independent-lift')
                study['writing_pieces'].append(piece('fresh', 'copy-note', b, [fresh], 'sermon-lift/new'))
                kept = next(p for p in leaves.project(study, session='session')[0]['pages'] if p['id'] == page('copy-note', b))
                self.assertIn(fresh, kept['elements'])

    def read_scroll(self):
        from server import cli
        return cli.cmd_my_sermons(self.db, SimpleNamespace(sermon=self.sermon_id, templates=False,
            trash=False, search=None, scroll=True), self.root / 'data')['sermon']['scroll']

    def seed(self):
        from server.native import write_book_study
        study = json.loads((ROOT / 'tests/fixtures/native-export.json').read_text())
        self.sermon_id = study['sermon_study']['sermons'][0]['id']
        study['writing_pieces'] = [p for p in study['writing_pieces'] if not p.get('session_id')]
        study['writing_leaves'] = [l for l in study['writing_leaves'] if not l.get('session_id')]
        self.study = study
        for uid, at in [('drop-b', '2026-10-05T10:02:00Z'), ('drop-a', '2026-10-05T10:01:00Z')]:
            study['writing_pieces'].append(dict(id=uid, place_kind='scroll', place_id=self.sermon_id,
                resource='NASB95', book='Example', chapter=1, start=1, end=1, space='word-em',
                session_id=self.sermon_id, page_id=None, created_at=at, replaces={}, elements=[
                    dict(id=uid + '-verse', kind='verse', body=dict(book='Example', chapter=1, verse=1))]))
        write_book_study(self.root / 'data', study)

    def test_repeated_drops_are_in_time_order_not_citation_order(self):
        self.seed()
        scroll = self.read_scroll()
        self.assertEqual([s['id'] for s in scroll['stretches'] if s.get('drop')], ['drop-a', 'drop-b'])

    def test_removed_drop_keeps_its_stretch_and_restores(self):
        from server.native import write_book_study
        self.seed()
        self.study['writing_changes'].append(dict(id='remove-drop', place_id=self.sermon_id, action='remove',
            element_ids=['drop-a-verse'], created_at='2026-10-05T10:03:00Z'))
        write_book_study(self.root / 'data', self.study)
        first = next(s for s in self.read_scroll()['stretches'] if s['id'] == 'drop-a')
        self.assertTrue(first['removed'])
        self.study['writing_changes'].append(dict(id='restore-drop', place_id=self.sermon_id, action='restore',
            undoes='remove-drop', created_at='2026-10-05T10:04:00Z'))
        write_book_study(self.root / 'data', self.study)
        self.assertFalse(next(s for s in self.read_scroll()['stretches'] if s['id'] == 'drop-a')['removed'])

    def test_kept_aside_page_lists_under_the_stretch_it_was_written_in(self):
        # Swift's sermonStretches follows kept/<hash>/<page written on>; wol must list it there too.
        from server.native import write_book_study
        self.seed()
        row = self.study['writing_leaves'][0]
        row['session_id'] = self.sermon_id; row['kind'] = 'sermon'
        for piece in self.study['writing_pieces']:
            if piece.get('place_id') == row['id']:
                piece['session_id'] = self.sermon_id; piece['note_id'] = None; piece['page_id'] = 'kept/0a1b2c/drop-a'
        write_book_study(self.root / 'data', self.study)
        stretches = {s['id']: s for s in self.read_scroll()['stretches']}
        self.assertIn('kept/0a1b2c/drop-a', [p['id'] for p in stretches['drop-a']['pages']])
        self.assertNotIn('start', stretches)

    def test_trashed_source_page_is_hidden_and_restorable(self):
        from server import leaves
        self.seed()
        row = self.study['writing_leaves'][0]
        row['session_id'] = self.sermon_id; row['kind'] = 'sermon'
        note = self.study['sermon_study']['notes'][0]
        for piece in self.study['writing_pieces']:
            if piece.get('place_id') == row['id']:
                piece['session_id'] = self.sermon_id; piece['note_id'] = note['id']
        note['deleted_at'] = '2026-10-05T12:00:00Z'
        self.assertFalse(leaves.project(self.study, session=self.sermon_id)[0]['pages'])
        note['deleted_at'] = None
        self.assertTrue(leaves.project(self.study, session=self.sermon_id)[0]['pages'])

    def test_erasing_one_identical_occurrence_keeps_the_other(self):
        import copy
        from server import leaves
        self.seed()
        row = self.study['writing_leaves'][0]
        row['session_id'] = self.sermon_id; row['kind'] = 'sermon'
        note = self.study['sermon_study']['notes'][0]
        pieces = [p for p in self.study['writing_pieces'] if p.get('place_id') == row['id']]
        first = pieces[0]; e = first['elements'][0]
        first['elements'] = [e, dict(copy.deepcopy(e), id='second-identical')]
        for piece in pieces:
            piece['session_id'] = self.sermon_id; piece['note_id'] = note['id']; piece['source_record_id'] = 'leaf-revision/synthetic'
        self.study['writing_changes'].append(dict(id='erase-one', place_id=row['id'], action='remove', element_ids=[e['id']]))
        ids = [e['id'] for page in leaves.project(self.study, session=self.sermon_id)[0]['pages'] for e in page['elements']]
        self.assertIn('second-identical', ids)
        self.assertNotIn(e['id'], ids)

    def test_main_only_word_ink_is_live_and_history_remove_is_exact(self):
        import copy
        from server.native import write_book_study
        self.seed()
        self.study['writing_pieces'] = [p for p in self.study['writing_pieces'] if p.get('place_kind') != 'scroll']
        ink = self.study['scripture_ink']['inks'][0]
        p = copy.deepcopy(next(p for p in self.study['writing_pieces'] if p['place_kind'] == 'words'))
        p.update(id='sermon-word', place_id=ink['id'], session_id=self.sermon_id, page_id='start', note_id=None)
        p['elements'] = [dict(id='word-A',kind='stroke',body=dict(color='blue',width=.2,points=[[0,0,.5],[1,1,.5]]))]
        self.study['writing_pieces'].append(p)
        write_book_study(self.root / 'data', self.study)
        start = next(s for s in self.read_scroll()['stretches'] if s['id'] == 'start')
        self.assertEqual(start['words'][0]['elements'][0]['id'], 'word-A')
        moved = copy.deepcopy(p); moved['id']='sermon-word-moved'; moved['elements'][0]['id']='word-B'; moved['replaces']={'word-B':['word-A']}
        self.study['writing_pieces'].append(moved)
        self.study['writing_changes'].append(dict(id='history-remove-word',place_id=ink['id'],action='history-remove',element_ids=['word-A']))
        write_book_study(self.root / 'data', self.study)
        shown = [e['id'] for s in self.read_scroll()['stretches'] for p in s['words'] for e in p['elements']]
        self.assertEqual(shown, ['word-B'])
        ink['removed_at']='2026-10-30T12:00:00Z'
        write_book_study(self.root / 'data', self.study)
        self.assertFalse(self.read_scroll()['stretches'])

    def test_a_stroke_on_the_scroll_rereads_nothing_of_the_app(self):
        # 2026-11-03: every stroke froze the iPad 1.7 s: the reader behind the scroll read every note's
        # handwriting again, and the scroll read every leaf. A stroke draws itself; the layout waits.
        model=(ROOT/'native/WordsOfLife/App/AppModel.swift').read_text()
        pieces=(ROOT/'native/WordsOfLife/Model/SermonScrollPieces.swift').read_text()
        board=(ROOT/'native/WordsOfLife/Views/SermonScrollBoard.swift').read_text()
        self.assertIn('cached.writing == wordsRevision',model)
        self.assertIn('model.scrollWritten(ink: next.words, leaf: !next.words)',pieces)
        self.assertNotIn('model.pageChanged(ink: next.words)',pieces)
        self.assertIn('drawJustKept(input)',board)
        app=(ROOT/'native/WordsOfLife/WordsOfLifeApp.swift').read_text()
        self.assertIn('FeatureUse.start(container)',app)
        self.assertNotIn('model.keepArchiveSoon()',app,'telemetry flushes must not rewrite the archive on Mac or iPad')


if __name__ == '__main__':
    unittest.main()
