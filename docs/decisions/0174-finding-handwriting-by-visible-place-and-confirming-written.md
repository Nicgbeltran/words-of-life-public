# 174. Finding handwriting by visible place and confirming written references (2026-10-30)

Status: Building in lane N6; not landed or released. Area: Notes, ink and writing.

Read a visible surface together with Vision, after N2's visibility rule. A Pencil lift is too small
for recognition: one word can cross many pieces. Store attributed lines and their element ids in
`Handwriting/pieces.sqlite3`, keyed by the visible-element hash and recognizer version. This is
derived per-device data; never sync or archive it. Failed and cancelled reads stay retryable.

Search adds Your handwriting, obeying Where, with All N and On the text / Margins / Rooms / Leaves /
Sermons. Worker queries and previews use Sendable snapshots, through LatestSearch. Any window's
writing and backgrounding pause recognition. Folded headings consume the same index.

An offered reference is never a link until confirmed. Confirm with StudyActions.link(keepNote: true)
so an existing link keeps its note. ReferenceChoice keeps each Not a reference and named take-back
as immutable synced rows. Match answers by normalized reference and overlapping element descendants,
not by OCR line identity. All supporting elements must still show. Books and unplaced sermons offer
no links; multi-chapter endpoints are left out rather than shortened.

Corrections retain drawingUID compatibility and add pieceUID, including reset rows and every earlier
correction. Old moved-page corrections resolve through N3 lineage roots and appear once per page;
an explicit piece correction or reset switches that page to piece-scoped words. Archive corrections
with piece_id and root reference_choices, including unresolved sync pointers and take-backs. Python's
web restore ignores these native-only answers. wol/MCP read the local index read-only, with generation
freshness separate from the archive and explicit unavailable/incomplete states.

Proof: PieceHandwritingIndexTests, HandwritingReferenceTests, HandwritingFindingTests,
ClaudeOpsTests.testPieceCorrectionAndReferenceChoiceOps, StudyExportTests.testExportIsTheWebArchiveFormat,
HandwritingFindingUITests, tests.test_native_source and tests.test_native_export. The driver runs the
Mac suite, native fixture producer, signed iOS build and UI class before landing. No device or sync
acceptance is claimed here. The synthetic first-build benchmark prints N6_FIRST_INDEX.

What would change this: a recognizer that proves better reading and usable line attribution, or N4's
sermon-scroll destination. PencilKit 27 currently supplies no line attribution. The current sermon
result opens the sermon through the existing route; scroll positioning waits on N4.
