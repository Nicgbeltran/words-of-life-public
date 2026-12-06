import Foundation

#if DEBUG
/// Debug steps for lane w1-writing (manuscripts, sermon preparation, Preach), on a scratch store only:
///   writing=prep         a sermon preparation on the chapter shown (or the verses selected), its
///                        steps and manuscript filled with made-up words, opened
///   writing=preach       Preach (the outline) over the preparation last opened
///   writing=preach-text  Preach (the manuscript)
///   writing=manuscript   a manuscript with headings and a footnote, opened
///   writing=preps | writing=manuscripts   the lists
extension DebugScene {
    static func writingStep(_ step: String, _ model: AppModel) async -> Bool {
        guard step.hasPrefix("writing=") else { return false }
        let value = String(step.dropFirst("writing=".count))
        let source = ClippingSource(kind: "article", resource: "library:invented", title: "Made-up Dictionary", author: "A. Writer", place: "An Entry", key: "ENTRY")
        // Made-up preparations, revisions and manuscripts go only into a scratch store.
        if ["prep", "manuscript"].contains(value), !Store.isScratch {
            model.problem = "writing=\(value) needs a scratch WOL_STORE_DIR with sync off"
            return true
        }
        switch value {
        case "prep":
            model.prepareSermon()
            guard let prep = model.actions.sermonPreps().first else { return true }
            let words: [SermonPrepField: String] = [
                .text: "The passage moves from a promise to a call.",
                .subject: "What God promises the weak", .complement: "he keeps by his own strength",
                .focus: "We fear we will not hold on.",
                .homiletical: "God starts the work\n  He chose before we asked\nGod keeps the work\nGod finishes the work",
                .illustrations: "A father holding a child's hand on ice.",
            ]
            for (field, text) in words where model.actions.sermonPrepHeads(prep.uid, field).isEmpty {
                _ = try? model.actions.writeSermonPrep(prep.uid, field: field, text: text, base: nil)
            }
            if let script = try? model.actions.prepManuscript(prep), model.actions.currentManuscript(script.uid) == nil {
                let put = ManuscriptFootnotes.insert(ManuscriptInsert(words: "made-up words", footnote: ManuscriptFootnote(words: "made-up words", source: source)),
                                                     into: "# Opening\n\nA first paragraph. \n\n## God keeps the work\n\nA second paragraph.", footnotes: [], at: 19..<19)
                _ = try? model.actions.writeManuscript(script.uid, body: put.body, footnotes: put.footnotes, base: nil)
            }
            model.changed()
            model.openSermonPrep(uid: prep.uid)
        case "preach", "preach-text":
            guard let prep = model.actions.sermonPreps().first else { return true }
            model.writing.preach[prep.uid] = value == "preach" ? .outline : .manuscript
        case "manuscript":
            let put = ManuscriptFootnotes.insert(ManuscriptInsert(words: "made-up words", footnote: ManuscriptFootnote(words: "made-up words", source: source)),
                                                 into: "# Part one\n\nWords to start. \n\n## A point\n\nMore words.\n\n# Part two\n\nThe end.", footnotes: [], at: 27..<27)
            if let m = try? model.actions.makeManuscript(title: "A made-up essay", body: put.body, footnotes: put.footnotes) {
                model.changed()
                model.openManuscript(m.uid)
            }
        case "preps": model.showSermonPreparations()
        case "manuscripts": model.showManuscripts()
        default: return false
        }
        return true
    }
}
#endif
