"""Use the reconstruction venv to exercise the bundled Mac helper on synthetic scans only."""
from pathlib import Path
import hashlib
import json
import os
import sys
import tempfile
import zipfile
import cv2 as cv
import numpy as np
from test_reconstruction import run

sys.path.insert(0, str(Path(__file__).resolve().parents[1] /
                       'ios/AIPlugins/plugins/here-or-there/skills/reconstruct/scripts'))
from register import Review, solve_graph
from scene import Observation
from platforms import add_platforms
from fixtures import support_tops
from finishes import floors
from shapely import Polygon


def scan(output, seeds):
    # A camera sliding parallel to two textured planes 2 m and 3 m away.
    # Different scan origins and opposite plan/photo order exercise registration.
    files = {}
    plans, shots = [], []

    def encode(value):
        return json.dumps(value).encode()

    def pose(x, y, z):
        return [1,0,0,0, 0,1,0,0, 0,0,1,0, x,y,z,1]

    for i, seed in enumerate(seeds):
        segment = f'walk-{8+i*7}'
        origin = i * 1.25
        room = {
            "walls":[dict(identifier="w", dimensions=[5,2.8,0], transform=pose(origin,1.4,-3))],
            "floors":[dict(transform=[1,0,0,0,0,0,-1,0,0,1,0,0,origin,0,-1,1],
                           polygonCorners=[[-2.5,2,0],[2.5,2,0],[2.5,-2,0],[-2.5,-2,0]])],
            "objects":[dict(category="chair", dimensions=[.6,.9,.6],transform=pose(origin,.45,-2))]
        }
        plan = f"rooms/{segment}.json"
        files[plan] = encode(room)
        plans.insert(0, dict(file=plan, segment=segment))
        rng = np.random.default_rng(seed)
        field = cv.GaussianBlur(rng.integers(0,256,(864,2400),np.uint8),(5,5),.95)
        front = cv.GaussianBlur(rng.integers(0,256,(360,390),np.uint8),(5,5),1.2)
        for j in range(-3,4):
            key = f"{segment}-{j+3}"
            photo, thumb = f"photos/{key}.jpg", f"thumbnails/{key}.jpg"
            start = 560 + 60*j
            pixels = field[:,start:start+1280].copy()
            x = 455-90*j
            pixels[240:600,x:x+390] = front
            files[photo] = cv.imencode(".jpg", pixels)[1].tobytes()
            files[thumb] = cv.imencode(".jpg", cv.resize(pixels, (160,108)))[1].tobytes()
            shots.append(dict(segment=segment, id=key, photo=photo, thumbnail=thumb,
                              width=1280,height=864,orientation=1,
                              transform=pose(origin+j*.18,1.4,0),
                              intrinsics=[1000,0,0,0,1000,0,640,432,1]))
    files["manifest.json"] = encode(dict(schemaVersion=1,name="Studio",roomPlans=plans,shots=shots))
    files["checksums.json"] = encode({k:hashlib.sha256(v).hexdigest() for k,v in files.items()})
    with zipfile.ZipFile(output, "w") as z:
        for key,value in files.items():
            z.writestr(key, value)


def detail_tests():
    def observation(kind, x, z, y, w, h, d):
        return Observation(dict(category=kind,dimensions=[w,h,d],
            transform=[1,0,0,0,0,1,0,0,0,0,1,0,x,y,z,1]),np.eye(4),0)
    cabinet=observation("storage",1.8,-.4,.45,1.6,.9,.55)
    sink=observation("sink",1.7,-.4,.85,.55,.15,.43)
    table=observation("table",.22,-.4,.44,1.2,.88,.55)
    tops = support_tops([cabinet,sink,table])
    assert set(tops)=={cabinet,sink} and tops[sink]==.9
    assert not support_tops([table,sink])
    outline = Polygon([(-2,-2),(5,-2),(5,4),(-2,4)],
                      holes=[[(3,-1),(4,-1),(4,0),(3,0)]])
    stats=dict(finishRegions=0,unsampledRegions=0)
    empty = np.empty((0,3))
    tr = floors(outline,[],0,empty,empty,stats)
    assert abs(sum(Polygon(np.array(t['points'])[:,[0,2]]).area for t in tr)-outline.area)<1e-6
    assert stats["unsampledRegions"]==1
    # Different orientation and dimensions, with deliberate false positives.
    stair=observation("stairs",-.4,-.45,.35,.76,.7,.85)
    side=observation("wall",1,0,1.1,2,2.2,.08)
    end=observation("wall",0,-.45,1.1,.9,2.2,.08)
    end.a=np.pi/2
    tall=observation("wall",1,2.75,1.8,4,3.6,.12)
    samples=np.array([[x,2.2,z] for x in [.05,.6,1.,1.5] for z in np.arange(.01,1.8,.024)])
    for walls,cloud,expect in [([side,end,tall],samples,1),([side,tall],samples,0),
                               ([side,end,tall],empty,0),([side,end],samples,0)]:
        parts=[]
        metrics=dict(stairs=0,estimatedPlatforms=0)
        add_platforms([stair],walls,outline,cloud,0,lambda *args:parts.append(args),metrics)
        assert metrics["estimatedPlatforms"]==expect
        assert bool(parts)==bool(expect)
        assert all(p[0]=="loft" for p in parts)


def tests(helper, root):
    detail_tests()
    a = np.eye(4)
    a[0,3] = .7
    poses, stats = solve_graph(4, [(7,1,0,a),(12,1,2,a),(20,2,3,a)])
    assert np.allclose(poses[3],a) and stats["cycleCount"] == 0
    try:
        solve_graph(3, [(6,0,1,a),(8,1,2,a),(4,0,2,a)])
    except Review as err:
        assert str(err) == "inconsistent_loop"
    else:
        raise AssertionError("inconsistent loop accepted")
    for name,seeds,reason in [("one",[31],None), ("pair",[59,59],None),
                              ("isolated",[59,42],"unconnected_sections"),
                              ("offline",[9,10],"engine_unavailable")]:
        print("Test",name)
        folder = root/name
        folder.mkdir(mode=0o700)
        os.environ["HERE_OR_THERE_TEST_ROOT"] = str(folder)
        if name != "offline":
            (folder/"Engines").mkdir()
            (folder/"Engines/reconstruction-v1").symlink_to(sys.prefix)
        src = folder/"scan.zip"
        scan(src,seeds)
        run(helper,src,"needs_review" if reason else "saved",verify_exports=True)
        result = json.loads(next(folder.glob("Reconstructions/*/result.json")).read_text())
        if reason:
            assert result["reason"] == reason
            if name == "isolated":
                assert result["unconnected"] == [2]
        else:
            m = result["metrics"]
            assert m["distinctObjects"] == 1 and m["observations"] == len(seeds)
            assert abs(m["floorAreaM2"]-20) < .2
            assert m["acceptedLinks"] == len(seeds)-1
            assert "blender" in result
        assert not (folder/"Reconstructions/.work").exists()


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as root:
        tests(Path(sys.argv[1]).resolve(),Path(root))
    print("All synthetic home tests passed")
