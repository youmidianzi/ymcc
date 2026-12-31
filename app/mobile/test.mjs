// Runs only a loopback fixture and a mock desktop service. No live endpoints.
import http from 'node:http';
import https from 'node:https';
import {X509Certificate} from 'node:crypto';
import {spawn} from 'node:child_process';
import {fileURLToPath} from 'node:url';
import {createInterface} from 'node:readline';
import {once} from 'node:events';
import {strict as assert} from 'node:assert';
const instance='a'.repeat(32), writes=[];
let micKey='',micCalls=[],inputFailure=false;
let limited=false,mic=false,changed=false,denied=false,rainbow=false,stale=false;
const m16Lights=[];
const stub=http.createServer(async(req,res)=>{
 if(req.headers['x-ymcc-instance']!==instance||changed){res.writeHead(409);res.end();return}
 const reply=s=>res.end(JSON.stringify(s));
 if(limited==='m16'){
  if(req.url==='/api/status')return reply({ok:true,instance,mode:'idle',device_profile:'community',pcModel:'Alienware m16 R1',
   m16Keyboard:{available:true,effect:'solid',color:'#00FF00'},thermal:{state:'ok',fans:[1100,1200,1300,1400],cpu:51}});
  let data='';for await(const chunk of req)data+=chunk;
  m16Lights.push([req.url,JSON.parse(data)]);return reply({ok:true});
 }
 if(req.url==='/api/accessories')return reply({ok:true,statusOk:true,keyboard:true,mouse:true,headset:true,aw520Bridge:false,mouse620:true,aw620Bridge:true,catalog:['PRIVATE']});
 if(req.url==='/api/instance')return reply({app:'YMCC',instance,pid:23,role:'control'});
 if(limited==='auto'&&req.url==='/api/status')return reply({ok:true,instance,pcModel:'Dell Latitude',platform:{limited:true,family:'mobile',code:'unconfirmed',match:'unknown',thermalPolicy:'PRIVATE'},
  thermal:{state:'ok',cpu:57,fans:[0,2381],mode:171,serial:'PRIVATE'}});
 if(limited==='a15'&&req.url==='/api/status')return reply({ok:true,instance,mode:'idle',pcModel:'星刃 A15',platform:{limited:true,family:'monitor',code:'DA15260'},gpu:{temp:44},
  thermal:{state:'ok',cpu:39,gpu:39,fans:[6767,6811],fanIds:[50,51],roles:['cpu','gpu'],mode:171,serial:'PRIVATE'}});
 if(limited&&req.url==='/api/status')return reply({ok:true,instance,pcModel:'XPS 13',platform:{limited:true,family:'mobile',code:'DX13260'},power:{percent:81,serial:'PRIVATE'},thermal:{state:'unsupported'}});
 if(req.url==='/api/status')return reply({ok:true,instance,pcModel:'Alienware 16 Area-51 AA16250',m16Keyboard:{},cpu:17,gpu:{temp:60},foregroundTitle:'PRIVATE',
   musicMix:true,mode:rainbow?'idle':'music',modeInfo:{micActive:mic,variant:'waveform',links:{body:true,aw610m:true}},device_profile:'a51',
   has_chassis:true,has_touchpad:true,thermal:{state:denied?'denied':stale?'stale':'ok',fanSlots:4,cpu:denied?null:65,fans:denied?[]:[2400,null,0,3100]},
   rainbow:{active:rainbow,zones:{keyboard:true},available:{keyboard:true,rear:true,touchpad:false}},frame:{head:'#ffaa00',keyboard_all:'#000000',keys:{1:'#000000',2:'#FF0000'}}});
 let data='';for await(const chunk of req)data+=chunk;
 const payload=JSON.parse(data),key=req.headers['x-ymcc-mic'];
 if(req.url==='/api/mic'||payload.source==='builtinMic'){
  assert.match(key,/^[0-9a-f]{32}$/);assert(!JSON.stringify(payload).includes(key));
  assert.equal(req.headers.origin,'http://127.0.0.1:'+stub.address().port);
  micCalls.push(payload.action||'enable');
  if(req.url==='/api/mode'){
   assert.deepEqual(payload,{mode:'music',source:'builtinMic',variant:'waveform',color:'#00E5FF',links:{body:true,aw510k:false,aw610m:true,aw620m:false,aw520h:false}});
   if(inputFailure)return reply({ok:false});
   mic=true;micKey=key;
   return reply({ok:true,modeInfo:{micActive:true}});
  }
  if(payload.action==='close'&&key===micKey){mic=false;micKey=''}
  return reply({ok:true,owner:mic&&key===micKey&&payload.action==='renew'});
 }
 assert.equal(key,undefined);
 writes.push([req.url,payload]);reply({ok:true});
});
stub.listen(0,'127.0.0.1');await once(stub,'listening');
const child=spawn('powershell.exe',['-NoProfile','-NonInteractive','-File',fileURLToPath(new URL('Fixture.ps1',import.meta.url)),'-TestPort',stub.address().port,'-MockCooling','-MockDesktopMic'],{windowsHide:true,stdio:['ignore','pipe','inherit']});
const ending=once(child,'exit');
try{
 const lines=createInterface({input:child.stdout});
 const first=await Promise.race([once(lines,'line'),ending.then(()=>{throw Error('Fixture stopped early')})]);
 lines.on('line',line=>console.log(line));
 const {url,code,cert}=JSON.parse(first[0]);
 const ca=new X509Certificate(Buffer.from(cert,'base64')).toString();
 let cookie='';
 function send(path,data,status=200,auth=cookie,origin=url){
  return new Promise((resolve,reject)=>{
   const body=data?JSON.stringify(data):'';
   const req=https.request(url+'/'+path,{ca,agent:false,method:body?'POST':'GET',headers:{'X-YMCC-Remote':'1',Origin:origin,'Content-Type':'application/json','Content-Length':Buffer.byteLength(body),Cookie:auth}},res=>{
    let total='';res.setEncoding('utf8');res.on('data',chunk=>total+=chunk);
    res.on('end',()=>{try{
     assert.equal(res.statusCode,status,path+' '+(data?.action||'')+' '+total.slice(0,90));
     if(res.headers['set-cookie'])cookie=res.headers['set-cookie'][0].split(';')[0];
     resolve(data?JSON.parse(total):total)
    }catch(e){reject(e)}});
   });
   req.on('error',reject);req.setTimeout(4500,()=>req.destroy(Error('timeout '+path)));req.end(body);
  });
 }
 const html=await send('');assert(html.includes('彩虹声波')&&!html.includes(code));
 await send('devices',{},401);await send('state',{},401);await send('control',{action:'off'},401);
 await send('pair',{code:'wrong',check:'5831'},403);
 await send('pair',{code,check:'5831'});assert(cookie.startsWith('__Host-YMCC='));
 await send('pair',{code,check:'5831'},409,'');await send('state',{},401,'');
 const snap=await send('state',{});
 const page='1234'.repeat(8);
 const enable={action:'microphone',page,expected:'waveform',enabled:true};
 assert(!('m16' in snap)&&snap.media&&snap.chassis&&snap.pad&&snap.wave.includes('keyboard'));
 assert(snap.micCapable&&!snap.micAllowed&&!snap.micOwner);
 await send('control',enable,401,'');await send('control',enable,409);assert.deepEqual(micCalls,[]);
 assert.equal(snap.cooling.state,'locked');
 await send('thermal',{kind:'game',value:1,slot:0,rev:99},409);
 assert.deepEqual(snap.rpm,[2400,null,0,3100]);assert.equal(snap.effect,'waveform');assert.equal(snap.cpu,65);
 assert.deepEqual(snap.linked,['aw610m']);assert(!JSON.stringify(snap).includes('PRIVATE'));
 denied=true;const missing=await send('state',{});assert.deepEqual(missing.rpm,[null,null,null,null]);assert.equal(missing.cpu,null);
 assert.equal(snap.colors.keyboard_all,'#FF0000');
 denied=false;stale=true;const old=await send('state',{});assert.deepEqual(old.rpm,[null,null,null,null]);assert.equal(old.cpu,null);stale=false;
 await send('control',{action:'off',expected:'idle'},409);
 await send('control',{action:'rainbowSpeed',speed:'fast'},409);
 await send('control',{action:'stopRainbow'},409);
 await send('api/shutdown',{},403);await send('control',{action:'off',extra:true},409);
 await send('control',{action:'off'},403,cookie,'https://invalid.invalid');
 mic=true;await send('control',{action:'stop'},409);mic=false;assert.equal(writes.length,0);
 console.log('PASS TLS, pairing, session, origin, microphone, sensor availability, read-only data scope');
 const act=async(action,obj={})=>{await new Promise(r=>setTimeout(r,470));await send('control',{action,...obj})};
 const range={action:'waveform',expected:'waveform',previous:'body,aw610m',devices:'body,aw510k,aw610m,aw620m'};
 await send('control',range,409);
 assert.deepEqual((await send('devices',{})),{ok:true,models:['aw510k','aw610m','aw620m']});
 await send('control',{...range,devices:'aw520h'},409);
 await send('control',{...range,devices:'aw610m,aw610m'},409);
 await send('control',{...range,previous:''},409);
 await act('waveform',range);
 assert.deepEqual(writes.at(-1)[1].links,{body:true,aw510k:true,aw610m:true,aw620m:true,aw520h:false});
 await act('spectrum');await act('ambilight');
 assert(writes.slice(0,3).every(([url,b])=>url==='/api/mode'&&b.links.aw610m&&!b.source));
 await act('rainbow',{speed:'fast'});assert.deepEqual(writes.at(-1)[1].zones,{keyboard:true,rear:true});
 await act('paint',{zone:'head',color:'#FF0000'});assert.deepEqual(writes.at(-1)[1].zones,{head:'#FF0000'});
 await act('stop');await act('off');assert.equal(writes.length,7);
 rainbow=true;const partial=await send('state',{});assert.deepEqual(partial.activeZones,['keyboard']);
 await new Promise(r=>setTimeout(r,500));
 const zone={action:'rainbowZone',zone:'rear',enabled:true,expected:'rainbow'};
 await send('control',{...zone,zone:'touchpad'},409);
 await send('control',{...zone,zone:'keyboard'},409);
 await send('control',{...zone,enabled:'true'},409);
 await act('rainbowZone',zone);assert.deepEqual(writes.at(-1)[1],{zones:{rear:true}});
 await act('rainbowSync',{expected:'rainbow'});assert.deepEqual(writes.at(-1)[1],{sync:true});
 console.log('PASS scoped media inventory, bridge requirements, isolated zone delta and sync');
 await act('rainbowSpeed',{speed:'slow',expected:'rainbow'});assert.deepEqual(writes.at(-1)[1],{zones:{keyboard:true},speed:'slow'});
 await act('stopRainbow',{expected:'rainbow'});assert.deepEqual(writes.at(-1)[1],{zones:{keyboard:false}});
 assert.equal(writes.length,11);console.log('PASS stale data, changed effect, partial rainbow speed and stop');
 const wait=ms=>new Promise(r=>setTimeout(r,ms));
 await wait(1250);
 let ctl=(await send('state',{})).cooling;
 assert.equal(ctl.state,'ready');assert(ctl.canGame&&ctl.canProfile&&ctl.canBoost);
 const adjust=async(kind,value,slot=0)=>{
  await wait(1170);
  await send('thermal',{kind,value,slot,rev:ctl.rev});
  ctl=(await send('state',{})).cooling;
 };
 const request={kind:'game',value:1,slot:0,rev:ctl.rev};
 await send('thermal',request,403,cookie,'https://invalid.invalid');
 await send('thermal',{...request,cmd:'no'},409);
 await send('thermal',{...request,value:'1'},409);
 await send('thermal',{...request,rev:ctl.rev+1},409);
 await send('thermal',{...request,kind:'offset',value:16},409);
 await send('thermal',{...request,kind:'profile',value:151},409);
 await send('thermal',{...request,kind:'boost',slot:5},409);
 for(const value of ['1,2,3','1,2,3,101','1,2,3,,','01,2,3,4',25]){
  await send('thermal',{...request,kind:'fans',value},409);
 }
 await adjust('game',1);assert(ctl.game&&!ctl.canBoost);
 await send('thermal',request,429);
 await adjust('game',0);assert.equal(ctl.mode,163);
 await adjust('profile',160);assert.equal(ctl.mode,160);
 assert(ctl.canBalance&&ctl.baseline.length===4);
 await adjust('game',1);assert(ctl.game);
 await adjust('balance',0);assert.equal(ctl.mode,160);assert(!ctl.game);
 await adjust('offset',8);assert.equal(ctl.offset,8);
 await adjust('boost',52,2);assert.deepEqual(ctl.boost,[0,52,0,0]);
 await adjust('fans','43,61,68,54');assert.deepEqual(ctl.boost,[43,61,68,54]);
 console.log('PASS exact fan vector through authenticated gateway and numeric worker channel');
 await adjust('auto',0);assert.equal(ctl.mode,160);assert(!ctl.manual);
 await adjust('boost',45);assert(ctl.manual);assert.deepEqual(ctl.boost,[45,45,45,45]);
 if(process.env.YMCC_TEST_IDLE==='1'){
  await wait(21500);
  await send('state',{});
  await wait(1100);
  ctl=(await send('state',{})).cooling;
  assert(ctl.state==='ready'&&!ctl.manual&&ctl.mode===160);
  console.log('PASS suspended page releases manual fan ownership after 20 seconds');
  await adjust('boost',45);assert(ctl.manual);
 }
 assert.equal(writes.length,11);
 console.log('PASS paired TLS to isolated worker, profile, G on/off, TCC, local fan boost, all fans, auto, invalid and stale commands');
 limited=true;await wait(1300);
 const panel=await send('state',{});
 assert.equal(panel.power.percent,81);assert(!panel.cooling&&!JSON.stringify(panel).includes('PRIVATE'));
 await send('thermal',{kind:'balance',value:0,slot:0,rev:ctl.rev},403);
 await send('devices',{},403);await send('control',{action:'off'},403);assert.equal(writes.length,11);
 limited='auto';
 const auto=await send('state',{});
 assert.equal(auto.platform.match,'unknown');assert.deepEqual(auto.rpm,[0,2381]);
 assert(!auto.cooling&&auto.mode==null&&!JSON.stringify(auto).includes('PRIVATE'));
 await send('thermal',{kind:'game',value:1,slot:0,rev:ctl.rev},403);
 await send('thermal',{kind:'fans',value:'25,25',slot:0,rev:ctl.rev},403);
 assert.equal(writes.length,11);
 console.log('PASS unknown Dell real RPM values from fixture, no inherited G or fan authority');
 limited='a15';
 const a15=await send('state',{});
 assert.equal(a15.mode,171);assert.equal(a15.game,true);assert.deepEqual(a15.fanIds,[50,51]);assert.deepEqual(a15.roles,['cpu','gpu']);
 assert.deepEqual(a15.rpm,[6767,6811]);assert.equal(a15.gpu,39);assert(!a15.cooling&&!JSON.stringify(a15).includes('PRIVATE'));
 await send('thermal',{kind:'game',value:1,slot:0,rev:ctl.rev},403);
 await send('thermal',{kind:'fans',value:'25,25',slot:0,rev:ctl.rev},403);
 assert.equal(writes.length,11);
 console.log('PASS DA15260 read-only G status and both channels over paired TLS, no controls');
 limited='m16';
 const m16=await send('state',{});
 assert(m16.m16.available&&!m16.media&&!m16.chassis&&m16.rpm.length===4);
 await wait(500);
 await send('control',{action:'waveform'},409);
 await send('control',{action:'breath',zone:'keyboard_all',color:'#00FF00',expected:'idle',endMic:false});
 await wait(500);
 await send('control',{action:'paint',zone:'keyboard_all',color:'#AA2200',expected:'idle',endMic:false});
 assert.deepEqual(m16Lights,[['/api/native-effect',{model:'darfon53936',effect:'breath',color:'#00FF00'}],
  ['/api/accessories',{model:'darfon53936',zone:'all',color:'#AA2200'}]]);
 console.log('PASS m16 R1 paired TLS, keyboard and native effects scoped by server');
 await wait(500); // Let the last mock lighting write clear the gateway's cooldown.
 limited=false;console.log('PASS limited snapshot, private field filter and refusal of lighting and thermal writes');
 changed=true;await send('state',{},503);changed=false;
 rainbow=false;
 const restored=await send('state',{});assert(restored.micCapable&&!restored.micAllowed);
 assert((await send('state',{})).micAllowed);
 await send('control',{...enable,source:'builtinMic'},409);
 await send('control',{...enable,expected:'spectrum'},409);
 await send('control',{...enable,enabled:'true'},409);
 await send('control',{...enable,page:''},409);
 mic=true;await send('control',{...enable,enabled:false},409);mic=false;
 assert.deepEqual(micCalls,[]);
 inputFailure=true;await send('control',enable,409);inputFailure=false;assert(!mic);
 await wait(500);await send('control',enable);
 const running=await send('state',{page});
 assert(running.micOwner&&running.mic&&!JSON.stringify(running).includes(micKey)&&micKey!==page);
 await wait(4100);
 assert(!(await send('state',{})).micOwner);
 await send('control',{...enable,page:'0000'.repeat(8),enabled:false},409);
 await send('control',enable,409);
 assert(!micCalls.includes('renew'));
 assert((await send('state',{page})).micOwner);
 assert.equal(micCalls.at(-1),'renew');
 await send('control',{...enable,enabled:false});
 assert(!mic&&micCalls.at(-1)==='close');
 await send('control',enable);
 limited=true;
 const readOnly=await send('state',{page});
 assert(!readOnly.micAllowed&&!mic&&micCalls.at(-1)==='close');
 limited=false;await send('state',{});await wait(500);
 await send('control',enable);
 if(process.env.YMCC_TEST_IDLE==='1'){
  await wait(15500);
  assert(!mic&&micCalls.at(-1)==='close');
  assert(!(await send('state',{page})).mic);
  await send('control',enable);
  console.log('PASS microphone released after page stopped polling; no automatic restart');
 }
 console.log('PASS PC mic grant, refusal, ownership, device scope, failed enable, renew and playback-only stop');
 await send('leave',{}); assert.equal((await ending)[0],0);assert(!mic&&micCalls.at(-1)==='close');
 console.log('PASS media, rainbow, paint, stop, lights off, old session and disconnect');
}finally{if(child.exitCode===null)child.kill();stub.close()}
