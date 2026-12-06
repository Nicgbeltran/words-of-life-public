# 232. Four plainer names: Space to write, This verse's history, Every source on this verse, Following your selection (2026-11-28)

Status: In force. Area: Look, layout and first use. Renames four things decisions 105, 101–102, 119–120 and
the Verse's Story lane named; the older decisions keep their words as written then.
The newcomer audit's S9 (docs/newcomer-audit-2026-11.md › A), approved by the author for the w1-wave merge.
Tests: the glossary's words-not-to-use check (`tests/test_glossary.py` reads each left cell whole).

Four names a newcomer met and couldn't read are changed in what the app shows and in every doc that names
them in UI terms:

| New name | Old name (now a word not to use) |
|---|---|
| **Space to write** | Make room |
| **This verse's history** | This Verse's Story |
| **Every source on this verse** | Every work |
| **Following your selection** | follows the selection |

- Code identifiers and accessibility identifiers keep their old names (`makeRoom`, `VerseStory`,
  `EveryWork`, `followsSelection` and the like), so tests, Claude's ops and saved tabs keep working; the
  glossary's Code column still names them.
- Older decisions and lane pitches keep the words they were written with; docs/glossary.md maps old to new.

What would change it: the author preferring another name for any of the four.
