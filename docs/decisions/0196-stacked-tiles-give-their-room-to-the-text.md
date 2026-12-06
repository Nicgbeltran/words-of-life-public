# 196. Stacked tiles give their room to the text (2026-11-09)

Status: In force. Area: Look, layout and first use. Amends 93 (the condensed head), 118 (tiles) and 184 (the sermon box in a tab).
Lane tiles-slim (docs/lanes/tiles-slim.md). Shipped in 0.154.0. Tests: TilesSlimUITests (in the gate), StripRoomTests.

The author, 2026-11-09, on the iPad in top and bottom tiles: "the room for text is super small, there is so much room given to these
buttons". With a verse selected the top tile gave Scripture 76 of 423 points; writing a sermon below, 206 of controls sat over 222 of paper. He
reviewed the design boards and said "Build both".

- **A rule, not a mode.** A tile offered under 560 points of page (`Tiles.slimPage`) lays out slim: `Tiles.slim`, a pure function of the
  frames TilesView gives, passed down as `\.tileSlim`, never measured by the page. With the keyboard up the frames are the room at rest, so
  typing in a field doesn't redraw the tile.
- **The iPad's strips** are drawn 38 tall while any tile showing is slim, one height per window; a tab keeps its 44-point touch.
- **The Bible's head** is one 40-point row, with the chapter map inline. **Back to writing** is the head's Sermon button while a sermon is
  going, and the sermon's name and passages are in its menu (the sermon bar's row is folded in).
- **The selection bar** is one 46-point row, every tool and colour on it. **Every work** uses its compact head.
- **The sermon box** puts the name, the passage field and chips, the sections and the head's buttons on one 42-point row from 1,280 points
  wide; narrower, it keeps today's rows, because at less the row can't hold Done and Page only inside the window.
- **Nothing is dropped.** The lane's list says where each control went. Wider or taller tiles draw as before.

What would change it: a tile that needs a control further than one tap away while writing, or a real iPad where 38-point strips are hard to hit.
