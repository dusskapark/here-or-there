import {App} from '@modelcontextprotocol/ext-apps'
import {mount} from './scene.jsx'
import {cardProbe,monitor} from './connection.js'
import {cardHeight,destination} from './card-state.js'

const app = new App({name:'Here or There',version:'1.0.0'}, {}, {autoResize:false})
const viewer = mount()
let received=false, ended=false, browserRequested=false, ready=false
let state='waiting', timer, stopMonitor, lastHeight
function resize() {
  if (!ready || ended) return
  const height=cardHeight(state,innerWidth,app.getHostContext())
  if (height==null || height===lastHeight) return
  lastHeight=height
  app.sendSizeChanged({height}).catch(()=>{})
}
function present(next,metadata) {
  if (ended) return
  clearTimeout(timer)
  state=next
  resize()
  if (next==='model') {
    viewer.show(metadata)
    if (ready && !stopMonitor) stopMonitor=monitor(cardProbe(app),viewer.connection,{interval:20000})
  } else {
    if (next==='host') viewer.connection({state:'unverified'})
    viewer.message(next)
  }
}

// Install handlers before connecting. Restored chats can deliver a result
// before connect resolves. Request space for 3D only after receiving a model.
app.ontoolinput = input => { browserRequested=input.arguments?.browser===true }
app.ontoolresult = payload => {
  if (ended || (received && !payload._meta?.compressed)) return
  received=true
  present(destination(payload,browserRequested),payload._meta)
}
app.ontoolcancelled = ()=>{if (!received) present('host')}
app.onhostcontextchanged = context => {viewer.locale(context.locale);resize()}
app.onteardown = async () => {
  ended=true
  clearTimeout(timer)
  stopMonitor?.()
  viewer.close()
  return {}
}

if (window.parent===window) present('host')
else {
  timer=setTimeout(()=>present(browserRequested?'browser_panel':'host'),15000)
  app.connect().then(()=>{
    if (ended) return
    ready=true
    viewer.locale(app.getHostContext()?.locale)
    resize()
    if (state==='model' && !stopMonitor) stopMonitor=monitor(cardProbe(app),viewer.connection,{interval:20000})
  }).catch(()=>{
    if (!received) present('host')
    else viewer.connection({state:'unverified'})
  })
}
