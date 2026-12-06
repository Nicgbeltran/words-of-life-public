# 21. Your Obsidian writing, natively (added 2026-10-05, the third native gap).

Status: In force. Area: Library and reference data.

The rules for what a vault document becomes (its note text, notebook, the passages it cites and the one it goes on) stay in Python: server/vault.py's build now writes them into `vault.sqlite3`'s `imports` table (format 3) with `vault_import.import_rows`, the web app's own `planned` and `note_body`, using the web study's NASB95 for the passages' words. The Mac app reads that table (`VaultData.importItems`), knows what is already in by the footer each note ends with (`VaultImport.broughtIn`, as `brought_in` does), and makes each note through `StudyActions.newNote` on whole verses of its own library, filed with `notebook(named:)` and tagged Obsidian (`VaultImportTests`; tests/test_vault_daily.py checks the table matches the web import). A database built before format 3 has no table and the sheet says so; the web app rebuilds it when it next starts.
