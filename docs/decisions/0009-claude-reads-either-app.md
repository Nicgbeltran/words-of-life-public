# 9. Claude reads either app.

Status: In force. Area: Claude and models.

The native Mac app keeps its study as the web app's export in `Native/Archive/study.json` (a second after each change), and `wol` / `wol-mcp` read that through a cached web store (`server/native.py`); since decision 19 that is their default, with `--web` for the web app's store. Drafts go to the Mac app (decision 19).
