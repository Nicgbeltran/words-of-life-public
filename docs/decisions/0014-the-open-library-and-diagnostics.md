# 14. The open library and diagnostics (added 2026-10-04).

Status: Partly superseded by 16 (its one-commentary section). Area: Library and reference data.

The open library's commentaries and translations for the selected verses read `library.sqlite3` the same way (`Model/OpenLibrary.swift`, a port of `commentary` and `compare` in server/library.py; `OpenLibraryTests`): one commentary at a time from a menu, as the web app's tab does, since a column beside the text needs more room than a phone has. On iPhone and iPad, MetricKit's diagnostic payloads (crashes and hangs, delivered at the next launch) are written to `Documents/Diagnostics` (`iOS/Diagnostics.swift`, newest 30), so a crash on a device can be read on the Mac through Finder.
