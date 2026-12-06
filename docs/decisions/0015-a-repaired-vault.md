# 15. A repaired vault (added 2026-10-04).

Status: In force. Area: Library and reference data.

The vault's NASB95 was corrected from Lockman's e-book (README › Data and recovery), so a chapter file can now change. At launch on the Mac the app compares the sizes and dates of the vault's chapter files with the last read (`ScriptureImport.stamp`) and reads it again when they differ. A changed chapter replaces the library's (`Library.replace`) only when no note, highlight or memory verse, Trash included, is on its words (`ScriptureImport.anchored`); otherwise it keeps its text and says so. The repaired chapter's `SourceChapter` record replaces the old one (its uid holds the hash, so it is a new record and the old is deleted), and `fromRecords` takes the newest record of each chapter, so iPhone and iPad take the repair in through sync without flip-flopping while the deletion is on its way. Tested by `testRepairedChapterReplacesAnUnanchoredOne`.
