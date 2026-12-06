import CoreText
import Foundation

/// The typeface that comes with the app (lane Olive): Source Serif 4's four files in `Fonts/`,
/// registered for this process the first time anything asks for the face by name
/// (`ReadingStyle.Face.names` and `.family`), so a reader of any other face pays nothing at launch.
/// The files are Adobe's, under the SIL Open Font License 1.1 (`Fonts/SourceSerif4-LICENSE.md`,
/// which travels in the app beside them).
enum ReadingFonts {
    static let files = ["SourceSerif4-Regular", "SourceSerif4-It", "SourceSerif4-Bold", "SourceSerif4-BoldIt"]

    /// Registers the files once. A file that is missing or already registered is passed over: the
    /// face then falls back to Charter where it is drawn (`ReadingStyle.font`).
    static func ensure() { _ = registered }

    /// How many of the four were found in the bundle, for the tests.
    static var found: Int { registered }

    private static let registered: Int = {
        // The app's bundle in the app; the tests' own bundle where these sources are compiled into it.
        let bundle = Bundle(for: Token.self)
        var found = 0
        for name in files {
            guard let url = bundle.url(forResource: name, withExtension: "otf") ?? Bundle.main.url(forResource: name, withExtension: "otf") else { continue }
            found += 1
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return found
    }()

    private final class Token {}
}
