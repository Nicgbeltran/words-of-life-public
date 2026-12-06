# 113. Prayed is a check beside each request; daily rotation lives on the request (2026-10-17)

Status: In force. Area: Look, layout and first use.

The author asked on 2026-10-17 for the green switch beside each request on the Prayer page to mark
it complete for today, and for "recurring daily" to be a separate control inside the request. The
switch had only chosen rows for Review changes… and Selected export…, and it looked like an on/off
for daily rotation.

**Prayed is a check.** Beside each request (Prayer page, Requests) is a round check: a tap records
Prayed for today's prayer day, and another tap takes it back. Pray for's Prayed pill does the same,
and so do the request's Prayed today and the P key. Taking it back is the existing append-only
cancellation, so nothing is deleted and Restore prayed record still works; checking again restores
it instead of refusing. It starts empty each new prayer day. `StudyActions.setPrayed` counts records
of requests merged into this one as its own, and says so plainly when iCloud has brought a day's
cancellation before the record it cancels.

**Choosing rows is a mode.** Select requests… under the Requests heading brings back the switches
for bulk review and export; Done selecting clears the selection.

**Daily rotation lives on the request.** The rows no longer show Add to daily prayers / Turn off
daily rotation. The request's own page has one switch, Include in daily rotation, the editor's name
for it; note prayers keep Add to daily prayers, which is how they join. Defaults are unchanged.

**Prayer words read their Markdown** (`PrayerWords`): imported Ebenezer pages and Logos copies
brought **bold** days, *italics*, lists, Markdown links and [[wikilinks]] that showed as typed. The
saved words are unchanged; editors still show them as typed.

Lane: prayer-check-today. Tests: PrayerCheckTodayTests (with PrayerSchemaLaneTests,
PrayerScreensTests and PrayerFinalPrayerFixTests around it).
