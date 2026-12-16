# 261. A tapped photo has Goodnotes' handles: corners resize, sides crop, Rotate below (2026-12-06)

Status: In force. Area: Notes, ink and writing. Amends 158 (a photo's two side pills) and 173 (crop has a second way: the side handles).

Trial: review by 2027-01-05

The author asked to resize photos on a page the way Goodnotes does, with a picture of Goodnotes' handles
(2026-12-06). Lane photo-handles (docs/lanes/photo-handles.md). Amends 158 (photos on pages) and
173 (photo crop).

- **A tapped photo has Goodnotes' handles.** White squares on the four corners resize it from the
  opposite corner, its shape kept (Option on the Mac: from the centre); a Rotate circle on a stem
  under the bottom edge turns it about its centre, with no snap, as the lasso's Rotate. Words' text
  boxes keep their two pills.
- **The round side handles crop that edge.** Chosen over stretching (Goodnotes' way: it squashes a
  photo, and would need a new key that older builds drop) and over no side handles. A side drag
  writes the same Rectangle crop the Crop Photo sheet writes, so Crop opens it and Reset takes it
  off; dragging out brings the photo back up to its own edge. Side handles show only when Crop
  would work (the picture is on this device, the crop isn't Freehand) and the photo is at least 64
  points across and down on screen.
- **What he lost:** dragging a photo's left or right pill made the whole photo smaller or bigger; a
  corner does that now.
- The nearest handle to the touch wins; the Object Menu's bar keeps clear of Rotate; each drag is one
  undo step. The Crop Photo sheet and the lasso's Resize stay as the second ways.

What would change it: if `photo.cropEdge` shows he rarely crops from a side by the review date, or
he asks for stretching.

Tests: PhotoHandlesTests (handles, corners, side crops, limits, a turned photo, Rotate, the archive
line); PagePhotosTests (the box keeps its shape, now through a corner); test_drawings
`test_photo_handles`.
