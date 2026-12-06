# 254. Olive, a fourth binding from his printed Bible: index tabs, the cover and Source Serif 4 (2026-12-05)

Status: In force. Area: Look, layout and first use. Lane Olive (docs/lanes/olive.md). Shipped in 0.173.0. Tests:
`BindingTests`, `ReadingLookTests`, and in tests/test_native_source.py
`test_what_is_drawn_on_the_band_takes_the_bands_colours` and `test_the_binding_replaced_the_green`.

The author, 2026-12-05, with two photos of his printed Bible (Holman's NASB in olive LeatherTouch): "I really love the
aesthetic of this bible, the app feels a bit 'Claude designed'". Shown a drawn proposal he chose: "olive is the
direction", "spurce serif 4 is nice" (Source Serif 4), "index tabs", and "cover." for what lies behind the tiles. He also asked whether
he could still go back to the designs he has, so none of it replaces anything.

What was decided:

- **Olive is a fourth Binding** in Aa, beside Oxblood, Oxford blue and Ink and Saffron (decision 123). Its accent is
  his Bible's cover darkened (`#35492f`, a pale olive in a dark window), its sidebar plate a deeper olive (`#2f4030`:
  on the cover's own `#455c41` the sidebar's muted rows read at 3.1:1), and its ribbon and chapter numeral are the
  page's ink, as on the printed page, where colour is the binding's alone. Oxblood still gives the app as it was: the
  three older bindings' colours are pinned by `BindingTests`. One thing of theirs changed in a dark window only: the
  count on a tab dragged with others ("+2") is the binding's own text on its accent, where it was white at about 2:1.
- **Olive brings three things the others don't**, each asked of the binding (`BookBinding.indexTabs`, `.cover`), never
  a setting of its own:
  - **Index tabs:** a tab that isn't in front is tinted in its kind's colour with that colour along its top; the
    front one is the page's paper. Fifteen tabs in a strip stay tellable apart (his first worry about the drawing).
  - **The cover:** the plate behind the tab strips and round the Bible's page (`Theme.band`), on the Mac and iPad,
    never the iPhone. Today, the Library, Prayer and Memory keep the Background. What is drawn on the band takes
    `Theme.band*` colours, the same in a light and a dark window; a line between tiles being dragged is pale with a
    dark casing, since it crosses the plate and the Background. Behind the iPad's status bar the Background stays
    (its dark clock can't be read on green).
  - **A stitched edge** on the sidebar's plate (`CoverStitch`).
- **Source Serif 4 is a sixth typeface**, chosen wherever the typeface is (Aa, a book's Aa, View › Typeface,
  Settings › Appearance) and independent of the binding. It isn't on Apple devices, so Adobe's four files (regular,
  italic, bold, bold italic; release 4.005R, SIL Open Font License 1.1) travel in the app with the licence beside them
  and are registered when first asked for (`ReadingFonts`). It has true small capitals. The author approved the download
  ("y1 yes", 2026-12-05).
- **The lane is the look only:** nothing moves, no new place, object, setting or name. Two columns of Scripture and a
  pressed olive branch were drawn and left out (the branch read as clutter on a narrow sidebar).

Still his to decide, about two weeks after Olive is on his devices: whether index tabs become the tabs under every
binding or stay Olive's. Two tab designs kept for good would be one too many; until he says, nothing changes.

What would change it: he tires of the green behind the tiles (the cover goes back to the Background with one line,
`BookBinding.cover`), or he wants the printed page's own face (2K/Denmark's Bible Serif, licensed, not built).

Left as they are, on purpose: the stitching runs behind the sidebar's rows at its foot, and in a dark window a
Notes tab that isn't in front is close to the plate's green, told apart by its top edge and title.

Not seen when it landed: the iPad in a dark window, the iPhone, a tile line or a tab being dragged, and a printed or
exported page in Source Serif 4 (those name the family in CSS and may fall back to Palatino).
