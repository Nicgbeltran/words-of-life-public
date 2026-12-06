import SwiftUI

struct EarlierVersionsButton: View {
    @Environment(AppModel.self) private var model
    let target: HistoryTarget
    var available: Bool {
        switch target.kind {
        case "note": return model.actions.revisions(of: target.item).count > 1
        case "highlight": return model.actions.markVersions(of: target.item).count > 1
        default: return History.placeMoments(model.historyData, place: target.item).count > 1
        }
    }
    var body: some View {
        if available {
            Button { model.openEarlierVersions(target) } label: { Image(systemName: "arrow.counterclockwise") }
                .buttonStyle(.borderless).help("Earlier Versions…")
                .accessibilityLabel("Earlier Versions…")
                .accessibilityIdentifier("history.earlier." + target.kind)
        }
    }
}

struct VersionsView: View {
    @Environment(AppModel.self) private var model
    let opened: HistoryTarget
    init(target: HistoryTarget) { opened = target }
    @State private var compare: String?
    @State private var broughtBack = false
    /// Opened for a page (kind "page", lane margin-writing): the place chosen from its list, nil
    /// while the list shows. Every other kind is its own target, as before.
    @State private var chosen: HistoryPagePlaces.Row?
    private var target: HistoryTarget { chosen.map { .init(kind: "place", item: $0.id) } ?? opened }
    private var moments: [History.Moment] {
        switch target.kind {
        case "note": return model.actions.revisions(of: target.item).map { .init(id: $0.uid, at: $0.createdAt, device: $0.device, label: "Note") }
        case "highlight": return model.actions.markVersions(of: target.item).sorted { ($0.createdAt, $0.uid) > ($1.createdAt, $1.uid) }
            .map { .init(id: $0.uid, at: $0.createdAt, device: $0.device, label: $0.removed ? "Removed highlight" : "Highlight") }
        default: return History.placeMoments(model.historyData, place: target.item)
        }
    }
    var body: some View {
        if opened.kind == "page", chosen == nil {
            PagePlacesList { broughtBack = false; chosen = $0 }
        } else {
            versions
        }
    }
    private var versions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if opened.kind == "page" {
                    // A step back to the page's list, named for where it goes ("‹ James 2"; branch
                    // review: "This Page" read as the leaf's own page inside a leaf's versions).
                    Button { compare = nil; chosen = nil } label: {
                        Label(model.historyPlaces?.heading ?? "Back", systemImage: "chevron.left").lineLimit(1)
                    }
                    .accessibilityIdentifier("history.places.back")
                }
                Text("Earlier Versions…").font(.headline)
                Spacer()
                // Close the owning item, including after Compare has presented another sheet.
                // The child closes only its comparison; this Done clears the root presentation.
                Button("Done") { compare = nil; model.historyTarget = nil }
                    .keyboardShortcut(.cancelAction).accessibilityIdentifier("history.versionsDone")
            }
            if let chosen { Text(chosen.title).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("history.place.title") }
            if broughtBack { Label("Brought back as new writing", systemImage: "checkmark") }
            if !model.historyUndo.isEmpty {
                Button("Undo Bring Back") { model.undoHistoryBringBack(); broughtBack = false }.accessibilityIdentifier("history.undo")
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(moments) { moment in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(moment.at.formatted(date: .abbreviated, time: .shortened) + (moment.device.isEmpty ? "" : " · " + moment.device)).font(.caption)
                            Text(moment.label).font(.caption.bold())
                            if target.kind == "note", let note = model.actions.revisions(of: target.item).first(where: { $0.uid == moment.id }) {
                                Text(DrawingFormat.typedWords(of: note.body)).lineLimit(5)
                            }
                            HStack {
                                Button("Compare") { compare = moment.id }.accessibilityIdentifier("history.compare")
                                Button("Bring Back") {
                                    model.prepareHistoryTransition {
                                        broughtBack = model.performBringBack(target, version: moment.id)
                                    }
                                }
                                .disabled(refusal(moment) != nil)
                                .accessibilityIdentifier("history.bringBack")
                            }
                            if let why = refusal(moment) { Text(why).font(.caption).foregroundStyle(.secondary).accessibilityIdentifier("history.refusal") }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(10).background(Theme.card, in: RoundedRectangle(cornerRadius: 8))
                    }
                }
            }
        }
        .padding().sheetSize(minWidth: 440, minHeight: 420).accessibilityElement(children: .contain).accessibilityIdentifier("history.versions")
        .sheet(item: Binding(get: { compare.map { VersionComparisonID(id: $0) } }, set: { compare = $0?.id })) { item in
            VersionCompareView(target: target, version: item.id, close: { compare = nil })
        }
    }
    private func refusal(_ moment: History.Moment) -> String? {
        target.kind == "place" || target.kind == "ink" ? model.actions.placeBringBackPlan(target.item, moment: moment, snapshot: model.historyData).0.refusal : nil
    }
}
private struct VersionComparisonID: Identifiable { var id: String }

struct VersionCompareView: View {
    @Environment(AppModel.self) private var model
    let target: HistoryTarget
    let version: String
    let close: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text("Compare").font(.headline); Spacer(); Button("Done", action: close).accessibilityIdentifier("history.compareDone") }
            Text("Added writing glows; removed writing ghosts. Added words are marked; removed words are struck through.").font(.caption).foregroundStyle(.secondary)
            ScrollView {
                if target.kind == "note" {
                    let before = model.actions.revisions(of: target.item).first { $0.uid == version }?.body ?? ""
                    let after = model.actions.note(target.item).map(model.actions.body) ?? ""
                    Text(comparedText(before, after)).textSelection(.enabled).accessibilityIdentifier("history.textCompare")
                    let data = model.historyData
                    if let leaf = data.places.first(where: { $0.kind == "leaf" && $0.note == target.item }), leaf.unavailable == nil,
                       let revision = data.revisions.first(where: { $0.id == version }) {
                        AnyView(leafComparison(data, place: leaf.id, at: revision.at))
                    } else {
                        let oldDrawings = DrawingFormat.references(in: before), newDrawings = DrawingFormat.references(in: after)
                        ForEach(Array(Set(oldDrawings + newDrawings)).sorted(), id: \.self) { uid in
                            if let drawing = model.actions.drawing(uid) {
                                DrawingPicture(data: drawing).opacity(newDrawings.contains(uid) ? 1 : 0.25)
                                    .shadow(color: oldDrawings.contains(uid) ? .clear : .yellow, radius: 6)
                            }
                        }
                    }
                } else if target.kind == "highlight" {
                    if let old = model.actions.markVersions(of: target.item).first(where: { $0.uid == version }),
                       let snapshot = MarkVersions.snapshot(old.snapshot), let current = model.actions.markRow(target.item) {
                        Text(comparedText(snapshot.anchor.quote, current.quote))
                        Text("\(snapshot.color) · \(snapshot.style) → \(current.color) · \(current.style)").font(.caption)
                    }
                } else {
                    let data = model.historyData
                    if let moment = History.placeMoments(data, place: target.item).first(where: { $0.id == version }) {
                        if data.places.first(where: { $0.id == target.item })?.kind == "leaf" {
                            AnyView(leafComparison(data, place: target.item, at: moment.at, through: moment.id))
                        } else {
                            HistoryInkCompare(before: History.placeState(data, place: target.item, at: moment.at, through: moment.id),
                                after: History.placeState(data, place: target.item, at: .distantFuture), words: target.kind == "ink")
                        }
                    }
                }
            }
        }.padding().sheetSize(minWidth: 440, minHeight: 400)
    }
    private func leafComparison(_ data: History.Snapshot, place: String, at: Date, through: String? = nil) -> some View {
        let before = History.leafPages(data, place: place, at: at, through: through)
        let after = History.leafPages(data, place: place, at: .distantFuture)
        let pages = before.map { $0.0 } + after.map { $0.0 }.filter { id in !before.contains { $0.0 == id } }
        return ForEach(pages, id: \.self) { id in
            let old = before.first { $0.0 == id }, now = after.first { $0.0 == id }
            if let drawing = now?.1 ?? old?.1 {
                HistoryInkCompare(before: History.pageElements(data, place: place, page: id, at: at, through: through),
                    after: History.pageElements(data, place: place, page: id, at: .distantFuture), geometry: drawing)
            }
        }
    }
    private func comparedText(_ before: String, _ after: String) -> AttributedString {
        var text = AttributedString()
        for part in History.textDiff(before: DrawingFormat.typedWords(of: before), after: DrawingFormat.typedWords(of: after)) {
            var run = AttributedString(part.text)
            if part.kind == "removed" { run.strikethroughStyle = .single; run.foregroundColor = .secondary }
            if part.kind == "added" { run.backgroundColor = .yellow.opacity(0.3) }
            text.append(run)
        }
        return text
    }
}

struct HistoryInkCompare: View {
    let before: [WritingElement]
    let after: [WritingElement]
    var words = false
    var geometry: DrawingData? = nil
    var body: some View {
        let page = geometry ?? WritingLeaves.drawing(before + after)
        Canvas { context, size in
            let old = Set(before.map(\.id)), current = Set(after.map(\.id))
            for element in History.unique(before + after, id: \.id) {
                var layer = context
                if !current.contains(element.id) { layer.opacity = 0.22 }
                if !old.contains(element.id) { layer.addFilter(.shadow(color: .yellow, radius: 5)) }
                if words, let stroke = element.value(InkStroke.self) {
                    var path = Path()
                    for (i, point) in stroke.points.enumerated() where point.count >= 2 {
                        let p = CGPoint(x: (point[0] + 1) * 18, y: (point[1] + 1) * 18)
                        if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
                    }
                    layer.stroke(path, with: .color(Color(hex: "#303030")), lineWidth: stroke.width * 18)
                } else {
                    var drawing = WritingLeaves.Geometry(page).drawing
                    switch element.kind {
                    case "stroke": if let v = element.value(DrawingData.Stroke.self) { drawing.strokes = [v] }
                    case "text": if let v = element.value(DrawingData.Text.self) { drawing.texts = [v] }
                    case "shape": if let v = element.value(DrawingData.Shape.self) { drawing.shapes = [v] }
                    case "tape": if let v = element.value(DrawingData.Tape.self) { drawing.tapes = [v] }
                    default: break
                    }
                    DrawingPicture.paint(drawing, in: &layer, size: size, dark: false, paper: false)
                }
            }
        }.aspectRatio(geometry.map { Double($0.width) / max(Double($0.height), WritingLeaves.bounds($0).map { Double($0.maxY) } ?? 0, 1) } ?? 1.4, contentMode: .fit).accessibilityLabel("Ink comparison, added glows and removed ghosts").accessibilityIdentifier("history.inkCompare")
    }
}
