import {mount} from './scene.jsx'
import {embedded} from './payload.js'
import {localProbe,monitor} from './connection.js'

const viewer = mount()
const probe=localProbe(document.querySelector('meta[name="local-mcp"]')?.content==='1',new URL(location.href))
if (probe) monitor(probe,viewer.connection,{local:true})
else viewer.connection({state:'offline'})
const cover = document.getElementById('cover')
if (cover) cover.hidden = true
try {
  viewer.show(embedded(document.getElementById('layout')))
} catch {
  viewer.message('invalid')
}
