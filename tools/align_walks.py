#!/usr/bin/env python3
"""Estimate pairwise walk transforms and report the legacy three-way check."""
import argparse
from concurrent.futures import ThreadPoolExecutor
import json
from pathlib import Path
import sys
import zipfile
import cv2
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1] /
                       "ios/AIPlugins/plugins/here-or-there/skills/reconstruct/scripts"))
from align_walks import Walks, rotation


def cycle_check(alignments):
    """Independent direct vs indirect transform of the third segment's origin."""
    keys = ("2_to_1", "3_to_1", "3_to_2")
    if not all("transform" in alignments.get(key, {}) for key in keys):
        return None
    a, b, c = [alignments[key]["transform"] for key in keys]
    indirect = rotation(np.deg2rad(a["degrees"])) @ c["translation_xyz_m"] + a["translation_xyz_m"]
    delta = a["degrees"] + c["degrees"] - b["degrees"]
    return {
        "description": "3->2->1 vs 3->1. Internal consistency only, not absolute accuracy.",
        "origin_difference_m": round(float(np.linalg.norm(indirect - b["translation_xyz_m"])), 5),
        "yaw_difference_degrees": round(abs((delta + 180) % 360 - 180), 5),
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--workers", type=int, default=6)
    args = parser.parse_args()
    cv2.setNumThreads(1)
    with zipfile.ZipFile(args.archive) as archive, ThreadPoolExecutor(args.workers) as pool:
        project = json.loads(archive.read("manifest.json")).get("id")
        out = args.output
        walks = Walks(archive, out)
        groups = list(walks.segments.values())
        result = {"project": project, "segment_ids": list(walks.segments),
                  "convention": "x'=c*x-s*z+dx, y'=y+dy, z'=s*x+c*z+dz; yaw in degrees; photos zero-based",
                  "observations": "repeated feature matches are correlated, not unique 3D landmarks",
                  "alignments": {}}
        list(pool.map(walks.read, walks.shots))
        for ref, group in enumerate(groups[:-1]):
            query = [i for g in groups[ref+1:] for i in g]
            matches = [p for batch in pool.map(lambda i: walks.reference(i, group, query), group) for p in batch]
            for src in range(ref + 1, len(groups)):
                key = f"{src + 1}_to_{ref + 1}"
                _, report = walks.align([p for p in matches if p[1] in groups[src]])
                result["alignments"][key] = report
                print(key, report.get("transform"), report.get("pixel_error_p50_p90"), flush=True)
        result["cycle_check"] = cycle_check(result["alignments"])
        (out / "alignment.json").write_text(json.dumps(result, indent=2) + "\n")


if __name__ == "__main__":
    main()
