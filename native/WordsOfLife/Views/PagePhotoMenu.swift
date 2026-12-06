import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Add Photo on the drawing box's toolbars (lane page-photos, PagePhotos.swift): Take Photo (iPad
/// and iPhone, when there's a camera), Choose from Photos (several at once) and Choose File…
/// (pictures; a PDF handout goes with a sermon as its outline). Each photo is kept once in the study
/// and put on the page in its own box, chosen so a drag moves it.
struct PagePhotoMenu: View {
    @Environment(AppModel.self) private var model
    let controller: DrawingController
    var label = false

    @State private var choosingPhotos = false
    @State private var picked: [PhotosPickerItem] = []
    @State private var choosingFile = false
    @State private var takingPhoto = false
    @State private var working = false

    var body: some View {
        Menu {
            #if os(iOS)
            if Self.hasCamera {
                Button { takingPhoto = true } label: { Label("Take Photo", systemImage: "camera") }
                    .accessibilityIdentifier("addPhoto.camera")
            }
            #endif
            Button { choosingPhotos = true } label: { Label("Choose from Photos", systemImage: "photo.on.rectangle") }
                .accessibilityIdentifier("addPhoto.photos")
            Button { choosingFile = true } label: { Label("Choose File…", systemImage: "folder") }
                .accessibilityIdentifier("addPhoto.file")
        } label: {
            Group {
                if label {
                    Label("Add Photo", systemImage: "photo.badge.plus")
                        .labelStyle(.titleAndIcon)
                        .padding(.horizontal, 6)
                        .frame(height: 30)
                } else {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 17))
                        .frame(width: 36, height: 34)
                }
            }
            .contentShape(Rectangle())
            .opacity(working ? 0.4 : 1)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(working)
        .help("Put a photo on the page: take one, or choose one from Photos or Files")
        .accessibilityLabel("Add Photo")
        .accessibilityIdentifier("addPhoto")
        .photosPicker(isPresented: $choosingPhotos, selection: $picked, maxSelectionCount: PagePhotos.mostAtOnce,
                      matching: .images, preferredItemEncoding: .compatible)
        .onChange(of: picked) { _, items in
            guard !items.isEmpty else { return }
            picked = []
            Task { await add(items) }
        }
        .fileImporter(isPresented: $choosingFile, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            guard case .success(let urls) = result else { return }
            Task { await add(urls) }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $takingPhoto) {
            CameraView { data in
                takingPhoto = false
                guard let data else { return }
                Task { await add([(data, "Photo")]) }
            }
            .ignoresSafeArea()
        }
        #endif
    }

    #if os(iOS)
    static var hasCamera: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }
    #endif

    // MARK: Adding

    private func add(_ items: [PhotosPickerItem]) async {
        var files: [(Data, String)] = []
        for item in items.prefix(PagePhotos.mostAtOnce) {
            if let data = try? await item.loadTransferable(type: Data.self) { files.append((data, "Photo")) }
        }
        if files.count < items.count { model.problem = "Some photos couldn’t be read from Photos (one still in iCloud may need a moment)." }
        await add(files)
    }

    private func add(_ urls: [URL]) async {
        var files: [(Data, String)] = []
        for url in urls.prefix(PagePhotos.mostAtOnce) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            let name = url.deletingPathExtension().lastPathComponent
            guard size <= PagePhotos.mostFileBytes else {
                model.problem = PagePhotos.Failure.tooLarge(name).errorDescription
                continue
            }
            if let data = try? Data(contentsOf: url) { files.append((data, name)) }
        }
        await add(files)
    }

    /// Prepares the photos off the main thread, keeps each once in the study, and puts them down.
    private func add(_ files: [(Data, String)]) async {
        guard !files.isEmpty else { return }
        working = true
        defer { working = false }
        let results = await Task.detached(priority: .userInitiated) {
            files.map { data, name in Result { try PagePhotos.prepare(data, name: name) } }
        }.value
        var placed: [PagePhotos.Placed] = []
        var problems: [String] = []
        for result in results {
            switch result {
            case .success(let prepared):
                var kept: PagePhoto?
                guard model.save({ kept = try model.actions.keepPagePhoto(prepared) }), let kept else { continue }
                if let image = PagePhotos.decode(prepared.data) { PagePhotos.remember(image, for: kept.uid) }
                placed.append(.init(uid: kept.uid, pixelWidth: prepared.pixelWidth, pixelHeight: prepared.pixelHeight))
            case .failure(let error):
                problems.append(error.localizedDescription)
            }
        }
        if !problems.isEmpty { model.problem = problems.joined(separator: "\n") }
        controller.surface?.addPhotos(placed)
    }
}

#if os(iOS)
/// The camera, full screen: Use Photo hands back its bytes, Cancel hands back nil.
private struct CameraView: UIViewControllerRepresentable {
    let done: (Data?) -> Void

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.cameraCaptureMode = .photo
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ picker: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator { Coordinator(done: done) }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (Data?) -> Void
        init(done: @escaping (Data?) -> Void) { self.done = done }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            // JPEG of the photo as taken; PagePhotos.prepare turns it upright and downscales it.
            done((info[.originalImage] as? UIImage)?.jpegData(compressionQuality: 0.92))
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
#endif
