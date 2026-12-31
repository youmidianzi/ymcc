// Windows integration with the pinned 1.x source and two clean 2.x copies.
// No executables, HID bridges, external URLs, user's configuration or hardware ports.
import assert from 'node:assert/strict';
import { spawn, execFileSync } from 'node:child_process';
import { createServer } from 'node:http';
import { runInNewContext } from 'node:vm';
import { once } from 'node:events';
import { mkdirSync, mkdtempSync, writeFileSync, readFileSync, existsSync, copyFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, dirname } from 'node:path';
import { fileURLToPath } from 'node:url';
import { setTimeout as sleep } from 'node:timers/promises';
import { unusedPort, mockRuntime } from './isolated-instance.mjs';

const parent = mkdtempSync(join(tmpdir(),'ymcc-v2-'));
const old = join(parent,'1.x'), live = join(parent,'测试 2.0'), other = join(parent,'second');
const port = await unusedPort(), previous = await unusedPort(port);
const url = p => 'http://127.0.0.1:'+p;
const launch = 'YMCC-Launcher.ps1', engine = 'AlienFX-Studio.ps1', config = 'custom_config.json';
const src = dirname(fileURLToPath(new URL('../studio_ui.html',import.meta.url)));
const read = (dir,name) => readFileSync(join(dir,name),'utf8').replace(/^\uFEFF/,'');
const active = new Set();
const paths = [engine, 'studio_ui.html', 'shortcut_profiles.json', 'aa16250_zones.json'];
for (const dir of [old,live,other]) {
  mkdirSync(dir);
  for (const name of paths) {
    if (dir===old) {
      const baseline=execFileSync('git.exe',['show','8cb6ce380f452431e2f80153271b4ebc4660d426:app/'+name],{cwd:src,maxBuffer:2097152});
      writeFileSync(join(dir,name),baseline);
    } else copyFileSync(join(src,name),join(dir,name));
  }
  copyFileSync(join(src,'AlienFX-AA16250.ps1'),join(dir,'wrapper.ps1'));
  writeFileSync(join(dir,'AlienFX-AA16250.ps1'),"param([switch]$AsLibrary)\n. (Join-Path $PSScriptRoot 'wrapper.ps1') -AsLibrary\n$script:AA16250Cli = Join-Path $PSScriptRoot 'fake.ps1'\n");
  writeFileSync(join(dir,'fake.ps1'),[
    "if ($args[0] -ne 'status') { Add-Content (Join-Path $PSScriptRoot 'writes.txt') 'write'; exit 9 }",
    "'alienrgb-cli v10.2.1'",
    "'Dell API not found, 2 low-level devices found.'",
    "'Device #0 - Alienware AW-ELC, VID#6268, PID#1361, APIv4, 0 lights'",
    "'Device #1 - DELL Technologies Keyboard, VID#3426, PID#11196, APIv5, 0 lights'",
    "'Done.'"
  ].join('\r\n'));
  if (dir!==old) {
    copyFileSync(join(src,launch),join(dir,launch));
    await mockRuntime(join(dir,'YMCC-Runtime.ps1'),port,previous);
    writeFileSync(join(dir,'presets-from.local.txt'),join(old,config));
  }
}
function start(dir,name,...args) {
  const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-ExecutionPolicy','Bypass','-File',join(dir,name),...args],{cwd:dir,windowsHide:true,stdio:['ignore','pipe','pipe']});
  child.log='';
  for (const pipe of [child.stdout,child.stderr]) pipe.on('data',b=>{child.log+=b});
  active.add(child);
  child.done=once(child,'close').then(([n])=>{active.delete(child);return n});
  return child;
}
const service = dir => start(dir,engine,'-Port',String(dir===old?previous:port),'-NoBrowser','-ProfileOverride','a51','-MaxMinutes','1');
const open = dir => start(dir,launch,'-NoBrowser','-MaxMinutes','1');
async function until(fn,child) {
  for (let i=0;i<180;i++) {
    if(await fn()) return;
    if(child && child.exitCode!==null) throw Error('Early exit '+child.exitCode+' '+child.log);
    await sleep(80);
  }
  throw Error('Timed out '+fn+' '+(child?.log||''));
}
async function exit(child,expected=0) {
  await until(()=>!active.has(child));
  assert.equal(await child.done,expected,child.log);
}
async function check(dir,expected) {
  const c=start(dir,launch,'-CheckOnly');
  await exit(c); assert.equal(c.log.trim(),expected);
}
async function api(p,path,expected=200,headers=null) {
  const res=await fetch(url(p)+path,{signal:AbortSignal.timeout(10000),...(headers?{method:'POST',headers:{'Content-Type':'application/json',...headers},body:'{}'}:{})});
  const text=await res.text();
  assert.equal(res.status,expected,path+' '+text.slice(0,200));
  return path==='/'?text:JSON.parse(text);
}
const has = (dir,name) => existsSync(join(dir,name));
const id = () => read(live,'studio.instance');
const ticket = instance => ({Origin:url(port),'X-YMCC-Instance':instance});
const stop = (p,headers={}) => api(p,'/api/shutdown',200,headers);
try {
  await check(live,'free');
  const occupied=createServer((req,res)=>res.end('another app')).listen(port,'127.0.0.1');
  await once(occupied,'listening');
  try {
    await check(live,'busy');
    await exit(service(other),3);
    assert.ok(!has(other,config) && !has(other,'studio.pid'));
  } finally {await new Promise(resolve=>occupied.close(resolve))}
  console.log('PASS occupied control port refused without configuration or partial lock');
  const first=service(old);
  await until(()=>has(old,'studio.pid'),first);
  assert.match(await api(previous,'/'),/<title>YMCC 有米控制中心/);
  await check(live,'legacy');
  await exit(open(live),3);
  await exit(service(other),3);
  assert.ok(!has(live,config) && !has(other,config) && !has(other,'studio.pid'));
  await stop(previous); await exit(first);
  console.log('PASS real milestone first, launcher and direct second service blocked before initialization');
  const cfg=JSON.parse(read(old,config));
  cfg.presets['旧版海洋']={zones:{head:'#0088FF'},private:'LEAK'};
  cfg.presets.invalid={zones:{nonexistent_zone:'#FF0000'}};
  cfg.presets.invalidRGB={zones:{head:'red'}};
  cfg.keyboard_presets={W:{keys:{43:'#FF0000'},chassis:{head:'#0000FF'},device:'LEAK'},bad:{keys:{98765:'#FFFF00'}}};
  cfg.microphone='LEAK'; cfg.app_profiles.push({process:'LEAK',preset:'旧版海洋'});
  const saved=JSON.stringify(cfg);
  writeFileSync(join(old,config),saved);
  const twins=[open(live),open(live)];
  await until(()=>has(live,'studio.instance') && read(live,'studio.instance').length===32);
  const owner=Number(read(live,'studio.pid'));
  const main=twins.find(p=>p.pid===owner);
  assert.ok(main);
  await exit(twins.find(p=>p!==main));
  console.log('PASS concurrent first launches reuse one service');
  const current=await api(port,'/api/instance');
  assert.equal(current.instance,id()); assert.equal(current.version,'2.0.0-alpha.1');
  const status=await api(port,'/api/status');
  assert.equal(status.thermal.state,'unsupported');
  assert.equal(status.thermal.cpu,null);
  assert.deepEqual(status.thermal.fans,[]);
  const page=await api(port,'/');
  assert.match(page,/id="thermalDetail"/);
  assert.ok(page.includes(current.instance) && !page.includes('__YMCC_INSTANCE__'));
  const session=page.slice(page.indexOf('(function bindYmccPage'),page.indexOf('var $ = function(id)'));
  assert.ok(session.includes(current.instance));
  const realm={Headers,window:{fetch:(path,opts)=>fetch(url(port)+path,opts)},ymccStopped:false,showYmccVeil:()=>{realm.veiled=true}};
  runInNewContext(session,realm);
  assert.equal((await realm.window.fetch('/api/instance')).status,200);
  const migrated=JSON.parse(read(live,config));
  assert.deepEqual(migrated.presets['旧版海洋'],{zones:{head:'#0088FF'}});
  assert.deepEqual(migrated.keyboard_presets.W,{keys:{43:'#FF0000'},chassis:{head:'#0000FF'}});
  assert.ok(!migrated.keyboard_presets.bad && !migrated.presets.invalid && !migrated.presets.invalidRGB && !read(live,config).includes('LEAK'));
  assert.equal(read(old,config),saved);
  console.log('PASS real launcher with spaces, version stamp, compatible presets only, no local state inherited');
  assert.equal(current.pid,main.pid,'launcher must not leave a resident parent');
  await check(live,'self'); await check(other,'other-copy');
  copyFileSync(join(live,'studio.instance'),join(other,'studio.instance'));
  await check(other,'other-copy');
  await exit(open(live)); await exit(open(other),3);
  assert.equal((await api(port,'/api/instance')).pid,current.pid);
  assert.equal((await api(previous,'/api/status')).role,'switch-only');
  assert.match(await api(previous,'/'),/切换版本/);
  await api(previous,'/api/shutdown',409,{});
  await api(previous,'/api/instance',409);
  await api(port,'/api/shutdown',409,{Origin:url(port)});
  await api(port,'/api/shutdown',403,{Origin:url(previous)});
  const end=await realm.window.fetch('/api/shutdown',{method:'POST',headers:{'Content-Type':'application/json',Origin:url(port)},body:'{}'});
  assert.equal(end.status,200); await exit(main);
  assert.ok(!has(live,'studio.instance') && !has(live,'studio.pid'));
  console.log('PASS same copy reused, second copy stopped, old URL read-only, origin/session guards and clean exit');
  const stored=read(live,config);
  // A later edit to 1.x must never be reimported at the next startup.
  writeFileSync(join(old,config),saved.replace('#0088FF','#AA55FF'));
  const crashed=service(live);
  await until(()=>has(live,'studio.instance'),crashed);
  const stale=id();
  assert.notEqual(stale,current.instance);
  crashed.kill(); await crashed.done;
  await check(live,'free');
  const recovered=service(live);
  await until(()=>has(live,'studio.instance') && id()!==stale,recovered);
  assert.equal((await api(port,'/api/shutdown',409,ticket(stale))).stale,true);
  assert.equal((await api(port,'/api/mic',409,ticket(current.instance))).stale,true);
  await assert.rejects(realm.window.fetch('/api/shutdown',{method:'POST',headers:{'Content-Type':'application/json'},body:'{}'}),/instance has changed/);
  assert.ok(realm.veiled && realm.ymccStopped);
  assert.equal(read(live,config),stored);
  await stop(port,ticket(id())); await exit(recovered);
  // Exercise the desktop path with a hidden real message loop and a browser stub.
  const cs=read(src,'YMCC-Tray.cs');
  assert.ok(cs.includes('tray.Visible = true;'));
  writeFileSync(join(live,'YMCC-Tray.cs'),'\uFEFF'+cs.replace('tray.Visible = true;',[
    'tray.Visible = false;',
    'var timer = new System.Windows.Forms.Timer { Interval=100 };',
    'timer.Tick += delegate {',
    '  string f = System.IO.Path.Combine(System.IO.Path.GetDirectoryName(iconFile),"tray.action");',
    '  if (System.IO.File.Exists(f)) {',
    '    string a = System.IO.File.ReadAllText(f);',
    '    if (a=="open" || a=="exit") { System.IO.File.Delete(f); menu.Items[a=="open"?0:menu.Items.Count-1].PerformClick(); }',
    '  }',
    '}; timer.Start();'
  ].join('\r\n')));
  copyFileSync(join(src,'YMCC.ico'),join(live,'YMCC.ico'));
  writeFileSync(join(live,'desktop.ps1'),[
    "function Start-Process([string]$url) { Add-Content -LiteralPath (Join-Path $PSScriptRoot 'opened.txt') -Value $url -Encoding ASCII }",
    "& (Join-Path $PSScriptRoot 'YMCC-Launcher.ps1') -Adapter -MaxMinutes 1",
    "exit $LASTEXITCODE"
  ].join('\r\n'));
  const desktop=start(live,'desktop.ps1');
  await until(()=>has(live,'opened.txt'),desktop);
  assert.equal(read(live,'opened.txt').trim(),url(port)+'/#adapter');
  writeFileSync(join(live,'tray.action'),'open');
  await until(()=>read(live,'opened.txt').trim().split(/\s+/).length===2,desktop);
  assert.equal(read(live,'opened.txt').trim().split(/\s+/)[1],url(port)+'/');
  writeFileSync(join(live,'tray.action'),'exit');
  await exit(desktop);
  assert.ok(!has(live,'studio.instance') && !has(live,'studio.pid'));
  console.log('PASS browser wrapper, adapter launch, hidden tray open and exit, both ports released');
  assert.equal(read(old,config),saved.replace('#0088FF','#AA55FF'));
  writeFileSync(join(old,config),saved);
  const back=service(old);
  await until(()=>has(old,'studio.pid'),back);
  await check(live,'legacy');
  assert.equal(JSON.parse(read(old,config)).presets['旧版海洋'].zones.head,'#0088FF');
  await stop(previous); await exit(back);
  assert.equal(read(old,config),saved);
  for(const d of [live,old,other]) assert.ok(!has(d,'writes.txt'));
  console.log('PASS forced exit recovery, stale pages refused, original service and presets restored, no lamp writes');
} catch(e) {
  for(const d of [live,old]) if(has(d,'studio.log')) console.error(read(d,'studio.log').slice(-380));
  throw e;
} finally {
  for(const d of [live,old,other]) writeFileSync(join(d,'studio_stop.flag'),'test cleanup');
  for(const p of active) await Promise.race([p.done,sleep(2600).then(()=>{if(active.has(p))p.kill()})]);
}
