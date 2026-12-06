# 104. The writing margin, finished (2026-10-16, 0.80.0).

Status: Partly superseded by 114 (one canvas on the page, writing kept as the Pencil lifts). Area: Notes, ink and writing. Amended by 241 (lane side-margins): Study and its 0.85 text are retired, and the margin no longer narrows to 170 or goes by width.

- **Taps and strokes.** A finger's tap on a gloss under the margin's empty lane opens the gloss, while a stroke still writes. A tap recognizer runs beside PencilKit's drawing, finds the gloss through `MarginTapTarget`, and wipes PencilKit's dot. Pencil taps stay ink.
- **Study width:** the text takes the Narrow measure at 0.85 of its size (`PageRoom.textSize`, from the plan).
- **Folded headings** show their first words, read from the ink with Vision on a worker and cached.
- **Typed margin lines on the Mac** (`PageWriting.text`, optional) show on the iPad read-only. They're in the archive, `wol writing`, MCP and the `pageWriting` op.
- **Resize test.** PageWritingUITests resizes the window for real, portrait-first: the lane at 250 → off → 170 → off → 250, with the writing intact.
- **PencilKit 27 follow-up.** Lane C's version of decision 101's fix: `PencilStyles.unmoved` remakes masked strokes, and Duplicate makes masked copies unmoved and then moves them. It's also in Memory's handwriting renderer, with `PencilKitRangesTests` and `PencilKitRangeProbeTests`.
- Lane notes: docs/lanes/laneB-margin-polish.md and laneC-pencilkit-27.md.
