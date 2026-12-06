# 4. Scripture never goes into git, and reaches other devices through the author's own iCloud.

Status: In force. Area: Foundations: storage, sync and safety.

The Mac reads the NASB95 chapter files from the Obsidian vault (read-only, byte for byte, SHA-256 per chapter, the 22 missing positions flagged, the same rules as `server/store.py`). Each chapter's original bytes are kept as a `SourceChapter` record (external storage, so CloudKit stores it as an asset in the private database). Every device builds its own local SQLite library (text plus FTS5 search) from those records, after checking each hash. An iPad can also import chapter files put in the app's Documents/Import folder (Finder file sharing), which works with no iCloud at all. The library database is a cache, never synced.
