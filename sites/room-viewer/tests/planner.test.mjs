import test from 'node:test'
import assert from 'node:assert/strict'
import {asItem,makePlacement,dimensions,revise,emptyHistory,roomTarget,openGLB,attachGLB,fileFor} from '../src/planner.js'
const source={name:'소파',width:175.2,depth:88,height:82,type:'sofa',id:'scan',x:5,z:-2,angle:90,confidence:'low',origin:'테스트',transform:[1,2,3]}
test('registering a scan drops its pose and private raw fields and placing never mutates original',()=>{
 const entry={...asItem(source),id:'lib'}
 assert.equal(entry.transform,undefined)
 assert.equal(entry.x,undefined)
 const p=makePlacement(entry,{x:0,z:1.2},-90)
 assert.equal(p.itemId,entry.id)
 assert.equal(p.angle,270)
 assert.equal(p.width,175.2)
 assert.equal(p.confidence,'low')
 assert.notEqual(p.id,makePlacement(entry,{x:0,z:1}).id)
 assert.equal(source.x,5)
})
test('centimetres are finite and positive, links are official',()=>{
 for(const width of [0,-1,NaN,Infinity,'',90000]) assert.throws(()=>dimensions({...source,width}))
 assert.throws(()=>asItem({...source,url:'javascript:alert()'}))
 assert.throws(()=>makePlacement(source,{x:NaN,z:1}))
})
test('target copies only spatial surfaces, never old furnishings',()=>{
 const r=roomTarget({...source,items:[source],floors:[],walls:[{x:1,z:0}],center:{x:0,z:0}},'새 집')
 assert.equal(r.items,undefined)
 assert.equal(r.walls.length,1)
 assert.equal(r.center.z,0)
})
test('independent undo/redo, redo pruned on edit',()=>{
 const first=revise([],emptyHistory(),()=>[source])
 const undo=revise(first.list,first,'undo')
 assert.deepEqual(undo.list,[])
 assert.deepEqual(revise(undo.list,undo,'redo').list,[source])
 assert.equal(revise([],emptyHistory(),'undo'),null)
 assert.deepEqual(revise([],undo,()=>[1]).future,[])
})
test('a layout cannot be rebound to a different model',async()=>{
 const file=tail=>new Blob([new Uint32Array([0x46546c67,2,24,0,0,tail])])
 const a=await openGLB(file(1)), b=await openGLB(file(2))
 const target={id:'t',fingerprint:a.fingerprint}
 assert.throws(()=>attachGLB(target,b))
 attachGLB(target,a)
 assert.equal(fileFor(target),a.file)
})
