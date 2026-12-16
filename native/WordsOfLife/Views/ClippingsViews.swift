import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Clippings from the reader's head and a book's: its tab on the Mac and the iPad (lane Every tab,
/// one way to it), the shelf over the page on the iPhone. The drawing box keeps its own shelf, to
/// place one in the drawing.
@MainActor struct ClippingsShelfButton: View {
    @Environment(AppModel.self) private var model
    @State private var open = false
    var body: some View {
        Button { if Device.isPhone { open = true } else { model.showClippings() } } label: { Label("Clippings", systemImage: "rectangle.stack") }
            .accessibilityIdentifier("clippings.shelf")
            .popover(isPresented: $open) { ClippingsView().frame(idealWidth: 520, idealHeight: 650) }
    }
}

@MainActor struct KeepClippingButton: View {
    let words: String
    let resolveSource: () -> ClippingSource?
    @State private var capture: ClippingCapture?

    init(words: String, source: ClippingSource) {
        self.words = words
        self.resolveSource = { source }
    }

    init(words: String, resolveSource: @escaping () -> ClippingSource?) {
        self.words = words
        self.resolveSource = resolveSource
    }

    var body: some View {
        Button {
            if let source = resolveSource() {
                capture = .paragraph(words: words, source: source, selectedWords: Self.selectedWords())
            }
        } label: {
            Label("Keep as clipping", systemImage: "rectangle.stack.badge.plus")
                #if os(iOS)
                // A fingertip's room when it's an icon alone (Every work's cards, decision 93).
                .frame(minWidth: 36, minHeight: 36)
                .contentShape(Rectangle())
                #endif
        }
        .font(.caption).buttonStyle(.borderless)
        .accessibilityIdentifier("clippings.keep")
        .sheet(item: $capture) { capture in
            KeepClippingSheet(source: capture.source, words: capture.words)
                .id(capture.id)
        }
    }
    private static func selectedWords() -> String? {
        #if os(macOS)
        if let view = NSApp.keyWindow?.firstResponder as? NSTextView,
           let range = Range(view.selectedRange(), in: view.string),
           let selected = Quotation.selectedWords(in: view.string, range) {
            return selected
        }
        #endif
        return nil
    }
}

@MainActor struct KeepClippingSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let source: ClippingSource
    @State var words: String
    @State private var chosen: String?
    @State private var collections: [ClippingCollection] = []
    @State private var collection = ""
    @State private var newTitle = ""
    @State private var making = false
    @State private var error: String?
    @AppStorage("lastClippingCollection", store: AppModel.viewDefaults) private var lastCollection = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Keep as clipping").font(.headline)
            Text("Select the words to keep, or trim the excerpt. Its source stays with it.")
                .font(.caption).foregroundStyle(.secondary)
            if #available(macOS 15, iOS 18, *) {
                QuoteWordsEditor(text: $words, chosen: $chosen).frame(minHeight: 180)
                    .accessibilityIdentifier("clippings.excerpt")
            } else {
                TextEditor(text: $words).frame(minHeight: 180).accessibilityIdentifier("clippings.excerpt")
            }
            Text("— " + source.attribution + ", " + source.place).font(.caption).foregroundStyle(.secondary)
                .accessibilityIdentifier("clippings.attribution")
            Picker("Collection", selection: $collection) {
                Text("Choose a collection").tag("")
                ForEach(collections, id: \.uid) { Text($0.title).tag($0.uid) }
            }.accessibilityIdentifier("clippings.collectionChooser")
            Toggle("New collection", isOn: $making).accessibilityIdentifier("clippings.makeCollection")
            if making { TextField("Collection title", text: $newTitle).accessibilityIdentifier("clippings.newTitle") }
            if let error { Text(error).font(.caption).foregroundStyle(.red).accessibilityIdentifier("clippings.error") }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("clippings.cancel")
                Spacer()
                // w1-writing: Keep and Add to Manuscript (the clipping is kept too, so its footnote resolves).
                AddToManuscriptMenu(label: "Keep and Add to Manuscript") {
                    keep().flatMap { c in c.source.map { ManuscriptInsert(words: c.excerpt, footnote: ManuscriptFootnote(words: c.excerpt, source: $0, clippingUID: c.uid)) } }
                }
                .fixedSize()
                .disabled((chosen ?? words).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (making ? newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : collection.isEmpty))
                Button("Keep") { keep() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled((chosen ?? words).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (making ? newTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : collection.isEmpty))
                    .accessibilityIdentifier("clippings.save")
            }
        }
        .padding(18).sheetSize(minWidth: 420, minHeight: 420)
        .accessibilityElement(children: .contain).accessibilityIdentifier("clippings.capture")
        .task(id: model.revision) {
            do {
                collections = try model.actions.clippingCollections().filter { $0.deletedAt == nil }
                if collection.isEmpty, collections.contains(where: { $0.uid == lastCollection }) { collection = lastCollection }
                if collections.isEmpty { making = true }
            } catch { self.error = error.localizedDescription }
        }
    }
    @discardableResult private func keep() -> Clipping? {  // w1-writing: returns the clipping kept
        do {
            error = nil
            _ = try source.checked(); try Clippings.writing(chosen ?? words)
            let uid: String
            if making {
                uid = try model.actions.makeClippingCollection(title: newTitle, rank: Double(collections.count)).uid
            } else { uid = collection }
            let kept = try model.actions.keepClipping(collection: uid, excerpt: chosen ?? words, source: source)
            lastCollection = uid; model.changed(); model.message = "Clipping kept"; dismiss()
            return kept
        } catch { self.error = error.localizedDescription; return nil }
    }
}

@MainActor struct ClippingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    /// Closes the sheet; in a tab (lane Every tab) the page stays: its tab's × closes it, and a
    /// dismiss there could take a collapsed iPad split back to the sidebar.
    private func leave() { if !inTab { dismiss() } }
    /// Its tab (lane Every tab): the toolbar's + and ⋯ beside the collections, as the Mac's window
    /// has no toolbar row to hold them.
    @Environment(\.inTab) private var inTab
    @State private var collections: [ClippingCollection] = []
    @State private var cards: [Clipping] = []
    @State private var selected = ""
    @State private var trash = false
    @State private var creating = false
    @State private var editing: ClippingCollection?
    @State private var saving: MarkdownFile?
    @State private var error: String?
    @State private var drafts: [String: ClippingCommentEditing] = [:]
    @State private var confirmClose = false
    @State private var closeAction: (() -> Void)?
    private var current: ClippingCollection? { collections.first { $0.uid == selected && (trash || $0.deletedAt == nil) } }

    /// A new collection, and the collection's menu.
    @ViewBuilder private var actions: some View {
        Button { creating = true } label: { Image(systemName: "plus") }.accessibilityLabel("New clipping collection").accessibilityIdentifier("clippings.newCollection")
        #if os(iOS)
        EditButton().disabled(trash || current?.deletedAt != nil)
        #endif
        Menu {
            Toggle("Show Trash", isOn: $trash)
            if let c = current {
                Button("Edit collection") { editing = c }.disabled(c.deletedAt != nil)
                Button("Export Markdown…") { read { saving = MarkdownFile(text: try Clippings.markdown(c, cards: try liveCards(c), actions: model.actions)) } }
                Button("Print or save as PDF") { read { StudyDocumentSheet.print(try Clippings.printable(c, cards: try liveCards(c), actions: model.actions), title: c.title) } }
                Button("Trash collection", role: .destructive) { change { try model.actions.changeClippingCollection(c, removed: true) } }.disabled(c.deletedAt != nil)
            }
        } label: { Image(systemName: "ellipsis.circle") }.accessibilityIdentifier("clippings.collectionMenu")
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    Picker("Collection", selection: $selected) {
                        Text("Choose a collection").tag("")
                        ForEach(collections.filter { trash || $0.deletedAt == nil }, id: \.uid) {
                            Text($0.title + ($0.deletedAt == nil ? "" : " (in Trash)")).lineLimit(1).tag($0.uid)
                        }
                    }
                    .lineLimit(1)
                    .accessibilityIdentifier("clippings.collections")
                    if inTab { actions.buttonStyle(.borderless) }
                }.padding(12)
                if let c = current {
                    if !c.introduction.isEmpty { Text(c.introduction).font(.callout).padding(.horizontal, 12).padding(.bottom, 8) }
                    if c.deletedAt != nil {
                        Button("Restore collection") { change { try model.actions.changeClippingCollection(c, removed: false) } }
                            .accessibilityIdentifier("clippings.restoreCollection")
                    }
                    List {
                        if cards.isEmpty { Text(trash ? "No trashed clippings here." : "Keep words from the reader or a library entry to fill this collection.").foregroundStyle(.secondary) }
                        ForEach(cards, id: \.uid) { card in
                            if let draft = drafts[card.uid] {
                                ClippingCardView(card: card, collections: collections, collectionRemoved: c.deletedAt != nil, draft: draft, openSource: { source in
                                    close {
                                        leave()
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { _ = model.openClippingSource(source, excerpt: card.excerpt) }
                                    }
                                })
                                .draggable("wol-clipping/" + card.uid)
                                .dropDestination(for: String.self) { ids, _ in
                                    guard !trash, c.deletedAt == nil, let id = ids.first, id.hasPrefix("wol-clipping/") else { return false }
                                    return move(String(id.dropFirst("wol-clipping/".count)), before: card.uid)
                                }
                            }
                        }
                        .onMove { from, to in
                            guard !trash, c.deletedAt == nil else { return }
                            var ids = cards.map(\.uid); ids.move(fromOffsets: from, toOffset: to)
                            change { try model.actions.reorderClippings(c.uid, ids: ids) }
                        }
                    }.listStyle(.plain)
                } else { Spacer(); EmptyPageHint(.clippings) { close { leave(); model.frontDoorOpenLibrary() } }.padding(.horizontal, 24) /* w1-frontdoor; w1-wave: openPlace */; Spacer() }
                if let error { Text(error).font(.caption).foregroundStyle(.red).padding(8) }
            }
            .navigationTitle("Clippings")
            .toolbar {
                if !inTab {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { close { leave() } }.accessibilityIdentifier("clippings.done") }
                    ToolbarItemGroup(placement: .primaryAction) { actions }
                }
            }
        }
        .sheet(isPresented: $creating) { ClippingCollectionEditor() { selected = $0; creating = false; load() } }
        .sheet(item: $editing) { c in ClippingCollectionEditor(collection: c) { _ in editing = nil; load() } }
        .fileExporter(isPresented: Binding(get: { saving != nil }, set: { if !$0 { saving = nil } }), document: saving,
                      contentType: MarkdownFile.readableContentTypes[0], defaultFilename: TopicStudies.filename(current?.title ?? "Clippings")) {
            if case .failure(let error) = $0 { model.report(error) }
        }
        .task(id: "\(model.revision)/\(selected)/\(trash)") { load() }
        .interactiveDismissDisabled(drafts.values.contains { $0.unsaved })
        .alert("Some comments aren't saved to your study", isPresented: $confirmClose) {
            Button("Keep drafts for later") { closeAction?(); closeAction = nil }
            Button("Continue editing", role: .cancel) { closeAction = nil }
        } message: { Text("Their recovery copies will reopen with these cards. Use Keep my version on each card to save them alongside the latest comments.") }
        .accessibilityElement(children: .contain).accessibilityIdentifier("clippings.page")
    }
    private func read(_ body: () throws -> Void) { do { try body(); error = nil } catch { self.error = error.localizedDescription } }
    private func liveCards(_ c: ClippingCollection) throws -> [Clipping] { try model.actions.clippings(c.uid).filter { $0.deletedAt == nil } }
    private func load() {
        do {
            collections = try model.actions.clippingCollections()
            if selected.isEmpty || !collections.contains(where: { $0.uid == selected && (trash || $0.deletedAt == nil) }) {
                selected = collections.first(where: { trash || $0.deletedAt == nil })?.uid ?? ""
            }
            if let c = current {
                cards = try model.actions.clippings(c.uid).filter { trash ? $0.deletedAt != nil || c.deletedAt != nil : $0.deletedAt == nil }
                for card in cards where drafts[card.uid] == nil {
                    drafts[card.uid] = ClippingCommentEditing(uid: card.uid, folder: Store.folder, slot: model.slot)
                }
            } else { cards = [] }
        } catch { self.error = error.localizedDescription }
    }
    private func close(_ action: @escaping () -> Void) {
        let pending = drafts.values.filter { $0.unsaved }
        guard !pending.contains(where: { !$0.durable }) else { error = "A comment's recovery copy couldn't be saved. Keep this shelf open and retry saving it."; return }
        if pending.isEmpty { action() } else { closeAction = action; confirmClose = true }
    }
    private func change(_ body: () throws -> Void) { do { try body(); error = nil; model.changed(); load() } catch { self.error = error.localizedDescription } }
    private func move(_ uid: String, before target: String) -> Bool {
        guard let c = current, uid != target, cards.contains(where: { $0.uid == uid }) else { return false }
        var ids = cards.map(\.uid); ids.removeAll { $0 == uid }
        guard let i = ids.firstIndex(of: target) else { return false }; ids.insert(uid, at: i)
        change { try model.actions.reorderClippings(c.uid, ids: ids) }; return error == nil
    }
}

@MainActor struct ClippingCollectionEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var collection: ClippingCollection?
    let saved: (String) -> Void
    @State private var title = ""
    @State private var introduction = ""
    @State private var error: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(collection == nil ? "New collection" : "Edit collection").font(.headline)
            TextField("Title", text: $title).accessibilityIdentifier("clippings.collectionTitle")
            Text("Introduction").font(.caption)
            TextEditor(text: $introduction).frame(minHeight: 140).accessibilityIdentifier("clippings.introduction")
            if let error { Text(error).foregroundStyle(.red) }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction); Spacer()
                Button("Save") {
                    do {
                        let uid: String
                        if let collection { try model.actions.changeClippingCollection(collection, title: title, introduction: introduction); uid = collection.uid }
                        else { uid = try model.actions.makeClippingCollection(title: title, introduction: introduction).uid }
                        model.changed(); saved(uid); dismiss()
                    } catch { self.error = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).accessibilityIdentifier("clippings.saveCollection")
            }
        }.padding(18).sheetSize(minWidth: 380, minHeight: 320)
        .onAppear { title = collection?.title ?? ""; introduction = collection?.introduction ?? "" }
    }
}

@MainActor struct ClippingCardView: View {
    @Environment(AppModel.self) private var model
    let card: Clipping
    let collections: [ClippingCollection]
    var collectionRemoved = false
    @Bindable var draft: ClippingCommentEditing
    var openSource: (ClippingSource) -> Void
    @State private var error: String?
    @State private var quote = false
    @State private var excerptExpanded = false
    @State private var editedComment = false
    private var passage: Daily.Passage? { card.source?.related.map { Daily.Passage(book: $0.book, chapter: $0.chapter, start: $0.start, end: $0.end) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            excerptView
            conflictVersions
            commentEditor
            if let error = draft.error ?? error {
                Text(error).font(.caption).foregroundStyle(.red)
                if draft.unsaved {
                    Button("Keep my version") { draft.retry(model.actions); model.changed() }
                        .accessibilityIdentifier("clippings.retryComment")
                }
            }
            controls
        }.padding(.vertical, 8)
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .sheet(isPresented: $quote) { QuotationSheet(quotation: card.quotation, passage: passage) }
        .task(id: "\(card.uid)/\(model.revision)") { draft.load(model.actions) }
        .onDisappear { if editedComment { editedComment = false; model.changed() } }
        .accessibilityElement(children: .contain).accessibilityIdentifier("clippings.card.\(card.uid)")
    }
    private var excerptView: some View {
        let attribution = Clippings.sourceLine(card.source?.attribution, place: card.source?.place)
        return VStack(alignment: .leading, spacing: 6) {
            PassageText(model.linked(Clippings.excerptText(card.excerpt))).font(.reading(15)).textSelection(.enabled)
                .lineLimit(excerptExpanded ? nil : 6)
                .accessibilityIdentifier("clippings.cardExcerpt")
            Button(excerptExpanded ? "Show less" : "Show all") { excerptExpanded.toggle() }
                .font(.caption).buttonStyle(.borderless)
                .accessibilityValue(excerptExpanded ? "Expanded" : "Collapsed")
                .accessibilityIdentifier("clippings.expand.\(card.uid)")
            Text(attribution).font(.caption).foregroundStyle(.secondary)
            if let related = card.source?.related { Text("Related: " + related.label).font(.caption).foregroundStyle(.secondary) }
        }
    }
    @ViewBuilder private var conflictVersions: some View {
        if draft.heads.count > 1 || (draft.unsaved && !draft.heads.isEmpty) {
            Text("Comments edited on two devices; each version is kept.").font(.caption).foregroundStyle(.orange)
            ForEach(draft.heads, id: \.uid) { head in
                Button(head.comment.isEmpty ? "Empty comment" : head.comment) { draft.choose(head) }
                    .disabled(draft.unsaved)
                    .font(.caption).buttonStyle(.borderless)
            }
        }
    }
    private var commentEditor: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Hide only the measuring text from accessibility, not the editor's container.
            Text(draft.text + "\n ").font(.reading(14)).foregroundStyle(.clear).accessibilityHidden(true)
                .padding(.horizontal, 6).padding(.vertical, 8)
                .frame(minWidth: 0, maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
        }
            .overlay {
                TextEditor(text: Binding(get: { draft.text }, set: { draft.edit($0, actions: model.actions); editedComment = true }))
                    .font(.reading(14)).scrollDisabled(true).scrollContentBackground(.hidden)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 60, alignment: .topLeading)
                    .accessibilityLabel("Your comment, saved as you type").accessibilityIdentifier("clippings.comment")
                    .disabled(!draft.loaded || card.deletedAt != nil || collectionRemoved)
            }
            .overlay(alignment: .topLeading) {
                if draft.text.isEmpty {
                    Text("Your comment (saved as you type)").font(.reading(14)).foregroundStyle(.secondary)
                        .padding(8).allowsHitTesting(false)
                        .accessibilityHidden(false).accessibilityIdentifier("clippings.commentPlaceholder")
                }
            }
            .background(RoundedRectangle(cornerRadius: 6).fill(.background.secondary))
            .accessibilityElement(children: .contain).accessibilityIdentifier("clippings.commentBox")
    }
    private var controls: some View {
        HStack {
            Button("Open source") { if let source = card.source { openSource(source) } }.accessibilityIdentifier("clippings.openSource")
            Menu {
                Button("Copy with its source") { copy(card.quotation.text); model.message = "Copied with its source" }
                // w1-writing: the clipping's words into a manuscript, its source as the footnote.
                if card.deletedAt == nil, let source = card.source {
                    AddToManuscriptMenu { ManuscriptInsert(words: card.excerpt, footnote: ManuscriptFootnote(words: card.excerpt, source: source, clippingUID: card.uid)) }
                }
                // Off with no note open and no passage to start one on: it says so, as visible words (W1-43).
                if model.editing == nil && passage == nil {
                    Button("Put in note… (open a note first: this clipping has no passage to start one on)") {}.disabled(true)
                } else {
                    Button("Put in note…") { quote = true }
                }
                if card.deletedAt != nil {
                    Button("Restore clipping") { change { try model.actions.changeClipping(card, removed: false) } }.disabled(collectionRemoved)
                } else {
                    Menu("Move to collection") {
                        ForEach(collections.filter { $0.deletedAt == nil && $0.uid != card.collectionUID }, id: \.uid) { c in
                            Button(c.title) { change { try model.actions.changeClipping(card, collection: c.uid) } }
                        }
                    }
                    Button("Trash clipping", role: .destructive) { change { try model.actions.changeClipping(card, removed: true) } }
                }
            } label: { Label("Card", systemImage: "ellipsis.circle") }.accessibilityIdentifier("clippings.cardMenu")
        }.font(.caption).buttonStyle(.borderless)
    }
    private func change(_ body: () throws -> Void) { do { try body(); error = nil; model.changed() } catch { self.error = error.localizedDescription } }
    private func copy(_ text: String) {
        #if os(macOS)
        NSPasteboard.general.clearContents(); NSPasteboard.general.setString(text, forType: .string)
        #else
        UIPasteboard.general.string = text
        #endif
    }
}
