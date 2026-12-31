// Offline only. No real CLI, HID, monitor, or browser in the isolated copy.
import assert from 'node:assert/strict'
import {copyFileSync,existsSync,mkdtempSync,readFileSync,writeFileSync} from 'node:fs'
import {tmpdir} from 'node:os'
import {join} from 'node:path'
import {spawn} from 'node:child_process'
import {createServer} from 'node:net'
import {once} from 'node:events'
import {setTimeout as wait} from 'node:timers/promises'

const src=n=>new URL('../'+n,import.meta.url)
const elc=[6268,1361],wide=[3426,27324],narrow=[3426,11196],mouse=[1121,20160],unknown=[3426,65000]
const ids=(from,n)=>Array.from({length:n},(_,i)=>from+i)
const table=devices=>['Dell API not found, '+devices.length+' low-level devices found.',
 ...devices.map(([v,p],i)=>'Device #'+i+' - Mock light, VID#'+v+', PID#'+p+', APIv4, 0 lights'),'Done.'].join('\r\n')
const model='Alienware 18 Area-51 AA18250'
const v2=existsSync(src('YMCC-Runtime.ps1'))
async function run(name,pc,initial,check){
 const dir=mkdtempSync(join(tmpdir(),'pad-aa18-')),file=n=>join(dir,n)
 const list=devices=>writeFileSync(file('devices.txt'),Array.isArray(devices)?table(devices):devices)
 const calls=()=>readFileSync(file('writes.txt'),'utf8').trim().split(/\r?\n/).filter(Boolean)
 const listener=createServer().listen(0,'127.0.0.1')
 await once(listener,'listening')
 const port=listener.address().port
 await new Promise(r=>listener.close(r))
 assert(![18751,18752].includes(port))
 if(v2)await (await import('./isolated-instance.mjs')).mockRuntime(file('YMCC-Runtime.ps1'),port,undefined,{model:pc})
 for(const n of ['aa16250_zones.json','shortcut_profiles.json','AlienFX-Studio.ps1'])copyFileSync(src(n),file(n))
 copyFileSync(src('AlienFX-AA16250.ps1'),file('wrapper.ps1'))
 writeFileSync(file('AlienFX-AA16250.ps1'),[
  'param([switch]$AsLibrary)',". (Join-Path $PSScriptRoot 'wrapper.ps1') -AsLibrary",
  "$script:AA16250Cli=Join-Path $PSScriptRoot 'fake.ps1'",
  "function Get-CimInstance { @{Manufacturer='Dell Inc.';Model='"+pc+"';PCSystemType=2;TotalVisibleMemorySize=16384;FreePhysicalMemory=8192} }"
 ].join('\n'))
 writeFileSync(file('fake.ps1'),[
  "if ($args[0] -eq 'status') {Get-Content -LiteralPath (Join-Path $PSScriptRoot 'devices.txt') -Raw;exit 0}",
  "Add-Content -LiteralPath (Join-Path $PSScriptRoot 'writes.txt') -Value (($args | ForEach-Object { $_ -join ' ' }) -join ' ') -Encoding ASCII","exit 0"
 ].join('\n'))
 writeFileSync(file('writes.txt'),'')
 writeFileSync(file('rainbow_test_hid.json'),'{"devices":[]}')
 list(initial)
 const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-File',file('AlienFX-Studio.ps1'),'-NoBrowser','-Port',String(port),'-MaxMinutes','2'],{cwd:dir,windowsHide:true})
 let log=''
 for(const stream of [child.stdout,child.stderr])stream.on('data',s=>log+=s)
 const api=async(path,data)=>{
  const opts={signal:AbortSignal.timeout(20000)}
  if(data)Object.assign(opts,{method:'POST',headers:{'Content-Type':'application/json'},body:JSON.stringify(data)})
  const r=await fetch('http://127.0.0.1:'+port+'/api/'+path,opts)
  return r.json()
 }
 const paint=async(zones)=>{
  const before=calls().length
  const reply=await api('paint',{zones})
  const lines=calls().slice(before)
  return {reply,lines,commands:lines.join(' ').split(/\s+/).filter(Boolean)}
 }
 const exit=once(child,'exit')
 try{
  for(let i=0;i<400&&!existsSync(file('studio.pid'))&&child.exitCode===null;i++)await wait(50)
  assert(existsSync(file('studio.pid'))&&Number(readFileSync(file('studio.pid'),'ascii'))===child.pid,log.slice(-800))
  const status=await api('status')
  assert.equal(calls().length,0,'startup must be read-only')
  await check({status,paint,list,api,calls})
  await api('shutdown',{})
  await exit
  console.log('PASS '+name)
 }finally{if(child.exitCode===null)child.kill()}
}
function expectPad(result,device,rgb){
 assert.equal(result.reply.ok,true,JSON.stringify(result.reply))
 assert.equal(result.lines.length,1)
 assert.deepEqual(result.commands,ids(35,10).map(i=>'setone='+device+','+i+','+rgb))
}
await run('18 with unknown keyboard, repeats, renumbering and missing/double ELC',model,[mouse,elc,unknown],async({status,paint,list})=>{
 const first=await paint({touchpad:'#0000FF'})
 console.log('Profile:',status.device_profile,'first request count:',first.commands.length,'blue IDs:',first.commands.filter(c=>c.endsWith(',0,0,255')).join(' '))
 assert.equal(status.device_profile,'aa18250')
 assert.equal(status.hardware.kbd_dev,-1)
 assert.equal(status.rainbow.supported,false)
 assert.equal(status.hardware.chassis_leds,44)
 expectPad(first,1,'0,0,255')
 expectPad(await paint({touchpad:'#0000FF'}),1,'0,0,255')
 list([elc,wide,mouse])
 expectPad(await paint({touchpad:'#FF0000'}),0,'255,0,0')
 list([mouse,wide,elc])
 expectPad(await paint({touchpad:'#000000'}),2,'0,0,0')
 for(const devices of [[mouse,wide],[elc,elc,wide],'broken']){
  list(devices)
  const r=await paint({touchpad:'#008800'})
  assert.equal(r.reply.ok,false)
  assert.equal(r.commands.length,0)
 }
})
await run('18 exact keyboard, single zone, full chassis and software wave',model,[wide,mouse,elc],async({status,paint,api,calls})=>{
 assert.equal(status.hardware.kbd_dev,0)
 expectPad(await paint({touchpad:'#00FF00'}),2,'0,255,0')
 const all=await paint({chassis_all:'#FF00FF'})
 assert.deepEqual(all.commands.filter(c=>c.endsWith(',255,0,255')),ids(0,31).concat(ids(32,13)).map(i=>'setone=2,'+i+',255,0,255'))
 const before=calls().length
 assert.equal((await api('mode',{mode:'anim_wave'})).ok,true)
 for(let n=0;n<80 && calls().length===before;n++)await wait(50)
 await api('mode',{mode:'idle'})
 const firstWave=calls()[before]
 assert.deepEqual([...firstWave.matchAll(/setone=2,(\d+),/g)].map(m=>+m[1]).filter(id=>id>=35),ids(35,10))
})
await run('18 with unexpected 16-inch keyboard ID: chassis only, no native wave',model,[narrow,elc],async({status,paint})=>{
 assert.equal(status.hardware.kbd_dev,-1)
 assert.equal(status.rainbow.supported,false)
 expectPad(await paint({touchpad:'#0000FF'}),1,'0,0,255')
})
await run('18 partial startup read, never defaults to 16',model,'invalid',async({status,paint,list})=>{
 assert.equal(status.device_profile,'aa18250')
 list([mouse,elc,wide])
 expectPad(await paint({touchpad:'#FF0000'}),1,'255,0,0')
})
await run('16 original layout','Alienware 16 Area-51 AA16250',[elc,narrow],async({status,paint})=>{
 assert.equal(status.device_profile,'a51')
 const r=await paint({touchpad:'#0000FF'})
 assert.deepEqual(r.commands.filter(c=>c.endsWith(',0,0,255')),ids(31,10).map(i=>'setone=0,'+i+',0,0,255'))
})
