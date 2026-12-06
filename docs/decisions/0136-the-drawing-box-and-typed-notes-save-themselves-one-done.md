# 136. The drawing box and typed notes save themselves, and the box has one button, Done (2026-10-24)

Status: In force; amended by 138 (Done is in the head on a sermon's page too: the foot went). Area: Notes, ink and writing. Lane: docs/lanes/s2-writing-room.md (step 2).
Shipped in 0.107.0. Amends 52 (the box's saving: "nothing saves to the study on a timer", Save and
close, Cancel, the Save chip).

The author, 2026-10-23, after writing a sermon's notes on the iPad: "is a good fix to auto-save
sermons/all notes so then I just close it when I want but not save it?"

- **The page saves itself into its note.** `AutosaveClock`: two minutes after writing pauses, at
  most ten minutes into steady writing, never within ten minutes of the last save, so a sermon
  makes about six revisions an hour, not one per stroke. Each is `AppModel.keepDrawing` as Save
  was (a new drawing and an immutable revision, the box left open on it). The app going to the
  background saves at once (inside a background task, after the recovery copy); closing the
  window or quitting with the box open writes the recovery copy. The recovery copy's own clock
  (decision 52) is unchanged and covers what's written between saves.
- **What it never saves by itself.** A draft from Claude or a note with versions to choose between
  (they wait for their own Accept or choice, as before; another device's version arriving stops
  the box's saves, `noticeOtherVersions`); a blank page; a page while a lasso move is held (it
  waits for the put-down). A save that runs late checks it still belongs (the same request, the
  box still open). After a failure it waits until ⌘S or Done works; the status says so.
- **Checks before writing.** The title, the note (there, not in Trash), the sermon and the body's
  length are checked before the drawing is saved (`checkDrawingSave`), so a refused save leaves no
  drawing that no note names.
- **One button, Done.** It saves the page into its note and closes; it reads Close when nothing's
  new and Put in note while the note waits for its own Accept or choice. A saved page emptied by
  the eraser asks whether to take it out of the note (a draft's only takes the link out of the
  words; a note that held only the page goes to Trash, recoverable) or keep it as last saved. A
  save that fails offers Save as a New Note (the page's questions and prayers go with it), and
  nothing is lost or deleted. Gone: the Save chip, Save and close, Cancel. ⌘S still saves at once;
  what Cancel did is Discard Changes Since… in the save status's popover.
- **Typed notes save themselves.** The editor saves after 30 seconds without typing, when it
  closes (×, back to the sermon), when another note opens in it (where it used to ask "Save or
  discard first") and when the app goes to the background, keeping the words and the title as
  typed while typing. A failure shows "Not saved: …" and the editor stays on the note. Save note
  stays (⌘↩, a study workflow's answer). Revisions stay immutable and a save names the revision it
  edits, so an edit from another device meanwhile is a second version to choose, as before.
