import test from 'node:test'
import assert from 'node:assert/strict'
import {setImmediate as settle, setTimeout as wait} from 'node:timers/promises'
import {cardProbe,localProbe,monitor} from './connection.js'

const path='/view/c7f43331-86b6-4687-a6bf-08dafed81466/'
const local='http://127.0.0.1:51234'+path
test('only an explicitly marked Mac preview may check its own short-lived endpoint',async()=>{
  let requests=0
  const request=async (url,opts)=>{
    requests++
    assert.equal(url.href,local+'status')
    assert.equal(opts.method,'GET')
    assert.equal(opts.mode,'same-origin')
    assert.equal(opts.credentials,'omit')
    assert.equal(opts.redirect,'error')
    assert.equal(opts.cache,'no-store')
    assert.equal(opts.referrerPolicy,'no-referrer')
    return {ok:true,json:async()=>({connected:true,host:'Claude'})}
  }
  assert.equal(localProbe(false,new URL(local),request),null)
  for (const url of ['file:///preview.html', 'https://example.org'+path, 'http://localhost:51234'+path,
    'https://127.0.0.1:4433'+path,'http://127.0.0.1'+path,'http://user@127.0.0.1:51234'+path,
    'http://127.0.0.1:51234/view/other/',local+'index.html',local+'?test',local+'#test']) {
    assert.equal(localProbe(true,new URL(url),request),null)
  }
  assert.equal(requests,0)
  assert.deepEqual(await localProbe(true,new URL(local),request)(),{state:'connected',host:'Claude'})
  assert.equal(requests,1)
  assert.deepEqual(await localProbe(true,new URL(local),async()=>({ok:false}))(),{state:'disconnected'})
})

test('card only asks for its app-visible read-only status, never trusts a tool preview as evidence',async()=>{
  const unsupported=cardProbe({getHostCapabilities:()=>({})})
  assert.deepEqual(await unsupported(),{state:'unverified'})
  for (const [response,expected] of [
    [{structuredContent:{connected:true,host:'Codex'}},{state:'connected',host:'Codex'}],
    [{structuredContent:{connected:true,host:'unexpected name'}},{state:'connected',host:''}],
    [{structuredContent:{connected:false}},{state:'disconnected'}],
    [{isError:true,structuredContent:{connected:true}},{state:'unverified'}],
    [{_meta:{compressed:'sample'}},{state:'unverified'}],
  ]) {
    const probe=cardProbe({getHostCapabilities:()=>({serverTools:{}}),callServerTool:async (request,opts)=>{
      assert.deepEqual(request,{name:'connection_status',arguments:{}})
      assert.ok(opts.timeout>0 && opts.timeout<5000)
      return response
    }})
    assert.deepEqual(await probe(),expected)
  }
})

test('denied MCP calls never trigger repeating requests or reveal host messages',async t=>{
  const page=new EventTarget()
  let count=0,last
  const probe=cardProbe({getHostCapabilities:()=>({serverTools:{}}),callServerTool:async()=>{
    count++
    throw Error('Permission denied: private data')
  }})
  t.after(monitor(probe,s=>last=s,{interval:1,page}))
  await wait(15)
  assert.equal(count,1)
  assert.equal(last.state,'unverified')
  assert.doesNotMatch(JSON.stringify(last),/private/)
  await last.retry()
  assert.equal(count,2)
})

test('lost connections are cleared, visible pages can retry, and hidden probes stop',async t=>{
  const page=new EventTarget()
  let count=0,last
  const probe=async()=>{
    count++
    if (count===2) return new Promise(()=>{})
    return {state:'connected',host:'ChatGPT'}
  }
  t.after(monitor(probe,s=>last=s,{interval:2,timeout:6,page}))
  await settle()
  assert.equal(last.state,'connected')
  page.hidden=true
  page.dispatchEvent(new Event('visibilitychange'))
  await wait(15)
  assert.equal(count,1)
  page.hidden=false
  page.dispatchEvent(new Event('visibilitychange'))
  assert.equal(last.state,'checking')
  await wait(15)
  assert.equal(last.state,'disconnected')
  assert.equal(count,2)
  await last.retry()
  assert.equal(last.state,'connected')
})
