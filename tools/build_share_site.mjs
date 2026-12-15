// One static entry per layout. No scans, file names or user accounts in the output.
import {createHash} from 'node:crypto'
import {readFile, writeFile, mkdir, stat} from 'node:fs/promises'
import {resolve, join} from 'node:path'
import {fileURLToPath, pathToFileURL} from 'node:url'
import {deflateRawSync,inflateRawSync,gzipSync} from 'node:zlib'
import {build} from 'esbuild'
import {sharedModel} from '../sites/room-viewer/src/shared-model.js'

const root=fileURLToPath(new URL('..',import.meta.url))
const site=join(root,'sites/room-viewer')
const digest = data=>createHash('sha256').update(data).digest('hex').slice(0,32)
const pack = data=>deflateRawSync(data,{level:9})
function check(ok) {
  if (!ok) throw Error('Expected a Here or There Mac layout export')
}

export function extract(html) {
  const model=html.match(/<script type="application\/octet-stream" id="layout" data-plan="([01])" data-bytes="(\d+)">([a-zA-Z0-9+/=]+)<\/script>/)
  const img=html.match(/<div id="cover"><img alt="3D" src="data:image\/jpeg;base64,([a-zA-Z0-9+/=]+)">/)
  check(model && img && Number(model[2])<=32*1024*1024)
  const poster=Buffer.from(img[1],'base64')
  const glb=inflateRawSync(Buffer.from(model[3],'base64'),{maxOutputLength:32*1024*1024})
  check(poster[0]===255 && poster[1]===216 && poster.length<5_000_000 && glb.length===Number(model[2]))
  return {poster,glb,plan:model[1]}
}

export async function partition(glb) {
  check(glb.toString('ascii',0,4)==='glTF' && glb.readUInt32LE(4)===2 && glb.readUInt32LE(8)===glb.length)
  const start=glb.readUInt32LE(12)+28
  check(start<glb.length && start<=4194332)
  const meta=JSON.parse(glb.toString('utf8',20,start-8))
  check(meta.buffers.length===1 && !meta.buffers[0].uri && !meta.images && !meta.textures && !meta.extensions &&
    meta.nodes.length<=3000 && meta.nodes.length*2===meta.bufferViews.length)
  const groups=new Map()
  const manifest={size:glb.length,header:pack(glb.subarray(0,start)).toString('base64'),parts:[]}
  const assets=new Map()
  // Separate the shell from movable objects. Larger objects get their own cache entry.
  for (const [i,node] of meta.nodes.entries()) {
    check(node.mesh===i && !node.extensions && Object.keys(node.extras).join()==='layer')
    const offset=2*i
    const movable=['furniture','loftProps'].includes(node.extras.layer)
    const large=meta.bufferViews[offset].byteLength>=131072 && groups.size<64
    const key=movable ? (large?'object'+i:'small') : 'building'
    if (!groups.has(key)) groups.set(key,[])
    groups.get(key).push(offset,offset+1)
  }
  for (const ids of groups.values()) {
    const blocks=[]
    for (const index of ids) {
      const {byteStride=4,byteLength,byteOffset}=meta.bufferViews[index]
      check([4,40].includes(byteStride) && Number.isSafeInteger(byteOffset) && byteOffset>=0 &&
        Number.isSafeInteger(byteLength) && byteLength>0 && byteLength%byteStride===0 &&
        start+byteOffset+byteLength<=glb.length)
      // Adjacent values of the same component compress well. This is reversible, no quantization.
      const block=Buffer.alloc(byteLength)
      let n=0
      for(let column=0;column<byteStride;column++)
        for(let j=column;j<byteLength;j+=byteStride) block[n++]=glb[start+byteOffset+j]
      blocks.push(block)
    }
    const bytes=pack(Buffer.concat(blocks)),hash=digest(bytes)
    assets.set(hash,bytes)
    manifest.parts.push([hash,ids])
  }
  const restored=await sharedModel(manifest,key=>assets.get(key))
  check(glb.equals(restored))
  return {assets,manifest}
}

export async function client(temporary=false) {
  const {outputFiles}=await build({absWorkingDir:root,entryPoints:[join(site,'src/portable.jsx')],
    outfile:'viewer.js',bundle:true,format:'iife',minify:true,write:false,target:['safari17','chrome110'],
    legalComments:'inline',define:{'process.env.NODE_ENV':'"production"','__SHARE_SITE__':'true','__TEMPORARY_LAYOUT__':String(temporary)}})
  const file=ext=>Buffer.from(outputFiles.find(f=>f.path.endsWith(ext)).contents)
  const js=file('.js'),css=file('.css')
  const icon=await readFile(join(site,'public/here-or-there.png'))
  const template=await readFile(join(root,'ios/SpatialCaptureMac/LayoutPreview.html'),'utf8')
  const notices=template.split('<!-- Third-party notices\n')[1].split('\n-->')[0]
  return {js,css,icon,notices}
}

export async function buildSite(origin, dest, inputs) {
  const base=new URL(origin)
  if (!['https:','http:'].includes(base.protocol) || ![base.origin,base.origin+'/'].includes(origin) ||
      (base.protocol!=='https:' && !['localhost','127.0.0.1'].includes(base.hostname))) throw Error('Use a public HTTPS origin or local loopback for tests')
  if (!inputs.length) throw Error('Select at least one exported Layout.html')
  const {js,css,icon,notices}=await client()
  const pages=[]
  for(const file of inputs) {
    if ((await stat(file)).size>64*1024*1024) throw Error('Layout file too large')
    const {poster,glb,plan}=extract(await readFile(file,'utf8'))
    const {assets,manifest}=await partition(glb)
    const id=digest(Buffer.concat([glb,Buffer.from(plan)]))
    const url=base.origin+'/p/'+id+'/'
    const image=base.origin+'/assets/'+digest(poster)+'.jpg'
    const html=`<!doctype html>
<html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer"><meta name="robots" content="noindex">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' blob: data:; connect-src 'self' blob: data:; base-uri 'none'; form-action 'none'">
<title>3D 배치안 · Here or There</title><link rel="canonical" href="${url}">
<meta property="og:type" content="website"><meta property="og:site_name" content="Here or There">
<meta property="og:title" content="여기저기 · 3D 배치안"><meta property="og:url" content="${url}">
<meta property="og:description" content="공간을 돌려 보고 가구 사이의 거리를 재 보세요.">
<meta property="og:image" content="${image}"><meta property="og:image:alt" content="3D furniture layout">
<meta property="og:image:width" content="1440"><meta property="og:image:height" content="900">
<meta name="twitter:card" content="summary_large_image"><meta name="twitter:image" content="${image}">
<meta name="twitter:title" content="여기저기 · 3D 배치안"><meta name="twitter:description" content="Here or There · Explore this room in 3D.">
<link rel="icon" href="/assets/${digest(icon)}.png">
<link rel="stylesheet" href="/assets/${digest(css)}.css">
<script defer src="/assets/${digest(js)}.js"></script></head>
<body><div id="root"></div>
<div id="cover"><img alt="3D" src="/assets/${digest(poster)}.jpg" fetchpriority="high">
<p>3D 배치안 · Here or There</p><noscript>3D로 보려면 브라우저에서 JavaScript를 켜세요.</noscript></div>
<script type="application/json" id="layout" data-plan="${plan}">${JSON.stringify(manifest)}</script>
</body></html>`
    pages.push({url,id,html,assets,poster,bytes:glb.length,header:Buffer.from(manifest.header,'base64').length})
  }
  // Refuse existing directories so unrelated files can never slip into the deploy folder.
  await mkdir(dest,{mode:0o700})
  await mkdir(join(dest,'assets'))
  const write=(name,data)=>writeFile(join(dest,name),data,{mode:0o600})
  for(const [ext,content] of Object.entries({js,css,png:icon})) await write('assets/'+digest(content)+'.'+ext,content)
  await write('NOTICE.txt',notices)
  await write('_headers','/assets/*\n  Cache-Control: public, max-age=31536000, immutable\n/p/*\n  Cache-Control: public, max-age=0, must-revalidate\n  Referrer-Policy: no-referrer\n')
  const saved=new Set()
  const common=gzipSync(js).length+gzipSync(css).length+icon.length
  for(const {url,id,html,assets,poster,bytes,header} of pages) {
    await mkdir(join(dest,'p',id),{recursive:true})
    await write('p/'+id+'/index.html',html)
    const jpg=digest(poster)+'.jpg'
    let extra=Buffer.byteLength(html)
    if (!saved.has(jpg)) {await write('assets/'+jpg,poster);saved.add(jpg);extra+=poster.length}
    let data=0
    for(const [key,part] of assets) {
      data+=part.length
      if (!saved.has(key)) { await write('assets/'+key+'.bin',part); saved.add(key); extra+=part.length }
    }
    console.log(JSON.stringify({url,original:bytes,model:data+header,poster:poster.length,html:Buffer.byteLength(html),
      additionalStorage:extra,commonGzip:common,firstVisitGzip:common+gzipSync(html).length+poster.length+data}))
  }
}

if (process.argv[1] && import.meta.url===pathToFileURL(process.argv[1]).href) {
  const [origin,dest,...inputs]=process.argv.slice(2)
  if(!inputs.length) throw Error('node tools/build_share_site.mjs https://your-domain output-dir Layout.html [...]')
  await buildSite(origin,resolve(dest),inputs)
}
