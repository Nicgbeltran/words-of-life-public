#!/usr/bin/env python3
"""Turn docs/public-edition-privacy.md into the public privacy page (docs/testflight.md, step 7).

The page lives in the public repo example/words-of-life-app (GitHub Pages, served from its
docs/ folder) at https://example.github.io/words-of-life-app/privacy/. After changing the
policy, run

    python3 scripts/privacy_page.py ~/10\\ Personal/words-of-life-app/docs/privacy/index.html

then commit and push that repo. It reads only the small Markdown the policy uses: one # title,
## headings, paragraphs, "- " lists, **bold** and `code`.
"""

from __future__ import annotations

import html
import re
import sys
from pathlib import Path

SOURCE = Path(__file__).resolve().parent.parent / "docs" / "public-edition-privacy.md"

STYLE = """
:root { color-scheme: light dark; --ink: #1d1a17; --paper: #fbf8f3; --muted: #6b6259; --accent: #7a2630; }
@media (prefers-color-scheme: dark) { :root { --ink: #ece6dd; --paper: #1b1917; --muted: #a59b90; --accent: #d98a92; } }
* { box-sizing: border-box; }
body { margin: 0; background: var(--paper); color: var(--ink);
  font: 18px/1.6 Charter, "Iowan Old Style", Georgia, serif; }
main { max-width: 40rem; margin: 0 auto; padding: 3rem 1.25rem 4rem; }
h1 { font-size: 2rem; line-height: 1.2; margin: 0 0 1.5rem; }
h2 { font: 600 0.8rem/1.4 -apple-system, "Seravek", "Helvetica Neue", sans-serif;
  letter-spacing: 0.08em; text-transform: uppercase; color: var(--accent); margin: 2.25rem 0 0.5rem; }
p, ul { margin: 0 0 1rem; }
ul { padding-left: 1.25rem; }
li { margin-bottom: 0.5rem; }
code { font: 0.85em ui-monospace, Menlo, monospace; }
a { color: var(--accent); }
footer { margin-top: 3rem; color: var(--muted); font-size: 0.85rem; }
"""


def inline(text: str) -> str:
    out = html.escape(text, quote=False)
    out = re.sub(r"`([^`]+)`", r"<code>\1</code>", out)
    out = re.sub(r"\*\*([^*]+)\*\*", r"<strong>\1</strong>", out)
    out = re.sub(r"\b([\w.+-]+@[\w-]+(?:\.[\w-]+)+)\b", r'<a href="mailto:\1">\1</a>', out)
    return out


def render(markdown: str) -> str:
    title = "Privacy policy"
    body: list[str] = []
    para: list[str] = []
    items: list[str] = []

    def flush() -> None:
        if para:
            body.append(f"<p>{inline(' '.join(para))}</p>")
            para.clear()
        if items:
            body.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
            items.clear()

    for raw in markdown.splitlines():
        line = raw.rstrip()
        if not line.strip():
            flush()
        elif line.startswith("# "):
            flush()
            title = line[2:].strip()
            body.append(f"<h1>{inline(title)}</h1>")
        elif line.startswith("## "):
            flush()
            body.append(f"<h2>{inline(line[3:].strip())}</h2>")
        elif line.startswith("- "):
            if para:
                flush()
            items.append(line[2:].strip())
        elif items and raw.startswith("  "):
            items[-1] += " " + line.strip()
        else:
            para.append(line.strip())
    flush()
    if "CONTACT_EMAIL" in markdown:
        raise SystemExit("the policy still says CONTACT_EMAIL: fill in the contact first")
    return (
        "<!doctype html>\n<html lang=\"en\">\n<head>\n<meta charset=\"utf-8\">\n"
        "<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">\n"
        f"<title>{html.escape(title)}</title>\n<style>{STYLE}</style>\n</head>\n<body>\n<main>\n"
        + "\n".join(body)
        + "\n<footer>Words of Life · <a href=\"../\">About the app</a></footer>\n</main>\n</body>\n</html>\n"
    )


def main(argv: list[str]) -> int:
    if len(argv) != 2:
        print(__doc__)
        return 2
    target = Path(argv[1]).expanduser()
    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(render(SOURCE.read_text(encoding="utf-8")), encoding="utf-8")
    print(f"wrote {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
