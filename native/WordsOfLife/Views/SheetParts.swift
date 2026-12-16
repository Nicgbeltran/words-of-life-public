import SwiftUI

// A sheet's parts that know whether the view is a tab's page instead (lane Every tab,
// TabPageViews.swift): Done left out, no sheet size. Kept apart from the pages so the logic tests,
// which build some sheets' views, have them too.

extension EnvironmentValues {
    /// The view is a tab's page, not a sheet: no Done, no sheet size.
    @Entry var inTab = false
    /// The id of the page's tab it's in (TabPageView), "" outside one: its recovery files are its own.
    @Entry var pageTab = ""
    /// In a page's tab: a page or a word opened from a page goes onto the tab's own stack, so the
    /// Mac's Back (which follows that stack) shows; nil elsewhere (a view's own push).
    @Entry var pagePush: PagePush? = nil
}

/// Pushes onto a page tab's stack (TabPageViews.swift's PageTabStack).
struct PagePush {
    let page: (OpenLibrary.Page) -> Void
    let word: (ReferenceData.Item, WordAt?) -> Void
}

/// Done in a sheet's toolbar or head: left out in a tab (its × closes it).
struct SheetDone: View {
    @Environment(\.inTab) private var inTab
    var title = "Done"
    let action: () -> Void

    var body: some View {
        if !inTab { Button(title, action: action) }
    }
}

/// A sheet's least size on the Mac; nothing in a tab, whose tile gives the size.
struct SheetSize: ViewModifier {
    @Environment(\.inTab) private var inTab
    let minWidth: CGFloat?
    let minHeight: CGFloat?

    func body(content: Content) -> some View {
        #if os(macOS)
        if inTab { content } else { content.frame(minWidth: minWidth, minHeight: minHeight) }
        #else
        content
        #endif
    }
}

/// Apply to each page inside the regular-width popup, not its NavigationStack: a stack-level
/// toolbar preference leaves its pages' large titles visible. Other hosts keep their own bars.
struct WordStudyPopupNavigationBar: ViewModifier {
    let hidden: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        if hidden { AnyView(content.toolbar(.hidden, for: .navigationBar)) }
        else { AnyView(content) }
        #else
        content
        #endif
    }
}

/// A linked word uses its host's rule: popup/sheet navigation, a reference tab's own stack, or a
/// new word study popup from a Library/vault tab. The label and passage context are kept intact.
struct WordStudyLink<Label: View>: View {
    @Environment(\.pagePush) private var pagePush
    let item: ReferenceData.Item
    var at: WordAt? = nil
    @ViewBuilder var label: () -> Label

    var body: some View {
        if let pagePush {
            AnyView(Button { pagePush.word(item, at) } label: { label() })
        } else if let at {
            AnyView(PushLink(value: WordPlace(strong: item.id, original: item.name, at: at)) { label() })
        } else {
            AnyView(PushLink(value: item) { label() })
        }
    }
}

/// A small window that asks for a few things and does one: its name, each thing under its own label, what went wrong,
/// then Cancel and the button (Esc and Return on the Mac), laid out as TextPrompt is. Not a Form in a NavigationStack:
/// on the Mac that puts a field's words in a column beside it and cut them off in a window of one size (the author,
/// 2026-12-15, New Study Board: "Horrible UI").
struct AskSheet<Content: View>: View {
    let title: String
    let action: String
    var actionID = "askSheet.action"
    var ready = true
    var problem: String?
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            #if os(macOS)
            content
            #else
            // The buttons stay in reach over the keyboard, whatever the type size.
            ScrollView { VStack(alignment: .leading, spacing: 16) { content } }.scrollBounceBehavior(.basedOnSize)
            #endif
            if let problem {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                Spacer()
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Button(action, action: done).keyboardShortcut(.defaultAction)
                    .disabled(!ready)
                    .accessibilityIdentifier(actionID)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 400)
        .fixedSize(horizontal: false, vertical: true)
        #else
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .presentationDetents([.medium, .large])
        #endif
    }
}

/// One thing an AskSheet asks for: its label over it, and a quiet line under it where the label isn't enough.
struct AskField<Content: View>: View {
    let label: String
    var detail: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).accessibilityHidden(true)
            content
            if let detail { Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
