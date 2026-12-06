import Foundation

// Claude's ops for long writing (lane w1-writing): `manuscript` and `sermonPrep`. Both go through
// StudyActions; an edit needs the one current head as `base`; a footnote's source is checked, and a
// NASB95 verse's words against its chapter. No action deletes anything for good.

extension ClaudeOps {
    static let writingOpNames: Set<String> = ["manuscript", "sermonPrep"]

    private var writer: ManuscriptWriter { ManuscriptWriter(author: "claude", modelName: modelName, request: request) }

    func checkWritingOp(_ index: Int, _ name: String, _ op: [String: Any], _ plan: Plan) throws -> Step {
        func text(_ key: String, required: Bool = false) throws -> String? {
            guard let value = op[key], !(value is NSNull) else {
                if required { throw Problem.message("“\(key)” is required") }; return nil
            }
            guard let s = value as? String else { throw Problem.message("“\(key)” must be text") }
            return s
        }
        guard let uid = try text("uid", required: true)?.trimmingCharacters(in: .whitespaces), !uid.isEmpty, uid.count <= 100 else {
            throw Problem.message("Give the \(name) a “uid”")
        }
        let action = try text("action") ?? "add"
        guard plan.aliases.insert("writing/\(name)/\(uid)").inserted else { throw Problem.message("Use each \(name) once per ops file") }
        func step(_ detail: String, _ body: @escaping () throws -> Void) -> Step {
            let outcome = Outcome(index: index, op: name, status: "did", detail: detail, made: [name: uid])
            return Step(outcome: outcome, run: { try body(); return outcome })
        }
        return name == "manuscript"
            ? try checkManuscriptOp(uid, action, op, text, step)
            : try checkSermonPrepOp(uid, action, op, text, step)
    }

    // MARK: manuscript

    private func checkManuscriptOp(_ uid: String, _ action: String, _ op: [String: Any],
                                   _ text: (String, Bool) throws -> String?, _ step: (String, @escaping () throws -> Void) -> Step) throws -> Step {
        let allowed: Set<String> = ["op", "uid", "action", "title", "body", "footnotes", "base", "tray"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the manuscript op") }
        guard ["add", "edit", "title", "tray", "trash", "restore"].contains(action) else {
            throw Problem.message("A manuscript's action is add, edit, title, tray, trash or restore")
        }
        let title = try text("title", false), body = try text("body", false), base = try text("base", false)
        let footnotes: [ManuscriptFootnote]? = try Self.jsonList(op["footnotes"], "footnotes").map { raw in
            let list = try JSONDecoder().decode([ManuscriptFootnote].self, from: JSONSerialization.data(withJSONObject: raw))
            for f in list { try checkFootnote(f) }
            return list
        }
        let existing = actions.manuscript(uid)
        // A sermon preparation's manuscript (`prep-<preparation ID>`): made linked to its preparation,
        // the way its page makes it, and only while that preparation is live.
        let prepUID: String? = uid.hasPrefix("prep-") ? String(uid.dropFirst("prep-".count)) : nil
        func livePrep() throws -> SermonPrep {
            guard let p = prepUID, SermonPreps.manuscriptUID(p) == uid, let prep = actions.sermonPrep(p) else {
                throw Problem.message("“prep-” IDs are a sermon preparation's manuscript: name a preparation on this device")
            }
            guard prep.deletedAt == nil else { throw Problem.message("Restore the sermon preparation first") }
            return prep
        }
        switch action {
        case "add":
            if prepUID != nil {
                let prep = try livePrep()
                guard existing == nil else { throw Problem.message("This preparation's manuscript is already made: write in it with action “edit”") }
                let name = try Manuscripts.title(title ?? SermonPreps.manuscriptTitle(prep))
                _ = try Manuscripts.checked(body: body ?? "", footnotes: footnotes ?? [])
                let owner = prep.uid
                return step("Make the manuscript “\(name)” of “\(prep.displayTitle)”") {
                    _ = try actions.makeManuscript(uid: uid, title: name, body: body ?? "", footnotes: footnotes ?? [], prepUID: owner, by: writer)
                }
            }
            guard existing == nil, let title else { throw Problem.message("A new manuscript needs a new uid and a title") }
            let name = try Manuscripts.title(title)
            _ = try Manuscripts.checked(body: body ?? "", footnotes: footnotes ?? [])
            return step("Make the manuscript “\(name)”") {
                _ = try actions.makeManuscript(uid: uid, title: name, body: body ?? "", footnotes: footnotes ?? [], by: writer)
            }
        case "edit":
            guard let body else { throw Problem.message("An edit gives the whole “body”") }
            if existing == nil, prepUID != nil {
                // The preparation's step hasn't been shown yet: make its manuscript as the page would, then write.
                let prep = try livePrep()
                guard base == nil else { throw Problem.message("This preparation's manuscript has no words yet: leave out “base”") }
                let notes = footnotes ?? []
                _ = try Manuscripts.checked(body: body, footnotes: notes)
                let owner = prep.uid
                return step("Write in the manuscript of “\(prep.displayTitle)”") {
                    guard let prep = actions.sermonPrep(owner), prep.deletedAt == nil else { throw Problem.message("Restore the sermon preparation first") }
                    _ = try actions.prepManuscript(prep)
                    _ = try actions.writeManuscript(uid, body: body, footnotes: notes, base: nil, strict: true, by: writer)
                }
            }
            guard let m = existing, m.deletedAt == nil else { throw Problem.message("Restore or name an existing manuscript") }
            let heads = actions.manuscriptHeads(uid)
            guard heads.count <= 1, heads.first?.uid == base else { throw Problem.message("Read the manuscript and supply its current head ID as “base”") }
            let notes = footnotes ?? heads.first?.footnotes ?? []
            _ = try Manuscripts.checked(body: body, footnotes: notes)
            return step("Write in the manuscript “\(m.title)”") {
                _ = try actions.writeManuscript(uid, body: body, footnotes: notes, base: base, strict: true, by: writer)
            }
        case "title":
            guard let m = existing, m.deletedAt == nil, let title else { throw Problem.message("A title change names a live manuscript and its new “title”") }
            _ = try Manuscripts.title(title)
            return step("Rename the manuscript “\(m.title)”") { try actions.retitleManuscript(uid, to: title) }
        case "tray":
            guard let m = existing, m.deletedAt == nil, let raw = try Self.jsonList(op["tray"], "tray") else {
                throw Problem.message("A tray change names a live manuscript and its “tray”")
            }
            let tray = try JSONDecoder().decode([ManuscriptTraySource].self, from: JSONSerialization.data(withJSONObject: raw))
            for source in tray where actions.manuscriptTrayName(source) == nil {
                throw Problem.message("No live \(source.kind) with the ID “\(source.uid)”")
            }
            return step("Set the research tray of “\(m.title)”") { try actions.setManuscriptTray(uid, tray) }
        default:
            guard let m = existing else { throw Problem.message("No manuscript with the ID “\(uid)”") }
            return step((action == "trash" ? "Move to Trash" : "Restore") + " the manuscript “\(m.title)”") {
                try actions.trashManuscript(uid, restore: action == "restore")
            }
        }
    }

    /// An op's list field, ready for JSONSerialization: absent or null is nil, anything but a list of
    /// JSON values is refused. (`JSONSerialization.data(withJSONObject:)` raises an Objective-C
    /// exception on NSNull, a string or a number at the top, which `try` can't catch: it would take
    /// the app down at every launch while the ops file waits.)
    static func jsonList(_ value: Any?, _ key: String) throws -> [Any]? {
        guard let value, !(value is NSNull) else { return nil }
        guard let list = value as? [Any], JSONSerialization.isValidJSONObject(list) else { throw Problem.message("“\(key)” is a list") }
        return list
    }

    /// A footnote's source passes `ClippingSource.checked()`; a NASB95 verse's words are the chapter's.
    func checkFootnote(_ f: ManuscriptFootnote) throws {
        guard ManuscriptFootnotes.validKey(f.key) else { throw Problem.message("A footnote's key must be 1–40 letters, digits, - or _") }
        if let s = f.source {
            _ = try s.checked()
            if s.kind == "anchor", let a = s.anchor, a.resource == AppModel.studyBible {
                try a.checked(in: model.library)
                guard f.words.trimmingCharacters(in: .whitespacesAndNewlines) == a.fullQuote.trimmingCharacters(in: .whitespacesAndNewlines)
                        || a.fullQuote.contains(f.words.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                    throw Problem.message("A NASB95 footnote's words must be the verse's own words")
                }
            }
        } else if f.noteUID == nil {
            throw Problem.message("A footnote needs its source or the note it came from")
        }
        if let note = f.noteUID, actions.note(note) == nil { throw Problem.message("No note with the ID “\(note)”") }
    }

    // MARK: sermonPrep

    private func checkSermonPrepOp(_ uid: String, _ action: String, _ op: [String: Any],
                                   _ text: (String, Bool) throws -> String?, _ step: (String, @escaping () throws -> Void) -> Step) throws -> Step {
        let allowed: Set<String> = ["op", "uid", "action", "title", "passage", "minutes", "step", "text", "base", "note"]
        guard Set(op.keys).isSubset(of: allowed) else { throw Problem.message("Unknown field in the sermonPrep op") }
        guard ["add", "edit", "title", "passage", "target", "link", "unlink", "trash", "restore"].contains(action) else {
            throw Problem.message("A sermonPrep's action is add, edit, title, passage, target, link, unlink, trash or restore")
        }
        let existing = actions.sermonPrep(uid)
        let passageText = try text("passage", false)
        let passage = try passageText.map { try self.passage($0) }
        func live() throws -> SermonPrep {
            guard let p = existing, p.deletedAt == nil else { throw Problem.message("Restore or name an existing sermon preparation") }
            return p
        }
        switch action {
        case "add":
            guard existing == nil else { throw Problem.message("That preparation ID is already used") }
            let title = try SermonPreps.title(try text("title", false) ?? "")
            if let passage { try actions.checkPrepPassage(passage) }
            return step("Make a sermon preparation" + (passage.map { " on " + $0.formatted } ?? "")) {
                _ = try actions.makeSermonPrep(uid: uid, passage: passage, title: title)
            }
        case "edit":
            let p = try live()
            guard let raw = try text("step", false), let field = SermonPrepField(rawValue: raw) else {
                throw Problem.message("“step” is one of " + SermonPrepField.allCases.map(\.rawValue).joined(separator: ", ") + " (the manuscript has its own op)")
            }
            guard let words = try text("text", false) else { throw Problem.message("An edit gives the step's whole “text”") }
            guard words.count <= SermonPreps.maxCharacters else { throw Problem.message("A step holds up to 100,000 characters") }
            let base = try text("base", false)
            let heads = actions.sermonPrepHeads(uid, field)
            guard heads.count <= 1, heads.first?.uid == base else { throw Problem.message("Read the preparation and supply the step's current head ID as “base”") }
            return step("Write \(field.label) in “\(p.displayTitle)”") {
                _ = try actions.writeSermonPrep(uid, field: field, text: words, base: base, strict: true, by: writer)
            }
        case "title":
            let p = try live()
            let title = try SermonPreps.title(try text("title", true) ?? "")
            return step("Rename “\(p.displayTitle)”") { try actions.changeSermonPrep(uid, title: title) }
        case "passage":
            let p = try live()
            guard let passage else { throw Problem.message("Give the “passage”") }
            try actions.checkPrepPassage(passage)
            return step("Set the text of “\(p.displayTitle)” to \(passage.formatted)") { try actions.changeSermonPrep(uid, passage: .some(passage)) }
        case "target":
            let p = try live()
            guard let minutes = op["minutes"] as? Int, (0...600).contains(minutes) else { throw Problem.message("“minutes” is a whole number from 0 to 600") }
            return step("Set the target length of “\(p.displayTitle)”") { try actions.changeSermonPrep(uid, targetMinutes: minutes) }
        case "link", "unlink":
            let p = try live()
            guard let note = try text("note", true), actions.note(note) != nil || action == "unlink" else { throw Problem.message("No note with that ID") }
            guard let raw = try text("step", false), let stepID = SermonPrepStep(rawValue: raw) else {
                throw Problem.message("“step” is one of " + SermonPrepStep.allCases.map(\.rawValue).joined(separator: ", "))
            }
            return step((action == "link" ? "Link a note to “" : "Unlink a note from “") + p.displayTitle + "”") {
                try actions.linkSermonPrepNote(uid, note: note, step: stepID, linked: action == "link")
            }
        default:
            guard let p = existing else { throw Problem.message("No sermon preparation with the ID “\(uid)”") }
            return step((action == "trash" ? "Move to Trash" : "Restore") + " “\(p.displayTitle)”") {
                try actions.trashSermonPrep(uid, restore: action == "restore")
            }
        }
    }
}
