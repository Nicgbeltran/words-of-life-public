import SwiftUI

// The one long-writing editor of the wave (lane w1-writing): a manuscript's own tab and sermon
// preparation's Manuscript step both use it. Plain Markdown in a text editor, the outline from its
// headings, the footnotes under it, autosave as notes have it, Earlier Versions…, and the notes'
// "Edited on two devices" choice. Words added from elsewhere go in at its cursor.

/// The text, telling its cursor (characters from the start) and taking a cursor to move to.
struct ManuscriptTextArea: View {
    @Binding var text: String
    @Binding var cursor: Range<Int>?
    @Binding var jump: Int?
    var identifier = "manuscript.text"

    var body: some View {
        if #available(macOS 15, iOS 18, *) {
            SelectingArea(text: $text, cursor: $cursor, jump: $jump, identifier: identifier)
        } else {
            TextEditor(text: $text).font(.study(17)).accessibilityIdentifier(identifier)
        }
    }

    @available(macOS 15, iOS 18, *)
    private struct SelectingArea: View {
        @Binding var text: String
        @Binding var cursor: Range<Int>?
        @Binding var jump: Int?
        let identifier: String
        @State private var selection: TextSelection?

        var body: some View {
            TextEditor(text: $text, selection: $selection)
                .font(.study(17))
                .scrollContentBackground(.hidden)
                .accessibilityIdentifier(identifier)
                // The cursor in characters walks the text from its start, so it's worked out once the
                // selection rests (Add comes from a click elsewhere, long after), never per keystroke.
                .task(id: selection) {
                    try? await Task.sleep(for: .milliseconds(300))
                    guard !Task.isCancelled else { return }
                    cursor = Self.offsets(selection, in: text)
                }
                .onChange(of: jump) {
                    guard let at = jump else { return }
                    jump = nil
                    let n = min(max(0, at), text.count)
                    let i = text.index(text.startIndex, offsetBy: n)
                    // On the next turn: the text just changed, and its editor takes the new words first.
                    DispatchQueue.main.async { selection = TextSelection(range: i..<i); cursor = n..<n }
                }
        }

        static func offsets(_ selection: TextSelection?, in text: String) -> Range<Int>? {
            guard case .selection(let range)? = selection?.indices, range.upperBound <= text.endIndex, range.lowerBound >= text.startIndex else { return nil }
            let lower = text.distance(from: text.startIndex, to: range.lowerBound)
            return lower..<(lower + text.distance(from: range.lowerBound, to: range.upperBound))
        }
    }
}

struct ManuscriptEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Bindable var session: ManuscriptSession
    /// Room for the outline beside the text (chosen from the width offered, never measured).
    var wide: Bool
    /// The text takes the height its page offers (the manuscript's own tab), else a fixed tall box
    /// inside the preparation's scrolling steps.
    var fill = false
    @State private var cursor: Range<Int>?
    @State private var jump: Int?
    @State private var edits = 0
    @State private var versions = false
    /// The outline and the footnotes in use, worked out when typing rests (a regex over the whole
    /// text), never in every keystroke's body.
    @State private var headings: [ManuscriptHeading] = []
    @State private var liveFootnotes: [ManuscriptFootnote] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if session.hasTwoVersions { AnyView(twoVersions) }
            HStack(alignment: .top, spacing: 12) {
                if wide { AnyView(outlineColumn) }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 10) {
                        if !wide { outlineMenu }
                        Spacer()
                        Text(session.status.isEmpty ? (session.isDirty ? "Not saved yet" : "") : (session.isDirty ? "Not saved yet" : session.status))
                            .font(Theme.small)
                            .foregroundStyle(session.status.hasPrefix("Not saved") ? Color.red : Theme.muted)
                            .accessibilityIdentifier("manuscript.status")
                        Button("Earlier Versions…") { _ = session.save(model.actions); versions = true }
                            .buttonStyle(.borderless).font(Theme.small)
                            .accessibilityIdentifier("manuscript.earlier")
                    }
                    ManuscriptTextArea(text: $session.text, cursor: $cursor, jump: $jump)
                        .frame(minHeight: 260, maxHeight: fill ? .infinity : nil)
                        .frame(height: fill ? nil : 420)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
                    if !liveFootnotes.isEmpty {
                        if fill { ScrollView { AnyView(footnoteList) }.frame(maxHeight: 150) } else { AnyView(footnoteList) }
                    }
                }
            }
        }
        .onChange(of: session.text) { session.typed(); edits += 1 }
        .task(id: edits) {
            // The outline and footnotes once typing rests a moment.
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled else { return }
            refreshDerived()
        }
        .task(id: edits) {
            guard edits > 0, session.isDirty else { return }
            if session.overdue() { _ = session.save(model.actions); return }
            try? await Task.sleep(for: .seconds(ManuscriptSession.pause))
            guard !Task.isCancelled else { return }
            _ = session.save(model.actions)
        }
        .onChange(of: model.writing.queued[session.uid]?.count ?? 0) { takeQueued() }
        .onChange(of: scenePhase) { if scenePhase != .active { _ = session.save(model.actions) } }
        .onChange(of: model.revision) { session.refresh(model.actions) }
        .onAppear {
            if !session.loaded { session.load(model.actions) }
            model.writing.editorAppeared(session.uid)
            takeQueued()
            refreshDerived()
        }
        .onDisappear {
            _ = session.save(model.actions)
            model.writing.editorGone(session.uid)
        }
        .sheet(isPresented: $versions) { ManuscriptVersionsSheet(session: session) }
    }

    private func takeQueued() {
        guard let waiting = model.writing.queued[session.uid], !waiting.isEmpty, session.loaded else { return }
        model.writing.queued[session.uid] = nil
        var at = cursor
        for insert in waiting { let c = session.insert(insert, at: at); at = c..<c }
        jump = at?.lowerBound
        edits += 1
        refreshDerived()
    }

    private func refreshDerived() {
        headings = ManuscriptFootnotes.outline(session.text)
        liveFootnotes = ManuscriptFootnotes.live(session.footnotes, in: session.text)
    }

    // MARK: Outline

    private var outlineColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Outline").font(Theme.label).foregroundStyle(Theme.muted)
            let list = headings
            if list.isEmpty {
                Text("Start a line with # for a heading, ## or ### under it.").font(Theme.small).foregroundStyle(Theme.faint)
            }
            ForEach(list) { h in
                Button { jump = h.offset } label: {
                    Text(h.title).font(h.level == 1 ? Theme.label : Theme.small).lineLimit(2)
                        .padding(.leading, CGFloat(h.level - 1) * 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("manuscript.outline.\(h.offset)")
            }
        }
        .frame(width: 180, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manuscript.outline")
    }

    private var outlineMenu: some View {
        Menu {
            let list = headings
            if list.isEmpty { Text("No headings yet: start a line with #") }
            ForEach(list) { h in
                Button(String(repeating: "  ", count: h.level - 1) + h.title) { jump = h.offset }
            }
        } label: { Label("Outline", systemImage: "list.bullet.indent").font(Theme.small) }
        .menuStyle(.button).buttonStyle(.borderless).fixedSize()
        .accessibilityIdentifier("manuscript.outlineMenu")
    }

    // MARK: Footnotes

    private var footnoteList: some View {
        let live = liveFootnotes
        return VStack(alignment: .leading, spacing: 4) {
            Text("Footnotes").font(Theme.label).foregroundStyle(Theme.muted)
            ForEach(Array(live.enumerated()), id: \.offset) { _, f in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(f.key + ".").font(Theme.small.monospacedDigit()).foregroundStyle(Theme.muted)
                    Text(f.sourceText).font(Theme.small).lineLimit(2)
                    Spacer(minLength: 4)
                    Button("Open") { open(f) }.buttonStyle(.borderless).font(Theme.small)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("manuscript.footnotes")
    }

    private func open(_ f: ManuscriptFootnote) {
        if let note = f.noteUID.flatMap(model.actions.note) { model.open(note); return }
        if let source = f.source { model.openClippingSource(source, excerpt: f.words) }
    }

    // MARK: Edited on two devices

    private var twoVersions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Edited on two devices; each version is kept. Choose one to go on from.")
                .font(Theme.small).foregroundStyle(.orange)
            ForEach(session.heads, id: \.uid) { head in
                HStack {
                    Text(head.createdAt.formatted(date: .abbreviated, time: .shortened) + (head.device.isEmpty ? "" : " · " + head.device))
                        .font(Theme.small)
                    Text(String(head.body.prefix(80))).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer()
                    Button("Use this version") {
                        do { try session.keep(head.uid, model.actions) } catch { model.report(error) }
                    }
                    .buttonStyle(.borderless).font(Theme.small)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: Theme.controlRadius).fill(Theme.card))
        .accessibilityIdentifier("manuscript.twoVersions")
    }
}

/// Earlier Versions… of a manuscript: every revision, newest first, with Compare and Bring Back.
struct ManuscriptVersionsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let session: ManuscriptSession
    @State private var comparing: ManuscriptRevision?

    var body: some View {
        let revisions = model.actions.manuscriptRevisions(session.uid)
        VStack(alignment: .leading, spacing: 10) {
            HStack { Text("Earlier Versions…").font(.headline); Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
            if let c = comparing {
                HStack { Text("Compare").font(.headline); Spacer(); Button("Back to the list") { comparing = nil } }
                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading) {
                        Text("Then · " + c.createdAt.formatted(date: .abbreviated, time: .shortened)).font(Theme.small).foregroundStyle(Theme.muted)
                        ScrollView { Text(c.body).font(.study(14)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                    VStack(alignment: .leading) {
                        Text("Now").font(Theme.small).foregroundStyle(Theme.muted)
                        ScrollView { Text(session.text).font(.study(14)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading) }
                    }
                }
            } else {
                List(revisions, id: \.uid) { r in
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.createdAt.formatted(date: .abbreviated, time: .shortened)
                                 + (r.device.isEmpty ? "" : " · " + r.device) + (r.author == "claude" ? " · Claude" : ""))
                                .font(Theme.label)
                            Text("\(r.body.split(whereSeparator: \.isWhitespace).count) words · \(r.footnotes.count) footnotes")
                                .font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        Spacer()
                        Button("Compare") { comparing = r }.buttonStyle(.borderless)
                        Button("Bring Back") {
                            do { try session.bringBack(r.uid, model.actions); dismiss() } catch { model.report(error) }
                        }
                        .buttonStyle(.borderless)
                        .disabled(r.uid == session.base && !session.isDirty)
                    }
                }
                if revisions.isEmpty { Text("Nothing saved yet.").foregroundStyle(Theme.muted) }
            }
        }
        .padding(18)
        .sheetSize(minWidth: 560, minHeight: 440)
    }
}
