import {test} from 'node:test'
import assert from 'node:assert/strict'
import {readFile} from 'node:fs/promises'

test('every localised Swift key has the same numbered fields in English and Korean', async () => {
  async function load(language) {
    const url = new URL('../ios/Brand/' + language + '.lproj/Localizable.strings',import.meta.url)
    const contents = await readFile(url,'utf8')
    const pairs = [...contents.matchAll(/^("(?:[^"\\]|\\.)*") = ("(?:[^"\\]|\\.)*");$/gm)]
      .map(([,key,value])=>[JSON.parse(key),JSON.parse(value)])
    assert.ok(pairs.length>600)
    assert.equal(pairs.length, new Map(pairs).size)
    return new Map(pairs)
  }
  const en = await load('en'), ko = await load('ko')
  assert.deepEqual(new Set(en.keys()), new Set(ko.keys()))
  const fields = text => (text.match(/\{\d+\}/g) || []).sort()
  for (const [key, text] of en) {
    assert.doesNotMatch(text, /[가-힣]/)
    assert.deepEqual(fields(text),fields(ko.get(key)),key)
  }
})
