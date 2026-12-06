"""Read a synthetic native archive through the real CLI and MCP, with isolated caches."""
import io
import json
import sys
import tempfile
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))
from server import cli, mcp, native


def read(archive, source, on):
    with tempfile.TemporaryDirectory(prefix='wol-prayer-reads-') as temp:
        scratch = Path(temp)
        with mock.patch.multiple(native, ARCHIVE=Path(archive), DEFAULT_SOURCE=Path(source),
                                 CACHE=scratch / 'cache', INBOX=scratch / 'inbox',
                                 REFERENCE=scratch / 'reference'), mock.patch.object(mcp, 'NATIVE', True):
            results = {}
            for command in ('prayer-hand', 'prayers'):
                out, err = io.StringIO(), io.StringIO()
                code = cli.main(['--native', command, '--on', on, '--json'], out, err)
                if code:
                    raise RuntimeError(err.getvalue())
                results[command] = json.loads(out.getvalue())
            out, err = io.StringIO(), io.StringIO()
            if cli.main(['--native', 'prayer-hand', '--on', on], out, err):
                raise RuntimeError(err.getvalue())
            results['text'] = out.getvalue()
            for tool in ('prayer_hand', 'prayers'):
                response = mcp.call_tool(scratch / 'unused', tool, {'on': on})
                if response.get('isError'):
                    raise RuntimeError(response)
                results['mcp_' + tool] = response['structuredContent']
            return results


if __name__ == '__main__':
    print(json.dumps(read(*sys.argv[1:]), ensure_ascii=False))
