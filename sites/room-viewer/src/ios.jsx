import React, {useReducer, useState} from 'react'
import {createRoot} from 'react-dom/client'
import {Armchair} from 'lucide-react'
import {initialState, update} from './space.js'
import './viewer.css'
import Viewer from './Viewer.jsx'
import Planner from './Planner.jsx'
import {modelInventory} from './model-inventory.js'

const native = window.SpatialViewer
const sampleLayout = native.sampleLayout
const title = native.name || '예제 공간'

async function fetchModel() {
  const raw = atob(native.model)
  const bytes = new Uint8Array(raw.length)
  for (let i=0;i<raw.length;i++) bytes[i]=raw.charCodeAt(i)
  return bytes.buffer
}

function App() {
  const [state,dispatch] = useReducer(update,initialState)
  const [planning,toggle] = useState(false)
  const [fallback,setFallback] = useState([])
  const props = {title,sampleLayout,native,fetchModel,fallback}
  if (!native.model) return <Planner {...props}/>
  if (planning) return <Planner {...props} exit={()=>toggle(false)}/>
  return <Viewer {...{title,sampleLayout,state,dispatch,fetchModel}}
    onModel={mesh=>setFallback(modelInventory(mesh))}>
    {!native.previewOnly && <button className="start-planner" onClick={()=>{
      if (state.measuring) dispatch({type:'measuring'})
      toggle(true)
    }}><Armchair/>가구 배치</button>}
  </Viewer>
}

createRoot(document.getElementById('root')).render(<App/>)
