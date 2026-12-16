# 260. FASTER Scale Statistics: figures from the journal's check-ins (2026-12-06)

Status: In force. Area: Notes, ink and writing. Lane faster-stats (docs/lanes/faster-stats.md). Tests: `FasterStatsTests`,
`FasterCheckInsTests`, `JournalUITests`, `FasterStatsSourceTests` in tests/test_native_source.py.

Trial: review by 2027-01-05 (a row in docs/trials.md).

The author, 2026-12-05: "Make it so I can click them, and then those symptoms will show up underneath it, and also
categorize it, because you can see in my Obsidian how I was making a dashboard. I want you to make that same dashboard
in a different area for the FASTR scale, so then let me just click the symptoms." The first half is tap to add (decision
247, amended). This is the second.

- **A page of its own, FASTER Scale Statistics**, on his edition only and only while the behaviours' file is on the
  device: a tab on the Mac and the iPad (one per window), pushed from the Journal page on the iPhone. One way in, a
  plain row on the Journal page; no sidebar row, menu item or Today card. Last 30, 90 or 180 days; In this period;
  Behaviours by stage; Stage over time; Most frequent behaviours; Recent check-ins, as his Obsidian note had them.
- **What a day counts** (the author, "Y2 your pick"): a day's behaviours are the plain text boxes under each printed stage
  on its first page, by the Stage dropdown's own rule, so the page and the figures can't disagree. A day with at least
  one is a check-in, at the furthest stage holding one. A journal day with nothing under a stage is no check-in, never
  Restoration (his note counted an empty day as stage 1; here an untouched page claims nothing). Handwriting isn't
  read. Reflection focus, reached out and lied stay out for now ("Y3 your pick").
- **No read of the pieces on the main actor.** The pieces had no index, so every read walked the table; the reader
  (`FasterCheckIns`) reads on a worker with a context that only reads, one walk at a time, a refused read never kept as
  "no check-ins", and each device keeps its figures in its caches (never the study, an archive or iCloud).

What would change it: a stage he wants counted from his handwriting (a reader of the ink, not of text boxes); a period
other than 30, 90 and 180 days; the pieces' index (lane journal-speed), after which the reader could read on the main
actor again.
