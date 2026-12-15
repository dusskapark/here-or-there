import { Box3, Vector3 } from 'three'

const pieces = [
  ['observed_sofa', 'sofa', '소파'],
  ['observed_bed', 'bed', '침대'],
  ['observed_desk', 'desk', '책상'],
  ['observed_shelf', 'shelf', '선반'],
  ['observed_table', 'table', '탁자'],
  ['observed_chair', 'chair', '의자'],
]

const cm = metres => Math.round(metres * 1000) / 10

export function modelInventory(model) {
  const items = []
  if (!model) return items
  model.updateWorldMatrix(true, true)
  for (const [key, type, name, surface] of pieces) {
    const node = model.getObjectByName(key + '_furniture')
    if (!node) continue
    const bounds = new Box3().setFromObject(node, true)
    // The GLB groups books and bowls with their furniture. Where a distinct
    // top exists, use its footprint and measure down to the bottom of the legs.
    const top = surface && node.children.find(child => child.material?.name === surface)
    if (top) {
      const base = bounds.min.y
      bounds.setFromObject(top, true)
      bounds.min.y = base
    }
    const size = bounds.getSize(new Vector3())
    const [width, depth, height] = [size.x, size.z, size.y].map(cm)
    if (![width, depth, height].every(n => Number.isFinite(n) && n > 0)) continue
    items.push({ id: 'model-' + key, group: '모델 추정', name, type, width, depth, height,
      confidence: 'model', needsCheck: true })
  }
  return items
}
