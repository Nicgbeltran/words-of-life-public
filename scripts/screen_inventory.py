"""A contact sheet of every screen the release gate's UI tests saw, for one look at the whole app.

    python3 scripts/screen_inventory.py <gate folder> [--out <folder>]
    python3 scripts/screen_inventory.py                # the newest gate under .local/land/

A gate run (native/tools/release-gate.sh, which land.sh runs) keeps each UI test class's result
bundle in <gate>/results/*.xcresult, and about 50 of the classes attach screenshots as they go
(XCTAttachment). This exports them with `xcrun xcresulttool export attachments` and writes one
HTML page, grouped by test class and test, each picture with its name, the build (release or
hooks) and the simulator. land.sh makes one after every gate that passes, so the sheet stays as
new as main's green build.

Brad Frost's interface inventory is the idea: every screen side by side shows the variants
nobody chose (two "More" menus, three pen pickers). Its pictures hold Scripture from the QA
study, so the sheet stays in the ignored .local/inventory/ (only the newest is kept), never in git or anything published.
The words for each screen and mode are in docs/glossary.md, and every place to write a note is
in docs/objects.md.
"""
import argparse
import html
import json
import os
import re
import shutil
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def main_checkout():
    common = subprocess.run(['git', '-C', str(ROOT), 'rev-parse', '--git-common-dir'], capture_output=True, text=True).stdout.strip()
    path = Path(common)
    return (path if path.is_absolute() else ROOT / path).resolve().parent


def newest_gate():
    gates = sorted((main_checkout() / '.local/land').glob('*/gate/results'), key=lambda p: p.stat().st_mtime)
    return gates[-1].parent if gates else None


def export(bundle, into):
    """[(test identifier, attachment dict, png path)] for one result bundle's pictures."""
    into.mkdir(parents=True, exist_ok=True)
    run = subprocess.run(['xcrun', 'xcresulttool', 'export', 'attachments', '--path', str(bundle), '--output-path', str(into)],
                         capture_output=True, text=True)
    manifest = into / 'manifest.json'
    if run.returncode != 0 or not manifest.is_file():
        raise RuntimeError(f'xcresulttool could not export {bundle.name}: {run.stderr.strip()[:300]}')
    found = []
    for test in json.loads(manifest.read_text()):
        for item in test.get('attachments', []):
            path = into / item.get('exportedFileName', '')
            if path.suffix.lower() in ('.png', '.jpg', '.jpeg', '.heic') and path.is_file():
                found.append((test.get('testIdentifier', '?'), item, path))
    return found


def readable(name):
    """'map opened_0_7B1B….png' → 'map opened'."""
    return re.sub(r'_\d+_[0-9A-F-]{36}\.\w+$', '', name) or name


def build(gate, out):
    """Write out/index.html and out/shots/. Everything it makes or deletes is inside `out`, which
    must be in the main checkout's .local/; the old sheet stays until every export has worked."""
    results = gate / 'results'
    found = sorted(results.glob('*.xcresult'))
    # A bundle without Info.plist was cut off (a run stopped and retried): nothing to export.
    bundles = [b for b in found if (b / 'Info.plist').is_file()]
    skipped = [b.name for b in found if b not in bundles]
    if not bundles:
        sys.exit(f'no result bundles in {results}')
    local = (main_checkout() / '.local').resolve()
    out = out.resolve()
    if out != local and local not in out.parents:
        sys.exit(f'the sheet goes inside {local}, not {out}')
    for owned in ('shots', 'shots.new', 'shots.old', '.export', 'index.html', 'index.html.new'):
        if (out / owned).is_symlink():
            sys.exit(f'{out / owned} is a symlink; not touching it')
    out.mkdir(parents=True, exist_ok=True)
    shots = out / 'shots.new'
    shutil.rmtree(shots, ignore_errors=True)
    shots.mkdir()
    scratch = out / '.export'
    shutil.rmtree(scratch, ignore_errors=True)
    groups = {}
    try:
        for n, bundle in enumerate(bundles):
            kind = bundle.name.split('-', 1)[0]  # release, hooks, handwriting
            for test, item, path in export(bundle, scratch / str(n)):
                cls, _, method = test.partition('/')
                target = shots / f'{len(list(shots.iterdir())):04d}{path.suffix.lower()}'
                shutil.copy2(path, target)
                subprocess.run(['sips', '-Z', '1000', str(target)], capture_output=True)  # a quarter of the size
                groups.setdefault(cls, {}).setdefault(method.rstrip('()'), []).append({
                    'file': f'shots/{target.name}', 'name': readable(item.get('suggestedHumanReadableName', path.name)),
                    'build': kind, 'device': item.get('deviceName', ''), 'failure': bool(item.get('isAssociatedWithFailure')),
                })
    except RuntimeError as error:
        shutil.rmtree(shots, ignore_errors=True)
        sys.exit(f'{error}; the last sheet is unchanged')
    finally:
        shutil.rmtree(scratch, ignore_errors=True)
    commit = (gate / 'commit').read_text().strip()[:7] if (gate / 'commit').is_file() else '?'
    total = sum(len(s) for tests in groups.values() for s in tests.values())
    page = [f'''<!doctype html><html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1"><title>Screen inventory</title>
<style>
:root {{ --bg: #faf8f4; --fg: #22201c; --muted: #6b665d; --card: #fff; --line: #e4dfd5; --bad: #b3261e; }}
@media (prefers-color-scheme: dark) {{ :root {{ --bg: #1b1a18; --fg: #ece8e1; --muted: #a39d92; --card: #262420; --line: #3a3732; --bad: #f2a199; }} }}
body {{ margin: 0; padding: 16px; background: var(--bg); color: var(--fg); font: 15px/1.45 -apple-system, system-ui, sans-serif; }}
h1 {{ font-size: 22px; margin: 0 0 4px; }} h2 {{ font-size: 18px; margin: 28px 0 6px; border-top: 1px solid var(--line); padding-top: 14px; }}
h3 {{ font-size: 14px; color: var(--muted); font-weight: 600; margin: 14px 0 6px; }}
.meta {{ color: var(--muted); }} nav a {{ margin-right: 10px; color: inherit; }}
.row {{ display: flex; flex-wrap: wrap; gap: 10px; }}
figure {{ margin: 0; width: 240px; background: var(--card); border: 1px solid var(--line); border-radius: 8px; overflow: hidden; }}
figure img {{ width: 100%; display: block; background: #000; }} figcaption {{ padding: 6px 8px; font-size: 12px; }}
.bad {{ color: var(--bad); font-weight: 600; }}
</style></head><body>
<h1>Screen inventory</h1>
<p class="meta">{total} pictures from {len(bundles)} result bundles of the gate at {html.escape(commit)} ({html.escape(str(gate))}).
Private: these hold Scripture from the QA study. Names for screens and modes: docs/glossary.md; every place to write a note: docs/objects.md.
{('Left out, cut off before they finished: ' + html.escape(', '.join(skipped)) + '.') if skipped else ''}</p>
<nav>{' '.join(f'<a href="#{html.escape(c)}">{html.escape(c)}</a>' for c in sorted(groups))}</nav>''']
    for cls in sorted(groups):
        page.append(f'<h2 id="{html.escape(cls)}">{html.escape(cls)}</h2>')
        for method, items in sorted(groups[cls].items()):
            page.append(f'<h3>{html.escape(method)}</h3><div class="row">')
            for s in items:
                flag = ' <span class="bad">at a failure</span>' if s['failure'] else ''
                page.append(f'<figure><a href="{s["file"]}"><img loading="lazy" src="{s["file"]}" alt="{html.escape(s["name"])}"></a>'
                            f'<figcaption>{html.escape(s["name"])}{flag}<br><span class="meta">{html.escape(s["build"])} · '
                            f'{html.escape(s["device"])}</span></figcaption></figure>')
            page.append('</div>')
    page.append('</body></html>')
    # Publish: the new page is written beside the old one, then the pictures and the page are
    # swapped in by rename (a rename replaces the entry, never a file a symlink points to).
    (out / 'index.html.new').write_text('\n'.join(page))
    shutil.rmtree(out / 'shots.old', ignore_errors=True)
    had_old = (out / 'shots').exists()
    if had_old:
        (out / 'shots').rename(out / 'shots.old')
    try:
        shots.rename(out / 'shots')
        os.replace(out / 'index.html.new', out / 'index.html')
    except OSError:
        # Put the old generation back whole: its pictures with its page.
        if (out / 'shots').exists() and had_old:
            shutil.rmtree(out / 'shots', ignore_errors=True)
        if had_old:
            (out / 'shots.old').rename(out / 'shots')
        raise
    shutil.rmtree(out / 'shots.old', ignore_errors=True)
    return out / 'index.html', total


def main():
    parser = argparse.ArgumentParser(description=__doc__.split('\n')[0])
    parser.add_argument('gate', nargs='?', help='a gate folder (holding results/); the newest under .local/land/ by default')
    parser.add_argument('--out', help='where the sheet goes, inside .local/ (default .local/inventory/, replaced each time)')
    args = parser.parse_args()
    gate = Path(args.gate) if args.gate else newest_gate()
    if gate is None or not (gate / 'results').is_dir():
        sys.exit('no gate folder with results/ found')
    out = Path(args.out) if args.out else main_checkout() / '.local/inventory'
    page, total = build(gate.resolve(), out)
    print(f'{total} pictures: {page}')


if __name__ == '__main__':
    main()
