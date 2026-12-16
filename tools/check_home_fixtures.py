"""Use the reconstruction venv to exercise the bundled Mac helper on synthetic scans only."""
from pathlib import Path
import hashlib
import json
import os
import sys
import shutil
import argparse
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
                              width=1280,height=864,orientation=1,tracking="normal",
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

    # L-shaped home rotated away from the cardinal axes. A repeated exterior
    # window line and return bound a single spurious extension.
    from shapely.affinity import rotate
    from shapely import box as rectangle
    from scene import trim_outline
    angle=.37
    def turn(shape):return rotate(shape,angle,origin=(0,0),use_radians=True)
    def boundary(k,x,z,w,section,axis=0):
        o=observation(k,x,z,1,w,2,.04)
        o.a=axis+angle
        o.p=np.array([[np.cos(angle),-np.sin(angle)],[np.sin(angle),np.cos(angle)]])@o.p
        o.section=section
        return o
    surface=turn(rectangle(-3,-4,4,1))
    main=turn(rectangle(-3,-4,4,0))
    edges=[boundary('wall',2,0,4,i) for i in (0,1)]+[boundary('wall',0,0,2,2,np.pi/2)]
    windows=[boundary('windows',2,0,2,i) for i in (0,1)]
    def trim(extra=None,occupied=False,other=False,missing=False,sampled=False):
        sections={0:main,1:surface if other else main,2:surface}
        spots=[boundary('camera',1,.5 if occupied else -2,.05,2).p]
        points=np.array([boundary('point',i/4,.55 if sampled else -1,.01,2).p for i in range(1,14)])
        return trim_outline(surface,sections,edges,([] if missing else windows)+(extra or []),
                            [],spots,points,dict(trimmedProjections=0,trimmedFloorM2=0))
    adjusted=trim()
    assert abs(adjusted.area-(surface.area-4))<.01
    assert abs(adjusted.length-surface.length)<.01
    for retained in [trim(occupied=True),trim(other=True),trim(missing=True),trim(sampled=True),
                     trim([boundary('doors',.6,0,.8,1)])]:
        assert abs(retained.area-surface.area)<1e-6

    # A repeated stair in a different orientation and height. No extension
    # without corroborated rise, and no passage through a solid partition.
    duplicate=observation("stairs",-.43,-.45,.35,.76,.7,.85)
    duplicate.section=1
    side.p[0]=1.1
    side.w=2.2
    far=observation("wall",1.1,-.90,1.8,2.2,3.6,.10)
    points=np.array([[-.4,.23,-.2],[-.4,.68,-.72],[.32,.7,-.43]]*20)
    blocked=np.array([[0,h,-q] for h in np.arange(.9,2.13,.1) for q in np.arange(.15,.8,.05)])
    for views,cloud,expect in [([stair,duplicate],np.vstack([samples,points]),1),
                               ([stair],np.vstack([samples,points]),0),
                               ([stair,duplicate],samples,0),
                               ([stair,duplicate],np.vstack([samples,points,blocked]),0)]:
        parts=[]
        metrics=dict(stairs=0,estimatedPlatforms=0)
        turns=add_platforms([stair],[side,end,tall,far],outline,cloud,0,
                            lambda *args:parts.append(args),metrics,views)
        assert metrics["estimatedPlatforms"]==1 and metrics["estimatedFlights"]==expect
        assert len(turns)==expect and all(p[0]=='loft' for p in parts)
        if expect:
            assert np.allclose(turns[stair][0],[0,-1]) and turns[stair][1] is end
            assert abs(max(p[2]+p[4]/2 for p in parts)-2.33)<1e-6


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
        # Never inject a developer venv. Simulate a damaged bundle only for
        # the failure case, without altering the installed app.
        worker = helper
        if name == "offline":
            worker = folder / "Helpers" / helper.name
            worker.parent.mkdir()
            shutil.copy2(helper, worker)
            (folder / "Frameworks").symlink_to(helper.parent.parent / "Frameworks")
        else:
            assert (helper.parent / "HereOrThereReconstruct").is_file()
        src = folder/"scan.zip"
        scan(src,seeds)
        run(worker,src,"needs_review" if reason else "saved",verify_exports=True)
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
            assert "blender" not in result
        assert not (folder/"Reconstructions/.work").exists()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("helper", type=Path)
    parser.add_argument("--write-fixtures", type=Path, help="Write the verified synthetic scans to a new directory for XCTest")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as root:
        tests(args.helper.resolve(),Path(root))
        if args.write_fixtures:
            args.write_fixtures.mkdir(mode=0o700)
            for name in ("pair", "isolated"):
                shutil.copyfile(Path(root)/name/"scan.zip", args.write_fixtures/(name+".zip"))
    print("All synthetic home tests passed")
