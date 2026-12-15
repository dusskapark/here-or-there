import {inflateSync} from 'fflate'

// The Mac groups equal byte positions before compression. Reconstruct each
// interleaved vertex block and index block inside its bounds, without URLs.
export function unpackTemporary(packed,size) {
  if (!Number.isInteger(size) || size<32 || size>33554432 || packed.length>25165824) throw Error()
  const columns=inflateSync(packed,{out:new Uint8Array(size+1)})
  if (columns.length!==size) throw Error()
  const view=new DataView(columns.buffer,columns.byteOffset,size)
  const start=view.getUint32(12,true)+28
  if (view.getUint32(0,true)!==0x46546c67 || view.getUint32(8,true)!==size || start>4194332 || start>=size) throw Error()
  const metadata=JSON.parse(new TextDecoder().decode(columns.subarray(20,start-8)))
  const bytes=new Uint8Array(size)
  bytes.set(columns.subarray(0,start))
  let n=start
  for(const {byteOffset,byteStride=4,byteLength} of metadata.bufferViews) {
    if (byteOffset!==n-start || ![40,4].includes(byteStride) || !Number.isInteger(byteLength) ||
        byteLength<=0 || byteLength%byteStride || n+byteLength>size) throw Error()
    const offset=n
    for(let column=0;column<byteStride;column++)
      for(let j=column;j<byteLength;j+=byteStride) bytes[offset+j]=columns[n++]
  }
  if(n!==size) throw Error()
  return bytes
}

export async function readTemporary(element) {
  const response=await fetch(element.dataset.source,{cache:'no-store',credentials:'omit',redirect:'error'})
  if (response.status===410) return null
  if (!response.ok) throw Error()
  const bytes=unpackTemporary(new Uint8Array(await response.arrayBuffer()),Number(element.dataset.bytes))
  return new File([bytes],'Layout.glb')
}
