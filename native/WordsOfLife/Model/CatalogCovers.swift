import SwiftUI

/// A work's cover colours, by kind (lane w1-library, newcomer audit S23 and F17): each of the eleven
/// kinds has its own line (the cover's spine, the author's name, the kind label, the facets' and the
/// list's dots) and its own ground (the cover's wash), light and dark. Before, five kinds (Study
/// Bibles, Commentaries, Books, Lives and letters, Confessions) shared one copper through
/// `Kind.content`, and 609 covers looked alike.
///
/// Bibles keep the binding's accent and wash, so they follow Reader options › Binding. The other ten
/// are held apart from each other and from every binding's accent, and kept readable, by
/// LibraryCoverTests (CIE76 ≥ 15 between lines, light and dark; grounds ≥ 4 apart; the line ≥ 4.5:1
/// on its ground and on the page; ink ≥ 7:1 on the ground). Where a kind has a colour elsewhere in
/// the app (Theme's ContentKind), it keeps it: Mine his notes' green, Commentaries the copper, Hymns
/// the teal. The colours are made once (SwiftUI compares colours when it redraws): a cover reads two
/// dictionary values and does nothing else for its colour.
extension Catalog.Kind {
    typealias Pair = (light: String, dark: String)

    /// The line and the ground, light and dark; nil for Bibles (the binding's).
    var coverHex: (line: Pair, ground: Pair)? {
        switch self {
        case .bibles: nil
        case .studyBibles: (("#74306a", "#e3a3d6"), ("#f5e1f1", "#3d2039"))
        // ContentKind.commentary's copper and wash.
        case .commentaries: (("#9a542d", "#d5ae8f"), ("#f3e5da", "#3e3028"))
        case .reference: (("#4f4aa0", "#b3b0f0"), ("#e6e5f6", "#29283f"))
        case .books: (("#556614", "#c3d27a"), ("#ebefd2", "#2e3318"))
        case .lives: (("#245f8f", "#82c0e8"), ("#dbe7f6", "#1f2e3d"))
        case .sermons: (("#a23d24", "#f39a80"), ("#fbe3dc", "#40231b"))
        // The gold of ContentKind.today, darkened to read on its ground.
        case .devotionals: (("#8a5a00", "#f0b84a"), ("#f9e8cc", "#402e12"))
        // A warm graphite.
        case .confessions: (("#5a5047", "#c8c2b8"), ("#efebe5", "#2e2e2c"))
        // ContentKind.hymn's teal and wash.
        case .hymns: (("#3f6b75", "#9cc0c9"), ("#e0ebed", "#22302f"))
        // ContentKind.note's green and wash: his own writing.
        case .mine: (("#2f6956", "#9dc6b1"), ("#e3ece6", "#26332c"))
        }
    }

    /// The spine, the author, the kind label and the kind's dot.
    var coverLine: Color { Self.coverColors[self]?.line ?? Theme.accent }

    /// The cover's wash.
    var coverGround: Color { Self.coverColors[self]?.ground ?? Theme.accentWash }

    private static let coverColors: [Catalog.Kind: (line: Color, ground: Color)] = {
        var out: [Catalog.Kind: (line: Color, ground: Color)] = [:]
        for kind in allCases {
            guard let hex = kind.coverHex else { continue }
            out[kind] = (Theme.adaptive(hex.line.light, hex.line.dark), Theme.adaptive(hex.ground.light, hex.ground.dark))
        }
        return out
    }()
}
