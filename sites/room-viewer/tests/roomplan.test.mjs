import test from 'node:test'
import assert from 'node:assert/strict'
import {crc32,deflateRawSync} from 'node:zlib'
import {readCapture, inventoryFromCaptures} from '../src/roomplan.js'

const transform = (x,y,z) => [1,0,0,0, 0,1,0,0, 0,0,1,0, x,y,z,1]
const wall = {identifier:'one',transform:transform(4,.5,2),dimensions:[6,3,0]}
const sofa = {category:{sofa:{}},confidence:{low:{}},dimensions:[1.9,.86,.74],
  transform:[0,0,-1,0, 0,1,0,0, 1,0,0,0, 3,-.57,4,1]}
const room = {walls:[wall], objects:[sofa],
  doors:[{parentIdentifier:'one',transform:transform(3,0,2),dimensions:[1,2,0]}],
  windows:[{parentIdentifier:'one',transform:transform(5,.5,2),dimensions:[1,1,0]}],
  floors:[{transform:[1,0,0,0, 0,0,-1,0, 0,1,0,0, 4,-1,4,1],
    polygonCorners:[[-3,2,0],[3,2,0],[3,-2,0],[-3,-2,0]]}]}
const single = object => new File([JSON.stringify(object)],'대상.json')

// Small classic ZIP fixture. Put a photo between records and track reads of its bytes.
function capture(paths=['rooms/a.json','rooms/b.json'], corrupt=false) {
  const manifest = {schemaVersion:1,name:'새 집',roomPlans:paths.map((file,i)=>({file,segment:'separate-'+i}))}
  const local=[], directory=[]
  let offset=0, photoStart=0, photoEnd=0
  for (const [path,content] of [['manifest.json',manifest],['photos/not-read.jpg','private'],['rooms/a.json',room],['rooms/b.json',room]]) {
    const name=Buffer.from(path), raw=Buffer.from(JSON.stringify(content))
    const method=path.endsWith('a.json') ? 0 : 8
    const body=method ? deflateRawSync(raw) : raw
    const head=Buffer.alloc(30), record=Buffer.alloc(46)
    head.writeUInt32LE(0x04034b50)
    head.writeUInt16LE(20,4)
    head.writeUInt16LE(method,8)
    head.writeUInt32LE(corrupt ? 1 : crc32(raw),14)
    head.writeUInt32LE(body.length,18)
    head.writeUInt32LE(raw.length,22)
    head.writeUInt16LE(name.length,26)
    record.writeUInt32LE(0x02014b50)
    record.writeUInt16LE(20,4)
    head.copy(record,6,4)
    record.writeUInt32LE(offset,42)
    directory.push(record,name)
    local.push(head,name,body)
    offset+=head.length+name.length+body.length
    if (path.endsWith('jpg')) { photoStart=offset-body.length; photoEnd=offset }
  }
  const tail=Buffer.alloc(22)
  tail.writeUInt32LE(0x06054b50)
  tail.writeUInt16LE(directory.length/2,8)
  tail.writeUInt16LE(directory.length/2,10)
  tail.writeUInt32LE(Buffer.concat(directory).length,12)
  tail.writeUInt32LE(offset,16)
  const file=new File([...local,...directory,tail],'scan.zip')
  return {name:file.name,size:file.size,slice(start,end) {
    assert.ok(end<=photoStart || start>=photoEnd,'photo bytes must not be touched')
    return file.slice(start,end)
  }}
}

test('RoomPlan preserves metres, converts dimensions to cm and uses positive Three.js yaw',async()=>{
  const data=await readCapture(single(room))
  const r=data.rooms[0], item=r.items[0]
  assert.equal(data.name,'대상')
  assert.deepEqual([item.width,item.depth,item.height,item.x,item.z,item.angle],[190,74,86,3,4,90])
  assert.equal(item.type,'sofa')
  assert.equal(item.confidence,'low')
  assert.equal(item.needsCheck,true)
  assert.deepEqual(r.floors[0],[{x:1,z:2},{x:7,z:2},{x:7,z:6},{x:1,z:6}])
  assert.deepEqual(r.center,{x:4,z:4})
  assert.deepEqual([r.width,r.depth,r.height],[600,400,300])
  assert.deepEqual(r.openings.map(o=>[o.kind,o.bottom]),[['door',0],['window',100]])
  assert.deepEqual(r.walls.filter(w=>w.x===3).map(w=>[w.width,w.height,w.bottom]),[[100,100,200]])
  assert.deepEqual(r.walls.filter(w=>w.x===5).map(w=>[w.height,w.bottom]),[[100,0],[100,200]])
})

test('keeps repeated estimates and flags floor-standing storage, excludes installed fixtures',async()=>{
  const shelf={...sofa, category:{storage:{}},attributes:{StorageType:'shelf'},confidence:{high:{}}}
  const objects=[sofa,sofa,shelf,{...shelf,transform:transform(1,1,1)},{...sofa,category:{sink:{}}}]
  const [r]=(await readCapture(single({...room,objects}))).rooms
  assert.deepEqual(r.items.map(i=>i.type),['sofa','sofa','shelf'])
  assert.equal(r.items[2].needsCheck,true)
  assert.notEqual(r.items[0].name,r.items[1].name)
})

test('manifest order and segment separation survive ZIP import without reading the photos',async()=>{
  const out=await readCapture(capture())
  assert.equal(out.name,'새 집')
  assert.equal(out.rooms.length,2)
  assert.notEqual(out.rooms[0].id,out.rooms[1].id)
  assert.notEqual(out.rooms[0].items[0].id,out.rooms[1].items[0].id)
  assert.deepEqual(out.rooms[0].walls,out.rooms[1].walls)
})

test('rejects unsafe manifest references, duplicate plans, damaged records, invalid sizes and poses',async()=>{
  for (const file of [capture([]),capture(['../rooms/a.json']),capture(['photos/not-read.jpg']),
    capture(['rooms/a.json','rooms/a.json']),capture(undefined,true),single({shots:[]}),
    single({objects:[{...sofa,dimensions:[-1,2,1]}]}),single({walls:[{...wall,transform:[0]}]}),
    {name:'room.json',size:9*1024**2},new File(['not a zip'],'broken.zip')]) {
    await assert.rejects(readCapture(file))
  }
})

test('offline iOS inventory needs no camera, mesh or project identifiers',()=>{
  const minimal = {objects:[sofa],floors:[{transform:room.floors[0].transform}]}
  const items = inventoryFromCaptures([minimal,{},null,minimal])
  assert.deepEqual(items.map(item=>item.group), ['촬영 1','촬영 4'])
  assert.deepEqual(items.map(item=>item.width), [190,190])
  assert.ok(items.every(item=>!('x' in item || 'z' in item || 'angle' in item || 'transform' in item)))
  assert.deepEqual(inventoryFromCaptures(null),[])
})

test('direct native room selection preserves walk numbers and skips missing geometry',async()=>{
  const {measuredRooms}=await import('../src/roomplan.js')
  const rooms=measuredRooms([null,{},room])
  assert.equal(rooms.length,1)
  assert.equal(rooms[0].name,'촬영 3')
  assert.equal(rooms[0].width,600)
  assert.equal(rooms[0].openings.length,2)
})
