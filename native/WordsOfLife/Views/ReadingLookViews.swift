import SwiftUI

/// Reader options (the toolbar's Aa), as a panel rather than a menu so the page's look can be seen
/// as it's chosen (decision 62): White, Dark or as the device is; the text size; the typeface,
/// each name in its own letters; notes in a sans or the Bible's face; line spacing and length.
/// Below, what the reader shows, as the menu had it: Greek and Hebrew under the text, another
/// translation, NASB's notes and headings, study arrangements, button names.
struct ReaderOptionsPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.colorScheme) private var scheme
    /// The page's chapter map and glosses (ReaderView reads the same keys).
    @AppStorage("chapterMap") private var chapterMap = ChapterMapMode.top.rawValue
    @AppStorage("marginGlosses") private var marginGlosses = true
    @AppStorage("marginKeyWords") private var marginKeyWords = GlossLayout.keyWordsByDefault
    /// Apple Pencil writes on the text with no mode, the Bible's and books' (ScriptureInkView.swift; ReaderView and BookReader read it too).
    @AppStorage(ScriptureInks.pencilKey, store: AppModel.viewDefaults) private var pencilWrites = true

    var body: some View {
        @Bindable var model = model
        @Bindable var look = ReadingLook.shared
        @Bindable var hints = Hints.shared
        let accent = ReadingPalette.of(scheme).color(ReadingPalette.of(scheme).accent)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                // The text's size and typeface first (lane Smaller type: "make it easy to change
                // fonts too", 2026-11-05), the same size ladder as a book's Aa (ReaderType).
                VStack(alignment: .leading, spacing: 8) {
                    heading("Text")
                    HStack(spacing: 0) {
                        Button { model.fontSize = ReaderType.smaller(model.fontSize) } label: {
                            Text("A").font(.reading(15)).frame(width: 44, height: 32).contentShape(Rectangle())
                        }
                        .disabled(model.fontSize <= ReaderType.smallest)
                        .accessibilityLabel("Smaller text")
                        Divider().frame(height: 18)
                        Text("\(Int(model.fontSize)) point").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .accessibilityIdentifier("readerType.bibleSize")
                        Divider().frame(height: 18)
                        Button { model.fontSize = ReaderType.larger(model.fontSize) } label: {
                            Text("A").font(.reading(24)).frame(width: 44, height: 32).contentShape(Rectangle())
                        }
                        .disabled(model.fontSize >= ReaderType.largest)
                        .accessibilityLabel("Larger text")
                    }
                    .buttonStyle(.plain)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))

                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(ReadingStyle.Face.allCases) { face in
                            let chosen = look.style.face == face
                            Button { look.style.face = face } label: {
                                HStack(alignment: .firstTextBaseline) {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(face.name).font(.custom(face.family, size: 18))
                                        Text(face.about).font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    if chosen { Image(systemName: "checkmark").font(.callout.weight(.semibold)).foregroundStyle(accent) }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 6)
                                .background(chosen ? accent.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(chosen ? .isSelected : [])
                        }
                    }
                }
                Divider()

                Button("Read Fresh") { model.readerOptionsOpen = false; model.showHistoryMode(.fresh) }.accessibilityIdentifier("history.readFresh")
                Button("Show My Bible as in…") { model.readerOptionsOpen = false; model.historyDatePicker = true }.accessibilityIdentifier("history.pickDate")
                // The page's margins, rooms and leaves that have an earlier version: the one way in
                // since the ↺ left each place's corner (lane margin-writing).
                Button("Earlier Versions…") { model.readerOptionsOpen = false; model.openPageVersions() }
                    .disabled(!model.pageVersionsOffered).accessibilityIdentifier("history.pageVersions")
                // Light or dark for the whole app (windows, menus and the page), or as the device is.
                VStack(alignment: .leading, spacing: 6) {
                    heading("Appearance")
                    HStack(spacing: 10) {
                        ForEach(ReadingStyle.Appearance.allCases) { appearance in
                            AppearanceSwatch(appearance: appearance, face: look.style.face, chosen: look.appearance == appearance, accent: accent) {
                                look.appearance = appearance
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                // The app's colours and what the pages sit on (lane Binding): only here, as the author
                // asked ("put the binding only in the aa section").
                VStack(alignment: .leading, spacing: 6) {
                    heading("Binding")
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(ReadingStyle.BookBinding.allCases) { binding in
                            BindingSwatch(binding: binding, chosen: look.bookBinding == binding) { look.bookBinding = binding }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: 6) {
                    heading("Background")
                    HStack(alignment: .top, spacing: 6) {
                        ForEach(ReadingStyle.Backdrop.allCases) { backdrop in
                            BackdropSwatch(backdrop: backdrop, chosen: look.backdrop == backdrop, accent: accent) { look.backdrop = backdrop }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }

                VStack(alignment: .leading, spacing: 6) {
                    heading("Notes and commentary")
                    Picker("Notes and commentary", selection: $look.style.notes) {
                        ForEach(ReadingStyle.NotesFace.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                    Text(look.style.notes == .sans ? "A sans for study notes, as the ESV Study Bible sets its notes in Frutiger."
                         : "Notes and commentary in \(look.style.face.name), as the Bible is.")
                        .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }

                VStack(alignment: .leading, spacing: 6) {
                    heading("Line spacing")
                    Picker("Line spacing", selection: $look.style.spacing) {
                        ForEach(ReadingStyle.Spacing.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: 6) {
                    heading("Line length")
                    Picker("Line length", selection: $look.style.measure) {
                        ForEach(ReadingStyle.Measure.allCases) { Text($0.name).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                    Text("In a wide window the text keeps to this length, centred.")
                        .font(.caption2).foregroundStyle(.secondary)
                }

                Divider()

                VStack(alignment: .leading, spacing: 10) {
                    heading("On the page")
                    // Off, under each verse in their order, or under each English word (InterlinearViews.swift).
                    InterlinearOptions()
                    // Which Bible is on the page, and one under each verse, are the page head's Bible
                    // menu's (decision 116 took the second copy of them out of here).
                    Text("The Bible on the page, one under each verse, or a Bible in a tab of its own: the Bible’s name at the top of the page.")
                        .font(.caption2).foregroundStyle(.secondary)
                    Toggle(StudyBible.isPublicEdition ? "Translators’ notes" : "NASB’s translators’ notes and italics", isOn: $model.readerOptions.notes)
                        .disabled(!model.reference.hasNasbNotes)
                    Toggle("Section headings", isOn: $model.readerOptions.headings)
                        .disabled(!model.reference.hasNasbNotes)
                    // Non-destructive inductive study lenses (Wave 2, Decision 210): visual overlay only, zero saved Mark rows.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Inductive lenses").font(.callout)
                        ForEach(InductiveLens.all) { kind in
                            Toggle(isOn: Binding(
                                get: { model.activeLenses.contains(kind.option) },
                                set: { on in
                                    if on { model.activeLenses.insert(kind.option) }
                                    else { model.activeLenses.remove(kind.option) }
                                }
                            )) {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(kind.title)
                                    Text(kind.summary).font(.caption2).foregroundStyle(.secondary)
                                }
                            }
                            .accessibilityIdentifier("readerOptions.lens.\(kind.rawValue)")
                        }
                    }
                    // The redesign's page (decision 80): the chapter map and the glosses (ChapterMap.swift,
                    // MarginGlosses.swift), kept on this device.
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Chapter map").font(.callout)
                        Picker("Chapter map", selection: $chapterMap) {
                            ForEach(ChapterMapMode.allCases) { Text($0.name).tag($0.rawValue) }
                        }
                        .pickerStyle(.segmented).labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
                        Text("The chapter's sections, your notes and highlights and where you are, across the page's head or down its side. Down the side needs a wide page: narrower, the map goes back on top until there's room again.")
                            .font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Toggle("Glosses beside the verses", isOn: $marginGlosses)
                        .help("Beside each verse, where the page is wide enough: your notes and the words they're on, and a commentary's line where it covers a passage. A verse's cross references are at the top of the commentary tab")
                    // The word each verse turns on (docs/redesign.md › The word a verse turns on), under
                    // the glosses: off at first since 2026-10-16 (GlossLayout.keyWordsByDefault).
                    Toggle("Key word of each verse", isOn: $marginKeyWords)
                        .padding(.leading, 16)
                        .disabled(!marginGlosses)
                        .help("Also the Greek or Hebrew word each verse turns on (the one the word-study commentaries discuss, else the passage's key word), after your own writing. Off, only the words your own notes are on show their Greek")
                    #if os(iOS)
                    // Written on the Page (step 1): the Pencil marks the text, a finger scrolls and selects.
                    Toggle("Apple Pencil writes on the text", isOn: $pencilWrites)
                        .accessibilityIdentifier("pencilWritesOnBible")
                        .help("Apple Pencil draws on the Bible's or a book's text whenever it touches it, and a finger scrolls and selects. The Pen chooses the pen, the highlighter or the eraser.")
                    #endif
                    // Writing on the page: the margin lane's width (PageWritingViews.swift).
                    PageWritingOptions()
                    Toggle("Button names", isOn: $hints.buttonNames)
                        .help("The toolbar's buttons with their names beside their icons")
                }
                #if os(macOS)
                .toggleStyle(.switch)
                .controlSize(.small)
                #endif
            }
            .padding(18)
        }
        // A popover sizes itself by its content, which a scroll view doesn't give: a fixed size.
        .frame(width: 360, height: 640)
    }

    private func heading(_ text: String) -> some View {
        Text(text.uppercased()).font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
            .padding(.bottom, 2)
    }
}

/// A binding: a round swatch of its plate and its ribbon, its name below (lane Binding).
struct BindingSwatch: View {
    let binding: ReadingStyle.BookBinding
    let chosen: Bool
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let accent = Color(hex: scheme == .dark ? binding.accent.dark : binding.accent.light)
        Button(action: choose) {
            VStack(spacing: 6) {
                ZStack {
                    Circle().fill(Color(hex: binding.plate))
                    Circle().trim(from: 0, to: 0.5).fill(Color(hex: scheme == .dark ? binding.ribbon.dark : binding.ribbon.light))
                        .rotationEffect(.degrees(-45))
                }
                .frame(width: 34, height: 34)
                .overlay(Circle().strokeBorder(chosen ? accent : Color.secondary.opacity(0.3), lineWidth: chosen ? 2.5 : 1).padding(-4))
                .padding(4)
                Text(binding.name).font(.caption.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? .primary : .secondary)
                    .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(binding.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("binding.\(binding.rawValue)")
    }
}

/// A background: a small square of it, its name below (lane Binding).
struct BackdropSwatch: View {
    let backdrop: ReadingStyle.Backdrop
    let chosen: Bool
    let accent: Color
    let choose: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 7)
                    .fill(Color(hex: scheme == .dark ? backdrop.color.dark : backdrop.color.light))
                    .frame(height: 38)
                    .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(chosen ? accent : Color.secondary.opacity(0.3), lineWidth: chosen ? 2.5 : 1))
                Text(backdrop.name).font(.caption.weight(chosen ? .semibold : .regular))
                    .foregroundStyle(chosen ? .primary : .secondary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(backdrop.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("background.\(backdrop.rawValue)")
    }
}

/// White, Dark or Device: a little page in that colour with "Aa" in the chosen typeface.
struct AppearanceSwatch: View {
    let appearance: ReadingStyle.Appearance
    let face: ReadingStyle.Face
    let chosen: Bool
    let accent: Color
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                page
                    .frame(width: 92, height: 58)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chosen ? accent : Color.secondary.opacity(0.35), lineWidth: chosen ? 2.5 : 1))
                Text(appearance.short).font(.caption.weight(chosen ? .semibold : .regular)).foregroundStyle(chosen ? .primary : .secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(appearance.name)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .help(appearance == .device ? "White or dark as the device is set" : "\(appearance.name), whatever the device is set to")
    }

    @ViewBuilder private var page: some View {
        let white = ReadingPalette.white, dark = ReadingPalette.dark
        switch appearance {
        case .white: sample(white)
        case .dark: sample(dark)
        case .device:
            HStack(spacing: 0) {
                Color(hex: white.page).overlay(alignment: .trailing) { Text("A").font(.custom(face.family, size: 24)).foregroundStyle(Color(hex: white.ink)).padding(.trailing, 2) }
                Color(hex: dark.page).overlay(alignment: .leading) { Text("a").font(.custom(face.family, size: 24)).foregroundStyle(Color(hex: dark.ink)).padding(.leading, 2) }
            }
        }
    }

    private func sample(_ p: ReadingPalette) -> some View {
        Color(hex: p.page).overlay { Text("Aa").font(.custom(face.family, size: 24)).foregroundStyle(Color(hex: p.ink)) }
    }
}
