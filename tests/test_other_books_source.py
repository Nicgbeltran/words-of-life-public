"""Navigation/name guards for W1-63; reader data and drawing have native behavior tests."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SOURCES = ROOT / 'native/WordsOfLife'


class OtherBooksSourceTests(unittest.TestCase):
    def test_texts_use_the_existing_new_tile_action_except_on_the_phone(self):
        page = (SOURCES / 'Views/OtherBooksViews.swift').read_text()
        self.assertNotIn('sideBySide', page)
        self.assertNotIn('func pairs', page)
        self.assertNotIn('openBooksSideBySide', (SOURCES / 'App/BookSession.swift').read_text())
        menu = page.split('.contextMenu {', 1)[1]
        self.assertIn('if !Device.isPhone {', menu)
        self.assertIn('Button("Open in a New Tile")', menu)
        self.assertIn('placement: .newTile', menu)
        self.assertNotIn('placement: .beside', menu)
        self.assertIn('if Device.isPhone { model.libraryOpening = nil }', page,
                      'opening a text dismisses the phone list sheet so the book is visible')

    def test_the_reader_opens_the_whole_search_result_including_its_paragraph(self):
        reader = (SOURCES / 'Views/BookReader.swift').read_text()
        self.assertIn('session.find(searched, on: f)', reader)
        demo = (SOURCES / 'App/DebugScene.swift').read_text()
        self.assertIn('session.find(words, on: first)', demo)

    def test_the_name_and_count_share_one_full_width_button_and_usual_chip(self):
        page = (SOURCES / 'Views/OtherBooksViews.swift').read_text()
        row = page.split('@ViewBuilder private func row', 1)[1]
        label = row.split('} label: {', 1)[1].split('.buttonStyle', 1)[0]
        self.assertIn('book.name', label)
        self.assertIn('book.chapters', label)
        self.assertIn('.frame(maxWidth: .infinity', label)
        self.assertIn('.contentShape(Rectangle())', label)
        self.assertIn('Chip(text: text.short, active: text.id == Self.usual(book)?.id)', row)

    def test_other_books_offer_no_bible_follow_controls(self):
        reader = (SOURCES / 'Views/BookReader.swift').read_text()
        # Nor does a sermon's own tab (lane sermon-items): it can't follow the Bible.
        self.assertIn('if session.book.kind != .otherBook, session.pinned == nil { followChoices }', reader)
        self.assertRegex(reader, r'if session.book.kind != \.otherBook, session\.pinned == nil\s*\{\s*Menu \{ followChoices \}')
        tabs = (SOURCES / 'Views/BookTabs.swift').read_text()
        self.assertIn('if book.kind != .otherBook, let session', tabs)

    def test_names_and_map_match_the_current_entry_points(self):
        data = json.loads((ROOT / 'docs/app-map.json').read_text())
        links = data.get('links', data.get('connections'))
        self.assertFalse(any(l['from'] == 'sidebar' and l['to'] == 'other-books' for l in links))
        self.assertEqual(next(l['how'] for l in links if l['from'] == 'library' and l['to'] == 'other-books'), 'Books outside the 66')
        self.assertIn('Open in a New Tile', next(l['how'] for l in links if l['from'] == 'other-books' and l['to'] == 'book-reader'))
        url = (SOURCES / 'Model/PassageURL.swift').read_text()
        self.assertIn('Bible menu’s Books Outside the 66…', url)
        glossary = (ROOT / 'docs/glossary.md').read_text()
        self.assertIn('| Apocrypha and Other Books |', glossary)
        self.assertIn('| Apocrypha and other books |', glossary)
        self.assertNotIn('| other books |', glossary)
        self.assertNotIn('| Apocrypha and Other Books, other books |', glossary)

    def test_the_retired_chapter_types_and_reader_are_gone(self):
        model = (SOURCES / 'Model/OtherBooks.swift').read_text()
        for old in ('func otherChapter(', 'struct OtherVerse', 'struct OtherChapter'):
            self.assertNotIn(old, model)

    def test_both_book_pickers_offer_other_after_the_groups(self):
        for name in ('RootView', 'NotesPane'):
            text = (SOURCES / f'Views/{name}.swift').read_text()
            self.assertIn('Text("Books outside the 66").tag("other")', text)
            self.assertRegex(text, r'ForEach\(NoteFilter.groups[^\n]+\n\s*Text\("Books outside the 66"\).tag\("other"\)')


if __name__ == '__main__':
    unittest.main()
