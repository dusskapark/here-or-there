#!/usr/bin/env python3
"""Estimate gravity-aligned segment transforms using only photographs and AR camera poses.

    python3 tools/align_walks.py /path/to/SpatialCapture-XXXXXXXX.zip --output private/XXXXXXXX/alignment-local

Dependencies: opencv-python, numpy, scipy. Assumes a verified Spatial Capture archive.
No RoomPlan data, walls, product detections or depth maps participate in the fit.
Pixel coordinates, intrinsics and reprojection residuals are in the unrotated JPEG.
"""
from collections import Counter
from functools import lru_cache
import json

import cv2
import numpy as np
from scipy.optimize import least_squares


def rotation(yaw):
    c, s = np.cos(yaw), np.sin(yaw)
    return np.array([[c, 0, -s], [0, 1, 0], [s, 0, c]])


def transform(parameters):
    return {
        "degrees": round(float(np.degrees(parameters[0])), 5),
        "translation_xyz_m": np.round(parameters[1:], 5).tolist(),
    }


def triangulate(origin, other, ray, other_ray):
    """Closest-point triangulation. Reject poor parallax, far points and skew ray pairs."""
    baseline = other - origin
    normal = np.cross(ray, other_ray)
    sine = np.maximum(np.linalg.norm(normal, axis=1), 1e-9)
    near = (np.cross(baseline, other_ray) * normal).sum(axis=1) / sine**2
    far = (np.cross(baseline, ray) * normal).sum(axis=1) / sine**2
    miss = abs((normal * baseline).sum(axis=1)) / sine
    ok = (sine > .035) & (miss < .035) & (near > .4) & (far > .4) & (near < 10)
    points = origin + near[:, None] * ray
    return points, np.where(ok, sine / (1 + miss * 100), 0.0)


class Walks:
    def __init__(self, archive, work, shots=None):
        self.archive = archive
        if shots is None:
            shots = json.loads(archive.read("manifest.json"))["shots"]
        self.shots = {i: r for i, r in enumerate(shots) if r.get("transform") and r.get("intrinsics")}
        self.segments = {}
        self.R, self.C, self.K = {}, {}, {}
        for i, shot in self.shots.items():
            self.segments.setdefault(shot["segment"], []).append(i)
            m = np.array(shot["transform"]).reshape(4, 4).T
            self.K[i] = np.array(shot["intrinsics"]).reshape(3, 3).T
            # From OpenCV camera axes (right/down/forward) to world.
            self.R[i] = m[:3, :3] @ np.diag([1, -1, -1])
            self.C[i] = m[:3, 3]
        self.work = work / ("sift-%08x" % archive.getinfo("manifest.json").CRC)
        self.work.mkdir(parents=True, exist_ok=True)

    @lru_cache(maxsize=None)
    def read(self, i):
        path = self.work / f"{i}.npz"
        if path.exists():
            with np.load(path, allow_pickle=False) as data:
                pixels, descriptors = data["p"], data["d"]
        else:
            data = self.archive.read(self.shots[i]["photo"])
            image = cv2.imdecode(np.frombuffer(data, np.uint8),
                                 cv2.IMREAD_REDUCED_GRAYSCALE_2 | cv2.IMREAD_IGNORE_ORIENTATION)
            keys, desc = cv2.SIFT_create(nfeatures=1800, contrastThreshold=.02).detectAndCompute(image, None)
            pixels = np.array([k.pt for k in keys], float).reshape(-1, 2) * 2 + .5
            if desc is None:
                desc = np.empty((0, 128), np.float32)
            descriptors = np.sqrt(desc / (1e-5 + desc.sum(1, keepdims=True)))
            np.savez(path, p=pixels, d=descriptors)
        directions = self.R[i] @ np.linalg.inv(self.K[i])
        rays = np.einsum("ij,nj->ni", directions, np.c_[pixels, np.ones(len(pixels))])
        return pixels, descriptors, rays / np.linalg.norm(rays, axis=1, keepdims=True)

    def reference(self, i, group, queries):
        """Triangulate reference descriptors with their neighbors, then match query descriptors."""
        cv2.setRNGSeed(i)
        _, features, rays = self.read(i)
        if len(features) < 10:
            return []
        index = cv2.flann_Index(features, dict(algorithm=1, trees=4))

        def matched(j):
            desc = self.read(j)[1]
            nn, dd = index.knnSearch(desc, 2, params=dict(checks=40))
            query = np.flatnonzero(dd[:, 0] < .78**2 * dd[:, 1])
            return nn[query, 0], query

        weight = np.zeros(len(features))
        points = np.zeros_like(rays)
        rank = group.index(i)
        for j in group[max(0,rank-12):rank+13]:
            if np.linalg.norm(self.C[j] - self.C[i]) < .12:
                continue
            if self.R[i][:, 2] @ self.R[j][:, 2] < .5 or len(self.read(j)[1]) == 0:
                continue
            a, b = matched(j)
            p, score = triangulate(self.C[i], self.C[j], rays[a], self.read(j)[2][b])
            # Several query features can map to the same reference feature. Keep the best support.
            keep = np.flatnonzero(score > weight[a])
            best = keep[np.argsort(score[keep])[::-1]]
            best = best[np.unique(a[best], return_index=True)[1]]
            points[a[best]], weight[a[best]] = p[best], score[best]

        pairs = []
        for j in queries:
            if len(self.read(j)[1]) == 0:
                continue
            a, b = matched(j)
            valid = weight[a] > 0
            if valid.sum() < 10:
                continue
            xyz, uv = points[a[valid]], self.read(j)[0][b[valid]]
            pairs.append((i, j, xyz, uv))
        return pairs

    def seed(self, pairs):
        """Initialize yaw and translation from independent pairwise PnP hypotheses."""
        estimates = []
        for i, j, xyz, uv in sorted(pairs, key=lambda p: -len(p[2]))[:120]:
            cv2.setRNGSeed(i * 10000 + j)
            ok, v, t, hits = cv2.solvePnPRansac(
                xyz, uv, self.K[j], None, reprojectionError=14, iterationsCount=350, flags=cv2.SOLVEPNP_EPNP)
            if not ok or len(hits) < 10:
                continue
            camera = cv2.Rodrigues(v)[0].T
            world = camera @ self.R[j].T
            if world[1, 1] < .985:
                continue
            yaw = np.arctan2(world[2, 0], world[0, 0])
            translation = -camera @ t.ravel() - rotation(yaw) @ self.C[j]
            estimates.append((len(hits), np.r_[yaw, translation], i, j))
        if len(estimates) < 3:
            return None, []
        estimates.sort(key=lambda item: -item[0])
        top = np.array([r[1] for r in estimates[:15]])
        top[:, 0] = np.unwrap(top[:, 0])
        return np.median(top, axis=0), estimates

    def solve(self, pairs):
        initial, estimates = self.seed(pairs)
        if initial is None:
            return None, {}
        selected = []
        for i, j, xyz, uv in pairs:
            relative = np.einsum("ni,ij->nj", xyz - initial[1:], rotation(initial[0])) - self.C[j]
            pixel = np.einsum("ni,ij->nj", relative, self.R[j] @ self.K[j].T)
            mask = (pixel[:, 2] > .15) & (np.linalg.norm(pixel[:, :2] / np.maximum(pixel[:, 2:], .01) - uv, axis=1) < 90)
            if mask.sum() >= 8:
                selected.append(np.c_[xyz[mask], uv[mask], np.full(mask.sum(), j)])
        if not selected:
            return None, {}
        data = np.vstack(selected)
        ids = data[:, 5].astype(int)
        centers = np.stack([self.C[j] for j in ids])
        matrices = np.stack([self.R[j] @ self.K[j].T for j in ids])

        def errors(parameters):
            relative = np.einsum("ni,ij->nj", data[:, :3] - parameters[1:], rotation(parameters[0])) - centers
            homogeneous = np.einsum("ni,nij->nj", relative, matrices)
            return homogeneous[:, :2] / np.maximum(homogeneous[:, 2:], .01) - data[:, 3:5]

        solution = least_squares(lambda t: errors(t).ravel(), initial, loss="cauchy", f_scale=9).x
        residual = np.linalg.norm(errors(solution), axis=1)
        stats = {
            "transform": transform(solution), "pnp_pairs": len(estimates),
            "best_reference_query_inliers": [[i, j, n] for n, _, i, j in estimates[:8]],
            "query_photos": dict(sorted(Counter(ids.tolist()).items())),
            "observations": len(ids),
            "pixel_error_p50_p90": np.round(np.percentile(residual, [50, 90]), 3).tolist(),
        }
        return solution, stats

    def align(self, pairs):
        result, report = self.solve(pairs)
        if result is None:
            return None, {"warning": "insufficient support"}
        # Strict train/test separation by query frame. The reference-only triangulation is unchanged.
        # Use pairwise PnP consensus of each test pair as a held-out mask, never the fitted model.
        folds = []
        # Interleaved camera streams can have identical global indices modulo three.
        tests = sorted(set(p[1] for p in pairs))
        split = {j:j % 3 for j in tests}
        if len(set(split.values())) < 3:
            split = {j:n % 3 for n,j in enumerate(tests)}
        for fold in range(3):
            fit, _ = self.solve([p for p in pairs if split[p[1]] != fold])
            if fit is None:
                continue
            residuals = []
            test = sorted((p for p in pairs if split[p[1]] == fold), key=lambda p: -len(p[2]))
            for i, j, xyz, uv in test[:60]:
                if len(xyz) < 12:
                    continue
                cv2.setRNGSeed(i * 10000 + j)
                ok, v, _, hits = cv2.solvePnPRansac(
                    xyz, uv, self.K[j], None, reprojectionError=14, iterationsCount=350, flags=cv2.SOLVEPNP_EPNP)
                if not ok or len(hits) < 10 or (cv2.Rodrigues(v)[0].T @ self.R[j].T)[1, 1] < .985:
                    continue
                keep = hits.ravel()
                relative = np.einsum("ni,ij->nj", xyz[keep] - fit[1:], rotation(fit[0])) - self.C[j]
                pix = np.einsum("ni,ij->nj", relative, self.R[j] @ self.K[j].T)
                residuals.extend(np.linalg.norm(pix[:, :2]/np.maximum(.01, pix[:, 2:]) - uv[keep], axis=1))
            if residuals:
                folds.append({"heldout_query_mod3": fold, "train_transform": transform(fit),
                              "test_observations": len(residuals),
                              "test_pixel_error_p50_p90": np.round(np.percentile(residuals, [50, 90]), 3).tolist()})
        report["cross_validation"] = folds
        return result, report
