import * as T from 'three'
import {RoundedBoxGeometry} from 'three/addons/geometries/RoundedBoxGeometry.js'
import {mergeGeometries} from 'three/addons/utils/BufferGeometryUtils.js'

// Object-local procedural finishes, with no images or network dependencies.
function finish(color,kind) {
  const material=new T.MeshStandardMaterial({color,roughness:kind==='wood' ? .67 : .91})
  if(!kind) return material
  const data=new Uint8Array(64*64*4)
  for(let y=0;y<64;y++) for(let x=0;x<64;x++) {
    const grain=Math.sin(y*1.96+1.6*Math.sin(x*.098+y*.44))
    const n=kind==='wood' ? 244+9*grain : 243+9*Math.cos(x*3.14)*Math.sin(y*1.57)
    data.set([n,n,n,255],(x+y*64)*4)
  }
  const map=new T.DataTexture(data,64,64)
  map.wrapS=map.wrapT=T.RepeatWrapping
  map.repeat.set(kind==='wood'?1:5,4)
  map.generateMipmaps=true
  map.magFilter=T.LinearFilter
  map.minFilter=T.LinearMipmapLinearFilter
  map.needsUpdate=true
  material.map=map
  return material
}

export function makeFurniture(item) {
  const {type,name='',color}=item
  const w=item.width/100,h=item.height/100,d=item.depth/100
  const pieces=new Map()
  const textile=['rug','sofa','chair'].includes(type)
  const body=color || (textile?'#98948d':'#c19369')
  const shade=new T.Color(body).multiplyScalar(.65)
  const cream='#efe8dd', oak='#a06d48', iron='#393531'
  // Fractions of the requested outside dimensions. Origin is floor centre, front is +Z.
  function part(x,y,z,sx,sy,sz,c=body,r=.007,kind=c===body?(textile?'cloth':'wood'):null) {
    const key=new T.Color(c).getHexString()+(kind||'')
    if(!pieces.has(key)) pieces.set(key,{material:finish(c,kind),parts:[]})
    const geo=new RoundedBoxGeometry(sx*w,sy*h,sz*d,r>.025?3:1,r)
    geo.translate(x*w,y*h,z*d)
    pieces.get(key).parts.push(geo)
  }
  function legs(high,span,paint) {
    for(const side of [-1,1]) for(const edge of [-1,1]) {
      part(side*(.48-span/2),high/2,edge*.406,span,high,.09,paint)
    }
  }
  switch(type) {
    case 'sofa': {
      legs(.13,.049,iron)
      part(0,.24,0,1,.24,1,shade,.034,'cloth')
      part(0,.665,-.41,1,.67,.18,body,.06)
      for(const side of [-1,1]) part(.442*side,.535,.074,.116,.47,.852,body,.05)
      const n=T.MathUtils.clamp(Math.round(w/.8),1,5)
      for(let i=0;i<n;i++){
        const x=((i+.5)/n-.5)*.767
        part(x,.466,.102,.759/n,.226,.791,body,.054)
        part(x,.764,-.265,.751/n,.452,.193,body,.076)
      }
      break
    }
    case 'bed':
      part(0,.5,-.476,1,1,.048)
      part(0,.198,0,1,.306,1)
      part(0,.425,.018,.969,.22,.948,cream,.047,'cloth')
      part(0,.547,.126,.988,.145,.747,'#c1c4bb',.045,'cloth')
      part(0,.595,.327,.996,.099,.201,'#718880',.023,'cloth')
      for(const x of w<1.2?[0]:[-.228,.228])
        part(x,.595,-.342,w<1.2 ? .71 : .408,.147,.186,cream,.072,'cloth')
      break
    case 'chair':
      legs(.512,.103,oak)
      part(0,.532,0,1,.099,1,body,.026)
      for(const sign of [-1,1]) part(.413*sign,.759,-.443,.099,.46,.092,oak)
      part(0,.873,-.446,1,.254,.108,body,.03)
      break
    case 'desk':
    case 'table':
      part(0,.966,0,1,.068,1)
      if(type==='table'){
        legs(.932,.069,body)
        if(/two-tier/i.test(name)) part(0,.337,0,.94,.052,.835)
      } else {
        part(-.454,.466,0,.045,.932,.944)
        part(.355,.466,0,.263,.932,.944,shade)
        for(let j=0;j<3;j++) {
          part(.355,.2+j*.286,.481,.262,.276,.038)
          part(.355,.276+j*.286,.499,.083,.018,.002,iron)
        }
        part(-.107,.861,0,.648,.131,.979)
      }
      break
    case 'shelf': {
      const grid=/grid shelf/i.test(name)
      const rows=T.MathUtils.clamp(Math.round(h/.36),1,10)
      const cols=T.MathUtils.clamp(Math.round(w/(grid ? .37 : .9)),1,8)
      const sx=Math.min(.11,.026/w),sy=Math.min(.12,.026/h)
      if(!grid) part(0,.5,-.491,.98,.98,.018,shade)
      for(let i=0;i<=cols;i++) part((i/cols-.5)*(1-sx),.5,0,sx,1,1)
      for(let i=0;i<=rows;i++) part(0,sy/2+i/rows*(1-sy),0,1-2*sx,sy,.999)
      break
    }
    case 'cabinet':
    case 'wardrobe':
    case 'appliance': {
      part(0,.037,0,.946,.074,.891,shade)
      part(0,.535,-.044,1,.93,.912,shade)
      const n=T.MathUtils.clamp(Math.round(w/.508),1,8)
      for(let j=0;j<n;j++) {
        const x=(j+.5)/n-.5
        part(x,.535,.433,.988/n,.926,.061,body,.006,type==='appliance'?null:'wood')
        part(x+(j%2?-1:1)*.374/n,.551,.48,.031/n,.121,.04,iron)
      }
      break
    }
    case 'rug':
      part(0,.42,0,1,.84,1,shade,.01,'cloth')
      part(0,.84,0,.978,.32,.978,body,.008)
      break
    default: part(0,.5,0,1,1,1,body,.016)
  }
  const group=new T.Group()
  for(const {parts,material} of pieces.values()){
    const geometry=mergeGeometries(parts)
    parts.forEach(part=>part.dispose())
    const mesh=new T.Mesh(geometry,material)
    mesh.castShadow=mesh.receiveShadow=true
    group.add(mesh)
  }
  return group
}
