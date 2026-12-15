import React,{useState,useEffect,useRef,useMemo} from 'react'
import {
  ArrowLeft,ArrowUpRight,Check,ChevronDown,ChevronRight,CirclePlus,Copy,Cuboid,DoorOpen,
  FilePlus2,GripVertical,House,Link2,LoaderCircle,Maximize,Minus,Move,PackageOpen,Pencil,
  Plus,Redo2,RotateCcw,RotateCw,ScanLine,SquareDashed,Trash2,TriangleAlert,Undo2,X
} from 'lucide-react'
import {initialState,rooms} from './space.js'
import {inventoryFromCaptures} from './roomplan.js'

import {
  loadBook,saveBook,id,makePlacement,revise,emptyHistory,types,colorOf,sizeText,
  openGLB,attachGLB,fileFor,forgetFile,angleOf,
} from './planner.js'
import {Sheet,EditItem,ScanForm,NewTarget,IkeaForm} from './PlannerForms.jsx'
import './planner.css'


const emptyList=[]
const initialView={...initialState,editing:true,mode:'empty'}

function IconButton({label,icon:Icon,...props}) {
  return <button type="button" className="icon" aria-label={label} title={label} {...props}><Icon/></button>
}
function Thumbnail({item}) {
  const storage=['cabinet','shelf','appliance','wardrobe','other'].includes(item.type)
  const color=colorOf(item)
  return <svg className="ps-thumb" viewBox="0 0 64 56" aria-hidden="true" fill={color} stroke="#2a384f46" strokeWidth="1" strokeLinejoin="round">
    <ellipse cx="31" cy="45" rx="26" ry="5" fill="#42567518" stroke="none"/>
    {storage?<g>
      <path d="M15 12 27 6 50 10 38 17Z" fill={color}/><path d="M15 12 27 6 50 10 38 17Z" fill="#ffffff44"/>
      <path d="M38 17 50 10 50 40 38 48Z"/><path d="M38 17 50 10 50 40 38 48Z" fill="#273c522e"/>
      <path d="M15 12 38 17 38 48 15 43Z"/>
      {item.type==='shelf'?<path fill="#1e334e57" d="M17 15 36 19V30L17 26Z M17 29 36 33V45L17 41Z M26 17V44"/>:<path d="M27 15V45M24 26V32 M30 27V33"/>}
    </g>:item.type==='rug'?<path d="M4 31 28 17 60 27 36 42Z M8 31 28 20 55 28 36 39Z"/>:
      <g>
        <path stroke="#74563d" strokeWidth="3" d="M13 30V42 M41 34V48 M53 27V40"/>
        {['sofa','chair','bed'].includes(item.type)&&<path d="M20 29V12Q20 8 25 9L53 14 Q57 15 57 20V35Z"/>}
        <path d="M8 28 24 20 57 27 42 36Z"/><path d="M8 28 24 20 57 27 42 36Z" fill="#fff4"/>
        <path d="M8 28 42 36V41L8 33Z M42 36 57 27V32L42 41Z"/>
        {item.type==='sofa'&&<path d="M6 34V24L20 17 25 19 12 26V35Z M36 41V30L52 22 58 24V34L42 43Z M23 32 39 24"/>}
        {item.type==='bed'&&<path fill="#fff9" d="M16 25 25 20 54 26 46 31Z"/>}
      </g>}
  </svg>
}
function useInventory({native,title,fallback}) {
  return useState(()=>{
    const device=inventoryFromCaptures(native?.captures)
    return {name:title,items:device.length?device:fallback}
  })
}

function Stage({target,isSampleLayout,fetchModel,view,selected,list,select,move,fit,engine,ready,markReady,children}) {
  const [error,fail]=useState(''),[attempt,reset]=useState(0)
  const canvas=useRef(),latest=useRef()
  const next=useMemo(()=>({...view,placements:list,selected}),[view,list,selected])
  latest.current={next,move}
  useEffect(()=>{engine.current?.sync(next)},[next])
  const missing=target.kind==='glb'&&!fileFor(target)
  useEffect(()=>{
    const control=new AbortController(),signal=control.signal
    markReady(false);fail('');fit({})
    if(missing)return
    async function run(){
      const driver=await import('./engine.js')
      const model=target.kind==='room'?driver.buildSpace(target):
        await driver.loadMesh(await (target.kind==='glb'?fileFor(target).arrayBuffer():fetchModel(signal)))
      if(signal.aborted)return driver.releaseModel(model)
      try {
        engine.current=driver.createViewer(canvas.current,model,{isSampleLayout,signal,report:()=>{},
          fail:m=>{if(!signal.aborted){fail(m);markReady(false)}},firstState:latest.current.next,
          onMove:(...args)=>latest.current.move(...args),onSelect:select,onFit:fit})
        markReady(true)
      }catch(e){driver.releaseModel(model);throw e}
    }
    run().catch(()=>{if(!signal.aborted)fail('공간을 열 수 없어요. 모델 파일과 WebGL 지원을 확인하세요.')})
    return ()=>{control.abort();engine.current?.dispose();engine.current=null}
  },[target.id,attempt,missing])
  async function reconnect(file) {
    if(!file)return
    try{attachGLB(target,await openGLB(file));reset(v=>v+1)}catch(e){fail(e.message)}
  }
  return <section className="ps-stage">
    <canvas key={target.id+attempt} ref={canvas} aria-label="3D 가구 편집" tabIndex={0}/>
    {missing?<div className="ps-cover"><Cuboid/><strong>{target.name}</strong>지난번 사용한 GLB를 다시 선택하세요.
      <input type="file" accept=".glb" onChange={e=>reconnect(e.target.files[0])}/>{error}</div>:
      error?<div className="ps-cover" role="alert">{error}<button className="pf-secondary" onClick={()=>reset(v=>v+1)}>다시 시도</button></div>:
      !ready?<div className="loading"><LoaderCircle className="spinner"/>공간을 여는 중…</div>:children}
  </section>
}

// The grip handles touch without taking vertical scrolling away from the rest of the list.
function DragCard({item,place,ready,ghost,edit,remove}) {
  const start=useRef()
  function begin(e) {
    if(e.button!==0||!e.isPrimary||!ready)return
    if(e.pointerType!=='mouse'&&!e.target.closest('.ps-grip'))return
    e.currentTarget.setPointerCapture(e.pointerId)
    start.current={x:e.clientX,y:e.clientY,pointer:e.pointerId}
  }
  function drag(e){
    const s=start.current
    if(!s||s.pointer!==e.pointerId)return
    if(Math.hypot(e.clientX-s.x,e.clientY-s.y)>5)s.moved=true
    if(s.moved)ghost({item,x:e.clientX,y:e.clientY})
  }
  function end(e) {
    const s=start.current
    if(!s||s.pointer!==e.pointerId)return
    start.current=null;ghost(null)
    if(s.moved && e.type==='pointerup'){
      const element=document.elementFromPoint(e.clientX,e.clientY)
      if(element?.closest('.ps-stage'))place(item,e.clientX,e.clientY)
    }
    e.currentTarget.dataset.dragged=s.moved?'true':'false'
  }
  return <div className="ps-card">
    <button className="ps-piece" disabled={!ready} aria-label={item.name+' 배치'} title="바닥으로 끌거나 눌러서 배치"
      onPointerDown={begin} onPointerMove={drag} onPointerUp={end} onPointerCancel={end} onLostPointerCapture={end}
      onClick={e=>{if(!e.detail||e.currentTarget.dataset.dragged!=='true')place(item);delete e.currentTarget.dataset.dragged}}>
      <span className="ps-grip"><GripVertical/><Thumbnail item={item}/></span>
      <span className="ps-meta"><strong>{item.url?item.name.split(' ')[0]:item.name}</strong>
        <small>{item.url?'IKEA · ':''}{types[item.type]}</small>
        <small>{sizeText(item)}</small></span>
      {!edit&&<CirclePlus/>}
    </button>
    {edit&&<div className="ps-mini"><IconButton label={item.name+' 수정'} icon={Pencil} onClick={edit}/>
      <IconButton label={item.name+' 삭제'} icon={Trash2} onClick={remove}/></div>}
  </div>
}

export default function Planner(props){
  const {title,native,fetchModel,sampleLayout,exit}=props
  const home=useMemo(()=>exit ? {name:title,kind:'original',id:native?.projectID||'sampleLayout'} :
    {name:'공간 선택',kind:'pick',id:'start-'+native.projectID},[])
  const [book,write]=useState(()=>loadBook(native)), [notice,notify]=useState('')
  const [source,setSource]=useInventory(props)
  const [modal,open]=useState(null),[selected,select]=useState(null),[drag,ghost]=useState(null)
  const [view,viewAs]=useState(initialView),[ready,markReady]=useState(false),[warnings,fit]=useState({})
  const [tab,show]=useState('library'), [history,stack]=useState(emptyHistory)
  const [collapsed,collapse]=useState(false)
  const engine=useRef()
  const target=book.targets.find(t=>t.id===book.last[home.id])||home
  const isSampleLayout=target===home&&sampleLayout
  const list=book.layouts[target.id]||emptyList
  const chosen=list.find(i=>i.id===selected)
  const close=()=>open(null)
  const change=patch=>write(prev=>({...prev,...patch}))
  const reframe=opts=>viewAs(v=>({...v,...opts,revision:v.revision+1}))
  const refresh=useRef(false)
  useEffect(()=>{
    if(!refresh.current){refresh.current=true;return}
    saveBook(native,book).then(()=>notify('')).catch(e=>notify(book.unavailable?e.message:'저장 실패 · 변경 사항은 이 화면에서만 유지됩니다.'))
  },[book])
  function go(next,targets=book.targets) {
    if(target.id!==next.id)markReady(false)
    change({targets,last:{...book.last,[home.id]:next.id}})
    select(null);stack(emptyHistory());viewAs(initialView);show('library');close()
  }
  function commit(action,next=selected) {
    try{
      const result=revise(list,history,action)
      if(!result)return
      stack({past:result.past,future:result.future})
      change({layouts:{...book.layouts,[target.id]:result.list}})
      select(next)
    }catch(e){notify(e.message)}
  }
  const patch=(key,fields)=>commit(items=>items.map(i=>i.id===key?{...i,...fields}:i),key)
  const move=(key,x,z)=>patch(key,{x,z})
  const erase=()=>commit(items=>items.filter(i=>i.id!==selected),null)
  const rotate=amount=>patch(selected,{angle:angleOf(chosen.angle+amount)})
  function place(item,x,y) {
    if(!ready)return
    let point=engine.current?.floorAt(x,y)
    if(!point)return
    const next=makePlacement(item,point)
    commit(items=>[...items,next],next.id)
  }
  function duplicate() {
    const copy={...chosen,id:id(),x:chosen.x+chosen.width/100+.05}
    commit(items=>[...items,copy],copy.id)
  }
  function save(item,add){
    if(modal.kind==='placed')patch(selected,item)
    else if(modal.kind==='edit'){
      change({library:book.library.map(i=>i.id===modal.item.id?{...item,id:i.id}:i)})
    }else{
      const fresh={...item,id:id()}
      change({library:[fresh,...book.library]});show('library')
      if(add)place(fresh)
    }
    close()
  }
  function remove() {
    if(modal.kind==='drop'){
      change({library:book.library.filter(i=>i.id!==modal.item.id)})
    }else{
      const layouts={...book.layouts}
      delete layouts[target.id]
      change({layouts})
      forgetFile(target)
      go(home,book.targets.filter(t=>t.id!==target.id))
    }
    close()
  }
  useEffect(()=>{
    function key(e){
      if(modal||e.target.closest('input,select,textarea')||!ready)return
      if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==='z'){
        e.preventDefault();commit(e.shiftKey?'redo':'undo',null);return
      }
      if(!chosen)return
      const d=e.shiftKey ? .1 : .01
      const offsets={ArrowLeft:[-d,0],ArrowRight:[d,0],ArrowUp:[0,-d],ArrowDown:[0,d]}
      const step=offsets[e.key]
      if(step){e.preventDefault();move(chosen.id,chosen.x+step[0],chosen.z+step[1])}
      if(e.key==='Escape')select(null)
      if(e.key==='Delete'||e.key==='Backspace'){e.preventDefault();erase()}
      if(e.key==='r'||e.key==='R')rotate(-90)
    }
    window.addEventListener('keydown',key)
    return ()=>window.removeEventListener('keydown',key)
  })
  const location=target.kind==='room'?sizeText(target):isSampleLayout?'기본 구조 · 빈집':'GLB · 바닥 추정'
  const kind=modal?.kind
  const card=item=><DragCard key={item.id||item.article} {...{item,place,ready,ghost}}
    edit={item.id?()=>open({kind:'edit',item}):null} remove={()=>open({kind:'drop',item})}/>
  const count=Object.keys(warnings).length
  return <main className={'studio'+(collapsed?' ps-fold':'')+(drag?' ps-dragging':'')}>
    <div className="ps-top">
      {exit&&<><button className="ps-back" onClick={exit} aria-label="뷰어로 돌아가기"><ArrowLeft/><span>뷰어</span></button>
      <div className="ps-divider"/></>}
      <div className="ps-target">
        <House/><div><small>배치할 공간</small><strong>{target.name}</strong></div><ChevronDown/>
        <select aria-label="배치할 공간" value={target.id} onChange={e=>go([home,...book.targets].find(t=>t.id===e.target.value))}>
          {[home,...book.targets].map(t=><option key={t.id} value={t.id}>{t.name}</option>)}
        </select>
      </div>
      <button className="ps-add" onClick={()=>open({kind:'target'})}><FilePlus2/>새 집</button>
      <div className="ps-spacer"/>
      <div className="ps-actions">
        <IconButton label="실행 취소" icon={Undo2} disabled={!history.past.length} onClick={()=>commit('undo',null)}/>
        <IconButton label="다시 실행" icon={Redo2} disabled={!history.future.length} onClick={()=>commit('redo',null)}/>
      </div>
      {exit&&<button className="pf-primary ps-done" onClick={exit}><Check/>완료</button>}
    </div>
    <aside className="ps-library">
      <div className="ps-head"><h2>가구 배치</h2><small>{native?'이 기기에 자동 저장':'이 브라우저에 자동 저장'}</small></div>
      <div className="ps-imports">
        <button className="pf-primary" onClick={()=>open({kind:'ikea'})}><Link2/>IKEA 링크</button>
        <button className="pf-secondary" onClick={()=>open({kind:'scan'})}><ScanLine/>내 가구{source.items.length>0&&<b>{source.items.length}</b>}</button>
        <IconButton label="치수 직접 입력" icon={Plus} onClick={()=>open({kind:'manual'})}/>
        <IconButton label={collapsed?'보관함 펼치기':'보관함 접기'} icon={ChevronDown} onClick={()=>collapse(!collapsed)}/>
      </div>
      <div className="ps-tabs">
        <button aria-pressed={tab==='library'} onClick={()=>show('library')}>보관함</button>
        <button aria-pressed={tab==='placed'} onClick={()=>show('placed')}>배치 목록 · {list.length}{count>0&&<TriangleAlert/>}</button>
      </div>
      <div className="ps-scroll">
        {tab==='library'?<>
          {book.library.length>0&&<><h3>등록한 가구 <span>{book.library.length}</span></h3>{book.library.map(card)}</>}
          {!book.library.length&&source.items.length>0&&<button className="ps-suggest" onClick={()=>open({kind:'scan'})}>
            <ScanLine/><span><strong>{source.items[0].confidence==='model'?'모델':'촬영'}에서 찾은 가구 {source.items.length}개</strong><small>치수 확인하고 등록하기</small></span><ChevronRight/>
          </button>}
        </>:list.length?list.map(i=>
          <button className="ps-placed" key={i.id} aria-pressed={i.id===selected} onClick={()=>select(i.id)}>
            <Thumbnail item={i}/><span className="ps-meta"><strong>{i.name}</strong><small>{sizeText(i)}</small>
              {warnings[i.id]&&<small className="caution">{warnings[i.id]}</small>}</span><ChevronRight/></button>
        ):<div className="ps-empty"><PackageOpen/><p>배치한 가구가 없어요.</p><button onClick={()=>show('library')}>보관함 열기</button></div>}
      </div>
      <div className="ps-note">가로 × 깊이 × 높이 · 치수 기준 간략 모형</div>
    </aside>
    {target.kind==='pick'?<section className="ps-stage">
      <div className="ps-cover"><House/><strong>어디에 배치할까요?</strong>
        촬영 기록을 사용하거나 방 크기를 입력하세요.
        <button className="pf-primary" onClick={()=>open({kind:'target'})}>배치할 공간 추가</button></div>
    </section>:<Stage {...{target,isSampleLayout,fetchModel,view,selected,list,select,move,fit,engine,ready,markReady}}>
      <div className="ps-info glass">
        {isSampleLayout?<label><DoorOpen/><select value={view.room} aria-label="공간 확대" onChange={e=>reframe({room:e.target.value})}>
          {rooms.map(r=><option key={r.key} value={r.key}>{r.label}</option>)}</select></label>:<span>{location}</span>}
        {target!==home&&<IconButton icon={Trash2} label="이 공간 삭제" onClick={()=>open({kind:'remove'})}/>}
      </div>
      <div className="ps-camera glass">
        {[[false,Cuboid,'입체'],[true,SquareDashed,'평면']].map(([plan,Icon,text])=>
          <button key={text} aria-pressed={view.plan===plan} onClick={()=>reframe({plan})}><Icon/>{text}</button>)}
      </div>
      <div className="ps-rail glass">
        <IconButton icon={Plus} label="확대" onClick={()=>engine.current.zoom(1.25)}/>
        <IconButton icon={Minus} label="축소" onClick={()=>engine.current.zoom(.8)}/>
        <IconButton icon={Maximize} label="화면 맞춤" onClick={()=>reframe({room:'all'})}/>
      </div>
      {!chosen?<div className="ps-tip glass"><Move/>가구를 바닥에 끌어 놓거나 눌러서 배치하세요</div>:
        <div className="ps-inspector glass">
          <div className="ps-details">
            <Thumbnail item={chosen}/>
            <div className="ps-meta"><strong>{chosen.name}</strong><small>{sizeText(chosen)} · {chosen.angle}°</small></div>
            {chosen.url&&!native&&<a aria-label="IKEA 상품 보기" href={chosen.url} target="_blank" rel="noreferrer"><ArrowUpRight/></a>}
            <IconButton label="선택 해제" icon={X} onClick={()=>select(null)}/>
          </div>
          <div className={'ps-fit'+(warnings[selected]?' caution':'')} role="status">{warnings[selected]?<TriangleAlert/>:<Check/>}
            {warnings[selected]||'감지된 겹침 없음'}</div>
          <div className="ps-ops">
            <IconButton label="왼쪽 90도 회전" icon={RotateCcw} onClick={()=>rotate(90)}/>
            <IconButton label="오른쪽 90도 회전" icon={RotateCw} onClick={()=>rotate(-90)}/>
            <select aria-label="회전 각도" value={chosen.angle} onChange={e=>patch(selected,{angle:Number(e.target.value)})}>
              {Array.from({length:24},(_,i)=><option key={i} value={i*15}>{i*15}°</option>)}
            </select>
            <IconButton label="치수 수정" icon={Pencil} onClick={()=>open({kind:'placed',item:chosen})}/>
            <IconButton label="가구 복제" icon={Copy} onClick={duplicate}/>
            <IconButton label="배치 삭제" icon={Trash2} onClick={erase}/>
          </div>
        </div>}
    </Stage>}
    {target!==home&&(!ready)&&<button className="ps-remove-failed" onClick={()=>open({kind:'remove'})}>이 공간 삭제</button>}
    {notice&&<div role="alert" className="ps-alert">{notice}</div>}
    {drag&&<div className="ps-ghost" style={{left:drag.x,top:drag.y}}><Thumbnail item={drag.item}/>{sizeText(drag.item)}</div>}
    {kind==='target'&&<NewTarget close={close} add={t=>go(t,[...book.targets,t])}/>}
    {kind==='ikea'&&<IkeaForm {...{close,save,ready}}/>}
    {kind==='scan'&&<ScanForm {...{source,setSource,close}} library={book.library}
      register={item=>open({kind:'register',item})} manual={()=>open({kind:'manual'})}/>}
    {['register','manual','edit','placed'].includes(kind)&&<EditItem {...{close,save,ready}} mode={kind}
      back={kind==='register'?()=>open({kind:'scan'}):null} draft={modal.item||{name:'',type:'other'}}/>}
    {['drop','remove'].includes(kind)&&<Sheet close={close} heading={kind==='drop'?'보관함에서 삭제할까요?':'이 공간을 삭제할까요?'}>
      <p>{kind==='drop'?modal.item.name+'의 등록을 해제합니다. 이미 배치한 가구는 유지됩니다.':target.name+'의 공간과 배치 기록을 삭제합니다. 등록한 가구와 원본 파일은 유지됩니다.'}</p>
      <div className="pf-buttons"><button className="pf-secondary" onClick={close}>취소</button>
        <button className="pf-primary danger" onClick={remove}>삭제</button></div>
    </Sheet>}
  </main>
}
