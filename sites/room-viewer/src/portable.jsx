import React, {useEffect, useReducer, useRef, useState} from 'react'
import {createRoot} from 'react-dom/client'
import {Box, Download, FolderOpen, Mouse, Minus, Plus, RotateCcw, Ruler, SquareDashed, X} from 'lucide-react'
import {Choice, Layer} from './WebControls.jsx'
import {createScene, loadMesh, releaseModel} from './viewer-engine.js'
import {initialState, modelLayers, update} from './space.js'
import ModelLayers from './ModelLayers.jsx'
import {readLocalModel} from './local-model.js'
import {inflateSync} from 'fflate'
import {fetchSharedFile} from './shared-model.js'
import {readTemporary} from './temporary-model.js'
import './graphite.css'
import './portable.css'

const ko = navigator.language.toLowerCase().startsWith('ko')
const t = (korean, english) => ko ? korean : english
const name = t('여기저기', 'Here or There')
const icon = document.querySelector('link[rel="icon"]').href
const cover = document.getElementById('cover')
const shared = typeof __SHARE_SITE__ !== 'undefined' && __SHARE_SITE__
const temporary = typeof __TEMPORARY_LAYOUT__ !== 'undefined' && __TEMPORARY_LAYOUT__
const views = [[false,Box,t('입체','3D')],[true,SquareDashed,t('평면','Plan')]]
document.documentElement.lang = ko ? 'ko' : 'en'
document.title = name + ' · ' + t('3D 배치안', '3D layout')

function unpack(element) {
  const length = Number(element.dataset.bytes)
  if (!Number.isSafeInteger(length) || length<32 || length>32*1024*1024) throw Error()
  const packed = Uint8Array.from(atob(element.textContent),x=>x.charCodeAt(0))
  const bytes = inflateSync(packed,{out:new Uint8Array(length+1)})
  if (bytes.length!==length) throw Error()
  return new File([bytes],'Layout.glb')
}

function Tool({label, icon:Icon, onClick}) {
  return <button className="icon" aria-label={label} title={label} onClick={onClick}><Icon/></button>
}

function Preview({model, close, fail}) {
  const [state,dispatch] = useReducer(update,{...initialState,plan:model.plan})
  const [status, report] = useState({})
  const engine = useRef(null)
  const canvas = useRef(null)
  const act = (type,value) => dispatch({type,value})
  const {points,measurement} = status
  const zoom = factor => engine.current?.zoom(factor)
  useEffect(()=>{
    const abort = new AbortController()
    try {
      engine.current = createScene(canvas.current,model.mesh,{
        layered:true, signal:abort.signal, report, fail, firstState:state
      })
      if (cover) cover.hidden = true
    } catch {
      releaseModel(model.mesh)
      fail()
    }
    function key(e) {
      if (e.key==='Escape') dispatch({type:'cancel'})
      if (e.metaKey || e.ctrlKey || e.altKey) return
      if (e.key==='+' || e.key==='=') zoom(1.24)
      if (e.key==='-') zoom(1/1.24)
    }
    window.addEventListener('keydown',key,{signal:abort.signal})
    return ()=>{abort.abort(); engine.current?.dispose()}
  },[])
  useEffect(()=>engine.current?.sync(state),[state])

  function download() {
    const link=document.createElement('a')
    link.href=URL.createObjectURL(new Blob([model.bytes],{type:'model/gltf-binary'}))
    link.download='Layout.glb'
    link.click()
    setTimeout(()=>URL.revokeObjectURL(link.href),30000)
  }
  return <main className="workspace generic portable">
    <header>
      <div className="brand"><img src={icon} alt=""/><div>
        <h1>{model.title}</h1><small>{name}</small></div>
      </div>
      {!shared && <div className="actions">
        {model.embedded ?
          <button className="open-model glass" onClick={download} aria-label={t('GLB 저장','Save GLB')}>
            <Download/><span>{t('GLB 저장','Save GLB')}</span></button> :
          <Tool label={t('파일 닫기','Close file')} icon={X} onClick={close}/>}
      </div>}
    </header>
    <div className="stage">
      <canvas ref={canvas} tabIndex="0" className={state.measuring?'measuring':''}
        aria-label={t('3D 배치안. 드래그로 회전하고 두 손가락으로 확대하세요.','3D layout. Drag to orbit and pinch to zoom.')}/>
      {measurement && state.measuring && <output style={{left:measurement.x,top:measurement.y}}>≈ {measurement.cm} cm</output>}
    </div>
    <div className="view-buttons glass">
      <Choice items={views} label={t('시점','View')} selected={state.plan} select={v=>act('plan',v)}/>
    </div>
    <div className="bottom"><div className="dock glass">
      <ModelLayers {...{Layer,state,act,t}} layers={model.layers} divider/>
      <button className="ruler" aria-label={t('거리 측정','Measure')} aria-pressed={state.measuring} onClick={()=>act('measuring')}>
        <Ruler/><span>{t('거리 측정','Measure')}</span></button>
    </div></div>
    <div className="rail glass">
      <Tool label={t('축소','Zoom out')} icon={Minus} onClick={()=>zoom(1/1.24)}/>
      <Tool label={t('시점 초기화','Reset view')} icon={RotateCcw} onClick={()=>act('reset')}/>
      <Tool label={t('확대','Zoom in')} icon={Plus} onClick={()=>zoom(1.24)}/>
    </div>
    <div className="hint"><Mouse/>{state.plan?t('드래그로 이동','Drag to pan'):t('드래그로 회전','Drag to orbit')}<span/>{t('휠로 확대','Scroll to zoom')}</div>
    {state.measuring && <div className="prompt" role="status">
      {points===2?t('다시 누르면 새로 측정합니다','Select another point to start over'):
        points===1?t('두 번째 점을 선택하세요','Select the second point'):t('첫 번째 점을 선택하세요','Select the first point')}
      <Tool label={t('측정 종료','Stop measuring')} icon={X} onClick={()=>act('measuring')}/>
    </div>}
  </main>
}

function App() {
  const [model,setModel] = useState(null)
  const [error,setError] = useState('')
  const [busy,setBusy] = useState(false)
  const picker = useRef(null)
  const embedded = document.getElementById('layout')
  const expired = () => temporary && Date.now()>=Number(embedded.dataset.expires)
  const expire = () => {
    setModel(null)
    cover.hidden=true
    setError(t('공유 링크가 만료되었습니다.','This link has expired.'))
  }
  const fail = () => {
    if (expired()) return expire()
    setModel(null)
    if (embedded) cover.hidden=false
    setError(t('3D를 표시할 수 없습니다. WebGL 2를 지원하는 브라우저에서 열어 주세요.',
      '3D is unavailable. Open this file in a browser with WebGL 2.'))
  }
  async function open(file) {
    if (expired()) return expire()
    if (!file || busy) return
    setBusy(true)
    setError('')
    try {
      const source = await readLocalModel(file)
      const bytes = await source.fetchModel()
      const mesh = await loadMesh(bytes)
      if (expired()) { releaseModel(mesh); return expire() }
      setModel({mesh,bytes,layers:modelLayers(mesh),embedded:!!embedded,plan:embedded?.dataset.plan==='1',
        title:embedded?t('3D 배치안','3D layout'):source.title})
    } catch (err) {
      if (expired()) return expire()
      if (temporary) return setError(t('배치안을 불러오지 못했습니다.','Could not load this layout.'))
      setError(ko && err.name==='Error' && /[가-힣]/.test(err.message) ? err.message :
        t('파일을 열지 못했습니다. GLB 파일을 기기에 저장한 후 다시 선택하세요.',
          'Save a self-contained GLB file (up to 32 MiB) to your device and try again.'))
    } finally { setBusy(false) }
  }
  useEffect(()=>{
    if (!embedded) return
    if (temporary) {
      if (!expired()) readTemporary(embedded).then(file=>file?open(file):expire())
        .catch(()=>expired()?expire():setError(t('배치안을 불러오지 못했습니다.','Could not load this layout.')))
      const end=Number(embedded.dataset.expires)
      // Recheck after the tab was frozen or restored from back/forward cache.
      let timer
      const check=()=>{
        clearTimeout(timer)
        const remaining=end-Date.now()
        if (remaining<=0) expire()
        else timer=setTimeout(check,Math.min(remaining,86400000))
      }
      const restore=e=>{ if (e.persisted) location.reload() }
      check()
      window.addEventListener('pageshow',restore)
      document.addEventListener('visibilitychange',check)
      return ()=>{clearTimeout(timer);window.removeEventListener('pageshow',restore);document.removeEventListener('visibilitychange',check)}
    } else if (shared) {
      fetchSharedFile(embedded).then(open).catch(()=>setError(t('배치안을 불러오지 못했습니다.','Could not load this layout.')))
    } else {
      try { open(unpack(embedded)) } catch { setError(t('파일이 손상되었습니다.','The file is damaged.')) }
    }
  },[])
  if (model) return <Preview model={model} close={()=>setModel(null)} fail={fail}/>
  if (embedded) return error && <p className="prompt" role="alert">{error}</p>
  return <main className="workspace welcome" onDragOver={e=>e.preventDefault()}
    onDrop={e=>{e.preventDefault();open(e.dataTransfer.files[0])}}>
    <div className="open-space">
      <img src={icon} alt=""/><p>{name}</p>
      <h1>{t('3D 배치안 열기','Open a 3D layout')}</h1>
      <p>{t('이 기기나 iCloud Drive, Google Drive에서 GLB 파일을 선택하거나 여기로 끌어오세요.',
        'Choose a GLB from this device, iCloud Drive or Google Drive, or drop it here.')}</p>
      <input ref={picker} type="file" hidden accept=".glb,model/gltf-binary"
        onChange={e=>{open(e.target.files[0]);e.target.value=''}}/>
      <button disabled={busy} onClick={()=>picker.current.click()}><FolderOpen/>
        {busy?t('여는 중…','Opening…'):t('GLB 파일 선택','Choose GLB file')}</button>
      <small>{t('최대 32 MiB · 파일은 이 기기에서만 열립니다.','Up to 32 MiB · Files stay on this device.')}</small>
      {error && <p role="alert">{error}</p>}
    </div>
  </main>
}
createRoot(document.getElementById('root')).render(<App/>)
