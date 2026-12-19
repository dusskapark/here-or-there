#!/usr/bin/env python3
"""CLI entry point for the shared reconstruction skill implementation."""
from pathlib import Path
from runpy import run_path

if __name__ == "__main__":
    source = Path(__file__).resolve()
    run_path(str(source.parents[1] / "ios/AIPlugins/plugins/here-or-there/skills/reconstruct/scripts" / source.name),
             run_name="__main__")
