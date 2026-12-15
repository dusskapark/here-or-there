"""Recognize fitted assemblies from measured contacts, keeping loose objects separate."""


def attached(obj, base):
    # No assumptions about room names. Require a fixture directly above
    # or inset into its support, not just a neighbouring cabinet.
    return base.kind in ("storage","table") and (
        obj.kind in ("sink","stove") and
        -.10 < base.y+base.h/2-(obj.y-obj.h/2) < min(.35,obj.h+.11) and
        base.footprint().intersection(obj.footprint()).area > .45*obj.w*obj.d
        )


def support_tops(objects):
    result={}
    for obj in objects:
        if obj.kind not in ("sink","stove"):
            continue
        matches = [base for base in objects if attached(obj,base)]
        if not matches:continue
        base = max(matches,key=lambda b:b.footprint().intersection(obj.footprint()).area)
        result[base] = base.y+base.h/2
        result[obj] = result[base]
    return result


def fixture(box, k, layer, p, u, v, a, y, w, h, d, color):
    metal, dark, white = 0x90969a,0x343535,0xf4f0e9
    def part(x,z,mid,sx,sy,sz,paint):
        box(layer,p+u*x+v*z,mid,sx,sy,sz,a,paint)
    top,bottom = y+h/2,y-h/2
    if k=="fitted":
        part(0,0,y-.016,w,h-.032,d-.02,color)
        part(0,0,top-.016,w,.032,d,0xd4c9b8)
        n = max(1,round(w/.52))
        for j in range(n):
            x = ((j+.5)/n-.5)*w
            part(x,d/2-.009,y+.021,w/n-.008,h-.125,.018,0xd6cfc4)
            part(x,d/2-.005,top-.092,min(.18,w/n*.48),.014,.025,0x5b5550)
        part(0,d*.44,bottom+.04,w,.08,.02,0x685e55)
    elif k=="sink":
        part(0,0,y,w,h,d,white)
        part(0,0,top+.003,w*.81,.006,d*.68,0x83949a)
        part(0,0,top+.007,w*.70,.004,d*.55,0xabbabf)
        part(0,-d*.43,top+.10,.032,.2,.035,metal)
        part(0,-d*.29,top+.19,.032,.024,d*.30,metal)
    elif k=="toilet":
        part(0,-d*.355,y,w,h,d*.29,white)
        part(0,d*.08,bottom+h*.22,w*.75,h*.44,d*.57,0xe7e3dd)
        part(0,d*.14,bottom+h*.47,w,h*.13,d*.71,white)
        part(0,d*.14,bottom+h*.54,w*.80,.018,d*.56,0xd3dbdd)
    elif k=="oven":
        part(0,0,y,w,h,d,dark)
        part(0,d*.50,y-.03,w*.86,h*.65,.012,0x212329)
        part(0,d*.51,top-.09,w*.84,.026,.025,metal)
        part(0,d*.50,top-.04,w,.046,.016,0x777877)
    elif k=="stove":
        part(0,0,y,w,h,d,dark)
        for x in [-w*.24,w*.24]:
            for z in [-d*.24,d*.24]:
                part(x,z,top+.002,w*.32,.004,d*.32,0x48494d)
    elif k=="bathtub":
        part(0,0,y,w,h,d,white)
        part(0,0,top+.002,w*.88,.004,d*.78,0xc4d5d7)
    else:
        part(0,0,y,w,h,d,color)


def appliance(box, kind, layer, p, u, v, a, y, w, h, d):
    # The number of machines within a wide detection is unknown.
    if kind=="television":
        box(layer,p,y,w,h,d,a,0x302f31)
        box(layer,p+v*d*.50,y,w*.97,h*.93,.006,a,0x1d2026)
    else:
        box(layer,p,y,w,h,d,a,0xb3b0a9)
        box(layer,p+v*(d/2),y+h*.34,w*.96,h*.14,.01,a,0x606369)
