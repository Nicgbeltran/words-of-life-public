# 187. Pray for: ten for others, four for you, and Show all requests (2026-11-05)

Status: In force. Area: Prayer. Amends 113 (daily rotation) and 146 (the Pray for card). Tests:
PrayerDealerTests.

The author, 2026-11-05: "a page that will show me initially 10 prayers for different people, all
unanswered that are randomized daily so that I always get a good fresh enough batch", then
"remake the daily pray for section to be this randomized 10 for other people and then make 4 for
me too in there. Then make it so I can see all my prayers if I want".

- **One request per person.** Each request's subject gives the dealer a person key
  (`PrayerDealer.personKey`: "person/<uid>", "self", or "" for a topic). `PrayerDealer.deal` skips
  a request whose person a pin or an earlier pick already has, so a hand never holds two requests
  for Corin; a person card counts as its person. Topics with no person are never held back. A short
  hand is preferred to a repeated person. Within a person, the slot goes to their least recently
  prayed request, so their requests take turns.
- **Ten for others, then four for you.** `PrayerDealer.dealDaily` deals the others (everything but
  "self") with the settings' size, then `PrayerDealer.forMe` (4) of his own requests. Both parts
  keep the old order: never prayed or least recently prayed first, then priority, then the day's
  hash, so the batch is shuffled afresh each day and what wasn't prayed yesterday comes first.
  Answered, resting, removed and out-of-rotation requests stay out, as before. The settings'
  size (`quota`) now reads "For others: N requests, one per person, then 4 for you"; the author's was
  set from 100 to 10 with a `prayerSettings` op once this was installed.
- **The card.** Pray for shows "For others" then "For you" (headings only when both are there).
  Below, **Show all requests (N more)** opens every other open request (`Prayers.Hand.restRows`:
  others first, then his own, by title) with the same row and Prayed check; it is remembered per
  window. It reads; it adds nothing to the day's saved selection, and a Prayed tick there is the
  same prayer record as anywhere else.
- Today's selection is still saved once a day and stays the same all day (D6); the change shows on
  the next day dealt. The reminder forecast deals with the same `dealDaily`.

No model, op or schema change. Retires: the single undivided list of today's requests, and the
100-a-day setting that showed every request at once.
