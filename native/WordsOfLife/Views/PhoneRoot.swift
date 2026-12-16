import SwiftUI

// The iPhone's tabs (`PhoneTab`, `AppModel.phoneTab`) are in App/TilesModel.swift, beside the
// tiles they read (and where the Mac's tests reach them).

#if os(iOS)

/// The iPhone's root shell (lane iphone-tabs-dock, amending decisions 117 and 152):
/// six always-visible bottom-bar tabs (Today, Reader, Tabs, Notes, Library, Browse) in a compact
/// floating dock that never minimizes on scroll, keeping visited tab stacks alive across switches.
struct PhoneRoot: View {
    @Environment(AppModel.self) private var model
    /// Tabs visited in this session: lazily mounted on first visit so cold launch builds only the
    /// active tab, then kept alive so switching to Tabs or another section preserves scroll and stacks.
    @State private var visited: Set<PhoneTab> = []

    var body: some View {
        @Bindable var model = model
        @Bindable var journal = JournalRoutes.shared
        ZStack {
            tabLayer(.today) {
                NavigationStack { TodayView().modifier(OffersAbove()) }
            }
            tabLayer(.bible) {
                NavigationStack {
                    ReadingPane()
                        .modifier(OffersAbove())
                        .background(Theme.page)
                        // The page's head is the top line: its ⋯ holds the bar's actions (ReaderView).
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
            tabLayer(.tabs) {
                NavigationStack {
                    PhoneTabsView()
                        .modifier(OffersAbove())
                        .toolbar(.hidden, for: .navigationBar)
                }
            }
            tabLayer(.notes) {
                NavigationStack {
                    NotesPane().modifier(OffersAbove()).toolbar(.hidden, for: .navigationBar)
                }
            }
            tabLayer(.library) {
                // The Library tab's own stack (LibraryTab.swift), its pages pushed with Back.
                // Its offer line is inside its stack (LibraryTabView), or it covers the search.
                LibraryTabView()
            }
            tabLayer(.browse) {
                NavigationStack {
                    LibrarySidebar(searching: $model.searching)
                        .navigationDestination(isPresented: Binding(get: { model.browseHolds(Tiles.Tab.prayer) },
                                                                    set: { if !$0 { model.leaveBrowsePage(Tiles.Tab.prayer) } })) {
                            PrayerPage()
                        }
                        .navigationDestination(isPresented: Binding(get: { model.browseHolds(Tiles.Tab.memory) },
                                                                    set: { if !$0 { model.leaveBrowsePage(Tiles.Tab.memory) } })) {
                            MemoryPage()
                        }
                        // The Journal page (lane journal), from Browse's Journal row (`showJournal`).
                        .navigationDestination(isPresented: $journal.phonePage) {
                            JournalPage()
                                .navigationBarTitleDisplayMode(.inline)
                                // FASTER Scale Statistics (lane faster-stats), from the Journal page's row: Back to it.
                                .navigationDestination(isPresented: $journal.statsPage) {
                                    FasterStatsPage()
                                        .navigationBarTitleDisplayMode(.inline)
                                }
                        }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: model.phoneTab, initial: true) { _, now in
            visited.insert(now)
        }
        // Always-visible compact 6-tab bar: never minimizes on scroll, stacks cleanly with
        // RootView's ChapterAudioBar / PrayerStatusStrip, and stays under the keyboard while typing.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            PhoneBottomBar()
                .ignoresSafeArea(.keyboard, edges: .bottom)
        }
        // Compare on the iPhone: the two commentaries one under the other (lane BOOK, W1-91).
        .sheet(item: $model.phoneCompare) { CommentaryCompareSheet(pair: $0) }
        // The iPad/Mac open this list in a tile. Keep this phone-only presenter off their
        // root view, including a compact iPad window with Notes and its native editor.
        .sheet(item: $model.unanchoredSheet) { reference in
            UnanchoredMarksView(reference: reference).environment(model)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
        }
        .tint(Theme.accent)
        .environment(\.columnsCollapsed, true)
    }

    @ViewBuilder
    private func tabLayer<Content: View>(_ tab: PhoneTab, @ViewBuilder content: () -> Content) -> some View {
        let active = model.phoneTab == tab
        if active || visited.contains(tab) {
            content()
                .environment(\.tileFront, active)
                .opacity(active ? 1 : 0)
                .allowsHitTesting(active)
                .accessibilityHidden(!active)
                .zIndex(active ? 1 : 0)
        }
    }
}

/// Compact, always-visible 6-button bottom bar for the iPhone (lane iphone-tabs-dock + reorder):
/// Today, Reader, Tabs (live open count), Notes, Library, and Browse.
struct PhoneBottomBar: View {
    @Environment(AppModel.self) private var model

    private var openTabCount: Int {
        max(1, model.phoneReadingTabs.count)
    }

    var body: some View {
        HStack(spacing: 0) {
            barItem(.today, title: "Today", symbol: ContentKind.today.symbol, badge: model.waitingToday)
            barItem(.bible, title: "Reader", symbol: "book.pages")
            tabsItem
            barItem(.notes, title: "Notes", symbol: ContentKind.note.symbol)
            barItem(.library, title: "Library", symbol: "books.vertical")
            barItem(.browse, title: "Browse", symbol: "square.grid.2x2")
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 3)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Theme.pageEdge.opacity(0.9), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.08), radius: 8, y: 2)
        .padding(.horizontal, 10)
        .padding(.top, 2)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
        .accessibilityIdentifier("phone.tabbar")
    }

    private func barItem(_ tab: PhoneTab, title: String, symbol: String, badge: Int = 0) -> some View {
        let selected = model.phoneTab == tab
        return Button {
            model.phoneTab = tab
        } label: {
            VStack(spacing: 2) {
                ZStack(alignment: .topTrailing) {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: selected ? .semibold : .regular))
                        .frame(height: 20)
                    if badge > 0 {
                        Text(badge > 99 ? "99+" : "\(badge)")
                            .font(.system(size: 9, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(.white)
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(Color.red, in: Capsule())
                            .offset(x: 9, y: -4)
                    }
                }
                Text(title)
                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(badge > 0 ? "\(title), \(badge) waiting" : title)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("phone.tab.\(title.lowercased())")
    }

    private var tabsItem: some View {
        let selected = model.phoneTab == .tabs
        let count = openTabCount
        return Button {
            model.phoneTab = .tabs
        } label: {
            VStack(spacing: 2) {
                Text("\(count)")
                    .font(.system(size: 11, weight: .bold))
                    .monospacedDigit()
                    .padding(.horizontal, 4)
                    .frame(minWidth: 20, minHeight: 19)
                    .overlay(
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .stroke(selected ? Theme.accent : Theme.muted, lineWidth: selected ? 1.8 : 1.4)
                    )
                    .frame(height: 20)
                Text("Tabs")
                    .font(.system(size: 10, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
            }
            .foregroundStyle(selected ? Theme.accent : Theme.muted)
            .frame(maxWidth: .infinity, minHeight: 46)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(selected ? Theme.accent.opacity(0.14) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Tabs, \(count) open")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .accessibilityIdentifier("tabs.overview")
    }
}

/// Work to continue from another device, one line at the top of each tab's page (the tab bar's
/// own view can't push its tabs' pages down: over it, the line covered the Bible's head).
struct OffersAbove: ViewModifier {
    func body(content: Content) -> some View {
        content.safeAreaInset(edge: .top, spacing: 0) { AcrossDevicesBanner() }
    }
}
#endif
