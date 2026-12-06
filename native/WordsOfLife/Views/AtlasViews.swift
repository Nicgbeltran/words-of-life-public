import SwiftUI

/// Maps in the native app (Atlas.swift; the web app's src/Atlas.tsx): a chapter's places under its
/// people and places, a place's own map, and the UBS Bible Routes as journeys. Drawn from the
/// local atlas with no map service, in the web map's colours.

/// Drawn maps, by box, so a redraw of the page doesn't clip the coastlines again.
@MainActor
final class AtlasCache {
    static let shared = AtlasCache()
    private var views: [String: Atlas.View] = [:]

    func view(_ lib: OpenLibrary, _ box: Atlas.Box) -> Atlas.View? {
        let key = String(format: "%.3f %.3f %.3f %.3f", box.west, box.south, box.east, box.north)
        if let found = views[key] { return found }
        guard let view = Atlas.view(lib, box) else { return nil }
        if views.count > 40 { views.removeAll() }
        views[key] = view
        return view
    }
}

/// Natural Earth's relief (Geo.swift), decoded once, and each map's part of it enlarged smoothly once.
@MainActor
final class ReliefCache {
    static let shared = ReliefCache()
    private var loaded: (reference: ObjectIdentifier, relief: Geo.Relief?)?
    private var parts: [String: (image: CGImage, box: Atlas.Box)] = [:]

    func relief(_ reference: ReferenceData) -> Geo.Relief? {
        if let loaded, loaded.reference == ObjectIdentifier(reference) { return loaded.relief }
        let relief = reference.relief()
        loaded = (ObjectIdentifier(reference), relief)
        parts.removeAll()
        return relief
    }

    func part(_ relief: Geo.Relief, for box: Atlas.Box, width: Double) -> (image: CGImage, box: Atlas.Box)? {
        let w = Int(min(2400, max(1, width)))
        let key = String(format: "%.3f %.3f %.3f %.3f %d", box.west, box.south, box.east, box.north, w)
        if let found = parts[key] { return found }
        guard let made = relief.smoothed(for: box, width: w) else { return nil }
        if parts.count > 24 { parts.removeAll() }
        parts[key] = made
        return made
    }
}

/// Coastlines, lakes and rivers around some places (and a journey's lines), over the land's relief;
/// tap a place for its card. A place whose site is in question is a ring; a place's possible sites
/// (Geo.Candidate) are sized by their share of current scholarship and labelled with it.
struct AtlasMap: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    var places: [Atlas.Place] = []
    var lines: [[Atlas.Point]] = []
    var height: Double = 230
    var span: Double = 1.2
    var labels = 10
    /// Label the best-known places along a journey too.
    var nearby = false
    var label = "Map"

    var body: some View {
        let coords = places.map { [$0.lon, $0.lat] } + lines.flatMap { $0 }
        if let box = Atlas.frame(coords, height: height, span: span), let view = AtlasCache.shared.view(model.openLibrary, box) {
            let shown = places + (nearby ? alongTheWay(box).filter { n in !places.contains { $0.id == n.id } } : [])
            let named = Atlas.labels(shown, box: box, height: height, most: labels)
            let relief = ReliefCache.shared.relief(model.reference)
            VStack(alignment: .leading, spacing: 3) {
                GeometryReader { geo in
                    let k = geo.size.width / Atlas.width
                    let at = Atlas.project(box, height: height)
                    // The map's part of the relief, enlarged smoothly for this map's size (two pixels a point).
                    let part = relief.flatMap { ReliefCache.shared.part($0, for: box, width: geo.size.width * 2) }
                    ZStack(alignment: .topLeading) {
                        Canvas { context, size in
                            draw(view, relief: part, at: at, scale: k, size: size, in: &context)
                            for p in shown {
                                let (x, y) = at(p.lon, p.lat)
                                if let share = p.candidate {
                                    // A possible site: larger and stronger the more scholars favour it.
                                    let r = 3 + 4 * share
                                    let dot = CGRect(x: x * k - r, y: y * k - r, width: 2 * r, height: 2 * r)
                                    context.fill(Path(ellipseIn: dot), with: .color(site.opacity(0.35 + 0.65 * share)))
                                    context.stroke(Path(ellipseIn: dot), with: .color(site), lineWidth: 1)
                                } else if p.uncertain {
                                    let dot = CGRect(x: x * k - 3.6, y: y * k - 3.6, width: 7.2, height: 7.2)
                                    context.fill(Path(ellipseIn: dot), with: .color(land))
                                    context.stroke(Path(ellipseIn: dot), with: .color(Theme.accent), lineWidth: 1.6)
                                } else {
                                    let dot = CGRect(x: x * k - 3.2, y: y * k - 3.2, width: 6.4, height: 6.4)
                                    context.fill(Path(ellipseIn: dot), with: .color(Theme.accent))
                                    context.stroke(Path(ellipseIn: dot), with: .color(land), lineWidth: 1)
                                }
                                if let right = named[p.id] {
                                    let name = p.candidate.map { "\(p.name) \(Int(($0 * 100).rounded()))%" } ?? p.name
                                    let text = context.resolve(Text(name).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.primary))
                                    let anchor: UnitPoint = right ? .leading : .trailing
                                    let point = CGPoint(x: x * k + (right ? 6 : -6), y: y * k)
                                    // A halo in the land's colour, as the web map's paint-order stroke.
                                    for (dx, dy) in [(-1.0, 0.0), (1, 0), (0, -1), (0, 1)] {
                                        let halo = context.resolve(Text(name).font(.system(size: 9.5, weight: .semibold)).foregroundStyle(land))
                                        context.draw(halo, at: CGPoint(x: point.x + dx, y: point.y + dy), anchor: anchor)
                                    }
                                    context.draw(text, at: point, anchor: anchor)
                                }
                            }
                        }
                        // Each place a tap target over its dot (a possible site opens nothing more).
                        ForEach(shown.filter { $0.candidate == nil }) { p in
                            let (x, y) = at(p.lon, p.lat)
                            Button { model.studying = .init(kind: .place, id: p.id, name: p.name) } label: {
                                Color.clear.frame(width: 18, height: 18).contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .help(p.uncertain ? "\(p.name): where it was is in question" : p.name)
                            .position(x: x * k, y: y * k)
                        }
                    }
                }
                .aspectRatio(Atlas.width / height, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(.secondary.opacity(0.3)))
                .accessibilityLabel(label)
                Text([Atlas.mapAttribution, relief == nil ? nil : Geo.reliefAttribution,
                      shown.contains(where: \.uncertain) ? "A ring: where it was is in question (OpenBible.info)" : nil]
                    .compactMap { $0 }.joined(separator: ". ")).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    private var water: Color { scheme == .dark ? Color(hex: "#173341") : Color(hex: "#d3e6f3") }
    private var land: Color { scheme == .dark ? Color(hex: "#34443a") : Color(hex: "#faf8f1") }
    private var river: Color { scheme == .dark ? Color(hex: "#4f8aa6") : Color(hex: "#8db7d6") }
    private var site: Color { Color(hex: "#b4532a") }

    private func draw(_ view: Atlas.View, relief: (image: CGImage, box: Atlas.Box)?, at: (Double, Double) -> (x: Double, y: Double),
                      scale k: Double, size: CGSize, in context: inout GraphicsContext) {
        func path(_ rings: [[Atlas.Point]], closed: Bool) -> Path {
            var p = Path()
            for ring in rings {
                for (i, point) in ring.enumerated() {
                    let (x, y) = at(point[0], point[1])
                    let cg = CGPoint(x: x * k, y: y * k)
                    if i == 0 { p.move(to: cg) } else { p.addLine(to: cg) }
                }
                if closed { p.closeSubpath() }
            }
            return p
        }
        context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(water))
        let landPath = path(view.land, closed: true)
        context.fill(landPath, with: .color(land), style: FillStyle(eoFill: true))
        // The relief under everything, on the land only, multiplied into the land's colour (its
        // white sea vanishes into the land where its coast is coarser than Natural Earth's lines).
        if let (image, cropBox) = relief {
            let (x0, y0) = at(cropBox.west, cropBox.north), (x1, y1) = at(cropBox.east, cropBox.south)
            // A copy of the context carries the clip and blend for this drawing only.
            var under = context
            under.clip(to: landPath, style: FillStyle(eoFill: true))
            under.blendMode = .multiply
            under.draw(Image(decorative: image, scale: 1).interpolation(.high),
                       in: CGRect(x: x0 * k, y: y0 * k, width: (x1 - x0) * k, height: (y1 - y0) * k))
        }
        context.stroke(landPath, with: .color(.secondary.opacity(0.35)), lineWidth: 0.6)
        context.fill(path(view.lake, closed: true), with: .color(water), style: FillStyle(eoFill: true))
        context.stroke(path(view.river, closed: false), with: .color(river), lineWidth: 1)
        context.stroke(path(lines, closed: false), with: .color(Color(hex: "#b4532a")),
                       style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }

    /// Along a journey, the most-named town in each 1.5° square within about 35 km of its route,
    /// so every stage of the journey is named.
    private func alongTheWay(_ box: Atlas.Box) -> [Atlas.Place] {
        let route = lines.flatMap { $0 }
        var cells = Set<String>()
        return model.reference.places(in: box).filter { p in
            route.isEmpty || route.contains { abs($0[0] - p.lon) < 0.35 && abs($0[1] - p.lat) < 0.3 }
        }.filter { p in
            cells.insert("\(Int((p.lon / 1.5).rounded(.down))):\(Int((p.lat / 1.5).rounded(.down)))").inserted
        }
    }
}

/// One of the UBS Bible Routes: where it is told, and the journey on its map.
struct JourneyPage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let close: () -> Void

    var body: some View {
        if let route = Atlas.route(model.openLibrary, id) {
            VStack(alignment: .leading, spacing: 12) {
                PageHeader(title: route.name, subtitle: "Journey \(route.number) in the UBS Bible Routes")
                if !route.passages.isEmpty {
                    PageSection(title: "Told in") {
                        ForEach(route.passages) { ref in PassageButton(passage: model.passage(ref, most: 3), lines: 3, leaving: close) }
                    }
                }
                AtlasMap(lines: route.lines, height: 300, span: 0.6, labels: 12, nearby: true, label: route.name)
                Attribution(Atlas.routesAttribution)
            }
        } else {
            Text("That journey isn’t in the atlas (README › Open library).").foregroundStyle(.secondary)
        }
    }
}

/// The UBS Bible Routes, every journey by number: the Routes cover's page in the Library (lane
/// reader-fixes, wol-walk-1020-ubs-routes-dead), each opening on its map.
struct JourneysPage: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Journeys", subtitle: "The journeys told in the Bible, each on its map with where it is told.")
            JourneyList()
            Attribution(Atlas.routesAttribution)
        }
    }
}

/// Every journey, by number, with a field to find one. Read once, on a worker, never in the body.
struct JourneyList: View {
    @Environment(AppModel.self) private var model
    @State private var filter = ""
    @State private var routes: [Atlas.Route]?

    var body: some View {
        // A stack, not a Group: an empty Group is no view, and its `.task` would never run.
        VStack(alignment: .leading, spacing: 8) {
            if let routes, !routes.isEmpty {
                TextField("Find any of the \(routes.count): Exodus, Paul, Elijah…", text: $filter).textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("journeys.find")
                let shown = filter.isEmpty ? routes : routes.filter { $0.name.localizedCaseInsensitiveContains(filter) }
                ForEach(shown) { r in
                    PushLink(value: OpenLibrary.Page.journey(r.id)) {
                        HStack {
                            Text(r.name).font(.callout).multilineTextAlignment(.leading)
                            Spacer(minLength: 8)
                            Text(r.number).font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, LibraryPage.touch ? 8 : 2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("journey.\(r.id)")
                }
                if !filter.isEmpty && shown.isEmpty {
                    Text("No journey’s name has those words.").font(.caption).foregroundStyle(.secondary)
                }
            } else if routes == nil {
                ProgressView().controlSize(.small)
            } else {
                Text("The journeys aren’t on this device yet (README › Open library).").foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            guard routes == nil else { return }
            routes = await model.openLibrary.journeys()
        }
    }
}

/// On a place's page, where it was (OpenBible.info, Geo.swift): every site proposed for it on one
/// map, sized by its share of current scholarship, then each with that share in words and number,
/// how the sources voted, how it's reached, where its coordinates came from, and its photo; and the
/// works OpenBible counted. No site is put forward as the place: the strongest comes first.
struct WhereItWasSection: View {
    @Environment(AppModel.self) private var model
    let peoplePlace: String
    let name: String

    var body: some View {
        let places = model.reference.geoPlaces(forPeoplePlace: peoplePlace)
        if !places.isEmpty {
            Section("Where it was") {
                let markers = model.reference.candidatePlaces(places)
                if !markers.isEmpty {
                    AtlasMap(places: markers, height: 220, span: 0.6, labels: 8, label: "Sites proposed for \(name)")
                }
                ForEach(places) { place in
                    if places.count > 1 || !place.comment.isEmpty {
                        Text(place.name + (place.comment.isEmpty ? "" : " (\(place.comment))") + " · named in \(place.verses) verses")
                            .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    if !place.unresolved.isEmpty { Text(place.unresolved).font(.callout) }
                    ForEach(place.candidates) { c in CandidateRow(candidate: c, best: c.order == 0 && !place.sites.isEmpty) }
                    if !place.sources.isEmpty {
                        DisclosureGroup("Works OpenBible counted (\(place.sources.count))") {
                            ForEach(Array(place.sources.enumerated()), id: \.offset) { _, s in
                                VStack(alignment: .leading, spacing: 1) {
                                    if let url = URL(string: s.url), !s.url.isEmpty {
                                        Link(s.name, destination: url).font(.caption)
                                    } else {
                                        Text(s.name).font(.caption)
                                    }
                                    if !s.detail.isEmpty { Text(s.detail).font(.caption2).foregroundStyle(.secondary) }
                                }
                            }
                        }
                        .font(.caption)
                    }
                }
                Text(Self.credit(places)).font(.caption2).foregroundStyle(.secondary)
            }
        }
    }
}

extension WhereItWasSection {
    /// OpenBible's credit, OpenStreetMap's where its coordinates are used, and the photos'.
    static func credit(_ places: [Geo.Place]) -> String {
        let osm = places.contains { place in place.candidates.contains { $0.osm } }
        return [Geo.attribution, osm ? Geo.osmAttribution : nil, Geo.photoAttribution].compactMap { $0 }.joined(separator: ". ") + "."
    }
}

/// One proposed site: its photo, name, share of scholarship and the evidence for it.
struct CandidateRow: View {
    @Environment(AppModel.self) private var model
    let candidate: Geo.Candidate
    var best = false
    /// The photo shown large under the row, with its credits (a tap on the small one). Inline,
    /// not a page: a link in an iPhone or iPad list row takes the whole row.
    @State private var enlarged = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row
            if enlarged, let photo = candidate.photo, let image = PlacePhotoCache.image(photo.id, from: model.reference) {
                Image(platform: image).resizable().scaledToFit().frame(maxWidth: 448, maxHeight: 448)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                PictureCredits(caption: photo.caption, creator: photo.creator, licence: photo.licence, licenceURL: photo.licenceURL,
                               sourceURL: photo.sourceURL, what: photo.satellite ? "Satellite view" : "Photo")
            }
        }
    }

    private var row: some View {
        let c = candidate
        return HStack(alignment: .top, spacing: 10) {
            if let photo = c.photo {
                Button { enlarged.toggle() } label: {
                    if let image = PlacePhotoCache.image(photo.id, from: model.reference) {
                        Image(platform: image).resizable().scaledToFill().frame(width: 64, height: 64)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    }
                }
                .buttonStyle(.borderless)
                .help(photo.caption + " · " + photo.credit)
                .accessibilityLabel("Photo of \(c.name)")
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(c.name).font(.reading(16)).fontWeight(best ? .semibold : .regular)
                    if c.hasSite, let percent = c.percent {
                        Text("\(c.confidence) · \(percent)%").font(.caption.weight(.semibold))
                            .foregroundStyle(percent >= 50 ? Theme.accent : percent >= 15 ? Color.orange : Color.secondary)
                    } else if !c.confidence.isEmpty {
                        Text(c.confidence).font(.caption).foregroundStyle(.secondary)
                    }
                }
                if !c.votes.isEmpty { Text(c.votes + (c.trend.isEmpty ? "" : "; \(c.trend)")).font(.caption).foregroundStyle(.secondary) }
                let how = Self.how(c)
                if !how.isEmpty { Text(how).font(.caption).foregroundStyle(.secondary) }
                if c.hasSite, let lat = c.latitude, let lon = c.longitude {
                    HStack(spacing: 6) {
                        Text(String(format: "%.3f°, %.3f°", lat, lon)).font(.caption2).foregroundStyle(.secondary)
                        if !c.coordinates.isEmpty {
                            let from = "from \(c.coordinates)" + (c.osm ? " (ODbL)" : "")
                            if let url = URL(string: c.coordinatesURL), !c.coordinatesURL.isEmpty {
                                Link(from, destination: url).font(.caption2)
                            } else {
                                Text(from).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                if let photo = c.photo { Text(photo.credit).font(.caption2).foregroundStyle(.secondary) }
                if !c.claims.isEmpty {
                    DisclosureGroup("Notes on the site (\(c.claims.count))") {
                        ForEach(Array(c.claims.enumerated()), id: \.offset) { _, claim in Text(claim).font(.study(12)).textSelection(.enabled) }
                    }
                    .font(.caption)
                }
            }
        }
        .padding(.vertical, 2)
    }

    /// "somewhere within 5 km" for a site known only to a circle.
    static func within(_ metres: Int) -> String {
        "somewhere within " + (metres >= 1000 ? "\(metres / 1000) km" : "\(metres) m")
    }

    /// How the site is reached and how precisely it's known, in one line.
    static func how(_ c: Geo.Candidate) -> String {
        var parts: [String] = [c.how]
        if !c.via.isEmpty { parts.append("by way of \(c.via)") }
        parts.append(c.precision)
        if let radius = c.radius { parts.append(within(radius)) }
        return parts.filter { !$0.isEmpty }.joined(separator: "; ")
    }
}
