// Build once for macOS releases. The same file is a model-free static viewer on its own.
import {build} from 'esbuild'
import {createHash} from 'node:crypto'
import {readFile, writeFile} from 'node:fs/promises'
import {fileURLToPath} from 'node:url'
import {resolve} from 'node:path'

const root = fileURLToPath(new URL('../',import.meta.url))
const dir = 'sites/room-viewer'
const result = await build({
  absWorkingDir:root, entryPoints:[dir+'/src/portable.jsx'], bundle:true,
  outfile:'LayoutPreview.js', platform:'browser', format:'iife', minify:true,
  legalComments:'inline', metafile:true, write:false, target:['safari17','chrome110'],
  define:{'process.env.NODE_ENV':'"production"'}
})
const payload = ext => result.outputFiles.find(f=>f.path.endsWith(ext)).text
const js = payload('.js').replaceAll(/<\/script/gi,'<\\/script')
const css = payload('.css')
const hash = createHash('sha256').update(js).digest('base64')
const icon = await readFile(resolve(root,dir,'public/here-or-there.png'),'base64')
const vendors = new Set(Object.keys(result.metafile.inputs).map(k=>
  k.match(/^(.*node_modules\/(?:@[^/]+\/)?[^/]+)\//)?.[1]).filter(Boolean))
const licenses = new Set()
for (const pkg of [...vendors].sort()) {
  const file = await readFile(resolve(root,pkg,'LICENSE'),'utf8').catch(()=>null)
  if (file) licenses.add(file.trim().replaceAll('--','- -'))
}
const page = `<!doctype html>
<html lang="en"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'sha256-${hash}'; style-src 'unsafe-inline'; img-src data: blob:; connect-src data: blob:; base-uri 'none'; form-action 'none'">
<title>Here or There · 3D</title>
<link rel="icon" type="image/png" href="data:image/png;base64,${icon}">
<style>${css}</style></head>
<body><div id="root"></div>
<!--LAYOUT-->
<noscript><div id="instructions">3D로 보려면 이 파일을 브라우저로 여세요. Open this file in a browser with JavaScript enabled.</div></noscript>
<script>${js}</script>
<!-- Third-party notices
${[...licenses].join('\n\n')}
-->
</body></html>\n`
if (/예제 공간|scan\.bin|SampleLayout\.glb|iphone-qr|\/api\/ikea|<script[^>]+src=|<link[^>]+stylesheet|Furniture\.json/i.test(page))
  throw Error('Standalone HTML must not depend on a property, a server, or separate assets')
const output = resolve(root,process.argv[2] ?? 'ios/SpatialCaptureMac/LayoutPreview.html')
await writeFile(output,page)
console.log(output,Buffer.byteLength(page),'bytes')
