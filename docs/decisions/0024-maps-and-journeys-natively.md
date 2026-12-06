# 24. Maps and journeys, natively (added 2026-10-05, the sixth native gap).

Status: In force. Area: Library and reference data.

`Model/Atlas.swift` ports server/atlas.py's `view` (clipping rings and lines to the map's box and simplifying for its size) and src/Atlas.tsx's framing, projection and labelling, reading `geo` and `routes` from `library.sqlite3`; `AtlasTests` use the Python test's cases. Where each journey is told stays in Python's hand-made table, now also written as `route_refs` when the library is built, so the Mac app reads it rather than keeping a copy. `Views/AtlasViews.swift` draws a map in a SwiftUI `Canvas` in the web map's colours (light and dark), with a tap target over each place; it shows under a chapter's people and places, on a place's page, and as a journey's page in the library sheet (`OpenLibrary.Page.journey`). Places along a journey come from `people.sqlite3` (`ReferenceData.places(in:)`, the web app's `in_box`).
