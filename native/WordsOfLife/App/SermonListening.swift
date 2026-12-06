import Foundation
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// One way to listen to a sermon's recording: the sermon page's Listen, the ▶︎ beside each stretch
/// and the Mac's Listen from 12:34 all come here (decision 175).
extension AppModel {
    /// The church's mp3 (or a vault transcript's) plays in the shared audio bar from `seconds`
    /// (nil: Starts at); a YouTube recording opens at that second in YouTube.
    func listenToSermon(_ sermon: SermonSession, from seconds: Double? = nil) {
        guard let row = actions.recording(of: sermon), let choice = row.choice else { return }
        let at = seconds ?? choice.startsAt
        if let length = listeningLength(sermon), at > length { message = "That moment is past the end of the recording"; return }
        if let url = URL(string: choice.link), SermonRecordings.youtube(url) {
            AudioPlayer.shared.pause()
            guard let target = SermonRecordings.openURL(choice, seconds: at) else { return }
            #if os(macOS)
            NSWorkspace.shared.open(target)
            #else
            UIApplication.shared.open(target)
            #endif
        } else if let uid = SermonRecordings.sourceUID(row) {
            let source = AudioPlayer.SermonSource(sessionUID: sermon.uid, recordingUID: uid,
                title: sermon.displayTitle, choice: choice, study: studyAccess,
                didWriteSpan: { [weak self] in guard let self else { return }; self.notByHim { self.changed() } })  // w1-navigation: keeps no passing tab
            if AudioPlayer.shared.listen(to: source, seconds: seconds) != nil { listening = true }
        }
    }
    func listenToSermon(_ uid: String, from seconds: Double?) {
        guard let sermon = actions.sermon(uid), sermon.deletedAt == nil else { return }
        listenToSermon(sermon, from: seconds)
    }
    /// The recording's length once the player has loaded this sermon's current recording: a moment
    /// past its end is never offered.
    func listeningLength(_ sermon: SermonSession) -> Double? {
        let player = AudioPlayer.shared
        guard let source = player.sermonSource, source.sessionUID == sermon.uid,
              source.recordingUID == SermonRecordings.sourceUIDIfPresent(actions.recording(of: sermon)),
              player.duration.isFinite, player.duration > 0 else { return nil }
        return player.duration
    }
}
