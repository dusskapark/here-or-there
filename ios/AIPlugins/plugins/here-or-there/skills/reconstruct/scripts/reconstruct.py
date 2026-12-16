"""Launched by the Mac helper in a new private directory with a verified, immutable input."""
from pathlib import Path
import json, os, sys, threading, time, zipfile
from types import SimpleNamespace

os.umask(0o077)
os.environ["OPENCV_IO_MAX_IMAGE_PIXELS"] = "40000000"
sys.path.insert(0,str(Path(__file__).resolve().parent))
import reconstruct_cloud as stereo
import numpy as np
from register import Review, register, rotation
from scene import build_scene

def save(path, data):
    tmp = path.with_suffix(".tmp")
    tmp.write_text(json.dumps(data,allow_nan=False,separators=(',',':')))
    tmp.replace(path)

def progress(phase, completed=0, total=0):
    save(Path("progress.json"), dict(phase=phase,completed=completed,total=total))

def protect(parent):
    # A terminated session cannot continue processing a scan in the background.
    while True:
        time.sleep(1)
        if os.getppid()!=parent:
            os._exit(1)

def matrix(row):
    return np.reshape(row["transform"],(4,4)).T

def orient(rooms,poses):
    # Align the dominant wall axes, not an arbitrary first wall. Preserve angled walls.
    votes = []
    floors = []
    for room,pose in zip(rooms,poses):
        for wall in room["walls"]:
            x = (pose @ matrix(wall))[:,0]
            votes.append(wall["dimensions"][0]*np.exp(4j*np.arctan2(x[2],x[0])))
        floors.append((pose @ matrix(room["floors"][0]))[1,3])
    yaw = -float(np.angle(sum(votes)))/4
    levels = []
    for i in sorted(range(len(floors)),key=floors.__getitem__):
        if not levels or floors[i]-floors[levels[-1][0]] > .20:
            levels.append([])
        levels[-1].append(i)
    for group in levels:
        target = float(np.median([floors[i] for i in group])) - min(floors)
        if group == levels[0]: target = 0.
        for i in group:
            poses[i][:3,:] = rotation(yaw) @ poses[i][:3,:]
            poses[i][1,3] += target-floors[i]
    return len(levels)

def join_cloud(poses):
    arrays = []
    for i,pose in enumerate(poses,1):
        path = Path(f"points-{i}.ply")
        with path.open("rb") as f:
            while f.readline() not in (b"end_header\n", b""):
                pass
            cloud = np.fromfile(f,dtype=stereo.POINT)
        cloud["xyz"] = np.einsum("ij,kj->ik",cloud["xyz"],pose[:3,:3]) + pose[:3,3]
        arrays.append(cloud)
        path.unlink()
    merged = np.concatenate(arrays)
    del arrays
    # Collapse overlapping observations in one metric grid after registration.
    _,idx = np.unique(stereo.voxel(merged["xyz"],.01),return_index=True)
    merged=merged[idx]
    stereo.write(Path("cloud.ply"),merged["xyz"],merged["rgb"])
    return merged

def main():
    with zipfile.ZipFile("capture.zip") as z:
        m = json.loads(z.read("manifest.json"))
        # Use the same one-based numbering as CaptureEngine.hasStructure.
        measured = [(plan,json.loads(z.read(plan["file"]))) for plan in m["roomPlans"]]
        measured = [(p,r) for p,r in measured if r.get("walls") or r.get("floors")]
        plans = m["roomPlans"] = [p for p,_ in measured]
        rooms = [r for _,r in measured]
        if not rooms or any(not r.get("walls") or not r.get("floors") or
                            len(r["floors"][0].get("polygonCorners",[]))<3 for r in rooms):
            raise Review("missing_floor_or_walls")
        if len(rooms)>12 or len(m["shots"])>1200:
            raise Review("capture_too_large")
        if len({p["segment"] for p in plans})!=len(plans):
            raise Review("ambiguous_plan_per_segment")
        segments = {p["segment"] for p in plans}
        shots = [s for s in m["shots"] if s.get("transform") and s.get("intrinsics")
                 and s["segment"] in segments]
        if any(s["width"]*s["height"]>40000000 for s in shots) or any(
                sum(s['width']*s['height'] for s in shots if s['segment']==seg)>950000000 for seg in segments):
            raise Review("capture_too_large")
        if any(sum(s["segment"]==key for s in shots)<3 for key in segments):
            raise Review("insufficient_camera_poses")
        for shot in shots:
            k = np.reshape(shot["intrinsics"],(3,3)).T
            r = matrix(shot)[:3,:3]
            if k[0,0] <= 0 or k[1,1] <= 0 or abs(np.linalg.det(k)) < 1e-6 or not np.allclose(
                    r.T @ r,np.eye(3),atol=.02) or np.linalg.det(r)<0:
                raise Review("invalid_camera_geometry")
        m["shots"] = shots
        progress("features",0,len(shots))
        poses,edges,metrics = register(z,m,Path.cwd(),progress)
        metrics["levels"] = orient(rooms,poses)
        metrics["posedPhotos"] = len(shots)
        metrics["sections"] = len(rooms)
        save(Path("alignment.json"),dict(frames=[p.tolist() for p in poses],links=edges,metrics=metrics))
        args = SimpleNamespace(threads=3,flow=False,pairs=6,focal=400,voxel=.010)
        support=[]
        for i in range(1,len(plans)+1):
            progress("stereo",i-1,len(plans))
            try:
                support.append(stereo.segment(z,m,i,Path.cwd(),args))
            except ValueError as error:
                raise Review("insufficient_stereo") from error
    progress("fusion")
    cloud = join_cloud(poses)
    metrics.update(points=len(cloud),stereoPairs=sum(s['pairs'] for s in support))
    progress("modeling")
    cameras = {i: [(pose @ np.reshape(s["transform"],(4,4)).T)[[0,2],3]
                   for s in shots if s["segment"]==plan["segment"]]
               for i,(plan,pose) in enumerate(zip(plans,poses))}
    scene = build_scene(rooms,poses,cloud,metrics,cameras)
    save(Path("scene.json"),scene)
    save(Path("report.json"),dict(metrics=metrics,support=support))
    progress("geometry_ready")

if __name__=="__main__":
    threading.Thread(target=protect,args=(os.getppid(),),daemon=True).start()
    try:
        main()
    except Review as issue:
        save(Path("progress.json"),dict(phase=str(issue),unconnected=getattr(issue,"unconnected",[])))
        sys.exit(2)
