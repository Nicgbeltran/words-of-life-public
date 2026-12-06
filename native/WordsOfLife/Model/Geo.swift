import CoreGraphics
import CoreImage
import Foundation
import ImageIO

/// Where the Bible's places were (server/geo.py writes `atlas.sqlite3`; docs/native-plan.md
/// decision 71): OpenBible.info's places, each with every modern site proposed for it and how
/// confident current scholarship is in each (its score out of 1000), the sources' votes and the
/// works OpenBible counted; a photograph of each site under its own licence; and Natural Earth's
/// shaded relief for the Bible lands, drawn under the atlas. Theographic's places (people.sqlite3)
/// are joined to OpenBible's by name and the verses they share, so a place's page shows all its
/// candidates rather than one coordinate chosen silently. Read only, from the reference folder
/// (iPhone and iPad get the file through ReferenceSync); a missing file turns it all off.
enum Geo {
    struct Photo: Hashable, Identifiable {
        var id: String
        var caption: String
        var creator: String
        var licence: String
        var licenceURL: String
        var sourceURL: String
        var satellite = false

        /// "Photo: KlausFoehl, CC BY-SA 3.0"
        var credit: String {
            let who = [creator, licence].filter { !$0.isEmpty }.joined(separator: ", ")
            return (satellite ? "Satellite view" : "Photo") + (who.isEmpty ? "" : ": " + who)
        }
    }

    /// One modern site proposed for a place (or a reading with no site: location unknown, not a place).
    struct Candidate: Hashable, Identifiable {
        var place: String
        var order: Int
        var location: String?
        var name: String
        var longitude: Double?
        var latitude: Double?
        /// OpenBible's score out of 1000 (current scholarship); nil when it gives none.
        var score: Int?
        var confidence: String
        /// How it's identified ("near Gibeah", "another name for Abila"), and the places it's reached by way of.
        var how = ""
        var via = ""
        /// point, center (with a radius), representative point (a region or road), settlement, special.
        var kind = ""
        var radius: Int?
        /// "21 sources: 4 likely, 13 possible, 3 unlikely, 1 unsure", and how many.
        var votes = ""
        var sources = 0
        var trend = ""
        var precision = ""
        /// Where the coordinates came from (Wikidata, OpenStreetMap…), and whether they are OpenStreetMap's (ODbL).
        var coordinates = ""
        var coordinatesURL = ""
        var osm = false
        var otherNames = ""
        var claims: [String] = []
        var photo: Photo?
        var id: String { "\(place)#\(order)" }
        var hasSite: Bool { longitude != nil && latitude != nil }
        /// The score as a share of current scholarship (OpenBible: 500 of 1000 is 50%).
        var percent: Int? { score.map { max(0, min(1000, $0)) / 10 } }
    }

    struct Source: Hashable {
        var name: String
        var year: Int?
        var url: String
        var detail: String
    }

    /// One of OpenBible's places, with all its candidates (best first) and the works it counted.
    struct Place: Hashable, Identifiable {
        var id: String
        var name: String
        var comment = ""
        var verses = 0
        /// Set when no candidate has a site ("Where it was is unknown").
        var unresolved = ""
        var candidates: [Candidate] = []
        var sources: [Source] = []
        var sites: [Candidate] { candidates.filter(\.hasSite) }
        /// Whether its site is in question: no candidate reaches OpenBible's high confidence (500).
        var disputed: Bool { (sites.first?.score ?? 0) < 500 || sites.count > 1 && (sites[1].score ?? 0) >= 150 }
    }

    /// A photo of a place a chapter names: its best candidate that has one.
    struct ChapterPhoto: Hashable, Identifiable {
        var photo: Photo
        var place: String
        var placeName: String
        var site: String
        var confidence: String
        var id: String { photo.id }
    }

    /// Natural Earth's relief for the atlas's region, and where its edges are.
    struct Relief {
        var box: Atlas.Box
        var image: CGImage
        var width: Int { image.width }
        var height: Int { image.height }

        /// The whole pixels covering a map's box, and the box those pixels cover exactly (plate
        /// carrée: degrees map straight onto pixels), so the crop is drawn where it belongs.
        func crop(for b: Atlas.Box) -> (pixels: CGRect, box: Atlas.Box)? {
            let w = Double(width), h = Double(height)
            let kx = w / (box.east - box.west), ky = h / (box.north - box.south)
            let x0 = max(0, ((b.west - box.west) * kx).rounded(.down)), x1 = min(w, ((b.east - box.west) * kx).rounded(.up))
            let y0 = max(0, ((box.north - b.north) * ky).rounded(.down)), y1 = min(h, ((box.north - b.south) * ky).rounded(.up))
            guard x1 > x0, y1 > y0 else { return nil }
            return (CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0),
                    Atlas.Box(west: box.west + x0 / kx, south: box.north - y1 / ky, east: box.west + x1 / kx, north: box.north - y0 / ky))
        }

        /// The crop for a map, enlarged smoothly to about `width` pixels across: the relief has 2.5 km
        /// pixels, which a close map would otherwise draw as blocks. It is doubled step by step, then
        /// softened in proportion to the enlargement, so the hills shade into each other.
        func smoothed(for b: Atlas.Box, width: Int) -> (image: CGImage, box: Atlas.Box)? {
            guard let crop = crop(for: b), let part = image.cropping(to: crop.pixels) else { return nil }
            let scale = max(1, Double(width) / crop.pixels.width)
            let w = Int((crop.pixels.width * scale).rounded()), h = Int((crop.pixels.height * scale).rounded())
            guard scale > 1.01, w <= 4096, h <= 4096 else { return (part, crop.box) }
            func scaled(_ image: CGImage, _ w: Int, _ h: Int) -> CGImage? {
                guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
                context.interpolationQuality = .medium
                context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
                return context.makeImage()
            }
            var out = part
            while out.width * 2 < w, let bigger = scaled(out, out.width * 2, out.height * 2) { out = bigger }
            guard let sized = scaled(out, w, h) else { return (part, crop.box) }
            guard scale > 2 else { return (sized, crop.box) }
            let input = CIImage(cgImage: sized)
            let soft = input.clampedToExtent().applyingGaussianBlur(sigma: scale * 0.35).cropped(to: input.extent)
            return (CIContext().createCGImage(soft, from: input.extent) ?? sized, crop.box)
        }
    }

    static let attribution = "Places and their possible sites: OpenBible.info Bible Geocoding Data (2021), CC BY 4.0"
    static let osmAttribution = "Coordinates from OpenStreetMap contributors, ODbL 1.0"
    static let photoAttribution = "Photographs chosen by OpenBible.info; each under its own licence, as credited"
    static let reliefAttribution = "Relief: Natural Earth II (Tom Patterson), public domain"

    /// An image from bytes (JPEG, PNG), on either platform.
    static func cgImage(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}

extension ReferenceData {
    var hasAtlas: Bool {
        var found = false
        queryAtlas("SELECT 1 FROM places LIMIT 1") { _ in found = true }
        return found
    }

    private func photo(_ r: SQLiteReader.Row, from i: Int32) -> Geo.Photo {
        Geo.Photo(id: r.text(i), caption: r.text(i + 1), creator: r.text(i + 2), licence: r.text(i + 3), licenceURL: r.text(i + 4),
                  sourceURL: r.text(i + 5), satellite: r.int(i + 6) != 0)
    }

    /// One OpenBible place with its candidates (best first), their photos and the works it counted.
    func geoPlace(_ id: String) -> Geo.Place? {
        var found: Geo.Place?
        queryAtlas("SELECT id,name,comment,verses,unresolved FROM places WHERE id=?", [id]) { r in
            found = Geo.Place(id: r.text(0), name: r.text(1), comment: r.text(2), verses: r.int(3), unresolved: r.text(4))
        }
        guard var place = found else { return nil }
        queryAtlas("""
            SELECT c.ord,c.location,c.name,c.lon,c.lat,c.score,c.confidence,c.how,c.via,c.kind,c.radius,c.votes,c.sources,c.trend,
              IFNULL(l.precision,''),IFNULL(l.coordinates,''),IFNULL(l.coordinates_url,''),IFNULL(l.osm,0),IFNULL(l.other_names,''),
              IFNULL(l.claims,'[]'),p.id,p.caption,p.creator,p.licence,p.licence_url,p.source_url,p.satellite
            FROM candidates c LEFT JOIN locations l ON l.id=c.location LEFT JOIN photos p ON p.id=c.photo
            WHERE c.place=? ORDER BY c.ord
            """, [id]) { r in
            let hasSite = !r.text(3).isEmpty && !r.text(4).isEmpty
            let claims = (try? JSONSerialization.jsonObject(with: Data(r.text(19).utf8)) as? [String]) ?? []
            place.candidates.append(Geo.Candidate(
                place: id, order: r.int(0), location: r.text(1).isEmpty ? nil : r.text(1), name: r.text(2),
                longitude: hasSite ? r.double(3) : nil, latitude: hasSite ? r.double(4) : nil, score: r.optionalInt(5),
                confidence: r.text(6), how: r.text(7), via: r.text(8), kind: r.text(9), radius: r.optionalInt(10), votes: r.text(11),
                sources: r.int(12), trend: r.text(13), precision: r.text(14), coordinates: r.text(15), coordinatesURL: r.text(16),
                osm: r.int(17) != 0, otherNames: r.text(18), claims: claims, photo: r.text(20).isEmpty ? nil : photo(r, from: 20)))
        }
        queryAtlas("""
            SELECT s.name,s.year,s.url,p.detail FROM place_sources p JOIN sources s ON s.id=p.source WHERE p.place=?
            ORDER BY s.year DESC, s.name
            """, [id]) { r in
            place.sources.append(Geo.Source(name: r.text(0), year: r.optionalInt(1), url: r.text(2), detail: r.text(3)))
        }
        return place
    }

    /// OpenBible's places joined to one of Theographic's (people.sqlite3), most verses shared first.
    func geoPlaces(forPeoplePlace id: String) -> [Geo.Place] {
        var ids: [String] = []
        queryAtlas("SELECT place FROM links WHERE people_place=? ORDER BY shared DESC", [id]) { ids.append($0.text(0)) }
        return ids.compactMap(geoPlace)
    }

    /// Theographic's places among these whose site is in question (Geo.Place.disputed), for the
    /// chapter map's rings: judged by the OpenBible place sharing most verses with each (Jerusalem
    /// by Jerusalem, not by Jebus, which shares four).
    func disputedPlaces(_ ids: [String]) -> Set<String> {
        guard !ids.isEmpty, hasAtlas else { return [] }
        var best: [String: [Int]] = [:]
        let marks = Array(repeating: "?", count: ids.count).joined(separator: ",")
        queryAtlas("""
            SELECT l.people_place,c.score FROM links l JOIN candidates c ON c.place=l.place
            WHERE l.people_place IN (\(marks)) AND c.lon IS NOT NULL
              AND l.place=(SELECT place FROM links m WHERE m.people_place=l.people_place ORDER BY m.shared DESC, m.place LIMIT 1)
            ORDER BY l.people_place, c.score DESC
            """, ids.map { $0 as Any? }) { r in best[r.text(0), default: []].append(r.int(1)) }
        return Set(best.compactMap { id, scores in
            (scores.first ?? 0) < 500 || scores.count > 1 && scores[1] >= 150 ? id : nil
        })
    }

    /// A photo's bytes and credits, and the places (OpenBible's ids and names) it may show a site of.
    func geoPhoto(_ id: String) -> (photo: Geo.Photo, image: Data, places: [String], placeIDs: [String])? {
        var found: (Geo.Photo, Data)?
        queryAtlas("SELECT id,caption,creator,licence,licence_url,source_url,satellite,image FROM photos WHERE id=?", [id]) { r in
            found = (photo(r, from: 0), r.blob(7))
        }
        guard let found else { return nil }
        var places: [(String, String)] = []
        queryAtlas("""
            SELECT DISTINCT p.id,p.name FROM candidates c JOIN places p ON p.id=c.place WHERE c.photo=? ORDER BY p.verses DESC
            """, [id]) { places.append(($0.text(0), $0.text(1))) }
        return (found.0, found.1, places.map(\.1), places.map(\.0))
    }

    /// Theographic's places (people.sqlite3, to open their pages) joined to one of OpenBible's.
    func peoplePlaces(forGeoPlace id: String) -> [ReferenceData.Item] {
        var ids: [String] = []
        queryAtlas("SELECT people_place FROM links WHERE place=? ORDER BY shared DESC", [id]) { ids.append($0.text(0)) }
        return ids.compactMap { theirs in
            var item: ReferenceData.Item?
            queryPeople("SELECT id,display FROM places WHERE id=?", [theirs]) { item = .init(kind: .place, id: $0.text(0), name: $0.text(1)) }
            return item
        }
    }

    /// Photos of the places a chapter names: each place's best candidate that has one, most named first.
    func chapterPhotos(book: String, chapter: Int, most: Int = 24) -> [Geo.ChapterPhoto] {
        var found: [Geo.ChapterPhoto] = []
        queryAtlas("""
            SELECT ph.id,ph.caption,ph.creator,ph.licence,ph.licence_url,ph.source_url,ph.satellite,p.id,p.name,c.name,c.confidence
            FROM (SELECT DISTINCT place FROM place_verses WHERE book=? AND chapter=?) v JOIN places p ON p.id=v.place
            JOIN candidates c ON c.place=p.id AND c.ord=(SELECT MIN(ord) FROM candidates WHERE place=p.id AND photo IS NOT NULL)
            JOIN photos ph ON ph.id=c.photo ORDER BY p.verses DESC LIMIT ?
            """, [book, chapter, most]) { r in
            found.append(Geo.ChapterPhoto(photo: photo(r, from: 0), place: r.text(7), placeName: r.text(8), site: r.text(9), confidence: r.text(10)))
        }
        return found
    }

    /// Every place photo for the collection's page: the best photographed candidate of each place,
    /// alphabetical, optionally by name; satellite views only when asked.
    func placePhotos(matching filter: String = "", satellites: Bool = false, most: Int = 400) -> [Geo.ChapterPhoto] {
        var found: [Geo.ChapterPhoto] = []
        let like = "%\(filter)%"
        queryAtlas("""
            SELECT ph.id,ph.caption,ph.creator,ph.licence,ph.licence_url,ph.source_url,ph.satellite,p.id,p.name,c.name,c.confidence
            FROM places p JOIN candidates c ON c.place=p.id AND c.ord=(SELECT MIN(ord) FROM candidates WHERE place=p.id AND photo IS NOT NULL)
            JOIN photos ph ON ph.id=c.photo WHERE (p.name LIKE ? OR c.name LIKE ?) AND (ph.satellite=0 OR ?)
            ORDER BY p.name COLLATE NOCASE LIMIT ?
            """, [like, like, satellites ? 1 : 0, most]) { r in
            found.append(Geo.ChapterPhoto(photo: photo(r, from: 0), place: r.text(7), placeName: r.text(8), site: r.text(9), confidence: r.text(10)))
        }
        return found
    }

    /// How many place photos there are (photographs, satellite views).
    func placePhotoCounts() -> (photos: Int, satellite: Int) {
        var counts = (0, 0)
        queryAtlas("SELECT SUM(satellite=0),SUM(satellite=1) FROM photos") { counts = ($0.int(0), $0.int(1)) }
        return counts
    }

    /// The relief image and its edges, decoded once by the caller (AtlasViews.swift ReliefCache).
    func relief() -> Geo.Relief? {
        var found: Geo.Relief?
        queryAtlas("SELECT west,south,east,north,image FROM relief LIMIT 1") { r in
            if let image = Geo.cgImage(r.blob(4)) {
                found = Geo.Relief(box: Atlas.Box(west: r.double(0), south: r.double(1), east: r.double(2), north: r.double(3)), image: image)
            }
        }
        return found
    }
}
