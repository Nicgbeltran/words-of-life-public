import contextlib
import io
import os
import socket
import sys
import tempfile
import unittest
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'scripts'))
import launch  # noqa: E402
from server.app import VERSION  # noqa: E402
from server.store import connect, import_source  # noqa: E402
from test_crossrefs import chapter_file  # noqa: E402


def free_port():
    with socket.socket() as s:
        s.bind(('127.0.0.1', 0))
        return s.getsockname()[1]


class RestartTests(unittest.TestCase):
    """launch.py --restart on a scratch server: a spare port, a made-up store, no vault, never the live one."""

    def setUp(self):
        self.temp = tempfile.TemporaryDirectory()
        home = Path(self.temp.name) / 'data'
        source = Path(self.temp.name) / 'source'
        source.mkdir()
        (source / 'Ps 23.md').write_text(chapter_file('Psalms', 23, 6, 'OT', 19))
        db = connect(home)
        import_source(db, source)
        db.close()
        port = free_port()
        # The scratch server answers /api/health without the built UI, so a fresh checkout (no dist/) can run this.
        self.patches = [mock.patch.multiple(launch, PORT=port, URL=f'http://127.0.0.1:{port}', DATA=home, built=lambda: True,
                                            SERVER_ARGS=['--vault', str(Path(self.temp.name) / 'no-vault'), '--no-index']),
                        mock.patch.dict(os.environ, {'WORDS_OF_LIFE_BACKUPS': ''})]
        for p in self.patches:
            p.start()

    def tearDown(self):
        try:
            pid = launch.listener()
            if pid:
                launch.stop(pid)
        finally:
            for p in reversed(self.patches):
                p.stop()
            self.temp.cleanup()

    def launch(self, *args):
        out = io.StringIO()
        with mock.patch.object(sys, 'argv', ['launch.py', *args]), contextlib.redirect_stdout(out):
            launch.main()
        return out.getvalue()

    def test_restart_stops_the_server_on_the_port_and_starts_it_again(self):
        self.assertIsNone(launch.listener())
        self.launch('--no-open')
        first = launch.listener()
        self.assertTrue(first and launch.running())
        said = self.launch('--restart')
        second = launch.listener()
        self.assertNotEqual(second, first)
        self.assertFalse(launch.alive(first))
        self.assertEqual(launch.health()['version'], VERSION)
        self.assertIn(f'Words of Life {VERSION} → {VERSION}, PID {second}', said)
        # Nothing running: --restart just starts it.
        launch.stop(second)
        self.assertIn('(not running) →', self.launch('--restart'))

    def test_something_else_on_the_port_is_left_alone(self):
        with socket.socket() as held:
            held.bind(('127.0.0.1', launch.PORT))
            held.listen()
            with self.assertRaises(SystemExit) as refused:
                launch.listener()
            self.assertIn('held by something else', str(refused.exception))
            self.assertIn(str(os.getpid()), str(refused.exception))


if __name__ == '__main__':
    unittest.main()
