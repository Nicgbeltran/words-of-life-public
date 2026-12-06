# 223. A front door asks what he's here to do; button names start on; days read, not a streak (2026-11-28)

Status: In force. Area: Look, layout and first use. Amends 53 (a newcomer's first run: the Try one verse offer tip is retired) and 144 (the card at a chapter's end gains the iPhone's pills on today's reading).
Lane w1-frontdoor (docs/lanes/w1-frontdoor.md). Wave 1 of the newcomer audit (docs/newcomer-audit-2026-11.md), built as eleven lanes at once and merged on branch claude/w1-wave (.local/w1/CROSS-LANE.md settled the overlaps).
Tests: FrontDoorTests, FirstUseTests, TodayHeadingTests, DailyTests, KeyWordGlossTests; FirstUseUITests; `test_daily.py`.

Answers the newcomer audit's S1, S2, S5, S6 and § 5.1 (F1, F3, F4, F8, F9).

On first launch (a study with no notes) and from Today's top, "What are you here to do?" offers six roles: Read today, Take sermon notes, Study a passage, Prepare a sermon or lesson, Study a topic or doctrine, Understand a whole book. Each sets a starting point (the phone's tab on the iPhone) and offers its guided study by built-in ID above the chapter; nothing is written until Start, and a study not in this version says so and writes nothing. At the merge the roles open the pages built beside them: Take sermon notes through `beginSermonNotes()`, Prepare a sermon or lesson to Sermon preparation and Group lessons, Study a topic or doctrine to the Doctrine page and topic studies, Understand a whole book to Book Overview.

Today shows at most one full-size offer at its top (`TodayOfferSlot`: After Sunday's sermon first, then the front door for a newcomer, then the reading plan offer) and otherwise one quiet line to the front door. The Try one verse offer tip is retired; the walk stays under Help and the front door's foot.

Button names are on by themselves while a study has fewer than 10 notes, then off for good with one line saying how to bring them back; an established study keeps its setting. Every empty page says why in one sentence and offers its first action. A chapter's first commentary gloss names its work in full, every gloss's tip and VoiceOver say it's a commentary, and a newcomer is told copper is a commentary and green his own.

Today counts days read (this month, in all), never a streak, in the app and in `wol reading`; the ⋯ menu's Listen says it reads the World English Bible; on the iPhone, Today's reading opens the day's chapter, whose end offers Mark Read · + Note · Respond in prayer… (the chapter-note pill takes the column's one name, + Note, decision 224).
