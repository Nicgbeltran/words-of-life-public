import SwiftUI

/// Keep the answer's words and Where while All is open, even if Search refreshes behind it.
struct HandwritingSearchRequest: Identifiable {
    let id = UUID()
    let query: String
    let whereBook: String
}

/// A group in the one Search. The parent supplies Search's Where book scope.
struct HandwritingSearchGroup: View {
    @Environment(AppModel.self) private var model
    var query: String
    var whereBook: String = ""
    var opened: () -> Void = {}
    var showAll: (HandwritingSearchRequest) -> Void
    @State private var hits: [HandwritingHit] = []
    var body: some View {
        Section {
            ForEach(Array(hits.prefix(3))) { hit in HandwritingResultRow(hit: hit, opened: opened) }
            if !hits.isEmpty { Button("All \(hits.count)") { showAll(.init(query: query, whereBook: whereBook)) }.buttonStyle(.borderless).accessibilityIdentifier("handwriting.all") }
            if hits.isEmpty, !query.isEmpty { Text(model.handwritingIndex?.progress ?? "Handwriting hasn't been read on this device yet").font(.caption).foregroundStyle(.secondary) }
        } header: { Label("Your handwriting", systemImage: "scribble") }
        .task(id: "\(query)|\(whereBook)|\(model.revision)|\(model.inkRevision)|\(model.writingRevision)|\(model.handwritingIndex?.version ?? 0)|\(model.handwritingInventoryEpoch)") {
            await LatestSearch.run(after: .milliseconds(200), { await model.findHandwriting(query, whereBook: whereBook, kept: true) }) { phase in
                if case .found(let value) = phase { hits = value }
            }
        }
    }
}
struct HandwritingAllResults: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var query: String; var whereBook: String
    var opened: () -> Void = {}
    @State private var facet = ""
    @State private var hits: [HandwritingHit] = []
    var body: some View {
        VStack {
            HStack { Text("Your handwriting").font(.headline); Spacer(); SheetDone { dismiss() } }.padding()
            Picker("Where the writing is", selection: $facet) {
                Text("All").tag("")
                ForEach(PieceHandwritingStore.facets, id: \.self) { Text($0).tag($0) }
            }.pickerStyle(.menu).accessibilityIdentifier("handwriting.filter")
            Text("All \(hits.count)").font(.caption).accessibilityIdentifier("handwriting.count")
            // Lane journal: the inventory holds the newest month of the journal, and says so where he filters.
            if facet == "Journal" {
                Text("The newest 31 journal days are searched.").font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("handwriting.journalLimit")
            }
            List(hits) { hit in HandwritingResultRow(hit: hit, opened: { dismiss(); opened() }) }
        }.modifier(HandwritingSheetSize(width: 420, height: 500))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("handwriting.allResults")
        .task(id: "\(query)|\(whereBook)|\(facet)|\(model.revision)|\(model.inkRevision)|\(model.writingRevision)|\(model.handwritingIndex?.version ?? 0)|\(model.handwritingInventoryEpoch)") {
            await LatestSearch.run(after: .milliseconds(100), { await model.findHandwriting(query, whereBook: whereBook, facet: facet, kept: true) }) { phase in
                if case .found(let value) = phase { hits = value }
            }
        }
    }
}
struct HandwritingResultRow: View {
    @Environment(AppModel.self) private var model
    let hit: HandwritingHit
    var opened: () -> Void = {}
    @State private var pendingReference: HandwritingReference?
    @State private var correcting = false
    @State private var references: [HandwritingReference] = []
    @State private var strip: HandwritingStrip?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                let ticket = model.handwritingNavigation
                opened()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(500))
                    guard !Task.isCancelled else { return }
                    model.revealHandwriting(hit, requestedAt: ticket)
                }
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(hit.text).font(.body).foregroundStyle(.primary)
                    Text(hit.place.label).font(.caption).foregroundStyle(.secondary)
                    Text(hit.writtenAt, style: .date).font(.caption2).foregroundStyle(.secondary)
                    if let strip { HandwritingStripView(strip: strip).frame(maxHeight: 85) }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("handwriting.result")
            HStack {
                Button("Correct…") { correcting = true }.buttonStyle(.borderless).accessibilityIdentifier("handwriting.correct")
                if hit.corrected { Text("your words").font(.caption).foregroundStyle(.secondary) }
                Spacer()
            }
            ForEach(references) { reference in
                Button("Link \(reference.from.label) ↔ \(reference.to.label)") { pendingReference = reference }
                    .font(.caption).buttonStyle(.borderless).accessibilityIdentifier("handwriting.reference")
            }
        }
        .task(id: "\(hit.id)|\(model.revision)") {
            let books = model.library.books().map { ($0.name, $0.chapters) }, choices = model.actions.fetch(ReferenceChoice.self).map(\.snapshot)
            await LatestSearch.run(after: .zero, { await LatestSearch.onWorker { (PieceHandwritingStore.references(hit, books: books, choices: choices), HandwritingStrip.make(hit)) } }) { phase in
                if case .found(let found) = phase { references = found.0; strip = found.1 }
            }
        }
        .sheet(isPresented: $correcting) { PieceHandwritingCorrectionSheet(hit: hit) }
        .sheet(item: $pendingReference) { HandwritingReferenceConfirmation(reference: $0) }
    }
}
struct PieceHandwritingCorrectionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let hit: HandwritingHit
    @State private var text = ""
    @State private var strip: HandwritingStrip?
    @State private var recognized = ""
    @State private var loaded = false
    var body: some View {
        ScrollView { VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Words for this handwriting").font(.headline); Spacer(); Button("Cancel") { dismiss() } }
            if let strip { HandwritingStripView(strip: strip).frame(maxHeight: 180) }
            Text("Recognized on this device").font(.caption.bold())
            Text(recognized).lineLimit(6)
            if loaded { TextEditor(text: $text).frame(height: 140).accessibilityIdentifier("handwriting.correctionText") }
            else { ProgressView().frame(height: 140) }
            HStack {
                Button("Use the recognized words") { keep("") }.disabled(!loaded)
                Spacer()
                Button("Save my words") { keep(text) }.keyboardShortcut(.return, modifiers: .command)
                    .disabled(!loaded).accessibilityIdentifier("handwriting.saveCorrection")
            }
        }.padding() }.modifier(HandwritingSheetSize(width: 420, height: 450))
        .task(id: hit.id) {
            let draft = await model.handwritingCorrectionDraft(hit)
            let prepared = await LatestSearch.onWorker { HandwritingStrip.make(hit.place.drawing) }
            guard !Task.isCancelled else { return }
            text = draft.text; recognized = draft.recognized; strip = prepared; loaded = true
        }
    }
    private func keep(_ words: String) {
        if model.save({ try model.actions.correctHandwriting(hit.target, to: words, recognized: recognized) }) { dismiss() }
    }
}
struct HandwritingReferenceConfirmation: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let reference: HandwritingReference
    @State private var saving = false
    @State private var strip: HandwritingStrip?
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Link \(reference.from.label) ↔ \(reference.to.label)").font(.headline)
            Text("Read from your handwriting. The link appears at both passages.")
            if let strip { HandwritingStripView(strip: strip).frame(maxHeight: 140) }
            HStack {
                Button("Not a reference") {
                    if model.save({ try model.actions.referenceChoice(piece: reference.hit.pieceUID, reference: reference.reference, elements: reference.hit.line.elementIDs.sorted()) }) { dismiss() }
                }.accessibilityIdentifier("handwriting.notReference")
                Spacer()
                Button("Cancel") { dismiss() }
                Button("Link") {
                    saving = true
                    Task { @MainActor in if await model.confirmHandwritingReference(reference) { dismiss() }; saving = false }
                }.disabled(saving).accessibilityIdentifier("handwriting.confirmLink")
            }
        }.padding().modifier(HandwritingSheetSize(width: 380, height: 240))
        .task(id: reference.id) {
            let hit = reference.hit
            let prepared = await LatestSearch.onWorker { HandwritingStrip.make(hit) }
            guard !Task.isCancelled else { return }; strip = prepared
        }
    }
}

private struct HandwritingSheetSize: ViewModifier {
    var width: CGFloat; var height: CGFloat
    func body(content: Content) -> some View {
        #if os(macOS)
        content.frame(minWidth: width, minHeight: height)
        #else
        content
        #endif
    }
}

struct HandwritingStripView: View {
    let strip: HandwritingStrip
    var body: some View {
        Image(decorative: strip.image, scale: 1, orientation: .up)
            .resizable().scaledToFit().frame(maxWidth: 560, alignment: .leading)
            .accessibilityLabel("Handwriting strip")
    }
}
