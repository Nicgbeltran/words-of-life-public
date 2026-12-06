# 165. Cross-chapter places, No Passage Yet and weekly feature counts (2026-10-29)

Status: In force; implementation on the schema lane, pending integrator runtime/device validation.
Assigned 165 while merging 0.119.0, before landing.

The author approved W2-04, W2-08 and W2-11 together on 2026-10-29, after N2. This amends 38
(quoted references need explicit attachment), 84 (places may cross chapters), and 112 (weekly
counts, Claude apart, and not-counted distinguished from unused). It adds no writing way or screen.

- **One schema change.** Note, NoteAttachment and Draft gain optional endChapter, endVerse and
  endVerseOffset; encrypted tailQuote and tailContextAfter default empty, tailSourceHashesJSON
  defaults to `[]`. FeatureUse joins StudySchema in the same change.
  Note also gains defaulted stateVersion (0), optional stateChangedAt and defaulted
  stateChangeUID (empty) for ordered Trash/Restore across duplicate records, in this same change.
  Optional stateDeleted records whether that stamp meant Trash or Restore; nil means unknown.
  The schema-copy entry point and N2's backup helper are left unchanged. copyBeforeSchemaChange
  suppresses copy errors without checking its result. N2's merged copyBeforeWritingPieces
  checks each copied file's size and the support folder's files before writing its marker.
- **Old readers.** The original range, offsets, quote and contextAfter remain wholly in the
  first chapter; a continuation stores the rest separately with every chapter's source hash.
  Each reader projects a valid range into its chapter, so both chapters list/draw one note.
  Anchor decodes missing tail keys and omits default tail keys when encoding, preserving N2's
  canonical MarkSnapshot hashes and pre-lane stored JSON. A place's identity includes the tail.
  Attach and restore reserve a first-chapter identity once used, including tombstones, and
  refuse a different tail at that opening: old Restore would revive both. The refusal names
  the first-chapter place and distinguishes the note's own place, a live attachment and a removed
  attachment. Only the removed one points to Removed attachments → Restore. If offline devices independently create a
  collision, reads deterministically show the earliest (createdAt, uid) reserved tail with the
  whole legacy group's ordered state. Remove/Restore updates all known rows of that group;
  full-tail identities and raw rows remain in the archive, including the conflicting variant.
  Resolution is a detached projection, never a write from a view or read. Source refresh protects
  all covered chapters, including places in Trash; Writing into remains active across the continuation.
- **Provenance and quotations.** Cross-chapter addNote accepts a first-chapter provenance draft,
  links it to the revision, then places the note on the full checked anchor. No pending
  cross-chapter proposal is made. Marked quoted spans, blockquotes and Quotation.text's
  attribution offer Attach in Names; unmarked prose is his own. No silent attachment is made.
- **No Passage Yet.** An ordinary note uses `thought:<its own uid>`, book empty, chapter/start/end
  1, empty quote/hash. Your writing's single + Note menu, also on the iPhone Notes tab's first
  screen, offers No Passage Yet and preserves selection anchoring; the Study menu
  offers New Note With No Passage even with a drawing box open. That command queues through
  finishBox, keeping editor/ink on failure. An attachment never rewrites the note or its revisions.
  The No passage yet filter includes it only without live attachments. The archive routes it
  and its filing, review and narrowly scoped drafts to book_study. Bible queries stay NASB95-only.
  Concurrent first saves can create physical Note copies of one uid. Reads resolve them before
  filtering. Ordered Trash/Restore advances the largest known generation and records its intended
  removal state on every known copy. Resolve by generation, change time and change uid first.
  Within that exact stamp, a deletedAt that disagrees with stateDeleted is a later old-build edit
  and wins over unchanged copies, for both Restore and Trash. A newer stamp beats either state;
  remaining ties favor removal, its latest recorded date, then stable metadata. An initial live
  copy stays at zero and loses to removal. Single and bulk
  metadata actions, including filing Undo, update every known copy. The archive carries
  state_version, state_changed_at, state_change_id and state_deleted on every note; missing keys keep legacy
  defaults. Import and verified restore validate and retain them; Python's restore ignores them.
  Export keeps one logical note and every revision; no physical copy is deleted to deduplicate.
- **Usage.** FeatureUse stores fixed featureID, deviceID (Device.id), deviceKind, local ISO-week
  bucket, count, uid and updatedAt, with defaults and no relationships. Its actor owns its own
  context, batches for a minute and flushes on background. A flush never saves/rolls back the
  main context. One writer per device; duplicate uid copies use the largest count; distinct
  devices add. A private marker per device records counting start, excluded from every total
  and exported only as separate metadata. No content or annotation IDs enter the catalog.
  Counts and counting-start metadata do not occupy an otherwise fresh study; verified restore
  merges them by maximum count and earliest start. Side by side is uncounted, distinct from
  Compare translations.
- **Reads and archives.** `wol search --unplaced` extends the existing search command;
  search_notes accepts unplaced. `wol usage [--since 90d]` / feature_use lists every catalog
  feature and all 69 writing ways as counted, unused since counting began, or not counted.
  Since periods include whole intersecting weeks and disclose coverage. Feature rows and start
  metadata round-trip natively and are ignored by the web restore; tails remain extra anchor keys.
- **N2 stays intact.** No tail is added to WritingPiece; no writing blob/version rule changes.
  Ink over a chapter line remains separate pieces per chapter. No op deletes writing for good.

**Known limit while a 0.111 device syncs.** No local guard can stop two disconnected devices
from creating colliding continuations before either receives the other's row. Both raw rows can
exist and arrive separately. Once received, new builds and `wol` coalesce them deterministically;
0.111's first-chapter resolver also shows one, but its Remove/Restore cannot distinguish tails
and may change all matching rows. Different partial deliveries may temporarily show different
state or a different reserved tail. No raw variant or revision is destroyed to reconcile this.

**0.111 Note state changes.** A new-build Trash stamps every known copy with stateDeleted true.
If 0.111 clears deletedAt on one copy without changing the stamp, that disagreement wins over
copies still trashed at the same stamp, even after full sync. The reverse works too: after a
new-build Restore stamps stateDeleted false, 0.111 setting deletedAt wins over copies still live
at that stamp. Export and verified restore retain the intended state and disagreement. A newer
new-build stamp beats both, including an older disagreement delivered afterward.

What remains unknowable: 0.111 records no change ID or time when it clears deletedAt. Opposing
old-build edits on different copies based on the same stamp cannot be ordered chronologically;
an edit returning to that stamp's intended state cannot be distinguished from an unchanged copy.
The chosen rule favors the copy that disagrees. Rows or older archives without state_deleted
have no recorded intent, so they retain the conservative removal tie-break; intent is never
guessed from generation parity. A subsequent new-build Trash/Restore records a new stamp on
every known copy and resolves either ambiguity. No history of individual old-build toggles can
be recovered from those rows, and no words or revisions are discarded.

Proof lives in CrossChapterAnchorsTests, QuotedNoteMentionsTests, AnchorCompatibilityTests,
NoPassageYetTests, SchemaWaveArchiveTests, FeatureUseTests, ClaudeOpsTests, SchemaWaveUITests,
and the Python native-export/search/filter/usage tests and source guards. The pre-lane run at
85c74d5c executed 28 Mac tests: 25 failed for missing behavior, 2 compatibility checks passed,
and the genuine 0.111 store proof skipped pending its fixture. Runtime reruns, iOS/UI builds and
real-device CloudKit confirmation belong to the integrator; build success alone is not that proof.
