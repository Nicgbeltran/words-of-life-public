import SwiftUI

/// Long cards offer deliberate expansion; the full words are never clipped or overwritten.
/// Their Markdown is read (PrayerWords: bold days, lists, links), and references in them are
/// links, previewed and followed as everywhere (PassageText). `collapsesLong` false shows all of
/// them at once (a request's own page, its timeline).
struct PrayerReadableWords: View {
    @Environment(AppModel.self) private var model: AppModel?
    var words: String
    var title = "Read full words"
    var collapsesLong = true
    @State private var expanded = false
    var body: some View {
        let read = PrayerWords.attributed(words, books: model?.referenceBooks ?? [])
        VStack(alignment: .leading, spacing: 6) {
            if collapsesLong, read.characters.count > 600 {
                if !expanded { PassageText(PrayerWords.opening(read, count: 240)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
                DisclosureGroup(title, isExpanded: $expanded) {
                    PassageText(read).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                }
            } else { PassageText(read).textSelection(.enabled).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
