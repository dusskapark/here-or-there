// Generate the notices for native dependencies from the pinned versions.
import {readFile, writeFile} from 'node:fs/promises'
import {fileURLToPath} from 'node:url'
import {resolve} from 'node:path'

const root = fileURLToPath(new URL('../', import.meta.url))
const read = name => readFile(resolve(root, name), 'utf8')
const groups = new Map()
function add(name, version, license, contents) {
  const text = contents.trim()
  if (!text || !version || !license) throw new Error('Missing notice for ' + name)
  const title = name
  // Packages sharing an upstream text can still declare different SPDX identifiers.
  const key = title + '\n' + text
  if (!groups.has(key)) groups.set(key, {title, packages: [], text})
  groups.get(key).packages.push({name, version, license})
}
const zip = (await read('ios/project.yml')).match(/ZIPFoundation:\s+url: [^\n]+\s+exactVersion: ([\d.]+)/)?.[1]
add('ZIPFoundation', zip, 'MIT', await read('tools/licenses/ZIPFoundation-' + zip + '.txt'))


// Include packages linked by the IDFA-free FirebaseAnalyticsCore product only.
const pins = JSON.parse(await read('ios/SpatialCapture.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved')).pins
const analytics = [
  ['firebase-ios-sdk','Firebase Apple SDK'], ['googleappmeasurement','GoogleAppMeasurement'],
  ['googleutilities','GoogleUtilities'], ['promises','Promises'],
  ['googledatatransport','GoogleDataTransport'], ['nanopb','nanopb']
]
for (const [identity,name] of analytics) {
  const version = pins.find(pin=>pin.identity===identity)?.state.version
  const file = identity==='nanopb'?'nanopb-Zlib':identity==='googleutilities'?'GoogleUtilities-Apache-2.0':'Firebase-Apache-2.0'
  add(name,version,identity==='nanopb'?'Zlib':'Apache-2.0',await read('tools/licenses/'+file+'.txt'))
}

const notices = [...groups.values()].sort((a,b) => a.title.localeCompare(b.title, 'en'))
const json = JSON.stringify(notices, null, 2) + '\n'
const file = 'ios/SpatialCaptureMac/OpenSourceNotices.json'
if (process.argv.includes('--check')) {
  if (await read(file) !== json) throw new Error('Run node tools/build_mac_notices.mjs to refresh Mac licenses')
} else {
  await writeFile(resolve(root, file), json)
}
console.log(notices.length, 'notices for', 1 + analytics.length, 'dependencies')
