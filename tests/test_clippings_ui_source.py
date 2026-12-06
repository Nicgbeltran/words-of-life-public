"""Guard clipping SwiftUI regressions; rendered iPad runs still verify frames and overflow."""
import unittest
from pathlib import Path

VIEWS = Path(__file__).resolve().parents[1] / 'native/WordsOfLife/Views'


class ClippingsUISourceTests(unittest.TestCase):
    def test_each_surface_uses_the_item_backed_paragraph_capture_sheet(self):
        source = (VIEWS / 'ClippingsViews.swift').read_text()
        button = source.split('struct KeepClippingButton: View {', 1)[1].split('struct KeepClippingSheet:', 1)[0]
        self.assertIn('@State private var capture: ClippingCapture?', button)
        self.assertIn('capture = .paragraph(words: words, source: source,', button)
        self.assertIn('.sheet(item: $capture)', button)
        self.assertIn('KeepClippingSheet(source: capture.source, words: capture.words)', button)
        self.assertIn('.id(capture.id)', button)
        self.assertNotIn('.sheet(isPresented:', button)
        # Every caller reaches this corrected presenter with its actual source paragraph (a
        # commentary's note as the column shows it, without the verse an older work reprints
        # before it: lane printed-verse).
        for file, words in [('CommentaryInFull.swift', 'words'), ('LibraryViews.swift', 'article.text'),
                            ('SermonViews.swift', 'block.plain'), ('BookViews.swift', 'block.plain'),
                            ('VaultViews.swift', 'text'), ('QuotationSheet.swift', 'quotation.words')]:
            with self.subTest(surface=file):
                self.assertIn(f'KeepClippingButton(words: {words}, source:', (VIEWS / file).read_text())
        sheet = source.split('struct KeepClippingSheet: View {', 1)[1].split('struct ClippingsView:', 1)[0]
        for identifier in ('clippings.capture', 'clippings.excerpt', 'clippings.attribution', 'clippings.cancel', 'clippings.save'):
            self.assertIn(f'accessibilityIdentifier("{identifier}")', sheet)

    def test_comment_hit_area_accepts_offered_width_without_a_geometry_feedback_loop(self):
        source = (VIEWS / 'ClippingsViews.swift').read_text()
        editor = source.split('private var commentEditor: some View {', 1)[1].split('private var controls:', 1)[0]
        sizing, overlay = editor.split('.overlay {', 1)
        width = '.frame(minWidth: 0, maxWidth: .infinity, minHeight: 60, alignment: .topLeading)'
        self.assertIn(width, sizing)  # The sizing Text fixes the frame before the overlay.
        self.assertIn(width, overlay)  # The editor fills the same offered frame.
        self.assertNotIn('GeometryReader', editor)
        self.assertNotIn('onGeometryChange', editor)
        self.assertIn('if draft.text.isEmpty', editor)
        for identifier in ('clippings.comment', 'clippings.commentPlaceholder', 'clippings.commentBox'):
            self.assertIn(f'accessibilityIdentifier("{identifier}")', editor)
        self.assertIn('.accessibilityElement(children: .contain)', editor)

    def test_ipad_more_has_reserved_header_space_and_a_single_persistent_shelf_presenter(self):
        source = (VIEWS / 'ReaderView.swift').read_text()
        # Two heads, one shown at a time (the condensed one under ReaderView.condensed, decision 93):
        # each has More once, after its fitting row.
        heads = source.split('private func header(', 1)[1].split('@ViewBuilder private func standardHeader(', 1)[0]
        header, condensed = heads.split('private func condensedHeader(', 1)
        for head in (header, condensed):
            self.assertIn('ViewThatFits(in: .horizontal)', head)
            self.assertEqual(head.count('readerMoreMenu'), 1)
            self.assertLess(head.index('.frame(minWidth: 0, maxWidth: .infinity)'), head.index('readerMoreMenu'))
        self.assertNotIn('ToolbarItem(placement: .primaryAction) { readerMoreMenu }', source)
        menu = source.split('private func readerMoreMenu(condensed: Bool = false) -> some View {', 1)[1].split('#endif', 1)[0]
        self.assertIn('Label("Clippings",', menu)
        self.assertIn('showingClippings = true', menu)
        self.assertIn('accessibilityIdentifier("clippings.shelf")', menu)
        self.assertIn('accessibilityIdentifier("reader.more")', menu)
        # The Library tab by touch alone (decision 115: More › Books became More › Library).
        self.assertIn('Label("Library",', menu)
        self.assertIn('.popover(isPresented: $showingClippings)', menu)
        # The anchor belongs to the persistent menu, not its transient action button.
        self.assertLess(menu.index('} label: {'), menu.index('.popover(isPresented:'))

    def test_shelf_cards_limit_only_the_preview_with_a_per_card_expand_control(self):
        source = (VIEWS / 'ClippingsViews.swift').read_text()
        card = source.split('struct ClippingCardView: View {', 1)[1]
        excerpt = card.split('private var excerptView: some View {', 1)[1].split('@ViewBuilder private var conflictVersions:', 1)[0]
        self.assertIn('@State private var excerptExpanded = false', card)
        # The excerpt's references are links (decision 96), its Markdown drawn (W1-43, lane library-fixes).
        self.assertIn('PassageText(model.linked(Clippings.excerptText(card.excerpt)))', excerpt)
        self.assertIn('.lineLimit(excerptExpanded ? nil : 6)', excerpt)
        self.assertIn('Button(excerptExpanded ? "Show less" : "Show all") { excerptExpanded.toggle() }', excerpt)
        self.assertIn('accessibilityIdentifier("clippings.expand.\\(card.uid)")', excerpt)
        self.assertIn('accessibilityValue(excerptExpanded ? "Expanded" : "Collapsed")', excerpt)
        self.assertNotIn('GeometryReader', excerpt)
        self.assertNotIn('onGeometryChange', excerpt)
        self.assertNotIn('.prefix(', excerpt)
        # Preview state must never become the input to quotation/copy or source reopening.
        self.assertIn('QuotationSheet(quotation: card.quotation, passage: passage)', card)
        self.assertIn('copy(card.quotation.text)', card)
        self.assertIn('model.openClippingSource(source, excerpt: card.excerpt)', source)

    def test_reader_more_has_a_text_label_for_the_system_overflow_row(self):
        source = (VIEWS / 'ReaderView.swift').read_text()
        menu = source.split('private func readerMoreMenu(condensed: Bool = false) -> some View {', 1)[1].split('#endif', 1)[0]
        self.assertIn('} label: { Label("More", systemImage: "ellipsis.circle") }', menu)
        self.assertNotIn('.labelStyle(.iconOnly)', menu)
        self.assertIn('accessibilityIdentifier("reader.more")', menu)
        self.assertIn('Label("Clippings", systemImage: "rectangle.stack")', menu)


if __name__ == '__main__':
    unittest.main()
