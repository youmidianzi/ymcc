// 只运行页面的分区面板函数。没有网络、服务进程或设备访问。
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { Script } from 'node:vm';

const html = readFileSync(new URL('../studio_ui.html', import.meta.url), 'utf8');
const code = html.slice(html.indexOf('function homeWaveZone'), html.indexOf('var lastRenderedMode ='));
const buttons = ['fast','medium','slow'].map(speed => ({
  dataset: { speed }, setAttribute() {}, classList: { toggle(_, on) { this.on = on; } }
}));
const nodes = { rainbowPanel: { style: {} }, rbSync: {}, rbStatus: {} };
const calls = [];
const rb = { zones: { touchpad: true, keyboard: false }, speed: 'slow', speedChoice: 'slow' };
let fail = false;
const ui = {
  offline: false, studioStatus: { rainbow: rb }, $: id => nodes[id],
  document: { querySelectorAll: selector => selector === '#rbSpeed button' ? buttons : [] },
  refresh: async () => { assert.ok(buttons.every(b => b.disabled)); },
  fetch: async (url, options) => {
    assert.equal(url, '/api/rainbow-wave');
    const body = JSON.parse(options.body);
    calls.push(body);
    if (!fail) {
      if (!body.zones && !body.sync) rb.zones.keyboard = true;
      Object.assign(rb.zones, body.zones);
      if (body.speed) rb.speed = body.speed;
    }
    return { json: async () => ({ ok: !fail, sent: !fail, rainbow: rb }) };
  }
};
new Script(code).runInNewContext(ui);
const selected = () => buttons.filter(b => b.classList.on).map(b => b.dataset.speed);
ui.renderRainbow();
const changing = ui.rbPick('fast');
assert.deepEqual(calls[0], { zones: {}, speed: 'fast' });
assert.equal(rb.zones.keyboard, false);
assert.ok(buttons.every(b => b.disabled));
ui.rbPick('medium');
await changing;
assert.equal(calls.length, 1);
assert.deepEqual(selected(), ['fast']);
assert.ok(buttons.every(b => !b.disabled));
fail = true;
await ui.rbPick('slow');
assert.deepEqual(selected(), ['fast']);
fail = false;
rb.speed = 'slow';
ui.renderRainbow();
assert.deepEqual(selected(), ['slow']);
await ui.rbSync();
assert.deepEqual(calls.at(-1), { sync: true });
rb.zones.rear = true;
await ui.rbToggle('touchpad');
assert.deepEqual(calls.at(-1), { zones: { touchpad: false } });
assert.equal(rb.zones.rear, true);
rb.zones.rear = false;
rb.speed = null;
const n = calls.length;
ui.rbPick('medium');
ui.renderRainbow();
assert.equal(calls.length, n);
await ui.rbToggle('fans');
assert.deepEqual(calls.at(-1), { zones: { fans: true }, speed: 'medium' });
console.log('PASS 分区调速、忙时连点、失败回退、刷新、同步、单区关闭、空闲预选');

nodes.homeWave={};
ui.toast=()=>{};
ui.perKeyMode=false;
ui.selected='touchpad';
rb.available={touchpad:true,rear:true,keyboard:false};
ui.renderRainbow();
assert.equal(nodes.homeWave.hidden,true);
await ui.rbToggle('touchpad');
assert.deepEqual(calls.at(-1),{zones:{touchpad:true}});
assert.equal(nodes.homeWave.hidden,false);
assert.match(nodes.homeWave.textContent,/管理/);
await ui.rbToggle('touchpad');
assert.equal(nodes.homeWave.hidden,true);
assert.deepEqual(calls.at(-1),{zones:{touchpad:false}});
assert.equal(rb.zones.fans,true);
for(const zone of ['power','wasd','keyboard_all']){
  ui.selected=zone; ui.renderRainbow(); assert.equal(nodes.homeWave.hidden,true);
}
ui.selected='touchpad'; ui.perKeyMode=true; ui.renderRainbow();
assert.equal(nodes.homeWave.hidden,true);
console.log('PASS 首页彩虹选区、共享速度、隐藏不可用分区');

// Navigation must not replay an effect or rebuild unsaved editors.
const doc=html.split('<script>')[0];
const ids=[...doc.matchAll(/\bid="([^"]+)"/g)].map(x=>x[1]);
assert.equal(ids.length,new Set(ids).size);
const makeNode=(id,dataset={})=>({id,dataset,setAttribute(){},removeAttribute(){},classList:{
  contains(){return this.active},toggle(k,v){this.active=v}
}});
const views=[...doc.matchAll(/<section id="([^"]+)" class="tab-view/g)].map(m=>makeNode(m[1]));
const links=[...doc.matchAll(/data-page="([^"]+)" data-area="([^"]+)"/g)].map(m=>makeNode('',{page:m[1],area:m[2]}));
const top=[...doc.matchAll(/<button type="button" data-area="([^"]+)"/g)].map(m=>makeNode('',{area:m[1]}));
assert.deepEqual(top.map(b=>b.dataset.area),['home','game','auto','tools']);
assert.deepEqual(views.map(v=>v.id).sort(),['t1',...links.map(b=>b.dataset.page)].sort());
const nav={querySelectorAll:()=>links,addEventListener(){}};
const timerMin={value:'25',reportValidity(){return Number(this.value)>0}};
const rule={color:'#000000',holdMs:300,flashes:3,zones:['all']};
const closed={dataset:{ev:'flash'},querySelector(s){
  return {value:s.includes('holdMs')?'1750':s.includes('flashes')?'0':'#FF0000'};
},querySelectorAll:()=>[{value:'fans'},{value:'touchpad'}]};
const runs=[];
const state={offline:false,deviceIndex:0,studioStatus:{mode:'music'},curGame:'cs2',cfg:{game_rules:{cs2:{flash:rule}}},
  mode:(id,body)=>runs.push([id,body]),adOpen(){},adStopScan(){},scLoad(){},window:{scrollTo(){}},
  $:id=>id==='sectionNav'?nav:id==='timerMin'?timerMin:views.find(v=>v.id===id),
  document:{querySelectorAll:s=>s==='.tab-view'?views:s==='#ruleList .row-item'?[closed]:top}};
const part=(a,b)=>html.slice(html.indexOf(a),html.indexOf(b,html.indexOf(a)));
new Script(part('const areaPages=','// ================= Demo Model')+
  part('var MODES =','var MODE_NAMES')+part('async function toggleScene','function renderModes')+
  part('function collectRulesSafe','async function simulate')).runInNewContext(state);
for(const b of links){
  state.switchTab(b.dataset.page);
  assert.deepEqual(views.filter(v=>v.classList.active).map(v=>v.id),[b.dataset.page]);
  assert.deepEqual(top.filter(x=>x.classList.active).map(x=>x.dataset.area),[b.dataset.area]);
  assert.ok(links.every(x=>x.hidden===(x.dataset.area!==b.dataset.area)));
  state.switchTab('t1');assert.ok(nav.hidden);
  state.openArea(b.dataset.area);assert.ok(b.classList.active);
}
state.collectRulesSafe();
assert.deepEqual(JSON.parse(JSON.stringify(rule)),{color:'#FF0000',flashes:0,holdMs:1750,zones:['fans','touchpad']});
timerMin.value=0;await state.toggleScene('timer');
assert.deepEqual(runs,[]);
timerMin.value=25;await state.toggleScene('timer');
assert.equal(runs[0][1].minutes,25);
state.studioStatus.mode='timer';await state.toggleScene('timer');
assert.equal(runs[1][0],'idle');
console.log('PASS 四组导航、八个子页、返回上次视图、保留折叠配置、倒计时启停');

