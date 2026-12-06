import SwiftUI

// Reader options' Greek and Hebrew, and English order a verse at a time on a narrow page (the
// ribbon). Model/Interlinear.swift has the rules; ReverseInterlinear.swift the rows in the text.

/// Reader options › Greek and Hebrew: Off, Original order or English order, and what shows under
/// each word in the order chosen.
struct InterlinearOptions: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 6) {
            Text("Greek and Hebrew").font(.callout)
            Picker("Greek and Hebrew", selection: $model.readerOptions.interlinearMode) {
                ForEach(InterlinearMode.allCases) { mode in
                    Text(mode.name).tag(mode)
                        .disabled(mode == .english && !model.canShowEnglishOrder)
                }
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            .disabled(!model.reference.hasWords)
            .accessibilityIdentifier("readerOptions.interlinear")
            Text(model.readerOptions.interlinearMode == .english && !model.canShowEnglishOrder
                 ? "English order needs \(StudyBible.id)’s links to the Greek and Hebrew (nasb_align.sqlite3), which aren’t on this device yet."
                 : model.readerOptions.interlinearMode.about)
                .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            // Each branch its own AnyView (docs/ipad-reliability.md: no deep generic type across branches).
            switch model.readerOptions.interlinearMode {
            case .off:
                EmptyView()
            case .original:
                AnyView(Menu("Under each word") {
                    Toggle("Transliteration", isOn: $model.readerOptions.rows.translit)
                    Toggle("Dictionary form", isOn: $model.readerOptions.rows.lemma)
                    Toggle("English gloss", isOn: $model.readerOptions.rows.gloss)
                    Toggle("Strong’s number", isOn: $model.readerOptions.rows.strong)
                    Toggle("Parsing", isOn: $model.readerOptions.rows.parsing)
                }
                .fixedSize())
            case .english:
                AnyView(Menu("Under each English word") {
                    Toggle("Original word", isOn: $model.readerOptions.reverseRows.original)
                    Toggle("Transliteration", isOn: $model.readerOptions.reverseRows.translit)
                    Toggle("Dictionary form", isOn: $model.readerOptions.reverseRows.lemma)
                    Toggle("Dictionary form, transliterated", isOn: $model.readerOptions.reverseRows.lemmaTranslit)
                    Toggle("English gloss", isOn: $model.readerOptions.reverseRows.gloss)
                    Toggle("Strong’s number", isOn: $model.readerOptions.reverseRows.strong)
                    Toggle("Parsing", isOn: $model.readerOptions.reverseRows.parsing)
                    Toggle("Parsing in full", isOn: $model.readerOptions.reverseRows.expanded)
                }
                .fixedSize()
                .accessibilityIdentifier("readerOptions.reverseRows"))
            }
        }
    }
}

/// English order a verse at a time, in columns under the chapter, on a page too narrow for the
/// rows in the text (AppModel.showsRibbon: the page's offered width, never what it holds). Each
/// column: the English word(s), then the original's rows; a column for a word the translators
/// supplied is empty; a word the English doesn't render is bracketed. It scrolls sideways; a tap
/// on a column opens its word's study; a column lights with its English words (the same focus as
/// the text's, SympatheticFocus).
struct InterlinearRibbon: View {
    @Environment(AppModel.self) private var model
    /// The verses on screen (read here, so reading on redraws the ribbon and not the page).
    let visible: ReaderVisible
    /// A verse stepped to with ‹ ›, until the verse it follows changes.
    @State private var stepped: Stepped?

    struct Stepped: Equatable {
        var from: Int
        var to: Int
    }

    /// The verse it follows: the selection's first, else the first on screen.
    private var verse: Int { model.selection?.start ?? max(1, visible.first) }

    var body: some View {
        let verse = verse
        let shown = stepped.flatMap { $0.from == verse ? $0.to : nil } ?? verse
        let columns = model.ribbonColumns(verse: shown)
        let place = model.chapter.map { "\($0.book) \($0.chapter)" } ?? ""
        let hebrew = model.chapter.flatMap { model.chapterOriginals($0) }?.hebrew == true
        VStack(alignment: .leading, spacing: 4) {
            AnyView(head(shown, from: verse, place: place))
            if columns.isEmpty {
                Text("No links between \(StudyBible.id) and the \(hebrew ? "Hebrew" : "Greek") for this verse.")
                    .font(.caption).foregroundStyle(Theme.muted).padding(.horizontal, 14).padding(.bottom, 8)
            } else {
                // A word pointed at or tapped in the text brings its column into view (not one
                // pointed at here, which is in view already).
                let focus = SympatheticFocus.shared
                let lit = focus.source == ObjectIdentifier(RibbonOwner.shared) ? nil
                    : columns.first { c in c.word.map { focus.lights(place, verse: shown, position: $0.position) } ?? false }?.id
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(alignment: .top, spacing: 10) {
                            ForEach(columns) { column in
                                RibbonColumnView(column: column, verse: shown, place: place).id(column.id)
                            }
                        }
                        .padding(.horizontal, 14).padding(.bottom, 8)
                    }
                    .onChange(of: lit) { _, column in
                        if let column { withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(column, anchor: .center) } }
                    }
                    .onAppear { if let lit { proxy.scrollTo(lit, anchor: .center) } }
                }
                .accessibilityIdentifier("ribbon.columns")
            }
        }
        .background(Theme.card)
        .overlay(alignment: .top) { Rectangle().fill(Theme.rule).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ribbon")
    }

    private func head(_ shown: Int, from verse: Int, place: String) -> some View {
        let last = model.chapter?.verses.last?.number ?? shown
        return HStack(spacing: 6) {
            Text("\(place):\(shown)").font(.caption.weight(.semibold)).foregroundStyle(Theme.ink)
                .accessibilityIdentifier("ribbon.verse")
            Text("English order").font(.caption).foregroundStyle(Theme.muted)
            Spacer(minLength: 0)
            Button { stepped = Stepped(from: verse, to: max(1, shown - 1)) } label: { Image(systemName: "chevron.left").frame(width: 32, height: 28) }
                .buttonStyle(.borderless).disabled(shown <= 1)
                .accessibilityLabel("Verse before").accessibilityIdentifier("ribbon.previous")
            Button { stepped = Stepped(from: verse, to: min(last, shown + 1)) } label: { Image(systemName: "chevron.right").frame(width: 32, height: 28) }
                .buttonStyle(.borderless).disabled(shown >= last)
                .accessibilityLabel("Verse after").accessibilityIdentifier("ribbon.next")
        }
        .padding(.horizontal, 10).padding(.top, 6)
    }
}

/// One column of the ribbon: the English, then the original's rows as Reader options choose them.
private struct RibbonColumnView: View {
    @Environment(AppModel.self) private var model
    let column: AppModel.RibbonColumn
    let verse: Int
    let place: String

    var body: some View {
        let rows = model.reverseRowsShown
        let lit = column.word.map { SympatheticFocus.shared.lights(place, verse: verse, position: $0.position) } ?? false
        let content = VStack(alignment: .leading, spacing: 2) {
            Text(column.bracketed ? " " : column.english)
                .font(.reading(17))
                .italic(column.supplied)
                .foregroundStyle(column.supplied ? Theme.muted : Theme.ink)
            if let word = column.word {
                if rows.original {
                    Text(column.bracketed ? "[\(word.original)]" : word.original)
                        .font(Theme.original(word.hebrew ? 20 : 16, hebrew: word.hebrew))
                        .foregroundStyle(column.bracketed || column.method == .between ? Theme.muted : ContentKind.original.color)
                }
                if rows.translit { small(word.translit) }
                if rows.lemma { Text(word.lemma).font(Theme.original(word.hebrew ? 15 : 13, hebrew: word.hebrew)).foregroundStyle(Theme.ink) }
                if rows.lemmaTranslit { small(word.lemmaTranslit).italic() }
                if rows.gloss { small(word.gloss).foregroundStyle(Theme.ink) }
                if rows.strong { Text(word.strong).font(.caption2.monospacedDigit()).foregroundStyle(Theme.accent) }
                if rows.parsing || rows.expanded {
                    ForEach(Array(InterlinearStyle.parsing(word, expanded: rows.expanded).enumerated()), id: \.offset) { _, line in
                        small(line).italic()
                    }
                }
            }
        }
        .padding(.horizontal, 6).padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(lit ? ContentKind.original.wash : Color.clear))
        .contentShape(Rectangle())
        if let word = column.word {
            AnyView(Button { model.study(word) } label: { content }
                .buttonStyle(.plain)
                .onHover { inside in
                    let focus = SympatheticFocus.shared
                    if inside {
                        focus.set(.init(place: place, keys: [WordKey(verse: verse, position: word.position)]), from: RibbonOwner.shared)
                    } else if focus.source == ObjectIdentifier(RibbonOwner.shared) {
                        focus.set(nil, from: RibbonOwner.shared)
                    }
                }
                .accessibilityLabel("\(column.english.isEmpty ? "Not rendered" : column.english): \(word.original), \(word.translit)")
                .accessibilityIdentifier("ribbon.column.\(word.position)"))
        } else {
            AnyView(content.accessibilityLabel(column.english + (column.supplied ? ", supplied" : "")))
        }
    }

    private func small(_ text: String) -> Text {
        Text(text).font(.caption2).foregroundStyle(Theme.muted)
    }
}

/// Who set the focus from the ribbon (SympatheticFocus wants an object).
private final class RibbonOwner {
    static let shared = RibbonOwner()
}
