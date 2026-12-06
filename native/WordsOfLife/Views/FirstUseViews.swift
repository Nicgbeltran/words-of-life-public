import SwiftUI

/// What a newcomer needs the first time (docs/newcomer-walkthrough.md ideas 2, 3 and 4; docs/
/// native-plan.md, "A newcomer's first run"): one tip at a time above the chapter (TipCard.swift), each shown once
/// on a device (Model/Hints.swift), and ways to start a note in a chapter that has none.

/// The tips above the chapter, one at a time (FrontDoor.readerTip decides which; lane
/// w1-frontdoor): a role's studies offered, the front door to a study with no notes, how a verse
/// number selects its verse, the glosses' colours, then the line that button names went off by
/// themselves. The offer of Try one verse was retired with the front door (its foot keeps it).
struct ReaderTips: View {
    @Environment(AppModel.self) private var model
    @AppStorage("marginGlosses") private var marginGlosses = true

    var body: some View {
        let hints = Hints.shared
        // The margin's glosses show on the Mac and the iPad (the iPhone's page has no margin).
        let tip = FrontDoor.readerTip(hints: hints, offerPending: model.frontDoor.offer != nil,
                                      studyEmpty: { model.lookup().words.isEmpty }, selecting: model.selection != nil,
                                      glossesShowing: marginGlosses && !Device.isPhone)
        VStack(spacing: 0) {
            switch tip {
            case .offer:
                StudyOfferCard().padding(.horizontal, 24).padding(.top, 8)
            case .frontDoor:
                // w1-wave review (the walk, finding 1): the iPhone's page doesn't scroll this away, so
                // there it's one line that opens the six roles in a sheet.
                if Device.isPhone {
                    FrontDoorPhoneRow { hints.done(.frontDoor) }.padding(.horizontal, 16).padding(.top, 8)
                } else {
                    FrontDoorPanel(dismissLabel: "Not now") { hints.done(.frontDoor) }
                        .padding(.horizontal, 24).padding(.top, 8)
                }
            case .verseNumbers:
                TipCard(text: Self.verseTip) { hints.done(.verseNumbers) }
                    .padding(.horizontal, 24).padding(.top, 8)
            case .glossColours:
                TipCard(text: FrontDoor.glossColoursTip) { hints.done(.glossColours) }
                    .padding(.horizontal, 24).padding(.top, 8)
            case .namesHidden:
                TipCard(text: FrontDoor.namesHiddenTip) { hints.done(.toolbar) }
                    .padding(.horizontal, 24).padding(.top, 8)
            case nil:
                EmptyView()
            }
        }
        // The first time a tip could show: a study with notes already isn't a newcomer's. Then,
        // while its button names are automatic, the notes are counted (never on a settled device).
        .onAppear {
            hints.settle(established: !model.lookup().words.isEmpty)
            hints.countNotes { model.lookup().words.count }
        }
        .onChange(of: model.revision) { hints.countNotes { model.lookup().words.count } }
    }

    #if os(macOS)
    static let verseTip = "Click a verse number to select its verse; Shift-click another to take in the verses between. Then add a note, write by hand or choose a colour."
    #else
    static let verseTip = "Tap a verse number to select its verse; touch and hold another to take in the verses between. Then add a note, write by hand or choose a colour."
    #endif
}

/// A chapter with nothing of his yet and no verse selected: a one-line hint (the column's head has
/// + Note, whose Typed writes on the whole chapter with no verse selected). Since 2026-10-16
/// it no longer repeats Write by hand, Select verse 1 and Start sermon notes (the plain study
/// walkthrough's finding 8: the column offered the same starts twice); the toolbar's Sermon starts
/// a sermon's notes.
struct ChapterEmptyActions: View {
    // Lane w1-navigation (S7, F5): a hint only. Its Note on <chapter> button went into + Note › Typed,
    // the column's one way to start a note; no note button comes back here (CROSS-LANE.md).
    var body: some View {
        Group {
            #if os(macOS)
            Text("Select a verse, or click its number, to write on it. Or + Note for the whole chapter.")
            #else
            Text("Select a verse, or tap its number, to write on it. Or + Note for the whole chapter.")
            #endif
        }
        .foregroundStyle(.secondary)
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
        .accessibilityIdentifier("chapterEmpty.hint")
    }
}

/// A reader toolbar button's face: its icon alone, as before, or with Reader options › Button names
/// (Hints.buttonNames) its name beside it. An HStack rather than `.labelStyle(.titleAndIcon)`,
/// which the iPad's toolbar ignores (it shows a Label's icon whatever the style, 2026-10-06).
struct ToolbarFace: View {
    let name: String
    let icon: String
    /// Its name shows whatever Button names says (the iPad's Pen, decision 105).
    var named = false
    /// The head has room for names beside its title (ReaderView.namesFit, W1-74).
    @Environment(\.toolbarNames) private var namesFit

    var body: some View {
        if named || (Hints.shared.buttonNames && namesFit) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                Text(name).font(.callout).lineLimit(1).fixedSize()
            }
        } else {
            Label(name, systemImage: icon).labelStyle(.iconOnly)
        }
    }
}

extension EnvironmentValues {
    /// Whether Button names may show beside the head's buttons here (lane reader-nav, W1-74): off
    /// where they'd push the chapter's title off the head.
    @Entry var toolbarNames = true
}
