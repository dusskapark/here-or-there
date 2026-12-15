"""Run with the built HereOrThereMCP path. Only touches a private temporary root."""
import json
from http.client import HTTPConnection
import os
from pathlib import Path
import select
import socket
import subprocess
import sys
import tempfile
from urllib.parse import urlsplit
from uuid import uuid4


CONTROLLER = """
import Foundation
guard ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]?.hasPrefix("/") == true else { exit(64) }
for command in CommandLine.arguments.dropFirst() {
    switch command {
    case "on": try MCPAccess.setEnabled(true)
    case "off": try MCPAccess.setEnabled(false)
    case "write":
        let path = URL(fileURLWithPath: ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]!)
        try MCPAccess.stdio.start()
        try MCPAccess.stdio.initialized(client: "test writer")
        try MCPAccess.withCommit {
            FileHandle.standardOutput.write(Data("writing\\n".utf8))
            Thread.sleep(forTimeInterval: 0.4)
            try Data("finished".utf8).write(to: path.appendingPathComponent("receipt"), options: .atomic)
        }
        Thread.sleep(forTimeInterval: 5)
    default: exit(64)
    }
}
print(String(decoding: try JSONSerialization.data(withJSONObject: [
    "enabled": MCPAccess.enabled, "hosts": MCPAccess.externalHosts, "count": MCPAccess.externalCount
]), as: UTF8.self))
"""


def request(proc, method, params=None, error=None):
    record = dict(jsonrpc="2.0", id=1, method=method, params=params or {})
    proc.stdin.write(json.dumps(record).encode() + b"\n")
    proc.stdin.flush()
    assert select.select([proc.stdout], [], [], 6)[0], method
    reply = json.loads(proc.stdout.readline())
    if error is not None:
        assert reply["error"]["code"] == error
        return
    assert "result" in reply, reply
    return reply["result"]


def test(helper, root):
    env = {**os.environ, "HERE_OR_THERE_TEST_ROOT": str(root)}
    assert subprocess.check_output([helper, "--version"], env=env).strip() == b"Here or There MCP 0.7.0"
    main = root / "main.swift"
    main.write_text(CONTROLLER)
    access = Path(__file__).resolve().parents[1] / "ios/SpatialShared/MCPAccess.swift"
    driver = root / "control"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", main, access, "-o", driver], check=True, env=env)

    def control(*args):
        return json.loads(subprocess.check_output([driver, *args], env=env))

    children = []

    def start(name=None, ui=False):
        p = subprocess.Popen([helper, "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        children.append(p)
        if name:
            params = {"clientInfo": {"name": name, "version": "1"}}
            if ui:
                params["capabilities"] = {"extensions": {"io.modelcontextprotocol/ui": {
                    "mimeTypes": ["text/html;profile=mcp-app"]
                }}}
            result = request(p, "initialize", params)
            assert result["serverInfo"]["version"] == "0.7.0"
        else:
            assert request(p, "ping") == {}
        return p

    try:
        assert control() == dict(enabled=True, hosts=[], count=0)
        idle = start()
        studio = start("here-or-there-studio")
        probe = start("here-or-there-probe")
        assert control()["count"] == 0
        codex = start("codex-mcp-client")
        claude = start("Claude Code", ui=True)
        assert control() == dict(enabled=True, hosts=["Claude", "Codex"], count=2)
        check = dict(name="connection_status", arguments={})
        assert check["name"] not in {t["name"] for t in request(codex, "tools/list")["tools"]}
        request(codex, "tools/call", check, error=-32602)
        tools = {t["name"]: t for t in request(claude, "tools/list")["tools"]}
        assert tools["connection_status"]["_meta"]["ui"]["visibility"] == ["app"]
        assert request(claude, "tools/call", check)["structuredContent"] == dict(connected=True, host="Claude")
        unknown = start("untrusted host name", ui=True)
        assert request(unknown, "tools/call", check)["structuredContent"] == dict(connected=True, host="MCP")
        unknown.stdin.close()
        assert unknown.wait(timeout=2) == 0
        claude.stdin.close()
        assert claude.wait(timeout=2) == 0
        crashed = start("Cursor")
        assert control()["count"] == 2
        crashed.kill()  # this fixture's own disposable child only
        crashed.wait(timeout=2)
        fake = root / "MCP" / (str(uuid4()) + ".session")
        fake.write_text(json.dumps({"pid": os.getpid()}))
        assert control()["hosts"] == ["Codex"]
        assert not fake.exists()
        sample = request(codex, "tools/call", {"name": "sample_room", "arguments": {}})["structuredContent"]
        preview = request(codex, "tools/call", {
            "name": "preview_model", "arguments": {"model_id": sample["model_id"]}
        })["structuredContent"]
        local = urlsplit(preview["browser_url"])
        assert local.hostname == "127.0.0.1"

        def fetch(path, code=200, method="GET", host=None):
            conn = HTTPConnection(local.hostname, local.port, timeout=2)
            try:
                conn.request(method, path, headers={"Host": host or local.netloc})
                response = conn.getresponse()
                assert response.status == code and response.headers.get("Cache-Control") == "no-store"
                assert "Access-Control-Allow-Origin" not in response.headers
                return response.read()
            finally:
                conn.close()

        page = fetch(local.path)
        assert b'<meta name="local-mcp" content="1"></head>' in page
        assert b"connect-src 'self' data: blob:;" in page
        assert b'<meta name="local-mcp"' not in Path(sample["preview"]).read_bytes()
        status = local.path + "status"
        assert json.loads(fetch(status)) == dict(connected=True, host="Codex")
        fetch(status, 404, host="untrusted.invalid")
        fetch(status, 404, method="POST")
        fetch(status, 404, method="HEAD")
        fetch(status + "?extra", 404)
        fetch("/status", 404)
        # Simulate a host that no longer reads replies, even during shutdown.
        query = b'{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n'
        probe.stdin.write(query * 80)
        probe.stdin.flush()
        assert control("off", "on") == dict(enabled=True, hosts=[], count=0)
        for child in (idle, studio, probe, codex):
            assert child.wait(timeout=2) == 0
        with socket.socket() as sock:
            sock.settimeout(1)
            assert sock.connect_ex((local.hostname, local.port)) != 0
        assert not list((root / "MCP").glob("*.session"))
        new = start("Codex")
        assert control("on")["hosts"] == ["Codex"]
        writer = subprocess.Popen([driver, "write"], stdout=subprocess.PIPE, env=env)
        children.append(writer)
        assert select.select([writer.stdout], [], [], 3)[0] and writer.stdout.readline() == b"writing\n"
        assert control("off") == dict(enabled=False, hosts=[], count=0)
        assert new.wait(timeout=2) == 0
        assert writer.wait(timeout=2) == 0 and (root / "receipt").read_text() == "finished"
        assert (root / "MCP/access.json").stat().st_mode & 0o077 == 0
        denied = subprocess.run([helper, "--stdio"], env=env, capture_output=True, timeout=2)
        assert denied.returncode == 77 and not denied.stdout
        assert control()["enabled"] is False
        imported = json.loads(subprocess.check_output([helper, "--import", sample["model"]], env=env))
        assert imported["roomCount"] == 1
        assert control("on")["enabled"]
        (root / "MCP/access.json").write_text("invalid")
        assert not control()["enabled"]
        assert control("on")["enabled"]
        print("MCP access, active leases, stale cleanup, revocation, protected writes, loopback teardown and manual import passed")
    finally:
        for child in children:
            if child.poll() is None:
                child.kill()
                child.wait(timeout=2)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="mcp-access-") as folder:
        test(Path(sys.argv[1]).resolve(strict=True), Path(folder))
