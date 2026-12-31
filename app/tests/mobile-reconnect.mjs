// Isolated transport and pairing state machine, no hardware, socket or browser.
import {readFileSync} from 'node:fs'
import {strict as assert} from 'node:assert'
import {runInNewContext} from 'node:vm'
const html=readFileSync(new URL('../mobile/phone.html',import.meta.url),'utf8')
const code=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)))
new Function(html.slice(html.lastIndexOf('<script>')+8,html.lastIndexOf('</script>')))
const steps=[],calls=[],chip={lastChild:{}}
const traffic={generation:0,authorized:true,snapshot:{effect:'idle',mic:false},stamp:Date.now(),misses:0}
let pairs=0,cleared=0,reads=0
const ctx={
 traffic,AbortController,document:{hidden:false,querySelector:()=>chip},micPage:'',previewPage:'notebook',
 dialog:{open:false},live:true,hw:{},disarmFan(){},feedback(){},lockWrites(){},toast(){},
 setTimeout(fn,ms){if(ms===450)queueMicrotask(fn);return 1},clearTimeout(){},
 showSnapshot(s){reads++;Object.assign(traffic,{snapshot:s,authorized:true,recovering:false,offline:false,stamp:Date.now()})},
 showOffline(){cleared++;traffic.offline=true},
 requirePair(){pairs++;traffic.authorized=false;traffic.generation++},
 fetch:async(path,{signal})=>{
  calls.push(path)
  const status=steps.shift()
  if(status==='sleep')return new Promise((_,bad)=>signal.addEventListener('abort',()=>bad(new Error('abort'))))
  if(status===0)throw new TypeError('offline')
  assert.ok(status,'unexpected request')
  return {status,ok:status===200,json:async()=>({wave:[],linked:[],rpm:[],effect:'idle',mic:false,ok:true})}
 }
}
runInNewContext(code('function isLightingReady()', 'function requirePair(')+code('function revoked(e)', 'async function pairPhone(')+code('async function sendAction(', 'async function leavePhone('),ctx)
for(const status of [429,503,0]){
 steps.push(status,200)
 await ctx.readState()
 assert.equal(traffic.recovering,false)
}
assert.deepEqual([reads,pairs,cleared],[3,0,0])
steps.push(0,0)
await ctx.readState()
assert.deepEqual([pairs,cleared,traffic.authorized],[0,1,true])
steps.push(200)
await ctx.readState()
assert.equal(traffic.offline,false)
steps.push('sleep')
const old=ctx.readState()
ctx.document.hidden=true
ctx.pauseStateRead()
ctx.document.hidden=false
steps.push(200)
await Promise.all([old,ctx.readState()])
assert.equal(reads,5)
for(const status of [403,0]){
 steps.push(status,200)
 await ctx.sendAction('stop')
 assert.equal(traffic.authorized,true)
 assert.equal(pairs,0)
}
assert.equal(calls.filter(s=>s==='/control').length,2)
assert.equal(reads,7)
steps.push(401)
await ctx.readState()
assert.equal(pairs,1)
assert.equal(traffic.authorized,false)
assert.equal(steps.length,0)
console.log('PASS state retry, stale locks, resume, control refusal, no write replay, expired cookie')
