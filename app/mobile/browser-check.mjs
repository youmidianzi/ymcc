// Run with node browser-check.mjs on Windows. The browser only sees a
// loopback fixture. It does not open a YMCC session or write to any device.
import {readFileSync, mkdtempSync} from 'node:fs';
import {tmpdir} from 'node:os';
import {join} from 'node:path';
import {createServer} from 'node:http';
import {spawn} from 'node:child_process';
import {once} from 'node:events';
import assert from 'node:assert/strict';

async function exercise(captureTwin){
 const passed=[];
 const check=(v,label)=>{if(!v)throw Error(label);passed.push(label)};
 const find=q=>document.querySelector(q);
 const until=async f=>{
  for(let i=0;i<250;i++){if(f())return;await new Promise(r=>setTimeout(r,10))}
  throw Error('Timed out '+f.toString())
 };
 const update=async (patch,status=200)=>{
  await fetch('/fixture',{method:'POST',body:JSON.stringify({patch,status})});
  await readState()
 };
 const input=(el,v)=>{el.value=v;el.dispatchEvent(new Event('input',{bubbles:true}))};
 let approve=false;
 window.confirm=()=>approve;
 const report=data=>fetch('/result',{method:'POST',body:JSON.stringify({passed,...data})});
 try{
  await until(()=>!$('linkForm').hidden);
  check(!find('main').offsetWidth,'pair screen hides samples');
  $('pin').value='00112233';$('linkForm').requestSubmit();
  check(/^\d{4}$/.test($('confirmNumber').textContent),'challenge');
  await until(()=>traffic.authorized&&!traffic.reading);
  check($('pin').value===''&&$('confirmNumber').textContent==='','pairing cleanup');
  check(homeStats[0].textContent==='76°C'&&homeStats[2].textContent==='1,800RPM','actual temperature + valid RPM average');
  check($('fans').children.length===4&&fansDOM[1].querySelector('b').textContent==='—'&&fansDOM[2].querySelector('b').textContent==='0','missing vs stopped fans');
  check($('linkStatus').textContent.includes('AW620M'),'linked devices');
  find('[data-open=more]').click();check(dialog.open&&dialog.textContent.includes('断开手机'),'device menu');dialog.close();
  find('.stats>span:last-of-type').click();check(previewPage==='monitor','live fan shortcut');
  $('range').lastElementChild.click();
  check(range===1&&traffic.history.length===1&&meterStats[0].textContent==='76°C','real chart without samples');
  fansDOM[0].click();check(previewPage==='monitor'&&!$('hwContent').hidden&&$('hwG').hidden&&$('hwFans').hidden,'locked panel');
  $('toTune').click();check(previewPage==='monitor'&&!$('hwContent').hidden&&$('homeG').hidden,'real controls separate from demo');
  find('[data-open=more]').click();$('demoEntry').click();check(previewPage==='monitor','reject lab');
  approve=true;find('[data-open=more]').click();$('demoEntry').click();check(previewPage==='tuning'&&!$('liveFlag').hidden,'isolated lab');
  input(bars[0].input,78);$('syncAll').click();input(bars[1].input,93);
  const signal=(root,i)=>$(root).querySelectorAll('.signal')[i].textContent;
  check(signal('labImpact',2).includes('更响')&&signal('labImpact',0).includes('或提升')&&signal('labImpact',5).includes('降温'),'hexagon: faster fans are conditional, no FPS claims');
  $('impactToggle').click();check(!$('labCurve').hidden&&$('labImpact').hidden,'temperature graph retained');$('impactToggle').click()
  $('subpage').lastElementChild.click();input($('powerLevel'),0)
  check(signal('labImpact',0).includes('降低')&&signal('labImpact',2).includes('更响')&&signal('labImpact',3).includes('减少'),'low performance with high fan');
  input($('powerLevel'),1);input($('cpuOffset'),97);input($('gpuGoal'),98);
  for(let i=0;i<12;i++)stepTemps();showTelemetry();
  check(cpuTriggerPoint()===97&&config.gpu===87&&config.fans.every(n=>n===93),'four linked fans + thermal ceilings');
  $('saveTune').click();input(find('.presetName'),'QA');find('.sheet .mainbtn').click();
  check(JSON.parse(localStorage.getItem(savedKey))[0].name==='QA','local preset');
  await sendAction('off');go('monitor');
  check(homeStats[0].textContent==='76°C'&&meterStats[0].textContent==='76°C'&&traffic.history.length===1,'lab never changes live readings');
  await update({rpm:[1200,null],cpu:86,sensor:'stale',gpu:null,watts:null,load:20});
  check($('fans').children.length===2&&meterStats[0].textContent==='—'&&homeStats[0].textContent==='20%'&&homeStats[1].textContent==='—','stale + two fans + load fallback');
  await update({rpm:[],sensor:'denied',pad:false,chassis:false,media:false,linked:[]});
  check($('meterNote').textContent.includes('托盘')&&$('fans').querySelector('.usage-empty')&&find('[data-fx=screen]').disabled,'missing permissions');
  go('color');check(liveNodes.zoneButtons.filter(el=>!el.hidden).length===2,'hardware zones');
  await update({},503);check(traffic.offline&&$('apply').disabled&&$('off').disabled&&homeStats[0].textContent==='—','disconnect clears readings');
  await update({rpm:[1200,3000,2100,1600],sensor:'ok',cpu:80,gpu:70,media:true,mic:true,pad:true,chassis:true});
  check(!traffic.offline&&!$('apply').disabled&&homeStats[0].textContent==='80°C','reconnect');
  setHue(60);check($('hex').textContent==='#FFFF00','yellow dial');
  setHue(270);check($('hex').textContent==='#8000FF','violet dial');
  setHue(0);check($('hex').textContent==='#FF0000','red dial');
  $('palette').firstElementChild.click();liveNodes.zoneButtons[1].click();
  check($('hex').textContent==='#FF0000','pure red');
  approve=false;$('apply').click();check(!traffic.posting,'microphone warning');
  approve=true;$('apply').click();$('apply').click();
  await until(()=>!traffic.posting);
  check(previewPage==='home'&&$('fxTitle').textContent==='固定灯光','confirm then reconcile');
  find('[data-fx=rainbow]').click();await until(()=>!traffic.posting);
  check(!$('sceneOptions').hidden&&traffic.snapshot.effect==='rainbow','rainbow');
  $('scopeEdit').click();const rear=find('#waveGrid [data-zone=rear]');
  check(dialog.open&&rear&&$('waveGrid').children.length===2&&!find('#waveGrid [data-zone=fans]'),'only available rainbow zones');
  rear.click();rear.click();await until(()=>!traffic.posting);
  check(rear.getAttribute('aria-pressed')==='false'&&traffic.snapshot.activeZones.join()==='keyboard','single zone off without keyboard change');
  $('waveSync').click();await until(()=>!traffic.posting);check(traffic.snapshot.activeZones.join()==='keyboard','sync keeps zones');
  $('close').click();
  $('sceneOptions').firstElementChild.click();await until(()=>!traffic.posting);
  check(traffic.snapshot.speed==='slow','speed');
  $('effect').click();await until(()=>!traffic.posting);
  check(traffic.snapshot.effect==='idle','stop');
  $('scopeEdit').click();await until(()=>!!$('linksApply'));
  check(!find('[data-device=aw520h]')&&!!find('[data-device=aw510k]'),'only eligible links');
  find('[data-device=body]').click();find('[data-device=aw610m]').click();
  find('#linksFx [data-action=spectrum]').click();
  $('linksApply').click();$('linksApply').click();await until(()=>!traffic.posting);
  check(traffic.snapshot.bodyLinked&&traffic.snapshot.linked.includes('aw610m')&&traffic.snapshot.effect==='spectrum','selected media scope read back');
  const mic=$('musicMic');
  check(mic.hidden,'no microphone without capability');
  await update({micCapable:true,micAllowed:false});
  check(!mic.hidden&&mic.disabled&&$('musicMicNote').textContent.includes('授权'),'desktop approval required');
  await update({micAllowed:true,effect:'ambilight'});
  check(mic.disabled&&$('musicMicNote').textContent.includes('声波'),'microphone requires music');
  await update({effect:'spectrum',mic:true,micOwner:false});
  check(mic.disabled&&mic.getAttribute('aria-checked')==='true','desktop-owned input protected');
  await update({mic:false});
  approve=false;mic.click();check(!traffic.posting&&!micPage,'cancel does not activate microphone');
  approve=true;mic.click();mic.click();await until(()=>!traffic.posting);
  check(traffic.snapshot.micOwner&&mic.getAttribute('aria-checked')==='true'&&$('musicMicNote').textContent.includes('系统播放声'),'mic on and read back');
  await readState();check(traffic.snapshot.micOwner,'page retains input while polling');
  mic.click();await until(()=>!traffic.posting);
  check(!traffic.snapshot.mic&&mic.getAttribute('aria-checked')==='false'&&traffic.snapshot.effect==='spectrum','mic off keeps playback');
  for(const id of ['home','color','monitor','tuning']){
   go(id);check(find('main').scrollWidth<=find('main').clientWidth,'width '+id)
  }
  go('monitor');await update({},401);
  check(!traffic.authorized&&!traffic.history.length&&!find('main').offsetWidth&&!$('linkForm').hidden,'revoked session');
  await fetch('/fixture',{method:'POST',body:JSON.stringify({patch:{cpu:null,gpu:null,load:null,ram:null,sensor:'denied'},status:200})});
  await pairPhone('00112233');
  check(homeStats[2].textContent==='采样中','cold start waits before prompting');
  await update({load:12,cpu:72,gpu:61,sensor:'ok'});
  check(homeStats[0].textContent==='72°C','cold start recovers');
  const sim={state:'ready',layout:'AA16250/50.51.52.53/gpu.cpu.gpu.cpu',roles:['gpu','cpu','gpu','cpu'],maxRpm:[4800,5000,null,4800],rev:826,mode:163,baseline:[10,0,5,1],balanced:160,canBalance:true,canGame:true,game:false,canBoost:true,canProfile:true,manual:false,modes:[160,161,162,163,164],max:105,cpuLimit:105,canOffset:true,range:15,offset:3,rpm:[2100,2300,2240,2330],boost:[10,0,5,1]};
  go('home');await update({cooling:sim});
  check(!$('homeG').hidden&&$('profileNow').textContent==='安静'&&$('profileNote').textContent.includes('102°C'),'home confirmed controls');
  $('profilePick').click();find('[data-profile="160"]').click();check(dialog.open&&$('confirmProfile')&&!traffic.posting,'home profile preview');$('close').click();
  $('fanJump').click();check(previewPage==='monitor'&&!$('hwContent').hidden,'direct fan and TCC shortcut');
  fansDOM[1].click();check(mix.rows[1]?.row.hasAttribute('data-focus')&&!$('hwFans').hidden&&$('hwCurrent').textContent.includes('102°C'),'real panel + channel');
  check($('hwCpu').textContent==='72°C'&&$('hwGpu').textContent==='61°C','thermal panel actual temperatures');
  check(find('.youmi-word').href==='https://youmidianzi.com/'&&find('.youmi-word').rel.includes('noreferrer'),'visible, no-referrer brand link');
  check(mix.rows[0].row.textContent.includes('GPU 01')&&mix.rows[1].row.textContent.includes('CPU 02'),'non-sequential labels');
  check(!find('#hwFanGrid [data-changed]')&&find('#fanImpact .impactKey').textContent.includes('原厂平衡')&&signal('fanImpact',0).includes('降低')&&signal('fanImpact',2).includes('↑ 更静'),'quiet current vs factory balance and no pending channels');
  input(mix.rows[1].input,57);await update({cooling:{...sim,rpm:[2150,2200,2250,2120]}});
  check(mix.rows[1].row.hasAttribute('data-changed')&&mix.rows[1].input.getAttribute('aria-valuetext').includes('当前设置 0%')&&$('hwDraftName').textContent==='1 路待应用','prior fan setting retained and announced');
  check(mix.rows[1].input.value==='57'&&mix.rows[1].rpm.textContent==='2,200'&&mix.rows[1].ref.textContent.includes('44%'),'keep draft during polling');
  check(!mix.rows[2].ref.textContent.includes('%'),'missing reference stays blank');
  find('[data-link=chip]').click();input(mix.rows[0].input,75);
  check(mix.draft.join()==='75,57,75,1','GPU only');
  input(mix.rows[1].input,46);check(mix.draft.join()==='75,46,75,46','CPU only');
  find('[data-link=solo]').click();input(mix.rows[1].input,57);
  $('hwSave').click();input(find('.presetName'),'游戏');find('.sheet .mainbtn').click();
  check(JSON.parse(localStorage.getItem(mix.key))[0].values.join()==='75,57,75,46','save personal mode');
  find('[data-link=all]').click();input(mix.rows[2].input,97);
  check(signal('fanImpact',2).includes('更响')&&signal('fanImpact',4).includes('降温')&&signal('fanImpact',5).includes('降温'),'live draft with six-axis trends');
  check(find('#fanImpact .impactStory').textContent==='温度更低风噪更大'&&$('hwDraftName').textContent==='4 路待应用','cooling and noise trade-off');
  input(mix.rows[2].input,62);check(mix.draft.every(v=>v===62),'sync all');
  $('hwSaved').value='0';$('hwSaved').onchange();
  check(mix.draft.join()==='75,57,75,46'&&!cooling().manual,'restore draft without applying');
  approve=false;$('hwSetFan').click();check(!traffic.posting&&!cooling().manual,'decline fan changes');
  approve=true;
  const deliver=async button=>{
   hw.cooldown=0;lockWrites();button.click();button.click();
   await until(()=>!traffic.posting&&!hw.awaiting)
  };
  await deliver($('hwSetFan'));check(cooling().manual&&cooling().boost[1]===57,'per-channel boost');
  check(!find('#hwFanGrid [data-changed]')&&$('hwDraftName').textContent==='已应用','pending marks cleared after readback');
  await deliver($('hwAuto'));check(!cooling().manual,'restore auto');
  const pointer=(el,type,y=85)=>el.dispatchEvent(new PointerEvent('pointer'+type,{pointerId:19,isPrimary:true,clientY:y,bubbles:true}));
  const arm=()=>{hw.cooldown=0;lockWrites();if(!direct.armed)$('hwRelease').click()};
  const slider=()=>mix.rows[0].input;
  const finish=async (el,y=25)=>{
   pointer(el,'up',y);pointer(el,'up',y);
   await until(()=>!traffic.posting&&!hw.awaiting)
  };
  $('fanJump').click();
  const rect=id=>$(id).getBoundingClientRect();
  const top=find('main').getBoundingClientRect().top, nav=find('nav').getBoundingClientRect().top;
  check(rect('hwHeat').top>=top-1&&rect('hwHeat').bottom<=rect('hwFanGrid').top&&rect('hwSetFan').bottom<nav,'temperature strip and actions clear both bars');
  check($('chart').getContext('2d').textAlign==='left','chart labels left aligned after cold start');
  approve=false;arm();check(!direct.armed&&!$('hwSetFan').hidden,'opt-in required');
  approve=true;arm();check(direct.armed&&$('hwSetFan').hidden,'release control enabled');
  find('[data-link=chip]').click();
  let thumb=slider();
  pointer(thumb,'down');input(thumb,51);input(thumb,76);thumb.dispatchEvent(new Event('change'));
  await update({cpu:81,gpu:59});
  check($('hwCpu').textContent==='81°C'&&$('hwGpu').textContent==='59°C'&&mix.draft[0]===76&&!traffic.posting&&!cooling().manual,'real temperatures update while dragging without writing');
  pointer(thumb,'cancel');check(!direct.drag&&mix.draft.join()===cooling().boost.join(),'cancelled drag discards draft');
  pointer(thumb,'down');input(thumb,18);await finish(thumb,85);
  check(!cooling().manual&&mix.draft.join()===cooling().boost.join(),'tap does not commit a boost');
  pointer(thumb,'down');input(thumb,52);input(thumb,64);input(thumb,72);await finish(thumb);
  check(cooling().manual&&cooling().boost.join()==='72,57,72,46'&&mix.link==='chip'&&direct.armed,'release sends only the final group and preserves grouping');
  arm();thumb=slider();pointer(thumb,'down');input(thumb,72);await finish(thumb);
  check(!hw.awaiting&&direct.armed,'same level ignored');
  pointer(thumb,'down');input(thumb,69);await update({cooling:{...cooling(),rev:cooling().rev+1}});
  await finish(thumb);check(!direct.armed&&cooling().boost[0]===72,'stale revision cancels armed drag');
  arm();thumb=slider();pointer(thumb,'down');input(thumb,78);window.dispatchEvent(new Event('pagehide'));await finish(thumb);
  check(!direct.armed&&!direct.drag&&cooling().boost[0]===72,'background cancels gesture');
  arm();await update({gpu:null});check(!direct.armed&&$('hwRelease').hidden,'missing temperature disarms quick control');
  await update({gpu:59});arm();$('hwSaved').value='0';$('hwSaved').onchange();
  check(!direct.armed&&cooling().boost[0]===72,'preset remains preview only');
  arm();thumb=slider();pointer(thumb,'down');input(thumb,61);await finish(thumb);
  check(!direct.armed&&$('fanResult').textContent.includes('未确认')&&cooling().boost[0]===72,'unconfirmed request disarmed without retry');
  arm();thumb=slider();pointer(thumb,'down');input(thumb,62);await finish(thumb);
  check(!direct.armed&&$('fanResult').textContent.includes('回读')&&cooling().boost[0]===72,'mismatched readback is not success');
  await deliver($('hwAuto'));check(!cooling().manual,'restore after release control');
  go('home');await deliver($('homeG'));check($('homeG').getAttribute('aria-checked')==='true'&&previewPage==='home','G on from home');check($('hwG').getAttribute('aria-checked')==='true'&&$('hwFans').hidden&&$('hwProfiles').hidden,'G on via measured state');
  go('monitor');await deliver($('hwG'));check(!cooling().game&&cooling().mode===163,'G off via measured state');
  await deliver($('hwModes').firstElementChild);
  check(dialog.open&&cooling().mode===163&&$('profileImpact').querySelectorAll('.dot').length===6,'profile preview without write');
  $('close').click();check(!dialog.open&&cooling().mode===163,'profile cancel');
  go('home');hw.cooldown=0;lockWrites();$('profilePick').click();find('[data-profile="160"]').click();
  await deliver($('confirmProfile'));check($('profileNow').textContent==='平衡','confirmed profile on home');go('monitor');check(cooling().mode===160,'change thermal preset');
  check($('hwOffset').min==='90'&&$('hwOffset').max==='105'&&$('hwDegrees').textContent==='102°C'&&$('hwSetTcc').disabled,'current CPU point and range');
  input($('hwOffset'),97);check($('hwDegrees').textContent==='97°C'&&$('hwTarget').textContent.includes('102°C')&&!document.body.innerText.includes('TCC'),'CPU point live preview');
  approve=false;$('hwSetTcc').click();check(!traffic.posting&&cooling().offset===3,'cancel keeps CPU point');
  approve=true;await deliver($('hwSetTcc'));check(cooling().offset===8&&$('hwSetTcc').disabled,'confirmed offset');
  await update({cooling:{...sim,rev:907,cpuLimit:100}});
  check($('hwTcc').hidden&&!maySetCpuPoint(cooling()),'CPU ceiling mismatch hides adjustment');
  await update({cooling:{...sim,rev:908,cpuLimit:null,canOffset:false}});
  check($('hwTcc').hidden&&!maySetCpuPoint(cooling()),'unknown CPU cannot adjust');
  await update({cooling:{...sim,rev:909,cpuLimit:100,max:100,range:10,offset:5}});
  check($('hwOffset').min==='90'&&$('hwOffset').max==='100'&&$('hwDegrees').textContent==='95°C','CPU point adapts to firmware');
  await update({cooling:{...sim,rev:910,layout:'G3/51.50/unknown.unknown',roles:['unknown','unknown'],rpm:[2400,2700],boost:[36,50]}});
  check(mix.rows.length===2&&mix.saved.length===0&&mix.rows[0].row.textContent.includes('风扇 01'),'layout isolation + fallback');
  input(mix.rows[0].input,79);
  check(signal('fanImpact',4)==='待测'&&signal('fanImpact',5)==='待测','no inferred temperatures on unlabelled devices');
  await update({cooling:{...sim,rev:911}});check(mix.saved[0].name==='游戏','saved mode survives layout change');
  $('hwSaved').value='0';$('hwSaved').onchange();$('hwDelete').click();check(!mix.saved.length,'delete mode');
  await deliver($('hwModes').firstElementChild);
  const pendingMode=$('confirmProfile')
  await update({cooling:{...sim,rev:912}})
  pendingMode.click()
  check(!traffic.posting&&cooling().mode===163&&!dialog.open,'stale profile preview dismissed without write')
  await update({cooling:{...sim,rev:900,offset:null,canGame:false,canBoost:false}});
  check($('hwTcc').hidden&&$('hwG').hidden&&$('hwFans').hidden&&!$('hwProfiles').hidden,'partial support');
  await deliver($('hwBalance'));check(cooling().mode===160&&$('hwBalance').disabled&&find('#fanImpact .impactStory').textContent.includes('一致'),'one balanced restore and no duplicate');
  const aa={...sim,layout:'ALIENWARE16AREA51AA16250/50.51.52.53/cpu.cpu.gpu.gpu',roles:['cpu','cpu','gpu','gpu'],mode:160,rev:940,boost:[0,0,0,0],baseline:[0,0,0,0],rpmCheck:{ready:true,active:false}};
  const applyFan=$('hwSetFan'),gate=$('fanGate')
  const quiet={...aa,rev:925,mode:163,boost:[12,13,0,11],rpmCheck:{ready:false,active:false,guard:'profile'}}
  await update({cooling:{...quiet,rev:924,canBalance:false}})
  hw.cooldown=0;lockWrites();input(mix.rows[2].input,48)
  check(applyFan.disabled&&!gate.hidden&&gate.textContent.includes('平衡'),'A51 profile without balance permission stays locked')
  await update({cooling:quiet})
  check(mix.draft.join()==='0,0,0,0'&&applyFan.disabled,'A51 never reuse non-balanced firmware levels as a draft')
  find('#hwLink [data-link="all"]').click();find('#hwLink [data-link="solo"]').click()
  input(mix.rows[2].input,48)
  check($('hwDraftName').textContent==='GPU 03 · 48%'&&mix.draft.join()==='0,0,48,0','A51 named single target only')
  check(!applyFan.disabled&&applyFan.textContent.includes('先恢复平衡')&&gate.textContent.includes('安静')&&$('hwFanHelp').textContent.includes('5 秒'),'A51 staged balance for a single fan')
  approve=false;await deliver(applyFan)
  check(cooling().mode===163&&mix.draft.join()==='0,0,48,0','A51 decline balance keeps draft only')
  approve=true;await deliver(applyFan)
  check(cooling().mode===160&&!cooling().manual&&mix.draft.join()==='0,0,48,0'&&mix.link==='solo'&&applyFan.textContent.includes('验证转速'),'A51 balance readback preserves one target without applying')
  const balanced=cooling()
  hw.cooldown=0;lockWrites()
  await update({cooling:{...balanced,rpmCheck:{ready:false,active:false,guard:'profile'}}})
  check(applyFan.disabled&&gate.textContent.includes('已在平衡档'),'A51 no redundant balance instruction when already balanced')
  for(const [guard,label] of [['limit','CPU'],['gpuLimit','GPU'],['battery','接通电源'],['sensors','四路转速'],['feedback','反馈']]){
   await update({cooling:{...balanced,rpmCheck:{ready:false,active:false,guard}}})
   check(applyFan.disabled&&!gate.hidden&&gate.textContent.includes(label),'A51 inline lock reason '+guard)
   applyFan.click()
  }
  await update({cooling:balanced})
  check(!applyFan.disabled&&gate.hidden&&mix.draft.join()==='0,0,48,0'&&!cooling().manual,'A51 same revision unlock never auto applies')
  // A pending poll may revoke readiness after confirmation but before POST.
  traffic.reading=Promise.resolve().then(()=>{
   traffic.reading=null
   showSnapshot({...traffic.snapshot,cooling:{...balanced,rpmCheck:{ready:false,guard:'gpuLimit'}}})
  })
  await deliver(applyFan)
  check(!cooling().manual,'A51 guard during confirm blocks the request')
  await deliver(applyFan)
  check(cooling().manual&&cooling().rpmCheck.targets.join()==='0,0,48,0','A51 explicit single GPU channel request')
  await deliver($('hwBalance'))
  await update({cooling:aa});
  hw.cooldown=0;lockWrites();
  check($('hwRelease').hidden&&$('hwSetFan').disabled&&$('hwSetFan').textContent.includes('验证转速'),'A51 requires explicit tachometer verification');
  for(let i=0;i<4;i++){
   input(mix.rows[i].input,45)
   check(!applyFan.disabled&&mix.draft.every((v,j)=>v===(i===j?45:0)),'A51 independent slider '+(i+1))
   input(mix.rows[i].input,0)
   check(applyFan.disabled&&gate.textContent.includes('上推'),'A51 zero target disabled '+(i+1))
  }
  input(mix.rows[0].input,66);input(mix.rows[1].input,65);
  approve=false;await deliver($('hwSetFan'));check(!cooling().manual,'A51 refuses unconfirmed preview');
  approve=true;await deliver($('hwSetFan'));
  check(cooling().rpmCheck.active&&cooling().boost.every(v=>v===0)&&!$('hwProof').hidden&&$('hwFans').hidden&&$('hwProofTitle').textContent.includes('手机')&&!$('hwFeedback').textContent,'A51 zero firmware percentages stay separate from verified targets');
  check(find('#hwProofGrid em').textContent==='目标 66%'&&find('#hwProofGrid b').textContent===fmtNumber(3600),'A51 actual RPM next to target');
  await update({cooling:{...cooling(),manualSide:2,rpm:[3200,3300,2400,2400],rpmCheck:{active:true,curve:true,targets:[52,51,42,41]}}});
  check(find('#hwProofGrid em').textContent==='目标 52%'&&find('#hwProofGrid b').textContent===fmtNumber(3200)&&$('hwProofTitle').textContent.includes('曲线'),'desktop curve updates phone without revision change');
  await deliver($('hwBalance'));check($('hwProof').hidden&&!$('hwProofGrid').childElementCount&&!cooling().manual,'balanced clears verified targets');
  await update({cooling:{...aa,rev:947,rpmCheck:{ready:false,guard:'battery'}}});
  hw.cooldown=0;lockWrites();input(mix.rows[1].input,42);
  check($('hwSetFan').disabled&&$('hwGuide').textContent.includes('接通电源'),'blocked RPM checks never fall back to firmware writes');
  await update({cooling:{state:'locked'}});
  check($('hwProfiles').hidden&&$('hwSetFan').disabled,'revoked cooling access');
  await update({model:'Alienware m16 R1',m16:{available:true,effect:'solid'},effect:'idle',media:false,
      chassis:false,pad:false,wave:[],activeZones:[],mic:false,micCapable:false,colors:{keyboard_all:'#FF0000'},dark:false,
      cooling:{state:'ready',mode:160,balanced:160,modes:[160,161],canGame:true,canBoost:true,canProfile:false,
      layout:'ALIENWAREM16R1/50.51.52.53/cpu.gpu.cpu.gpu',roles:['cpu','gpu','cpu','gpu'],rpm:[2000,2010,2100,2040],boost:[0,0,0,0],maxRpm:[5200,5200,5200,5200],rev:977}});
  check(!$('hwFans').hidden&&$('hwRelease').hidden&&$('hwTcc').hidden&&!$('hwG').hidden,'m16 individual confirmation only');
  go('home');
  check(!$('m16Effects').hidden&&$('choices').hidden&&$('scopeEdit').hidden&&$('fxTitle').textContent==='常亮','m16 effects only');
  check(liveNodes.zoneButtons.filter(b=>!b.hidden).map(b=>b.textContent).join()==='键盘','m16 keyboard only');
  await deliver(find('#m16Effects [data-kind="breath"]'));
  await update({m16:{available:false,effect:'unknown'},cooling:{state:'locked'}});
  check($('effect').disabled&&$('m16Effects').hidden&&$('off').hidden&&find('nav [data-go=color]').hidden,'m16 unmatched keyboard disabled');
  go('monitor');
  await update({platform:{label:'XPS 13 · DX13260',limited:true,family:'mobile'},power:{percent:71,brightness:0}});
  check(previewPage==='notebook'&&!$('nbPortable').hidden&&$('home').hidden&&!find('nav').offsetWidth&&$('nbStats').textContent.includes('71%'),'limited model routing');
  $('nbChoice').lastElementChild.click();check($('nbGain').textContent.includes('插电'),'advice only');
  showOffline();check(!$('nbStats').textContent.includes('71%'),'clear stale battery data');
  await update({platform:{code:'DA15260',label:'星刃 A15 · DA15260',limited:true,family:'monitor'},sensor:'ok',mode:171,roles:['cpu','gpu'],fanIds:[50,51],cpu:39,gpu:39,rpm:[6767,6811]});
  check(!$('nbTemps').hidden&&$('nbTemps').textContent.includes('39 °C'),'dual temperatures visible on A15');
  check($('nbMode').textContent==='G 模式'&&$('nbModeId').textContent.includes('171')&&!$('hwG').offsetWidth&&!$('phonePair').offsetWidth,'A15 G readout only');
  check($('nbChannels').textContent.includes('共享风扇 01')&&$('nbChannels').textContent.includes('共享风扇 02')&&$('nbChannels').textContent.includes('6811'),'A15 shared assembly and RPM above reference');
  await update({mode:160,rpm:[0,0]});
  check($('nbMode').textContent==='平衡模式'&&$('nbChannels').querySelector('b').textContent==='0','balance and actual zero RPM');
  await update({mode:null,rpm:[null,2793]});
  check($('nbMode').textContent==='档位待测'&&$('nbChannels').querySelector('b').textContent==='—','no fake G or zero');
  await update({sensor:'denied',rpm:[]});
  check($('nbThermalNote').textContent.includes('读取温度与转速')&&!$('nbChannels').textContent,'guide for permission denial');
  const trial={...sim,layout:'ALIENWARE15DA15260/50.51/cpu.gpu',trial:{game:true,fans:true},roles:['cpu','gpu'],maxRpm:[6726,6726],rpm:[2760,2793],canProfile:false,canOffset:false,baseline:[0,0],mode:160,boost:[0,0],rev:920}
  await update({sensor:'ok',mode:160,rpm:trial.rpm,cooling:trial,...(captureTwin?{cpu:58,gpu:51}:{} )});
  check($('hwG').offsetWidth&&$('hwBox').closest('#notebook')&&$('hwProfiles').hidden&&$('hwTcc').hidden&&$('hwRelease').hidden,'A15 authorised cooling controls only');
  check(mix.rows.length===2&&$('hwFans').offsetWidth&&!$('nbFans').offsetWidth,'A15 two sliders without PC test buttons');
  check(mix.rows.every(({row,input},i)=>input.getAttribute('aria-label').startsWith('共享风扇')&&row.style.getPropertyValue('--fc')===(i?'#ae94ff':'#65ceff')),'A15 shared fan identity and colours match desktop');
  check($('hwFanGrid').scrollWidth<=$('hwFanGrid').clientWidth+1&&$('hwFans').querySelectorAll('.hwName .rotor').length===2,'A15 twin rotors and no slider overflow');
  hw.cooldown=0;lockWrites();approve=true;
  if(captureTwin){
   input(mix.rows[0].input,36);input(mix.rows[1].input,52);
   const main=find('main');
   main.scrollTop+=$('hwHeat').getBoundingClientRect().top-main.getBoundingClientRect().top-10;
   check(innerWidth===390&&$('hwFanGrid').getBoundingClientRect().right<=innerWidth,'390px phone viewport');
   await report({ok:true,preview:true});return
  }
  input(mix.rows[0].input,35);input(mix.rows[1].input,48);$('hwSetFan').click();
  await until(()=>!hw.awaiting&&!traffic.posting);
  check(cooling()?.manual&&cooling().boost.join(',')==='35,48','A15 independent fans confirmed');
  hw.cooldown=0;lockWrites();$('hwAuto').click();await until(()=>!hw.awaiting&&!traffic.posting);
  check(!cooling()?.manual,'A15 automatic restored');
  hw.cooldown=0;lockWrites();$('hwG').click();await until(()=>!hw.awaiting&&!traffic.posting);
  check(cooling()?.game&&$('hwFans').hidden,'A15 G blocks fans');
  await update({cooling:null,sensor:'ok',mode:171,rpm:[6767,6811]});
  check(!$('hwG').offsetWidth&&!$('hwFans').offsetWidth,'A15 revoked, controls removed');
  showOffline();check(!$('nbChannels').textContent.includes('6811')&&!$('nbFactory').hasAttribute('data-g'),'A15 stale readout cleared');
  await update({platform:{label:'星舰 A16 · AC16250',limited:true,family:'monitor'}});
  check($('nbFactory').hidden&&$('nbTemps').hidden&&!$('notebook').classList.contains('a15'),'A16 does not inherit G indicator');
  check(!$('nbThermal').hidden&&$('nbPortable').hidden&&!$('hwG').offsetWidth,'A16 monitor only after reconnect');
  await update({platform:{code:'unconfirmed',label:'Dell Latitude',limited:true,family:'mobile',match:'unknown'},sensor:'ok',rpm:[0,2381]});
  check(!$('nbPortable').hidden&&!$('nbThermal').hidden&&$('nbChannels').textContent.includes('0 RPM')&&$('nbChannels').textContent.includes('2381')&&!$('hwG').offsetWidth,'automatic read-only channels with battery data');
  await update({sensor:'ambiguous',rpm:[]});
  check($('nbChannels').textContent.includes('多个散热接口')&&!$('nbChannels').textContent.includes('2381'),'ambiguous sensor clears RPM');
  await update({platform:{code:'unconfirmed',label:'Alienware',family:'monitor',limited:true,match:'conflict'},sensor:'unsupported'});
  check($('nbThermalNote').textContent.includes('机型信息不一致')&&$('nbFactory').hidden&&!$('hwFans').offsetWidth,'model conflict has no controls');
  await leavePhone();
  check(!traffic.authorized&&!find('main').offsetWidth,'explicit disconnect');
  await report({ok:true})
 }catch(e){await report({ok:false,error:String(e.stack||e)})}
}

const html=readFileSync(new URL('phone.html',import.meta.url),'utf8');
// The offline page is self-contained and the mobile page is delivered under a strict CSP.
const offline=readFileSync(new URL('../../散热平衡预览.html',import.meta.url),'utf8');
for(const marker of ['// YMCC trend chart.', '/* YMCC trend chart */']){
 const block=s=>s.slice(s.indexOf(marker),s.indexOf('end YMCC trend chart',s.indexOf(marker))).replace(/\r\n/g,'\n')
 assert.ok(block(html).length>700 && block(offline)===block(html),'sync the offline and phone trend chart blocks')
}
const edge=join(process.env['ProgramFiles(x86)']||'C:\\Program Files (x86)','Microsoft','Edge','Application','msedge.exe');
const dir=mkdtempSync(join(tmpdir(),'YMCC-UI-'));
const writes=[],thermal=[],microphone=[];let ownerPage='';
let paired=false,status=200,result=null;
const sample={effect:'waveform',model:'Alienware 16 Area-51',sensor:'ok',cpu:76,gpu:64,load:24,ram:56,watts:61,
 rpm:[2100,null,0,3300],media:true,chassis:true,pad:true,mic:false,linked:['aw510k','aw620m'],wave:['keyboard','rear'],speed:'medium',colors:{}};
const server=createServer(async(req,res)=>{
 const path=req.url;
 if(path==='/'&&captureTwin){
  // Headless Edge sometimes lays out a 500px page and only captures the first 390px.
  res.setHeader('Content-Type','text/html; charset=utf-8');
  return res.end('<!doctype html><style>body{margin:0}iframe{border:0;display:block}</style><iframe width="390" height="844" src="/test-phone"></iframe>')
 }
 if(path==='/'||path==='/test-phone'){
  res.setHeader('Content-Type','text/html; charset=utf-8');
  return res.end(html.replace('</body>',()=>'<script>('+exercise.toString()+')('+captureTwin+')</script></body>'))
 }
 if(req.method!=='POST'){res.writeHead(404);return res.end()}
 let raw='';for await(const part of req)raw+=part;
 const obj=JSON.parse(raw);
 const send=(data={ok:true},code=200)=>{res.writeHead(code,{'Content-Type':'application/json'});res.end(JSON.stringify(data))};
 if(path==='/result'){result=obj;return send()}
 if(path==='/fixture'){Object.assign(sample,obj.patch);status=obj.status;return send()}
 if(req.headers['x-ymcc-remote']!=='1'||req.headers['content-type']!=='application/json'||req.headers.origin!==url)return send({},403);
 if(path==='/pair'&&obj.code==='00112233'&&/^\d{4}$/.test(obj.check)){paired=true;status=200;return send()}
 if(!paired)return send({},401);
 if(path==='/devices')return send({ok:true,models:['aw510k','aw610m','aw620m']});
 if(path==='/state')return send({...sample,micOwner:!!ownerPage&&obj.page===ownerPage},status);
 if(path==='/thermal'){
  thermal.push(obj);
  const c=sample.cooling;
  if(c.state!=='ready'||obj.rev!==c.rev)return send({},409);
  if(obj.kind==='game'){c.mode=obj.value?171:163;c.game=!!obj.value;c.canBoost=!c.game;c.canProfile=!c.game}
  if(obj.kind==='balance'){c.mode=c.balanced;c.game=false;c.manual=false}
  if(obj.kind==='balance'&&c.rpmCheck){c.rpmCheck={ready:true,active:false};c.canBoost=true;c.boost=[0,0,0,0]}
  if(obj.kind==='verifyFans'){
   c.rpmCheck={active:true,ready:false,targets:obj.value.split(',').map(Number)};
   c.manual=true;c.manualSide=1;c.mode=0;c.canBoost=false;c.rpm=[3600,3510,2290,2333]
  }
  if(obj.kind==='profile')c.mode=obj.value;
  if(obj.kind==='fans'&&obj.value==='61,57,61,46')return send({message:'固件未确认'},409);
  if(obj.kind==='fans'&&obj.value==='62,57,62,46')return send();
  if(obj.kind==='fans'){c.manual=true;c.mode=0;c.boost=obj.value.split(',').map(Number)}
  if(obj.kind==='boost'){c.manual=true;c.mode=0;c.boost[obj.slot-1]=obj.value}
  if(obj.kind==='auto'){c.manual=false;c.mode=163}
  if(obj.kind==='offset')c.offset=obj.value;
  c.rev++;
  return send()
 }
 if(path==='/control'){
  if(obj.action==='microphone'){
   if(obj.expected!==sample.effect||!sample.micAllowed||!/^[a-f0-9]{32}$/.test(obj.page)||(!obj.enabled&&obj.page!==ownerPage))return send({},409);
   microphone.push(obj.enabled);sample.mic=obj.enabled;ownerPage=obj.enabled?obj.page:'';
   return send()
  }
  writes.push(obj);
  if(obj.action==='rainbow')sample.activeZones=sample.wave.slice();
  if(obj.action==='rainbowZone')sample.activeZones=sample.activeZones.filter(k=>k!==obj.zone);
  sample.effect=obj.action.startsWith('rainbow')?'rainbow':'idle';
  if('devices' in obj){
   sample.effect=obj.action;sample.bodyLinked=obj.devices.includes('body');
   sample.linked=obj.devices.split(',').filter(k=>k!=='body')
  }
  sample.mic=false;sample.speed=obj.speed||sample.speed;
  return send()
 }
 if(path==='/leave'){paired=false;return send()}
 send({},403)
});
server.listen(0,'127.0.0.1');await once(server,'listening');
const captureTwin=process.argv.includes('--a15-preview');
const url='http://127.0.0.1:'+server.address().port;
const browser=spawn(edge,['--headless=new','--disable-gpu','--no-first-run','--disable-extensions','--disable-background-networking','--disable-component-update','--no-default-browser-check','--hide-scrollbars','--window-size=390,844','--user-data-dir='+dir,'--virtual-time-budget=6500','--screenshot='+join(dir,'end.png'),url],{stdio:'ignore',windowsHide:true});
const timer=setTimeout(()=>{if(browser.exitCode===null)browser.kill()},24000);
try{
 await once(browser,'exit');
 // The Edge launcher can hand off headless work to a separate process.
 for(let i=0;i<135&&!result;i++)await new Promise(r=>setTimeout(r,100));
 if(!result)console.log('Browser artifacts:',dir);
 assert(result,'No result from browser');
 console.log('Browser checks passed:',result.passed.length,result.passed.join(', '));
 assert(result.ok,result.error);
 if(captureTwin){
  assert.equal(result.preview,true);
  console.log('A15 preview:',join(dir,'end.png'));
 }else{
 assert.deepEqual(writes.map(x=>x.action),['paint','rainbow','rainbowZone','rainbowSync','rainbowSpeed','stopRainbow','spectrum','breath']);
 assert.deepEqual(writes.at(-1),{action:'breath',zone:'keyboard_all',color:'#FF0000',endMic:false,expected:'idle'});
 assert.deepEqual(writes[0],{action:'paint',zone:'keyboard_all',color:'#FF0000',endMic:true,expected:'waveform'});
 assert.equal(paired,false);
 assert.deepEqual(microphone,[true,false]);
 assert.deepEqual(thermal.map(x=>[x.kind,x.value,x.slot]),[
  ['fans','75,57,75,46',0],['auto',0,0],['fans','72,57,72,46',0],['fans','61,57,61,46',0],['fans','62,57,62,46',0],
  ['auto',0,0],['game',1,0],['game',0,0],['profile',160,0],['offset',8,0],['balance',0,0],
  ['balance',0,0],['verifyFans','0,0,48,0',0],['balance',0,0],['verifyFans','66,65,0,0',0],['balance',0,0],
  ['fans','35,48',0],['auto',0,0],['game',1,0]
 ]);
 console.log('PASS exact lighting and mock thermal requests, double-click guard, isolated lab')
 }
}finally{
 clearTimeout(timer);server.closeAllConnections();server.close()
}
