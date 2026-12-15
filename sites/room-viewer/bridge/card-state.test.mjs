import test from 'node:test'
import assert from 'node:assert/strict'
import {cardHeight,destination} from './card-state.js'

test('the Mac panel and offline fallback are successful results without geometry',()=>{
  assert.equal(destination({structuredContent:{display:'browser_panel'}}),'browser_panel')
  assert.equal(destination({_meta:{display:'browser_panel'}}),'browser_panel')
  assert.equal(destination({structuredContent:{display:'local_html'}},true),'local_html')
  assert.equal(destination({},true),'browser_panel')
  assert.equal(destination({isError:true},true),'host')
  assert.equal(destination({structuredContent:{display:'mcp_app'}}),'host')
  assert.equal(destination({_meta:{compressed:'sample'}}),'model')
  assert.equal(destination({_meta:{compressed:'sample'}},true),'browser_panel')
})

test('only a received layout requests a 3D viewport, within the host limits',()=>{
  for (const state of ['waiting','browser_panel','local_html']) {
    assert.equal(cardHeight(state,564),60)
    assert.equal(cardHeight(state,340),84)
  }
  assert.equal(cardHeight('model',564),338)
  assert.equal(cardHeight('model',1280),420)
  assert.equal(cardHeight('model',320),300)
  assert.equal(cardHeight('model',564,{containerDimensions:{maxHeight:240}}),240)
  assert.equal(cardHeight('model',600,{containerDimensions:{height:400}}),undefined)
  assert.equal(cardHeight('browser_panel',564,{displayMode:'fullscreen'}),undefined)
})
