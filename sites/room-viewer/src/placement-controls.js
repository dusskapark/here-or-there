import * as T from 'three'
import {placementWarnings} from './placement.js'
import {makeFurniture} from './furniture.js'

export function placementControls({scene,camera,canvas,controls,layout,floorY,draw,release,
  signal,onSelect,onMove,onFit,setMoving}) {
  const root=new T.Group(), objects=new Map()
  const ray=new T.Raycaster(), plane=new T.Plane(new T.Vector3(0,1,0),-floorY)
  const outline=new T.Mesh(
    new T.RingGeometry(.966,1,4,1,Math.PI/4).rotateX(-Math.PI/2),
    new T.MeshBasicMaterial({side:T.DoubleSide,transparent:true,opacity:.94,depthWrite:false,
      depthTest:false,toneMapped:false}))
  outline.renderOrder=9000
  root.add(outline)
  root.position.y=floorY
  scene.add(root)
  let items=[],selected,drag,lastReport,enabled=false
  function cast(x,y) {
    const r=canvas.getBoundingClientRect()
    if (!r.width || !r.height) return false
    x ??= r.left+r.width/2
    y ??= r.top+r.height/2
    camera.updateMatrixWorld()
    ray.setFromCamera(new T.Vector2(2*(x-r.left)/r.width-1,1-2*(y-r.top)/r.height),camera)
    return true
  }
  function floorAt(x,y) {
    if (!cast(x,y)) return null
    const hit=ray.ray.intersectPlane(plane,new T.Vector3())
    return hit ? {x:hit.x,z:hit.z} : null
  }
  function showFit() {
    const current=drag ? items.map(i=>i.id===drag.id ? {...i,...drag.point} : i) : items
    const warnings=placementWarnings(current,layout)
    const active=current.find(i=>i.id===(drag?.id??selected))
    outline.visible=!!active
    if (active) {
      outline.scale.set((active.width/100+.05)/Math.SQRT2,1,(active.depth/100+.05)/Math.SQRT2)
      outline.rotation.y=T.MathUtils.degToRad(active.angle??0)
      outline.position.set(active.x,.008,active.z)
      outline.material.color.set(warnings[active.id] && warnings[active.id]!=='공간 경계 확인 불가' ? 0xf1672d : 0x2266fa)
    }
    const report=JSON.stringify(warnings)
    if (lastReport!==report) {
      lastReport=report
      onFit?.(warnings)
    }
  }
  function end(commit) {
    const {pointer,id,point,moved}=drag
    drag=null
    if (canvas.hasPointerCapture(pointer)) canvas.releasePointerCapture(pointer)
    controls.enabled=true
    canvas.style.cursor=''
    setMoving(false)
    if (commit && moved) onMove?.(id,point.x,point.z)
    else {
      const item=items.find(i=>i.id===id)
      if(item) objects.get(id)?.position.set(item.x,0,item.z)
      showFit()
    }
    draw()
  }
  function sync(state) {
    root.visible=!!state.editing
    enabled=root.visible && !state.measuring
    const next=state.placements??[]
    if (drag && (!enabled || !next.some(i=>i.id===drag.id))) end(false)
    selected=state.selected
    items=root.visible ? next : []
    const keys=new Set(items.map(i=>i.id))
    for(const [id,obj] of objects) if (!keys.has(id)) {
      root.remove(obj)
      release(obj)
      objects.delete(id)
    }
    for(const i of items) {
      const key=JSON.stringify([i.type,i.color,i.width,i.height,i.depth,i.name])
      let obj=objects.get(i.id)
      if (obj?.userData.signature!==key) {
        if(obj){root.remove(obj);release(obj)}
        obj=makeFurniture(i)
        obj.userData.signature=key
        obj.userData.placementId=i.id
        objects.set(i.id,obj)
        root.add(obj)
      }
      const point=drag?.id===i.id ? drag.point : i
      obj.position.set(point.x,0,point.z)
      obj.rotation.y=T.MathUtils.degToRad(i.angle??0)
    }
    showFit()
  }
  signal?.addEventListener('abort',()=>{
    if (drag) {
      if (canvas.hasPointerCapture(drag.pointer)) canvas.releasePointerCapture(drag.pointer)
      drag=null
      canvas.style.cursor=''
      controls.enabled=true
    }
  },{once:true})
  const opts={capture:true,signal}
  canvas.addEventListener('pointerdown',e=>{
    if(!enabled || e.button!==0 || !e.isPrimary || drag) return
    const point=floorAt(e.clientX,e.clientY)
    if (!point) return
    root.updateMatrixWorld(true)
    const hit=ray.intersectObjects([...objects.values()],true)[0]
    if (!hit) return
    let obj=hit.object
    while(obj.parent!==root) obj=obj.parent
    const id=obj.userData.placementId
    e.stopImmediatePropagation()
    controls.enabled=false
    canvas.setPointerCapture(e.pointerId)
    drag={pointer:e.pointerId,id,offsetX:obj.position.x-point.x,offsetZ:obj.position.z-point.z,
      clientX:e.clientX,clientY:e.clientY,point:{x:obj.position.x,z:obj.position.z}}
    canvas.style.cursor='grabbing'
    setMoving(true)
    onSelect?.(id)
    showFit()
    draw()
  },opts)
  function move(e) {
    if (!drag.moved && Math.hypot(e.clientX-drag.clientX,e.clientY-drag.clientY)<3) return
    const p=floorAt(e.clientX,e.clientY)
    if (!p) return
    drag.moved=true
    const x=p.x+drag.offsetX,z=p.z+drag.offsetZ
    drag.point={x,z}
    objects.get(drag.id).position.set(x,0,z)
    showFit()
    draw()
  }
  canvas.addEventListener('pointermove',e=>{
    if(e.pointerId===drag?.pointer) { e.stopImmediatePropagation(); move(e) }
  },opts)
  for (const type of ['pointerup','pointercancel','lostpointercapture']) {
    canvas.addEventListener(type,e=>{
      if(e.pointerId!==drag?.pointer) return
      e.stopImmediatePropagation()
      if(type==='pointerup') move(e)
      end(type==='pointerup')
    },opts)
  }
  return {sync,floorAt,root}
}
