#!/usr/bin/env python3
"""Offline, per-segment stereo reconstruction in the native ARKit metric frame."""

import argparse
import json
import os
import time
import zipfile
from pathlib import Path
from concurrent.futures import ThreadPoolExecutor

# Limit native BLAS/OpenCV thread pools before importing their Python modules.
for env in ("OMP_NUM_THREADS", "OPENBLAS_NUM_THREADS", "VECLIB_MAXIMUM_THREADS", "MKL_NUM_THREADS"):
    os.environ[env] = "1"
import cv2 as cv  # noqa: E402
import numpy as np  # noqa: E402

cv.setNumThreads(1)
POINT = np.dtype([("xyz", "<f4", 3), ("rgb", "u1", 3)])


def normalize(v):
    return v / np.linalg.norm(v)


def write(path, pts, rgb):
    out = np.empty(len(pts), dtype=POINT)
    out["xyz"] = pts
    out["rgb"] = rgb
    header = f"""ply
format binary_little_endian 1.0
comment ARKit native coordinates, meters, Y up
element vertex {len(pts)}
property float x
property float y
property float z
property uchar red
property uchar green
property uchar blue
end_header
"""
    tmp = path.with_name("cloud-tmp.ply")
    with tmp.open("wb") as f:
        f.write(header.encode("ascii"))
        out.tofile(f)
    tmp.chmod(0o600)
    tmp.replace(path)


class View:
    def __init__(self, archive, shot):
        raw = np.frombuffer(archive.read(shot["photo"]), np.uint8)
        self.bgr = cv.imdecode(raw, cv.IMREAD_REDUCED_COLOR_2 | cv.IMREAD_IGNORE_ORIENTATION)
        self.gray = cv.cvtColor(
            cv.resize(self.bgr, None, fx=0.5, fy=0.5, interpolation=cv.INTER_AREA),
            cv.COLOR_BGR2GRAY,
        )
        self.k = np.array(shot["intrinsics"], np.float64).reshape(3, 3).T.copy()
        self.k[:2] *= 0.5
        t = np.array(shot["transform"]).reshape(4, 4).T
        self.C = t[:3, 3]
        self.R = t[:3, :3] @ np.diag([1, -1, -1])
        self.D = self.R[:, 2]
        self.H = self.k @ self.R.T


def pairs(views, n, include_axial=False):
    output = {}
    for i, a in enumerate(views):
        candidates = []
        for j, b in enumerate(views):
            delta = b.C - a.C
            distance = np.linalg.norm(delta)
            if (
                not (0.07 < distance < 1.3 if include_axial else 0.095 < distance < 0.94)
                or a.D @ b.D < 0.68
            ):
                continue
            side = np.linalg.norm(np.cross(delta, normalize(a.D + b.D))) / distance
            if side < 0.44 and not include_axial:
                continue
            A = normalize(a.D * 2.2 - delta)
            B = normalize(b.D * 2.2 + delta)
            aim = (A @ b.D + B @ a.D) * 0.5
            score = (
                aim
                - 0.17 * (1 - side)
                - 0.085 * abs(np.log(distance * side / 0.32))
                - 0.002 * abs(j - i)
            )
            if aim > 0.73:
                candidates.append((score, j))
        for s, j in sorted(candidates, reverse=True)[:n]:
            output[(min(i, j), max(i, j))] = s
    return sorted(output, key=output.get, reverse=True)


def refine_rows(left, right, base_pixels):
    """Estimate a small epipolar correction from mutually consistent LK tracks.

    ARKit's tracked extrinsics are the reference for world positions. Residual
    drift of a few pixels across frames breaks horizontal disparity matching.
    Model dy = P(xR,yR) + a * (xL-xR), split the shear across both images.
    """
    h, w = left.shape
    corners = cv.goodFeaturesToTrack(
        left, 450, 0.0015, 7, mask=cv.erode((left > 0).astype("u1"), np.ones((9, 9), "u1"))
    )
    if corners is None or len(corners) < 15:
        return None
    flow = dict(flags=cv.OPTFLOW_USE_INITIAL_FLOW, maxLevel=3, winSize=(21, 21))
    initial = corners.copy()
    initial[:, :, 0] -= base_pixels / 2
    other, ok, _ = cv.calcOpticalFlowPyrLK(left, right, corners, initial, **flow)
    back, ok2, _ = cv.calcOpticalFlowPyrLK(right, left, other, corners.copy(), **flow)
    du, dv = (corners - other)[:, 0, :].T
    valid = (
        (ok[:, 0] == 1) & (ok2[:, 0] == 1) & (np.linalg.norm(corners - back, axis=-1)[:, 0] < 0.9)
    )
    valid &= (du > base_pixels / 7) & (du < base_pixels / 0.5) & (np.abs(dv) < 14)
    if valid.sum() < 12:
        return None
    u, v = other[valid, 0, :].T
    x = (u - w / 2) / (w / 2)
    y = (v - h / 2) / (h / 2)
    A = np.column_stack([np.ones_like(x), x, y, x * y, x * x, y * y, du[valid] / 100]).astype("d")
    b = dv[valid].astype("d")
    weights = np.ones_like(b)
    for _ in range(5):
        Aw = A.T * weights
        coef = np.linalg.solve(
            np.einsum("ij,jk->ik", Aw, A) + np.diag([0.1, 0.8, 0.8, 1.2, 1.2, 1.2, 0.7]),
            np.einsum("ij,j->i", Aw, b),
        )
        error = np.abs(np.einsum("ij,j->i", A, coef) - b)
        weights = 1 / (1 + (error / 1.75) ** 2)
    if np.median(error) > 1.6 or np.max(abs(coef)) > 15:
        return None
    return coef.astype("f")


def stereo(a, b, f):
    # Rectify by mapping both camera rays onto the same orientation. Horizontal
    # translation then produces horizontal disparity, even for portrait captures.
    base = b.C - a.C
    d = np.linalg.norm(base)
    x = base / d
    y = normalize(np.cross(a.D + b.D, x))
    z = np.cross(x, y)
    R = np.stack([x, y, z])
    width, height = round(1.68 * f) + 160, round(1.62 * f)
    cx = width * 0.5 + 35 - f * (x @ (a.D + b.D)) / (z @ (a.D + b.D))
    cy = height * 0.5
    K = np.array([[f, 0, cx], [0, f, cy], [0, 0, 1.0]])
    T = R.T @ np.linalg.inv(K)

    def warp(view):
        h = view.H @ T
        return cv.warpPerspective(
            view.bgr, h, (width, height), flags=cv.INTER_LINEAR | cv.WARP_INVERSE_MAP
        )

    left, right = warp(a), warp(b)
    L, Rg = [cv.cvtColor(im, cv.COLOR_BGR2GRAY) for im in (left, right)]
    coef = refine_rows(L, Rg, d * f)
    shear = 0.0
    if coef is not None:
        k, x1, y1, xy, x2, y2, dis = coef
        shear = dis / 100
        Y, X = np.indices(L.shape, dtype="f")
        Xn = (X - width / 2) / (width / 2)
        Yn = (Y - height / 2) / (height / 2)
        F = k + Xn * (x1 + xy * Yn + x2 * Xn) + Yn * (y1 + y2 * Yn)
        yL = Y + shear * (X - width / 2)
        left = cv.remap(left, X, yL, cv.INTER_LINEAR)
        right = cv.remap(right, X, yL - np.clip(F, -12, 12), cv.INTER_LINEAR)
        L, Rg = [cv.cvtColor(im, cv.COLOR_BGR2GRAY) for im in (left, right)]
        del Y, X, Xn, Yn, F, yL
    D = max(48, min(240, int(d * f / 1.08 / 16 + 1) * 16))
    matcher = cv.StereoSGBM_create(
        0, D, 5, 8 * 25, 32 * 25, 1, 31, 9, 64, 1, cv.STEREO_SGBM_MODE_SGBM
    )
    disp = matcher.compute(L, Rg).astype("f") / 16
    rev = matcher.compute(Rg[:, ::-1], L[:, ::-1])[:, ::-1].astype("f") / 16
    # Low texture and depth discontinuities are unreliable around occlusions.
    std = cv.boxFilter(L.astype("f") ** 2, -1, (9, 9)) - cv.boxFilter(L, cv.CV_32F, (9, 9)) ** 2
    mask = (disp > max(d * f / 6.5, 7)) & (disp < D - 2) & (std > 6)
    smooth = cv.dilate(disp, None) - cv.erode(disp, None) < np.maximum(2.0, disp * 0.08)
    v, u = np.where(mask & smooth)
    if not len(u):
        return np.empty((0, 3), "f"), np.empty((0, 3), np.uint8)
    ds = disp[v, u]
    ur = np.round(u - ds).astype("i")
    diff = np.abs(left[v, u].astype("i2") - right[v, ur]).mean(axis=1)
    ok = (diff < 22) & (L[v, u] > 3) & (Rg[v, ur] > 3) & (abs(ds - rev[v, ur]) < 1.3)
    u, v, ds = u[ok], v[ok], ds[ok]
    pos = np.einsum(
        "ni,ij->nj",
        np.column_stack([(u - cx), (v - cy) + shear * (u - width / 2), np.full(len(ds), f)]),
        R,
    )
    pos = a.C + pos * (d / ds[:, None])
    keep = np.linalg.norm(pos - a.C, axis=1) < 6.4
    return pos[keep].astype("f"), left[v[keep], u[keep], ::-1]


def axial(a, b):
    """For near-axial motion use feature tracks instead of a horizontal stereo crop.

    Stabilize rotation by reprojecting camera B into A. Track forward/back on
    a near-dense grid, reject off-epipolar motion and ill-conditioned depths.
    """
    w, h = a.gray.shape[::-1]
    K = a.k.copy()
    K[:2] *= 0.5
    T = a.R @ np.linalg.inv(K)
    H = b.H @ T
    H[:2] *= 0.5
    L = a.gray
    right = cv.warpPerspective(b.gray, H, (w, h), flags=cv.INTER_LINEAR | cv.WARP_INVERSE_MAP)
    reliability = cv.cornerMinEigenVal(L, 5)
    v, u = np.where((reliability[::2, ::2] > 4e-5) & (right[::2, ::2] > 0))
    u, v = u * 2, v * 2
    empty = np.empty((0, 3), "f"), np.empty((0, 3), "u1")
    if len(u) < 16:
        return empty
    p = np.column_stack([u, v]).astype("f")
    q = (b.C - a.C) @ a.R
    direction = (p - K[:2, 2]) * q[2] - q[:2] * np.diag(K)[:2]
    guess = p + direction / (2.2 - q[2])
    params = dict(
        flags=cv.OPTFLOW_USE_INITIAL_FLOW,
        maxLevel=3,
        winSize=(13, 13),
        criteria=(cv.TERM_CRITERIA_EPS | cv.TERM_CRITERIA_COUNT, 20, 0.02),
    )
    track, ok, err = cv.calcOpticalFlowPyrLK(L, right, p, guess.astype("f"), **params)
    back, ok2, err2 = cv.calcOpticalFlowPyrLK(right, L, track, p.copy(), **params)
    valid = (ok[:, 0] == 1) & (ok2[:, 0] == 1) & (err[:, 0] < 15) & (err2[:, 0] < 15)
    valid &= np.linalg.norm(back - p, axis=1) < 0.55
    valid &= (track[:, 0] > 6) & (track[:, 0] < w - 6) & (track[:, 1] > 6) & (track[:, 1] < h - 6)
    shift = track - p
    scale = (shift * direction).sum(axis=1) / np.maximum(1.0e-6, (direction**2).sum(axis=1))
    valid &= (scale > 1 / 7) & (scale < 4)
    valid &= np.linalg.norm(shift - direction * scale[:, None], axis=1) < 1.5
    valid &= np.linalg.norm(shift, axis=1) > 6
    if valid.sum() < 12:
        return empty
    du = track[valid, 0].round().astype(int)
    dv = track[valid, 1].round().astype(int)
    z = q[2] + 1 / scale[valid]
    u, v = u[valid], v[valid]
    valid = (np.abs(L[v, u].astype("i2") - right[dv, du]) < 19) & (z > 0.3) & (z < 6)
    u, v = u[valid], v[valid]
    rays = np.einsum("ij,nj->ni", T, np.column_stack([u, v, np.ones(len(v))]))
    pos = a.C + rays * z[valid, None]
    return pos.astype("f"), a.bgr[v * 2, u * 2, ::-1]


def voxel(pts, width):
    i = np.floor(pts / width).astype(np.int32) + 10000
    return (i[:, 0].astype("i8") << 32) + (i[:, 1].astype("i8") << 16) + i[:, 2]


def footprint(geom):
    # Only a loose prior. The measured RoomPlan floor can miss a doorway.
    floor = geom["floors"][0]
    pose = np.array(floor["transform"]).reshape(4, 4).T
    corner = np.array(floor["polygonCorners"])
    polygon = (corner @ pose[:3, :3].T + pose[:3, 3])[:, [0, 2]]
    low = polygon.min(0) - 1
    canvas = np.zeros(np.ceil((polygon.max(0) + 1 - low) * 100).astype("i")[::-1], np.uint8)
    poly = np.round((polygon - low) * 100).astype("i")
    cv.fillPoly(canvas, [cv.convexHull(poly)], 1)
    outside = cv.distanceTransform(1 - canvas, cv.DIST_L2, 5)

    def margin(pts):
        q = np.round((pts[:, [0, 2]] - low) * 100).astype("i")
        return outside[q[:, 1].clip(0, len(canvas) - 1), q[:, 0].clip(0, canvas.shape[1] - 1)]

    return margin


def fuse(chunks, width):
    """Retain observations supported by another stereo pair, pool per voxel."""
    segment = np.repeat(np.arange(len(chunks), dtype=np.int16), [len(p) for p, _ in chunks])
    pts = np.concatenate([p for p, _ in chunks])
    colors = np.concatenate([rgb for _, rgb in chunks])
    chunks.clear()
    if not len(pts):
        raise ValueError("No reliable depth observations")
    print(f"raw samples {len(pts):,}", flush=True)
    # Two staggered voxel grids reduce boundary losses in the support test.
    valid = np.zeros(len(pts), bool)
    for shift in (0, 0.028):
        keys = voxel(pts + shift, 0.056)
        sort = keys.argsort(kind="stable")
        group = keys[sort]
        start = np.r_[0, np.flatnonzero(group[1:] != group[:-1]) + 1]
        end = np.r_[start[1:], len(sort)]
        keep = (end - start >= 6) & (segment[sort[start]] != segment[sort[end - 1]])
        valid[sort] |= np.repeat(keep, end - start)
        del keys, sort, group, start, end
    pts = pts[valid]
    colors = colors[valid]
    order = voxel(pts, width)
    _, iv, count = np.unique(order, return_inverse=True, return_counts=True)

    def avg(arr):
        return np.column_stack([np.bincount(iv, weights=a) / count for a in arr.T])

    return avg(pts).astype("f"), np.round(avg(colors)).astype("u1")


def segment(z, m, index, out, args):
    start = time.time()
    plan = m["roomPlans"][index - 1]
    geom = json.loads(z.read(plan["file"]))
    shots = [
        s
        for s in m["shots"]
        if s["segment"] == plan["segment"] and "transform" in s and "intrinsics" in s
    ]
    views = [View(z, s) for s in shots]
    selected = pairs(views, args.pairs)
    flowset = set()
    if args.flow:
        flowset = set(pairs(views, args.pairs, True)) - set(selected)
        selected += sorted(flowset)
    print(f"segment {index}: {len(views)} images, {len(selected)} stereo pairs", flush=True)
    if not selected:
        raise ValueError(f"segment {index} has insufficient shared viewpoints")
    if (
        not geom.get("floors")
        or not geom.get("walls")
        or not geom["floors"][0].get("polygonCorners")
    ):
        raise ValueError(
            "A RoomPlan floor polygon and walls are required to filter out-of-bounds samples"
        )
    floor = geom["floors"][0]["transform"][13]
    ceiling = max(w["transform"][13] + w["dimensions"][1] * 0.5 for w in geom["walls"])
    margin = footprint(geom)

    def work(pair):
        i, j = pair
        pts, rgb = (
            axial(views[i], views[j]) if pair in flowset else stereo(views[i], views[j], args.focal)
        )
        mask = (pts[:, 1] > floor - 0.08) & (pts[:, 1] < ceiling + 0.10) & (margin(pts) < 24)
        pts, rgb = pts[mask], rgb[mask]
        # Downsample individual pairs before fusion to limit peak memory.
        ids = np.unique(voxel(pts, args.voxel), return_index=True)[1]
        return pts[ids], rgb[ids]

    chunks = []
    with ThreadPoolExecutor(args.threads) as executor:
        for i, chunk in enumerate(executor.map(work, selected)):
            chunks.append(chunk)
            if (i + 1) % 30 == 0:
                print(
                    f"{i + 1} pairs, {sum(len(q[0]) for q in chunks):,} raw samples after {time.time() - start:.1f}s",
                    flush=True,
                )
    pts, colors = fuse(chunks, args.voxel)
    if not len(pts) or not np.isfinite(pts).all():
        raise ValueError("No reliable multi-view samples or non-finite coordinates")
    print(f"write {len(pts):,} points ({time.time() - start:.1f}s)", flush=True)
    write(out / f"points-{index}.ply", pts, colors)
    return dict(photos=len(views),pairs=len(selected),points=len(pts))


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("zip", type=Path)
    p.add_argument("out", type=Path)
    p.add_argument("--segment", nargs="+", type=int)
    p.add_argument(
        "--flow", action="store_true", help="Also use optical flow for near-axial stereo pairs"
    )
    p.add_argument("--pairs", type=int, default=6)
    p.add_argument("--threads", type=int, choices=[1, 2, 3], default=3)
    p.add_argument("--focal", type=int, default=400)
    p.add_argument("--voxel", type=float, default=0.010)
    args = p.parse_args()
    if not 0.004 <= args.voxel <= 0.05 or not 180 <= args.focal <= 800 or not 1 <= args.pairs <= 12:
        p.error("Use 0.004–0.05 m voxels, 180–800 px focal length and 1–12 pairs")
    args.out.mkdir(exist_ok=True, parents=True)
    with zipfile.ZipFile(args.zip) as archive:
        m = json.loads(archive.read("manifest.json"))
        for i in args.segment or range(1, len(m["roomPlans"]) + 1):
            if not 1 <= i <= len(m["roomPlans"]):
                p.error("Select a 1-based index into manifest.roomPlans")
            segment(archive, m, i, args.out, args)


if __name__ == "__main__":
    main()
