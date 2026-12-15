"""Recover a gravity-aligned pose graph. No camera or project IDs leave the Mac."""
from concurrent.futures import ThreadPoolExecutor
from itertools import combinations
import math
import numpy as np
from align_walks import Walks, rotation

class Review(Exception):
    """Do not publish an apparent single home when evidence is insufficient."""

def accepted(report):
    # Require independent photos on BOTH sides, and held-out query images.
    top = report.get("best_reference_query_inliers", [])
    tests = report.get("cross_validation", [])
    return ("transform" in report and report["pnp_pairs"] >= 4 and report["observations"] >= 50
            and len({r[0] for r in top}) >= 2 and len(report["query_photos"]) >= 3
            and report["pixel_error_p50_p90"][0] <= 28 and report["pixel_error_p50_p90"][1] <= 80
            and sum(t["test_observations"] >= 10 and t["test_pixel_error_p50_p90"][0] <= 30
                    for t in tests) >= 2)

def solve_graph(n, links):
    """Maximum-support spanning tree, then check every independent closing edge."""
    poses = {0:np.eye(4)}
    links = sorted(links, key=lambda a: -a[0])
    while len(poses) < n:
        for weight, i, j, relative in links:
            if (i in poses) == (j in poses):
                continue
            if i in poses:
                poses[j] = poses[i] @ relative
            else:
                poses[i] = poses[j] @ np.linalg.inv(relative)
            break
        else:
            error = Review("unconnected_sections")
            error.unconnected = [i+1 for i in range(n) if i not in poses]
            raise error
    errors = []
    for _,i,j,t in links:
        delta = np.linalg.inv(poses[j]) @ poses[i] @ t
        distance = float(np.linalg.norm(delta[:3,3]))
        angle = abs(math.degrees(math.atan2(delta[2,0],delta[0,0])))
        if not np.isfinite(delta).all() or distance > .25 or angle > 3:
            raise Review("inconsistent_loop")
        errors.append((distance,angle))
    return [poses[i] for i in range(n)], {
        "cycleCount":len(links)-n+1,
        "maxLoopCm":round(max((d for d,_ in errors), default=0)*100,2),
        "maxLoopDegrees":round(max((a for _,a in errors), default=0),3)}

def register(z, manifest, directory, progress):
    # Use measured plan order even when the first photo belongs to another segment.
    ids = list(dict.fromkeys(p["segment"] for p in manifest["roomPlans"]))
    observations = []
    links = []
    if len(ids) > 1:
        walks = Walks(z,directory,manifest["shots"])
        groups = [walks.segments.get(key,[]) for key in ids]
        if any(len(group) < 3 for group in groups):
            raise Review("insufficient_camera_poses")
        with ThreadPoolExecutor(max_workers=4) as pool:
            list(pool.map(walks.read, [i for group in groups for i in group]))
            for i,j in combinations(range(len(groups)),2):
                progress("matching", len(observations), len(ids)*(len(ids)-1)//2)
                a,b = groups[i],groups[j]
                def solve(ref, query):
                    matches = [pair for batch in pool.map(lambda k:walks.reference(k,ref,query), ref)
                               for pair in batch]
                    return walks.align(matches)
                result,stats = solve(a,b)
                reverse = not accepted(stats)
                if reverse:
                    result,stats = solve(b,a)
                good = accepted(stats)
                observations.append(dict(target=i+1,source=j+1,reverse=reverse,accepted=good,stats=stats))
                if good:
                    T = np.eye(4)
                    T[:3,:3] = rotation(result[0])
                    T[:3,3] = result[1:]
                    links.append((stats["pnp_pairs"],i,j,np.linalg.inv(T) if reverse else T))
    Walks.read.cache_clear()
    poses,metrics = solve_graph(len(ids),links)
    metrics["acceptedLinks"] = len(links)
    return [poses[ids.index(p["segment"])].copy() for p in manifest["roomPlans"]],observations,metrics
