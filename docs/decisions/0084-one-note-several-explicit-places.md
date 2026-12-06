# 84. One note, several explicit places (2026-10-13, 0.70.0).

Status: In force. Area: Notes, ink and writing.

The author wanted to attach an existing note while reading another passage or book, without repeating
its words or handwritten page. `NoteAttachment` holds a note UID and a resource-qualified place,
with encrypted quoted words, before/after context and place label, source hash/offsets, creation
date and a removal tombstone. It uses the same CloudKit-safe defaults and UID references as the rest of the study;
notes and immutable revisions retain their original anchors. Attach, detach and restore go through
`StudyActions` and History. Exact anchor identity includes the source hash, quote, offsets and
before/after context; distinct words in the same verse or paragraph stay independent. Duplicate
places from sync are resolved before live/removed filtering. Initial copies have state generation
zero; each remove or restore advances the highest known generation. Timestamp, removal on an
exact timestamp tie, and stable change/row IDs order concurrent changes. Legacy tombstones count
as generation one. A late initial copy cannot undo a removal, and an older removal cannot undo a
later restore, even if its device's creation clock is ahead. Raw state remains in the archive.
Book relocation keeps the full context; a vanished quote stays unresolved with no paragraph marker.
These are the four P1 review fixes to 5964109 (2026-10-13), covered by
`NoteAttachmentsReviewTests`, `ClaudeOpsNoteAttachmentsTests` and `tests/test_note_attachments.py`.

A revision-keyed lookup fetches attachments and notes once, indexes by note and resource/page,
and joins them with original anchors and named passages. The chapter's pen, margin, notes column,
All notes passage search, book page notes, sermon page and chapter counts use the join. A book
note attached to Scripture is found only through a NASB95 attachment; commentary coordinates do
not masquerade as Bible verses. The book page list deduplicates notes, while its individual
paragraphs keep every attached place. Related notes omit notes already shown on the editor's place.
Daily review retains one card per note.

**Attach a note here** offers recent notes, search and notes from the previous passage. Saved
notes have **Also on** chips, **Attach to…** and recoverable removed places. These shared SwiftUI
views add no content-measured layout decisions and leave the drawing controller and unsaved
editor words untouched. Archive `note_attachments`, additive import and verified fresh restore
keep live and removed records by ID. `wol attachments`, MCP `note_attachments`, passage search
and `get_note` expose the places; ops `attach`, `detach`, `restoreAttachment` use one dispatch hook.
Mac app/test-target builds and Python checks belong to the lane; XCTest execution, populated iPad
Release layouts, Pencil, real sync and installation belong to the integrator.
