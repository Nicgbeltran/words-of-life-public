import SwiftUI

/// Choosing a commentary with what each has on the passage (docs/newcomer-walkthrough.md ideas 37
/// and 38): its short name, full title and era, grouped as the library groups them, with whether
/// it speaks to these verses, only to the chapter as a whole, only elsewhere in the chapter, has
/// only the chapter's overview, or has nothing here. Used by the column beside the text (each
/// column's source, and the second column when comparing) and by the Commentary tab.
struct SourceChooser: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    /// "Romans 8", and the verses in view ("8:28"), when there are some.
    let chapterLabel: String
    let versesLabel: String?
    let choices: [SourceChoice]
    var current: [String] = []
    /// Shown first: the work last chosen for this (per device).
    var suggested: String?
    var suggestedLabel = "Last time"
    let choose: (String) -> Void
    @State private var scope: SourceChoice.Scope
    @State private var search = ""

    init(title: String, chapterLabel: String, versesLabel: String?, choices: [SourceChoice], current: [String] = [],
         suggested: String? = nil, suggestedLabel: String = "Last time", scope: SourceChoice.Scope? = nil,
         choose: @escaping (String) -> Void) {
        self.title = title
        self.chapterLabel = chapterLabel
        self.versesLabel = versesLabel
        self.choices = choices
        self.current = current
        self.suggested = suggested
        self.suggestedLabel = suggestedLabel
        self.choose = choose
        // Where there's something: the verses first, else the chapter, else everything.
        let start: SourceChoice.Scope = scope ?? (versesLabel != nil && choices.contains { $0.reach == .verses } ? .verses
            : choices.contains(where: \.hasChapter) ? .chapter : .all)
        _scope = State(initialValue: start)
    }

    private func count(_ s: SourceChoice.Scope) -> Int { SourceChoice.filter(choices, scope: s, search: "").count }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text("Each says what it has on \(versesLabel ?? chapterLabel), counted from its own notes.")
                .font(.caption).foregroundStyle(.secondary)
            Picker("Show", selection: $scope) {
                if let versesLabel { Text("On \(versesLabel) (\(count(.verses)))").tag(SourceChoice.Scope.verses) }
                Text("On \(chapterLabel) (\(count(.chapter)))").tag(SourceChoice.Scope.chapter)
                Text("All (\(choices.count))").tag(SourceChoice.Scope.all)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            TextField("Find by title, writer or kind", text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollView {
                SourceChooserRows(chapterLabel: chapterLabel, versesLabel: versesLabel, choices: choices, current: current,
                                  suggested: suggested, suggestedLabel: suggestedLabel, scope: scope, search: search) { id in
                    choose(id)
                    dismiss()
                }
            }
        }
        .padding(14)
        #if os(macOS)
        .frame(width: 440, height: 560)
        #else
        .frame(minWidth: 340, idealWidth: 440, minHeight: 420, idealHeight: 620)
        #endif
    }
}

/// The chooser's rows, in their groups (drawn alone by the debug scene's snapshot).
struct SourceChooserRows: View {
    let chapterLabel: String
    let versesLabel: String?
    let choices: [SourceChoice]
    let current: [String]
    let suggested: String?
    var suggestedLabel = "Last time"
    let scope: SourceChoice.Scope
    let search: String
    let choose: (String) -> Void

    var body: some View {
        let shown = SourceChoice.filter(choices, scope: scope, search: search)
        LazyVStack(alignment: .leading, spacing: 2) {
            if let suggested, search.isEmpty, !current.contains(suggested), let c = choices.first(where: { $0.id == suggested }) {
                Text(suggestedLabel).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
                row(c)
            }
            if shown.isEmpty {
                Text(search.isEmpty ? "None here. Try “All”." : "Nothing matches “\(search)”.")
                    .font(.callout).foregroundStyle(.secondary).padding(.top, 8)
            }
            ForEach(SourceChoice.ordered(shown), id: \.name) { group in
                Text(group.name).font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 8)
                ForEach(group.items) { row($0) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func color(_ reach: SourceChoice.Reach) -> Color {
        switch reach {
        case .verses: .green
        case .wholeChapter: .teal
        case .elsewhere, .overview: .orange
        case .nothing: .secondary
        }
    }

    private func row(_ c: SourceChoice) -> some View {
        let chosen = current.contains(c.id)
        return Button { choose(c.id) } label: {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(chosen ? Theme.accent : Color.secondary.opacity(0.4))
                    .padding(.top, 2)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(c.short).font(.callout.weight(.semibold))
                        Spacer(minLength: 6)
                        Text(c.reachText(chapter: chapterLabel, verses: versesLabel))
                            .font(.caption).foregroundStyle(color(c.reach))
                            .multilineTextAlignment(.trailing)
                    }
                    Text(c.name).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                    if let era = c.era { Text(era).font(.caption2).foregroundStyle(.tertiary).lineLimit(1) }
                }
            }
            .padding(.vertical, 5).padding(.horizontal, 6)
            .background(chosen ? Theme.accent.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(c.reach == .nothing ? 0.6 : 1)
        .accessibilityLabel("\(c.short), \(c.name). \(c.reachText(chapter: chapterLabel, verses: versesLabel))")
    }
}

/// A button showing the chosen commentary and what it has here, opening the chooser.
struct SourceChooserButton: View {
    let current: SourceChoice?
    let fallback: String
    let chapterLabel: String
    let versesLabel: String?
    var help = "Choose a commentary, seeing what each has here"
    @Binding var open: Bool

    var body: some View {
        Button { open = true } label: {
            HStack(spacing: 5) {
                Text(current?.short ?? fallback).font(.callout.weight(.semibold)).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.caption2).foregroundStyle(.secondary)
                if let current {
                    Text(current.reachText(chapter: chapterLabel, verses: versesLabel))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel("Commentary: \(current?.name ?? fallback). Choose another")
        .accessibilityIdentifier("source-chooser")
    }
}
