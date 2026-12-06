# 242. No system undo over the page while writing on the iPad (2026-12-02)

Status: In force. Area: Notes, ink and writing. Shipped in 0.169.0 (238), with lane side-margins (decision 241). Tests: the source
guard `test_bible_text_turns_off_the_systems_undo_controls` (tests/test_native_source.py).

The author, 2026-12-02: "I also hate the little reversal buttom that shows up when I wirte, it is pointless and clearly
slows down the ipad", and, asked which, a round undo button that floats over the page by itself.

- The Bible's and every book's text view (`ChapterTextView.QuotingTextView`) holds the keyboard from the moment it
  shows, so ⌘K and the menu's keys work without a tap. While it held it, iPadOS put its own undo controls over the
  page: its floating shortcuts bar (↺ ↻) at a Pencil stroke, and its undo pop-up at a three-finger touch (a hand
  resting while the Pencil writes).
- The text view now turns both off: `editingInteractionConfiguration` is `.none` (as the writing canvases,
  `PageCanvas` and `PencilCanvas.QuietCanvas`, already had it),
  and its `inputAssistantItem` has no button groups.
- Undo stays where it was: the pen bar's ↺, the drawing box's ↺ ↻, the page's own three-finger swipes
  (PenGesturesPad) and ⌘Z. The note editors keep iPadOS's bar: they're text he types.

What would change it: a system undo control he wants back, or the floating button still showing (then it comes from
another view holding the keyboard; check `UIResponder.current` while writing).
