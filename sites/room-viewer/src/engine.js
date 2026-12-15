// The native placement stage extends the read-only renderer with its input handlers.
import {createViewer as render} from './viewer-engine.js'
import {placementControls} from './placement-controls.js'

export {buildSpace} from './placement.js'
export {loadMesh, releaseModel} from './viewer-engine.js'

export function createViewer(canvas, model, options) {
  const layout = model.userData.placementSpace
  return render(canvas,model,{...options,layout,placementControls})
}
