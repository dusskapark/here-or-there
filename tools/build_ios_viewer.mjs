import { build } from 'esbuild'
import { writeFile } from 'node:fs/promises'
import { fileURLToPath } from 'node:url'

// A single local page with no network requests. The app supplies the GLB separately.
const root = fileURLToPath(new URL('../', import.meta.url))
const result = await build({
  absWorkingDir:root, entryPoints:['sites/room-viewer/src/ios.jsx'], bundle:true,
  outfile:'SpatialViewer.js', platform:'browser', format:'iife', minify:true, legalComments:'inline',
  define:{ 'process.env.NODE_ENV':'"production"' }, target:'safari17', write:false
})
const payload = suffix => result.outputFiles.find(f=>f.path.endsWith(suffix)).text
const js = payload('.js').replaceAll(/<\/script/gi, '<\\/script')
const css = payload('.css')
const html = `<!doctype html>
<html lang="ko"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>3D 모델</title><style>${css}</style></head>
<body><div id="root"></div><script>${js}</script></body></html>`
const output = root + 'ios/SpatialCapture/SpatialViewer.html'
await writeFile(output,html)
console.log(output, Buffer.byteLength(html))
