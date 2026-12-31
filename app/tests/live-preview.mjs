import assert from 'node:assert/strict';
import vm from 'node:vm';
import fs from 'node:fs';
const src=fs.readFileSync(new URL('../studio_ui.html',import.meta.url),'utf8');
const part=(a,b)=>src.slice(src.indexOf('function '+a+'('),src.indexOf('function '+b+'('));
const ctx={keyNodes:[{lightId:43,nx:0},{lightId:99,zone:'power'}]};
vm.runInNewContext(part('normHex','hexToHue')+part('effectColor','waveStops'),ctx);
const f={keys:{43:'#0000FF'},touchpad:'#112233'};
const rb={active:true,zones:{rear:true,fans:true,alienhead:true},chassisPreview:{at:1000,ms:1000,groups:[{Leds:[14,29,28,35],Colors:['FF0000','00FF00']}]}};
const preview=t=>ctx.playbackFrame({rainbow:rb},f,t);
assert.equal(preview(1000).rear_bar,'#FF0000');
assert.equal(preview(1500).fans,'#808000');
assert.equal(preview(2000).head,'#00FF00');
assert.equal(preview(3000).rear_bar,'#FF0000');
assert.equal(preview(2000).touchpad,f.touchpad);
assert.equal(preview(2000).keys[43],f.keys[43]);
rb.zones.keyboard=true;
rb.keyboardAt=1000;
assert.notEqual(preview(1000).keys[43],preview(2000).keys[43]);
assert.equal(f.keys[43],'#0000FF');
const nativePreview={builtin:{effect:'breath',at:1000,color:'#12AB45'}};
assert.equal(ctx.playbackFrame({nativePreview},f,2500).keys[43],'#12AB45');
assert.equal(ctx.playbackFrame({},f,2500),f);
const palette=Array.from({length:18},(_,i)=>i%6<3?'#FF0000':'#0000FF');
const film=ctx.playbackFrame({mode:'ambilight',modeInfo:{palette}},f,0);
for(const id of [0,29,31])assert.equal(film.waveLeds[id],'#FF0000');
for(const id of [26,30,40])assert.equal(film.waveLeds[id],'#0000FF');
const bodyLeds={0:'#FC0000',5:'#E5FF00',31:'#009AFF',40:'#CD00FF'};
const sound=ctx.playbackFrame({mode:'music',modeInfo:{bodyLeds,links:{body:true}}},f,0);
assert.equal(sound.waveLeds,bodyLeds);
assert.equal(sound.keys,f.keys);
assert.equal(ctx.playbackFrame({mode:'music',modeInfo:{bodyLeds,links:{body:false}}},f,0),f);
for(const effect of ['rainbow','spectrum']){
  for(let ms=0;ms<3000;ms+=37){
    const channels=ctx.hexToRgb(ctx.effectColor({effect,at:0},.5,ms));
    assert.equal(Math.min(...channels),0);
    assert.equal(Math.max(...channels),255);
  }
}
vm.runInNewContext(part('previewInterval','followLights').replace(/async\s*$/,''),ctx);
assert.ok(ctx.previewInterval({gpu:{util:29}})>ctx.previewInterval({gpu:{util:5}}));
assert.equal(ctx.previewInterval({}),ctx.previewInterval({gpu:{util:0}}));
console.log('PASS live preview + cinema + saturated wave + last chassis frame + GPU backoff');
