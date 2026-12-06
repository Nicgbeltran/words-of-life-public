# Contributing to Words of Life

Thank you for looking. This is a small project with one owner, who decides what the app does and
what it leaves out; a short note before a large change saves both of us time.

## Where changes go

This repository is the public tree of the author's working repository, made by `scripts/public_tree.py`
(docs/open-source.md). A change that is accepted is applied there and comes back here in the next
sync, so your commit will not appear in this history under its own hash; the sync's message names
what landed.

## Before you send a change

- Build the public edition (README.md, "What you can build") and try the change on the Mac and in
  an iPad simulator. Both matter: the app is used on both.
- Run `python3 scripts/public_tree.py check .`: that every Python file compiles, a short list of
  tests, and that XcodeGen makes the project (the scan it would run first needs a list this public tree
  does not carry, and it says so). The whole suite is
  `python3 -m unittest discover -s tests -p 'test_*.py'`; a few of its tests look for reference
  files you may not have.
- Read AGENTS.md and ARCHITECTURE.md for the rules the code keeps. The ones that matter most:
  everything a person writes, draws or marks is kept in the synced study and never deleted for
  good; new models and fields must be safe for CloudKit; a fix comes with a test that failed
  before it.

## What not to send

- Text of a Bible translation, a commentary or a book that is not free to share. Tests use
  made-up words or the Berean Standard Bible.
- Personal data of any kind: names, notes, device identifiers, account identifiers.
- Your own bundle identifiers or team ID in `native/project.yml`. Keep the placeholders.

## Licence of contributions

By sending a change you agree that it is offered under the MIT licence in LICENSE.
