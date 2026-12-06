# 42. Vault pictures on every device (added 2026-10-06).

Status: In force. Area: Library and reference data.

iPhone and iPad have no vault, so an embedded picture said "The canvas is in the vault on the Mac". `server/vault.py` (format 5) copies each picture a document embeds (`![[x.png]]`, resolved as the apps resolve it) into an `images` table through `image()`'s checks (the study folders only, 25 MB each, 150 MB in all; 37 pictures, 2.9 MB today); `VaultData.image` reads it, and `VaultBlockView` shows it (the Mac still prefers the vault's own file), a tap opening it to pinch-zoom on iOS. The web app rebuilds `vault.sqlite3` at its next start for the new format. `test_vault`, `VaultDataTests.testEmbeddedPictures`.
