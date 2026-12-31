import {readFileSync} from 'node:fs';
import vm from 'node:vm';
import assert from 'node:assert/strict';
const html=readFileSync(new URL('../studio_ui.html',import.meta.url),'utf8');
const js=html.split('<script>')[1].split('</script>')[0];
const part=(a,b)=>{const i=js.indexOf(a),j=js.indexOf(b,i);assert.ok(i>=0&&j>i,a);return js.slice(i,j)};
const ui={},sent=[];
const element=()=>({style:{},children:[],setAttribute(k,v){this[k]=v},replaceChildren(){this.children=[]},appendChild(b){this.children.push(b)}});
const ctx=vm.createContext({$:id=>ui[id]??=element(),document:{createElement:element},
  toast(){},refresh(){},renderRig(){},offline:false,selected:'touchpad',perKeyMode:false,deviceIndex:0,tool:'manual',
  KEY_GROUPS:{wasd:[43,62]},keyNodes:[{lightId:43,zone:'wasd'},{lightId:42,zone:'qwer'}],
  zoneColors:{},keySel:{43:true},api:async(path,body)=>{sent.push({path,body});return {ok:true}}});
vm.runInContext([part('var ZONES =','var MODES'),part('function normHex','function toast'),
  part("let paintDraft=",'// ================= Presets'),part('async function paintSelectedKeys','function currentKeyColors')
].join('\n'),ctx);
ctx.buildSwatches();
const source={touchpad:'#112233',keys:{43:'#334455'},waveZones:{touchpad:true}};
for(const [i,hex] of ['#FF0000','#FFFF00','#00FF00','#00FFFF','#0000FF','#FF00FF','#FF0000'].entries()){
  ctx.pickHue({value:i*60},false);
  assert.equal(ui.inspHex.value,hex);
  assert.equal(sent.length,i);
  const preview=ctx.withPaintPreview(source);
  assert.equal(preview.touchpad,hex);
  assert.equal(preview.waveZones.touchpad,false);
  assert.equal(source.waveZones.touchpad,true);
  assert.equal(source.touchpad,'#112233');
  await ctx.applyToSelected();
  assert.equal(sent.at(-1).body.zones.touchpad,hex);
}
for(const swatch of ui.swatches.children){
  ctx.selected='keyboard_all';swatch.onclick();
  assert.equal(ctx.withPaintPreview(source).keys[43],swatch.value.toUpperCase());
  await ctx.applyToSelected();
  assert.equal(sent.at(-1).body.zones.keyboard_all,swatch.value.toUpperCase());
}
const red=ui.swatches.children.find(b=>b.value==='#ff0000');
ctx.perKeyMode=true;red.onclick();
assert.equal(ctx.withPaintPreview(source).keys[42],undefined);
assert.equal(source.keys[43],'#334455');
await ctx.applyToSelected();
assert.equal(sent.at(-1).body.keys[43],'#FF0000');
ctx.setInspectorColor('#f03838');await ctx.applyToSelected();
assert.equal(sent.at(-1).body.keys[43],'#F03838');
ctx.setInspectorColor('#00ff00');assert.equal(ui.hueBar.value,120);
const n=sent.length;
ui.inspHex.value='bad';ctx.editHex(false);await ctx.applyToSelected();
assert.equal(sent.length,n);
console.log('PASS 七处色相、十种颜色、整键盘、单键、色相指针、只预览不写入、无效输入保护');
vm.runInContext(part('function zoneMeta','function toast')+part('function zoneSummary','function renderRules'),ctx);
const fields=['all','keyboard_all','chassis_all','wasd','fans'].map(value=>({value,checked:value==='all'}));
const opener={setAttribute(k,v){this[k]=v}};
const group={hidden:true,querySelectorAll(){return fields},previousElementSibling:opener};
opener.nextElementSibling=group;
for(const expanded of [true,false]){
  ctx.toggleRuleScope(opener);
  assert.equal(group.hidden,!expanded);
  assert.equal(opener['aria-expanded'],String(expanded));
}
const flip=id=>{
  const field=fields.find(f=>f.value===id);field.checked=!field.checked;
  ctx.editRuleScope(group,field);return fields.filter(f=>f.checked).map(f=>f.value);
};
assert.deepEqual(flip('wasd'),['wasd']);
assert.deepEqual(flip('wasd'),['wasd']);
assert.deepEqual(flip('fans'),['wasd','fans']);
assert.deepEqual(flip('keyboard_all'),['keyboard_all','fans']);
assert.deepEqual(flip('chassis_all'),['keyboard_all','chassis_all']);
assert.deepEqual(flip('all'),['all']);
console.log('PASS 游戏与触发选择范围互斥，取消最后一项不会切换到全机');
