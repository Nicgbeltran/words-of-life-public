import SwiftUI

#if os(macOS)
/// One pushed page of the Mac Library tab's own stack, by the kind of its step: what the tab's
/// navigation stack showed for each (LibraryTabView, before lane speed-audit-4).
struct LibraryStepView: View {
    let step: AnyHashable
    let pop: () -> Void

    var body: some View {
        switch step.base {
        case let page as OpenLibrary.Page:
            switch page {
            // A classic book's section or one of Spurgeon's sermons found here (a search, a link)
            // opens in its reader tab, never as a page (Codex, 2026-10-18).
            case .book, .sermon: ReaderRoute(page: page) { pop() }
            default: LibraryPageView(page: page, close: { pop() }, inTab: true)
            }
        case let item as ReferenceData.Item:
            ReferencePage(item: item, close: { pop() })
        // A word study's clause and referent links, as in its own stack (they led nowhere here).
        case let p as WordPlace:
            ReferencePage(item: .init(kind: .word, id: p.strong, name: p.original), at: p.at, close: { pop() })
        case let p as OutlinePlace:
            ClauseOutlinePage(place: p, close: { pop() })
        case let route as LibraryRoute:
            switch route {
            case .about(let source): LibraryWorkPage(source: source)
            case .facsimile(let id):
                if let work = Facsimiles.shared.work(id) {
                    FacsimileReader(work: work, start: nil, close: { pop() })
                } else {
                    Text("That scanned book isn’t on this device yet.").foregroundStyle(Theme.muted)
                }
            }
        default:
            EmptyView()
        }
    }
}
#endif
