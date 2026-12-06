# 251. His team, bundle ids, containers, groups and devices are written once, in the identity files (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane identity-file (docs/lanes/identity-file.md). No change to the built
apps, no app version of its own. Tests: `tests/test_identity.py`. Testers: none (the apps are the same apps).

The author, 2026-12-05: he wants three lines from one trunk (his own build, TestFlight, open source), chose the public repo as
the trunk in the end, and said "build it all". The identifiers that make these apps his (the Apple team, the bundle ids, the
two iCloud containers, the app groups, his iPad's and iPhone's device ids) were written out wherever they were needed: 95
places in 42 tracked files. A stranger couldn't build the tree, and the public tree had to rewrite each place.

**Decision.**

- **The build and the tools read one file**, `native/Identity.xcconfig` (ten `WOL_…` lines). `project.yml` and the
  entitlements say `$(WOL_…)`; shell tools source `native/tools/identity.sh`; Python reads `server/identity.py`. Both readers
  fail rather than leave a value empty, so a tool can never uninstall, delete or reset by an empty bundle id.
- **Swift reads constants**, `Model/AppIdentity.swift`, built from one prefix. Never Info.plist at run time: an extension or
  a test can't find a key missing, and the study's container can't resolve to a fallback.
- **A test holds it** (`tests/test_identity.py`): the two files agree, the example file has the same keys, the shell and
  Python readers agree, and none of his ids is written anywhere else in tracked code. The one allow-listed place is the
  nightly speed tour's launchd plist (its file name and `Label`), frozen: it may only shrink.
- **`native/Identity.example.xcconfig`** has the same keys with placeholders and where to get each (docs/identity.md).
- **No value changed.** `native/tools/identity-check.py` proves it and can be rerun: every resolved build setting of all 11
  targets in Debug and Release equal to the base's; the built bundles' Info.plist and signed entitlements equal for the
  signed Mac and iOS device builds; the installed app's entitlements equal to the new signed Mac build's.
- **The real identity file stays tracked for now**, so every checkout, worktree and landing builds his app with no set-up.
  The public tree rewrites its values to placeholders as it exports (decision 250).

**What this gives up.** An id is no longer greppable where it is used (`git grep WOL_` and `AppIdentity` instead). A project
generated before this landing has no identity file behind its entitlements and would sign with empty names: run
`xcodegen generate` again (every tool that builds already does). Not compared: Release signed entitlements, the public iOS
app's signed entitlements and the UI-test runner's (their resolved settings are equal, and `testflight.sh` checks every
public archive's containers at a send).
