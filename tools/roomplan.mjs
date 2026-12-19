const tr = (ko, en) => (process.env.LANG || 'ko').startsWith('en') ? en : ko
// Read only selected metadata ranges of a local capture ZIP.
// No photo decoding, path extraction, uploads or cross-walk registration.
const MiB = 1024 ** 2
const decoder = new TextDecoder('utf-8', {fatal:true})
function check(ok, message = tr('RoomPlan 파일 형식이나 측정값을 확인해 주세요.', "Check the RoomPlan file format and measurements.")) {
  if (!ok) throw new Error(message)
}
function parse(bytes) {
  try { return JSON.parse(decoder.decode(bytes)) }
  catch { throw new Error(tr('측정 JSON을 읽을 수 없습니다.', "Could not read the measurement JSON.")) }
}
const crcTable = Uint32Array.from({length:256}, (_, i) => {
  for (let n=0; n<8; n++) i = (i >>> 1) ^ (i & 1 ? 0xedb88320 : 0)
  return i
})
function crc32(data) {
  let crc = -1
  for (const byte of data) crc = crcTable[(crc ^ byte) & 255] ^ (crc >>> 8)
  return ~crc >>> 0
}

const roomPath = /^rooms\/[a-zA-Z0-9_-]{1,100}\.json$/
async function zipReader(file) {
  const invalid = tr('지원하는 촬영 ZIP이 아니거나 파일이 손상됐습니다.', "This capture ZIP is damaged or unsupported.")
  async function range(offset, size) {
    check(offset >= 0 && size >= 0 && offset + size <= file.size, invalid)
    const part = new DataView(await file.slice(offset, offset + size).arrayBuffer())
    check(part.byteLength === size, invalid)
    return part
  }
  // SpatialCapture writes single-disk ZIPs without comments. Deliberately reject
  // ZIP64 and arbitrary archives rather than searching inside captured photos.
  const end = await range(file.size - 22, 22)
  const count = end.getUint16(10, true)
  const length = end.getUint32(12, true), offset = end.getUint32(16, true)
  check(end.getUint32(0,true) === 0x06054b50 && !end.getUint32(4,true) && !end.getUint16(20,true) &&
    count === end.getUint16(8,true) && count <= 30000 && length <= 5*MiB && offset + length === file.size - 22, invalid)
  const directory = await range(offset, length)
  const entries = new Map()
  let pos = 0
  for (let i=0; i<count; i++) {
    check(pos + 46 <= length && directory.getUint32(pos,true) === 0x02014b50, invalid)
    const u16 = k => directory.getUint16(pos + k,true)
    const u32 = k => directory.getUint32(pos + k,true)
    const next = pos + 46 + u16(28) + u16(30) + u16(32)
    check(next <= length, invalid)
    const path = decoder.decode(new Uint8Array(directory.buffer, pos + 46, u16(28)))
    if (path === 'manifest.json' || roomPath.test(path)) {
      check(!entries.has(path) && !(u16(8) & 1) && [0,8].includes(u16(10)) && !u16(34), invalid)
      entries.set(path, {method:u16(10), crc:u32(16), packed:u32(20), size:u32(24), start:u32(42)})
    }
    pos = next
  }
  check(pos === length, invalid)
  let budget = 48 * MiB
  return async path => {
    const entry = entries.get(path)
    check(entry, invalid)
    const {start, size, packed, method, crc} = entry
    const limit = (path === 'manifest.json' ? 16 : 8) * MiB
    check(size > 0 && size <= limit && packed <= limit && (budget -= size) >= 0, tr('측정 JSON이 너무 큽니다.', "The measurement JSON is too large."))
    const header = await range(start, 30)
    const nameSize = header.getUint16(26,true)
    const data = start + 30 + nameSize + header.getUint16(28,true)
    check(header.getUint32(0,true) === 0x04034b50 && !(header.getUint16(6,true) & 1) &&
      header.getUint16(8,true) === method && data + packed <= offset && nameSize === path.length &&
      decoder.decode(await range(start + 30, nameSize)) === path, invalid)
    let stream = file.slice(data, data + packed).stream()
    if (method === 8) stream = stream.pipeThrough(new DecompressionStream('deflate-raw'))
    const reader = stream.getReader(), bytes = new Uint8Array(size)
    let n = 0
    try {
      while (true) {
        const {done,value} = await reader.read()
        if (done) break
        check(n + value.length <= size, invalid)
        bytes.set(value,n)
        n += value.length
      }
    } finally { await reader.cancel().catch(()=>{}) }
    check(n === size && crc32(bytes) === crc, invalid)
    return parse(bytes)
  }
}

const round = v => Math.round(v*10000)/10000
const cm = v => Math.round(v*1000)/10
const kind = value => typeof value === 'string' ? value : Object.keys(value ?? {})[0]
function list(value, limit) {
  if (value == null) return []
  check(Array.isArray(value) && value.length <= limit)
  return value
}
function vector(value, count) {
  check(Array.isArray(value) && value.length === count && value.every(n=>Number.isFinite(n) && Math.abs(n)<=500))
  return value
}
function pose(object) {
  const t = vector(object?.transform,16)
  const [width,height,depth] = vector(object.dimensions,3)
  const length = Math.hypot(t[0],t[2])
  check(length > .9 && length < 1.1 && width > 0 && width < 100 && height > 0 && height < 30 &&
    depth >= 0 && depth < 30)
  const dx = t[0]/length, dz = t[2]/length
  return {x:round(t[12]), z:round(t[14]), base:t[13]-height/2, dx,dz, width,height,depth,
    angle:round(Math.atan2(-dz,dx)*180/Math.PI)}
}

const categories = {
  sofa:['sofa',tr('소파', "Sofa")], bed:['bed',tr('침대', "Bed")], chair:['chair',tr('의자', "Chair")], table:['table',tr('테이블', "Table")],
  desk:['desk',tr('책상', "Desk")], storage:['cabinet',tr('수납장', "Cabinet")], shelf:['shelf',tr('선반', "Shelf")], wardrobe:['wardrobe',tr('옷장', "Wardrobe")],
  rug:['rug',tr('러그', "Rug")], refrigerator:['appliance',tr('냉장고', "Fridge")], washerDryer:['appliance',tr('세탁기·건조기', "Washer and dryer")],
  television:['appliance','TV']
}
function classify(object) {
  const category = kind(object?.category)
  const attrs = object?.attributes
  if (category === 'storage') {
    if (attrs?.StorageType === 'shelf') return categories.shelf
    if (['wardrobe','closet'].includes(attrs?.StorageType)) return categories.wardrobe
  }
  if (category === 'table') {
    if (attrs?.TableType === 'desk') return categories.desk
    if (attrs?.TableType === 'dining') return ['table',tr('식탁', "Dining table")]
    if (attrs?.TableType === 'coffee') return ['table',tr('소파 테이블', "Coffee table")]
  }
  return Object.hasOwn(categories, category) ? categories[category] : null
}
function furniture(objects, floor, group, id) {
  const items = [], labels = new Map()
  for (const obj of objects) {
    const category = classify(obj)
    if (!category) continue // No stairs, plumbing, installed cooking equipment or unknown fixtures.
    const [type,label] = category
    const p = pose(obj)
    if (p.depth <= 0 || (floor != null && p.base - floor > .25)) continue
    const candidate = kind(obj.confidence)
    const confidence = ['high','medium'].includes(candidate) ? candidate : 'low'
    const serial = (labels.get(label) ?? 0) + 1
    labels.set(label,serial)
    items.push({id:id+'-item-'+(items.length+1), group, name:label+' '+serial, type,
      width:cm(p.width), depth:cm(p.depth), height:cm(p.height), x:p.x, z:p.z, angle:p.angle, confidence,
      needsCheck:confidence === 'low' || ['shelf','cabinet','wardrobe'].includes(type)})
  }
  return items
}

function floorPolygon(floor) {
  const t = vector(floor.transform,16)
  return list(floor.polygonCorners,1024).map(point => {
    const [x,y,z] = vector(point,3)
    return {x:round(t[12]+t[0]*x+t[4]*y+t[8]*z), z:round(t[14]+t[2]*x+t[6]*y+t[10]*z)}
  })
}

// Split in wall-local X. Keep window sills and lintels at their measured heights.
function architecture(room, sourceWalls) {
  const parents = sourceWalls.map(w => ({...pose(w),id:w.identifier, cuts:[]}))
  const openings = [], walls = []
  for (const kind of ['door','window','opening']) {
    for (const opening of list(room[kind+'s'],128)) {
      const p = pose(opening)
      const match = parents.map(w => {
        const x = p.x-w.x, z = p.z-w.z
        return {w, along:x*w.dx+z*w.dz, gap:Math.abs(x*w.dz-z*w.dx)}
      }).filter(({w,along,gap}) => (!opening.parentIdentifier || opening.parentIdentifier === w.id) &&
        gap < .22 && Math.abs(w.dx*p.dx+w.dz*p.dz) > .97 && Math.abs(along) <= w.width/2+.02)
        .sort((a,b)=>a.gap-b.gap)[0]
      const bottom = match ? Math.max(0,p.base-match.w.base) : 0
      openings.push({kind,x:p.x,z:p.z,width:cm(p.width),height:cm(p.height),angle:p.angle,bottom:cm(bottom)})
      if (match) match.w.cuts.push({left:match.along-p.width/2,right:match.along+p.width/2,
        bottom:kind==='window' ? bottom : 0, top:bottom+p.height})
    }
  }
  for (const w of parents) {
    const half = w.width/2
    function panel(start,end,base,top) {
      if (end-start < .005 || top-base < .005) return
      const center = (start+end)/2
      walls.push({x:round(w.x+w.dx*center),z:round(w.z+w.dz*center),width:cm(end-start),
        height:cm(top-base),bottom:cm(base),angle:w.angle})
    }
    let cursor = -half
    for (const cut of w.cuts.sort((a,b)=>a.left-b.left)) {
      const left = Math.max(cursor,cut.left), right = Math.min(half,cut.right)
      if (right <= left) continue
      panel(cursor,left,0,w.height)
      panel(left,right,0,Math.min(w.height,cut.bottom))
      panel(left,right,cut.top,w.height)
      cursor = right
    }
    panel(cursor,half,0,w.height)
  }
  return {walls,openings}
}

function bounds(walls,floors) {
  let left = Infinity, right = -Infinity, near = Infinity, far = -Infinity, height = 0
  function include(x,z) {
    left = Math.min(left,x)
    right = Math.max(right,x)
    near = Math.min(near,z)
    far = Math.max(far,z)
  }
  for (const floor of floors) for (const {x,z} of floor) include(x,z)
  for (const wall of walls) {
    const {x,z,width,dx,dz,height:h} = pose(wall)
    include(x-width*dx/2,z-width*dz/2)
    include(x+width*dx/2,z+width*dz/2)
    height = Math.max(height,h)
  }
  if (!Number.isFinite(left)) return {center:{x:0,z:0},width:0,depth:0,height:0}
  return {center:{x:round((left+right)/2),z:round((near+far)/2)},width:cm(right-left),depth:cm(far-near),height:cm(height)}
}

function readRoom(room, index) {
  const id = 'walk-'+(index+1), name = tr('촬영 ', "Capture ")+(index+1)
  const sourceWalls = list(room?.walls,512), objects = list(room?.objects,512), sourceFloors = list(room?.floors,32)
  const floors = sourceFloors.map(floorPolygon).filter(poly=>poly.length>=3)
  const {walls,openings} = architecture(room,sourceWalls)
  const floor = sourceFloors[0]?.transform[13] ?? (sourceWalls.length ? Math.min(...sourceWalls.map(w=>pose(w).base)) : null)
  const items = furniture(objects,floor,name,id)
  check(walls.length || floors.length || items.length, tr('이 기록에 벽·바닥 또는 이동할 가구 정보가 없습니다.', "This scan has no usable walls, floor or movable furniture."))
  return {id,name,walls,openings,floors,items,...bounds(sourceWalls,floors)}
}

export async function readCapture(file) {
  check(file?.size > 0 && file.size < 2**32, tr('비어 있거나 너무 큰 파일입니다.', "The file is empty or too large."))
  if (/\.json$/i.test(file.name)) {
    check(file.size <= 8*MiB,tr('RoomPlan JSON은 8 MiB까지 열 수 있습니다.', "RoomPlan JSON files must be 8 MiB or smaller."))
    return {name:file.name.slice(0,-5).slice(0,80), rooms:[readRoom(parse(await file.arrayBuffer()),0)]}
  }
  check(/\.zip$/i.test(file.name),tr('촬영 ZIP 또는 RoomPlan JSON을 선택해 주세요.', "Choose a capture ZIP or RoomPlan JSON."))
  const read = await zipReader(file)
  const manifest = await read('manifest.json')
  check(manifest?.schemaVersion === 1,tr('지원하는 촬영 파일 버전이 아닙니다.', "This capture version is unsupported."))
  const plans = list(manifest.roomPlans,32)
  check(plans.length,tr('RoomPlan 측정 기록이 없습니다. 사진만으로는 가구 치수를 읽을 수 없어요.', "No RoomPlan measurements found. Photos alone cannot provide furniture dimensions."))
  const rooms = [], seen = new Set()
  for (const plan of plans) {
    check(typeof plan?.file === 'string' && roomPath.test(plan.file) && !seen.has(plan.file))
    seen.add(plan.file)
    rooms.push(readRoom(await read(plan.file),rooms.length))
  }
  return {name:typeof manifest.name === 'string' ? manifest.name.slice(0,80) : tr('가져온 공간', "Imported space"),rooms}
}

// iOS supplies only RoomPlan furniture measurements for the current space.
// Bad or empty walks must not prevent opening an already saved model.
export function inventoryFromCaptures(captures) {
  if (!Array.isArray(captures)) return []
  return captures.slice(0,32).flatMap((room,index) => {
    try {
      return readRoom(room,index).items.map(({id,group,name,type,width,depth,height,confidence,needsCheck}) =>
        ({id,group,name,type,width,depth,height,confidence,needsCheck}))
    } catch { return [] }
  })
}

// The local app can start the planner even when this project has no finished GLB.
export function measuredRooms(captures) {
  if (!Array.isArray(captures)) return []
  return captures.slice(0,32).flatMap((raw,index)=>{
    try {
      const room=readRoom(raw,index)
      return room.width&&room.depth&&room.height ? [room] : []
    } catch {return []}
  })
}
