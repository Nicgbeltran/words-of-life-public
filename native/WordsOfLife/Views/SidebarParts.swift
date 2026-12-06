import SwiftUI

// The sidebar's pieces (docs/redesign.md › "The window and the sidebar"; decision 80): a quiet
// rail (the binding's plate since lane Binding, its rows in the dark scheme), labelled sections
// that fold, rows with a muted mark and a count on the right, the chosen row on
// `Theme.railSelection`, tags and recent chapters as chips. LibrarySidebar
// (RootView.swift), SermonsSidebarSection, OrganizeSidebarSections and RecentElsewhereRows use
// them, so every row of the rail looks and behaves alike on the Mac and the iPad.

/// A row of the sidebar: its mark in muted ink (or a kind's colour), its name, and at the end a
/// short note ("5 Oct", "⇧⌘F") or a count, in a capsule of a kind's colour when it's waiting for
/// him (Today's in gold, Claude's drafts in purple).
struct RailRow: View {
    let title: String
    /// After the name, muted: "Bible · Romans 8".
    var detail: String?
    var symbol: String?
    /// The mark in this kind's colour instead of muted ink.
    var tint: ContentKind?
    var count: Int?
    /// The count in this kind's capsule (CountBadge's `waiting`).
    var waiting: ContentKind?
    /// A short word at the end: a date, a place in a book, a shortcut.
    var note: String?
    /// The place the reader (or Today) is showing: on the rail's chosen colour.
    var chosen = false
    /// The current one of a list without its own place to show (the book you're in), in bold.
    var strong = false
    /// Untitled, or a way to see more: muted.
    var faded = false
    /// The foot's rows (Trash, Export, Import): smaller and muted.
    var quiet = false
    /// A place with touch controls can opt into a full iOS target inside the button's label.
    var touchTarget = false
    /// It opens something over the sidebar itself (Export, Import, a section): the sidebar stays.
    var staysOpen = false
    let action: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            FeatureUse.count(.sidebarPage); action()
            // On the iPad the sidebar lies over the tiles: what it opened is under it, and his first
            // stroke there would only dismiss it (RootView).
            if !staysOpen { model.sidebarAway += 1 }
        } label: {
            HStack(spacing: 8) {
                if let symbol {
                    Image(systemName: symbol)
                        .imageScale(.medium)
                        .foregroundStyle(tint?.color ?? Theme.muted)
                        .frame(width: 20)
                        // The row is named by its words ("New sermon", not "Add, New sermon").
                        .accessibilityHidden(true)
                }
                Text(title)
                    .foregroundStyle(faded || quiet ? Theme.muted : Theme.ink)
                    .lineLimit(1)
                    .layoutPriority(1)
                if let detail {
                    Text("· " + detail).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 6)
                if let note {
                    // A short note (a date) is never cut; a long one (a book's chapter) gives way to the name.
                    Text(note).font(Theme.small).monospacedDigit().foregroundStyle(Theme.faint).lineLimit(1)
                        .layoutPriority(note.count <= 12 ? 2 : 0)
                }
                if let count, count > 0 {
                    CountBadge(count: count, kind: waiting, waiting: waiting != nil)
                }
            }
            .font(quiet ? Font.callout : Font.body.weight(chosen || strong ? .semibold : .regular))
            .padding(.vertical, quiet ? 2 : 4)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            #if os(iOS)
            .frame(minHeight: touchTarget ? 44 : nil)
            #endif
            // On the plate a soft light wash; on the iPhone's Browse tab (no plate) the accent's wash.
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(chosen ? (Device.isPhone ? Theme.accentWash : Theme.railSelection) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .railRow()
    }
}

/// A section's name on the rail ("Sermons I heard", "Bookmarks 14"): small, quiet, never in
/// capitals. The fold is the section's own (`Section(isExpanded:)`), remembered on this device.
struct RailHeading: View {
    let title: String
    var count: Int?
    /// The section's fold. On the iPhone (Browse, a plain list with no disclosure of its own) the
    /// heading is the button that folds it, with a chevron (lane reader-phone, W1-89: folded
    /// Bookmarks and Books of the Bible were headings that didn't open).
    var open: Binding<Bool>?
    /// A + beside the name that makes a new one of what the section lists ("New notebook"), in
    /// one click even while the section is folded (the author, 2026-11-27).
    var add: RailAdd?
    /// Something folded under it needs him (Housekeeping's sync line in trouble, lane w1-navigation):
    /// an orange mark after the name, so a problem is never hidden in a fold.
    var alert = false
    /// The heading is the fold's button on every device, not only the iPhone (Housekeeping, lane
    /// w1-navigation: its Section has no system fold, so one control folds it, the same everywhere).
    var foldButton = false

    init(_ title: String, count: Int? = nil, open: Binding<Bool>? = nil, add: RailAdd? = nil, alert: Bool = false, foldButton: Bool = false) {
        self.title = title
        self.count = count
        self.open = open
        self.add = add
        self.alert = alert
        self.foldButton = foldButton
    }

    var body: some View {
        if Device.isPhone || foldButton, let open {
            // The + beside the fold's button, never inside it: a button in a button takes neither tap.
            HStack(spacing: 4) {
                Button { withAnimation { open.wrappedValue.toggle() } } label: {
                    HStack(spacing: 6) {
                        face
                        Spacer(minLength: 8)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.faint)
                            .rotationEffect(.degrees(open.wrappedValue ? 90 : 0))
                    }
                    .frame(minHeight: 32)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                // The orange mark's "Needs you" is said too: this label replaces the button's inside.
                .accessibilityLabel(alert ? "\(title), needs you" : title)
                .accessibilityValue(open.wrappedValue ? "Open" : "Folded")
                .accessibilityIdentifier("rail.fold.\(title)")
                addButton
            }
        } else {
            // Right after the name: the trailing edge is the system's fold chevron (on hover on the Mac).
            HStack(spacing: 4) {
                face
                addButton
            }
        }
    }

    @ViewBuilder private var addButton: some View {
        if let add {
            Button(action: add.action) {
                Image(systemName: "plus")
                    .font(Theme.small.weight(.semibold))
                    .foregroundStyle(Theme.muted)
                    #if os(iOS)
                    .frame(width: 36, height: 30)
                    #else
                    .frame(width: 18, height: 16)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(add.label)
            .accessibilityLabel(add.label)
            .accessibilityIdentifier(add.id)
        }
    }

    private var face: some View {
        HStack(spacing: 6) {
            Text(title)
            if let count { Text("\(count)").monospacedDigit().foregroundStyle(Theme.faint) }
            if alert {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                    .accessibilityLabel("Needs you")
            }
        }
        .font(Theme.small.weight(.semibold))
        .foregroundStyle(Theme.muted)
        .textCase(nil)
    }
}

// MARK: Lane w1-navigation (review): Housekeeping as its own view
/// Housekeeping at the sidebar's foot: the sync lines in trouble above its fold (a problem is never
/// hidden in a fold), then its rows under a heading that folds them. Its own view, so only it reads
/// the study's sync ledger and the library's sync, which move at every save and every sync event:
/// the rest of the sidebar (its rows, counts and fetches) never rebuilds for them. The rows are the
/// sidebar's own (`LibrarySidebar.row(_:)`).
struct HousekeepingSections: View {
    @Environment(AppModel.self) private var model
    @Binding var open: Bool
    let phone: Bool
    let row: (SidebarPlan.Row) -> AnyView

    var body: some View {
        let trouble = Self.trouble(model)
        let above = SidebarPlan.aboveFold(trouble: trouble)
        let rows = SidebarPlan.rows(.housekeeping, phone: phone, trouble: trouble)
        if !above.isEmpty {
            Section { ForEach(above, id: \.self) { row($0) } }
                .railFixed()
        }
        Section {
            if open { ForEach(rows, id: \.self) { row($0) } }
        } header: {
            RailHeading(SidebarPlan.Group.housekeeping.title, open: $open, alert: !trouble.isEmpty, foldButton: true)
        }
        .railFixed()
    }

    /// The sync lines in trouble: shown above the fold, and the heading marked.
    static func trouble(_ model: AppModel) -> Set<SidebarPlan.Row> {
        var trouble: Set<SidebarPlan.Row> = []
        if model.pulse.ledger.headline(enabled: Store.syncShown, problem: model.syncProblem, device: Device.kind).tone == .bad {
            trouble.insert(.studySync)
        }
        if ReferenceSyncStatus.shared.trouble { trouble.insert(.librarySync) }
        return trouble
    }
}

extension Section where Parent: View, Content: View, Footer: View {
    /// No Hide/Show of the Mac's own: a sidebar List there gives every section one on hover, so the
    /// groups would fold where nothing was planned and Housekeeping would have two folds. Its one
    /// fold is its heading (`RailHeading`'s `foldButton`).
    @ViewBuilder func railFixed() -> some View {
        #if os(macOS)
        collapsible(false)
        #else
        self
        #endif
    }
}
// MARK: end lane w1-navigation (review)

/// A group's name on the rail (lane w1-navigation, the sidebar by purpose: Read, Write, Practice,
/// Find, Housekeeping): a little stronger than a section's heading, with room above it, never in
/// capitals. Its sections follow it, each with its own heading and fold (a List can't nest them).
struct RailGroupHeading: View {
    let title: String

    init(_ title: String) { self.title = title }

    var body: some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(Theme.ink)
            .textCase(nil)
            .padding(.top, 6)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("rail.group.\(title)")
    }
}

/// What a section heading's + makes: its words ("New notebook") for the pointer's tip and VoiceOver,
/// and the test's handle (`rail.new.notebook`).
struct RailAdd {
    let label: String
    let id: String
    let action: () -> Void
}

/// A chip on the rail: a tag ("#assurance 14"), a chapter read lately ("John 10", "Psalm 121 iPad").
struct RailChip: View {
    let text: String
    var detail: String?
    var chosen = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack(spacing: 4) {
            Text(text).foregroundStyle(chosen ? Theme.accent : Theme.ink)
            if let detail { Text(detail).monospacedDigit().foregroundStyle(Theme.faint) }
        }
        .font(Theme.small)
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(shape.fill(chosen ? Theme.accentWash : Theme.card.opacity(0.55)))
        .overlay(shape.strokeBorder(Theme.rule.opacity(0.7), lineWidth: 0.5))
        // A rectangle, not the rounded shape: on the iPad a rounded rectangle's content shape sends
        // a touch on its middle line to the chip beside it (PillButtonStyle, 2026-10-12).
        .contentShape(Rectangle())
    }
}

extension View {
    /// A row on the rail: no cell or separator of its own (the rail shows through on the iPad and
    /// the iPhone as on the Mac), and the same insets everywhere.
    func railRow() -> some View {
        listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 1, leading: 8, bottom: 1, trailing: 8))
    }
}
