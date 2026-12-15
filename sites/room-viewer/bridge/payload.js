import {inflateSync} from 'fflate'
import {readLocalModel} from '../src/local-model.js'

const limit = 32 * 1024 * 1024

export function embedded(element) {
  if (!element || !['0','1'].includes(element.dataset.plan)) throw Error()
  return {compressed:element.textContent.trim(), bytes:Number(element.dataset.bytes), plan:element.dataset.plan==='1'}
}

export async function unpack({compressed,bytes,plan}) {
  if (typeof plan!=='boolean' || !Number.isSafeInteger(bytes) || bytes<32 || bytes>limit ||
      typeof compressed!=='string' || !compressed.length || compressed.length>46*1024*1024) throw Error()
  const raw = atob(compressed)
  const data = new Uint8Array(raw.length)
  for (let i=0;i<data.length;i++) data[i]=raw.charCodeAt(i)
  // Bound even a dishonest length and detect extra output instead of accepting
  // a valid GLB prefix. Foundation .zlib writes raw DEFLATE.
  const decoded = inflateSync(data,{out:new Uint8Array(bytes+1)})
  if (decoded.length!==bytes) throw Error()
  const file = await readLocalModel({name:'Layout.glb',size:bytes,
    arrayBuffer:async()=>decoded.buffer.slice(decoded.byteOffset,decoded.byteOffset+bytes)})
  return {plan, data:await file.fetchModel()}
}
