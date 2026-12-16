# 263. Commentary templates: several orders of every work, dragged where he reads (2026-12-07)

Status: In force. Area: Look, layout and first use. Amends 137 (Your works, in your order).

Trial: review by 2027-01-06 (and a row in docs/trials.md)

The author, on Every source on John 12:18 (2026-12-07): "Let me drag + drop in your order + have templates in
there so I can make templates that USE ALL my commentaries in order I like and then when I read a verse, it
will merely show those that actually have notes on the verse". Lane Commentary templates
(docs/lanes/commentary-templates.md).

- **Every work has a place.** A template is Your works (ticked, top first), then every other work in his
  order (`others` in `CommentaryOrder.templateJSON`, written only when not empty, so an untouched template's
  JSON is unchanged); works new to the library follow in its order. Every source still shows only the works
  with a note on the verses, now in the template's order. Reset Other Works to the Library's Order undoes the
  others' order.
- **Drag in Every source.** A line or a card's name drops onto another work (Mac: drag; iPad: hold and drag).
  Only that one move changes his order, and the Order becomes the template's. While the template has placed
  nothing, the works on the verse first take the order showing, so the first drag keeps what he sees. Across
  the Your works heading (under Your order or By group) a drop ticks or unticks the work; the sheet's one list
  with a divider does the same. The drag is its own type (`<bundle id>.every-work-item`, declared in each app's
  Info.plist), never text, so a note never takes it and a tab dropped on Every source still reaches the pane.
  No drag in At a glance or the rail.
- **Several named templates.** Each is its own `CommentaryOrder` record (no new model or attribute). Your
  order (uid `mine`) stays first and can be renamed, never removed. The ⇅ menu lists them by name above By
  group / Oldest first / Shortest first; with more than one, its button names the template showing.
  **Templates…** is the one name at every way in (Every source's menu, Verse by verse's chip, which is now a
  menu of the templates). The sheet's menu picks, makes (New starts as a copy of the template showing; no
  Duplicate), renames, removes and restores; a name is asked in a small sheet, never an alert's text field.
- **Which template shows is each device's choice** (`AppModel.commentaryTemplate`, in
  `AppModel.viewDefaults`, as the Order is). Every source, At a glance's first works, the commentary chips and
  Verse by verse read it.
- **One resolver, removal one way.** Per uid the newest record wins (ties: the removed one, then the larger
  JSON). A template is removed when any record of it is (never Your order), so a removal beats an edit kept in
  another record, an older copy or an older archive. (An edit of the same record crossing a removal over
  CloudKit may bring the template back, if CloudKit keeps the whole later record: it fails safe.) Writes never make a record for a removed or unknown uid; only New and Your
  order's first write insert; Restore is the only way back. A device showing a removed one falls back to Your
  order.
- **Claude's ops**: `setCommentaryOrder` takes `template` (no template: Your order; a removed name makes a new
  one; a name matching two is refused) and `others` (left out: kept); new `renameCommentaryTemplate`,
  `removeCommentaryTemplate`, `restoreCommentaryTemplate`. The archive's `commentary_order` carries `others` and
  removals per uid; a row without `others` keeps the others here.

Chosen over a drag only under the template's order (the ux-integrator's suggestion): he asked to drag where
he reads, which is By group today, and the one-move rule keeps the rest of his order. What would change it: a
template chosen by book, hiding a work inside a template, or the counters `everywork.drag` and
`everywork.template` showing he rarely uses them by the review. Tests: EveryWorkTests
(testYourOrderPutsTheOtherWorksInHisOrderToo, testADropKeepsWhatHeSeesWithTheOneMove,
testTicksMoveWorksBetweenTheTwoLists, testATemplateWrittenBeforeOthersReadsTheSame,
testSeveralTemplatesEachKeepTheirOwnOrder, testTemplatesGoInTheArchiveAndComeBackRemovedOnesStayingRemoved,
testADropUnderByGroupCrossesYourWorksToo), ClaudeOpsTests (testCommentaryTemplateOps,
testCommentaryTemplateOpsNeverMakeATemplateNamedAfterAnIDOrTwice, testADropLandsInTheTemplateShowing),
EveryWorkUITests (testYourWorksComeFirstAndShowAlone with a template made and removed in the sheet,
testWorkDraggedInEverySourceKeepsItsPlace), tests/test_native_export.py
(test_commentary_templates_ride_in_the_native_fixture_and_web_restore_takes_it).
