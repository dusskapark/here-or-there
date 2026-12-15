"""Optional overhead estimates from stair/return geometry and stereo edge support."""
import math
import numpy as np
from shapely import Polygon


def candidates(stair, walls, footprint, xyz, level):
    # A short divider beside a stair, a matching cross return and a taller
    # enclosing space are all required. Stair detection by itself is ambiguous.
    for side in walls:
        if not (1.65<side.h<3.3 and 1.15<side.w<6):
            continue
        along = np.array([math.cos(side.a), math.sin(side.a)])
        sign = 1 if (side.p-stair.p)@along > 0 else -1
        along *= sign
        edge = side.p-along*side.w/2
        across = np.array([-along[1],along[0]])
        if (edge-stair.p)@across<0: across *= -1
        gap = (edge-stair.p)@along
        if not (-.18<gap<1.1 and .14<(edge-stair.p)@across<1.2):continue
        if not any(.48<ret.w<2 and abs(side.h-ret.h)<.12 and
                   abs(math.cos(ret.a-side.a))<.1 and
                   np.linalg.norm(ret.p+across*ret.w/2-edge)<.18 for ret in walls):
            continue
        if not any(w.h>side.h+.8 and np.linalg.norm(w.p-side.p)<side.w+1.5 for w in walls):
            continue
        low = level+side.h
        band = xyz[abs(xyz[:,1]-low)<.105][:,[0,2]]-edge
        lateral = np.einsum('ij,j->i',band,across)
        depth = np.einsum('ij,j->i',band,along)
        sample = lateral[(abs(depth)<.26)&(lateral>0)&(lateral<5)]
        if len(sample)<36:continue
        # Stop at the first unsupported 30 cm gap rather than extending to a distant wall.
        support = np.histogram(sample,np.arange(0,5.1,.1))[0]
        end = 0
        for i,n in enumerate(support):
            if i-end>=3:break
            if n>=1:end=i+1
        if end<10 or np.count_nonzero(support[:end]) < end*.63:continue
        span = end*.1
        # An upright at the end of the horizontal return is a stronger stop
        # than a handful of points crossing to another room.
        below = xyz[(xyz[:,1]>low-.85)&(xyz[:,1]<low-.12)][:,[0,2]]-edge
        front = below[abs(np.einsum('ij,j->i',below,along))<.3]
        posts = np.histogram(np.einsum('ij,j->i',front,across),np.arange(0,5.1,.1))[0]
        peaks = [i for i in range(max(10,int(end*.6)),end)
                 if posts[i]>40 and posts[i]>4*max(1,np.median(posts[:end]))]
        if peaks:
            span = (max(peaks,key=lambda i:posts[i])+.5)*.1
        # Require independent returns behind the front edge.
        inside = (lateral>.15)&(lateral<span-.1)&(depth>.3)&(depth<side.w+.08)
        if len(np.unique((depth[inside]*5).astype(int)))<3: continue
        for width in np.arange(span,.99,-.10):
            panel = Polygon([edge+across*u+along*v for u,v in
                            ((0,0),(width,0),(width,side.w),(0,side.w))])
            if panel.area>16 or footprint.intersection(panel).area<.96*panel.area:continue
            yield (len(sample),panel,edge,across,along,low,width,side.w)
            break


def add_platforms(objects, walls, footprint, xyz, level, box, metrics):
    used = []
    for stair in (o for o in objects if o.kind=="stairs"):
        metrics["stairs"]+=1
        choices = list(candidates(stair,walls,footprint,xyz,level))
        if not choices:continue
        _,panel,p,u,v,y,width,depth = max(choices,key=lambda c:c[0])
        if any(other.intersects(panel) for other in used):continue
        used.append(panel)
        metrics["estimatedPlatforms"]+=1
        # Only the observed underside and extent are supported. No invented
        # staircase continuation, railing, furnishings or traversable storey.
        angle = math.atan2(u[1],u[0])
        box('loft',p+u*width/2+v*depth/2,y+.052,width,.104,depth,angle,0xe2d9ce)
        count = math.ceil(depth/.18)
        for i in range(count):
            box('loft',p+u*width/2+v*depth*((i+.5)/count),y+.117,
                width,.026,depth/count-.002,angle,0xb57d51+(i%3)*0x040404)
