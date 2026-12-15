import React, { useEffect, useRef, useState } from 'react'
import {
  Armchair, Bath, BedDouble, BedSingle, Box, Check, ChevronDown, CircleHelp,
  CookingPot, Cuboid, DoorOpen, Fence, House, Image as ImageIcon, LampDesk,
  LoaderCircle, Minus, Mouse, PanelLeftClose, PanelLeftOpen, Plus, RotateCcw,
  Ruler, Scan, ShowerHead, Sofa, SquareDashed, X,
} from 'lucide-react'
import { modelLayers, rooms } from './space.js'
import ModelLayers from './ModelLayers.jsx'

const roomIcons = [House, DoorOpen, Sofa, CookingPot, BedDouble, BedSingle, LampDesk, Bath, ShowerHead, Fence]
const modes = [['furnished', Armchair, '현재 배치'],['empty',Box,'빈집']]
const views = [[false,Cuboid,'입체'],[true,SquareDashed,'평면']]
function Choice({items, label, selected, select}) {
  return <div className="choice" role="group" aria-label={label}>
    {items.map(([value, Icon, caption]) =>
      <button key={caption} aria-pressed={selected===value} onClick={()=>select(value)}>
        <Icon/>{caption}
      </button>)}
  </div>
}

function Places({room, choose, collapse}) {
  const [hover, mark] = useState(null)
  return <aside className="places glass" aria-label="공간 탐색">
    <div className="panel-head"><h2>공간 탐색</h2>
      <button className="icon" onClick={collapse} title="공간 목록 접기" aria-label="공간 목록 접기"><PanelLeftClose/></button></div>
    <nav aria-label="공간 선택">
      {rooms.map((r,i)=>{
        const Icon = roomIcons[i]
        return <button key={r.key} aria-pressed={room===r.key} onClick={()=>choose(r.key)}
          onPointerEnter={()=>mark(r.key)} onPointerLeave={()=>mark(null)}>
          <Icon/>{r.label}
          {room===r.key && <Check className="tick"/>}
        </button>
      })}
    </nav>
  </aside>
}

function Dialog({close, sampleLayout}) {
  const ref = useRef()
  useEffect(()=>{ref.current.showModal()},[])
  return <dialog ref={ref} aria-labelledby="dialog-title" onClose={close}
    onClick={e=>{if (e.target===ref.current) close()}}>
    <div className="sheet">
      <button className="icon close" aria-label="닫기" onClick={close}><X/></button>
      <h2 id="dialog-title">뷰어 사용법</h2>
      <h3>보기와 이동</h3>
      <p>한 손가락으로 돌리고 두 손가락으로 이동하거나 확대하세요. 평면에서는 한 손가락으로 이동합니다. 마우스는 왼쪽 버튼으로 회전하고 오른쪽 버튼으로 이동합니다.</p>
      <h3>거리 측정</h3>
      <p>자 아이콘을 누른 뒤 모델 표면에서 두 지점을 선택하세요. 모델이 미터 단위일 때의 직선거리입니다. 가구를 구매하기 전에 실제 치수도 확인하세요.</p>

    </div>
  </dialog>
}

function Layer({Icon,label,checked,onChange}) {
  return <button aria-pressed={checked} onClick={onChange}>
    <Icon/>{label}<span className="switch"/>
  </button>
}

export default function Viewer({state,dispatch,sampleLayout,title,fetchModel,onModel,children}) {
  const [panel, setPanel] = useState(sampleLayout)
  const [dialog,setDialog] = useState(false)
  const [ready,setReady] = useState(false)
  const [layers,setLayers] = useState(sampleLayout ? {loft:true,walls:true} : {})
  const [error,setError] = useState(null)
  const [attempt,setAttempt] = useState(0)
  const [status,report] = useState({})
  const canvas = useRef(null)
  const engine = useRef(null)
  const current = useRef(state)
  const act = (type,value)=>dispatch({type,value})
  const choose = value=>act('room',value)
  const noGL = !!error && !ready

  useEffect(()=>{
    current.current=state
    engine.current?.sync(state)
  },[state])

  useEffect(()=>{
    const abort = new AbortController()
    const {signal} = abort
    setError(null)
    setReady(false)
    function fail(message) {
      if (signal.aborted) return
      setError(message)
      setReady(false)
    }
    async function boot() {
      const [driver, data] = await Promise.all([import('./viewer-engine.js'), fetchModel(signal)])
      if (signal.aborted) return
      const mesh = await driver.loadMesh(data)
      if (signal.aborted) return driver.releaseModel(mesh)
      try {
        if (sampleLayout) onModel?.(mesh)
        else setLayers(modelLayers(mesh))
        engine.current = driver.createViewer(canvas.current,mesh,{isSampleLayout:sampleLayout,layered:true,signal,
          report,fail,firstState: current.current})
        setReady(true)
      } catch {
        driver.releaseModel(mesh)
        fail('WebGL 2를 사용할 수 없어 3D 보기를 열지 못했습니다.')
      }
    }
    boot().catch(()=>fail(sampleLayout ? '3D 모델을 불러오지 못했습니다. 파일과 연결을 확인해 주세요.' : 'GLB를 열 수 없습니다. 모델과 포함된 리소스를 확인하세요.'))
    return ()=>{
      abort.abort()
      engine.current?.dispose()
      engine.current=null
    }
  },[attempt])

  useEffect(()=>{
    const keydown = e=>{
      if (dialog || e.target.tagName==='SELECT') return
      if (e.key==='Escape' && state.measuring) act('measuring')
      if (e.key==='+' || e.key==='=') engine.current?.zoom(1.24)
      if (e.key==='-') engine.current?.zoom(1/1.24)
    }
    window.addEventListener('keydown',keydown)
    return ()=>window.removeEventListener('keydown',keydown)
  },[dialog,state.measuring])

  const {measurement,points} = status
  return <main className={['workspace',panel?'has-panel':'','native',sampleLayout?'':'generic'].join(' ')}>
    <header>
      <div className="brand">
        <svg width="36" height="40" viewBox="0 0 40 44" aria-hidden="true">
          <path fill="#e9f1ff" d="M20 2 37.3 12v20L20 42 2.7 32V12z"/>
          <path fill="#a7c4ff" d="M20 22v20L2.7 32V12z"/>
          <path fill="#2760ed" d="m20 22 17.3-10v20L20 42z"/>
          <path d="M20 2 37.3 12v20L20 42 2.7 32V12zM2.7 12 20 22l17.3-10M20 22v20M11.35 17 28.65 7M11.35 17v10L20 32" stroke="#2158dc" strokeWidth="2.5" fill="none" strokeLinejoin="round"/>
          <path d="m20 32 8.65-5V17" stroke="#fff" strokeWidth="2.25" fill="none"/>
        </svg>
        <div><h1>{title}</h1><small>3D 모델</small></div>
      </div>
      {sampleLayout && <div className="mode"><Choice items={modes} label="모델 표시" selected={state.mode} select={m=>act('mode',m)}/></div>}
      <div className="actions">
        {children}
        <button className="icon" title="뷰어 사용법" aria-label="뷰어 사용법" onClick={()=>setDialog(true)}><CircleHelp/></button>
      </div>
    </header>
    <div className="stage">
      <canvas ref={canvas} key={attempt} tabIndex="0" className={state.measuring?'measuring':''}
        aria-label="3D 공간. 드래그로 회전하고 두 손가락으로 이동하거나 확대하세요."/>
      {measurement && state.measuring && <output style={{left:measurement.x, top:measurement.y}}>약 {measurement.cm} cm</output>}
      {!ready && !noGL && <div className="loading" role="status"><LoaderCircle className="spinner"/>공간을 여는 중…</div>}
      {noGL && <div className="problem"><p>{error}</p>
        <button onClick={()=>setAttempt(v=>v+1)}>다시 시도</button></div>}
    </div>
    {sampleLayout && (panel?
      <Places room={state.room} choose={choose} collapse={()=>setPanel(false)}/> :
      <button className="icon glass show-panel" aria-label="공간 목록 열기" onClick={()=>setPanel(true)}><PanelLeftOpen/></button>)}
    <div className="view-buttons glass"><Choice label="시점" items={views} selected={state.plan} select={v=>act('plan',v)}/></div>
    <div className="rail glass">
      <button className="icon" aria-label="확대" title="확대" onClick={()=>engine.current?.zoom(1.24)}><Plus/></button>
      <button className="icon" aria-label="축소" title="축소" onClick={()=>engine.current?.zoom(1/1.24)}><Minus/></button>
      <div className="divider"/>
      <button className="icon" aria-label="시점 초기화" title="시점 초기화" onClick={()=>act('reset')}>
        <RotateCcw/>
      </button>
    </div>
    <div className="bottom">
      {sampleLayout && <label className="room-picker glass">
        <Scan/><span>{rooms.find(r=>r.key===state.room).label}</span><ChevronDown/>
        <select aria-label="공간 선택" value={state.room} onChange={e=>choose(e.target.value)}>
          {rooms.map(r=><option key={r.key} value={r.key}>{r.label}</option>)}
        </select></label>}
      <div className="dock glass">
        <ModelLayers {...{Layer,layers,state,act}} divider/>
        <button className="ruler" aria-pressed={state.measuring} onClick={()=>act('measuring')} disabled={!ready}><Ruler/>거리 측정</button>
      </div>
    </div>
    {state.measuring && <div className="prompt" role="status">
      {points===2?'다시 누르면 새로 측정합니다':points===1?'두 번째 점을 선택하세요':'모델에서 첫 번째 점을 선택하세요'}
      <button className="icon" aria-label="측정 종료" onClick={()=>act('measuring')}><X/></button></div>}
    <div className="hint"><Mouse/>{state.plan?'드래그로 이동':'드래그로 회전'}<span/>휠로 확대</div>
    {dialog && <Dialog sampleLayout={sampleLayout} close={()=>setDialog(false)}/>}
  </main>
}
