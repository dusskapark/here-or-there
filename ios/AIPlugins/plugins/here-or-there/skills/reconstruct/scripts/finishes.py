"""Subdivide only measured floor surfaces. Finish patterns are illustrative."""
import math
import numpy as np
from shapely import (LineString, box, contains_xy, constrained_delaunay_triangles,
                     get_parts, intersection, polygonize, union_all)


def regions(footprint, walls):
    lines = [footprint.boundary]
    for w in walls:
        vector = np.array([math.cos(w.a),math.sin(w.a)])*(w.w/2+.16)
        lines.append(LineString([w.p-vector,w.p+vector]))
    if len(lines)>350:
        return [footprint]
    pieces = get_parts(polygonize(get_parts(union_all(lines))))
    areas = [part for part in pieces if footprint.covers(part.representative_point())]
    main = [part for part in areas if part.area >= .7]
    if not main or len(main)>64:
        return [footprint]
    # Duplicate wall passes leave thin strips. Attach them to a neighbouring surface.
    for sliver in sorted((part for part in areas if part.area<.7),key=lambda s:-s.area):
        if sliver.area < .00001:
            continue
        idx = min(range(len(main)),key=lambda i:main[i].distance(sliver.representative_point()))
        main[idx] = main[idx].union(sliver)
    if abs(sum(region.area for region in main)-footprint.area)>.001:
        return [footprint]
    return main


def floors(footprint, walls, level, xyz, rgb, metrics):
    indices = np.flatnonzero(abs(xyz[:,1]-level)<.065)
    points = xyz[indices][:,[0,2]]
    colors = rgb[indices]
    result = []
    fallback = 0
    def tile(polygon, shade):
        shade = np.clip(np.rint(shade),30,245).astype(int)
        value = int(shade[0]*65536+shade[1]*256+shade[2])
        for face in get_parts(constrained_delaunay_triangles(polygon)):
            if face.area<1e-8: continue
            vertices = [[x,level,z] for x,z in list(face.exterior.coords)[:3]]
            result.append(dict(points=vertices,color=value))

    for room in regions(footprint,walls):
        inner = room.buffer(-.09)
        valid = contains_xy(inner,points[:,0],points[:,1])
        cells,ids = np.unique(np.floor(points[valid]/.12),axis=0,return_index=True)
        measured = len(cells) >= max(16,room.area*2)
        if measured:
            sample = np.median(colors[valid][ids],axis=0)
            warm = sample[0]-sample[2] > 39 and sample[0]>sample[1]*1.17
            neutral = [184,133,95] if warm else [230,220,204]
            base = sample*.46+np.array(neutral)*.54
        else:
            base = np.array([214,201,181])
            warm = False
            fallback+=1
        metrics["finishRegions"]+=1
        if not measured or room.area>140 or len(result)>10500:
            tile(room,base)
            continue
        # Clip the courses to the original boundaries, preserving holes and diagonals.
        w,d = (1.32,.19) if warm else (.63,.63)
        x0,z0,x1,z1 = room.bounds
        if (x1-x0)*(z1-z0)/(w*d)>2500:
            tile(room,base)
            continue
        shapes = []
        for j in range(math.ceil((z1-z0)/d)):
            start = x0-(j%3)*w/3 if warm else x0
            for i in range(math.ceil((x1-start)/w)):
                x,z = start+i*w,z0+j*d
                shapes.append(box(x,z,x+w,z+d))
        rng = np.random.default_rng(0)
        for shape in intersection(room,shapes):
            if shape.area>1e-8:
                tile(shape,base+rng.uniform(-9 if warm else -4,9 if warm else 4))
    metrics["unsampledRegions"]+=fallback
    return result
