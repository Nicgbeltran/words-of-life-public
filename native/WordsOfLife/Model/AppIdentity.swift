/// Whose build this is, for the code: every identifier that names the owner rather than the app
/// (docs/identity.md). The build's half is native/Identity.xcconfig, and the two must say the same:
/// `python3 -m unittest tests.test_identity` reads both and fails when they differ, and when one of
/// these strings is written anywhere else. To build your own copy, change `bundlePrefix` (and
/// `slotsAppGroup`) here and the matching lines there.
///
/// Plain constants on purpose, never read from Info.plist: the widgets, the share extensions and
/// the tests compile this file too, and a value can't be missing at run time. Each line is a string
/// literal, or one built from the lines above it; nothing else belongs here.
enum AppIdentity {
    /// Reverse-DNS prefix of every id below (WOL_BUNDLE_PREFIX).
    static let bundlePrefix = "com.example"
    /// The app's bundle id on the Mac, iPad and iPhone (WOL_BUNDLE_ID); also its preferences domain.
    static let bundleID = "\(bundlePrefix).WordsOfLife"
    /// The public edition's bundle id (WOL_BUNDLE_ID_PUBLIC), which is its sandbox container's name on the Mac.
    static let publicBundleID = "\(bundleID).Public"
    /// The iCloud container the study syncs through and the library travels in (WOL_ICLOUD_CONTAINER).
    static let iCloudContainer = "iCloud.\(bundleID)"
    /// The public edition's iCloud container (WOL_ICLOUD_CONTAINER_PUBLIC).
    static let publicICloudContainer = "iCloud.\(publicBundleID)"
    /// The app group the app shares with its widgets and share extensions (WOL_APP_GROUP).
    static let appGroup = "group.\(bundleID).system"
    /// the task tracker's (the task tracker') app group, another app's: the roster Prayer's people come from (WOL_SLOTS_APP_GROUP).
    static let slotsAppGroup = "group.com.example.TaskTracker"

    /// The unified log's subsystem, for both editions.
    static let logSubsystem = "\(bundleID)"
    /// The preferences suite a debug copy on a scratch store writes its view settings to (AppModel.viewDefaults).
    static let debugScratchDefaults = "\(bundleID).debug-scratch"
    /// What every prayer digest notification's identifier starts with (PrayerReminders).
    static let prayerDigestPrefix = "\(bundleID).prayer-digest/"
    /// The Spotlight domain of Prayer's navigation items (PrayerSpotlight).
    static let prayerSpotlightDomain = "\(bundleID).prayer-navigation"
    /// The folder under Caches that holds read-aloud's rendered audio (ReadAloudCache), for both editions.
    static let cachesFolder = "\(bundleID)"
    /// The dispatch queue the timing log writes on (TimingLog).
    static let timingLogQueue = "\(bundleID).TimingLog"
    /// The pasteboard type of a dragged tab on the Mac (TilesView).
    static let tabPasteboardType = "\(bundleID).tab"
    /// The pasteboard type of a note's own markup, so only a note takes it (ScriptureCopy).
    static let noteMarkupPasteboardType = "\(bundlePrefix).wordsoflife.note-markup"
}
