// Node 22+. Run locally with the original ZIP and a private destination path:
// node tools/roomplan-inventory.mjs /path/to/capture.zip private/<capture>/furniture.json
import {openAsBlob} from 'node:fs'
import {writeFile} from 'node:fs/promises'
import {basename} from 'node:path'
import {readCapture} from './roomplan.mjs'

const [, , input, output] = process.argv
if (!input || !output || basename(output) !== 'furniture.json') {
  throw new Error('사용법: node tools/roomplan-inventory.mjs <촬영 ZIP> <비공개 폴더>/furniture.json')
}
const {rooms} = await readCapture(new File([await openAsBlob(input)],basename(input)))
// Explicit allow-list. Never copy locations, source filenames, room or scan identifiers.
const items = rooms.flatMap(room => room.items.map(({id, group, name, type, width, depth, height, confidence, needsCheck}) =>
  ({id, group, name, type, width, depth, height, confidence, needsCheck})))
await writeFile(output,JSON.stringify({items},null,2)+'\n',{mode:0o600})
console.log('촬영 구간 %d개, 가구 후보 %d개, 낮은 신뢰도 %d개', rooms.length, items.length,
  items.filter(item=>item.confidence==='low').length)
