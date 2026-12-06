import SwiftUI

/// Visual Phrasing, Arcing & Discourse Flow editor (Wave 6 Design 2, Decision 214):
/// - Seeds NASB95 clauses automatically (using MACULA clause depth when `linguistics.sqlite3` is installed)
///   for ranges up to `DiscourseArcs.maxVerseSpan` verses without silent truncation.
/// - Atomic Indent / Outdent / Split / Merge propositions preserving every relation's endpoints.
/// - Select two propositions to draw curved logical arcs (Ground, Inference, Purpose, Contrast…) down
///   the left margin with explicit Main Point direction (First / Second / Equal), arrowheads, and recovery
///   of removed arcs.
/// - One-tap **Export Outline to Note** saves the full structured outline as a synced Note on the passage.
struct DiscourseArcPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    let book: String
    let chapter: Int
    let start: Int
    let end: Int
    let close: () -> Void

    @State private var activeArcUID: String? = nil
    @State private var selectedIndex: Int? = nil
    @State private var arcStartIndex: Int? = nil
    @State private var showingRelationPicker = false
    @State private var pendingArcRange: (from: Int, to: Int)? = nil
    @State private var chosenRelation: ArcRelationKind = .ground
    @State private var chosenMainSide: ArcRelation.MainSide = .first
    @State private var relationNote = ""
    @State private var exportStatus: String? = nil
    @State private var arcError: String? = nil

    private var savedArcs: [DiscourseArc] {
        _ = model.revision
        return model.actions.discourseArcs()
    }

    private var currentArc: DiscourseArc? {
        if let uid = activeArcUID, let found = savedArcs.first(where: { $0.uid == uid }) { return found }
        return savedArcs.first { $0.book == book && $0.chapter == chapter } ?? savedArcs.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerBar

            if let arcError {
                Label(arcError, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.red)
            }

            if let arc = currentArc {
                toolbar(for: arc)
                arcWorkspace(for: arc)
            } else {
                emptyState
            }
        }
        .onAppear {
            if activeArcUID == nil {
                activeArcUID = savedArcs.first { $0.book == book && $0.chapter == chapter }?.uid ?? savedArcs.first?.uid
            }
        }
        .sheet(isPresented: $showingRelationPicker) { relationPickerSheet }
    }

    private var headerBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Phrasing & Discourse Arcing").font(.title2.weight(.semibold))
                Text("Break \(StudyBible.id) passages into clauses, draw logical arcs with main-point direction, and export outlines to your notes.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if !savedArcs.isEmpty {
                Picker("Arc", selection: Binding(
                    get: { currentArc?.uid ?? "" },
                    set: { activeArcUID = $0; selectedIndex = nil; arcStartIndex = nil; arcError = nil }
                )) {
                    ForEach(savedArcs, id: \.uid) { a in
                        Text("\(a.title) (\(a.reference))").tag(a.uid)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 240)
            }
            Button {
                createArcForCurrentPassage()
            } label: {
                Label("Arc \(passageLabel)", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .accessibilityIdentifier("discourseArc.create")
        }
    }

    private func toolbar(for arc: DiscourseArc) -> some View {
        let props = model.actions.arcPropositions(arc)
        let removedRels = model.actions.arcRelations(arc, includeDeleted: true).filter { $0.deletedAt != nil }
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    guard let idx = selectedIndex else { return }
                    adjustIndent(arc: arc, index: idx, delta: -1)
                } label: {
                    Label("Outdent", systemImage: "decrease.indent")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(selectedIndex == nil)

                Button {
                    guard let idx = selectedIndex else { return }
                    adjustIndent(arc: arc, index: idx, delta: 1)
                } label: {
                    Label("Indent", systemImage: "increase.indent")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(selectedIndex == nil)

                Button {
                    guard let idx = selectedIndex else { return }
                    splitProposition(arc: arc, index: idx)
                } label: {
                    Label("Split Clause", systemImage: "scissors")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(selectedIndex == nil)

                Button {
                    guard let idx = selectedIndex, idx + 1 < props.count else { return }
                    mergeProposition(arc: arc, index: idx)
                } label: {
                    Label("Merge Next", systemImage: "arrow.triangle.merge")
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(selectedIndex == nil || (selectedIndex ?? 0) + 1 >= props.count)

                Divider().frame(height: 18)

                Button {
                    if arcStartIndex != nil {
                        arcStartIndex = nil
                    } else {
                        arcStartIndex = selectedIndex ?? -1
                    }
                } label: {
                    Label(arcStartIndex != nil ? "Cancel Arc" : "Draw Arc", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                }
                .buttonStyle(.bordered)
                .tint(arcStartIndex != nil ? .orange : Theme.accent)
                .controlSize(.small)
                .accessibilityIdentifier("discourseArc.drawArc")

                if !removedRels.isEmpty {
                    Menu("Removed (\(removedRels.count))") {
                        ForEach(removedRels) { rel in
                            Button("Restore \(rel.kind.code) (\(rel.kind.title))") {
                                do {
                                    try model.actions.restoreDiscourseArcRelation(arc, relationID: rel.id)
                                    arcError = nil
                                    model.changed()
                                } catch {
                                    arcError = error.localizedDescription
                                }
                            }
                        }
                    }
                    .controlSize(.small)
                }

                Button {
                    exportOutlineToNote(arc)
                } label: {
                    Label("Export Outline to Note", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("discourseArc.exportNote")

                if let exportStatus {
                    Text(exportStatus).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func arcWorkspace(for arc: DiscourseArc) -> some View {
        let props = model.actions.arcPropositions(arc)
        let relations = model.actions.arcRelations(arc, includeDeleted: false)
        let rowHeight: CGFloat = 44
        let gutterWidth: CGFloat = max(108, CGFloat(min(5, max(1, relations.count))) * 36 + 44)

        return VStack(alignment: .leading, spacing: 10) {
            if let startIdx = arcStartIndex {
                Text(startIdx < 0 ? "Tap the first proposition to start an arc…" : "Arc starting at \(props[safe: startIdx]?.label ?? "#") — tap the target proposition…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            HStack(alignment: .top, spacing: 0) {
                // Left Margin Curved Arcs Canvas with explicit Main-Point arrowheads.
                ZStack(alignment: .topTrailing) {
                    Canvas { context, size in
                        for (lane, rel) in relations.enumerated() {
                            guard let ep = rel.resolvedEndpoints(in: props) else { continue }
                            let y1 = (CGFloat(ep.from) + 0.5) * rowHeight
                            let y2 = (CGFloat(ep.to) + 0.5) * rowHeight
                            let depth = min(size.width - 14, CGFloat(28 + (lane % 4) * 28))
                            let rightX = size.width - 6
                            let ctrlX = rightX - depth

                            var curve = Path()
                            curve.move(to: CGPoint(x: rightX, y: y1))
                            curve.addCurve(
                                to: CGPoint(x: rightX, y: y2),
                                control1: CGPoint(x: ctrlX, y: y1),
                                control2: CGPoint(x: ctrlX, y: y2)
                            )
                            let color = relationColor(rel.kind)
                            context.stroke(curve, with: .color(color), style: StrokeStyle(lineWidth: 2.0, lineCap: .round))

                            // Draw main-point arrow indicator toward the main clause (or equal dots for coordinate).
                            func drawArrow(at y: CGFloat) {
                                var tri = Path()
                                tri.move(to: CGPoint(x: rightX + 3, y: y))
                                tri.addLine(to: CGPoint(x: rightX - 5, y: y - 4))
                                tri.addLine(to: CGPoint(x: rightX - 5, y: y + 4))
                                tri.closeSubpath()
                                context.fill(tri, with: .color(color))
                            }
                            switch rel.mainSide {
                            case .first:
                                drawArrow(at: y1)
                            case .second:
                                drawArrow(at: y2)
                            case .equal:
                                context.fill(Path(ellipseIn: CGRect(x: rightX - 3, y: y1 - 3, width: 6, height: 6)), with: .color(color))
                                context.fill(Path(ellipseIn: CGRect(x: rightX - 3, y: y2 - 3, width: 6, height: 6)), with: .color(color))
                            }
                        }
                    }

                    ForEach(Array(relations.enumerated()), id: \.element.id) { lane, rel in
                        if let ep = rel.resolvedEndpoints(in: props) {
                            let midY = (CGFloat(ep.from + ep.to + 1) * 0.5) * rowHeight
                            let offsetRight = CGFloat(28 + (lane % 4) * 28)
                            let color = relationColor(rel.kind)
                            HStack(spacing: 3) {
                                Text("\(rel.kind.code) \(rel.mainSide.badgeSymbol)")
                                    .font(.caption2.weight(.bold))
                                Button {
                                    removeRelation(arc: arc, id: rel.id)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 7, weight: .bold))
                                }
                                .buttonStyle(.plain)
                            }
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(color.opacity(0.18), in: Capsule())
                            .overlay(Capsule().strokeBorder(color, lineWidth: 0.8))
                            .foregroundStyle(color)
                            .position(x: max(28, gutterWidth - offsetRight), y: midY)
                        }
                    }
                }
                .frame(width: gutterWidth, height: max(rowHeight, CGFloat(props.count) * rowHeight))

                // Right Column: Indented NASB95 Propositions.
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(props.enumerated()), id: \.element.id) { idx, prop in
                        let isSelected = selectedIndex == idx
                        let isArcStart = arcStartIndex == idx
                        HStack(alignment: .center, spacing: 8) {
                            Text(prop.label)
                                .font(.caption.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Theme.accent)
                                .frame(width: 34, alignment: .trailing)
                            Text(prop.text)
                                .font(.reading(15))
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                                .padding(.leading, CGFloat(prop.indent) * 22)
                            Spacer(minLength: 4)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: rowHeight)
                        .background(
                            isArcStart ? Color.orange.opacity(0.14)
                            : (isSelected ? Theme.accent.opacity(0.12) : (idx.isMultiple(of: 2) ? Color.secondary.opacity(0.03) : .clear)),
                            in: RoundedRectangle(cornerRadius: 6)
                        )
                        .contentShape(Rectangle())
                        .onTapGesture { handleRowTap(index: idx) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.rule, lineWidth: 0.6))
        }
    }

    private var emptyState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Start a phrasing & arcing diagram for \(passageLabel) — Words of Life automatically splits \(StudyBible.id) clauses and seeds indentation from MACULA syntax when installed.")
                .font(.callout).foregroundStyle(.secondary)
            Button("Create Discourse Arc for \(passageLabel)") {
                createArcForCurrentPassage()
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("discourseArc.quickStart")
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
    }

    private var relationPickerSheet: some View {
        let props = currentArc.map { model.actions.arcPropositions($0) } ?? []
        let firstLabel = pendingArcRange.flatMap { props[safe: $0.from]?.label } ?? "First"
        let secondLabel = pendingArcRange.flatMap { props[safe: $0.to]?.label } ?? "Second"
        return NavigationStack {
            Form {
                Picker("Logical Relationship", selection: $chosenRelation) {
                    ForEach(ArcRelationKind.allCases) { kind in
                        Text("\(kind.code) — \(kind.title)").tag(kind)
                    }
                }
                .onChange(of: chosenRelation) { _, newKind in
                    if newKind.isCoordinate {
                        chosenMainSide = .equal
                    } else if chosenMainSide == .equal {
                        chosenMainSide = .first
                    }
                }

                if !chosenRelation.isCoordinate {
                    Picker("Main Point", selection: $chosenMainSide) {
                        Text("\(firstLabel) is main (▲)").tag(ArcRelation.MainSide.first)
                        Text("\(secondLabel) is main (▼)").tag(ArcRelation.MainSide.second)
                    }
                    .pickerStyle(.segmented)
                } else {
                    Text("Coordinate relationship — both clauses carry equal weight (=).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                TextField("Optional note (e.g. 'Because of Christ’s work')", text: $relationNote)
            }
            .navigationTitle("Add Logical Arc")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showingRelationPicker = false; pendingArcRange = nil }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add Arc") { commitRelation() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 460, height: 260)
        #endif
    }

    // MARK: - Actions

    private var passageLabel: String {
        let s = max(1, start), e = max(s, end)
        return s == e ? "\(book) \(chapter):\(s)" : "\(book) \(chapter):\(s)–\(e)"
    }

    private func handleRowTap(index: Int) {
        if let startIdx = arcStartIndex {
            if startIdx < 0 {
                arcStartIndex = index
                selectedIndex = index
            } else if startIdx != index {
                pendingArcRange = (min(startIdx, index), max(startIdx, index))
                chosenMainSide = chosenRelation.isCoordinate ? .equal : .first
                relationNote = ""
                arcStartIndex = nil
                showingRelationPicker = true
            }
        } else {
            selectedIndex = (selectedIndex == index) ? nil : index
        }
    }

    private func createArcForCurrentPassage() {
        let s = max(1, start)
        let e = max(s, end == start ? min(s + 4, model.library.chapter(book, chapter)?.verses.last?.number ?? s) : end)
        let span = e - s + 1
        guard span <= DiscourseArcs.maxVerseSpan else {
            arcError = "Arc up to \(DiscourseArcs.maxVerseSpan) verses per diagram (\(passageLabel) spans \(span) verses) — narrow the selection first."
            return
        }
        let verses = model.library.verses(book, chapter, s, e, span).map { ($0.verse, $0.text) }
        guard !verses.isEmpty else {
            arcError = "\(passageLabel) isn’t loaded on this device."
            return
        }
        let outline = model.syntax.outline(book: book, chapter: chapter, start: s, end: e)
        let props = DiscourseArcs.seedPropositions(verses: verses, syntaxOutline: outline)
        let title = s == e ? "\(book) \(chapter):\(s)" : "\(book) \(chapter):\(s)–\(e)"
        do {
            let created = try model.actions.createDiscourseArc(book: book, chapter: chapter, startVerse: s, endVerse: e, title: title, propositions: props)
            activeArcUID = created.uid
            arcError = nil
            model.changed()
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func adjustIndent(arc: DiscourseArc, index: Int, delta: Int) {
        let props = model.actions.arcPropositions(arc)
        guard props.indices.contains(index) else { return }
        do {
            try model.actions.indentDiscourseArcProposition(arc, index: index, indent: props[index].indent + delta)
            arcError = nil
            model.changed()
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func splitProposition(arc: DiscourseArc, index: Int) {
        do {
            try model.actions.splitDiscourseArcProposition(arc, index: index)
            arcError = nil
            model.changed()
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func mergeProposition(arc: DiscourseArc, index: Int) {
        do {
            try model.actions.mergeDiscourseArcPropositions(arc, index: index)
            arcError = nil
            model.changed()
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func commitRelation() {
        guard let arc = currentArc, let range = pendingArcRange else { return }
        do {
            _ = try model.actions.addDiscourseArcRelation(
                arc,
                fromIndex: range.from,
                toIndex: range.to,
                kind: chosenRelation,
                mainSide: chosenRelation.isCoordinate ? .equal : chosenMainSide,
                note: relationNote
            )
            arcError = nil
            model.changed()
            showingRelationPicker = false
            pendingArcRange = nil
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func removeRelation(arc: DiscourseArc, id: String) {
        do {
            try model.actions.removeDiscourseArcRelation(arc, relationID: id)
            arcError = nil
            model.changed()
        } catch {
            arcError = error.localizedDescription
        }
    }

    private func exportOutlineToNote(_ arc: DiscourseArc) {
        guard let ch = model.library.chapter(arc.book, arc.chapter) else {
            exportStatus = "Chapter isn’t loaded on this device."
            return
        }
        let outline = DiscourseArcs.markdownOutline(
            title: arc.title,
            reference: arc.reference,
            propositions: model.actions.arcPropositions(arc),
            relations: model.actions.arcRelations(arc)
        )
        do {
            let anchor = try StudyActions.anchor(in: ch, start: arc.startVerse, end: arc.endVerse)
            _ = try model.actions.newNote(anchor, body: outline)
            model.changed()
            exportStatus = "Exported outline to a new note on \(arc.reference)."
        } catch {
            exportStatus = error.localizedDescription
        }
    }

    private func relationColor(_ kind: ArcRelationKind) -> Color {
        let pair = ChapterLayout.inkColors[kind.colorName] ?? ChapterLayout.inkColors["blue"]!
        return Color(hex: scheme == .dark ? pair.dark : pair.light)
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
