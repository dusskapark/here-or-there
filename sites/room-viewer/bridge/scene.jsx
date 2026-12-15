import React, {useEffect, useReducer, useRef, useState} from 'react'
import {createRoot} from 'react-dom/client'
import {Box, BoxSelect, Minus, Plus, RefreshCw, RotateCcw, Ruler, SquareDashed, X} from 'lucide-react'
import {Choice, Layer} from '../src/WebControls.jsx'
import {createScene, loadMesh, releaseModel} from '../src/viewer-engine.js'
import {initialState, modelLayers, update} from '../src/space.js'
import ModelLayers from '../src/ModelLayers.jsx'
import {unpack} from './payload.js'
import './scene.css'

const translate = language => (korean,english) => language==='ko' ? korean : english

function Brand({language,connection}) {
  const t=translate(language)
  const {state,host,retry}=connection
  const label={
    offline:t('로컬 파일 · MCP 미사용','Local file · MCP off'),
    checking:t('MCP 확인 중','Checking MCP…'),
    connected:t('MCP 연결됨','MCP connected')+(host?' · '+host:''),
    disconnected:t('MCP 연결 끊김','MCP disconnected'),
    unverified:t('MCP 확인 불가','MCP not verified'),
  }[state]
  const retryText=t('MCP 다시 확인','Retry MCP check')
  return <div className="brand">
    <h1>{t('여기저기','Here or There')}</h1>
    <div className="connection" data-status={state}>
      <span role="status" aria-live="polite"><i aria-hidden/>{label}</span>
      {retry && ['unverified','disconnected'].includes(state) &&
        <button aria-label={retryText} title={retryText} onClick={retry}><RefreshCw aria-hidden/></button>}
    </div>
  </div>
}

function Status({message,language,connection}) {
  const t=translate(language)
  const text = {
    waiting:t('배치안을 기다리고 있습니다.','Waiting for the layout…'),
    browser_panel:t('3D 모델은 이 Mac의 브라우저 패널에서 열립니다.','View the 3D model in the browser panel on this Mac.'),
    local_html:t('이 Mac에서 저장된 미리보기 파일을 열어 주세요.','Open the saved preview file on this Mac.'),
    loading:t('배치안을 여는 중입니다.','Opening layout…'),
    invalid:t('배치안을 읽지 못했습니다. 원본 앱에서 다시 공유해 주세요.',
      'This layout could not be read. Share it again from the original app.'),
    host:t('이 대화에서 배치안을 받지 못했습니다. 앱을 지원하는 대화에서 다시 열어 주세요.',
      'No layout was received. Reopen this view in a chat that supports MCP Apps.'),
    graphics:t('이 화면에서 3D 보기를 시작하지 못했습니다. WebGL 2를 지원하는 브라우저에서 열어 주세요.',
      'The 3D view could not start. Open it in a browser with WebGL 2.'),
  }
  if (['waiting','browser_panel','local_html'].includes(message)) {
    return <main className="location" role="status"><Box aria-hidden/>{text[message]}</main>
  }
  const waiting = ['waiting','loading'].includes(message)
  return <main className="notice" role={waiting?'status':'alert'}>
    {waiting ? <Box/> : <BoxSelect/>}
    <Brand {...{language,connection}}/>
    <p>{text[message]}</p>
  </main>
}

function Tool({label,Icon,action}) {
  return <button type="button" onClick={action} aria-label={label} title={label}><Icon aria-hidden/></button>
}

function Layout({model,language,fail,connection}) {
  const t=translate(language)
  const canvas=useRef(null)
  const engine=useRef(null)
  const [state,dispatch] = useReducer(update,{...initialState,plan:model.plan})
  const [{measurement,points},report]=useState({})
  const act = (type,value)=>dispatch({type,value})
  const zoom = amount=>engine.current?.zoom(amount)
  useEffect(()=>{
    const abort = new AbortController()
    const {signal}=abort
    try {
      engine.current=createScene(canvas.current,model.mesh,{firstState:state,layered:true,signal,report,fail})
    } catch {
      releaseModel(model.mesh)
      fail()
    }
    window.addEventListener('keydown',e=>{
      if (e.metaKey || e.ctrlKey || e.altKey) return
      if (e.key==='Escape') act('cancel')
      if (e.key==='=' || e.key==='+') zoom(1.24)
      if (e.key==='-') zoom(1/1.24)
    },{signal})
    return ()=>{abort.abort();engine.current?.dispose()}
  },[])
  useEffect(()=>engine.current?.sync(state),[state])

  return <main className="scene">
    <header>
      <Brand {...{language,connection}}/>
      <Choice label={t('시점','View')} items={[[false,Box,t('입체','3D')],[true,SquareDashed,t('평면','Plan')]]}
        selected={state.plan} select={value=>act('plan',value)}/>
    </header>
    <div className="stage">
      <canvas ref={canvas} tabIndex={0} className={state.measuring?'measuring':''}
        aria-label={t('배치안. 드래그로 회전하고 두 손가락으로 확대하세요.','Layout. Drag to orbit and pinch to zoom.')}/>
      {measurement && state.measuring &&
        <output style={{left:measurement.x,top:measurement.y}}>≈ {measurement.cm} cm</output>}
    </div>
    <footer>
      <div className="tools">
        <ModelLayers {...{Layer,state,act,t}} layers={model.layers}/>
        <button className="ruler" aria-pressed={state.measuring} aria-label={t('거리 측정','Measure')} onClick={()=>act('measuring')}>
          <Ruler aria-hidden/><span>{t('거리 측정','Measure')}</span>
        </button>
      </div>
      <small>{state.plan?t('드래그로 이동','Drag to pan'):t('드래그로 회전','Drag to orbit')}</small>
      <div className="tools zoom">
        <Tool Icon={Minus} label={t('축소','Zoom out')} action={()=>zoom(1/1.24)}/>
        <Tool Icon={RotateCcw} label={t('시점 초기화','Reset view')} action={()=>act('reset')}/>
        <Tool Icon={Plus} label={t('확대','Zoom in')} action={()=>zoom(1.24)}/>
      </div>
    </footer>
    {state.measuring && <div className="message" role="status">
      {points===2?t('다시 누르면 새로 측정합니다','Select another point to start over'):
        points===1?t('두 번째 점을 선택하세요','Select the second point'):t('첫 번째 점을 선택하세요','Select the first point')}
      <Tool Icon={X} label={t('측정 종료','Stop measuring')} action={()=>act('cancel')}/>
    </div>}
  </main>
}

export function mount() {
  const root = createRoot(document.getElementById('root'))
  let version=0, language, message='waiting', model, closed=false, connection={state:'checking'}
  function render() {
    if (closed) return
    const id=version
    const fail=()=>{if (id===version) status('graphics')}
    root.render(model ? <Layout key={id} {...{model,language,fail,connection}}/> : <Status {...{message,language,connection}}/>)
  }
  function locale(locale) {
    if (!locale || closed) return
    language = String(locale).toLowerCase().startsWith('ko') ? 'ko':'en'
    document.documentElement.lang=language
    document.title=translate(language)('여기저기 · 배치안','Here or There · Layout')
    render()
  }
  function status(value) {
    version++
    model=null
    message=value
    render()
  }
  async function show(payload) {
    if (closed) return
    status('loading')
    const id=version
    try {
      const {plan,data}=await unpack(payload)
      if (id!==version) return
      const mesh=await loadMesh(data)
      if (id!==version) return releaseModel(mesh)
      model={mesh,plan,layers:modelLayers(mesh)}
      render()
    } catch {
      if (id===version) status('invalid')
    }
  }
  locale(navigator.language || 'en')
  return {show,locale,message:status,connection(value){connection=value;render()},close(){version++;closed=true;model=null;root.unmount()}}
}
