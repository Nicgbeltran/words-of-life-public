import SwiftUI
import XCTest

/// The Library's covers differ by kind (lane w1-library, newcomer audit S23 and F17): each of the
/// eleven kinds has its own line and ground, light and dark; Bibles follow the binding; the ten others
/// are held apart from each other and from every binding's accent, and kept readable.
@MainActor
final class LibraryCoverTests: XCTestCase {
    private typealias Pair = (light: String, dark: String)
    private static let ink: Pair = (Theme.Hex.ink.light, Theme.Hex.ink.dark)
    private static let page: Pair = (Theme.Hex.page.light, Theme.Hex.page.dark)

    /// Pairs of kinds whose lines are closer than CIE76 15 in either scheme.
    private static func clashes(_ lines: [Catalog.Kind: Pair]) -> [String] {
        var out: [String] = []
        let kinds = Catalog.Kind.allCases.filter { lines[$0] != nil }
        for (i, a) in kinds.enumerated() {
            for b in kinds[(i + 1)...] {
                for dark in [false, true] {
                    let (x, y) = (lines[a]!, lines[b]!)
                    let d = BindingTests.cie76(dark ? x.dark : x.light, dark ? y.dark : y.light)
                    if d < 15 { out.append("\(a.rawValue)/\(b.rawValue) \(dark ? "dark" : "light") \(Int(d))") }
                }
            }
        }
        return out
    }

    func testEveryKindHasItsOwnColour() {
        // The old colours (Kind.content's ContentKind, what the Library drew before this lane), as
        // fixed values so the merger can retire Kind.content without this test: five kinds share
        // copper, so this check fails on them.
        let copper: Pair = ("#9a542d", "#d5ae8f")
        let before: [Catalog.Kind: Pair] = [
            .studyBibles: copper, .commentaries: copper, .books: copper, .lives: copper, .confessions: copper,
            .sermons: ("#85543a", "#e6ab93"), .reference: ("#754b91", "#c8abd4"), .devotionals: ("#946f12", "#e2b455"),
            .hymns: ("#3f6b75", "#9cc0c9"), .mine: ("#2f6956", "#9dc6b1"),
        ]
        XCTAssertFalse(Self.clashes(before).isEmpty, "the old colours already differ: this test proves nothing")
        XCTAssertTrue(Self.clashes(before).contains { $0.hasPrefix("studyBibles/commentaries") })

        var lines: [Catalog.Kind: Pair] = [:]
        for kind in Catalog.Kind.allCases { if let hex = kind.coverHex { lines[kind] = hex.line } }
        XCTAssertEqual(lines.count, Catalog.Kind.allCases.count - 1, "every kind but Bibles has its own line")
        XCTAssertEqual(Self.clashes(lines), [], "two kinds' lines are too close")

        // Grounds a little apart too, so a cover's wash says its kind.
        let kinds = Array(lines.keys)
        for (i, a) in kinds.enumerated() {
            for b in kinds[(i + 1)...] {
                let (x, y) = (a.coverHex!.ground, b.coverHex!.ground)
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(x.light, y.light), 4, "\(a) and \(b)'s grounds, light")
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(x.dark, y.dark), 4, "\(a) and \(b)'s grounds, dark")
            }
        }
    }

    func testCoverColoursReadInLightAndDark() {
        for kind in Catalog.Kind.allCases {
            guard let hex = kind.coverHex else { continue }
            for dark in [false, true] {
                let line = dark ? hex.line.dark : hex.line.light, ground = dark ? hex.ground.dark : hex.ground.light
                let scheme = dark ? "dark" : "light"
                XCTAssertGreaterThanOrEqual(BindingTests.contrast(line, ground), 4.5, "\(kind)'s line on its ground, \(scheme)")
                XCTAssertGreaterThanOrEqual(BindingTests.contrast(line, dark ? Self.page.dark : Self.page.light), 4.5, "\(kind)'s line on the page, \(scheme)")
                XCTAssertGreaterThanOrEqual(BindingTests.contrast(dark ? Self.ink.dark : Self.ink.light, ground), 7, "ink on \(kind)'s ground, \(scheme)")
            }
        }
    }

    func testCoverColoursStayApartFromEveryBinding() {
        for binding in ReadingStyle.BookBinding.allCases {
            for kind in Catalog.Kind.allCases {
                guard let line = kind.coverHex?.line else { continue }
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(line.light, binding.accent.light), 15, "\(kind) and \(binding)'s accent, light")
                XCTAssertGreaterThanOrEqual(BindingTests.cie76(line.dark, binding.accent.dark), 15, "\(kind) and \(binding)'s accent, dark")
            }
        }
    }

    func testBiblesFollowTheBinding() {
        XCTAssertNil(Catalog.Kind.bibles.coverHex)
        for binding in ReadingStyle.BookBinding.allCases {
            LookChoice.shared.set(binding: binding)
            XCTAssertEqual(Catalog.Kind.bibles.coverLine, Theme.accent, "\(binding)")
            XCTAssertEqual(Catalog.Kind.bibles.coverGround, Theme.accentWash, "\(binding)")
        }
        LookChoice.shared.set(binding: .oxblood)
    }

    /// One colour for a kind across the app where the app already had one (the integrator's review):
    /// Mine is his notes' green, Commentaries the copper, Hymns the teal, as Theme's ContentKind.
    func testKindsWithAColourElsewhereKeepIt() {
        XCTAssertTrue(Catalog.Kind.mine.coverHex!.line == ContentKind.note.hex)
        XCTAssertTrue(Catalog.Kind.commentaries.coverHex!.line == ContentKind.commentary.hex)
        XCTAssertTrue(Catalog.Kind.hymns.coverHex!.line == ContentKind.hymn.hex)
        // w1-wave (merger step 2): Books and Sermons took the covers' colours app-wide, so the column and Today
        // draw them as the Library does.
        XCTAssertTrue(Catalog.Kind.books.coverHex!.line == ContentKind.book.hex)
        XCTAssertTrue(Catalog.Kind.sermons.coverHex!.line == ContentKind.sermon.hex)
    }
}
