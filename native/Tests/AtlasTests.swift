import SQLite3
import XCTest

/// The offline atlas (Atlas.swift): the same clipping and simplifying as server/atlas.py (its
/// test's cases), maps read from a made-up library in the same layout, and the journeys.
final class AtlasTests: XCTestCase {
    var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "wol-atlas-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(folder.appending(path: "library.sqlite3").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        // As server/atlas.py's load writes them (tests/test_atlas.py's land, lake, river and journey).
        let sql = """
            CREATE TABLE sources(id TEXT PRIMARY KEY, kind TEXT, name TEXT, short TEXT, licence TEXT, rows INTEGER, ord INTEGER);
            CREATE TABLE geo(kind TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT);
            CREATE TABLE routes(id INTEGER PRIMARY KEY, number TEXT, name TEXT, west REAL, south REAL, east REAL, north REAL, coords TEXT);
            CREATE TABLE route_refs(route INTEGER, book TEXT, start INTEGER, finish INTEGER);
            INSERT INTO geo VALUES('land',30,30,40,40,'[[30,30],[40,30],[40,40],[30,40],[30,30]]'),
              ('lake',35.5,32.7,35.7,32.9,'[[35.5,32.7],[35.7,32.7],[35.7,32.9],[35.5,32.9],[35.5,32.7]]'),
              ('river',35.5,31.8,35.55,33,'[[35.5,33],[35.55,32.5],[35.5,31.8]]');
            INSERT INTO routes VALUES(1,'202','First Missionary Journey',30.7,35,36.1,36.9,'[[[36.1,36.2],[33,35],[30.7,36.9]]]');
            INSERT INTO route_refs VALUES(1,'Acts',13001,14028);
            """
        var error: UnsafeMutablePointer<CChar>?
        XCTAssertEqual(sqlite3_exec(db, sql, nil, nil, &error), SQLITE_OK, error.map { String(cString: $0) } ?? "")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    func testClippingAndSimplifyingAsTheWebAppDoes() {
        // tests/test_atlas.py's cases.
        XCTAssertEqual(Set(Atlas.clipRing([[0, 0], [10, 0], [10, 10], [0, 10]], Atlas.Box(west: 5, south: -1, east: 20, north: 5)).map { "\($0[0]),\($0[1])" }),
                       ["5.0,0.0", "5.0,5.0", "10.0,0.0", "10.0,5.0"])
        XCTAssertEqual(Atlas.clipLine([[0, 0], [1, 1], [2, 2], [3, 3], [9, 9]], Atlas.Box(west: 0.5, south: 0.5, east: 2.5, north: 2.5)),
                       [[[0, 0], [1, 1], [2, 2], [3, 3]]])
        XCTAssertEqual(Atlas.simplify([[0, 0], [0.0001, 0], [0.5, 0.5], [1, 1]], 0.01), [[0, 0], [0.5, 0.5], [1, 1]])
        let square: [Atlas.Point] = [[0, 0], [10, 0], [10, 10], [0, 10], [0, 0]]
        let clipped = Atlas.clipRing(square, Atlas.Box(west: 2, south: 2, east: 5, north: 20))
        XCTAssertEqual(Set(clipped.map { "\($0[0]),\($0[1])" }), ["2.0,2.0", "5.0,2.0", "5.0,10.0", "2.0,10.0"])
        XCTAssertEqual(Atlas.clipLine([[0, 0], [1, 1], [2, 2], [8, 8], [9, 9]], Atlas.Box(west: 1.5, south: 1.5, east: 3, north: 3)),
                       [[[1, 1], [2, 2], [8, 8]]])
        XCTAssertEqual(Atlas.simplify([[0, 0], [0.0001, 0.0001], [1, 1], [1.00049, 1]], 0.01), [[0, 0], [1, 1]])
        XCTAssertEqual(Atlas.simplify([[0, 0], [1, 0], [0, 0]], 0.01, closed: true), [])
    }

    func testAMapOfARegion() throws {
        let lib = OpenLibrary(folder: folder)
        let view = try XCTUnwrap(Atlas.view(lib, Atlas.Box(west: 34, south: 31, east: 36, north: 33.5)))
        // This map gets its corner of the land's square, the lake, and the river within it.
        XCTAssertEqual(view.land.count, 1)
        XCTAssertEqual(Set(view.land[0].map { "\($0[0]),\($0[1])" }), ["34.0,31.0", "34.0,33.5", "36.0,31.0", "36.0,33.5"])
        XCTAssertEqual(view.lake.count, 1)
        XCTAssertEqual(view.river, [[[35.5, 33.0], [35.55, 32.5], [35.5, 31.8]]])
        XCTAssertNil(Atlas.view(lib, Atlas.Box(west: 0, south: 0, east: 90, north: 10)))  // too large
    }

    func testJourneysAndFraming() throws {
        let lib = OpenLibrary(folder: folder)
        XCTAssertEqual(Atlas.routes(lib).map(\.name), ["First Missionary Journey"])
        let route = try XCTUnwrap(Atlas.route(lib, 1))
        XCTAssertEqual(route.lines, [[[36.1, 36.2], [33, 35], [30.7, 36.9]]])
        XCTAssertEqual(route.passages.map(\.label), ["Acts 13:1–14:28"])
        XCTAssertEqual(Atlas.toldIn(lib, book: "Acts", chapter: 14).map(\.name), ["First Missionary Journey"])
        XCTAssertTrue(Atlas.toldIn(lib, book: "Acts", chapter: 12).isEmpty)
        // A box around the journey, wider than it, inside the region.
        let box = try XCTUnwrap(Atlas.frame(route.lines.flatMap { $0 }, height: 300, span: 0.6))
        XCTAssertLessThan(box.west, 30.7)
        XCTAssertGreaterThan(box.east, 36.1)
        XCTAssertLessThan(box.south, 35)
        XCTAssertGreaterThan(box.north, 36.9)
        // Labels go to the most-named first and never overlap.
        let labels = Atlas.labels([Atlas.Place(id: "a", name: "Antioch", lat: 36.2, lon: 36.1, weight: 9),
                                   Atlas.Place(id: "b", name: "Antioch too", lat: 36.2, lon: 36.1, weight: 1)], box: box, height: 300, most: 10)
        XCTAssertEqual(Array(labels.keys), ["a"])
    }
}
