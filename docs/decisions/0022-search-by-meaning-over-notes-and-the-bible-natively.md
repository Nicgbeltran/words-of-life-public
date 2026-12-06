# 22. Search by meaning over notes and the Bible, natively (added 2026-10-05, the fourth native gap).

Status: Partly superseded by 43 ("Mac only" search by meaning). Area: Search and organizing.

`Model/Meaning.swift` follows server/meaning.py: the query embedded with the same instruction, full length for notes and cut to 256 numbers for the Bible's verse vectors, read only from the web app's `meaning.sqlite3` (cached while the file doesn't change). The native study's notes aren't the web app's, so their vectors (`note_text`'s words) are made by Ollama as notes change and kept in `Native/NoteMeaning.json`, never in the shared file. Results show above Search the Bible's matches and above All notes for a phrase (`Views/MeaningViews.swift`), with the web app's closeness floor (0.3). Mac only: iPhone and iPad have no Ollama. `MeaningTests` use a stand-in for Ollama.
