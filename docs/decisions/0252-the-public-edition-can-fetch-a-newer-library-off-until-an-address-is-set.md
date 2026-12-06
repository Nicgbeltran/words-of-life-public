# 252. The public edition can fetch a newer library without a new build; off until an address is set (2026-12-05)

Status: In force. Area: Library and reference data. Lane library-packs (docs/lanes/library-packs.md). Public edition only; off by default.
Tests: LibraryPacksTests; `tests/test_library_packs.py`. Testers: none (off until an address is set).

The author, 2026-12-05: "What needs to be built so this pipeline can be hyper efficient for all future app additions, taking into
account the different sizes of asks like … add book, or journal", then "build it all". A small ask like one more free book
shouldn't cost testers a whole new build and an App Review wait: the public edition carried its library only inside the app.

**Decision.**

- **Packs.** `scripts/public_library.py --packs <dir>` writes one xz pack a library file, named
  `<name>.<first 16 hex of its SHA-256>.xz`, so a file that didn't change keeps its pack and its address; `--packs-check` holds
  a folder to its manifest.
- **The manifest.** `manifest.json`, format 1: `version` (a UTC time like `20261205T183000Z`, so a later build sorts after) and
  per file `name`, `bytes`, `sha256`, `url` (beside the manifest), `pack_bytes`, `pack_sha256`. Every library build also bundles
  `library.json`, so the app knows how new its own library is and which files a newer one changes.
- **Whole or nothing.** Changed files download into `LibraryPacks/incoming/<version>/` and are checked by size and SHA-256 (pack
  and file); unchanged ones are cloned from the library in use. Only when every file is checked does the folder become
  `versions/<version>/` and `current.json` name it. A failed or stopped download changes neither.
- **At the next launch.** A downloaded library is read from the next launch, never swapped under an open database; the app says
  how to open it again on that device.
- **The bundled library is the floor.** A launch reads a download only when it is whole and newer than the bundle; a new build
  with a newer library wins, and the passed-over download is removed at the next check.
- **Only reference files.** Names are `[a-z0-9-]+.sqlite3`; it writes inside the public app's `LibraryPacks/` only, and at launch
  the reference folder through the existing `seedLibrary`. Never the study, backups or anything a person made.
- **Trust.** HTTPS only (`file:` for tests); packs beside the manifest on the same scheme, host and port; a redirect only to
  HTTPS on the same host and port; a manifest over 1 MB refused; a pack larger than its entry stopped as it downloads; expansion
  stops at the listed size; packs never over mobile data, a hotspot or Low Data Mode.
- **The licence check is the bundled library's.** Packs are made from a library that passed `public_library.py`'s check;
  publishing them also needs a look at whether each licence allows offering it as a download.
- **Off by default.** `LIBRARY_PACKS_MANIFEST_URL` is empty in both public targets: no request, nothing written, nothing shown.
  Turning it on is the author's: a host, the address and one build carrying it. A debug copy on a scratch study has none unless
  asked by name. His own build compiles none of it.
- **Data, not code.** It downloads SQLite reference files, never executable code (App Store Review Guideline 2.5.2), and the
  request carries nothing about the reader beyond any HTTPS request's IP address.

**What this gives up.** HTTP range resumes (whole files that arrived wait for a retry of the same version; a half pack starts
over). Taking effect in the running app. Removing from the reference folder a file a newer library leaves out (it lingers,
unread). Automatic or background checks. A host is not chosen here.

What would change it: testers needing a library change without relaunching, or a host that can't serve HTTPS.
