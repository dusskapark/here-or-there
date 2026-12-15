import React, {useEffect,useRef,useState} from 'react'
import {ArrowLeft,Check,ChevronRight,Cuboid,FileUp,Link2,LoaderCircle,Plus,ScanLine,X} from 'lucide-react'
import {ikeaExamples,lookupIkea,normalizeIkeaUrl} from './ikea.js'
import {readCapture,measuredRooms} from './roomplan.js'
import {types,colors,colorOf,sizeText,dimensions,asItem,id,roomTarget,openGLB,attachGLB} from './planner.js'

export function Sheet({heading,close,back,children}) {
  const ref=useRef()
  useEffect(()=>{ref.current.showModal()},[])
  return <dialog className="pf" ref={ref} onCancel={close} aria-labelledby="pf-heading"
    onClick={e=>{if(e.target===ref.current)close()}}>
    <div className="pf-inner">
      <div className="pf-head">
        {back&&<button className="icon" aria-label="뒤로" onClick={back}><ArrowLeft/></button>}
        <h2 id="pf-heading">{heading}</h2>
        <button className="icon" onClick={close} aria-label="닫기"><X/></button>
      </div>
      {children}
    </div>
  </dialog>
}
function Fields({value,set,room=false}) {
  const field=(key,label,num=false)=><label key={key}>{label}
    <input type={num?'number':'text'} inputMode={num?'decimal':'text'} value={value[key]??''} required
      maxLength={num?undefined:240} step="any" placeholder={num?'cm':'이름 입력'}
      onChange={e=>set({...value,[key]:e.target.value})}/></label>
  return <>
    <div className="pf-row">
      {field('name',room?'공간 이름':'가구 이름')}
      {!room&&<label>종류<select value={value.type} onChange={e=>set({...value,type:e.target.value})}>
        {Object.entries(types).map(([k,v])=><option key={k} value={k}>{v}</option>)}
      </select></label>}
    </div>
    <div className="pf-size">{field('width','가로 (cm)',true)}{field('depth','깊이 (cm)',true)}{field('height',room?'천장 (cm)':'높이 (cm)',true)}</div>
    {!room&&<div className="pf-colors" aria-label="모형 색상">
      {colors.map((color,i)=><button type="button" key={color} aria-pressed={colorOf(value)===color}
        aria-label={['블루','원목','베이지','아이보리','그레이','그린','코랄','차콜'][i]} style={{background:color}}
        onClick={()=>set({...value,color})}>{colorOf(value)===color&&<Check/>}</button>)}
    </div>}
  </>
}
function Notice({error}) {return error?<div className="pf-warn" role="alert">{error}</div>:null}
export function EditItem({draft,mode,close,save,back,ready}) {
  const [value,set]=useState(draft)
  const [error,warn]=useState('')
  const edit=mode==='edit', placed=mode==='placed', update=edit||placed
  function submit(add) {
    try {save(asItem(value),add)} catch(e){warn(e.message)}
  }
  return <Sheet heading={placed?'배치한 가구 수정':edit?'보관함 가구 수정':draft.scanId?'촬영 치수 확인':'가구 직접 등록'} {...{close,back}}>
    <form onSubmit={e=>{e.preventDefault();submit(false)}}>
      {value.scanId&&<p>{value.origin} · {value.group} · {confidence(value)}. 실측한 값으로 보정할 수 있어요.</p>}
      {value.url&&<p>IKEA {value.article} · {value.name}</p>}
      <Fields value={value} set={set}/>
      <p>{placed?'이 공간에 놓인 이 가구만 변경됩니다.':edit?'수정한 치수는 새로 배치할 때부터 적용됩니다.':'외곽 치수에 맞춘 간략한 3D 모형으로 배치합니다.'}</p>
      <Notice error={error}/>
      <div className="pf-buttons">
        <button className={update?'pf-primary':'pf-secondary'}>{update?'변경 저장':'보관함에 등록'}</button>
        {!update&&ready&&<button type="button" className="pf-primary" onClick={()=>submit(true)}>등록하고 배치</button>}
      </div>
    </form>
  </Sheet>
}

export function IkeaForm({close,save,ready}) {
  const [url,change]=useState('')
  const [value,set]=useState(null)
  const [warning,warn]=useState('')
  const [error,fail]=useState('')
  const [busy,wait]=useState(false)
  const active=useRef()
  const service=window.SpatialViewer && window.webkit?.messageHandlers?.lookupIkea
  const productPage=service ? link=>service.postMessage(link) : null
  useEffect(()=>()=>active.current?.abort(),[])
  function reset(input) {
    active.current?.abort()
    change(input); set(null); warn(''); fail(''); wait(false)
  }
  async function search(input) {
    reset(input)
    let clean
    try {clean=normalizeIkeaUrl(input)}catch(e){fail(e.message);return}
    const controller=new AbortController()
    active.current=controller
    wait(true)
    try {
      const found=await lookupIkea(clean,{productPage,signal:controller.signal})
      if(controller.signal.aborted)return
      set(found)
      if (!found.width||!found.depth||!found.height) warn('치수가 빠진 항목을 상품 페이지에서 확인해 주세요.')
    } catch(e) {
      if(controller.signal.aborted)return
      warn(e.message)
      set({name:'',url:clean,type:'other',source:'manual',article:clean.slice(-9,-1)})
    } finally {if(!controller.signal.aborted)wait(false)}
  }
  function submit(add) {try {save(asItem(value),add)}catch(e){fail(e.message)}}
  return <Sheet heading="IKEA 상품 추가" close={close}>
    <form onSubmit={e=>{e.preventDefault();search(url)}}>
      <label>IKEA 공식 상품 링크</label>
      <div className="pf-url">
        <input aria-label="IKEA 상품 URL" type="url" placeholder="https://www.ikea.com/sg/en/p/…" value={url}
          onChange={e=>reset(e.target.value)} required autoComplete="off" spellCheck="false"/>
        <button disabled={busy} className="pf-primary">{busy?<LoaderCircle className="spinner"/>:<Link2/>}조회</button>
      </div>
    </form>
    {!value&&<>
      <p>{service?'목록에 없는 제품은 조회를 누르면 IKEA에서 확인합니다. 상품 링크만 전송합니다.':'오프라인 상품 목록에 없는 제품은 치수를 직접 입력하세요.'}</p>
      <h3>바로 써볼 수 있는 상품</h3>
      <div className="pf-examples">{ikeaExamples.map(item=>
        <button key={item.article} onClick={()=>search(item.url)}>{item.name.split(' ')[0]} · {types[item.type]} {item.type==='shelf'?item.height:''}</button>)}</div>
    </>}
    <Notice error={warning}/>
    {value&&<>
      <p>IKEA {value.article} · {value.source==='catalog'?'저장된 상품 정보':value.source==='ikea'?'상품 페이지에서 확인':'직접 입력'}</p>
      <Fields value={value} set={set}/>
      <p>제품 외곽 치수로 만든 3D 모형입니다. 조절식 가구는 사용할 높이를 확인해 주세요.</p>
    </>}
    <Notice error={error}/>
    {value&&<div className="pf-buttons">
      <button className="pf-secondary" onClick={()=>submit(false)}>보관함에 등록</button>
      {ready&&<button className="pf-primary" onClick={()=>submit(true)}>등록하고 배치</button>}
    </div>}
  </Sheet>
}

function confidence(v) {
  if(v.confidence==='model')return '모델 기준 추정'
  if(v.confidence==='low')return '치수 확인 필요'
  if(v.needsCheck)return '붙박이 여부 확인'
  return v.confidence==='high'?'신뢰도 높음':'신뢰도 보통'
}
export function ScanForm({source,setSource,library,close,register,manual}) {
  const [error,warn]=useState('')
  const [busy,wait]=useState(false),[group,filter]=useState('')
  const input=useRef()
  async function read(file) {
    if(!file)return
    wait(true); warn('')
    try {
      const data=await readCapture(file)
      const items=data.rooms.flatMap(r=>r.items)
      if(!items.length)throw Error('이 촬영에 이동 가능한 가구가 없습니다.')
      setSource({name:data.name,items});filter('')
    } catch(e){warn(e.message)} finally{wait(false)}
  }
  const groups=[...new Set(source.items.map(i=>i.group))]
  return <Sheet heading="촬영한 가구 가져오기" close={close}>
    <p>RoomPlan의 가로 × 깊이 × 높이를 읽습니다. 같은 가구가 여러 구간에 잡혔다면 한 번만 등록하세요.</p>
    <input type="file" hidden ref={input} accept=".zip,.json" onChange={e=>{read(e.target.files[0]);e.target.value=''}}/>
    <div className="pf-buttons">
      <button className="pf-secondary" disabled={busy} onClick={()=>input.current.click()}><FileUp/>{busy?'읽는 중…':'촬영 ZIP · JSON'}</button>
      <button className="pf-secondary" onClick={manual}><Plus/>직접 입력</button>
    </div>
    <Notice error={error}/>
    {source.items.length?<><div className="pf-row"><h3>{source.name} · {source.items.length}개</h3>
      {groups.length>1&&<select aria-label="촬영 구간" value={group} onChange={e=>filter(e.target.value)}>
        <option value="">전체 구간</option>{groups.map(g=><option key={g}>{g}</option>)}</select>}</div>
      <div className="pf-scan">{source.items.filter(i=>!group||i.group===group).map(i=>{
        const scanId=[source.name,i.id,i.width,i.depth,i.height].join('/')
        const done=library.some(v=>v.scanId===scanId)
        return <button key={i.id} disabled={done} onClick={()=>register({...i,scanId,origin:source.name,source:'scan'})}>
          <span><strong>{i.name}</strong> · {i.group}<small>{sizeText(i)}</small></span>
          <em className={!done&&i.needsCheck?'caution':''}>{done?'등록됨':confidence(i)}</em>
          {done?<Check/>:<ChevronRight/>}
        </button>
      })}</div></>:<p>RoomPlan 기록이 없으면 실측한 가구를 직접 입력할 수 있어요.</p>}
  </Sheet>
}

export function NewTarget({close,add}) {
  const [kind,pick]=useState('capture')
  const [value,set]=useState({name:'새 집',width:400,depth:350,height:250})
  const [rooms,list]=useState(()=>measuredRooms(window.SpatialViewer?.captures)), [room,select]=useState(0)
  const [glb,load]=useState(null), [busy,wait]=useState(false)
  const [error,warn]=useState('')
  async function read(file) {
    if(!file)return
    wait(true);warn('');list([]);load(null);select(0)
    try {
      if(kind==='glb'){
        load(await openGLB(file));set({...value,name:file.name.replace(/\.glb$/i,'')})
      }else{
        const data=await readCapture(file)
        const available=data.rooms.filter(r=>r.width&&r.depth&&r.height)
        if(!available.length)throw Error('벽과 바닥 치수를 읽을 수 없어요. 방 크기를 입력해 주세요.')
        list(available);set({...value,name:data.name})
      }
    }catch(e){warn(e.message)}finally{wait(false)}
  }
  function create(e) {
    e.preventDefault()
    try {
      const name=value.name.trim()
      if(!name)throw Error('공간 이름을 입력하세요.')
      if(kind==='capture')add(roomTarget(rooms[room],name+(rooms.length>1?' · '+rooms[room].name:'')))
      if(kind==='room')add({...dimensions(value,true),id:id(),kind})
      if(kind==='glb'){
        const target={name,kind,id:id(),fingerprint:glb.fingerprint}
        attachGLB(target,glb);add(target)
      }
    }catch(e){warn(e.message)}
  }
  return <Sheet heading="새 집 추가" close={close}>
    <div className="pf-tabs">{[['capture',ScanLine,'촬영 파일'],['room',Plus,'치수 입력'],['glb',Cuboid,'GLB']].map(([key,Icon,caption])=>
      <button key={key} disabled={busy} aria-pressed={kind===key} onClick={()=>{pick(key);warn('')}}><Icon/>{caption}</button>)}</div>
    <form onSubmit={create}>
      {kind==='room'?<Fields value={value} set={set} room/>:<>
        <p>{kind==='glb'?'미터 단위의 단일 GLB를 사용하세요. 가장 낮은 면을 바닥으로 가정하며 벽 충돌은 검사하지 않습니다. 다시 열 때 같은 파일이 필요합니다.':'아래에서 촬영 구간을 고르세요. 다른 집은 촬영 ZIP 또는 RoomPlan JSON을 열어 추가할 수 있어요.'}</p>
        <input type="file" key={kind} aria-label="새 집 파일" disabled={busy} accept={kind==='glb'?'.glb':'.zip,.json'}
          onChange={e=>{read(e.target.files[0]);e.target.value=''}}/>
        {busy&&<p>파일 확인 중…</p>}
        {kind==='capture'&&rooms.length>0&&<label>가져올 구간<select value={room} onChange={e=>select(Number(e.target.value))}>
          {rooms.map((r,i)=><option key={r.id} value={i}>{r.name} · 벽 {r.walls.length}개 구간 · {sizeText(r)}</option>)}
        </select></label>}
        <label>공간 이름<input required maxLength={120} value={value.name} onChange={e=>set({...value,name:e.target.value})}/></label>
      </>}
      <Notice error={error}/>
      <button className="pf-primary" disabled={busy||(kind==='capture'&&!rooms.length)||(kind==='glb'&&!glb)}>이 공간에서 배치하기</button>
    </form>
  </Sheet>
}
