# 173. Crop a photo on the page, Rectangle or Freehand (2026-11-01)

Status: In force. Area: Notes, ink and writing. Lane: docs/lanes/photo-crop.md. Shipped in
0.127.0. Amends decision 158 for crop only (page-photos' no-go "No photo editing (crop,
filters, markup inside the photo)" keeps filters and markup out). Amended by 261: a side handle crops that edge too.

The author, 2026-10-31, with a screenshot of GoodNotes' Freehand Crop Tool: "make it the case that I
can crop, just like the goodnotes functionality for the images I add".

- **Crop** is the Object Menu's verb for one photo chosen alone, unlocked, whose picture is on this
  device: after Resize on a lasso selection, in Colour's place on a tapped photo (with Cut,
  Duplicate and Delete), and in More after Take Screenshot. Colour is gone for photos alone (it
  changed an invisible text colour).
- **Crop Photo** is a sheet in the app's pattern: Cancel and **Crop** in the toolbar (Escape,
  Return; swiping it down is Cancel), the whole photo, **Rectangle | Freehand**, and **Reset**
  whenever the shape isn't the whole photo. Rectangle is a frame with corner handles (drag a
  corner, drag inside to move); Freehand is a loop drawn round what to keep, closed on lifting
  (a finger always draws here). Each kind keeps its shape while the sheet is open; a re-crop opens
  on the kind used last. Crop greys out when there's nothing it can apply.
- **The photo never changes.** The box keeps the outline of what shows (`DrawingData.Text.crop`: x,
  y pairs, 0 to 1 over the whole photo, each to 4 decimals; four corners in order for a Rectangle,
  five or more points for a Freehand loop), and draws the photo clipped to it by the non-zero rule,
  as the sheet dims it. Crop again shows the whole photo with the shape. No new picture is kept.
- **The box** becomes what's kept, where it showed on the page (a turned box turns about its new
  centre), at least 40 units wide, at most the page's width and 6000 units tall (it grows or
  shrinks about its centre, shape kept); a crop no box can hold is refused. Applied only to the
  box the sheet opened on, as it was then; one step to undo; on N3's history it replaces the
  uncropped box (`SelectionAction.replacesWriting`).
- **Checks**, the same in Swift (`PhotoCrop.isValid`) and Python (`is_crop`, worked in whole
  ten-thousandths so the two never round apart): a crop only on a photo, 4 to 500 points, on the
  photo, at least 2% across and down, round at least 0.04% of it. The archive writes `crop` after
  `photo`, byte for byte with `check_drawing`.
- **No `change_study` op**: none moves, resizes or styles a photo box; Claude doesn't edit boxes.
- **Every device should run this release before cropping**: an older build draws a cropped box as
  the whole photo fitted into it and drops the crop when it saves that page (photo and box stay).

Tests: PhotoCropTests (17), `test_drawings.py` test_photo_crop, `test_native_export.py`
test_cropped_photos_in_drawings_and_leaves_restore (the fixture carries both kinds, on a drawing
and on an N3 leaf). Checked by hand on the iPad simulator (Rectangle end to end), again after merging N3 and N4.
