#!/usr/bin/env python3
"""Check a Spatial Capture v1 archive and optionally write a private, offline HTML report."""
import argparse
import base64
from collections import Counter
from hashlib import sha256
from html import escape
import json
from math import atan2, degrees, hypot, isfinite
import os
from pathlib import Path
from zipfile import BadZipFile, ZipFile


def require(ok, message):
    if not ok:
        raise ValueError(message)


def matrix(values, length):
    return isinstance(values, list) and len(values) == length and all(
        isinstance(n, (float, int)) and isfinite(n) for n in values)


def read_json(archive, path):
    require(archive.getinfo(path).file_size <= 32 * 1024**2, f"JSON too large: {path}")
    value = json.loads(archive.read(path))
    require(isinstance(value, dict), f"Not a JSON object: {path}")
    return value


def verify(archive):
    names = set(archive.namelist())
    require(len(names) == len(archive.infolist()), "Duplicate ZIP entry")
    require({"manifest.json", "checksums.json"} <= names, "Missing manifest or checksums")
    files = read_json(archive, "checksums.json")
    require(set(files) == names - {"checksums.json"}, "Checksum list differs from ZIP contents")
    for name, expected in files.items():
        require(not ({"", "..", "."} & set(name.split("/"))) and "\\" not in name, "Invalid path")
        digest = sha256()
        with archive.open(name) as stream:
            while block := stream.read(1024 * 1024):
                digest.update(block)
        require(digest.hexdigest() == expected, f"SHA-256 mismatch: {name}")
    project = read_json(archive, "manifest.json")
    require(project["schemaVersion"] == 1, "Unsupported manifest version")
    required = ["manifest.json"]
    if project.get("blueprint"):
        required.append(project["blueprint"])
    for record in project["roomPlans"]:
        required.append(record["file"])
        read_json(archive, record["file"])
    ids = set()
    for shot in project["shots"]:
        require(shot["id"] not in ids, "Duplicate shot")
        ids.add(shot["id"])
        require(shot["width"] > 0 and shot["height"] > 0 and shot["orientation"] in range(1, 9),
                f"Invalid image size or orientation: {shot['photo']}")
        zoom = shot.get("zoom", 1)
        require(type(zoom) in (float, int) and zoom in (0.5, 1, 2), "Invalid zoom")
        if shot.get("tracking") == "supplemental":
            require(zoom == 0.5 and "transform" not in shot and "depth" not in shot,
                    "Invalid supplemental capture")
        for key in ("photo", "thumbnail"):
            path = shot[key]
            required.append(path)
            with archive.open(path) as f:
                require(f.read(3) == b"\xff\xd8\xff", f"Invalid JPEG: {path}")
        for key, size in (("transform", 16), ("intrinsics", 9)):
            if key in shot:
                require(matrix(shot[key], size), f"Invalid {key}: {shot['photo']}")
        if "confidence" in shot:
            require("depth" in shot, "Confidence without depth")
        if "depth" in shot:
            pixels = shot["depthWidth"] * shot["depthHeight"]
            for key, size in (("depth", 4), ("confidence", 1)):
                if key in shot:
                    required.append(shot[key])
                    require(pixels > 0 and archive.getinfo(shot[key]).file_size == pixels * size,
                            f"Invalid {key} byte count: {shot[key]}")
    require(len(required) == len(files) and set(required) == set(files),
            "Missing, duplicate or unreferenced assets")
    return project


def route(shots, plans):
    """XZ top view. Use only poses in the same segment. Camera looks along local -Z."""
    poses = [(i, s.get("transform")) for i, s in shots]
    points = [(m[12], m[14]) for _, m in poses if m]
    walls = []
    for plan in plans:
        for wall in plan.get("walls", []):
            m, dims = wall.get("transform"), wall.get("dimensions")
            if matrix(m, 16) and matrix(dims, 3):
                ends = [(m[12] + sign * m[0] * dims[0]/2, m[14] + sign * m[2] * dims[0]/2)
                        for sign in (-1, 1)]
                points.extend(ends)
                walls.append(ends)
    if not points:
        return "<p>위치가 확인된 사진이 없습니다.</p>"
    xs, zs = zip(*points)
    scale = min(692/max(.5, max(xs)-min(xs)), 316/max(.5, max(zs)-min(zs)))

    def position(x, z):
        return (380 + (x-(min(xs)+max(xs))/2)*scale, 185 + (z-(min(zs)+max(zs))/2)*scale)

    def xy(x, z):
        return "%.2f,%.2f" % position(x, z)

    body = ['<svg viewBox="0 0 760 385" aria-label="촬영 경로">']
    for a, b in walls:
        body.append(f'<polyline points="{xy(*a)} {xy(*b)}" stroke="#94a3b8" stroke-width="5"/>')
    previous = None
    for _, m in poses:
        p = xy(m[12], m[14]) if m else None
        if p and previous:
            body.append(f'<polyline points="{previous} {p}" stroke="#80aaff" stroke-width="2"/>')
        previous = p
    for i, m in poses:
        if not m:
            continue
        angle = degrees(atan2(-m[10], -m[8]))
        body.append(f'<a href="#s{i}"><g transform="translate({xy(m[12], m[14])})"><title>#{i}</title>')
        if hypot(m[8], m[10]) > 0.1:
            body.append(f'<path d="M10 -5L23 0L10 5Z" fill="#155ce3" transform="rotate({angle:.2f})"/>')
        body.append(f'<circle r="11" fill="#155ce3" stroke="white"/><text text-anchor="middle" y="3" '
                    f'font-size="10" fill="white">{i}</text></g></a>')
    body.append('</svg>')
    return "".join(body)


def report(archive, project, output):
    shots = project["shots"]
    counts = Counter(s["room"] for s in shots)
    segments = dict.fromkeys(row["segment"] for row in shots + project["roomPlans"])
    title = escape(project["name"])
    output.write(f"""<!doctype html><html lang="ko"><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; style-src 'unsafe-inline'; img-src data:">
<title>{title} · 여기저기</title><style>
body{{margin:40px auto;padding:0 20px;max-width:1120px;background:#f4f6fa;color:#182637;font:16px/1.6 -apple-system,sans-serif}}
h1,h2,p{{margin:8px 0}}small{{color:#566579}}aside,section,article{{border-radius:18px;background:white;padding:16px;margin:16px 0}}
svg{{display:block;margin:auto;width:min(100%,840px);background:#f6f9fd;border-radius:12px}}
main{{display:grid;gap:12px;grid-template-columns:repeat(auto-fit,minmax(165px,1fr))}}
article{{margin:0;background:#f4f7fa;padding:10px;overflow-wrap:anywhere}}article:target{{outline:3px solid #155ce3}}
img{{width:100%;max-height:240px;object-fit:contain;border-radius:10px}}strong{{color:#b14d10}}a{{color:#155ce3}}
</style><body><small>SPATIAL CAPTURE · 비공개 촬영 검토</small><h1>{title}</h1>
<p>사진 {len(shots)}장 · 좌표계 {len(segments)}개 · RoomPlan {len(project['roomPlans'])}개</p>
<p>{'　'.join(f'{escape(room)} {n}장' for room,n in counts.items())}</p>
<small>번호를 선택해 사진을 확인하세요. 화살표는 바라본 방향입니다. 위치 미확정 사진과 서로 다른 좌표계는 이어 그리지 않습니다.</small>""")
    if project["notes"]:
        output.write("<aside><b>메모</b>" + "".join(f"<p>{escape(note)}</p>" for note in project["notes"]) + "</aside>")
    for index, segment in enumerate(segments, 1):
        rows = [(i, s) for i, s in enumerate(shots, 1) if s["segment"] == segment]
        plans = [read_json(archive, r["file"]) for r in project["roomPlans"] if r["segment"] == segment]
        output.write(f'<section id="seg{index}"><h2>촬영 회차 {index} · {len(rows)}장</h2>')
        output.write(route(rows, plans))
        output.write('<p><small>위에서 본 XZ 경로 · 회색은 인식된 벽 · 좌표 단위 m</small></p><main>')
        for i, s in rows:
            require(archive.getinfo(s["thumbnail"]).file_size < 4 * 1024**2, "Thumbnail too large")
            thumb = base64.b64encode(archive.read(s["thumbnail"])).decode("ascii")
            labels = ["수동" if s["manual"] else "자동", f'{s.get("zoom", 1):g}×']
            if s.get("tracking") == "supplemental":
                labels.append("초광각 보조 사진")
            if s["important"]:
                labels.append("중요 가구")
            if "depth" in s:
                labels.append("깊이")
            m = s.get("transform")
            pose = f"X {m[12]:+.2f} · Z {m[14]:+.2f}" if m else "위치 미확정"
            output.write(f"""<article id="s{i}"><img loading="lazy" alt="#{i}" src="data:image/jpeg;base64,{thumb}">
<b>#{i} {escape(s["room"])}</b><br><small>{' · '.join(labels)}<br>{pose}</small>
<br><strong>{escape(s.get("quality") or "")}</strong><br><a href="#seg{index}">경로 보기</a></article>""")
        output.write("</main></section>")
    output.write("</body></html>")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("zip", type=Path)
    parser.add_argument("--report", type=Path, help="New HTML file with private thumbnails and camera paths")
    args = parser.parse_args()
    try:
        with ZipFile(args.zip) as archive:
            p = verify(archive)
            shots = p["shots"]
            print(f"Verified SHA-256 · {p['name']} · {len(shots)} photos · {len(p['roomPlans'])} room plans")
            print(f"{sum('transform' in s for s in shots)} poses · {sum('depth' in s for s in shots)} depth maps · "
                  f"{sum(s['manual'] for s in shots)} manual · {sum(s['important'] for s in shots)} important")
            print("Thermal samples:", dict(Counter(s["thermalState"] for s in shots)))
            if args.report:
                with args.report.open("x", encoding="utf-8") as output:
                    os.fchmod(output.fileno(), 0o600)
                    report(archive, p, output)
                print("Private HTML:", args.report)
    except (BadZipFile, RuntimeError, OSError, ValueError, KeyError, TypeError, OverflowError) as exc:
        parser.error(str(exc))


if __name__ == "__main__":
    main()
