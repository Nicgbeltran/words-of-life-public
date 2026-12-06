# Obsidian prayer import contract (lane 6 → lane 5)

`scripts/import_prayer.py` reads an explicitly supplied vault, never the study. All
examples below are made up. These are the exact JSON shapes generated for
`change_study` / `wol ops`; lane 5 implements their validation and mutations through
`StudyActions`. Do not widen `server/vault.py`'s collections.

## Review and run

```sh
python3 scripts/import_prayer.py --vault /path/to/vault --dry-run --out .local/prayer-import
# Fill names.json's kind (person/self/topic), optional personUID/personName,
# requestPathAliases, and dates.json's choice fields locally.
python3 scripts/import_prayer.py --vault /path/to/vault --out .local/prayer-import
python3 scripts/import_prayer.py --vault /path/to/vault --out .local/prayer-import --apply
```

`--names` and `--dates` can select review files outside the output directory.
An unresolved date has `choice: null`; choose an exact ISO day, an English weekday
for `pray_on`, or `""` to explicitly omit it. Choices are bound to the raw value:
changing the source invalidates an old correction. All names require a choice.
Person UIDs are optional for a person not yet linked; keep their reviewed name.
Names are candidates extracted from the title prefix, never verified identities.
Use separate name entries with disjoint `paths` when one prefix has different meanings.
Decisions for absent files are retained for future reruns; they create no records.

`names.json` has this shape:

```json
{
  "version": 1,
  "names": [
    {"name": "Ari", "paths": ["Prayer/Requests/Ari- recovery.md"],
     "kind": "person", "personUID": "person-fixture-ari", "personName": "Ariana"},
    {"name": "Me-", "paths": ["Prayer/Requests/Me- patience.md"],
     "kind": "self", "personUID": null, "personName": null}
  ],
  "requestPathAliases": {
    "Prayer/Requests/Ari- recovery.md": "Prayer/Requests/Ari- health.md"
  }
}
```

Aliases map **current or historical path → original identity path**, including `.md`.
For a rename, map the new path to the old path. Historical journal titles resolve
through both paths. Alias chains are allowed; cycles, traversal, paths outside the
two request roots, and two existing files claiming one UID are rejected. Duplicate
basenames in different folders remain separate; explicit journal folders take
precedence. There is no substring person matching or silent duplicate merge.

`dates.json` has `version: 1` and `dates: [...]`; each entry is
`{sourcePath, field, raw, choice}`. Repeated identical date keys collapse to one;
conflicting or impossible dates require review. No timestamp is inferred.

### Accepted journal prayer blocks

A bare `verse` or `hand` line means `mode: verse` or `mode: hand`.
Mode words are case-insensitive and may have surrounding whitespace. They may
appear alone or alongside other keys. Matching repeated mode declarations are
accepted; conflicting declarations require review. A verse block yields no hand;
a bare hand block preserves an empty hand without dealing one retrospectively.
An unknown bare word is a parse error, never a hand item.

```prayer
verse
```

```prayer
hand
folder: Prayer/Requests
hand:
- Avery
- Me- See people the way Christ does
  - Blake- open up to people, heal what's broken within
- Give me the heart to love how you love
```

Dash items are accepted at any indentation, including none, while a `hand:`
list is active. Blank lines and comments leave the list active; another key or
bare mode ends it. A dash item without an active list is an error. Bracketed
lists (`hand: ["Avery", "Me- patience"]`) and repeated `hand:` lists still work.
The full item remains its historical label, including everything after a name
and dash. Labels resolve only to an exact request title/path or reviewed path
alias, never by matching a name substring.

`names.json` reviews request **files**: a file titled `Blake- courage.md` has
name candidate `Blake`, and `Me- patience.md` has candidate `Me-`. Its full title
and request body remain separate from its reviewed subject. The current review
model cannot create a request or name decision from a hand-only item. An item
with no matching source request stays verbatim with a null `prayerUID`; it is
listed under unresolved historical hand entries and does not block application.

Malformed prayer blocks are skipped individually while other blocks and files
continue scanning. `report.md` lists each skipped block under **Needs review**
with its vault-relative file path, 1-based prayer block number, 1-based line
inside the block (excluding the opening fence), and reason. An unclosed fence
is reported at the next line where its closing fence was expected. Diagnostics
never echo the rejected line or block text. The JSON summary's
`counts.unresolvedBlocks` counts these skipped blocks.

A review-only `--dry-run` still writes review files and exits successfully.
Generation or either `--apply` mode (`--apply` or `--dry-run --apply`) reports
`needs-review` and exits 1 while a block is unresolved. No runnable batches or
`wol` calls are produced; stale generated batches are removed. Correct or remove
the malformed source block explicitly and rerun to clear it; there is no
ignore-errors switch. Unsafe source symlinks and invalid review/receipt files
remain fatal rather than being skipped.

## Identity, provenance and revisions

The fixed namespace is `words-of-life/prayer-import/v1`. A source UID is
`obsidian-` + SHA-256(UTF-8(namespace + NUL + normalized vault-relative path)).
Source paths, fragment keys, labels, names and UID references are normalized to
Unicode NFC before hashing, comparison, deduplication or emission. Composed and
decomposed forms of the same path or label have one identity; changing only
composition on rerun creates no records, receipts or revisions. Case remains
distinct. Both namespace and path in the UID hash are NFC. Updates and hands use
a parent source UID as the namespace and a structural key as the path:
`update/YYYY-MM-DD/0001` (assigned
ordinal within that day) or `hand/YYYY-MM-DD`. Events use the model's canonical
`prayed/<prayer-or-person-uid>/<day>` UID; their source fragment remains
`last_prayed/YYYY-MM-DD`. Request `dealKey` is the original identity path's stem, without
`.md`, so a reviewed rename preserves rotation order.

An update's assigned ordinal is permanent, not its current position in the file.
On rerun the importer matches each locally accepted update hash against the day's
current writing using that update's assigned UID. Prepending or reordering leaves
accepted identities unchanged. New occurrences get ordinals above every accepted
ordinal for that day; identical occurrences retain distinct assigned IDs. If an
accepted occurrence cannot be matched (edited or removed), **all** updates for
that request/day are held for reconciliation, including new writing. Nothing
from that day is emitted into application batches.

The held entry in `revisions.json` is `{sourcePath, fragmentKey: "updates/<day>",
recordUID: <request-uid>, reason: "reconcile-day-updates", on, previousItems,
updates: [{on, text}, ...]}`. `previousItems` contains the accepted source/hash/UID
metadata in assigned-key order. There are no runnable `ops` or newly assigned
child IDs in this entry. Reconciliation must retain each accepted ID for its own
occurrence and explicitly review edits/removals before assigning IDs to new
occurrences. The script has no automatic reconciliation switch. If receipts are
lost, native hash validation must refuse conflicting structural identities;
recover accepted provenance before reconciling, rather than bypassing the refusal.

Every import op carries `source: {sourcePath, fragmentKey, contentHash}`. The hash
is SHA-256 of NFC-normalized canonical JSON of that op **without source**, sorted
keys, compact separators, UTF-8 with Unicode unescaped. NFC applies to the whole
serialized payload for hashing, so composition-only changes inside verbatim
fence text also replay unchanged. Stored source writing and fence text keep their
original characters and line endings; hashing does not rewrite them. It includes
reviewed identity/date choices. Request fragment is `request`; children use their structural key.
Hands hash only prayer-fence data, never journal prose or the `prayed::` field.

Every mutation (`importPrayer`, `importPrayerUpdate`, `importPrayerEvent`,
`importPrayerHand`) must save its `PrayerImportItem` **in the same ModelContext
save as its records and imported revision**. The import item retains the accepted
source path, structural fragment, content hash, record UID and, for requests,
the exact imported `PrayerRevision.uid` as `lastImportedRevisionUID` (null for
non-revision children). There is no durable state in which a successful mutation
exists without its accepted provenance. A failed save rolls back both records
and provenance and cannot report `did`. The check pass creates neither.

Each import op is immediately followed by `recordImportItem`, an idempotent
repair/verification op, not the operation that first makes provenance durable.
The app must check existing `PrayerImportItem`s by record UID as well as source
path/fragment (renames retain the UID), even when the output directory has no
receipts. Repeating the same hash skips; a removed record stays removed.
When a previously imported request changes, use the import item's
`lastImportedRevisionUID` as the revision base, **never the current WoL head**.
Preserve WoL edits as another head; do not overwrite the mutable body or answer
before the revision is reviewed. Changed immutable child records must be offered
for review or refused, never silently replaced.

Locally confirmed hashes skip on rerun. Changed confirmed fragments are written
to `revisions.json` as `{sourcePath, fragmentKey, recordUID, previousHash,
contentHash, ops}` candidates, excluded from application batches. Review those
locally and use the app's revision handling; the importer has no automatic
accept-all switch. Source deletions never emit deletes or resurrect records.

## Exact operations

Nullable days are null when missing or explicitly omitted. `prayOn` is an exact
ISO day, canonical English weekday (e.g. `Monday`), or null. Category is
`family|church|world|personal`; priority `high|normal|low`; status
`active|resting|answered`; subject kind `person|self|topic`.

```json
{
  "op": "importPrayer",
  "uid": "obsidian-<request-sha256>",
  "label": "Ari- recovery",
  "body": "Help with recovery.",
  "category": "church",
  "priority": "normal",
  "prayOn": null,
  "created": "2026-07-01",
  "status": "active",
  "answeredOn": null,
  "answer": "",
  "isMonument": false,
  "dealKey": "Ari- recovery",
  "subject": {"kind": "person", "personUID": "person-fixture-ari", "personName": "Ariana"},
  "source": {"sourcePath": "Prayer/Requests/Ari- recovery.md", "fragmentKey": "request", "contentHash": "<sha256>"}
}
```

A monument forces `status: answered`, even without `answeredOn`, and keeps its
paragraphs in `body`; missing priority/category default to `normal`/`personal`.
The answer story stays in `answer` verbatim, including its dated marker. A
frontmatter answer day conflicting with that marker requires review.

```json
{
  "op": "importPrayerUpdate",
  "uid": "obsidian-<child-sha256>",
  "prayerUID": "obsidian-<request-sha256>",
  "on": "2026-07-02",
  "text": "A made-up development.",
  "source": {"sourcePath": "Prayer/Requests/Ari- recovery.md", "fragmentKey": "update/2026-07-02/0001", "contentHash": "<sha256>"}
}
```

```json
{
  "op": "importPrayerEvent",
  "uid": "prayed/obsidian-<request-sha256>/2026-07-03",
  "prayerUID": "obsidian-<request-sha256>",
  "on": "2026-07-03",
  "evidence": "imported",
  "source": {"sourcePath": "Prayer/Requests/Ari- recovery.md", "fragmentKey": "last_prayed/2026-07-03", "contentHash": "<sha256>"}
}
```

This event represents **only** valid `last_prayed`, never a hand, update or answer.
Imported and tapped events share `prayed/<uid>/<day>`. The app still groups
physical duplicates logically by prayerUID/day; tapped evidence wins. Retain the
`last_prayed/<day>` fragment in `PrayerImportItem`, never as the event UID.

```json
{
  "op": "importPrayerHand",
  "uid": "obsidian-<child-sha256>",
  "on": "2026-07-04",
  "candidateUID": "0/imported/obsidian-<same-child-sha256>",
  "sourceKind": "imported",
  "algorithmVersion": 1,
  "entries": [
    {"prayerUID": "obsidian-<request-sha256>", "label": "Ari- recovery"},
    {"prayerUID": null, "label": "Unknown historical title"}
  ],
  "rawEntries": [
    {"prayerUID": "obsidian-<request-sha256>", "label": "Ari- recovery",
     "sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "list": 1,
     "position": 1, "folder": "Prayer/Requests"},
    {"prayerUID": null, "label": "Unknown historical title",
     "sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "list": 1,
     "position": 2, "folder": "Prayer/Requests"}
  ],
  "blocks": [
    {"sourcePath": "Journals/2026/2026-07-04.md", "block": 1,
     "text": "mode: hand\nfolder: Prayer/Requests\nhand:\n  - Ari- recovery\n  - Unknown historical title\n"}
  ],
  "source": {"sourcePath": "Journals/2026/2026-07-04.md", "fragmentKey": "hand/2026-07-04", "contentHash": "<sha256>"}
}
```

`entries` deduplicates by NFC resolved UID (or NFC unresolved label), retaining first
occurrence. `rawEntries` keeps **every** occurrence, including duplicate hand
keys, order, explicit folder, source and fence number; `blocks` keeps raw prayer
hand fences, including empty ones. Never keep general journal prose. One hand per
day aggregates hand fences in path/fence/list order; verse fences are excluded.
An empty hand has `entries: []` and `rawEntries: []`; `blocks` still contains
each original fence, including a zero-length `text` for a blank fence. Never deal
a hand retrospectively.
The imported candidate UID sorts before the dealer's UUID candidates: the
reviewed Obsidian hand remains official on cut-over day if WoL already dealt.
Previously recorded prayed events remain, including those outside this hand.

### Hand storage and archive mapping (lanes 2 and 5)

Lane 2 adds exactly `PrayerHand.provenanceJSON`, a String with default `"{}"`
and `@Attribute(.allowsCloudEncryption)`. The native runner maps each reviewed
`entries` row's `label` to `title` in the ordered `entriesJSON` list, using the
same `{prayerUID, title}` snapshots as the dealer. Native presentation and
CLI/MCP reads also accept older saved `{prayerUID, label}` rows. Import ops,
payload hashes and raw provenance keep their original `label` contract.
The runner stores the following JSON object, serialized as a
String, in `provenanceJSON`:

```json
{
  "version": 1,
  "rawEntries": [
    {"prayerUID": null, "label": "Unknown historical title",
     "sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "list": 1,
     "position": 1, "folder": "Prayer/Requests"}
  ],
  "blocks": [
    {"sourcePath": "Journals/2026/2026-07-04.md", "block": 1,
     "text": "mode: hand\nhand:\n  - Unknown historical title\n"}
  ]
}
```

These are copies of the mutation's `rawEntries` and `blocks` arrays with NFC
identities (paths, folders, labels and UID references); preserve array order,
duplicate occurrences, null UIDs and verbatim fence text including line endings.
Native validation compares NFC values too, including source/fence references and
the first-occurrence display entries. Canonically equivalent labels cannot appear
twice in display entries, and equivalent source paths cannot name two copies of
the same numbered fence. A composition-only source repair skips instead of adding
an alias receipt; actual renames retain their original and renamed receipts.
`version` is the integer 1. Raw entries have exactly `prayerUID` (String or null),
`label`, `sourcePath`, `folder` (Strings), and `block`, `list`, `position` (positive
integers, 1-based). Blocks have exactly `sourcePath`, `text` (Strings) and `block`
(positive integer). No journal text outside the prayer hand fences is stored.
The import's `source` belongs to the atomic `PrayerImportItem`, not this object.

For one completely blank hand fence the object is exactly:

```json
{"version": 1, "rawEntries": [], "blocks": [{"sourcePath": "Journals/2026/2026-07-04.md", "block": 1, "text": ""}]}
```

An explicit `hand: []` keeps that actual fence text in `blocks[0].text` instead.
Multiple empty fences remain multiple blocks. `"{}"` means no import provenance
(a dealt hand or an older archive), not an imported empty hand.

In the native archive and daily backup, the hand row at
`prayer_study.hands[]` has `entries_json` and **`provenance_json`**, both JSON
Strings mapping directly to the model's `entriesJSON` and `provenanceJSON`.
Export copies these Strings without flattening, pruning or rebuilding them.
Restore reads `provenance_json` back verbatim, with `"{}"` when absent in an older
archive; validate supported version/array/field types before accepting supplied
provenance. Restoring must retain duplicates and empty fences even though the
display entries are deduplicated. Lane 2's native round-trip regression must
cover both a repeated/unresolved hand and an empty hand. This Python lane tests
the generated payload and simulated destination, not native archive code.

```json
{
  "op": "recordImportItem",
  "sourcePath": "Prayer/Requests/Ari- recovery.md",
  "fragmentKey": "request",
  "contentHash": "<sha256>",
  "recordUID": "obsidian-<request-sha256>"
}
```

The app fills `lastImportedRevisionUID` in the mutation's atomic save from that
imported revision, never from a later WoL edit. An already identical tracker
returns `skip` without changing its hash or revision base. A repair may fill
missing provenance only from a verified accepted import/revision carrying the
matching source hash; record identity or its current mutable text/head alone
cannot prove acceptance. Reject a tracker with a different/unaccepted hash.
Do not record a refused revision as imported or advance the imported base to a
WoL edit. Therefore mutation saved → tracker failed → local receipts lost → WoL
edit remains recoverable: the durable import item still has the original accepted
hash/base; unchanged replay skips, and changed import is reviewed from that base.

## Batches and receipts

Files contain `{"ops": [...], "assumeUIDs": [<uid>, ...]}`, at most 500 ops;
`assumeUIDs` is optional and not counted as ops. All requests precede updates,
events and hands; each mutation/tracker pair stays together in a batch.
`--apply` first checks each pending batch using
`scripts/wol ops <file> --json --dry-run --author the author --model local-import
--request "Import Obsidian prayer, batch N"`, then applies without `--dry-run`.
`--dry-run --apply` checks reviewed batches only and records no confirmations.
For every batch after the first, generation fills `assumeUIDs` with the sorted,
unique UIDs of mutation records in earlier generated batches. It contains no
UIDs from the current/later batches or held revision candidates. The first batch
omits it. Lane 5 must preserve this top-level field through `server.ops.write`
and the `wol ops` transport rather than dropping it when extracting `ops`.

The array contains nonempty UID Strings and is honoured **only when the file is
check-only (`dryRun: true`)**. Seed the fresh check plan's known UIDs with these
assumptions, then validate dependencies normally, including records planned
earlier within the current file. No placeholder models, import items, revisions,
receipts or other study writes result from an assumption. This allows batch 2 to
check a child of a parent that batch 1 only checked. It is not proof of an
accepted import hash and cannot authorize `recordImportItem`.

For a real apply (`dryRun: false`), ignore `assumeUIDs` in **both its preflight
check and its execution**; all dependencies must be actual saved records or
records planned/made earlier in that same file. A missing earlier batch therefore
refuses safely. The import script checks/applies in order and stops after any
incomplete report, so later assumptions never excuse an earlier failure.

Reports must have a result for every op with its 1-based `index`, matching `op`,
and `status`. Checks require `would|skip`, `dry_run: true`, no problems. Applies
require `did|skip`, `ran: true`, `dry_run: false`, no problems. A zero exit code,
`status: done`, missing outcomes, or a waiting report is insufficient.
On a stopped apply, save only the verified contiguous successful prefix to
`receipts.json`, then stop. A rerun excludes those exact operation fingerprints,
even when a mutation ran but its tracker did not. Confirmed mutation hashes also
remain known before their tracker succeeds: changed writing is still a revision
candidate after that partial failure. Reports are saved under
`receipts/`; keep the entire output directory private and outside the vault/Git.
The app's import records are the final backstop if receipts are lost.

No full import transaction is promised: already confirmed operations stay saved.

## Reviewed changed-source acceptance (WI roadmap)

[WI’s current adapter contract](wi-contract.md) supersedes the earlier statement
that the importer has no complete reconciliation action. Normal replay remains
immutable. Selected request/update/hand candidates use `acceptPrayerImport`;
body revisions require the exact accepted imported base, preserve local heads,
and append versioned receipts. Metadata acceptance needs its observed review
token. Local `update-review.json` maps every earlier occurrence explicitly,
including entirely removed days, before new ordinals can be assigned. The Mac
guide performs this review; there is no automatic accept-all. Old accepted hashes
remain valid replay evidence without becoming the latest imported base.
