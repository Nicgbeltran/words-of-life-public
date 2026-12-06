import CoreGraphics
import ImageIO
import SQLite3
import UniformTypeIdentifiers
import XCTest

/// The atlas's places, photos and relief (server/geo.py writes atlas.sqlite3) and the pictures'
/// own rights (server/media.py), read natively (Geo.swift, OpenLibrary.swift), against small
/// made-up databases in the same layout. None of it is any source's data.
final class AtlasPicturesTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-atlas-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func make(_ name: String, _ sql: String, binding blobs: [Data] = []) {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: name).path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
        // Images go in as real bytes (the relief is decoded).
        for (i, blob) in blobs.enumerated() {
            var statement: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, "UPDATE blobs SET data=? WHERE n=?", -1, &statement, nil), SQLITE_OK)
            _ = blob.withUnsafeBytes { sqlite3_bind_blob(statement, 1, $0.baseAddress, Int32(blob.count), nil) }
            sqlite3_bind_int(statement, 2, Int32(i))
            XCTAssertEqual(sqlite3_step(statement), SQLITE_DONE)
            sqlite3_finalize(statement)
        }
    }

    /// A small PNG of the given size, made here.
    private func png(width: Int, height: Int) -> Data {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        context.setFillColor(CGColor(red: 0.8, green: 0.7, blue: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let data = NSMutableData()
        let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, context.makeImage()!, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }

    private func makeAtlas() {
        make("people.sqlite3", """
            CREATE TABLE places(id TEXT PRIMARY KEY, slug TEXT, name TEXT, display TEXT, feature TEXT, subtype TEXT,
              lat REAL, lon REAL, precision TEXT, aliases TEXT, description TEXT, verse_count INTEGER, events TEXT);
            CREATE TABLE mentions(kind TEXT, ident TEXT, book TEXT, chapter INTEGER, verse INTEGER);
            INSERT INTO places VALUES('recEmmaus','emmaus','Emmaus','Emmaus','City','',31.84,34.99,'','','Made up.',1,'[]'),
              ('recJerusalem','jerusalem','Jerusalem','Jerusalem','City','',31.78,35.23,'','','Made up.',800,'[]');
            INSERT INTO mentions VALUES('place','recEmmaus','Luke',24,13),('place','recJerusalem','Luke',24,13),('place','recJerusalem','Luke',24,33);
            """)
        make("atlas.sqlite3", """
            CREATE TABLE places(id TEXT PRIMARY KEY, name TEXT, article TEXT, kind TEXT, comment TEXT, verses INTEGER, unresolved TEXT);
            CREATE TABLE place_verses(place TEXT, book TEXT, chapter INTEGER, verse INTEGER);
            CREATE TABLE candidates(place TEXT, ord INTEGER, location TEXT, name TEXT, lon REAL, lat REAL, score INTEGER, confidence TEXT,
              how TEXT, via TEXT, kind TEXT, radius INTEGER, votes TEXT, sources INTEGER, trend TEXT, photo TEXT);
            CREATE TABLE locations(id TEXT PRIMARY KEY, name TEXT, kind TEXT, lon REAL, lat REAL, other_names TEXT, precision TEXT,
              precision_m INTEGER, coordinates TEXT, coordinates_url TEXT, osm INTEGER, claims TEXT, photo TEXT);
            CREATE TABLE sources(id TEXT PRIMARY KEY, name TEXT, year INTEGER, url TEXT);
            CREATE TABLE place_sources(place TEXT, source TEXT, detail TEXT);
            CREATE TABLE photos(id TEXT PRIMARY KEY, image BLOB, width INTEGER, height INTEGER, creator TEXT, licence TEXT,
              licence_url TEXT, source_url TEXT, caption TEXT, satellite INTEGER, edits TEXT);
            CREATE TABLE photo_places(photo TEXT, target TEXT);
            CREATE TABLE links(people_place TEXT, place TEXT, shared INTEGER);
            CREATE TABLE relief(west REAL, south REAL, east REAL, north REAL, width INTEGER, height INTEGER, image BLOB, attribution TEXT);
            CREATE TABLE blobs(n INTEGER, data BLOB);
            INSERT INTO places VALUES('aEmm','Emmaus','','settlement','',3,''),('aJer','Jerusalem','','settlement','',800,''),
              ('aEden','Eden','','region','',2,'Where it was is unknown');
            INSERT INTO place_verses VALUES('aEmm','Luke',24,13),('aJer','Luke',24,13),('aJer','Luke',24,33);
            INSERT INTO candidates VALUES
              ('aEmm',0,'m1','Made-up Site A',35.16,31.79,338,'Possible','','','point',NULL,'21 sources: 4 likely, 13 possible',21,'more favoured lately','m1.i1'),
              ('aEmm',1,'m2','Made-up Site B',34.99,31.84,240,'Possible','another name for Nowhere','Nowhere','point',NULL,'23 sources',23,'',NULL),
              ('aEmm',2,'m3','Made-up Site C',35.19,31.69,-17,'Doubted','','','center',5000,'',0,'',NULL),
              ('aEmm',3,NULL,'Perhaps not a place at all (some read a name)',NULL,NULL,NULL,'','','','special',NULL,'2 sources: 2 unsure',2,'',NULL),
              ('aJer',0,'m9','Made-up Old City',35.23,31.78,1000,'Generally agreed','','','point',NULL,'1 source',1,'','m9.i9'),
              ('aEden',0,NULL,'Where it was is unknown',NULL,NULL,NULL,'','','','special',NULL,'',0,'',NULL);
            INSERT INTO locations VALUES('m1','Made-up Site A','settlement',35.16,31.79,'Other A','point in recent settlement',250,'OpenStreetMap',
              'https://example.org/osm',1,'["A made-up claim."]','m1.i1');
            INSERT INTO sources VALUES('s1','Made-up Atlas (1999)',1999,'https://example.org/atlas'),('s2','Made-up Dictionary (1975)',1975,'');
            INSERT INTO place_sources VALUES('aEmm','s1','Emmaus, p. 3'),('aEmm','s2','');
            INSERT INTO photos VALUES('m1.i1',X'FFD8',448,448,'Made-up Photographer','CC BY 2.5','https://creativecommons.org/licenses/by/2.5/',
              'https://example.org/file','ruins at Made-up Site A',0,'crop'),
              ('m9.i9',X'FFD8',320,320,'Made-up Satellite','Copernicus Sentinel data licence','https://example.org/sentinel','','satellite view',1,'');
            INSERT INTO links VALUES('recEmmaus','aEmm',1),('recJerusalem','aJer',2);
            INSERT INTO blobs VALUES(0,NULL);
            INSERT INTO relief VALUES(-12,5,80,48,0,0,NULL,'Relief: made up');
            """, binding: [png(width: 92, height: 43)])
        // The relief's image comes from the blob just written.
        var db: OpaquePointer?
        sqlite3_open(folder.appending(path: "atlas.sqlite3").path, &db)
        sqlite3_exec(db, "UPDATE relief SET image=(SELECT data FROM blobs WHERE n=0), width=92, height=43", nil, nil, nil)
        sqlite3_close(db)
    }

    func testAPlacesPossibleSitesWithTheirEvidence() throws {
        makeAtlas()
        let reference = ReferenceData(folder: folder)
        XCTAssertTrue(reference.hasAtlas)
        let places = reference.geoPlaces(forPeoplePlace: "recEmmaus")
        XCTAssertEqual(places.map(\.name), ["Emmaus"])
        let emmaus = try XCTUnwrap(places.first)
        XCTAssertEqual(emmaus.candidates.map(\.name).prefix(3), ["Made-up Site A", "Made-up Site B", "Made-up Site C"])
        XCTAssertEqual(emmaus.sites.count, 3)  // the special reading has no site
        let a = emmaus.candidates[0]
        XCTAssertEqual([a.percent, emmaus.candidates[2].percent], [33, 0])  // 338 of 1000; a negative score is 0%
        XCTAssertEqual(a.votes, "21 sources: 4 likely, 13 possible")
        XCTAssertTrue(a.osm)
        XCTAssertEqual(a.claims, ["A made-up claim."])
        XCTAssertEqual(a.photo?.credit, "Photo: Made-up Photographer, CC BY 2.5")
        XCTAssertEqual(emmaus.candidates[1].via, "Nowhere")
        XCTAssertEqual(emmaus.candidates[2].radius, 5000)
        XCTAssertNil(emmaus.candidates[3].longitude)
        XCTAssertEqual(emmaus.sources.map(\.name), ["Made-up Atlas (1999)", "Made-up Dictionary (1975)"])  // newest first
        XCTAssertTrue(emmaus.disputed)
        XCTAssertFalse(try XCTUnwrap(reference.geoPlaces(forPeoplePlace: "recJerusalem").first).disputed)
        XCTAssertEqual(reference.geoPlace("aEden")?.unresolved, "Where it was is unknown")
        // On the map: one marker per site, sized by its share.
        let markers = reference.candidatePlaces(places)
        XCTAssertEqual(markers.map(\.candidate), [0.33, 0.24, 0])
        // The chapter's map rings a place whose site is in question.
        let chapter = reference.chapterPlaces(book: "Luke", chapter: 24)
        XCTAssertEqual(Set(chapter.filter(\.uncertain).map(\.id)), ["recEmmaus"])
        XCTAssertEqual(reference.disputedPlaces([]), [])
        // A second, weaker join (Jebus to Jerusalem) doesn't put Jerusalem in question.
        var db: OpaquePointer?
        sqlite3_open(folder.appending(path: "atlas.sqlite3").path, &db)
        sqlite3_exec(db, "INSERT INTO links VALUES('recJerusalem','aEmm',1)", nil, nil, nil)
        sqlite3_close(db)
        XCTAssertEqual(ReferenceData(folder: folder).disputedPlaces(["recEmmaus", "recJerusalem"]), ["recEmmaus"])
    }

    func testPhotosOfAChaptersPlacesAndThePhotoPage() throws {
        makeAtlas()
        let reference = ReferenceData(folder: folder)
        // Most-named first; each place's best candidate that has a photo.
        XCTAssertEqual(reference.chapterPhotos(book: "Luke", chapter: 24).map(\.placeName), ["Jerusalem", "Emmaus"])
        XCTAssertEqual(reference.chapterPhotos(book: "Luke", chapter: 23).count, 0)
        let found = try XCTUnwrap(reference.geoPhoto("m1.i1"))
        XCTAssertEqual([found.photo.creator, found.photo.licence, found.photo.sourceURL], ["Made-up Photographer", "CC BY 2.5", "https://example.org/file"])
        XCTAssertEqual(found.places, ["Emmaus"])
        XCTAssertEqual(reference.peoplePlaces(forGeoPlace: "aEmm").map(\.id), ["recEmmaus"])
        XCTAssertEqual(reference.placePhotos().map(\.placeName), ["Emmaus"])  // satellite views only when asked
        XCTAssertEqual(reference.placePhotos(satellites: true).map(\.placeName), ["Emmaus", "Jerusalem"])
        XCTAssertEqual(reference.placePhotos(matching: "jeru", satellites: true).map(\.site), ["Made-up Old City"])
        XCTAssertEqual(reference.placePhotoCounts().photos, 1)
        XCTAssertEqual(reference.placePhotoCounts().satellite, 1)
        XCTAssertNil(reference.geoPhoto("nothing"))
    }

    func testTheReliefIsCroppedWhereEachMapIs() throws {
        makeAtlas()
        let relief = try XCTUnwrap(ReferenceData(folder: folder).relief())
        XCTAssertEqual([relief.width, relief.height], [92, 43])  // one pixel a degree here
        // A map of the Holy Land: whole pixels, and the box they cover exactly.
        let crop = try XCTUnwrap(relief.crop(for: Atlas.Box(west: 34.2, south: 30.6, east: 36.1, north: 33.4)))
        XCTAssertEqual(crop.pixels, CGRect(x: 46, y: 14, width: 3, height: 4))
        XCTAssertEqual(crop.box, Atlas.Box(west: 34, south: 30, east: 37, north: 34))
        XCTAssertNil(relief.crop(for: Atlas.Box(west: 100, south: 0, east: 110, north: 4)))  // outside the region
        // Enlarged smoothly for a close map, covering the same degrees.
        let smooth = try XCTUnwrap(relief.smoothed(for: Atlas.Box(west: 34.2, south: 30.6, east: 36.1, north: 33.4), width: 30))
        XCTAssertEqual([smooth.image.width, smooth.image.height], [30, 40])
        XCTAssertEqual(smooth.box, crop.box)
        // The real relief's 45 pixels a degree (server/geo.py).
        let real = Geo.Relief(box: Atlas.Box(west: -12, south: 5, east: 80, north: 48), image: relief.image)
        XCTAssertEqual(real.box.east - real.box.west, 92)
        XCTAssertNil(ReferenceData(folder: folder.appending(path: "nowhere")).relief())
    }

    func testPicturesWithTheirOwnRightsCollectionByCollection() throws {
        make("library.sqlite3", """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE pictures(id INTEGER PRIMARY KEY, source TEXT, title TEXT, image BLOB, ord INTEGER,
              creator TEXT, licence TEXT, licence_url TEXT, source_url TEXT, caption TEXT);
            CREATE TABLE picture_refs(picture INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO sources VALUES('dore','pictures','Made-up Doré','Doré','Public domain',1,0),
              ('blake-job','pictures','Made-up Blake','Blake','Public domain; Project Gutenberg',1,1),
              ('ubs-images','pictures','Made-up UBS','UBS','United Bible Societies, CC BY-SA 4.0',2,2),
              ('abs-maps','maps','Made-up maps','ABS maps','Public domain',1,0);
            INSERT INTO pictures VALUES(1,'ubs-images','Made-up olive tree',X'01',0,'© Made-up by United Bible Societies','CC BY-SA 4.0',
                'https://creativecommons.org/licenses/by-sa/4.0/','https://example.org/olive.jpg','An olive tree, made up'),
              (2,'blake-job','Plate 13: Made-up words',X'02',13,'William Blake','Public domain','','https://example.org/blake','Engraved with Job 38:1–2.'),
              (3,'dore','Made-up Woodcut',X'03',0,'Gustave Doré','Public domain','','',NULL),
              (4,'abs-maps','Made-up Map',X'04',0,'ABS','Public domain','','',NULL),
              (5,'ubs-images','Made-up lamp',X'05',1,'© Someone, CC0','CC0','','',NULL);
            INSERT INTO picture_refs VALUES(1,'Job',38001,38003),(2,'Job',38001,38002),(3,'Job',38004,38004),(4,'Job',1000,999999),
              (5,'Matthew',5015,5015);
            """)
        let library = OpenLibrary(folder: folder)
        XCTAssertTrue(library.hasPictureRights)
        let rows = library.pictures(book: "Job", chapter: 38, start: 1, end: 999)
        XCTAssertEqual(rows.map(\.id), [3, 2, 1])  // Doré, Blake, UBS: the sources' order; never the map
        XCTAssertEqual(library.pictures(book: "Job", chapter: 38, start: 4, end: 4).map(\.id), [3])
        XCTAssertEqual(library.maps(book: "Job").map(\.id), [4])
        XCTAssertEqual(library.maps().map(\.id), [4])
        let groups = OpenLibrary.grouped(rows, sources: library.sources(kind: "pictures"))
        XCTAssertEqual(groups.map(\.source.id), ["dore", "blake-job", "ubs-images"])
        let olive = try XCTUnwrap(library.picture(1))
        XCTAssertEqual([olive.creator, olive.licence, olive.licenceURL, olive.sourceURL, olive.caption],
                       ["© Made-up by United Bible Societies", "CC BY-SA 4.0", "https://creativecommons.org/licenses/by-sa/4.0/",
                        "https://example.org/olive.jpg", "An olive tree, made up"])
        XCTAssertEqual(olive.refs.map(\.label), ["Job 38:1–3"])
        XCTAssertEqual(library.pictures(source: "ubs-images").map(\.id), [1, 5])
        XCTAssertEqual(library.pictures(source: "ubs-images", matching: "made up").map(\.id), [1])  // its caption has the words
        XCTAssertEqual(library.pictureCollections().map(\.id), ["dore", "blake-job", "ubs-images", "abs-maps"])
        // The licence line under a picture never claims the Bible API.
        XCTAssertFalse(OpenLibrary.credit(try XCTUnwrap(olive.source)).contains("helloao"))
        XCTAssertEqual(OpenLibrary.picturesCredit(groups.map(\.source), photos: true, maps: "Job"),
                       "Woodcuts by Gustave Doré, engravings by William Blake (1825), illustrations from the United Bible Societies, "
                       + "photos of places chosen by OpenBible.info. Maps that go with Job. Each picture’s creator and licence are with it.")
    }

    func testTheAtlasGoesToTheIPad() {
        XCTAssertTrue(ReferenceSync.files.contains("atlas.sqlite3"))
    }
}
