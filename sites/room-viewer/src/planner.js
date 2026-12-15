import {normalizeIkeaUrl} from './ikea.js'

export const types = { sofa:'소파',chair:'의자',table:'테이블',desk:'책상',bed:'침대',shelf:'선반',cabinet:'수납장',wardrobe:'옷장',rug:'러그',appliance:'가전',other:'기타' }
export const colors = ['#7599ab','#c79661','#d8c5a7','#ece7dd','#626d7e','#88a18c','#bc7764','#414751']
export const sizeText = item=>[item.width,item.depth,item.height].join(' × ')+' cm'
export const id = ()=>Array.from(crypto.getRandomValues(new Uint32Array(3)),v=>v.toString(36)).join('-')
export const angleOf = value=>((value%360)+360)%360
export function colorOf(item) {
  if (colors.includes(item.color)) return item.color
  const name = item.name || ''
  if (/white/i.test(name)) return colors[3]
  if (/black|dark grey/i.test(name)) return colors[7]
  if (/grey/i.test(name)) return colors[4]
  return colors[({sofa:0,bed:2,rug:2,chair:5,appliance:4,wardrobe:3})[item.type]??1]
}
export function dimensions(draft,space=false) {
  const width=Number(draft.width), depth=Number(draft.depth), height=Number(draft.height)
  const min=space?50:.1, max=space?6000:1500
  if (![width,depth,height].every(v=>Number.isFinite(v)&&v>=min&&v<=max))
    throw Error('가로·깊이·높이를 각각 '+min+'~'+max+' cm 범위로 입력하세요.')
  const name = draft.name?.trim()
  if (!name || name.length>240) throw Error('이름을 240자 이내로 입력해 주세요.')
  return {name,width,depth,height}
}
export function asItem(draft) {
  const info = dimensions(draft)
  const type = Object.hasOwn(types,draft.type) ? draft.type : 'other'
  const result={...info,type,color:colorOf(draft),source:draft.source||'manual'}
  if (draft.url) result.url=normalizeIkeaUrl(draft.url)
  for (const key of ['article','origin','confidence','group','scanId']) {
    if (draft[key]) result[key]=draft[key]
  }
  return result
}
export function makePlacement(item, point, angle=0) {
  if (!Number.isFinite(point?.x)||!Number.isFinite(point?.z)) throw Error('화면 안의 바닥으로 옮겨 주세요.')
  return {...asItem(item), id:id(), itemId:item.id, x:point.x,z:point.z,angle:angleOf(angle)}
}
export function roomTarget(room,name) {
  const {walls, floors, openings, center, width, depth, height}=room
  if (!walls.length && !floors.length) throw Error('벽 또는 바닥 치수가 있는 촬영을 선택하세요.')
  return {id:id(),kind:'room',...dimensions({name,width,depth,height},true),center,walls,floors,openings}
}
// Only the new furniture is copied. History lives in memory and always belongs to one destination.
export const emptyHistory=()=>({past:[],future:[]})
export function revise(list,history,action) {
  const {past,future}=history
  if (action==='undo') return past.length ? {list:past.at(-1),past:past.slice(0,-1),future:[list,...future]} : null
  if (action==='redo') return future.length ? {list:future[0],past:[...past,list],future:future.slice(1)} : null
  const next=action(list)
  if (next.length>150) throw Error('한 공간에 가구를 최대 150개까지 놓을 수 있어요.')
  return {list:next,past:[...past.slice(-39),list],future:[]}
}

const key = 'spatial.planner.1'
let snapshot
export function loadBook(native) {
  const empty={library:[],targets:[],layouts:{},last:{}}
  try {
    const raw = snapshot ?? (native ? native.planner : localStorage.getItem(key))
    if (!raw) return empty
    const data = JSON.parse(raw)
    if (!Array.isArray(data.library)||!Array.isArray(data.targets)||!data.layouts||!data.last) throw Error()
    return data
  } catch { return {...empty,unavailable:true} }
}
export async function saveBook(native,book) {
  if (book.unavailable) throw Error('저장된 배치 정보를 읽을 수 없어 이번 변경은 임시로만 유지됩니다.')
  const raw=JSON.stringify(book)
  snapshot=raw
  if (new Blob([raw]).size > 2*1024*1024) throw Error('저장 공간이 부족해요. 사용하지 않는 공간을 정리해 주세요.')
  if (native) {
    const handler=window.webkit?.messageHandlers?.savePlanner
    if (!handler || !await handler.postMessage(raw)) throw Error('기기에 저장하지 못했습니다.')
  } else localStorage.setItem(key,raw)
}

// Imported GLBs stay in memory. Verify identity on re-open even on a LAN HTTP origin (no subtle crypto).
const files=new Map()
export async function openGLB(file) {
  if (!file || file.size>32*1024*1024 || file.size<24) throw Error('32 MiB 이하의 GLB 파일을 선택하세요.')
  const bytes=await file.arrayBuffer(), view=new DataView(bytes)
  if (view.getUint32(0,true)!==0x46546c67||view.getUint32(4,true)!==2||view.getUint32(8,true)!==bytes.byteLength)
    throw Error('GLB 2.0 파일을 확인하세요.')
  let a=2166136261, b=5381
  for(const v of new Uint8Array(bytes)) { a=Math.imul(a^v,16777619); b=Math.imul(b,33)^v }
  return {fingerprint:[bytes.byteLength,a>>>0,b>>>0].join('-'),file}
}
export function attachGLB(target,data) {
  if (data.fingerprint!==target.fingerprint) throw Error('이 공간을 만들 때 사용한 파일을 선택하세요.')
  files.set(target.id,data.file)
}
export function fileFor(target) {return files.get(target.id)}
export function forgetFile(target) {files.delete(target.id)}
