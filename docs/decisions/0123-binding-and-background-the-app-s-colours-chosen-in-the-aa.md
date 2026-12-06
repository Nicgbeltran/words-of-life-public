# 123. Binding and Background: the app's colours chosen in the Aa (lane Binding) (2026-10-19)

Status: In force. Area: Look, layout and first use. Shipped in 0.97.0 (part B1) and 0.97.1 (part B2). Partly supersedes
decision 80's colours; amends decision 62.

The author, 2026-10-19: "Give me some redesigns … to make it much prettier." From a research round and
a canvas of directions he chose direction E,
Gallery's titles and plate with Ribbon & Cloth's ribbons and paper, drawn on 0.93's tiles: "add
oxford blue, oxblood as default and ink and saffron as color coded options to choose from", "put the
binding only in the aa section", "I DO NOT LIKE THE TILES AS THE BACKGROUND … parchment, old,
plain", "parchment. yes for e". Pitch: docs/lanes/binding.md.

**Binding** (Reader options › Binding, only there): Oxblood at first, Oxford blue, Ink and Saffron.
It sets the accent (buttons, the chosen tab's line, "you are here", the app's tint, links drawn in
the accent, the selection's glow), the accent's wash, the Mac and iPad sidebar's plate, and the
page's rubric (the chapter's numeral: the ribbon on a light page, the accent on a dark one, so Ink
and Saffron's numeral is saffron). Each accent is ΔE ≥ 15 (CIE76) from every content colour and from
the other bindings, and ≥ 4.5:1 on the page, each background and its wash (BindingTests).
Decision 80's content grammar (one colour per kind) stays; its green accent and sage rail go, and so
do decision 62's green chapter number and green selection.

**Background** (Reader options › Background, only there): Parchment at first, Old paper, Plain,
Stone: `Theme.window`, behind the tiles and the pages that sit on it. Flat colours in B1; Parchment's
and Old paper's texture comes with B2. The name is Background because "desk" is the study column's
word (glossary).

**The sidebar** on the Mac and iPad is the binding's plate, its rows drawn in the dark scheme so they
read on it; what its rows present (Rename, a tag's introduction, the import review, the sync
popovers) takes the window's scheme back (`windowScheme()`). The iPhone's Browse tab stays on the
background (the author). **Big titles** (`Theme.display`) are New York, the system's serif.

Both choices are this device's view settings (`readingBinding`, `readingBackground` in
`AppModel.viewDefaults`), as Appearance is (decision 62): no study data, nothing synced. `Theme`
keeps its names (`accent`, `accentWash`, `rail`, `window`) as values cached per choice and read
through `LookChoice`, so views redraw when it changes; text AppKit and UIKit lay out once (the
chapter, a book's page) takes the accent when drawn (`Theme.platformAccent`, `platformRubric`) and
is redrawn on a change, never laid out again.

Tests: BindingTests (defaults, kept per device, contrast, ΔE, plates, a locked copy for other
threads), test_native_source › the binding replaced the green. Reviews: ux-integrator rounds 1–2,
Codex rounds 1–2 (land). What would change it: the author wanting the binding to sync across devices
(a study setting, then a data review), or another binding.

Part B2 (0.97.1): ribbon tabs in each tile's strip, the active tile's front tab hanging a swallowtail ribbon in place of the tinted strip (at a scrolling strip's start too); the background's
texture for Parchment and Old paper (a tile drawn once in code, tested for contrast on its extreme pixels and for no seam). Tab marks take their kind's colour, as their ribbons do.
