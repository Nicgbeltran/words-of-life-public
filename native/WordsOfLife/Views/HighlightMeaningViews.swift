import SwiftUI

/// The same key sits above the swatches in both selection-bar layouts.
struct MeaningChips: View {
    @Environment(AppModel.self) private var model
    var done: (() -> Void)? = nil
    var width: CGFloat = 300
    var body: some View {
        _ = model.revision
        return ScrollView(.horizontal) {
            HStack(spacing: 6) {
                // w1-inductive: a word kept through this book leads (KeyWordsMarkingViews.swift).
                KeyWordLeadChip(done: done)
                ForEach(model.actions.meanings(), id: \.meaningUID) { meaning in
                    Button {
                        model.highlight(meaning.color, style: meaning.style, meaning: meaning)
                        done?()
                    } label: {
                        HStack(spacing: 4) {
                            StyleSwatch(color: meaning.color, style: meaning.style)
                            Text(meaning.name).font(.caption)
                        }
                        .padding(.horizontal, 6).frame(minHeight: 44).contentShape(Capsule())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Highlight meaning \(meaning.name)")
                    .accessibilityIdentifier("highlight-meaning-\(meaning.meaningUID)")
                }
            }
        }
        .scrollIndicators(.hidden)
        .frame(width: width)
        .onAppear { do { if try model.actions.useMeaningKey() { model.changed() } } catch { model.report(error) } }
    }
}

struct HighlightMeaningsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var editing: String?
    @State private var name = ""
    @State private var color = "gold"
    @State private var style = "fill"
    @State private var review = false
    @State private var revisit = false
    @State private var error: String?

    var body: some View {
        _ = model.revision
        return NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                if review {
                    MeaningReviewView(revisit: revisit) { review = false }
                } else {
                    Text("A highlight has one meaning and any number of tags. Earlier highlights keep the name and colour they had.")
                        .font(.callout).foregroundStyle(.secondary)
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(model.actions.meanings(includingRemoved: true), id: \.meaningUID) { meaning in
                                meaningRow(meaning)
                            }
                        }
                    }.frame(minHeight: 100, maxHeight: 240)
                    // w1-inductive: Words highlighted through a book (KeyWordsMarkingViews.swift).
                    MarkedWordsSection()
                    AnyView(editor)
                    Button("What your colours mean") { revisit = true; review = true }
                        .buttonStyle(.borderless).frame(minHeight: 44)
                    if let error { Text(error).foregroundStyle(.red).font(.caption) }
                }
            }
            .padding(16)
            .navigationTitle(review ? "What your colours mean" : "Meanings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .frame(minWidth: 320, idealWidth: 540, minHeight: 480)
        .onAppear {
            do {
                try model.actions.useMeaningKey()
                if !model.actions.meaningReviewWasOffered {
                    review = !model.actions.meaningReviewGroups().isEmpty
                    try model.actions.offerMeaningReview()
                }
                model.changed()
            } catch { model.report(error) }
        }
    }

    private var editor: some View {
        Form {
            TextField("Name", text: $name).accessibilityIdentifier("meaning-name")
            Picker("Colour", selection: $color) {
                ForEach(DrawingFormat.highlightColors.sorted(), id: \.self) { Text($0.capitalized).tag($0) }
            }
            Picker("Style", selection: $style) {
                ForEach(HighlightStyle.all) { Text($0.menuTitle).tag($0.id) }
            }
            HStack {
                Button(editing == nil ? "Add meaning" : "Save meaning") { save() }
                    .accessibilityIdentifier("save-meaning")
                if editing != nil {
                    Button("New instead") { editing = nil; name = ""; error = nil }
                }
            }
            // Forms otherwise give the entire row's click to the first button (the retained regression).
            .buttonStyle(.borderless)
        }.formStyle(.grouped).frame(minHeight: 200)
    }

    private func meaningRow(_ meaning: MeaningVersion) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                StyleSwatch(color: meaning.color, style: meaning.style)
                Text(meaning.name + (meaning.removed ? " (removed)" : ""))
                Spacer()
                Button("Edit") { editing = meaning.meaningUID; name = meaning.name; color = meaning.color; style = meaning.style }
                    .accessibilityIdentifier("edit-\(meaning.meaningUID)")
                Button(meaning.removed ? "Restore" : "Remove") { change(meaning, removed: !meaning.removed) }
                Button { move(meaning, by: -1) } label: { Image(systemName: "arrow.up") }
                    .accessibilityLabel("Move \(meaning.name) earlier")
                Button { move(meaning, by: 1) } label: { Image(systemName: "arrow.down") }
                    .accessibilityLabel("Move \(meaning.name) later")
            }
            let heads = MeaningVersions.heads(model.actions.meaningVersions().filter { $0.meaningUID == meaning.meaningUID })
            ForEach(Array(heads.dropFirst()), id: \.uid) { other in
                Text("Also kept: \(other.name) · \(other.color)").font(.caption).foregroundStyle(.secondary)
            }
        }.buttonStyle(.borderless).frame(minHeight: 44)
    }

    private func save() {
        do {
            let old = model.actions.meanings(includingRemoved: true).first { $0.meaningUID == editing }
            try model.actions.saveMeaning(identity: editing, name: name, color: color, style: style,
                                          order: old?.order ?? Double(model.actions.meanings(includingRemoved: true).count), removed: old?.removed ?? false)
            editing = nil; name = ""; error = nil; model.changed()
        } catch { self.error = error.localizedDescription }
    }
    private func change(_ meaning: MeaningVersion, removed: Bool) {
        do {
            try model.actions.saveMeaning(identity: meaning.meaningUID, name: meaning.name, color: meaning.color, style: meaning.style,
                                          order: meaning.order, removed: removed)
            model.changed()
        } catch { model.report(error) }
    }
    private func move(_ meaning: MeaningVersion, by offset: Int) {
        let rows = model.actions.meanings(includingRemoved: true)
        guard let index = rows.firstIndex(where: { $0.meaningUID == meaning.meaningUID }), rows.indices.contains(index + offset) else { return }
        let neighbour = rows[index + offset]
        do {
            try model.actions.saveMeaning(identity: meaning.meaningUID, name: meaning.name, color: meaning.color, style: meaning.style,
                                          order: neighbour.order, removed: meaning.removed)
            try model.actions.saveMeaning(identity: neighbour.meaningUID, name: neighbour.name, color: neighbour.color, style: neighbour.style,
                                          order: meaning.order, removed: neighbour.removed)
            model.changed()
        } catch { model.report(error) }
    }
}

private struct MeaningReviewView: View {
    @Environment(AppModel.self) private var model
    var revisit = false
    var done: () -> Void
    @State private var reviewed = Set<String>()
    @State private var choice = ""
    @State private var name = ""
    var body: some View {
        let groups = model.actions.meaningReviewGroups(revisit: revisit).filter { !reviewed.contains($0.id) }
        return VStack(alignment: .leading, spacing: 12) {
            if let group = groups.first {
                Text("\(group.label): \(group.marks.count) highlights").font(.headline)
                ForEach(group.samples, id: \.self) { Text($0).font(.caption).lineLimit(3) }
                Picker("Meaning", selection: $choice) {
                    Text("Choose a meaning").tag("")
                    ForEach(model.actions.meanings(), id: \.meaningUID) { Text($0.name).tag($0.meaningUID) }
                }
                Button("Use this meaning") { answer(group, identity: choice) }.disabled(choice.isEmpty)
                TextField(group.presetUID == nil ? "New meaning name" : group.label, text: $name)
                    .textFieldStyle(.roundedBorder)
                Button(group.presetUID == nil ? "Name a new meaning" : "Keep saved style as a meaning") {
                    do {
                        let meaning = try model.actions.saveMeaning(name: name.isEmpty ? group.label : name, color: group.color, style: group.style,
                                                                    order: Double(model.actions.meanings().count), fromPresetUID: group.presetUID)
                        answer(group, identity: meaning.meaningUID)
                    } catch { model.report(error) }
                }
                Button("Just colour") { answer(group, identity: nil) }
            } else { Text("Your answers are kept. There are no unanswered colours or saved styles.") }
            Button("Back to Meanings") { done() }
        }.buttonStyle(.borderless)
    }
    private func answer(_ group: StudyActions.MeaningReviewGroup, identity: String?) {
        do { try model.actions.answerMeaningReview(group, identity: identity); reviewed.insert(group.id); choice = ""; name = ""; model.changed() }
        catch { model.report(error) }
    }
}
