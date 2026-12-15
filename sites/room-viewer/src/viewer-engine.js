import * as T from 'three'
import {GLTFLoader} from 'three/addons/loaders/GLTFLoader.js'
import {OrbitControls} from 'three/addons/controls/OrbitControls.js'
import {EffectComposer} from 'three/addons/postprocessing/EffectComposer.js'
import {RenderPass} from 'three/addons/postprocessing/RenderPass.js'
import {GTAOPass} from 'three/addons/postprocessing/GTAOPass.js'
import {OutputPass} from 'three/addons/postprocessing/OutputPass.js'
import {rooms, syncLayers} from './space.js'

function studio(scene,compact,center,extent,home) {
  const key = new T.DirectionalLight(0xfff0d8, 1.66)
  key.target.position.copy(center)
  key.position.set(8, 13, -2)
  key.castShadow = true
  key.shadow.mapSize.setScalar(compact ? 1024 : 2048)
  Object.assign(key.shadow.camera, {left:-7.6, right:7.6, bottom:-7.6, top:7.6, near:2, far:25})
  if (!home) {
    const r=Math.max(3,extent)
    key.target.position.copy(center)
    key.position.copy(center).add(new T.Vector3(.6,1.6,-.6).multiplyScalar(r))
    Object.assign(key.shadow.camera,{left:-r,right:r,top:r,bottom:-r,near:.05,far:4*r})
  }
  key.shadow.camera.updateProjectionMatrix()
  key.shadow.bias = -.00018
  key.shadow.normalBias = .009
  key.shadow.radius = 8
  const bounce = new T.DirectionalLight(0xe8f2ff, .79)
  bounce.position.set(-4, 5, 8)
  scene.add(key, key.target, bounce, new T.HemisphereLight(0xfffcfa, 0xd7c8be, 1.88))

  home?.ground(scene,compact)
}

function releaseTree(root) {
  root.traverse(o => {
    o.geometry?.dispose()
    o.shadow?.dispose()
    for (const m of [o.material].flat().filter(Boolean)) {
      for (const v of Object.values(m)) if (v?.isTexture) v.dispose()
      m.dispose()
    }
  })
}

export async function loadMesh(data) {
  const manager = new T.LoadingManager()
  manager.setURLModifier(url => {
    if (!/^(data:|blob:)/.test(url)) throw Error('외부 파일을 참조하는 모델입니다.')
    return url
  })
  const {scene} = await new GLTFLoader(manager).parseAsync(data, '')
  // A GLB cannot supply our internally generated boundary/ceiling data via extras.
  delete scene.userData.placementSpace
  if (new T.Box3().setFromObject(scene).isEmpty()) throw Error('비어 있는 모델입니다.')
  return scene
}
export function releaseModel(mesh) { releaseTree(mesh) }

export function createViewer(canvas, model, options) {
  const home = null
  return createScene(canvas,model,{...options,home})
}

export function createScene(canvas, model, {home, signal, report, fail, firstState, onSelect, onMove, onFit, placementControls, layout, layered=false}) {
  const compact = window.matchMedia('(pointer:coarse)').matches || window.innerWidth < 850
  const scene = new T.Scene(), camera = new T.OrthographicCamera(-1,1,1,-1,.01,140)
  const renderer = new T.WebGLRenderer({canvas, antialias:true, alpha:true})
  renderer.setClearColor(0x000000,0)
  renderer.shadowMap.enabled = true
  renderer.shadowMap.type = T.PCFShadowMap
  renderer.shadowMap.autoUpdate = false
  renderer.toneMapping = T.NeutralToneMapping
  const bounds = new T.Box3().setFromObject(model)
  const center = bounds.getCenter(new T.Vector3())
  const dims = bounds.getSize(new T.Vector3())
  const extent = Math.max(dims.x, dims.y, dims.z)
  studio(scene,compact,center,extent,home)
  const distance = Math.max(26, extent*2.5)
  camera.far = Math.max(140, distance*10)
  camera.near = Math.min(.01, extent*.001)
  scene.add(model)
  const layers = []
  model.traverse(o => {
    if ((home || layout || layered) && o.userData.layer) layers.push(o)
    if (!o.isMesh) return
    o.castShadow = !o.material.transparent
    o.receiveShadow = true
  })
  const controls = new OrbitControls(camera, canvas)
  controls.minZoom = .38
  controls.maxZoom = 16
  controls.maxPolarAngle = Math.PI * .485
  controls.zoomToCursor = true
  controls.rotateSpeed = .68
  controls.panSpeed = .85
  // Skip the high precision render targets on phones to limit GPU memory.
  const post = !compact && renderer.extensions.has('EXT_color_buffer_float') ? new EffectComposer(renderer) : null
  if (post) {
    const ao = new GTAOPass(scene,camera,1,1)
    ao.updateGtaoMaterial({radius:.46, thickness:.35, samples:12, scale:1.2})
    ao.updatePdMaterial({radius:6, samples:12})
    ao.blendIntensity = .94
    post.addPass(new RenderPass(scene,camera))
    post.addPass(ao)
    post.addPass(new OutputPass())
  }
  const endpoints = [], marker = new T.Group()
  const line = new T.Line(new T.BufferGeometry(),new T.LineBasicMaterial({color:0x235bec,depthTest:false,toneMapped:false}))
  marker.add(line)
  scene.add(marker)
  let frame = 0, moving = false, width, height, state = firstState, destroyed = false
  let wasMoving = false, lastTap, isPinching = false
  const touches = new Set()
  let lastStatus = null
  function notify(next) {
    if (JSON.stringify(next) !== JSON.stringify(lastStatus)) {
      report(next)
      lastStatus = next
    }
  }
  function render() {
    frame = 0
    if (destroyed || !width || !height) return
    const worldPixel = (camera.right-camera.left) / camera.zoom / width
    endpoints.forEach(dot => dot.scale.setScalar(worldPixel * 5))
    line.visible = endpoints.length===2
    if (post && !moving && model.visible) post.render()
    else renderer.render(scene,camera)
    let measurement = null
    if (line.visible) {
      const [a,b] = endpoints.map(e => e.position)
      const mid = a.clone().lerp(b,.5).project(camera)
      measurement = {x:Math.round((mid.x+1)*width/2),y:Math.round((1-mid.y)*height/2),cm:(a.distanceTo(b)*100).toFixed(1)}
    }
    notify({measurement, points:endpoints.length})
  }
  function draw() {
    if (!frame && !destroyed) frame = requestAnimationFrame(render)
  }
  controls.addEventListener('change', draw)
  controls.addEventListener('start', () => { moving = true })
  controls.addEventListener('end', () => { moving = false; draw() })

  const placement = placementControls?.({
    scene,camera,canvas,controls,layout,floorY:layout ? 0 : bounds.min.y,
    release:releaseTree,signal,onSelect,onMove,onFit,
    setMoving(value) { moving=value },
    draw: () => { renderer.shadowMap.needsUpdate=true; draw() }
  })
  function fit() {
    const all = state.room==='all'
    const [x,y,z,w,d] = home ? home.view(state.room)
      : [center.x,layout ? .5 : center.y,center.z,dims.x,dims.z]
    const direction = state.plan ? new T.Vector3(0,1,.00001)
      : new T.Vector3(all ? .40 : .28, all ? 1.78 : 2.2, 1).normalize()
    controls.target.set(x,y,z)
    camera.position.copy(controls.target).addScaledVector(direction,distance)
    camera.lookAt(controls.target)
    camera.updateMatrixWorld()
    const box = new T.Box3()
    const ys = home ? home.heights(state) : [bounds.min.y,layout&&!state.walls ? .95 : bounds.max.y]
    const corners = home && all ? home.corners :
      [[x-w/2,z-d/2],[x+w/2,z-d/2],[x+w/2,z+d/2],[x-w/2,z+d/2]]
    for (const [xx,zz] of corners) for (const yy of ys) {
      box.expandByPoint(new T.Vector3(xx,yy,zz).applyMatrix4(camera.matrixWorldInverse))
    }
    const size = box.getSize(new T.Vector3())
    const shift = box.getCenter(new T.Vector3())
    shift.z = 0
    shift.applyQuaternion(camera.quaternion)
    controls.target.add(shift)
    camera.position.add(shift)
    const ratio = Math.min(width / Math.max(size.x,.001), height / Math.max(size.y,.001)) * (state.editing ? (all ? .85 : .8) : (all ? .94 : .86))
    camera.left = -width/ratio/2
    camera.right = width/ratio/2
    camera.top = height/ratio/2
    camera.bottom = -height/ratio/2
    camera.zoom = 1
    camera.updateProjectionMatrix()
    controls.enableRotate = !state.plan
    controls.mouseButtons.LEFT = state.plan ? T.MOUSE.PAN : T.MOUSE.ROTATE
    controls.touches.ONE = state.plan ? T.TOUCH.PAN : T.TOUCH.ROTATE
    controls.update()
    camera.updateMatrixWorld()
    draw()
  }
  function resize() {
    const w = canvas.clientWidth, h = canvas.clientHeight
    if (!w || !h || (w===width && h===height)) return
    const keep = width && Math.abs(width-w)<4 && Math.abs(height-h)<110
    width = w
    height = h
    const ratio = Math.min(compact?2.25:2, Math.max(1,devicePixelRatio), Math.sqrt((compact?1800000:3000000)/(w*h)))
    renderer.setPixelRatio(ratio)
    renderer.setSize(w,h,false)
    post?.setPixelRatio(ratio)
    post?.setSize(w,h)
    if (keep) {
      camera.top = camera.right * h/w
      camera.bottom = -camera.top
      camera.updateProjectionMatrix()
      draw()
    } else fit()
  }
  function clear() {
    while (endpoints.length) {
      const dot = endpoints.pop()
      marker.remove(dot)
      dot.geometry.dispose()
      dot.material.dispose()
    }
    draw()
  }
  canvas.addEventListener('pointerdown', event => {
    touches.add(event.pointerId)
    if (touches.size > 1) isPinching = true
    lastTap = event.isPrimary && event.button===0 ? new T.Vector2(event.clientX,event.clientY) : null
    wasMoving = false
  }, {signal})
  canvas.addEventListener('pointermove', event => {
    if (lastTap && lastTap.distanceTo(new T.Vector2(event.clientX,event.clientY))>6) wasMoving = true
  }, {signal})
  function finish(event) {
    touches.delete(event.pointerId)
    const multiple = isPinching
    if (!touches.size) isPinching = false
    if (event.type==='pointercancel' || multiple || !lastTap || wasMoving || !event.isPrimary) return
    if (!state.measuring) {
      if (state.editing && state.selected) onSelect?.(null)
      return
    }
    const rect = canvas.getBoundingClientRect()
    const ray = new T.Raycaster()
    ray.setFromCamera(new T.Vector2((event.clientX-rect.left)/width*2-1,1-(event.clientY-rect.top)/height*2),camera)
    const surfaces = []
    model.traverseVisible(o => { if (o.isMesh && !o.material.transparent) surfaces.push(o) })
    placement?.root.traverseVisible(o=>{ if (o.isMesh && o.material.depthTest) surfaces.push(o) })
    const hit = ray.intersectObjects(surfaces,false)[0]
    if (!hit) return
    if (endpoints.length===2) clear()
    const dot = new T.Mesh(new T.SphereGeometry(1,16,10),new T.MeshBasicMaterial({
      color:0x245ee3,depthTest:false,toneMapped:false}))
    dot.position.copy(hit.point)
    dot.renderOrder = 9999
    endpoints.push(dot)
    marker.add(dot)
    if (endpoints.length===2) {
      line.geometry.dispose()
      line.geometry = new T.BufferGeometry().setFromPoints(endpoints.map(p=>p.position))
    }
    draw()
  }
  canvas.addEventListener('pointerup',finish,{signal})
  canvas.addEventListener('pointercancel',finish,{signal})
  canvas.addEventListener('webglcontextlost',e=>{
    e.preventDefault()
    if (!destroyed) fail('그래픽 연결이 끊어졌습니다. 다시 열어 주세요.')
  },{signal})
  function sync(next) {
    const refit = next.revision !== state.revision
    if (state!==next) clear()
    state = next
    placement?.sync(state)
    syncLayers(layers,state)
    renderer.shadowMap.needsUpdate = true
    if (refit) fit()
    draw()
  }
  const observer = new ResizeObserver(resize)
  observer.observe(canvas)
  sync(firstState)
  resize()
  if (post) renderer.render(scene,camera)
  return {
    sync, clear, floorAt:placement?.floorAt,
    zoom(factor) {
      camera.zoom = T.MathUtils.clamp(camera.zoom*factor,controls.minZoom,controls.maxZoom)
      camera.updateProjectionMatrix()
      draw()
    },
    dispose() {
      destroyed = true
      observer.disconnect()
      if (frame) cancelAnimationFrame(frame)
      controls.dispose()
      for (const pass of post?.passes || []) pass.dispose()
      post?.dispose()
      releaseTree(scene)
      renderer.dispose()
    },
  }
}
