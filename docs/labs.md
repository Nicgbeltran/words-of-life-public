# Labs: what's on trial, and until when

Settings › Labs holds features to try before they're ordinary ones, off until the author turns them
on (`Labs` in `native/WordsOfLife/Model/AskMyNotes.swift`). A feature left in Labs is inventory:
nobody decides about it and it costs upkeep. So each one has a review date, and
`tests/test_labs.py` fails once the date has passed, which puts the choice in front of the author:
make it an ordinary feature, give it another trial period (a new date and why), or remove it.
The test also fails for a Labs setting the app has that isn't listed here.

The first dates were set to one quarter after each feature arrived, to match the quarterly
keep/merge/hide/remove review docs/team.md then had (a new feature's trial, docs/trials.md, has
taken its place); the author can change them.

| Setting key | Feature | Added | Decision | Review by |
|---|---|---|---|---|
| `labs.askMyNotes` | Ask my notes: a question answered from his own notes by a model on the device | 2026-10-15 | 91 | 2027-01-15 |
| `labs.askModel` | Which model Ask my notes uses on this device | 2026-10-15 | 91 | 2027-01-15 |
