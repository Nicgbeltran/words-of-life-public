# Whose build this is: the identity files

Some names in this project say which app it is rather than what it does: the Apple team that signs
it, the bundle ids, the iCloud containers the study syncs through, the app groups, the devices it
is installed on. They are the author's. Since lane identity-file (docs/lanes/identity-file.md) each is
written in one place, so a build of your own changes two short files and nothing else.

## The two files

| File | For | Holds |
|---|---|---|
| `native/Identity.xcconfig` | the build and the tools | `WOL_TEAM_ID`, `WOL_BUNDLE_PREFIX`, `WOL_BUNDLE_ID`, `WOL_BUNDLE_ID_PUBLIC`, `WOL_ICLOUD_CONTAINER`, `WOL_ICLOUD_CONTAINER_PUBLIC`, `WOL_APP_GROUP`, `WOL_SLOTS_APP_GROUP`, `WOL_DEVICE_IPAD`, `WOL_DEVICE_IPHONE` |
| `native/WordsOfLife/Model/AppIdentity.swift` | the code | the same prefix, bundle ids, containers and groups as constants, and every id the code builds from them (the log's subsystem, the debug copies' preferences suite, the pasteboard types, the Spotlight domain, the notification prefix, the caches folder, the timing queue) |

Everything else reads them:

- **`native/project.yml`** gives both configurations the file (`configFiles`) and writes
  `$(WOL_…)` wherever an id goes: `DEVELOPMENT_TEAM`, every target's `PRODUCT_BUNDLE_IDENTIFIER`,
  the iCloud containers and app groups in each target's entitlements. So the `.entitlements` files
  XcodeGen writes hold `$(WOL_ICLOUD_CONTAINER)` and the like; Xcode fills them in when it signs.
- **Shell tools** source `native/tools/identity.sh` (`. "$NATIVE/tools/identity.sh" || exit 1`) and
  use `$WOL_BUNDLE_ID`, `$WOL_TEAM_ID`, `$WOL_DEVICE_IPAD`… It is plain bash, and it fails rather
  than leave a name empty.
- **Python tools** `from server import identity` (`identity.BUNDLE_ID`, `identity.TEAM_ID`,
  `identity.ICLOUD_DRIVE_FOLDER`…); `python3 server/identity.py` prints every value.
- **Swift** uses `AppIdentity.…`. The widgets, the share extensions and the UI tests compile the
  file too (their `sources` in `project.yml` list it).

`AppIdentity.swift` is plain constants, not read from Info.plist at run time, so a value can't be
missing in an extension or a test. That is why there are two files and not one;
`tests/test_identity.py` reads both and fails when they disagree.

## A build of your own

1. Copy `native/Identity.example.xcconfig` over `native/Identity.xcconfig` and fill it in: your
   team id, a reverse-DNS prefix you own, an app group of your own in place of the task tracker's,
   your devices. The comments say where each comes from.
2. In `native/WordsOfLife/Model/AppIdentity.swift`, set `bundlePrefix` to the same prefix and
   `slotsAppGroup` to the same group.
3. `python3 -m unittest tests.test_identity` (the two files agree, nothing else names an id), then
   `cd native && xcodegen generate` and build.

One thing still carries his name outside the two files:
`native/tools/com.example.wol-speed-nightly.plist`, the nightly speed tour's launchd job. A
property list can't read a variable, and the paths inside it are his Mac's. A fork has no use for it.

For now the real `Identity.xcconfig` stays tracked: every checkout, worktree and landing builds
the author's app with no set-up. The public copy of the tree (lane public-tree) rewrites it as it
exports, value by value: the team id and the device ids become the example file's placeholders, and
the bundle prefix and the the task tracker group are rewritten the same way here and in `AppIdentity.swift`, so
the two still agree in the copy. It doesn't swap in the example file: the example's the task tracker group
wouldn't match what the rewrite gives `AppIdentity.swift`.

## Changing a value is changing the app

A different bundle id installs a second app beside the first. A different iCloud container starts
with an empty study, and the one on his devices stops receiving changes. A different team can't
sign for his containers at all. So a change to how these files are written or read is checked
against what Xcode resolves, with `native/tools/identity-check.py` (it builds nothing and runs no app):

```
# before the change (the commit you start from)
cd native && xcodegen generate && python3 tools/identity-check.py capture build/identity-baseline
# after it
xcodegen generate && python3 tools/identity-check.py capture build/identity-after
python3 tools/identity-check.py compare build/identity-baseline build/identity-after
# after building the changed tree into a derived data folder of its own
python3 tools/identity-check.py products build/identity-baseline build/<derived data>
python3 tools/identity-check.py signed ~/Applications/"Words of Life.app" "build/<derived data>/Build/Products/Debug/Words of Life.app"
```

- **capture** keeps every resolved build setting of every target in both configurations
  (`xcodebuild -showBuildSettings -json`), and each target's entitlements file and Info.plist as
  XcodeGen wrote them.
- **compare** wants every setting equal (only settings named `WOL_…` may be new), and every
  entitlements and Info.plist file equal once its `$(…)` names are filled in from that target's
  own resolved settings.
- **products** reads what Xcode wrote into real builds: each bundle's processed Info.plist and its
  processed entitlements (the `.xcent` beside the build's intermediates, and
  `codesign -d --entitlements` for a signed bundle). They must equal the baseline's literal values,
  hold no unfilled `$(`, and what signing adds must name the baseline's team and bundle id.
- **signed** compares two signed copies of the app, the installed one and a fresh build, bundle by
  bundle, as `codesign` reads them back.

What stays that way: `tests/test_identity.py` fails when one of the owner's ids (the team, the
prefix, a device) is written in tracked code under `native/`, `scripts/`, `server/`, `shared/` or
`tests/` outside the two files (Markdown apart), with a frozen allow-list of one file.
The public tree's private rules (`scripts/public_tree_private.json`) name the team and the devices as
`%WOL_TEAM_ID%`, `%WOL_DEVICE_IPAD%` and `%WOL_DEVICE_IPHONE%`; `scripts/public_tree.py` fills them from the
identity file when it loads the rules.
