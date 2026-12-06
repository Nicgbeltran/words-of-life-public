# Native app plan (the task tracker architecture)

Written 2026-10-04 while the author was away for the evening, with the decisions made on his behalf so the work could go ahead without questions. Each decision says why and what would change it.

## Goal

Words of Life as a native app on the Mac, iPhone and 13-inch iPad, built the way the task tracker is: SwiftUI, a SwiftData store mirrored to the CloudKit private database, an XcodeGen `project.yml`, one write layer, append-only history, offline first. Apple Pencil writing on the iPad uses PencilKit and the same stroke format as the web app's drawing box (milestone 9), so drawings move between the two.

## Decisions

Decisions 1 to 110 are in [docs/decisions/](decisions/README.md), one file each (111 files: 36 was used twice),
grouped by area, with their status. A new one gets its number when its lane lands
(`python3 scripts/decisions.py new "<title>"`).

## Phases

1. **This run:** project and models; Scripture import and the reader with exact-word selection (UTF-16 offsets, as on the web); notes with immutable revisions and history; highlights shown and added; notebooks and tags shown; handwriting with PencilKit (iOS) and the Mac canvas; Bible search; web import; tests; run on the Mac and in the iPad simulator.
2. **After the author signs in to Xcode:** CloudKit sync on, then the app on his iPhone and iPad; check the first download and a change going each way on real devices (the simulator never finishes CloudKit's first download).
3. Then: filters and saved filters, study documents and printing, drafts from Claude, backups, and an export Claude can read; the web app retires when the native one does everything the author uses.
