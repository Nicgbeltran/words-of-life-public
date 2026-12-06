import Foundation

/// Launch Services registers build-folder apps too, so on the Mac only the installed app
/// (/Applications or ~/Applications) opens the study. A copy anywhere else opens a Debug build's
/// scratch store (`WOL_STORE_DIR`) or is refused, before any library or model container opens
/// (lane safety, 2026-10-22). The `WOL_` prefix is not QA intent: `WOL_GREEN`, `WOL_IPAD` and
/// `WOL_LANDING` are his shell's settings, which `launchctl setenv` hands every app he opens.
enum StrayCopy {
    static func isInstalled(bundlePath: String, home: String) -> Bool {
        let path = URL(fileURLWithPath: bundlePath).standardizedFileURL.path
        let userApplications = URL(fileURLWithPath: home).appendingPathComponent("Applications").standardizedFileURL.path
        return path.hasPrefix("/Applications/") || path.hasPrefix(userApplications + "/")
    }
}

/// UI-free startup choices, including the folder and sync gate used by Store itself.
struct StoreStartup {
    /// Refused: a blank scratch study in a temporary folder, sync off, its view settings and
    /// archive kept to itself, with `notice` saying why. Anywhere, a Release build given
    /// `WOL_STORE_DIR` (the installed app too: it takes no scratch store, and must not open the
    /// study instead) or a Debug `WOL_STORE_DIR` that is the study's folder; on the Mac, any copy
    /// that isn't the installed app and has no Debug scratch store.
    let isStrayCopy: Bool
    let folder: URL
    let syncEnabled: Bool
    let keepsViewSettings: Bool
    /// A scratch study that a debug step may fill with made-up records: a debug build's
    /// `WOL_STORE_DIR` that is not the study's folder, inside it or above it (through a symlink
    /// too), with sync off, so nothing made up reaches the real study here or through iCloud
    /// (Codex on the draftseed step, 2026-10-20: the old check was only that the variable was set).
    let isScratch: Bool
    /// The study's own folder, neither refused nor a scratch store.
    var opensTheStudy: Bool { !isStrayCopy && keepsViewSettings }
    private enum Refusal { case releaseStore, theStudy, notInstalled, notSandboxed }
    private let refusal: Refusal?
    var notice: String? {
        let start = "Development copy: a blank scratch study with iCloud sync off."
        switch refusal {
        case nil: return nil
        case .releaseStore: return start + " A Release build doesn't take WOL_STORE_DIR; a Debug build does."
        case .theStudy: return start + " WOL_STORE_DIR named the study's own folder; give it a scratch folder."
        case .notInstalled: return start + " Open Words of Life in Applications for your study."
        case .notSandboxed: return start + " The public edition opens a study only inside its sandbox (a signed build)."
        }
    }

    /// Built for a simulator: its study is the simulator's own, so a Debug run there isn't
    /// refused, but its sync is off unless it has a scratch store and `WOL_SYNC=1`.
    static var builtForSimulator: Bool {
        #if targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }

    init(bundlePath: String, home: String, environment: [String: String], productionFolder: URL,
         temporaryDirectory: URL, scratchID: String, isMac: Bool, isDebug: Bool, cloudSync: Bool,
         isSimulator: Bool = StoreStartup.builtForSimulator, requiresSandbox: Bool = false) {
        let asked = environment["WOL_STORE_DIR"]
        let named = isDebug ? asked.flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) } : nil
        // A scratch store that is the study's folder, inside it or above it (through a link too) is the study.
        let isTheStudy = named.map { !Self.apart($0, from: productionFolder) } == true
        let testFolder = isTheStudy ? nil : named
        // The public edition on the Mac (lane public-edition): outside its sandbox its folders would be
        // Application Support's own, beside the author's, so it opens nothing there at all.
        if requiresSandbox && isMac && environment["APP_SANDBOX_CONTAINER_ID"] == nil {
            refusal = .notSandboxed
        } else if asked != nil && !isDebug {
            refusal = .releaseStore
        } else if isTheStudy {
            refusal = .theStudy
        } else if isMac && testFolder == nil && !StrayCopy.isInstalled(bundlePath: bundlePath, home: home) {
            refusal = .notInstalled
        } else {
            refusal = nil
        }
        let refuses = refusal != nil
        isStrayCopy = refuses
        folder = refuses ? temporaryDirectory.appendingPathComponent("wol-stray-" + scratchID, isDirectory: true)
            : testFolder ?? productionFolder
        let sync = cloudSync && !refuses && environment["WOL_LOCAL_ONLY"] != "1"
            && (testFolder == nil ? !(isSimulator && isDebug) : environment["WOL_SYNC"] == "1")
        syncEnabled = sync
        keepsViewSettings = !refuses && testFolder == nil
        isScratch = !sync && asked?.isEmpty == false
            && testFolder.map { Self.apart($0, from: productionFolder) } == true
    }

    /// Neither folder is the other or inside it, once symlinks are followed (case aside: the Mac's
    /// disk ignores it).
    static func apart(_ one: URL, from other: URL) -> Bool {
        func parts(_ url: URL) -> [String] {
            url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map { $0.lowercased() }
        }
        let a = parts(one), b = parts(other)
        return !a.starts(with: b) && !b.starts(with: a)
    }
}

/// Memory's handwriting calibration pages go beside the store a launch opens: a scratch store's
/// or a refused launch's folder, never the study's Documents (the data-safety review of lane
/// safety, 2026-10-22: a refused launch wrote them to the real Native/Documents, and an empty
/// `WOL_STORE_DIR` to the working folder).
extension MemoryHandwritingCalibration {
    static var folder: URL { folder(startup: Store.startup, documents: studyDocuments) }

    static func folder(startup: StoreStartup, documents: URL) -> URL {
        (startup.opensTheStudy ? documents : startup.folder.appending(path: "Documents", directoryHint: .isDirectory))
            .appending(path: "HandwritingCalibration", directoryHint: .isDirectory)
    }
}

