# 25. Saved filters, natively (added 2026-10-05, the last native gap).

Status: In force. Area: Search and organizing.

`NoteFilter` now holds the notes half of server/filters.py's definition (query, book, notebook or "unfiled", tag, dates by preset or days of your own on the written or edited date, and canon or recent order), with `definition` and `init(definition:)` converting both ways; a `SavedFilter` record keeps the definition as JSON with sorted keys, as organization.py `save_filter` stores it (names unique ignoring case; saving a name again replaces it). Exports carry them as `saved_filters` (the web app's restore checks each with `check_definition`, tests/test_native_export.py) and imports bring them in by ID. A web filter's highlight-only settings (colour, palette) are kept but the Mac list shows notes. `SavedFilterTests`.
