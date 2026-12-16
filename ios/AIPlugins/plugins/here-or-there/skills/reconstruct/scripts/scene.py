"""Metric architectural reconstruction from registered RoomPlan surfaces and stereo color."""
import math
import numpy as np
from scipy.spatial import cKDTree
from shapely import Polygon, union_all, get_parts, make_valid
from finishes import floors as floor_faces
from platforms import add_platforms
from fixtures import support_tops, fixture, appliance

PI=math.pi
def axis(angle):
    return np.array([math.cos(angle),math.sin(angle)])
def snap(angle):
    ortho=round(angle/(PI/2))*PI/2
    return ortho if abs(ortho-angle)<math.radians(8) else angle
def kind(row):
    cat=row.get("category",{})
    return cat if isinstance(cat,str) else next(iter(cat),"other")
def polygons(shape):
    return [part for part in get_parts(shape) if part.geom_type=="Polygon" and part.area>.0001]

class Observation:
    def __init__(self, row, transform, section):
        matrix=transform @ np.reshape(row["transform"],(4,4)).T
        self.p=matrix[[0,2],3]
        self.a=snap(math.atan2(matrix[2,0],matrix[0,0]))
        self.w,self.h,self.d=row["dimensions"]
        self.y=matrix[1,3]
        self.section=section
        self.kind=kind(row)
        self.attributes=row.get("attributes") or {}
        cat=row.get("category")
        self.closed = isinstance(cat,dict) and (cat.get("door") or {}).get("isOpen") is False
        self.score={"high":3,"medium":2}.get(kind({"category":row.get("confidence") or {}}),1)
    def footprint(self):
        u,v=axis(self.a)*self.w/2,axis(self.a+PI/2)*self.d/2
        return Polygon([self.p+x*u+z*v for x,z in [(-1,-1),(1,-1),(1,1),(-1,1)]])

def wall_groups(walls):
    # Cluster only nearly coplanar lines. Disjoint spans are merged separately.
    groups=[]
    for wall in sorted(walls,key=lambda w:-w.w):
        for group in groups:
            first=group[0]
            if abs(math.sin(first.a-wall.a))<.055 and abs((wall.p-first.p)@axis(first.a+PI/2))<.16:
                group.append(wall)
                break
        else: groups.append([wall])
    return groups

def distinct(objects):
    chosen=[]
    for item in sorted(objects,key=lambda obj:(-obj.score,-obj.w*obj.d)):
        poly=item.footprint()
        for other in chosen:
            if item.section==other.section or item.kind!=other.kind: continue
            if abs(item.y-other.y)>.4*max(item.h,other.h): continue
            q=other.footprint()
            if poly.intersection(q).area>.46*min(poly.area,q.area): break
        else: chosen.append(item)
    return chosen

def trim_outline(footprint, sections, walls, holes, objects, cameras, floor_points, metrics):
    """Remove a single-pass overrun only at a corroborated exterior wall.

    Work in each candidate wall's own axes. A perpendicular return splits a
    real wing from the unsupported part. Keep ambiguous space, including any
    walked, furnished, independently floored or accessible projection.
    """
    if len(sections)<3 or cameras is None or not len(cameras) or not len(floor_points):
        return footprint
    from shapely import Point, LineString, contains_xy
    from shapely.ops import split
    x,z,X,Z=footprint.bounds
    extent=math.hypot(X-x,Z-z)+1
    for group in wall_groups(walls):
        if len({w.section for w in group})<2:continue
        a=group[0].a
        u=axis(a)
        origin=np.average([w.p for w in group],axis=0,weights=[w.w for w in group])
        def parallel(w):return abs(math.sin(a-w.a))<.09
        def line(w):return LineString([w.p+t*axis(w.a)*w.w/2 for t in (-1,1)])
        for v in (axis(a+PI/2),-axis(a+PI/2)):
            def at(i,j):return origin+u*i+v*j
            half=Polygon([at(i,j) for i,j in [(-extent,0),(extent,0),(extent,extent),(-extent,extent)]])
            parts=polygons(footprint.intersection(half))
            # Only use returns starting at the boundary and reaching the far
            # edge, never slice through a room at an interior partition.
            for w in walls:
                if abs(math.cos(a-w.a))>.08:continue
                t=(w.p-origin)@v
                if t-w.w/2>.17 or t+w.w/2<.45:continue
                s=(w.p-origin)@u
                if footprint.contains(Point(at(s,t+w.w/2+.20))):continue
                divider=LineString([at(s,-1),at(s,extent)])
                parts=[piece for p in parts for piece in polygons(split(p,divider))]
            for part in parts:
                if part.area<.65 or part.area>footprint.area*.18 or part.interiors:continue
                coords=np.array(part.exterior.coords)-origin
                distance=coords@v
                width=np.ptp(coords@u)
                depth=distance.max()
                if depth<.45 or depth>3 or distance.min()>.01 or width<1.1:continue
                core=part.buffer(-.17)
                if core.is_empty:continue
                owners=[i for i,f in sections.items() if core.intersection(f).area>.04]
                if len(owners)!=1:continue
                if any(contains_xy(core,*np.asarray(cameras).T)):continue
                if any(o.footprint().intersects(core) for o in objects):continue
                if any(h.kind!="windows" and line(h).distance(part)<.13 for h in holes):continue
                if any(parallel(w) and (w.p-origin)@v>.32 and line(w).distance(core)<.19 and line(w).intersection(core.buffer(.22)).length>.18 for w in walls):continue
                # Verify a repeated window line and a mostly enclosed join.
                near=[w for w in group if w.section!=owners[0] and line(w).distance(part)<.19]
                if len({w.section for w in near})<2:continue
                if len({h.section for h in holes if h.kind=="windows" and parallel(h)
                        and abs((h.p-origin)@v)<.18 and line(h).distance(part)<.19})<2:continue
                join=LineString([at(i,0) for i in [min(coords@u),max(coords@u)]])
                covered=union_all([line(w).buffer(.18,cap_style="flat") for w in group])
                if join.intersection(covered).length<width*.65:continue
                # A few outlier points near the wall are typical stereo noise.
                samples=floor_points[contains_xy(core,*floor_points.T)]
                samples=samples[(samples-origin)@v>min(.32,depth*.4)]
                if len(samples)>=5 and len(np.unique(np.floor(samples/.2),axis=0))>=3:continue
                # Millimetre grid prevents a zero-width remnant of the old
                # boundary from producing a long, detached base trim mesh.
                kept=footprint.difference(part,grid_size=.001)
                if len(polygons(kept))!=len(polygons(footprint)) or not kept.is_valid:continue
                metrics["trimmedFloorM2"]=round(metrics["trimmedFloorM2"]+footprint.area-kept.area,2)
                metrics["trimmedProjections"]+=1
                footprint=kept
    return footprint


def build_scene(rooms,poses,cloud,metrics,cameras=None):
    boxes,triangles,items=[],[],[]
    metrics.update(trimmedProjections=0,trimmedFloorM2=0,estimatedFlights=0,platforms=[],finishRegions=0,unsampledRegions=0,stairs=0,estimatedPlatforms=0,
                   fittedSupports=0,wideApplianceGroups=0,closedDoors=0,openings=0,windows=0)
    component=0
    xyz=cloud['xyz'][::4].astype(float)
    rgb=cloud['rgb'][::4]
    tree=cKDTree(xyz[:,[0,2]])
    def box(layer,p,y,w,h,d,a,color):
        if min(w,h,d)<.001: return
        boxes.append(dict(layer=layer,component=component,center=[*map(float,[p[0],y,p[1]])],size=[float(w),float(h),float(d)],
                          yaw=-float(a),color=color))
    def tint(indices,base,blend=.38):
        if len(indices)<20: return base
        prior=np.array([base>>16,(base>>8)&255,base&255])
        sample=np.median(rgb[indices],axis=0)
        color=np.clip(np.rint(prior*(1-blend)+sample*blend),25,242).astype(int)
        return int((color[0]<<16)+(color[1]<<8)+color[2])
    def shell(p,y,w,h,d,a,color,level,glass=False):
        for bottom,top,layer in [(y-h/2,min(level+.97,y+h/2),'low'),(max(level+.97,y-h/2),y+h/2,'upper')]:
            if top-bottom>.001:
                box(layer+('Glass' if glass else ''),p,(bottom+top)/2,w,top-bottom,d,a,color)

    def layout(level,walks):
        nonlocal component
        component+=1
        floors,walls,holes,objects=[],[],[],[]
        sections={}
        for index,room,t in walks:
            first=len(floors)
            def find(key): return [Observation(row,t,index) for row in room.get(key,[])]
            walls.extend(find("walls"))
            for k in ["doors","openings","windows"]:
                for h in find(k):
                    h.kind=k
                    holes.append(h)
            objects.extend(obj for obj in find("objects") if min(obj.h,obj.w,obj.d)>.025)
            for floor in room["floors"]:
                f=t @ np.reshape(floor["transform"],(4,4)).T
                points=np.array(floor["polygonCorners"]) @ f[:3,:3].T + f[:3,3]
                floors.extend(polygons(make_valid(Polygon(points[:,[0,2]]))))
            sections[index]=union_all(floors[first:])
        if not floors: raise ValueError("empty floor")
        footprint=union_all(floors).buffer(.045,join_style="mitre").buffer(-.045,join_style="mitre").simplify(.028)
        views=[p for i in sections for p in cameras.get(i,[])] if cameras else []
        footprint=trim_outline(footprint,sections,walls,holes,objects,views,
                               xyz[abs(xyz[:,1]-level)<.10][:,[0,2]],metrics)
        triangles.extend(floor_faces(footprint,walls,level,xyz,rgb,metrics))
        for slab in polygons(footprint):
            for ring in [slab.exterior,*slab.interiors]:
                for a,b in zip(ring.coords, list(ring.coords)[1:]):
                    delta=np.subtract(b,a)
                    box("base",np.add(a,b)/2,level-.065,np.linalg.norm(delta)+.003,.13,.028,math.atan2(delta[1],delta[0]),0x9c8874)
        candidates=distinct(objects)
        component+=1
        turns=add_platforms(candidates,walls,footprint,xyz,level,box,metrics,objects,holes)
        # A single low return at a verified turn is a stair envelope, not a
        # cross-wall. Retain the source observation in the unmodified scan.
        entries={entry for direction,entry in turns.values()}
        for group in wall_groups([w for w in walls if w not in entries]):
            component+=1
            a=group[0].a
            u,v=axis(a),axis(a+PI/2)
            offset=np.average([w.p@v for w in group],weights=[w.w for w in group])
            # Only bridge small scan seams. Respect any measured cutout, even if
            # another pass detected a solid panel over that opening.
            intervals=sorted((w.p@u-w.w/2,w.p@u+w.w/2,w.h) for w in group)
            spans=[]
            for l,r,h in intervals:
                if spans and l<spans[-1][1]+.10:
                    spans[-1][1]=max(spans[-1][1],r)
                else: spans.append([l,r])
            for l,r in spans:
                if r-l<.12: continue
                local=[(x,y,h) for x,y,h in intervals if y>l and x<r]
                cutouts=[]
                for hole in sorted(holes,key=lambda o:(o.kind!="doors",-o.w)):
                    if abs(math.sin(hole.a-a))>.15 or abs(hole.p@v-offset)>.205:continue
                    start=max(l,hole.p@u-hole.w/2)
                    end=min(r,hole.p@u+hole.w/2)
                    if end-start<.4*hole.w:continue
                    if any(min(end,y)-max(start,x)>.5*(end-start) for x,y,_ in cutouts):continue
                    cutouts.append((start,end,hole))
                def panel(x0,x1,bottom,top,depth=.105,color=0xeee8de,glass=False):
                    shell(u*((x0+x1)/2)+v*offset,(bottom+top)/2,x1-x0,top-bottom,depth,a,color,level,glass)
                stops=sorted({l,r,*[p for x,y,_ in cutouts for p in (x,y)],*[p for x,y,_ in local for p in (x,y)]})
                for x,y in zip(stops,stops[1:]):
                    mid=(x+y)/2
                    high=level+max([h for x0,x1,h in local if x0<=mid<=x1] or [min(t[2] for t in local)])
                    opening=next((o for start,end,o in cutouts if start<=mid<=end),None)
                    if not opening:
                        panel(x,y,level,high)
                        panel(x,y,level,level+.063,.122,0xb1a292)
                    else:
                        low=max(level,opening.y-opening.h/2) if opening.kind=="windows" else level
                        top=min(high,opening.y+opening.h/2)
                        panel(x,y,level,low)
                        panel(x,y,top,high)
                        if opening.kind=="windows":
                            panel(x,y,low,top,.015,0xa8cbd3,True)
                            panel(x,y,low,low+.035,.14,0x66767a)
                for x,y,o in cutouts:
                    key="windows" if o.kind=="windows" else "openings"
                    metrics[key]+=1
                    if o.kind=="openings":continue
                    low=max(level,o.y-o.h/2) if o.kind=="windows" else level
                    top=o.y+o.h/2
                    color=0x657477 if o.kind=="windows" else 0xaa927a
                    for p in (x,y):panel(p-.022,p+.022,low,top,.13,color)
                    panel(x,y,top-.045,top,.13,color)
                    if o.kind=="doors" and o.closed and y-x>.25:
                        metrics["closedDoors"]+=1
                        if y-x<1.45:
                            panel(x+.025,y-.025,low+.012,top-.045,.041,0x95775d)
                            panel(y-.22,y-.075,low+.93,low+.954,.102,0x76654e)
                        else:
                            panel(x+.025,y-.025,low+.012,top-.045,.022,0x9db9bb,True)
                            panel((x+y)/2-.019,(x+y)/2+.019,low,top,.06,0x6a7173)
                        panel(x,y,low,low+.014,.145,0x887768)
                    if o.kind=="windows" and y-x>1.35:
                        panel((x+y)/2-.018,(x+y)/2+.018,low,top,.06,color)
        metrics["observations"]=metrics.get("observations",0)+len(objects)
        metrics["distinctObjects"]=metrics.get("distinctObjects",0)+len(candidates)
        supports=support_tops(candidates)
        for obj in candidates:
            component+=1
            a,p,y,w,h,d,k=obj.a,obj.p,obj.y,obj.w,obj.h,obj.d,obj.kind
            bottom=max(level,y-h/2)
            if bottom-level<.05:bottom=level
            u,v=axis(a),axis(a+PI/2)
            nearby=np.asarray(tree.query_ball_point(p,math.hypot(w,d)*.55),dtype=int)
            q=xyz[nearby]
            rel=q[:,[0,2]]-p
            inside=(abs(np.einsum("ij,j->i",rel,u))<w/2+.04)&(abs(np.einsum("ij,j->i",rel,v))<d/2+.04)&(abs(q[:,1]-y)<.51*h)&(q[:,1]>level+.09)
            if obj in supports and k in ("sink","stove"):
                # Keep detected insets visible when two passes disagree slightly
                # on the top elevation of the supporting counter.
                y=max(y,supports[obj]-h/2+(.012 if k=="sink" else .025))
            elif obj in supports:
                k='fitted'
                metrics["fittedSupports"]+=1
            if k=='storage':
                k={"shelf":"shelf","wardrobe":"wardrobe","closet":"wardrobe"}.get(obj.attributes.get("StorageType"),"cabinet")
            if k=='table' and obj.attributes.get("TableType")=='desk':k='desk'
            if k in ('refrigerator','washerDryer','television','dishwasher'):
                if bottom-level>.26:
                    appliance(box,k,'upper' if bottom-level>1.15 else 'fixed',p,u,v,a,y,w,h,d)
                    continue
                if k=='washerDryer' and w>1.05:metrics["wideApplianceGroups"]+=1
                k={'washerDryer':'laundry','refrigerator':'fridge'}.get(k,'appliance')
            prior={'sofa':0xdfd3be,'bed':0xafbbc4,'chair':0x574e46,'table':0xc69770,'desk':0xb39172,
                   'appliance':0xaeb8bb,'fridge':0xa2a4a8,'laundry':0xeae9e7,'shelf':0xb38c68}.get(k,0xe4ded3)
            sample=nearby[inside]
            if k in ('table','desk','cabinet','fitted'):
                surface=nearby[inside & (abs(q[:,1]-(y+h/2))<.05)]
                if len(surface)>30:sample=surface
            color=tint(sample,prior,.67 if len(sample)>100 else .38)
            layer='upper' if bottom-level>1.15 else 'fixed'
            if k=='stairs':
                if obj in turns:v=turns[obj][0]
                steps=max(2,min(24,round(h/.17)))
                for j in range(steps):
                    height=h*(j+1)/steps
                    pos=p+v*d*((j+.5)/steps-.5)
                    box('fixed',pos,bottom+(height-.024)/2,w,height-.024,d/steps,a,0xdfd9ce)
                    box('fixed',pos,bottom+height-.012,w,.024,d/steps+.008,a,0xb37d50)
            elif k in ('fitted','sink','stove','oven','toilet','bathtub','fireplace'):
                fixture(box,k,layer,p,u,v,a,y,w,h,d,color)
            elif bottom-level>.26:
                box(layer,p,y,w,h,d,a,color)
                for j in range(max(1,round(w/.5))):
                    count=max(1,round(w/.5))
                    box(layer,p+v*(d/2+.008)+u*w*((j+.5)/count-.5),y,w/count-.01,h-.01,.016,a,0xeeeae3)
            else:
                if k not in ('bed','sofa','table','desk','shelf','cabinet','wardrobe','appliance','laundry','fridge','rug','chair'):k='other'
                items.append(dict(kind=k,center=[float(p[0]),float(bottom),float(p[1])],size=[w,h,d],yaw=-a,color=color))
        metrics["floorAreaM2"]=round(metrics.get("floorAreaM2",0)+footprint.area,2)
    levels={}
    for i,(room,t) in enumerate(zip(rooms,poses)):
        y=round(float((t@np.reshape(room["floors"][0]["transform"],(4,4)).T)[1,3]),3)
        levels.setdefault(y,[]).append((i,room,t))
    for level,walks in levels.items():layout(level,walks)
    metrics["movableObjects"]=len(items)
    metrics["reviewFlags"]=[]
    if metrics["trimmedProjections"]:metrics["reviewFlags"].append("verify_floor_outline")
    if metrics["estimatedFlights"]:metrics["reviewFlags"].append("verify_inferred_flight")
    if metrics["stairs"]:metrics["reviewFlags"].append("verify_stair_extent")
    if metrics["estimatedPlatforms"]:metrics["reviewFlags"].append("verify_estimated_platform")
    if metrics["unsampledRegions"]:metrics["reviewFlags"].append("unobserved_finishes")
    if metrics["fittedSupports"]:metrics["reviewFlags"].append("verify_fixture_supports")
    if metrics["wideApplianceGroups"]:metrics["reviewFlags"].append("verify_appliance_count")
    if metrics["closedDoors"]:metrics["reviewFlags"].append("verify_door_state")
    return dict(boxes=boxes,triangles=triangles,items=items)
