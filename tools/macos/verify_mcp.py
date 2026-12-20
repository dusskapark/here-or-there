"""Exercise only MCP discovery on the installed, distributed app. No project access."""
import json
from pathlib import Path
import plistlib
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from test_mcp_access import request


def verify(app):
    contents = app / 'Contents'
    plugins = contents / 'Resources/StorePlugins'
    package = plugins / 'plugins/here-or-there'
    manifest = json.loads((package / '.mcp.json').read_text())
    distribution = Path(__file__).resolve().parents[2] / 'ios/Distribution/StoreMCP.json'
    assert manifest == json.loads(distribution.read_text())
    server = manifest['mcpServers']['here-or-there']
    plugin = json.loads((package / '.codex-plugin/plugin.json').read_text())
    market = json.loads((plugins / '.agents/plugins/marketplace.json').read_text())
    assert market['name'] == 'here-or-there-store'
    with (contents / 'Info.plist').open('rb') as f:
        info = plistlib.load(f)
    assert info['CFBundleIdentifier'] == 'kr.co.metadata.hot'
    print('Mac', info['CFBundleShortVersionString'], 'build', info['CFBundleVersion'])
    with subprocess.Popen([server['command'], *server['args']], stdin=subprocess.PIPE,
                          stdout=subprocess.PIPE) as p:
        try:
            data = request(p, 'initialize', {
                'protocolVersion': '2025-06-18', 'capabilities': {},
                'clientInfo': {'name': 'Codex', 'version': '1.0'}
            })
            assert data['serverInfo'] == {'name': 'here-or-there', 'version': plugin['version']}
            command = subprocess.check_output(['ps', '-ww', '-p', str(p.pid), '-o', 'command='],
                                              text=True).strip()
            assert command == str(contents / 'MacOS/Here or There') + ' --mcp-stdio', command
            p.stdin.write(b'{"jsonrpc":"2.0","method":"notifications/initialized"}\n')
            p.stdin.flush()
            tools = [tool['name'] for tool in request(p, 'tools/list')['tools']]
            assert sorted(tools) == ['create_furniture', 'get_project', 'get_project_photos',
                                     'mirror_editor', 'save_project_edits'], tools
            print(command, data['serverInfo'], tools)
        finally:
            p.stdin.close()
            try:
                p.wait(timeout=5)
            except subprocess.TimeoutExpired:
                p.kill()
                raise
        assert p.returncode == 0, p.returncode


if __name__ == '__main__':
    if not __debug__:
        sys.exit('Run without optimization to enable verification')
    verify(Path('/Applications/Here or There.app'))
