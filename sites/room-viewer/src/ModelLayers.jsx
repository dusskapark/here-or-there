import React from 'react'
import {Layers2, Sofa, UnfoldVertical} from 'lucide-react'

export default function ModelLayers({Layer, layers, state, act, t=korean=>korean, divider=false}) {
  const furnished = state.mode==='furnished'
  if (!layers.furniture && !layers.loft && !layers.walls) return null
  return <>
    {layers.furniture && <Layer Icon={Sofa} label={t('가구','Furniture')} checked={furnished}
      onChange={()=>act('mode',furnished?'empty':'furnished')}/>}
    {layers.loft && <Layer Icon={Layers2} label={t('다락','Loft')} checked={state.loft} onChange={()=>act('loft')}/>}
    {layers.walls && <Layer Icon={UnfoldVertical} label={t('전체 높이','Full height')} checked={state.walls} onChange={()=>act('walls')}/>}
    {divider && <div className="divider"/>}
  </>
}
