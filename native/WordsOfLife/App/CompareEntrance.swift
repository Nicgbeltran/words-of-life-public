import Foundation

extension AppModel {
    /// Compare translations (W1-32): the selected verses in the study column's Context › Translations
    /// group, in Compare (TextComparisonView), as the selection's Cross references goes to its tab.
    /// The group opens and is scrolled to by LibrarySections (`nativeStudyTab`); with the column
    /// locked it compares the locked verses, the lock its sign.
    func compareSelection() {
        AppModel.viewDefaults.set("compare", forKey: "translationsMode")
        AppModel.viewDefaults.set("compare", forKey: "nativeStudyTab")
        studyColumn.tab = .context
        notesJump = "study-context"
        // The Translations group, after the tab's own scroll (with Context already showing, both are
        // asked in one update and the tab's could win).
        DispatchQueue.main.async { [weak self] in self?.studyColumn.scrollTarget = "library-compare" }
    }
}
