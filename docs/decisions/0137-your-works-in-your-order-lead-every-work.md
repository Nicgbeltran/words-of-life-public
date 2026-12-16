# 137. Your works, in your order, lead Every work (2026-10-24)

Status: In force, amended by 263. Area: Look, layout and first use.

Amended 2026-12-07 by decision 263 (lane Commentary templates): several named templates, each ordering
every work (the others too, not the library's order); a drag in Every source; Choose Your Works… is
Templates…; which template shows is each device's choice.

The author asked to see every commentary on what he highlights, ordered his own way "for all time", and
to choose several works rather than all or one. Every work (decision 90) already followed the
selection; lane Commentary order (docs/lanes/commentary-order.md) adds **Your works**: one ordered
list of the commentaries he picks, top first, kept in one synced `CommentaryOrder` record (never
deleted; in the archive as `commentary_order`; Claude's `setCommentaryOrder`). Every work gets the
order **Your order** (his works, then the rest in the library's order), **All works / Your works**
beside its tier chips, **Choose Your Works…** in its order menu (a sheet: his works dragged into order
at the top, the rest below to tick in), and a card's name menu (Move to the Top of Your Order, Add
to / Take Out of Your Works). His works lead wherever recent picks led (By group, At a glance's first
works, the commentary chips); recent picks stand in while he has none. A commentary tab's head has the
study column's "Every work" chip, which turns the tab into Every work's cards.

One list rather than an order of the whole library and a separate pick (the ux-integrator: half the
sheet, one idea). Which of All works / Your works shows is a view setting per device. What would
change it: several named orders, or the commentary menu and Previous/Next Commentary following his
works too (left for later). Tests: EveryWorkTests (Your order, Your works alone, By group, the
template, newest wins, archive), ClaudeOpsTests.testSetCommentaryOrderSetsYourWorks,
EveryWorkUITests.testYourWorksComeFirstAndShowAlone.
