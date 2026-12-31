// Offline unit test for status changes and fan hover. No browser or hardware.
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { runInNewContext } from 'node:vm';
const html=readFileSync(new URL('../studio_ui.html',import.meta.url),'utf8');
const code=html.slice(html.indexOf('const thermHistory='),html.indexOf('function renderStatus()'));
const nodes={};
function el(){
  return {textContent:'',dataset:{},style:{},children:[],events:{},
    setAttribute(k,v){this[k]=v},toggleAttribute(k,v){this[k]=v},
    addEventListener(k,v){this.events[k]=v},replaceChildren(){this.children=[]},append(v){this.children.push(v)},
    getBoundingClientRect(){return {top:100,left:990,right:1330,width:340,bottom:450}}};
}
const get=id=>nodes[id]??=el();
const r={$:get,fmtGpuName:n=>n,document:{createElement:el},offline:false,innerWidth:1366,innerHeight:768,clearTimeout,setTimeout};
runInNewContext(code,r);
for(const pcModel of ['Alienware 16 Area-51 AA16250','Alienware 18 Area-51 AA18250','Alienware x16 R2','X15','Alienware x15 R1','Alienware M16 R1 AMD','m18R1','m18 R2'])assert.equal(r.homeFanSlots({pcModel}),4,pcModel);
for(const pcModel of ['Alienware m16 R2','Dell G16 7630','Alienware 16X Area-51','other'])assert.equal(r.homeFanSlots({pcModel}),0);
r.renderThermals({app:'YMCC',pcModel:'Alienware 16 Area-51 AA16250',cpu:12,gpu:{temp:60}});
assert.equal(get('fanList').children.length,4);
assert.equal(get('rpmMetric').textContent,'重启后可读');
assert.equal(get('cpuMetric').textContent,'12%');
assert.equal(get('stTemp').textContent,'60°C');
const sample={cpu:24,gpu:{temp:59,power:26},thermal:{state:'denied',cpu:null,fans:[],at:'1'}};
r.renderThermals(sample);
assert.equal(get('cpuCaption').textContent,'CPU 负载');
assert.equal(get('cpuMetric').textContent,'24%');
assert.equal(get('cpuDegrees').textContent,'—');
assert.equal(get('stTemp').textContent,'59°C');
assert.equal(get('rpmMetric').textContent,'点击授权 ↗');
assert.equal(get('fanControl').textContent,'前往授权 ↗');
assert.match(get('sensorNote').textContent,/授权读取/);
Object.assign(sample.thermal,{state:'ok',cpu:64,fans:[0,2450,2750,null],at:'2'});
r.renderThermals(sample);
assert.equal(get('fanList').children.length,4);
assert.equal(get('rpmMetric').textContent,'0 / 2450 / 2750 / —');
assert.equal(get('sensorTag').textContent,'已读取 3 / 4 路');
assert.equal(get('fanControl').textContent,'散热与性能 ↗');
r.renderThermals({...sample,pcModel:'Alienware x16 R1',thermal:{state:'ok',cpu:64,fans:[0,2100]}});
assert.equal(get('fanList').children.length,4);
assert.equal(get('rpmMetric').textContent,'0 / 2100 / — / —');
assert.equal(get('cpuMetric').textContent,'64°C');
Object.assign(sample.thermal,{state:'stale',cpu:null,fans:[],at:'3'});
sample.gpu.error='disconnected';
r.renderThermals(sample);
assert.equal(get('rpmMetric').textContent,'—');
assert.equal(get('stTemp').textContent,'—');
assert.equal(get('cpuDegrees').textContent,'—');
r.renderThermals({thermal:{state:'ok',shared:true,manual:true,roles:['cpu','cpu','gpu','gpu'],at:'4',fans:[2160,2150,0,2210],cpu:72,gpu:61},gpu:{temp:57}});
assert.equal(get('rpmMetric').textContent,'2160 / 2150 / 0 / 2210');
assert.equal(get('fanList').children[2].textContent,'GPU 03');
assert.equal(get('stTemp').textContent,'61°C');
assert.equal(get('thermMode').textContent,'手动增强');
assert.equal(get('fanControl').hidden,false);
const fan=el();
fan.getBoundingClientRect=()=>({top:280,left:220,right:820,width:600,bottom:370});
Object.assign(get('thermalDetail'),{offsetWidth:340,offsetHeight:380});
r.bindThermals(fan);
fan.events.mouseenter();
assert.equal(get('thermalDetail').style.left,'990px');
assert.equal(get('thermalDetail').hidden,false);
fan.events.click();
assert.equal(get('thermalDetail').hidden,true);
assert.ok(html.includes("bindZoneHit(gFans, 'fans')"));
console.log('PASS thermal panel permissions, real zero, missing readings, stale data and hover vs light controls');
