"""Changes from Claude to the Mac app's study (docs/claude-ops.md).

An ops file goes to Native/Ops (written whole under a hidden name, then renamed, as drafts are);
the Mac app checks every op against the study, runs them through its own actions (History, sync,
the archive) only if all are sound, and writes Native/Ops/Reports/<id>.json. This waits for that
report, opening the installed app in the background if it isn't running. The checking is the
app's (ClaudeOps.swift); this side only makes sure the file is well formed.
"""
import json
import os
import subprocess
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from server.store import DEFAULT_HOME

OPS = Path(os.environ.get('WORDS_OF_LIFE_NATIVE_OPS', DEFAULT_HOME / 'Native/Ops'))
# The installed app, never a build elsewhere (Xcode registers every build it makes as a handler).
APP = Path(os.environ.get('WORDS_OF_LIFE_APP', Path.home() / 'Applications/Words of Life.app'))
MOST = 500


def checked(ops):
    """A list of ops, each an object naming its op. Accepts {"ops": [...]} too."""
    if isinstance(ops, dict):
        ops = ops.get('ops')
    if not isinstance(ops, list) or not ops:
        raise ValueError('Give a list of ops, e.g. [{"op": "notebook", "name": "Study methods"}]')
    if len(ops) > MOST:
        raise ValueError(f'Up to {MOST} ops at a time')
    for i, op in enumerate(ops, 1):
        if not isinstance(op, dict) or not isinstance(op.get('op'), str) or not op['op']:
            raise ValueError(f'Op {i} is not an object with an "op" name')
    return ops


def write(ops, model, request, author='Claude', cites=(), dry_run=False, folder=None):
    """Writes the ops file; returns its id and path."""
    model, request, author = (model or '').strip(), (request or '').strip(), (author or 'Claude').strip()
    if not 1 <= len(model) <= 100 or not 1 <= len(request) <= 2000 or not 1 <= len(author) <= 60:
        raise ValueError("Say which model sends these changes (model) and what the author asked for, in his words (request)")
    assumptions = ops.get('assumeUIDs') if isinstance(ops, dict) else None
    has_assumptions = isinstance(ops, dict) and 'assumeUIDs' in ops
    if has_assumptions and (not isinstance(assumptions, list) or
                            any(not isinstance(uid, str) or not uid.strip() for uid in assumptions)):
        raise ValueError('assumeUIDs must be a list of nonempty UID strings')
    checked_ops = checked(ops)
    folder = Path(folder or OPS)
    folder.mkdir(parents=True, exist_ok=True)
    stamp = datetime.now(timezone.utc).strftime('%Y%m%dT%H%M%S')
    ident = f'{stamp}-{uuid.uuid4().hex[:8]}'
    data = dict(id=ident, author=author, model=model, request=request, cites=list(cites or [])[:50], dryRun=bool(dry_run),
                created_at=datetime.now(timezone.utc).isoformat(), ops=checked_ops)
    if has_assumptions:
        data['assumeUIDs'] = assumptions
    hidden, target = folder / f'.{ident}.json.tmp', folder / f'{ident}.json'
    hidden.write_text(json.dumps(data, ensure_ascii=False, indent=2))
    os.replace(hidden, target)
    return ident, target


def running(app=None):
    """Whether the installed app is open (matched by its own executable's full path)."""
    executable = Path(app or APP) / 'Contents/MacOS/Words of Life'
    try:
        found = subprocess.run(['pgrep', '-f', str(executable)], capture_output=True, text=True, timeout=5)
    except (OSError, subprocess.TimeoutExpired):
        return False
    return bool(found.stdout.strip())


def launch(app=None):
    """Opens the installed app in the background (as itself, through Launch Services)."""
    app = Path(app or APP)
    if not app.exists():
        raise ValueError(f'Words of Life is not installed at {app}')
    subprocess.run(['open', '-g', str(app)], check=False, timeout=15)


def report(ident, folder=None):
    path = Path(folder or OPS) / 'Reports' / f'{ident}.json'
    try:
        return json.loads(path.read_text())
    except (OSError, ValueError):
        return None


def wait(ident, folder=None, timeout=45, open_app=True, app=None, poll=0.25):
    """The app's report, once it has run the file; None if it hasn't within `timeout` seconds."""
    deadline = time.monotonic() + timeout
    asked = False
    while time.monotonic() < deadline:
        found = report(ident, folder)
        if found is not None:
            return found
        if open_app and not asked and time.monotonic() > deadline - timeout + 2 and not running(app):
            launch(app)
            asked = True
        time.sleep(poll)
    return report(ident, folder)


def apply(ops, model, request, author='Claude', cites=(), dry_run=False, folder=None, timeout=45, open_app=True, app=None):
    """Sends the ops and returns the app's report (or says it is waiting)."""
    ident, path = write(ops, model, request, author, cites, dry_run, folder)
    if timeout <= 0:
        return dict(id=ident, status='sent', file=str(path),
                    note='Words of Life runs it as soon as it is open; its report goes to Native/Ops/Reports.')
    found = wait(ident, folder, timeout, open_app, app)
    if found is None:
        return dict(id=ident, status='waiting', file=str(path),
                    note='Words of Life has not run it yet (is the Mac app open?). It runs when the app opens.')
    found['status'] = 'checked' if found.get('dry_run') and not found.get('problems') else (
        'done' if found.get('ran') and not found.get('problems') else 'refused' if not found.get('ran') else 'stopped')
    return found
