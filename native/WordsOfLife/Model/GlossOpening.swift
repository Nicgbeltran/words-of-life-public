import SwiftUI

// Opening a gloss beside the verses (Views/MarginGlosses.swift draws them, Model/GlossReading.swift
// says what they hold): here, out of the views, so it's tested (KeyWordGlossTests).

extension AppModel {
    /// A gloss clicked: its verse selected, and what it stands for opened in the study column (his
    /// notes there, the word's study, the commentary tab), as the study
    /// strip's chips go to them (VerseStudyStrip). `toNotes`: bring the column forward where the
    /// columns are one stack.
    func openGloss(_ gloss: MarginGloss, toNotes: Bool) {
        selectVerse(gloss.verse, extend: false)
        switch gloss.kind {
        case .notes:
            notesJump = gloss.target
        case .map:
            // The map itself: the note opens in the editor, its handwritten page a tap away.
            if let note = actions.note(gloss.target), note.deletedAt == nil { open(note) }
        case .word, .keyWord:
            study(gloss.target, original: gloss.title,
                  at: WordAt(book: location.book, chapter: location.chapter, verse: gloss.verse, position: gloss.position))
        case .commentary:
            // The library's Commentary tab (LibrarySections' `nativeStudyTab`), on these verses, and on
            // the gloss's own commentary: the same as choosing it there (`nativeCommentary`). A "Henry"
            // gloss opened the tab on whichever commentary was chosen last (Tyndale, at first).
            AppModel.viewDefaults.set("commentary", forKey: "nativeStudyTab")
            if !gloss.target.isEmpty { AppModel.viewDefaults.set(gloss.target, forKey: "nativeCommentary") }
            notesJump = "study-library"
        }
        if toNotes, gloss.kind != .word, gloss.kind != .keyWord { column = .detail }
    }
}
