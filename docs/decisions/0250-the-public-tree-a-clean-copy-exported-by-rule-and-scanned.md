# 250. The public tree: a clean copy of the repository, made by rule, scanned, and published only on his yes (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane public-tree (docs/lanes/public-tree.md). Tools only, no app version. Tests: `tests/test_public_tree.py`. Testers: none (tools only).

The author, 2026-12-05: he wants three lines of the app: his own version, an open-source one, and TestFlight. He chose the public
repository as the trunk in the end, reached by first publishing a clean copy with fresh history, under the MIT licence; then
"build it all". The audit of that day found no real secret in the tree or its history, but his names, identifiers, private links
and quoted words of Bibles that are not free to share all through it, and nothing to make a copy without them.

**Decision.**

- **The public tree is made from git, by rule.** `scripts/public_tree.py build` takes the tracked files of one commit (never the
  working folder) and leaves out what the rules name: the agent setup, lane pitches and release records, plans written around his
  prayer notes, the retired browser UI, jobs tied to his Mac, the tests of what is left out, and the tests that quote NASB95. Each
  is his own, or tests something the copy doesn't have, or carries text that is not free to share.
- **What stays is rewritten, not hidden.** His name, task manager, bundle prefix, username, email, home folder, church and private
  links become placeholders; the team and device ids are emptied, except in `native/Identity.xcconfig`, where they become the
  example file's placeholders so every key keeps a value its readers need.
- **Every tree is scanned before it goes anywhere.** The scan fails on a forbidden pattern, a left-out file, an 8-word run of a
  restricted Bible, or a sampled 12-word run of a restricted library work, and prints the file, line and rule, never the words.
  It can't see inside a compressed stream or a quote under 8 words; a run a public-domain Bible shares is not counted.
- **Binaries by allow list.** Each binary file the tree may carry is named by exact path after being looked at; any other is
  refused. A binary is scanned as single bytes and as UTF-16 both ways round.
- **Publish is one squashed commit, pushed only when asked.** `publish` always builds, scans and checks, refuses on any finding,
  and makes one commit (`Sync from main <commit>: <subject>`) in a clone of the public repository, however many landings came
  between. It pushes only with `--push`, and `--push` is given only on his yes for that publish. A publish that fails the scan
  is fixed by a rule in the rules files, never by a weaker scan.
- **Two rules files, both under `scripts/`.** `scripts/public_tree_rules.json` holds what gives nothing away; the names,
  identifiers and forbidden patterns are in `scripts/public_tree_private.json`, which is tracked here, always left out of the
  copy, and required by the scan. Neither is in `shared/`, which the apps are built from.
- **Only the copy gains a licence.** `build` writes the MIT `LICENSE`, a `NOTICE` of the third-party pieces the public edition
  uses, `CONTRIBUTING.md` and a public head on the README into the public tree; his repository is unchanged.
- **The whole-tree scan runs at publish and on demand** (`WOL_PUBLIC_TREE=1 python3 -m unittest tests.test_public_tree`, about
  30 s), not at every landing, until the public repository is the trunk.

**What this gives up.** A landing can put a private string into the tree and nothing says so until the next publish or an
on-demand scan. The public history starts fresh, so the public repository doesn't show how anything came to be; the private
history stays his record. Images are scanned for strings, not looked at by eye. The rewrite rules are a second description of
what is private, to keep up by hand until the flip retires them.
