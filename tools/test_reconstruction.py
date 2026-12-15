"""Run the built Mac plugin on one explicitly chosen local ZIP. Saves a new job.
Set HERE_OR_THERE_TEST_ROOT to a throwaway root for isolated integration tests.
"""
import argparse
import base64
from collections import Counter
import hashlib
import json
from pathlib import Path
import re
import struct
import subprocess
import time
import zlib
from test_mcp_access import request


def check_exports(call, saved):
    """Verify layer preservation and privacy without publishing either viewer."""
    def layers(glb):
        size, = struct.unpack_from("<I", glb, 12)
        model = json.loads(glb[20:20 + size])
        return Counter(n["extras"]["layer"] for n in model["nodes"] if "mesh" in n)

    source = layers(Path(saved["model"]).read_bytes())
    assert source["furniture"] == saved["metrics"]["movableObjects"]
    for target in ("sites", "artifacts"):
        for empty in (False, True):
            data = call("prepare_share", model_id=saved["model_id"], target=target, empty=empty, plan=empty)
            page = Path(data["file"])
            assert data["status"] == "local_only" and page.name == "index.html"
            assert list(page.parent.iterdir()) == [page]
            html = page.read_bytes()
            assert len(html) == data["bytes"] and hashlib.sha256(html).hexdigest() == data["sha256"]
            assert saved["model_id"].encode() not in html and b"/Users/" not in html
            layout = re.search(rb'id="layout" data-plan="([01])" data-bytes="([0-9]+)">([^<]+)<', html)
            assert layout and int(layout[1]) == int(empty)
            glb = zlib.decompress(base64.b64decode(layout[3], validate=True), -15)
            assert len(glb) == int(layout[2])
            expected = source.copy()
            if empty:
                for name in ("furniture", "loftProps"):
                    expected.pop(name, None)
            assert layers(glb) == expected, (target, empty, layers(glb), expected)


def run(helper, archive, expected, verify_exports=False):
    source = json.loads(subprocess.check_output([helper, "--import", archive]))
    print("Verified", source)
    assert source["kind"] == "zip" and source["roomCount"] > 0
    with subprocess.Popen([helper, "--stdio"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as p:
        def call(name, **args):
            result = request(p, "tools/call", dict(name=name, arguments=args))
            assert not result.get("isError"), result["content"]
            return result["structuredContent"]

        hello = request(p, "initialize", dict(clientInfo=dict(name="here-or-there-probe", version="1")))
        print(hello["serverInfo"])
        tools = {t["name"] for t in request(p, "tools/list")["tools"]}
        assert {"reconstruct_home", "reconstruction_status"} <= tools
        state = call("reconstruct_home", capture_id=source["capture_id"])
        job = state["job_id"]
        start = time.monotonic()
        while state["status"] == "running":
            assert time.monotonic() - start < 3600, state
            time.sleep(2)
            updated = call("reconstruction_status", job_id=job)
            if state != updated:
                print(round(time.monotonic() - start), updated)
            state = updated
        assert state["status"] == expected, state
        assert state["roomCount"] == source["roomCount"]
        if expected == "needs_review":
            assert [s["room"] for s in state["sections"]] == list(range(1,source["roomCount"]+1))
            assert all(s["status"] == "saved" for s in state["sections"])
            return
        saved = call("model_status", model_id=state["model_id"])
        assert saved["quality"] == "registered_home"
        path = Path(saved["model"])
        receipt = json.loads(path.with_name("result.json").read_text())
        assert receipt["capture_id"] == source["capture_id"] and receipt["job_id"] == job
        assert hashlib.sha256(path.read_bytes()).hexdigest() == receipt["sha256"]
        assert saved["metrics"]["sections"] == source["roomCount"]
        assert saved["metrics"]["points"] > 0
        assert len(json.loads(path.with_name("alignment.json").read_text())["frames"]) == source["roomCount"]
        assert path.with_name("cloud.ply").stat().st_size > 0 and Path(saved["preview"]).exists()
        assert not list(path.parent.glob("*.zip"))
        if "blender" in saved:
            assert Path(saved["blender"]).stat().st_size > 1024
        if verify_exports:
            check_exports(call, saved)
        print("Verified saved home", saved["model_id"])


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--expected", choices=("saved", "needs_review"), default="saved")
    parser.add_argument("--verify-exports", action="store_true", help="Also check both local HTML exports with and without furniture")
    args = parser.parse_args()
    run(args.helper.resolve(), args.archive.resolve(), args.expected, args.verify_exports)
