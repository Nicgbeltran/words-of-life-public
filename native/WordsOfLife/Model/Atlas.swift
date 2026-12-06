import Foundation

/// The offline atlas (server/atlas.py; the web app's 0.18): Natural Earth's coastlines, lakes and
/// rivers and the UBS Bible Routes, read only from `library.sqlite3` with the rest of the open
/// library, and drawn in the app with no map service. Coordinates are [longitude, latitude].
/// The clipping, simplifying and framing are the Python's and src/Atlas.tsx's, so both apps draw
/// the same map.
enum Atlas {
    typealias Point = [Double]
    struct Box: Equatable {
        var west: Double, south: Double, east: Double, north: Double
    }
    struct View {
        var land: [[Point]] = []
        var lake: [[Point]] = []
        var river: [[Point]] = []
    }
    struct Route: Identifiable {
        var id: Int
        var number: String
        var name: String
        var lines: [[Point]] = []
        /// Where the Bible tells it (server/atlas.py's table).
        var passages: [OpenLibrary.Ref] = []
    }
    /// A place on a map: its dot, its name, and how often it is named (the most-named are labelled).
    struct Place: Identifiable, Hashable {
        var id: String
        var name: String
        var lat: Double
        var lon: Double
        var weight = 0
        /// A place whose site is in question (Geo.swift): drawn as a ring, not a dot.
        var uncertain = false
        /// One of several possible sites of a place (Geo.Candidate): its share of current
        /// scholarship (0 to 1) sizes it, and tapping it opens nothing.
        var candidate: Double?
    }

    static let region = Box(west: -12, south: 5, east: 80, north: 48)
    static let mapAttribution = "Coastlines, lakes and rivers: Natural Earth (public domain)"
    static let routesAttribution = "Bible routes © United Bible Societies 2023 (MARBLE; Leen Ritmeyer), CC BY-SA 4.0"
    /// The web map's width; its heights are in the same units.
    static let width: Double = 360

    // MARK: Shapes (server/atlas.py)

    /// A polygon ring clipped to a rectangle (Sutherland–Hodgman).
    static func clipRing(_ ring: [Point], _ b: Box) -> [Point] {
        func clip(_ points: [Point], _ inside: (Point) -> Bool, _ cross: (Point, Point) -> Point) -> [Point] {
            guard var previous = points.last else { return [] }
            var out: [Point] = []
            for current in points {
                if inside(current) {
                    if !inside(previous) { out.append(cross(previous, current)) }
                    out.append(current)
                } else if inside(previous) {
                    out.append(cross(previous, current))
                }
                previous = current
            }
            return out
        }
        func atX(_ x: Double) -> (Point, Point) -> Point {
            { a, b in [x, a[1] + (x - a[0]) * (b[1] - a[1]) / (b[0] - a[0] == 0 ? 1e-12 : b[0] - a[0])] }
        }
        func atY(_ y: Double) -> (Point, Point) -> Point {
            { a, b in [a[0] + (y - a[1]) * (b[0] - a[0]) / (b[1] - a[1] == 0 ? 1e-12 : b[1] - a[1]), y] }
        }
        var points = ring
        points = clip(points, { $0[0] >= b.west }, atX(b.west))
        points = clip(points, { $0[0] <= b.east }, atX(b.east))
        points = clip(points, { $0[1] >= b.south }, atY(b.south))
        points = clip(points, { $0[1] <= b.north }, atY(b.north))
        return points
    }

    /// The runs of a line inside a rectangle (keeping the point either side, for continuity).
    static func clipLine(_ line: [Point], _ b: Box) -> [[Point]] {
        func inside(_ p: Point) -> Bool { b.west <= p[0] && p[0] <= b.east && b.south <= p[1] && p[1] <= b.north }
        var runs: [[Point]] = [], current: [Point] = []
        for (i, p) in line.enumerated() {
            let near = inside(p) || (i > 0 && inside(line[i - 1])) || (i + 1 < line.count && inside(line[i + 1]))
            if near {
                current.append(p)
            } else if !current.isEmpty {
                runs.append(current)
                current = []
            }
        }
        if !current.isEmpty { runs.append(current) }
        return runs.filter { $0.count > 1 }
    }

    /// Drops points closer than `tolerance` to the last kept one; rounds to 0.001°.
    static func simplify(_ points: [Point], _ tolerance: Double, closed: Bool = false) -> [Point] {
        func round3(_ p: Point) -> Point { [(p[0] * 1000).rounded() / 1000, (p[1] * 1000).rounded() / 1000] }
        guard points.count >= 3 else { return points.map(round3) }
        var kept = [points[0]]
        for p in points.dropFirst().dropLast() where abs(p[0] - kept[kept.count - 1][0]) > tolerance || abs(p[1] - kept[kept.count - 1][1]) > tolerance {
            kept.append(p)
        }
        kept.append(points[points.count - 1])
        var out: [Point] = []
        for p in kept.map(round3) where out.last != p { out.append(p) }
        return !closed || out.count >= 4 ? out : []
    }

    static func decode(_ text: String) -> [Point] {
        (try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [[Double]]) ?? []
    }

    /// The coastlines, lakes and rivers inside a box, clipped to it and simplified for its size.
    static func view(_ lib: OpenLibrary, _ b: Box) -> View? {
        guard b.east > b.west, b.north > b.south, b.east - b.west <= 60, b.north - b.south <= 45 else { return nil }
        var found = false
        lib.query("SELECT 1 FROM sqlite_master WHERE name='geo'") { _ in found = true }
        guard found else { return nil }
        let tolerance = max(b.east - b.west, b.north - b.south) / 500
        var out = View()
        lib.query("SELECT kind,coords FROM geo WHERE east>=? AND west<=? AND north>=? AND south<=?",
                  [b.west, b.east, b.south, b.north].map { $0 as Any? }) { r in
            let coords = decode(r.text(1))
            switch r.text(0) {
            case "river":
                for run in clipLine(coords, b) {
                    let simple = simplify(run, tolerance)
                    if simple.count > 1 { out.river.append(simple) }
                }
            case let kind:
                let ring = simplify(clipRing(coords, b), tolerance, closed: true)
                if !ring.isEmpty { if kind == "lake" { out.lake.append(ring) } else { out.land.append(ring) } }
            }
        }
        return out
    }

    // MARK: Journeys

    static func routes(_ lib: OpenLibrary) -> [Route] {
        var found: [Route] = []
        lib.query("SELECT id,number,name FROM routes ORDER BY id") { found.append(Route(id: $0.int(0), number: $0.text(1), name: $0.text(2))) }
        return found
    }

    static func route(_ lib: OpenLibrary, _ id: Int) -> Route? {
        var found: Route?
        lib.query("SELECT id,number,name,coords FROM routes WHERE id=?", [id]) { r in
            let lines = (try? JSONSerialization.jsonObject(with: Data(r.text(3).utf8)) as? [[[Double]]]) ?? []
            found = Route(id: r.int(0), number: r.text(1), name: r.text(2), lines: lines)
        }
        lib.query("SELECT book,start,finish FROM route_refs WHERE route=? ORDER BY rowid", [id]) { r in
            found?.passages.append(OpenLibrary.Ref(book: r.text(0), start: r.int(1), finish: r.int(2)))
        }
        return found
    }

    /// The journeys told in a chapter (the First Missionary Journey under Acts 13 and 14).
    static func toldIn(_ lib: OpenLibrary, book: String, chapter: Int) -> [Route] {
        var found: [Route] = []
        lib.query("""
            SELECT DISTINCT r.id,r.number,r.name FROM route_refs f JOIN routes r ON r.id=f.route
            WHERE f.book=? AND f.start<=? AND f.finish>=? ORDER BY r.id
            """, [book, OpenLibrary.position(chapter, 999), OpenLibrary.position(chapter, 0)]) {
            found.append(Route(id: $0.int(0), number: $0.text(1), name: $0.text(2)))
        }
        return found
    }

    // MARK: Framing and drawing (src/Atlas.tsx)

    /// A box around the points and lines, padded, at least `span` degrees high, shaped like the map.
    static func frame(_ coords: [Point], height: Double, span: Double) -> Box? {
        guard !coords.isEmpty else { return nil }
        let lons = coords.map { $0[0] }, lats = coords.map { $0[1] }
        let west = lons.min()!, east = lons.max()!, south = lats.min()!, north = lats.max()!
        let padLat = max(span, (north - south) * 1.3) / 2
        let midLat = (north + south) / 2, midLon = (east + west) / 2
        let cos = Foundation.cos(midLat * .pi / 180)
        var halfLat = padLat
        var halfLon = halfLat * (width / height) / cos
        if (east - west) / 2 > halfLon * 0.77 {
            halfLon = (east - west) / 2 * 1.3
            halfLat = halfLon * cos * height / width
        }
        return Box(west: max(region.west, midLon - halfLon), south: max(region.south, midLat - halfLat),
                   east: min(region.east, midLon + halfLon), north: min(region.north, midLat + halfLat))
    }

    /// Where a longitude and latitude fall on a map `height` high (and `width` wide).
    static func project(_ b: Box, height: Double) -> (Double, Double) -> (x: Double, y: Double) {
        let kx = width / (b.east - b.west), ky = height / (b.north - b.south)
        return { lon, lat in ((lon - b.west) * kx, (b.north - lat) * ky) }
    }

    /// Which places get a label: the most-named first, each to the right of its dot (or left, near
    /// the right edge), skipping any label that would overlap one already placed.
    static func labels(_ places: [Place], box: Box, height: Double, most: Int) -> [String: Bool] {
        let at = project(box, height: height)
        var placed: [[Double]] = [], labelled: [String: Bool] = [:]  // id: label on the right
        for p in places.sorted(by: { $0.weight > $1.weight }) {
            if labelled.count >= most { break }
            let (x, y) = at(p.lon, p.lat)
            let w = 2 + Double(p.name.count) * 5.4
            let right = x + 5 + w <= width
            let rect = right ? [x + 4, y - 6, x + 5 + w, y + 6] : [x - 5 - w, y - 6, x - 4, y + 6]
            if rect[0] < 0 || placed.contains(where: { rect[0] < $0[2] && $0[0] < rect[2] && rect[1] < $0[3] && $0[1] < rect[3] }) { continue }
            placed.append(rect)
            labelled[p.id] = right
        }
        return labelled
    }
}

extension ReferenceData {
    /// The most-named places inside a map's box (server/people.py `in_box`), for labelling a journey.
    func places(in b: Atlas.Box, limit: Int = 300) -> [Atlas.Place] {
        var found: [Atlas.Place] = []
        queryPeople("""
            SELECT id,display,lat,lon,verse_count FROM places WHERE lat BETWEEN ? AND ? AND lon BETWEEN ? AND ?
            AND feature NOT IN ('Region','Water') ORDER BY verse_count DESC LIMIT ?
            """, [b.south, b.north, b.west, b.east, min(300, limit)]) { r in
            found.append(Atlas.Place(id: r.text(0), name: r.text(1), lat: r.double(2), lon: r.double(3), weight: r.int(4)))
        }
        return found
    }

    /// The chapter's places with where they are, for its map (most named weighs most).
    func chapterPlaces(book: String, chapter: Int) -> [Atlas.Place] {
        var found: [Atlas.Place] = []
        queryPeople("""
            SELECT p.id,p.display,p.lat,p.lon,COUNT(*) FROM mentions m JOIN places p ON p.id=m.ident
            WHERE m.kind='place' AND m.book=? AND m.chapter=? AND p.lat IS NOT NULL AND p.lon IS NOT NULL GROUP BY p.id
            """, [book, chapter]) { r in
            found.append(Atlas.Place(id: r.text(0), name: r.text(1), lat: r.double(2), lon: r.double(3), weight: r.int(4)))
        }
        // A place whose site is in question (OpenBible, Geo.swift) is drawn as a ring.
        let disputed = disputedPlaces(found.map(\.id))
        for i in found.indices where disputed.contains(found[i].id) { found[i].uncertain = true }
        return found
    }

    /// A place's possible sites on its map (Geo.swift): each candidate with a site, best first,
    /// sized by its share of current scholarship.
    func candidatePlaces(_ places: [Geo.Place]) -> [Atlas.Place] {
        places.flatMap { place in
            place.sites.map { c in
                Atlas.Place(id: c.id, name: c.name, lat: c.latitude ?? 0, lon: c.longitude ?? 0, weight: c.score ?? 0,
                            candidate: Double(c.percent ?? 0) / 100)
            }
        }
    }
}
