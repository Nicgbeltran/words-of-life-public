# Open source: how the public tree is made

Words of Life is going open source under the MIT licence (decided 2026-12-05). In the end the
public repository is the trunk, and what is the author's own is a small private overlay on top of
it. Until that flip, work still lands in the private repository, and the public one holds the
**public tree**: a copy of one of its commits, without what is private, with fresh history. This
page says how the public tree is made and what it must never carry. The lane is `public-tree`
(decision 250). The TestFlight app is the **public edition**, a different thing.

## The four rules

1. **One switch.** The code has one thing that tells the author's build from everyone else's: the
   `PUBLIC_EDITION` build setting, read through `StudyBible.isPublicEdition` and `PublicEdition`.
   Nothing asks whose Mac it is, what a folder is called or who is signed in. The tree has one
   switch too: `scripts/public_tree_rules.json` says what the public tree leaves out and what it rewrites, and
   nothing else decides it.
2. **Private stays outside.** What is one person's own (names, account and device identifiers,
   links to private pages, his notes and plans, the text of Bibles and books that are not free to
   share) is not in the public tree at all. It is left out or replaced when the public tree is made,
   never kept there as a file that is ignored or switched off.
3. **Public builds alone.** The public tree compiles, passes its tests and makes its Xcode project
   with nothing from the private side: no file outside the tree, no account, no reference data
   that is not fetched by a script in the tree.
4. **Fresh history.** The private repository's history never reaches the public one. A commit
   is made there only when someone runs `publish`: one new commit, `Sync from main <commit>:
   <subject>`, written by the public tree's own author line, however many landings came between.

## How the public tree is made

`scripts/public_tree.py` does four things, each a command:

| Command | What it does |
|---|---|
| `build <out-dir> [--ref HEAD]` | Takes git's tracked files at the commit (never the working folder), drops what `leave_out` names, applies the `rewrite` rules, refuses any binary file `binary_allow` doesn't name, and adds `LICENSE`, `NOTICE` (the third-party pieces and their terms), `CONTRIBUTING.md`, a public head on `README.md` and `PUBLIC_TREE.json` (the commit it came from). Prints and can save a report: files in, left out by which rule, rewritten by which rule. |
| `scan <dir>` | Fails, naming the file, the line and the rule but never the words, when the tree holds a forbidden pattern, a file a `leave_out` rule names, a binary file `binary_allow` doesn't name, an 8-word run of a restricted Bible, or a sampled 12-word run of a restricted library work. A binary is read as single bytes and as UTF-16 (both byte orders); what is inside a compressed stream is not read, which is why each binary is looked at and listed by path. |
| `check <dir> [--build]` | The scan, then rule 3: every Python file compiles, the tests in `check_tests` pass, and `xcodegen generate` makes the project. `--build` also compiles the two public apps unsigned. |
| `publish --remote <url or path> [--push]` | Always builds from `origin/main`, scans and checks, and refuses on any finding. Only when all of it is clean does it add the tree as one commit to a clone of the public repository. It pushes that commit only with `--push`; without it nothing leaves the Mac and the clone's folder is printed. Pushing reaches other people, so `--push` is given only on the author's yes for that publish. |

The rules are in two files. `scripts/public_tree_rules.json` holds everything that gives nothing away:
the folders left out and why, a few rewrites, the sources of restricted text and the tests `check`
runs. The rules that would themselves give something away (the names and identifiers to replace,
and the list of patterns the scan forbids) are in a second file that `private_rules` names. That
file is tracked in the private repository and is always left out of the public tree; the scan
refuses a tree that holds it, and refuses to run without it. Both files are under `scripts/`, not
`shared/`: `shared/` is what the apps are built from.
It names the team and the devices (`%WOL_TEAM_ID%`, `%WOL_DEVICE_IPAD%`, `%WOL_DEVICE_IPHONE%`) and the loader fills
them from `native/Identity.xcconfig`: they are written once, there (docs/identity.md).

**What is replaced.** The author's name becomes "the author"; his task manager "the task
tracker"; the bundle prefix `com.example`; the Apple team ID and device identifiers are emptied,
except in `native/Identity.xcconfig` (once the identity-file lane lands), where they become the
example file's placeholders so every key keeps a value its readers can find; home folders become `~`; links to private pages are dropped. A rewrite keeps to whole words, so a
word that only contains a name is left alone.

**What is left out.** The agent setup, the lane pitches and release records, plans written around
private notes, the retired browser UI, jobs tied to one Mac, the few tests that read files the
public tree leaves out, and the tests that assert the real words of a Bible that is not free to share. The
author's build studies in that Bible, so those tests stay in the private repository until they are
rewritten against the free one.

**Restricted text.** The scan reads the restricted Bibles and library works on the machine it runs
on, read-only, and keeps only hashes of their word runs (never the words) in
`~/Library/Caches/words-of-life-public-tree`. A run that a public-domain Bible or a free work also
holds word for word is not counted. Which library works are restricted is decided in one place,
`scripts/public_library.py`. When a source is not on the machine the scan says `not checked:
<source>` and exits 2, unless `--allow-unchecked` is given. A run that is plainly somebody else's
older words is let through only by an entry in `allow` that names the file and says why.

**When the whole tree is scanned.** `publish` always builds the public tree and scans it, and
refuses on any finding. A publish that fails the scan is fixed by a rule in the rules files (add
the file to a `leave_out` rule, add a rewrite, or, for a binary that was looked at, add it to
`binary_allow`), never by a weaker scan. Until the public repository is the trunk, the whole-tree
scan runs at publish and on demand, not at every landing (it takes about 30 seconds):
`WOL_PUBLIC_TREE=1 python3 -m unittest tests.test_public_tree`. The landing's suite runs only the
same file's tests on made-up repositories.

## The library

The free library (decision 267) is public beside the code: GitHub refuses a file over 100 MB in a
repository, so it is attached to a **release** of the public one, and `scripts/fetch_library.py`
downloads it, checked against `scripts/public_library_release.json`. What may go in, and why each
other work stays out, is `scripts/public_library.py`; what later editors added to old books is cut by
`scripts/public_book_edits.py`; [docs/library.md](library.md) lists what is in.
Anyone may copy these files, so a permission given to the author alone is never enough.

To publish a newer one (only on the author's yes, like any publish):

1. `python3 scripts/public_library.py`, then `--packs <dir>` and `--works docs/library.md`.
2. `python3 scripts/fetch_library.py --pin <dir> --repository 1485786311`, and land the pin and the list.
3. `python3 scripts/public_tree.py publish --remote <url> --push`.
4. `gh release create <the pin's tag> <dir>/*.xz docs/library.md` on the public repository. Keep old
   releases: an older commit's pin names its own.

## What the flip needs later

The public tree is the first step. Before the public repository can be the trunk:

- **Identity in one settings file.** The bundle prefix, team ID and iCloud containers move out of
  `native/project.yml`, the entitlements and the Swift that names them into one file a person
  fills in (lane identity-file, `native/Identity.xcconfig`). Then the identity rewrites go away.
- **No rewrites left.** Each rewrite rule is a place where the private tree still says something
  the public one may not. The flip is ready when the rules that remain are only `leave_out`.
- **The left-out tests.** The tests that quote a restricted Bible are rewritten against the free
  one, or move to the overlay.
- **The overlay.** A private repository that holds only what is the author's own (his settings
  file, his reference text, his release and device tools, his process records) and applies on top
  of a public checkout.
- **Landing and the gate on the public repository.** `land.sh` and the release gate run from a
  public checkout with the overlay; the scan runs there before a push, since after the flip there
  is no copy step to catch a mistake.
- **A scan other people can run.** Today the scan needs the restricted text on the machine. A
  contributor has none of it, so a public check needs another way to hold the hashes.
- **History.** The private repository is kept as it is, as the record of everything before the
  flip. It is never pushed and never rewritten.
