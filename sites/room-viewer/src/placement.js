import * as T from 'three'

const radians = T.MathUtils.degToRad
// A floor rectangle uses local X and Z as its two separating axes.
// As in THREE, positive yaw turns the X axis towards -Z.
function rectangle(x,z,w,d,angle=0) {
  const c = Math.cos(radians(angle)), s = Math.sin(radians(angle))
  return {x,z,w:w/2,d:d/2,u:[c,-s],v:[s,c]}
}
const footprint = item => rectangle(item.x,item.z,item.width/100,item.depth/100,item.angle)
const axisX = [1,0], axisZ = [0,1]
const dot = (a,b)=>a[0]*b[0]+a[1]*b[1]
const radius = (a,axis)=>a.w*Math.abs(dot(a.u,axis))+a.d*Math.abs(dot(a.v,axis))
const tolerance = .0005 // ignore rounding errors when faces touch
function intersects(a,b) {
  const delta = [b.x-a.x,b.z-a.z]
  return [a.u,a.v,b.u,b.v].every(axis=>
    Math.abs(dot(delta,axis))+tolerance < radius(a,axis)+radius(b,axis))
}

function onFloor(rect,polygons) {
  if (!polygons?.length) return true
  const corners=[[-1,-1],[1,-1],[1,1],[-1,1]].map(([u,v])=>({
    x:rect.x+u*rect.w*rect.u[0]+v*rect.d*rect.v[0],
    z:rect.z+u*rect.w*rect.u[1]+v*rect.d*rect.v[1]
  }))
  function contains(p,poly) {
    let inside=false
    for(let i=0,j=poly.length-1;i<poly.length;j=i++) {
      const a=poly[i],b=poly[j],dx=b.x-a.x,dz=b.z-a.z
      const t=T.MathUtils.clamp(((p.x-a.x)*dx+(p.z-a.z)*dz)/(dx*dx+dz*dz||1),0,1)
      if ((a.x+t*dx-p.x)**2+(a.z+t*dz-p.z)**2<tolerance**2) return true
      if((a.z>p.z)!==(b.z>p.z) && p.x<a.x+(p.z-a.z)*dx/dz) inside=!inside
    }
    return inside
  }
  if (![...corners,rect].every(p=>polygons.some(poly=>contains(p,poly)))) return false
  for (const poly of polygons) {
    for (let i=0;i<poly.length;i++) {
      const a=poly[i],b=poly[(i+1)%poly.length]
      let start=0,end=1
      for(const [axis,extent] of [[rect.u,rect.w],[rect.v,rect.d]]) {
        const offset=dot([a.x-rect.x,a.z-rect.z],axis)
        const speed=dot([b.x-a.x,b.z-a.z],axis)
        if (Math.abs(speed)<1e-8) {
          if (Math.abs(offset)>=extent-tolerance) end=0
          continue
        }
        const t1=(tolerance-extent-offset)/speed, t2=(extent-tolerance-offset)/speed
        start=Math.max(start,Math.min(t1,t2))
        end=Math.min(end,Math.max(t1,t2))
      }
      if(start<end) {
        const mid=(start+end)/2
        const p={x:a.x+mid*(b.x-a.x),z:a.z+mid*(b.z-a.z)}
        if(!polygons.some(other=>poly!==other && contains(p,other))) return false
      }
    }
  }
  return true
}

export function placementWarnings(items,space) {
  const rects = items.map(footprint)
  const warnings = {}
  items.forEach((item,i)=>{
    const rect = rects[i], messages = []
    if (space) {
      const {floor,voids=[],walls,ceiling,lower=[]} = space
      if (Math.abs(rect.x-floor.x)+radius(rect,axisX)>floor.w+tolerance ||
          Math.abs(rect.z-floor.z)+radius(rect,axisZ)>floor.d+tolerance ||
          voids.some(other=>intersects(rect,other)) || !onFloor(rect,space.polygons)) messages.push('공간 경계를 벗어났어요')
      if (walls.some(other=>item.height/100>(other.bottom??0)+tolerance && intersects(rect,other))) messages.push('벽이나 구조물과 겹쳐요')
      if (item.height/100>ceiling+tolerance ||
          lower.some(({area,height})=>item.height/100>height+tolerance && intersects(rect,area))) {
        messages.push('천장 높이를 넘어요')
      }
    }
    const overlap = items.some((other,j)=>i!==j && (item.type==='rug')===(other.type==='rug') &&
      intersects(rect,rects[j]))
    if (overlap) messages.push('다른 가구와 겹쳐요')
    if (!space) messages.push('공간 경계 확인 불가')
    if (messages.length) warnings[item.id] = messages.join(' · ')
  })
  return warnings
}

export function buildSpace({width,depth,height,walls,center={x:0,z:0},floors=[],openings=[]}) {
  if (![width,depth,height].every(v=>Number.isFinite(v) && v>0)) throw Error('방 크기를 확인해 주세요.')
  const w=width/100, d=depth/100, h=height/100, thickness=.10
  const model=new T.Group()
  const wallList=walls?.length || floors.length ? (walls??[]) : [-1,1].flatMap(sign=>[
    {x:center.x,z:center.z+sign*(d+thickness)/2,width:width+thickness*200,height,angle:0},
    {x:center.x+sign*(w+thickness)/2,z:center.z,width:depth,height,angle:90}
  ])
  const layout={floor:rectangle(center.x,center.z,w,d),polygons:floors,ceiling:h,walls:[]}
  model.userData.placementSpace=layout
  const plaster=new T.MeshStandardMaterial({color:0xf4eee6,roughness:.94})
  function panel(x,y,z,sx,sy,sz,angle,material,layer) {
    const mesh=new T.Mesh(new T.BoxGeometry(sx,sy,sz),material)
    mesh.userData.layer=layer
    mesh.position.set(x,y,z)
    mesh.rotation.y=radians(angle)
    model.add(mesh)
  }

  // Repeating oak planks, drawn on the GPU as one floor instead of hundreds of boxes.
  const pixels=new Uint8Array(256*128*4)
  for(let j=0;j<128;j++) for(let i=0;i<256;i++){
    const row=Math.floor(j/16), grain=Math.sin(j*5+Math.sin(i*.065+j*.22))
    const seam=j%16===0 || (i+row*53)%128===0
    const tone=seam ? -18 : Math.cos(row*15)*6+grain*4
    pixels.set([210+tone,183+tone,151+tone,255],(j*256+i)*4)
  }
  const map=new T.DataTexture(pixels,256,128)
  map.colorSpace=T.SRGBColorSpace
  map.wrapS=map.wrapT=T.RepeatWrapping
  map.repeat.set(w/3,d/1.5)
  map.generateMipmaps=true
  map.magFilter=T.LinearFilter
  map.minFilter=T.LinearMipmapLinearFilter
  map.needsUpdate=true
  const timber=new T.MeshStandardMaterial({map,roughness:.78})
  if(floors.length) {
    map.repeat.set(1/3,1/1.5)
    for(const poly of floors) {
      const shape=new T.Shape(poly.map(p=>new T.Vector2(p.x,-p.z)))
      const geo=new T.ExtrudeGeometry(shape,{depth:.13,bevelEnabled:false})
      geo.rotateX(-Math.PI/2).translate(0,-.13,0)
      const floor=new T.Mesh(geo,timber)
      floor.userData.layer='base'
      model.add(floor)
    }
  } else {
    panel(center.x,-.09,center.z,w+.20,.16,d+.20,0,new T.MeshStandardMaterial({color:0xb2a89b}),'base')
    panel(center.x,-.005,center.z,w,.01,d,0,timber,'base')
  }
  for (const wall of wallList) {
    const {x,z,angle=0}=wall, length=wall.width/100, high=(wall.height??height)/100
    if (![x,z,angle,length,high].every(Number.isFinite) || length<=0 || high<=0) throw Error('벽 치수를 확인해 주세요.')
    const bottom=(wall.bottom??0)/100, cut=T.MathUtils.clamp(.75-bottom,0,high)
    layout.walls.push({...rectangle(x,z,length,thickness,angle),bottom})
    if (cut>0) panel(x,bottom+cut/2,z,length,cut,thickness,angle,plaster,'low')
    if (high>cut) panel(x,bottom+(cut+high)/2,z,length,high-cut,thickness,angle,plaster,'upper')
  }
  for (const pane of openings.filter(o=>o.kind==='window')) {
    const bottom=(pane.bottom??0)/100, high=pane.height/100
    const glass=new T.MeshStandardMaterial({color:0xabcbd6,transparent:true,opacity:.37,roughness:.21})
    const cut=T.MathUtils.clamp(.75-bottom,0,high)
    if(cut>0) panel(pane.x,bottom+cut/2,pane.z,pane.width/100,cut,.025,pane.angle,glass,'low')
    if(high>cut) panel(pane.x,bottom+(cut+high)/2,pane.z,pane.width/100,high-cut,.025,pane.angle,glass,'upper')
    layout.walls.push({...rectangle(pane.x,pane.z,pane.width/100,.025,pane.angle),bottom})
  }
  return model
}
