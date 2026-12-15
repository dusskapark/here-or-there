// Only the ephemeral Mac server adds the marker and a same-origin CSP exception.
// A downloaded or published copy never probes localhost.
export function localProbe(marked,url,request=fetch) {
  if (!marked || url.protocol!=='http:' || url.hostname!=='127.0.0.1' || !url.port ||
      url.username || url.password || url.search || url.hash ||
      !/^\/view\/[0-9a-f]{8}-(?:[0-9a-f]{4}-){3}[0-9a-f]{12}\/$/i.test(url.pathname)) return null
  const endpoint = new URL('status',url)
  return async signal=>{
    const response = await request(endpoint,{method:'GET',mode:'same-origin',credentials:'omit',
      redirect:'error',cache:'no-store',referrerPolicy:'no-referrer',signal})
    if (!response.ok) return {state:'disconnected'}
    return result(await response.json())
  }
}

function result(data) {
  if (data?.connected===false) return {state:'disconnected'}
  if (data?.connected!==true) return {state:'unverified'}
  // Never put arbitrary host strings, errors, paths or tool output into the UI.
  const host=['Codex','ChatGPT','Claude','Cursor','VS Code','Mac'].includes(data.host) ? data.host : ''
  return {state:'connected',host}
}

export function cardProbe(app) {
  return async signal=>{
    if (!app.getHostCapabilities()?.serverTools || !app.callServerTool) return {state:'unverified'}
    try {
      const reply=await app.callServerTool({name:'connection_status',arguments:{}},{signal,timeout:4500})
      return reply.isError ? {state:'unverified'} : result(reply.structuredContent)
    } catch (error) {
      if (/closed|disconnect|timed? ?out|transport/i.test(error?.message)) throw error
      // Unsupported or denied by the host. Never loop on an approval prompt.
      return {state:'unverified'}
    }
  }
}

// Serialize checks, cancel hidden requests, and stop on failure until the user retries.
export function monitor(probe,notify,{interval=7000,timeout=5000,local=false,page=document}={}) {
  let active, timer, stopped=false, state='checking', verified=false
  function publish(value) {
    state=value.state
    if (state==='connected') verified=true
    notify({...value,retry:check})
  }
  function cancel() {
    clearTimeout(timer)
    active?.abort()
    active=null
  }
  async function check() {
    if (stopped || active || page.hidden) return
    clearTimeout(timer)
    if (state!=='connected') publish({state:'checking'})
    const controller=active=new AbortController()
    const fail=()=>({state:verified || local ? 'disconnected' : 'unverified'})
    const abort=setTimeout(()=>controller.abort(),timeout)
    const cancelled=new Promise(resolve=>controller.signal.addEventListener('abort',()=>resolve(fail()),{once:true}))
    const next=await Promise.race([probe(controller.signal).catch(fail),cancelled])
    clearTimeout(abort)
    if (active!==controller || stopped) return
    active=null
    publish(next)
    if (state==='connected') timer=setTimeout(check,interval)
  }
  function visibility() {
    if (page.hidden) cancel()
    else if (state==='connected' || state==='checking') {
      state='checking'
      check()
    }
  }
  page.addEventListener('visibilitychange',visibility)
  check()
  return ()=>{
    stopped=true
    cancel()
    page.removeEventListener('visibilitychange',visibility)
  }
}
