"""Run with the built HereOrThereMCP path. Only touches a private temporary root."""
import json
import os
from pathlib import Path
import select
import subprocess
import sys
import tempfile
from uuid import uuid4


CONTROLLER = """
import Foundation
guard ProcessInfo.processInfo.environment["HERE_OR_THERE_TEST_ROOT"]?.hasPrefix("/") == true else { exit(64) }
for command in CommandLine.arguments.dropFirst() {
    switch command {
    case "on": try MCPAccess.setEnabled(true)
    case "off": try MCPAccess.setEnabled(false)
    case "mirror":
        var lease: MCPAccess.MirrorGrant?
        for _ in 0..<150 {
            MainActor.assumeIsolated {
                MCPAccess.receiveMirror { grant in
                    lease = grant
                    return "http://127.0.0.1:12345/view/test/"
                }
            }
            if lease != nil { break }
            Thread.sleep(forTimeInterval: 0.02)
        }
        guard let lease, lease.active else { exit(2) }
        for _ in 0..<150 {
            if !lease.active { exit(0) }
            Thread.sleep(forTimeInterval: 0.02)
        }
        exit(3)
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
    assert subprocess.check_output([helper, "--version"], env=env).strip() == b"Here or There MCP 1.6.0"
    main = root / "main.swift"
    main.write_text(CONTROLLER)
    access = Path(__file__).resolve().parents[1] / "ios/SpatialShared/MCPAccess.swift"
    driver = root / "control"
    subprocess.run(["xcrun", "swiftc", "-swift-version", "5", "-D", "DEBUG", main, access, "-o", driver], check=True, env=env)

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
            assert result["serverInfo"]["version"] == "1.6.0"
        else:
            assert request(p, "ping") == {}
        return p

    try:
        assert control() == dict(enabled=True, hosts=[], count=0)
        mirror = start("Codex")
        consumer = subprocess.Popen([driver, "mirror"], env=env)
        children.append(consumer)
        response = request(mirror, "tools/call", {"name": "mirror_editor", "arguments": {}})
        assert response["structuredContent"] == {
            "display": "editor_mirror", "browser_url": "http://127.0.0.1:12345/view/test/", "expires_in": 900
        }
        mirror.stdin.close()
        assert mirror.wait(timeout=2) == 0
        assert consumer.wait(timeout=4) == 0
        idle = start()
        studio = start("here-or-there-studio")
        probe = start("here-or-there-probe")
        assert control()["count"] == 0
        codex = start("codex-mcp-client")
        claude = start("Claude Code", ui=True)
        assert control() == dict(enabled=True, hosts=["Claude", "Codex"], count=2)
        unknown = start("untrusted host name", ui=True)
        for client in (codex, claude, unknown):
            tools = {t["name"] for t in request(client, "tools/list")["tools"]}
            assert tools == {"get_project", "get_project_photos", "save_project_edits", "create_furniture", "mirror_editor"}
            key = str(uuid4())
            for tool, args in [("get_project", {"path":"project.zip"}), ("get_project",{"project_id":key}),
                               ("get_project_photos",{"project_id":key, "page":1}),
                               ("save_project_edits",{"project_id":key, "edits":[]})]:
                denied = request(client, "tools/call", dict(name=tool, arguments=args))
                assert denied["isError"] and [entry["type"] for entry in denied["content"]] == ["text"]
            request(client,"studio/check",error=-32601)
            assert request(client, "resources/list") == {"resources":[]}
            for retired in ("sample_room","open_model","open_project","build_model","model_status","select_capture",
                            "reconstruct_home","reconstruction_status","review_home_photos","apply_photo_review","preview_model", "prepare_share", "connection_status"):
                assert retired not in tools
                request(client, "tools/call", dict(name=retired,arguments={}), error=-32602)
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
        # The diagnostic is internal to the app helper, never an external tool.
        diagnostic = subprocess.Popen([helper, "--studio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE, env=env)
        children.append(diagnostic)
        request(diagnostic,"initialize",dict(clientInfo=dict(name="here-or-there-studio")))
        sample = request(diagnostic, "studio/check")["structuredContent"]
        diagnostic.stdin.close()
        assert diagnostic.wait(timeout=3) == 0
        assert Path(sample["model"]).read_bytes()[:4] == b"glTF"
        # Simulate a host that no longer reads replies, even during shutdown.
        query = b'{"jsonrpc":"2.0","id":2,"method":"tools/list"}\n'
        probe.stdin.write(query * 80)
        probe.stdin.flush()
        assert control("off", "on") == dict(enabled=True, hosts=[], count=0)
        for child in (idle, studio, probe, codex):
            assert child.wait(timeout=2) == 0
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
        print("MCP access, active leases, stale cleanup, revocation, protected writes, mirror leases and manual import passed")
    finally:
        for child in children:
            if child.poll() is None:
                child.kill()
                child.wait(timeout=2)


if __name__ == "__main__":
    with tempfile.TemporaryDirectory(prefix="mcp-access-") as folder:
        test(Path(sys.argv[1]).resolve(strict=True), Path(folder))
