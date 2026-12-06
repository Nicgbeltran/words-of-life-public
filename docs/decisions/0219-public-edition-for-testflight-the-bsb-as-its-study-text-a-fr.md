# 219. Public edition for TestFlight: the BSB as its study text, a free library, an app of its own (2026-11-28)

Status: In force. Area: Look, layout and first use.

The author, 2026-11-28: "How can I get other apple users to use this app?", then TestFlight on all
three devices with automatic updates, set as the goal "get it ready for testflight then". Lane
public-edition (docs/lanes/public-edition.md); his steps in docs/testflight.md.

- **Another app, not another mode.** Targets WordsOfLifePublic and WordsOfLifePublicMac (flag
  `PUBLIC_EDITION`): bundle ID `com.example.WordsOfLife.Public`, container
  `iCloud.com.example.WordsOfLife.Public`, links `wordsoflife-public://`, folders "Words of Life
  (Public)", no app groups, the Mac app sandboxed and a stray copy outside its sandbox. So testers'
  studies can never open, sync into or replace his, even with both apps on his iPad or Mac.
- **The study text is one constant, `StudyBible.id`**: NASB95 in his build (every value as before,
  no schema change), the Berean Standard Bible (public domain) in the public one, bundled as chapter
  files (`scripts/bsb_chapters.py`) read at launch without synced chapter records, frozen by
  `shared/public-bible-manifest.txt` so testers' notes keep their words.
- **Only freely licensed reference works ship** (`scripts/public_library.py`: public domain, CC BY,
  CC BY-SA, CC0, each exception by name, following an October licence audit): 120 of 180 library
  sources, 77 of 332 books, 1.86 GB, copied into place at launch.
- **What only makes sense on his Mac is off there**: the vault, Claude's drafts and ops, the Ebenezer
  importer, Ollama, the task tracker, ReferenceSync, timing logs.
- **TestFlight, not ad hoc or a website, for iPad and iPhone**: the only route with automatic updates
  outside the App Store here; the Mac joins through the same record once sandboxed.

Would change: a licence for NASB95 (then it could be offered as a study text), a CCEL or STEM
permission (Spurgeon and the Brethren writers could join), the App Store listing.

Proof: PublicEditionTests, tests/test_public_edition.py (each fails on main), the Mac logic suite and
the Python suite, a fresh iPad simulator run and an unsigned public Mac run that touched nothing of his.
