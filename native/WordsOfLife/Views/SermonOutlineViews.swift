import PDFKit
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// The church's outline kept with a sermon (idea 32, Model/SermonOutlines.swift): its section on
// the sermon's page, pasting one, and reading it beside the text (the column lane D's handwriting
// reader uses, so on the iPad it sits beside or below the chapter, next to the drawing box).

enum OutlinePictures {
    /// A picture's image, or a PDF's first page, at about `size` points (nil when it can't be read).
    static func thumbnail(_ outline: SermonAttachment, size: CGSize) -> PlatformImage? {
        guard outline.isFile else { return nil }
        if outline.isPDF {
            guard let page = PDFDocument(data: outline.data)?.page(at: 0) else { return nil }
            return page.thumbnail(of: size, for: .mediaBox)
        }
        return PlatformImage(data: outline.data)
    }
}

// MARK: On the sermon's page

/// The outlines kept with the sermon: each with Beside the text, and Attach a file… / Paste an outline….
struct SermonOutlinesSection: View {
    @Environment(AppModel.self) private var model
    let sermon: SermonSession
    @Binding var prompt: PromptRequest?
    @State private var importing = false
    @State private var pasting = false
    @State private var showRemoved = false

    var body: some View {
        let _ = model.revision
        let outlines = model.actions.outlines(of: sermon)
        let removed = model.actions.outlines(of: sermon, removed: true)
        Section {
            ForEach(outlines, id: \.uid) { outline in
                OutlineRow(outline: outline, beside: model.outlineBeside == outline.uid)
                    .contentShape(Rectangle())
                    .onTapGesture { model.showOutline(outline.uid) }
                    .contextMenu { menu(outline) }
            }
            HStack(spacing: 10) {
                Button { importing = true } label: { Label("Attach a file…", systemImage: "paperclip") }
                    .accessibilityIdentifier("outline-attach")
                Button { pasting = true } label: { Label("Paste an outline…", systemImage: "doc.on.clipboard") }
                    .accessibilityIdentifier("outline-paste")
            }
            .controlSize(.small)
            .buttonStyle(.bordered)
            .lineLimit(1)
            .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image, .plainText]) { result in
                switch result {
                case .success(let url): model.attachOutlineFile(url, to: sermon)
                case .failure(let error): model.problem = error.localizedDescription
                }
            }
            .sheet(isPresented: $pasting) { PasteOutlineSheet(sermon: sermon) }
            if !removed.isEmpty {
                DisclosureGroup("Removed (\(removed.count))", isExpanded: $showRemoved) {
                    ForEach(removed, id: \.uid) { outline in
                        HStack {
                            Text(outline.name).font(.caption)
                            Spacer()
                            Button("Restore") { model.save { try model.actions.remove(outline, restore: true) } }
                                .font(.caption).buttonStyle(.borderless)
                        }
                    }
                }
                .font(.caption)
            }
        } header: {
            Text(outlines.isEmpty ? "The church’s outline" : "The church’s outline (\(outlines.count))")
        } footer: {
            if outlines.isEmpty {
                Text("A PDF or a photo of the bulletin’s outline, or its words pasted: kept with this sermon on every device, and read beside the text while you write.")
                    .font(.caption2).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func menu(_ outline: SermonAttachment) -> some View {
        Button { model.showOutline(outline.uid) } label: { Label(AppModel.columnsAreTabs ? "Show in a Tab" : "Read beside the text", systemImage: "sidebar.right") }
        Button("Rename…") {
            prompt = PromptRequest(title: "Rename the outline", placeholder: "Outline", action: "Rename", initial: outline.name) { name in
                model.save { try model.actions.rename(outline, to: name) }
            }
        }
        if !outline.isFile {
            Button("Copy the words") {
                #if os(macOS)
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(outline.text, forType: .string)
                #else
                UIPasteboard.general.string = outline.text
                #endif
                model.message = "Copied the outline’s words"
            }
        }
        Divider()
        Button("Take off this sermon", role: .destructive) {
            if model.outlineBeside == outline.uid { model.closeOutline() }
            if model.save({ try model.actions.remove(outline) }) { model.message = "“\(outline.name)” removed; it’s under Removed, to restore" }
        }
    }
}

/// One outline: a small picture of it (a PDF's first page, the photo, or the first lines of words),
/// its name and what it is, and Beside the text.
struct OutlineRow: View {
    @Environment(AppModel.self) private var model
    let outline: SermonAttachment
    var beside = false
    @State private var thumbnail: PlatformImage?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if let thumbnail {
                    Image(platform: thumbnail).resizable().scaledToFit()
                } else {
                    Image(systemName: outline.isFile ? (outline.isPDF ? "doc.richtext" : "photo") : "text.alignleft")
                        .font(.title2).foregroundStyle(.secondary)
                }
            }
            .frame(width: 40, height: 52)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 4))
            // The button under the name, not beside it: the iPad's notes column is narrow.
            VStack(alignment: .leading, spacing: 3) {
                Text(outline.name).font(.callout.weight(.medium)).lineLimit(2)
                Text(outline.about + " · added " + outline.createdAt.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption2).foregroundStyle(.secondary)
                if !outline.isFile {
                    Text(outline.text).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
                Button { beside ? model.closeOutline() : model.showOutline(outline.uid) } label: {
                    Label(AppModel.columnsAreTabs ? (beside ? "In a Tab" : "Show in a Tab") : (beside ? "Beside the text" : "Read beside the text"),
                          systemImage: beside ? "checkmark" : "sidebar.right")
                }
                .controlSize(.small)
                .buttonStyle(.bordered)
                .help(AppModel.columnsAreTabs
                      ? (beside ? "Showing in a tab (click to close it)" : "Show it in a tab of its own, next to what you’re writing")
                      : (beside ? "Showing beside the text (click to close it)" : "Read it in the column beside the text, next to what you’re writing"))
                .accessibilityIdentifier("outline-beside")
                .padding(.top, 2)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 2)
        .task(id: outline.sha256) {
            thumbnail = OutlinePictures.thumbnail(outline, size: CGSize(width: 80, height: 104))
        }
    }
}

/// Pasting the outline's words: they're kept as they are, just text.
struct PasteOutlineSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sermon: SermonSession
    @State private var name = SermonOutlines.pastedName
    @State private var text = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Paste the outline").font(.headline)
            Text("The church’s outline as words: kept with “\(sermon.displayTitle)”, just as they are, and shown beside the text.")
                .font(.caption).foregroundStyle(.secondary)
            TextField("Name", text: $name).textFieldStyle(.roundedBorder)
            TextEditor(text: $text)
                .font(.callout)
                .frame(minHeight: 220)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.secondary.opacity(0.3)))
                .overlay(alignment: .topLeading) {
                    if text.isEmpty {
                        Text("Paste or type the outline here").foregroundStyle(.secondary).padding(8).allowsHitTesting(false)
                    }
                }
                .accessibilityIdentifier("outline-text")
            HStack {
                PasteButton(payloadType: String.self) { strings in
                    let words = strings.joined(separator: "\n")
                    Task { @MainActor in text = text.isEmpty ? words : text + "\n" + words }
                }
                .labelStyle(.titleAndIcon)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Keep with the sermon") {
                    if model.attachOutlineText(text, name: name, to: sermon) != nil { dismiss() }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("outline-keep")
            }
        }
        .padding()
        .sheetSize(minWidth: 480, minHeight: 420)
    }
}

// MARK: Beside the text

/// An outline in the column beside the text: a PDF's pages or a picture, fitted to the column and
/// zoomed with the buttons or a pinch (the same zoom for both), or words as text to select. Read only.
/// A PDF's pages are drawn one at a time as they scroll into view, at the size they show.
struct OutlineReader: View {
    @Environment(AppModel.self) private var model
    let uid: String
    let close: () -> Void
    /// How large a page, picture or words show, times their fitted size (this device).
    @AppStorage("outlineZoom") private var zoom = 1.0
    @State private var pinchFrom: Double?
    @State private var picture: PlatformImage?
    @State private var document: PDFDocument?

    var body: some View {
        let _ = model.revision
        let outline = model.actions.outline(uid)
        VStack(spacing: 0) {
            header(outline)
            Divider()
            if let outline, outline.removedAt == nil {
                if outline.isPDF {
                    pdfView(outline)
                } else if outline.isFile {
                    pictureView(outline)
                } else {
                    ScrollView {
                        Text(outline.text)
                            .font(.system(size: 15 * Self.clamp(zoom)))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(12)
                    }
                    .accessibilityIdentifier("outline-reader")
                }
            } else {
                Text(outline == nil ? "This outline isn’t here (it may not have synced yet)." : "This outline was taken off its sermon.")
                    .font(.callout).foregroundStyle(.secondary).padding()
                Spacer()
            }
        }
        .frame(maxWidth: .infinity)
        .task(id: outline?.sha256) {
            picture = outline.flatMap { $0.isPicture ? PlatformImage(data: $0.data) : nil }
            document = outline.flatMap { $0.isPDF ? PDFDocument(data: $0.data) : nil }
        }
    }

    static func clamp(_ zoom: Double) -> Double { min(4, max(1, zoom)) }

    private var pinch: some Gesture {
        MagnifyGesture()
            .onChanged { value in
                let from = pinchFrom ?? zoom
                pinchFrom = from
                zoom = Self.clamp(from * value.magnification)
            }
            .onEnded { _ in pinchFrom = nil }
    }

    private func pdfView(_ outline: SermonAttachment) -> some View {
        GeometryReader { geo in
            let width = max(40, geo.size.width - 16) * Self.clamp(zoom)
            ScrollView([.vertical, .horizontal]) {
                if let document {
                    LazyVStack(spacing: 10) {
                        ForEach(0..<document.pageCount, id: \.self) { i in
                            if let page = document.page(at: i) {
                                OutlinePDFPage(page: page, width: width)
                            }
                        }
                    }
                    .padding(8)
                } else {
                    ProgressView().padding()
                }
            }
            .simultaneousGesture(pinch)
        }
        .background(Color.secondary.opacity(0.06))
        .accessibilityLabel("The outline “\(outline.name)”, a PDF of \(document?.pageCount ?? 0) page\(document?.pageCount == 1 ? "" : "s"), \(Int(Self.clamp(zoom) * 100)) percent")
        .accessibilityIdentifier("outline-reader")
    }

    private func pictureView(_ outline: SermonAttachment) -> some View {
        GeometryReader { geo in
            ScrollView([.vertical, .horizontal]) {
                if let picture {
                    Image(platform: picture).resizable().scaledToFit()
                        .frame(width: max(40, geo.size.width - 16) * Self.clamp(zoom))
                        .padding(8)
                } else {
                    ProgressView().padding()
                }
            }
            .simultaneousGesture(pinch)
        }
        .background(Color.secondary.opacity(0.06))
        .accessibilityLabel("The outline “\(outline.name)”, a picture, \(Int(Self.clamp(zoom) * 100)) percent")
        .accessibilityIdentifier("outline-reader")
    }

    private func header(_ outline: SermonAttachment?) -> some View {
        HStack(spacing: 8) {
            Image(systemName: outline?.isFile == true ? (outline?.isPDF == true ? "doc.richtext" : "photo") : "text.alignleft").foregroundStyle(Theme.accent)
            VStack(alignment: .leading, spacing: 0) {
                Text(outline?.name ?? "Outline").font(.callout.weight(.semibold)).lineLimit(1)
                if let outline {
                    Text((model.actions.sermon(outline.sermonUID)?.displayTitle ?? "Sermon") + " · " + outline.about)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 4)
            if outline != nil {
                Button { zoom = Self.clamp(zoom / 1.25) } label: { Image(systemName: "minus.magnifyingglass") }
                    .help("Smaller")
                    .accessibilityLabel("Zoom out")
                    .disabled(zoom <= 1)
                Button { zoom = Self.clamp(zoom * 1.25) } label: { Image(systemName: "plus.magnifyingglass") }
                    .help("Larger")
                    .accessibilityLabel("Zoom in")
                    .disabled(zoom >= 4)
            }
            if let outline, let sermon = model.actions.sermon(outline.sermonUID), sermon.deletedAt == nil, model.sermonUID != sermon.uid {
                Button("Sermon") { model.openSermon(sermon.uid) }
                    .help("Open “\(sermon.displayTitle)”’s page")
            }
            Button(action: close) { Image(systemName: "xmark.circle") }
                .help(AppModel.columnsAreTabs ? "Close the outline's tab" : "Stop showing the outline beside the text")
                .accessibilityLabel("Close the outline")
        }
        .buttonStyle(.borderless)
        .padding(.horizontal, 12).padding(.vertical, 8)
    }
}

/// One page of a PDF outline, drawn at the width it shows (again when the zoom changes by a step,
/// not at every frame of a pinch), on white as paper is, so it reads in Dark Mode too. Drawn here
/// rather than in PDFKit's view so a page zooms as a picture does, and shows in off-screen renders.
struct OutlinePDFPage: View {
    let page: PDFPage
    let width: CGFloat
    @State private var image: PlatformImage?
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        let box = page.bounds(for: .mediaBox)
        let height = width * box.height / max(1, box.width)
        Group {
            if let image {
                Image(platform: image).resizable().interpolation(.high)
            } else {
                Color.white
            }
        }
        .frame(width: width, height: height)
        .background(Color.white)
        .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
        .task(id: Int(width / 40)) {
            image = page.thumbnail(of: CGSize(width: width * displayScale, height: height * displayScale), for: .mediaBox)
        }
    }
}
