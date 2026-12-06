import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif

/// Pictures and hymns (server/media.py writes them into library.sqlite3): in the study column's
/// Context tab, Doré's woodcuts of the selected verses (or the chapter), the old maps that go with
/// the book and the hymns that draw on the verses; in the library's sheet, a picture to look at
/// closely, the old maps, the hymnal with search, and a hymn with its score.

/// Pictures decoded once (Doré's are about 300 KB each).
@MainActor
enum PictureCache {
    private static var images: [Int: PlatformImage] = [:]

    /// The picture, read and decoded here and now (DebugScene's dumps; the views load it below).
    static func image(_ id: Int, from library: OpenLibrary) -> PlatformImage? {
        if let image = images[id] { return image }
        guard let data = library.picture(id)?.image, let image = PlatformImage(data: data) else { return nil }
        images[id] = image
        return image
    }

    /// The picture when it's been decoded already (no read).
    static func cached(_ id: Int) -> PlatformImage? { images[id] }

    /// The picture read and decoded on a worker (ImageDecoding), kept once made (lane speed-audit,
    /// fix 12: it was decoded on the main thread as each thumbnail or page first drew).
    static func load(_ id: Int, from library: OpenLibrary) async -> PlatformImage? {
        if let image = images[id] { return image }
        let decoded = await LatestSearch.onWorker { library.picture(id).flatMap { ImageDecoding.decode($0.image) } }
        guard let decoded else { return nil }
        let image = ImageDecoding.platformImage(decoded)
        images[id] = image
        return image
    }
}

extension Image {
    init(platform image: PlatformImage) {
        #if os(macOS)
        self.init(nsImage: image)
        #else
        self.init(uiImage: image)
        #endif
    }
}

/// A place's photo decoded once (atlas.sqlite3; 448 pixels, satellite views 320).
@MainActor
enum PlacePhotoCache {
    private static var images: [String: PlatformImage] = [:]

    static func image(_ id: String, from reference: ReferenceData) -> PlatformImage? {
        if let image = images[id] { return image }
        guard let data = reference.geoPhoto(id)?.image, let image = PlatformImage(data: data) else { return nil }
        if images.count > 300 { images.removeAll() }
        images[id] = image
        return image
    }

    /// The photo when it's been decoded already (no read).
    static func cached(_ id: String) -> PlatformImage? { images[id] }

    /// The photo read and decoded on a worker (ImageDecoding), kept once made (lane speed-audit, fix 12).
    static func load(_ id: String, from reference: ReferenceData) async -> PlatformImage? {
        if let image = images[id] { return image }
        let decoded = await LatestSearch.onWorker { reference.geoPhoto(id).flatMap { ImageDecoding.decode($0.image) } }
        guard let decoded else { return nil }
        let image = ImageDecoding.platformImage(decoded)
        if images.count > 300 { images.removeAll() }
        images[id] = image
        return image
    }
}

/// Pictures for the selected verses (or, with none, the chapter), in the study column's Context
/// tab. They come collection by collection (Doré, Blake, the UBS illustrations, then photos of the
/// places the chapter names), each picture opening with its own credits; the old maps go with the
/// book.
struct PicturesSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let chapter: Int
    var place: VersePlace?

    var body: some View {
        let lib = model.openLibrary
        let (start, end) = place.map { ($0.start, $0.end) } ?? (1, 999)
        let pictures = lib.pictures(book: book, chapter: chapter, start: start, end: end)
        let collections = OpenLibrary.grouped(pictures, sources: lib.sources(kind: "pictures"))
        let photos = model.reference.chapterPhotos(book: book, chapter: chapter)
        let maps = lib.maps(book: book)
        if pictures.isEmpty && maps.isEmpty && photos.isEmpty {
            Text("No pictures for \(place?.name ?? "this chapter").").font(.caption).foregroundStyle(Theme.muted)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                ForEach(collections, id: \.source.id) { group in
                    CollectionStrip(title: group.source.name, count: group.rows.count, all: .collection(group.source.id)) {
                        ForEach(group.rows) { p in
                            Button { model.libraryOpening = .picture(p.id) } label: { Thumbnail(row: p, height: 110) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if !photos.isEmpty {
                    CollectionStrip(title: "Places in \(book == "Psalms" ? "Psalm" : book) \(chapter)", count: photos.count, all: .collection("places")) {
                        ForEach(photos) { p in
                            Button { model.libraryOpening = .placePhoto(p.photo.id) } label: { PlacePhotoThumbnail(photo: p, height: 110) }
                                .buttonStyle(.plain)
                        }
                    }
                }
                if !maps.isEmpty {
                    FlowLayout {
                        ForEach(maps) { m in
                            Button { model.libraryOpening = .picture(m.id) } label: { Chip(text: m.title, icon: "map") }.buttonStyle(.plain)
                        }
                    }
                }
                Text(OpenLibrary.picturesCredit(collections.map(\.source), photos: !photos.isEmpty, maps: maps.isEmpty ? nil : book))
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
        }
    }
}

/// Hymns that draw on the selected verses (or the chapter), in the study column's Context tab.
struct HymnsSection: View {
    @Environment(AppModel.self) private var model
    let book: String
    let chapter: Int
    var place: VersePlace?

    var body: some View {
        let lib = model.openLibrary
        let (start, end) = place.map { ($0.start, $0.end) } ?? (1, 999)
        let hymns = lib.hymns(book: book, chapter: chapter, start: start, end: end)
        if hymns.isEmpty {
            Text("No hymn in the library draws on \(place?.name ?? "this chapter").").font(.caption).foregroundStyle(Theme.muted)
        } else {
            let names = Dictionary(lib.hymnCollections().map { ($0.id, $0.short) }, uniquingKeysWith: { a, _ in a })
            VStack(alignment: .leading, spacing: 8) {
                ForEach(hymns) { h in
                    Button { model.libraryOpening = .hymn(h.id) } label: { HymnRowLabel(row: h, collection: names[h.collection]) }
                        .buttonStyle(.plain)
                }
                Text("From the hymn books in the library, by the passages each hymn draws on (the Little Flock prints few).")
                    .font(.caption2).foregroundStyle(Theme.muted)
            }
        }
    }
}

struct Thumbnail: View {
    @Environment(AppModel.self) private var model
    let row: OpenLibrary.PictureRow
    var height: CGFloat = 120

    /// The picture, as a worker decoded it (nil until it has).
    @State private var image: PlatformImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let image = image ?? PictureCache.cached(row.id) {
                Image(platform: image).resizable().scaledToFit().frame(height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                // Its place while a worker decodes it.
                Color.clear.frame(width: height, height: height)
            }
            Text(row.title).font(.caption).lineLimit(2).frame(maxWidth: height * 1.2, alignment: .leading)
        }
        .contentShape(Rectangle())
        .task(id: row.id) { image = await PictureCache.load(row.id, from: model.openLibrary) }
    }
}

/// A hymn in a list: its printed number and title (a numbered book's title is its first line),
/// then its first line, book and metre.
struct HymnRowLabel: View {
    let row: OpenLibrary.HymnRow
    /// The hymn book's short name, where hymns from several books are listed together.
    var collection: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            if !row.number.isEmpty {
                Text(row.number).font(.callout.monospacedDigit().weight(.semibold)).foregroundStyle(ContentKind.hymn.color)
                    .frame(minWidth: 34, alignment: .trailing)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(row.title).font(.reading(15).weight(.semibold))
                // The first line only where it isn't the title again (the Open Hymnal's mostly are).
                let same = row.title.lowercased().filter(\.isLetter).hasPrefix(row.firstLine.lowercased().filter(\.isLetter))
                let details = [same ? "" : row.firstLine, collection ?? "", row.metre].filter { !$0.isEmpty }
                if !details.isEmpty { Text(details.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }
}

/// The passages a picture or hymn goes with, each opening in the reader.
struct PassageButtons: View {
    @Environment(AppModel.self) private var model
    let refs: [OpenLibrary.Ref]
    let close: () -> Void

    var body: some View {
        FlowLayout {
            ForEach(refs) { ref in
                Button(ref.label) {
                    close()
                    model.show(ref.opening)
                }
            }
        }
        .buttonStyle(.borderless)
        .font(.caption)
    }
}

/// A collection's pictures in a row that scrolls, with its name and a way to see them all.
struct CollectionStrip<Content: View>: View {
    @Environment(AppModel.self) private var model
    let title: String
    let count: Int
    let all: OpenLibrary.Page
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(title).font(.caption.weight(.semibold))
                Text("\(count)").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Button("All") { model.libraryOpening = all }.buttonStyle(.borderless).font(.caption)
            }
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) { content }
            }
        }
    }
}

/// A photo of one of a chapter's places: the photo, the place, and the site it shows.
struct PlacePhotoThumbnail: View {
    @Environment(AppModel.self) private var model
    let photo: Geo.ChapterPhoto
    var height: CGFloat = 110

    /// The photo, as a worker decoded it (nil until it has).
    @State private var image: PlatformImage?

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let image = image ?? PlacePhotoCache.cached(photo.photo.id) {
                Image(platform: image).resizable().scaledToFill().frame(width: height, height: height)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Color.clear.frame(width: height, height: height)
            }
            Text(photo.placeName).font(.caption).lineLimit(1)
            if photo.site != photo.placeName {
                Text(photo.site).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(width: height, alignment: .leading)
        .contentShape(Rectangle())
        .task(id: photo.photo.id) { image = await PlacePhotoCache.load(photo.photo.id, from: model.reference) }
    }
}

/// Who made a picture, its licence (a link to it) and where it came from, under its caption.
struct PictureCredits: View {
    var caption = ""
    var creator = ""
    var licence = ""
    var licenceURL = ""
    var sourceURL = ""
    /// "Photo", "Satellite view", "Picture".
    var what = "Picture"

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !caption.isEmpty { Text(caption).font(.study(14)).textSelection(.enabled) }
            if !creator.isEmpty || !licence.isEmpty {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(creator.isEmpty ? what : "\(what): \(creator)").font(.caption).textSelection(.enabled)
                    if !licence.isEmpty {
                        if let url = URL(string: licenceURL), !licenceURL.isEmpty {
                            Link(licence, destination: url).font(.caption)
                        } else {
                            Text(licence).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let url = URL(string: sourceURL), !sourceURL.isEmpty {
                Link(destination: url) { Label("Where it came from", systemImage: "arrow.up.right.square") }.font(.caption)
            }
        }
    }
}

/// A woodcut, plate, illustration or map, to look at closely, with its own credits.
struct PicturePage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let close: () -> Void
    @State private var allPassages = false
    /// The picture and its decoded image, read on a worker (lane speed-audit, fix 12: a 300 KB
    /// woodcut was decoded on the main thread as the page drew).
    @State private var loaded: (id: Int, picture: OpenLibrary.Picture?, image: PlatformImage?)?

    var body: some View {
        let loaded = self.loaded?.id == id ? self.loaded : nil
        Group {
            if let picture = loaded?.picture, let image = loaded?.image {
                VStack(alignment: .leading, spacing: 12) {
                    PageHeader(title: picture.row.title, subtitle: picture.source?.name ?? "")
                    // The whole picture to start with; pinch (or double-tap) to look closer.
                    ZoomableImage(image: image)
                        .aspectRatio(image.size, contentMode: .fit)
                        .frame(maxWidth: 760, maxHeight: 680)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Text(ZoomableImage.hint).font(.caption2).foregroundStyle(.secondary)
                    PictureCredits(caption: picture.caption, creator: picture.creator, licence: picture.licence,
                                   licenceURL: picture.licenceURL, sourceURL: picture.sourceURL)
                    if picture.source?.kind == "maps" {
                        if !picture.refs.isEmpty {
                            // A map goes with whole books, listed in the Bible's order (server/media.py MAP_BOOKS).
                            let books = picture.refs.map(\.book).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
                            Text("Shown under Pictures in " + books.joined(separator: ", ") + ".").font(.caption).foregroundStyle(.secondary)
                        }
                    } else if !picture.refs.isEmpty {
                        // The passages it goes with (UBS gives an olive tree every verse naming olives).
                        let shown = allPassages ? picture.refs : Array(picture.refs.prefix(24))
                        PassageButtons(refs: shown, close: close)
                        if picture.refs.count > shown.count {
                            Button("All \(picture.refs.count) passages") { allPassages = true }.buttonStyle(.borderless).font(.caption)
                        }
                    }
                    if let source = picture.source { Attribution(OpenLibrary.credit(source)) }
                }
            } else if loaded != nil {
                Text("That picture isn’t in the library.").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: id) {
            let (id, library) = (id, model.openLibrary)
            let read = await LatestSearch.onWorker { () -> (picture: OpenLibrary.Picture?, decoded: ImageDecoding.Decoded?) in
                let picture = library.picture(id)
                return (picture, picture.flatMap { ImageDecoding.decode($0.image) })
            }
            guard !Task.isCancelled else { return }
            self.loaded = (id, read.picture, read.decoded.map(ImageDecoding.platformImage))
        }
    }
}

/// A photo of a place (OpenBible.info's choice), to look at closely, with its credits and the
/// places it may have been.
struct PlacePhotoPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    /// The photo and its decoded image, read on a worker (lane speed-audit, fix 12).
    @State private var loaded: (id: String, found: PlacePhotoFound?, image: PlatformImage?)?

    var body: some View {
        let loaded = self.loaded?.id == id ? self.loaded : nil
        Group {
            if let found = loaded?.found, let image = loaded?.image {
                VStack(alignment: .leading, spacing: 12) {
                    PageHeader(title: found.photo.caption.isEmpty ? "Photo" : found.photo.caption.prefix(1).uppercased() + found.photo.caption.dropFirst(),
                               subtitle: found.places.isEmpty ? "" : "A possible site of " + found.places.joined(separator: ", "))
                    ZoomableImage(image: image)
                        .aspectRatio(image.size, contentMode: .fit)
                        .frame(maxWidth: 560, maxHeight: 560)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    PictureCredits(creator: found.photo.creator, licence: found.photo.licence, licenceURL: found.photo.licenceURL,
                                   sourceURL: found.photo.sourceURL, what: found.photo.satellite ? "Satellite view" : "Photo")
                    let theirs = found.placeIDs.flatMap { model.reference.peoplePlaces(forGeoPlace: $0) }
                        .reduce(into: [ReferenceData.Item]()) { if !$0.contains($1) { $0.append($1) } }
                    if !theirs.isEmpty {
                        FlowLayout {
                            ForEach(theirs) { item in
                                PushLink(value: item) { Chip(text: item.name, icon: "mappin.and.ellipse") }.buttonStyle(.plain)
                            }
                        }
                    }
                    Attribution(Geo.photoAttribution + ". Each site’s photo is OpenBible’s choice; the site itself may not be the place.")
                }
            } else if loaded != nil {
                Text("That photo isn’t in the atlas.").foregroundStyle(.secondary)
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: id) {
            let (id, reference) = (id, model.reference)
            let read = await LatestSearch.onWorker { () -> (found: PlacePhotoFound?, decoded: ImageDecoding.Decoded?) in
                let found = reference.geoPhoto(id)
                return (found, found.flatMap { ImageDecoding.decode($0.image) })
            }
            guard !Task.isCancelled else { return }
            self.loaded = (id, read.found, read.decoded.map(ImageDecoding.platformImage))
        }
    }
}

/// What the atlas holds on a place's photo (ReferenceData.geoPhoto).
typealias PlacePhotoFound = (photo: Geo.Photo, image: Data, places: [String], placeIDs: [String])

/// The picture collections: Doré, Blake, the UBS illustrations, photos of places, the old maps.
struct PicturesPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let lib = model.openLibrary
        let counts = model.reference.placePhotoCounts()
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Pictures", subtitle: "Each collection by itself; a chapter shows the pictures on its verses under Pictures, each with its creator and licence.")
            ForEach(lib.pictureCollections()) { source in
                PushLink(value: source.kind == "maps" ? OpenLibrary.Page.maps : OpenLibrary.Page.collection(source.id)) {
                    CollectionLabel(name: source.name, count: source.rows, first: lib.pictures(source: source.id).first)
                }
                .buttonStyle(.plain)
            }
            if counts.photos + counts.satellite > 0 {
                PushLink(value: OpenLibrary.Page.collection("places")) {
                    CollectionLabel(name: "Photos of places", count: counts.photos + counts.satellite,
                                    detail: "\(counts.photos) photographs and \(counts.satellite) satellite views of the sites proposed for the Bible’s places, chosen by OpenBible.info")
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct CollectionLabel: View {
    @Environment(AppModel.self) private var model
    let name: String
    let count: Int
    var first: OpenLibrary.PictureRow?
    var detail = ""

    var body: some View {
        HStack(spacing: 12) {
            if let first, let image = PictureCache.image(first.id, from: model.openLibrary) {
                Image(platform: image).resizable().scaledToFill().frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 4))
            } else {
                Image(systemName: "photo.on.rectangle").font(.title2).frame(width: 56, height: 56).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(name).font(.callout.weight(.semibold))
                Text(detail.isEmpty ? "\(count) pictures" : detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .contentShape(Rectangle())
    }
}

/// One collection, every picture in a grid with search; "places" is the photos of places.
struct CollectionPage: View {
    @Environment(AppModel.self) private var model
    let id: String
    @State private var query = ""
    @State private var satellites = false

    var body: some View {
        let lib = model.openLibrary
        VStack(alignment: .leading, spacing: 14) {
            if id == "places" {
                let photos = model.reference.placePhotos(matching: query, satellites: satellites)
                PageHeader(title: "Photos of places", subtitle: "The best-supported site of each place that has a photo, chosen by OpenBible.info. A place’s own page shows every site proposed for it.")
                TextField("Find a place", text: $query).textFieldStyle(.roundedBorder)
                Toggle("Satellite views too", isOn: $satellites).font(.caption)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 120), alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(photos) { p in
                        PushLink(value: OpenLibrary.Page.placePhoto(p.photo.id)) { PlacePhotoThumbnail(photo: p, height: 120) }.buttonStyle(.plain)
                    }
                }
                Attribution(Geo.photoAttribution + ".")
            } else {
                let source = lib.pictureCollections().first { $0.id == id }
                let rows = lib.pictures(source: id, matching: query)
                PageHeader(title: source?.name ?? "Pictures", subtitle: "\(source?.rows ?? rows.count) pictures. A chapter shows those on its verses, under Pictures.")
                TextField("Find by title or caption", text: $query).textFieldStyle(.roundedBorder)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .top)], alignment: .leading, spacing: 12) {
                    ForEach(rows) { p in
                        PushLink(value: OpenLibrary.Page.picture(p.id)) { Thumbnail(row: p, height: 110) }.buttonStyle(.plain)
                    }
                }
                if let source { Attribution(OpenLibrary.credit(source)) }
            }
        }
    }
}

/// The old maps: the American Bible Society's (1888) and the Smith Bible Atlas (1915).
struct MapsPage: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let maps = model.openLibrary.maps()
        let sources = model.openLibrary.sources(kind: "maps")
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Old maps", subtitle: "Bible maps from an 1888 American Bible Society Bible and the Smith Bible Atlas (1915). A chapter shows those that go with its book, under Pictures.")
            ForEach(sources, id: \.id) { source in
                let here = maps.filter { $0.source == source.id }
                PageSection(title: source.name, count: here.count) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), alignment: .top)], alignment: .leading, spacing: 12) {
                        ForEach(here) { m in
                            PushLink(value: OpenLibrary.Page.picture(m.id)) { Thumbnail(row: m, height: 110) }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Attribution(sources.map { "\($0.name): \($0.licence)" }.joined(separator: "; ") + ".")
        }
    }
}

/// The hymn books: one chosen (the Little Flock, the Scottish Psalter…) in its printed order, or all
/// by title; a number looks a hymn up ("123", or "Little Flock 123" from any book), other words
/// search titles and verses. The book chosen is remembered on this device.
struct HymnsPage: View {
    @Environment(AppModel.self) private var model
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var sizeClass
    #endif
    @AppStorage("nativeHymnBook", store: AppModel.viewDefaults) private var collection = ""
    @State private var query: String
    /// Closes the sheet before a passage opens in the reader.
    var close: () -> Void = {}

    init(query: String = "", close: @escaping () -> Void = {}) {
        self.close = close
        #if DEBUG
        _query = State(initialValue: query.isEmpty ? DebugScene.hymnQuery : query)
        #else
        _query = State(initialValue: query)
        #endif
    }

    var body: some View {
        let lib = model.openLibrary
        let books = lib.hymnCollections()
        let chosen = books.contains { $0.id == collection } ? collection : ""
        let found = lib.hymns(matching: query, collection: chosen)
        let names = Dictionary(books.map { ($0.id, $0.short) }, uniquingKeysWith: { a, _ in a })
        let lookup = OpenLibrary.hymnLookup(query) != nil || (!chosen.isEmpty && query.wholeMatch(of: #/\s*(\d+[Aa]?|[DdHh]\d+)\s*/#) != nil)
        VStack(alignment: .leading, spacing: 14) {
            PageHeader(title: "Hymns", subtitle: books.count > 1
                       ? "Hymns for the Little Flock (1881), the Scottish Psalter (1650) and Paraphrases (1781), and the Open Hymnal: words, numbers and metres, and the passages each draws on. Select verses to see the hymns on them, under Hymns."
                       : "The Open Hymnal: words, scores and the passages each hymn draws on. Select verses to see the hymns on them, under Hymns.")
            if books.count > 1 {
                let picker = Picker("Hymn book", selection: $collection) {
                    Text("All").tag("")
                    ForEach(books) { Text($0.short).tag($0.id) }
                }
                .labelsHidden()
                if compact { picker.pickerStyle(.menu) } else { picker.pickerStyle(.segmented) }
            }
            TextField(chosen.isEmpty ? "A number (Little Flock 123, Psalter 23), title or words" : "A number, title or words", text: $query)
                .textFieldStyle(.roundedBorder)
                .autocorrectionDisabled()
            PageSection(title: lookup ? "By number" : query.isEmpty ? (chosen.isEmpty ? "All hymns" : names[chosen] ?? "Hymns") : "Found",
                        count: found.count) {
                if found.isEmpty {
                    Text(lookup ? "No hymn has that number in that book." : "No hymn has those words.").font(.caption).foregroundStyle(.secondary)
                }
                // A long book's list is drawn as it scrolls.
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(found) { h in
                        PushLink(value: OpenLibrary.Page.hymn(h.id)) {
                            HymnRowLabel(row: h, collection: chosen.isEmpty && books.count > 1 ? names[h.collection] : nil)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            // A number looked up shows its hymn at once ("Little Flock 123" called out in a meeting).
            if lookup, found.count == 1 {
                Divider()
                HymnPage(id: found[0].id, close: close)
            }
            PushLink(value: OpenLibrary.Page.maps) { Label("Old maps", systemImage: "map") }.buttonStyle(.borderless)
            Attribution(books.filter { chosen.isEmpty || $0.id == chosen }.map { OpenLibrary.credit($0) }.joined(separator: " "))
        }
    }

    private var compact: Bool {
        #if os(iOS)
        sizeClass == .compact
        #else
        false
        #endif
    }
}

/// One hymn: its words, who wrote them and the tune, its score and its passages.
struct HymnPage: View {
    @Environment(AppModel.self) private var model
    let id: Int
    let close: () -> Void
    @State private var showingScore = false

    var body: some View {
        if let hymn = model.openLibrary.hymn(id) {
            VStack(alignment: .leading, spacing: 12) {
                let book = hymn.source.map { $0.short } ?? ""
                PageHeader(title: hymn.row.title,
                           subtitle: [hymn.row.number.isEmpty ? book : "\(book) \(hymn.row.number)", hymn.row.metre].filter { !$0.isEmpty }
                               .joined(separator: " · "))
                ForEach(Array(hymn.stanzas.enumerated()), id: \.offset) { _, stanza in
                    PassageText(model.linked(stanza)).font(.reading(16)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !hymn.credits.isEmpty {
                    PassageText(model.linked(hymn.credits)).font(.caption).foregroundStyle(.secondary)
                }
                if !hymn.refs.isEmpty {
                    Text("Scripture").font(.caption.bold()).foregroundStyle(.secondary)
                    PassageButtons(refs: hymn.refs, close: close)
                }
                if let data = hymn.score, let score = PlatformImage(data: data) {
                    DisclosureGroup("Score", isExpanded: $showingScore) {
                        Image(platform: score).resizable().scaledToFit().frame(maxWidth: 700)
                            .background(Color.white)
                    }
                }
                // The Open Hymnal gives each hymn's own copyright line; the other books are one edition.
                Attribution((hymn.row.collection == "open-hymnal"
                             ? "Copyright: \(hymn.copyright.isEmpty ? "see the Open Hymnal" : hymn.copyright) " : "")
                            + (hymn.source.map { OpenLibrary.credit($0) } ?? ""))
            }
        } else {
            Text("That hymn isn’t in the library.").foregroundStyle(.secondary)
        }
    }
}

#if os(iOS)
/// A picture to pinch, drag and double-tap to zoom: UIScrollView's own zooming, which follows the
/// fingers (SwiftUI's magnify gesture would grow it from a corner).
struct ZoomableImage: UIViewRepresentable {
    static let hint = "Pinch to zoom, drag to move around, double-tap to zoom in or back out."
    let image: UIImage

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> ZoomingScrollView {
        let scroll = ZoomingScrollView()
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 6
        scroll.bouncesZoom = true
        scroll.delegate = context.coordinator
        scroll.imageView.image = image
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTapped(_:)))
        tap.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(tap)
        return scroll
    }

    func updateUIView(_ scroll: ZoomingScrollView, context: Context) {
        if scroll.imageView.image !== image {
            scroll.setZoomScale(1, animated: false)
            scroll.imageView.image = image
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? ZoomingScrollView)?.imageView }

        /// In 2.5× around the tap, or back to the whole picture.
        @objc func doubleTapped(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? ZoomingScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
                return
            }
            let point = tap.location(in: scroll.imageView)
            let size = CGSize(width: scroll.bounds.width / 2.5, height: scroll.bounds.height / 2.5)
            scroll.zoom(to: CGRect(origin: CGPoint(x: point.x - size.width / 2, y: point.y - size.height / 2), size: size), animated: true)
        }
    }
}

/// At 1× the picture is the scroll view's own size, so zooming starts from the whole picture.
final class ZoomingScrollView: UIScrollView {
    let imageView = UIImageView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        imageView.contentMode = .scaleAspectFit
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        if zoomScale <= 1.001, imageView.frame.size != bounds.size {
            imageView.frame = CGRect(origin: .zero, size: bounds.size)
            contentSize = bounds.size
        }
        if let image = imageView.image, bounds.width > 0 {
            maximumZoomScale = OpenLibrary.zoomLimit(pixels: image.size.width * image.scale,
                                                   shown: bounds.width * traitCollection.displayScale)
        }
    }
}
#else
/// A picture to pinch on the trackpad or double-click to zoom: NSScrollView's magnification.
struct ZoomableImage: NSViewRepresentable {
    static let hint = "Pinch on the trackpad to zoom, or double-click to zoom in or back out."
    let image: NSImage

    func makeNSView(context: Context) -> ZoomingScrollView {
        let scroll = ZoomingScrollView()
        scroll.allowsMagnification = true
        scroll.minMagnification = 1
        scroll.maxMagnification = 6
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.imageView.image = image
        let click = NSClickGestureRecognizer(target: scroll, action: #selector(ZoomingScrollView.doubleClicked(_:)))
        click.numberOfClicksRequired = 2
        scroll.addGestureRecognizer(click)
        return scroll
    }

    func updateNSView(_ scroll: ZoomingScrollView, context: Context) {
        if scroll.imageView.image !== image {
            scroll.magnification = 1
            scroll.imageView.image = image
        }
    }
}

/// At 1× the picture fills the view; magnifying scales it inside.
final class ZoomingScrollView: NSScrollView {
    let imageView = NSImageView()

    override init(frame: NSRect) {
        super.init(frame: frame)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        documentView = imageView
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func layout() {
        super.layout()
        if magnification <= 1.001, imageView.frame.size != contentSize { imageView.setFrameSize(contentSize) }
        if let rep = imageView.image?.representations.first, contentSize.width > 0 {
            maxMagnification = OpenLibrary.zoomLimit(pixels: CGFloat(rep.pixelsWide), shown: contentSize.width * (window?.backingScaleFactor ?? 2))
        }
    }

    /// In 2.5× around the click (less for a small scan), or back to the whole picture.
    @objc func doubleClicked(_ click: NSClickGestureRecognizer) {
        if magnification > 1.01 {
            animator().magnification = 1
        } else {
            setMagnification(min(2.5, maxMagnification), centeredAt: click.location(in: imageView))
        }
    }
}
#endif
