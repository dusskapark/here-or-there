"""Run the signed Debug editor with an ephemeral library and Codex marketplace.

Quit the editor with Command-Q to remove this session. Never install the local
plugin in the regular profile as part of a test.
"""
import argparse
import json
from pathlib import Path
import os
import shutil
import subprocess
import tempfile


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("model", type=Path, help="Local project ZIP or GLB to copy into this session")
    args = parser.parse_args()
    app = Path.home() / "Library/Caches/HereOrThere-LocalDebug/Build/Products/Debug/Here or There Debug.app"
    if not app.is_dir() or args.model.suffix.lower() not in {".zip", ".glb"} or not args.model.is_file():
        parser.error("Build SpatialCaptureMac Debug and select a local ZIP or GLB.")
    if subprocess.run(["pgrep", "-x", "Here or There Debug"], stdout=subprocess.DEVNULL).returncode == 0:
        parser.error("Quit Here or There Debug before starting a separate test session.")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", app], check=True)
    with tempfile.TemporaryDirectory(prefix="hot-session-", dir="/private/tmp") as folder:
        root = Path(folder)
        env = dict(CODEX_HOME=str(root / "codex"), CLAUDE_CONFIG_DIR=str(root / "claude"),
                   HERE_OR_THERE_TEST_ROOT=str(root / "library"))
        for directory in env.values():
            Path(directory).mkdir(mode=0o700)
        def codex(*args):
            return subprocess.check_output(["codex", *args], cwd=root, env={**os.environ, **env})
        codex("plugin", "marketplace", "add", app / "Contents/Resources/AIPlugins")
        codex("plugin", "add", "here-or-there@here-or-there-local")
        plugin = json.loads(codex("mcp", "get", "here-or-there", "--json"))
        if str(app) not in str(plugin["transport"]) and "HereOrThere-LocalDebug" not in str(plugin["transport"]):
            raise RuntimeError("Unexpected MCP command. Refusing to test with a different installation.")
        (root / "launch.json").write_text(json.dumps(plugin))
        source = root / "input" / args.model.name
        source.parent.mkdir(mode=0o700)
        shutil.copyfile(args.model, source)
        print("Session:", root, flush=True)
        command = ["/usr/bin/open", "-n", "-W"]
        for name, value in env.items():
            command.extend(["--env", name + "=" + value])
        # The preferences override applies to this launch only. Photo access
        # remains off in the empty MCP directory.
        command.extend(["-a", app, source, "--args", "-studio.ai.launch", "start",
                        "-ApplePersistenceIgnoreState", "YES"])
        with subprocess.Popen(command, start_new_session=True) as editor:
            try:
                if editor.wait():
                    raise RuntimeError("Could not open the Debug editor.")
            except KeyboardInterrupt:
                print("Quit the test editor to finish cleanup.", flush=True)
                editor.wait()


if __name__ == "__main__":
    main()
