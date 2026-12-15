import {inflateSync} from 'fflate'

// A share contains the Mac GLB header and references to immutable buffers.
// Reassemble the original bytes in memory. No external model URLs are accepted.
export async function sharedModel(manifest, read) {
  const {size,header,parts} = manifest
  if (!Number.isSafeInteger(size) || size<32 || size>32*1024*1024 || !Array.isArray(parts) || parts.length>128)
    throw Error('Invalid shared layout')
  const bytes = new Uint8Array(size)
  const prefix = inflateSync(Uint8Array.from(atob(header),c=>c.charCodeAt(0)),{out:new Uint8Array(Math.min(size,4194332))})
  bytes.set(prefix)
  const meta = JSON.parse(new TextDecoder().decode(prefix.subarray(20,-8)))
  const used = new Set()
  let offset = prefix.length
  for (const v of meta.bufferViews) {
    const stride = v.byteStride ?? 4
    if (v.byteOffset!==offset-prefix.length || !Number.isSafeInteger(v.byteLength) || v.byteLength<=0 ||
        ![4,40].includes(stride) || v.byteLength%stride) throw Error('Invalid layout buffer')
    offset += v.byteLength
  }
  if (offset!==size) throw Error('Unexpected layout size')
  await Promise.all(parts.map(async ([key,indices])=>{
    if (!/^[0-9a-f]{32}$/.test(key)) throw Error('Invalid part')
    const views = indices.map(i=>{
      if (!Number.isInteger(i) || !meta.bufferViews[i] || used.has(i)) throw Error('Invalid layout index')
      used.add(i)
      return meta.bufferViews[i]
    })
    const n = views.reduce((sum,v)=>sum+v.byteLength,0)
    const data = inflateSync(await read(key),{out:new Uint8Array(n+1)})
    if (data.length!==n) throw Error('Incomplete layout')
    let pos = 0
    for (const {byteOffset,byteLength,byteStride=4} of views) {
      const start = prefix.length+byteOffset
      for (let column=0;column<byteStride;column++)
        for (let j=column;j<byteLength;j+=byteStride) bytes[start+j] = data[pos++]
    }
  }))
  if (used.size!==meta.bufferViews.length) throw Error('Missing part')
  return bytes
}

export async function fetchSharedFile(element) {
  const bytes = await sharedModel(JSON.parse(element.textContent), async key=>{
    const response = await fetch('/assets/'+key+'.bin',{credentials:'omit',redirect:'error'})
    if (!response.ok) throw Error('Missing model')
    return new Uint8Array(await response.arrayBuffer())
  })
  return new File([bytes],'Layout.glb')
}
