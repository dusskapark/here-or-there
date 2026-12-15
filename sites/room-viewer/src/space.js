export const rooms = [{ key: 'all', label: '집 전체', view: [0, 0, 0, 4, 4] }]
export const initialState = {
  mode: 'furnished', plan: false, loft: false, walls: false,
  room: 'all', measuring: false, revision: 0,
}
export function update(state, action) {
  switch (action.type) {
    case 'cancel':
      return state.measuring ? {...state, measuring:false} : state
    case 'room':
      return {...state, room: action.value, revision: state.revision+1, measuring:false}
    case 'plan':
      return {...state, plan:action.value, revision: state.revision+1, measuring:false}
    case 'mode':
      return {...state, mode: action.value, measuring:false}
    case 'reset':
      return {...state, room: 'all', plan: false, revision:state.revision+1, measuring:false}
    case 'loft':
    case 'measuring':
      return {...state, [action.type]: !state[action.type], ...(action.type==='loft' && {measuring:false})}
    case 'walls':
      return {...state, walls: !state.walls, measuring:false}
    default:
      return state
  }
}
export function visibleLayers({mode, walls, loft}) {
  return {upper:walls, furniture:mode==='furnished', loft, loftProps:loft && mode==='furnished'}
}

// GLTFLoader preserves node extras on groups as well as individual meshes.
// Geometry names and room coordinates aren't part of the layer contract.
export function modelLayers(model) {
  const tags = new Set()
  model.traverse(part=>tags.add(part.userData.layer))
  return {
    furniture: tags.has('furniture') || tags.has('loftProps'),
    walls: tags.has('upper'),
    loft: tags.has('loft') || tags.has('loftProps'),
  }
}

export function syncLayers(parts,state) {
  const visible = visibleLayers(state)
  for (const part of parts) {
    const layer = part.userData.layer
    if (typeof layer==='string' && Object.hasOwn(visible,layer)) part.visible = visible[layer]
  }
}
