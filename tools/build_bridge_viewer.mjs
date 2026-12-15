import {build} from 'esbuild'
import {createHash} from 'node:crypto'
import {readFile,writeFile,mkdir} from 'node:fs/promises'
import {fileURLToPath} from 'node:url'
import {resolve} from 'node:path'

const root = fileURLToPath(new URL('../',import.meta.url))
const out = resolve(root,'ios/BridgeAssets')
await mkdir(out,{recursive:true})

for (const [name,entry] of [['Card','card'],['Viewer','standalone']]) {
  const result = await build({
    absWorkingDir:root,entryPoints:[`sites/room-viewer/bridge/${entry}.js`],bundle:true,
    outfile:name+'.js',platform:'browser',format:'iife',charset:'utf8',minify:true,legalComments:'inline',
    write:false,metafile:true,target:['safari17','chrome110'],define:{'process.env.NODE_ENV':'"production"'}
  })
  const payload = ext=>result.outputFiles.find(f=>f.path.endsWith(ext)).text
  const js = payload('.js').replaceAll(/<\/script/gi,'<\\/script')
  const css = payload('.css')
  const hash = createHash('sha256').update(js).digest('base64')
  const vendors = new Set(Object.keys(result.metafile.inputs).map(k=>
    k.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//)?.[1]).filter(Boolean))
  const licenses = new Set()
  for (const dir of [...vendors].sort()) {
    const file = await readFile(resolve(root,dir,'LICENSE'),'utf8').catch(()=>null)
    if (file) licenses.add(file.trim().replaceAll('--','- -'))
  }
  const card = name==='Card'
  const page = `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'sha256-${hash}'; style-src 'unsafe-inline'; img-src data: blob:; connect-src data: blob:; base-uri 'none'; form-action 'none'">
<title>Here or There · Layout</title>
<link rel="icon" href="data:,">
<style>${css}</style></head>
<body><div id="root"><main class="notice"><strong>Here or There</strong>
<p>JavaScript와 WebGL 2를 지원하는 화면에서 열어 주세요.<br>Open with JavaScript and WebGL 2 enabled.</p></main></div>
${card?'':'<!--LAYOUT-->'}
<script>${js}</script>
<!-- Third-party notices
${[...licenses].join('\n\n')}
-->
</body></html>
`
  if (/예제 공간|scan\.bin|SampleLayout\.glb|iphone-qr|\/api\/ikea|<script[^>]+src=|<link[^>]+stylesheet|furniture\.json|Save GLB|Choose GLB/i.test(page)
      || page.split('<!--LAYOUT-->').length!==(card?1:2)) throw Error('Unexpected bridge asset or dependency')
  await writeFile(resolve(out,name+'.html'),page)
  console.log(name,Buffer.byteLength(page),'bytes')
}
