"""Run the Debug project flow for a synthetic scan using a fresh private test root.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path
import struct
import os
import plistlib
import tempfile
import subprocess
import time
from test_mcp_access import request


def check_exports(saved):
    """Verify layer preservation and privacy on the local GLB."""
    def layers(glb):
        size, = struct.unpack_from("<I", glb, 12)
        model = json.loads(glb[20:20 + size])
        return Counter(n["extras"]["layer"] for n in model["nodes"] if "mesh" in n)

    source = layers(Path(saved["model"]).read_bytes())
    assert source["furniture"] == saved["metrics"]["movableObjects"]
    assert "preview" not in saved
    assert not list(Path(saved["model"]).parent.glob("*.html"))
    assert b"/Users/" not in Path(saved["model"]).read_bytes()


def run(helper, archive, expected, verify_exports=False, app=False):
    root = os.environ.get("HERE_OR_THERE_TEST_ROOT")
    if not root or not Path(root).is_absolute():
        raise ValueError("Use a fresh HERE_OR_THERE_TEST_ROOT")
    root = Path(root)
    assert not (root / "MCP").exists(), "Use an empty test directory"
    source = json.loads(subprocess.check_output([helper, "--import", archive]))
    print("Verified", source)
    assert source["kind"] in {"zip", "project"} and source["roomCount"] > 0
    assert source["hasCapture"] and source["hasProject"] == (source["kind"] == "project")
    command = [helper, "--stdio"]
    if app:
        contents = helper.parent.parent
        executable = plistlib.loads((contents / "Info.plist").read_bytes())["CFBundleExecutable"]
        assert (contents / "Helpers/HereOrThereReconstruct").is_file()
        command = [contents / "MacOS" / executable, "--mcp-stdio"]
    with subprocess.Popen([helper, "--test-project", archive], stdout=subprocess.PIPE) as editor, \
         subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as p:
        ticket = json.loads(editor.stdout.readline())
        job = ticket["job_id"]
        def call(name, **args):
            result = request(p, "tools/call", dict(name=name, arguments=args))
            assert not result.get("isError"), result["content"]
            return result["structuredContent"]

        hello = request(p, "initialize", dict(clientInfo=dict(name="Codex", version="1")))
        print(hello["serverInfo"])
        tools = {t["name"] for t in request(p, "tools/list")["tools"]}
        assert tools == {"get_project","get_project_photos","save_project_edits","create_furniture","mirror_editor"}
        def poll():
            state = call("get_project", project_id=ticket["project_id"])
            assert state["photosEnabled"] is False and state["sections"] == source["roomCount"]
            assert not {"model","model_id","capture_id","job_id","blender"}.intersection(state)
            return state
        state = poll()
        start = time.monotonic()
        while state["status"] == "running":
            assert time.monotonic() - start < 3600, state
            time.sleep(0.25)
            state = poll()
        assert editor.wait(timeout=10) == 0
        assert state["status"] == expected, state
        saved = json.loads((root / "Reconstructions" / job / "result.json").read_text())
        assert saved["status"] == expected and saved["roomCount"] == source["roomCount"]
        if expected == "needs_review":
            assert [s["room"] for s in saved["sections"]] == list(range(1,source["roomCount"]+1))
            assert all(s["status"] == "saved" for s in saved["sections"])
            return
        assert state["metrics"] == saved["metrics"]
        assert saved["quality"] == "registered_home"
        path = Path(saved["model"])
        receipt = json.loads(path.with_name("result.json").read_text())
        assert receipt["capture_id"] == source["capture_id"] and receipt["job_id"] == job
        assert hashlib.sha256(path.read_bytes()).hexdigest() == receipt["sha256"]
        assert saved["metrics"]["sections"] == source["roomCount"]
        assert saved["metrics"]["points"] > 0
        assert saved["metrics"]["acceptedLinks"] >= source["roomCount"] - 1
        assert len(json.loads(path.with_name("alignment.json").read_text())["frames"]) == source["roomCount"]
        assert not path.with_name("cloud.ply").exists() and "preview" not in saved
        assert not list(path.parent.glob("*.zip"))
        if "blender" in saved:
            assert Path(saved["blender"]).stat().st_size > 1024
        if verify_exports:
            check_exports(saved)
        print("Verified saved home", saved["model_id"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--expected", choices=("saved", "needs_review"), default="saved")
    parser.add_argument("--verify-exports", action="store_true", help="Also verify the saved GLB, furniture layers and absence of embedded source paths")
    parser.add_argument("--app", action="store_true", help="Use the containing Mac app's real MCP entry point")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as folder:
        os.environ["HERE_OR_THERE_TEST_ROOT"] = folder
        run(args.helper.resolve(), args.archive.resolve(), args.expected, args.verify_exports, args.app)
