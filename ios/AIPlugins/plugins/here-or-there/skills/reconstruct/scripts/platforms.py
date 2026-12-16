"""Optional overhead estimates from stair/return geometry and stereo edge support."""
import math
import numpy as np
from shapely import Polygon, Point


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


def return_flight(stair, observations, objects, walls, holes, footprint, xyz, level, box, details,
                  p, u, v, top, depth):
    """Estimate a turn only with repeated stair detection and a bounded shaft."""
    if abs(stair.y-stair.h/2-level)>.08 or not .28<stair.h<top-level-.65:return
    if abs(np.array([math.cos(stair.a),math.sin(stair.a)])@v)<.98:return
    if not any(o.kind=="stairs" and o.section!=stair.section and
               abs(o.h-stair.h)<.12 and abs(math.sin(o.a-stair.a))<.12 and
               np.linalg.norm(o.p-stair.p)<.28 for o in observations):return
    if abs((p-stair.p)@v-stair.w/2)>.19:return
    sides=[-(w.p-p)@u for w in walls if abs(np.array([math.cos(w.a),math.sin(w.a)])@v)>.99
           and .62<-(w.p-p)@u<1.35 and w.w>=depth-.18 and abs((w.p-p)@v-depth/2)<.22]
    if not sides:return
    width=min(sides)
    if abs(width-stair.d)>.25 or abs((p-stair.p)@u-width/2)>.17:return
    shaft=Polygon([p-u*i+v*j for i,j in [(0,0),(width,0),(width,depth),(0,depth)]])
    if shaft.intersection(footprint).area<shaft.area*.97:return
    if any(o.kind!="stairs" and o.footprint().intersection(shaft.buffer(-.06)).area>min(.09,o.w*o.d*.12) for o in objects):return
    if any(o.kind!="windows" and shaft.distance(Point(o.p))<.12 for o in holes):return
    returns=[w for w in walls if abs(w.w-width)<.15 and abs(w.h-(top-.13-level))<.12 and
             abs(np.array([math.cos(w.a),math.sin(w.a)])@u)>.99 and
             np.linalg.norm(w.p-p+u*width/2)<.15]
    if len(returns)!=1:return
    # Verify the rise direction at the entrance instead of trusting the sign
    # of a bounding box axis. Reject solid partitions or empty stereo data.
    near=xyz[(xyz[:,1]>level+.07)&(xyz[:,1]<top-.18)]
    delta=near[:,[0,2]]-p
    x=-(np.einsum('ij,j->i',delta,u))
    z=np.einsum('ij,j->i',delta,v)
    h=near[:,1]-level
    plane=(abs(z-(returns[0].p-p)@v)<.065)&(x>.10)&(x<width-.10)&(h>stair.h+.1)
    filled=np.histogram2d(x[plane],h[plane],bins=(4,6),range=((.1,width-.1),(stair.h+.1,top-level-.18)))[0]
    if np.count_nonzero(filled>=2)>=8:return
    start=(z<-.08)&(z>-stair.w)&(h<stair.h+.12)
    lower=h[start&(x>.02)&(x<width*.4)]
    higher=h[start&(x>width*.6)&(x<width-.02)]
    turn=h[(z>.05)&(z<depth*.4)&(x>.1)&(x<width-.1)]
    if min(len(lower),len(higher),len(turn))<18:return
    if np.median(higher)-np.median(lower)<.055 or np.count_nonzero(abs(turn-stair.h)<.08)<15:return
    lower_count=max(2,round(stair.h/.17))
    remaining=top-level-stair.h
    count=round(remaining/(stair.h/lower_count))
    landing=width*.8
    if not 4<=count<=19 or not .14<remaining/count<.21:return
    run=(depth-landing)/(count-1)
    if not .16<run<.36:return
    angle=math.atan2(u[1],u[0])
    for i in range(count):
        length=landing if i==count-1 else run
        start=i*run
        if i==0:
            # Bridge the measured seam where the two flights meet.
            start=min(0,stair.w/2-(p-stair.p)@v)
            length-=start
        center=p-u*width/2+v*(start+length/2)
        height=stair.h+remaining*(i+1)/count
        box('loft',center,level+(height-.024)/2,width-.09,height-.024,length,angle,0xdfd9ce)
        box('loft',center,level+height-.012,width-.09,.024,length,angle,0xb37d50)
    details.update(lowerSteps=lower_count,estimatedUpperSteps=count-1,landingCm=round(landing*100))
    return returns[0]


def post_center(xyz,level,y,corner,u,v):
    # A single band of bed or cupboard points is not an upright. Require
    # compact support at the same plan position across most of the height.
    samples=xyz[(xyz[:,1]>level+.22)&(xyz[:,1]<y-.12)]
    delta=samples[:,[0,2]]-corner
    chosen=(abs(np.einsum('ij,j->i',delta,u))<.15)&(abs(np.einsum('ij,j->i',delta,v))<.28)
    if chosen.sum()<60:return
    center=np.median(samples[chosen][:,[0,2]],axis=0)
    tight=np.linalg.norm(samples[chosen][:,[0,2]]-center,axis=1)<.075
    counts=np.histogram(samples[chosen,1][tight],np.linspace(level+.22,y-.12,9))[0]
    if (counts>=4).sum()>=7:return center


def add_platforms(objects, walls, footprint, xyz, level, box, metrics, observations=(), holes=()):
    turns = {}
    metrics.setdefault("platforms",[])
    metrics.setdefault("estimatedFlights",0)
    used = []
    for stair in (o for o in objects if o.kind=="stairs"):
        metrics["stairs"]+=1
        choices = list(candidates(stair,walls,footprint,xyz,level))
        if not choices:continue
        _,panel,p,u,v,y,width,depth = max(choices,key=lambda c:c[0])
        if any(other.intersects(panel) for other in used):continue
        used.append(panel)
        metrics["estimatedPlatforms"]+=1
        details=dict(widthCm=round(width*100),depthCm=round(depth*100),topCm=round((y+.13-level)*100))
        metrics["platforms"].append(details)
        entry=return_flight(stair,observations,objects,walls,holes,footprint,xyz,level,box,details,
                            p,u,v,y+.13,depth)
        if entry is not None:
            metrics["estimatedFlights"]+=1
            turns[stair]=(-u,entry)
        post=post_center(xyz,level,y,p+u*width,u,v)
        if post is not None and footprint.contains(Point(post)):
            details["estimatedPost"]=True
            box('loft',post,(level+y)/2,.07,y-level,.07,math.atan2(v[1],v[0]),0x574d46)
        # Never infer railing, furnishings or a traversable storey.
        angle = math.atan2(u[1],u[0])
        box('loft',p+u*width/2+v*depth/2,y+.052,width,.104,depth,angle,0xe2d9ce)
        count = math.ceil(depth/.18)
        for i in range(count):
            box('loft',p+u*width/2+v*depth*((i+.5)/count),y+.117,
                width,.026,depth/count-.002,angle,0xb57d51+(i%3)*0x040404)
    return turns
