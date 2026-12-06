"""Open the local app; keep its server independent of a Terminal or Codex session.

    python3 scripts/launch.py               # start the server if it isn't running, and open the app
    python3 scripts/launch.py --no-open     # the same without opening a browser
    python3 scripts/launch.py --restart     # stop the server on 4317 and start it again from this checkout
                                            # (a release: new Python code takes effect only then)
"""
import json
import os
import re
import signal
import subprocess
import sys
import time
import urllib.request
from pathlib import Path

ROOT=Path(__file__).resolve().parents[1]
PORT=4317
URL=f'http://127.0.0.1:{PORT}'
DATA=Path(os.environ.get('WORDS_OF_LIFE_HOME',Path.home()/'Library/Application Support/Words of Life'))
SERVER_ARGS=[]  # more for the server (the launch test adds --vault and --no-index)


def health():
    """The running server's /api/health (application, version, schema), or None."""
    try:
        with urllib.request.urlopen(URL+'/api/health',timeout=1) as response:
            found=json.load(response)
            return found if found.get('application')=='words-of-life' else None
    except Exception:
        return None


def running():
    return health() is not None


def listener():
    """The process ID of the Words of Life server listening on the port, or None. Anything else on the port,
    or more than one process, is refused: --restart stops only this app's own server."""
    out=subprocess.run(['/usr/sbin/lsof','-nP',f'-iTCP:{PORT}','-sTCP:LISTEN','-t'],capture_output=True,text=True).stdout
    pids=sorted({int(p) for p in out.split()})
    if not pids:
        return None
    if len(pids)>1:
        raise SystemExit(f'More than one process listens on {PORT} ({", ".join(map(str,pids))}); nothing was stopped')
    command=subprocess.run(['/bin/ps','-o','command=','-p',str(pids[0])],capture_output=True,text=True).stdout.strip()
    if not re.search(r'\s-m server\.app(\s|$)',command):
        raise SystemExit(f'Port {PORT} is held by something else (PID {pids[0]}: {command}); nothing was stopped')
    return pids[0]


def alive(pid):
    try:
        if os.waitpid(pid,os.WNOHANG)[0]==pid:  # a server this process started (a test's), now ended
            return False
    except ChildProcessError:
        pass  # not ours: the usual case, the server outlives the launch that started it
    try:
        os.kill(pid,0)
    except ProcessLookupError:
        return False
    return True


def stop(pid):
    """Asks the server to quit (SIGTERM) and waits for it and its port to go, up to ten seconds."""
    os.kill(pid,signal.SIGTERM)
    for _ in range(50):
        if not alive(pid) and listener() is None:
            return
        time.sleep(.2)
    raise SystemExit(f'The server (PID {pid}) did not stop within 10 s; nothing was started')


def start():
    DATA.mkdir(parents=True,exist_ok=True)
    log_path = DATA/'server.log'
    try:
        if log_path.exists() and log_path.stat().st_size > 5 * 1024 * 1024:
            log_path.replace(DATA/'server.log.1')
    except OSError:
        pass
    with log_path.open('ab') as log:
        child=subprocess.Popen([sys.executable,'-m','server.app','--data-home',str(DATA),'--port',str(PORT),*SERVER_ARGS],
                               cwd=ROOT,stdout=log,stderr=log,start_new_session=True)
    for _ in range(50):
        if running():
            return child.pid
        if child.poll() is not None:
            raise SystemExit(f'Server could not start. See {DATA / "server.log"}')
        time.sleep(.2)
    raise SystemExit(f'Server did not start in time. See {DATA / "server.log"}')


def built():
    return (ROOT/'dist/index.html').exists()


def main():
    restart='--restart' in sys.argv
    no_open='--no-open' in sys.argv
    if not restart and not no_open and not built():
        raise SystemExit('Build the app first: npm install && npm run build')
    before=health()
    if restart:
        pid=listener()
        if pid:
            stop(pid)
    if not running():
        start()
    if restart:
        after=health() or {}
        print(f'Words of Life {before["version"] if before else "(not running)"} → {after.get("version")}, '
              f'PID {listener()}, serving {ROOT}')
    elif not no_open:
        subprocess.run(['open',URL],check=True)
    print(URL)


if __name__=='__main__':
    main()
