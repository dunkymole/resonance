'use strict';
const assert=require('assert');
const {cycle,ambience,guidanceRecordings,audioHz,breathPosition,phaseAt,parseHR,plan,analyze,compare}=require('../App/core');
assert.deepStrictEqual(parseHR([0x1f,44,1,0,0,0,4,128,3]),{bpm:300,contact:true,rr:[1024,896]});
assert.deepStrictEqual(parseHR([0,50]).rr,[]);
assert.throws(()=>parseHR([16,60,7]));
const voices=['keys','bells','shorewash','rainstick'];
assert.throws(()=>cycle([1,0,1,0],'flute'),/Unknown guidance tone/);
for(const voice of voices){
 const samples=cycle([2.1,0,3.2,0],voice);
 assert.strictEqual(samples.length,5.3*audioHz);
 assert(samples.every(n=>Math.abs(n)<16000));
 for(const pattern of [[.5,.1,.5,.1],[4,0,6,0],[5,0,7,0],[15,10,15,10],[4,0,6,.1],[30/6.5,0,30/6.5,0]]){
   const pcm=cycle(pattern,voice);
   const at=i=>pcm[(i+pcm.length)%pcm.length];
   const rms=(start,count)=>{
     let power=0;
     for(let i=0;i<count;i++)power+=at(start+i)**2;
     return Math.sqrt(power/count);
   };
   let total=0,start=0;
   for(const seconds of pattern.filter(Boolean)){
     total+=seconds;
     const end=Math.round(total*audioHz), body=rms(start,end-start);
     const edge=Math.round(audioHz*.025), tail=Math.min(end-start,Math.round(audioHz*.5));
     assert(body>50,'audible '+voice);
     if(voice==='bells'){
       const quiet=start+Math.ceil((end-start)*.7);
       if(seconds>=4){
         // Long breaths retain the recorded dynamics well into the sustain.
         const ratio=start===0?4/3:start===Math.round((pattern[0]+pattern[1])*audioHz)?1:3/4;
         const source=ambience('bells');
         for(let i=audioHz;i<1.7*audioHz;i+=71){
           const pos=i*ratio,j=Math.floor(pos);
           const raw=source[j]+(pos-j)*(source[j+1]-source[j]);
           assert.equal(at(start+i),Math.round(.8*raw),'natural bell sustain');
         }
       }
       assert.equal(rms(quiet,end-quiet),0,'bell leaves quiet before the next phase');
       assert(rms(start,Math.min(end-start,Math.round(.2*audioHz)))>50,'bell sounds at phase onset');
     }else for(const level of [rms(end-edge,edge),rms(end,edge),rms(end-tail,tail)]){
       assert(level>Math.max(40,.075*body),'audible across the phase change: '+voice);
     }
     // Compare the single splice to neighbouring slopes in that very sound:
     // a channel opening/closing abruptly creates a lone step at the seam.
     let slopes=0;
     for(let i=-edge;i<edge;i++)if(i!==0)slopes+=(at(end+i)-at(end+i-1))**2;
     const typical=Math.sqrt(slopes/(2*edge-1));
     assert(Math.abs(at(end)-at(end-1))<5*typical+2,'continuous waveform: '+voice);
     start=end;
   }
   assert.equal(pcm.length,Math.round(total*audioHz));
 }
}
// A real tilt keeps its bead transients at their original pitch on short and
// long phases alike. The first grain is always the untouched source motion,
// apart from the cue's filter and level envelope.
const rainSource=ambience('rainstick');
for(const seconds of [.5,4,15]){
 // The preceding brief hold has finished releasing before this observation.
 const tilt=cycle([seconds,0,1,.1],'rainstick');
 let dot=0,rawPower=0,renderedPower=0;
 for(let i=Math.round(.045*audioHz);i<Math.round(.14*audioHz);i++){
   dot+=rainSource[i]*tilt[i];rawPower+=rainSource[i]**2;renderedPower+=tilt[i]**2;
 }
 assert(dot/Math.sqrt(rawPower*renderedPower)>.6,'rainstick preserves the recorded onset at '+seconds+'s');
}
const rainstick=cycle([4,0,4,0],'rainstick');
function grainWindow(start,end){
 let power=0,change=0;
 for(let i=Math.round(start*audioHz);i<Math.round(end*audioHz);i++){
   power+=rainstick[i]**2;
   change+=(rainstick[i]-rainstick[i-1])**2;
 }
 return {rms:Math.sqrt(power/((end-start)*audioHz)),brightness:change/power};
}
// Compare the two tilts at corresponding times so that variation in the
// real recording cannot be mistaken for a change in cue direction.
// The outgoing beads overlap at onset. Sample from the handoff through the
// tail to check that the darker tilt stays recognisable at a similar level.
for(const start of [.15,.5,1.5,2.5,3.4]){
 const inhale=grainWindow(start,start+.15),exhale=grainWindow(4+start,4+start+.15);
 assert(inhale.brightness>1.2*exhale.brightness,'rainstick phase colour at '+start+'s');
 assert(exhale.rms>inhale.rms*.65 && exhale.rms<inhale.rms*1.5,'rainstick phase level at '+start+'s');
}
// Direction should remain audible without a background or a visual timer.
const surf=cycle([4,0,6,0],'shorewash');
function shoreLevel(start,end){
 let power=0;
 const first=Math.round(start*audioHz),last=Math.round(end*audioHz);
 for(let i=first;i<last;i++)power+=surf[i]**2;
 return Math.sqrt(power/(last-first));
}
assert(shoreLevel(3,4)>shoreLevel(.7,1.7)*1.15,'incoming wash builds during inhale');
assert(shoreLevel(4,5)>shoreLevel(9,10)*1.15,'outgoing wash recedes during exhale');
// Isolate the additive pad to verify that the underlying field recording is untouched.
const ocean=ambience('ocean');
function isolatedPad(pattern){
 const source=ocean.slice();
 try{ocean.fill(0);return cycle(pattern,'shorewash');}finally{ocean.set(source);}
}
assert.deepEqual(guidanceRecordings('shorewash'),['ocean']);
const shorePad=isolatedPad([4,0,6,0]);
for(let i=Math.round(.28*audioHz);i<surf.length;i++){
 assert.equal(surf[i]-shorePad[i],ocean[14.75*audioHz+i],'shore recording diverged at sample '+i);
}
function pitchPower(pcm,onset,pitch){
 let real=0,imag=0;
 for(let i=0;i<960;i++){
   const sample=pcm[Math.round(onset*audioHz)+i]*Math.sin(Math.PI*i/960)**2;
   real+=sample*Math.cos(2*Math.PI*pitch*i/audioHz);
   imag+=sample*Math.sin(2*Math.PI*pitch*i/audioHz);
 }
 return real*real+imag*imag;
}
for(const duration of [.5,4]){
 const mix=cycle([duration,0,6,0],'shorewash');
 for(const [onset,high] of [[duration*.50,true],[duration*.78,true],[duration+1,false],[duration+4,false]]){
   const lower=pitchPower(mix,onset,130.81),upper=pitchPower(mix,onset,174.61);
   assert(high?upper>4*lower:lower>4*upper,'sustained shore cue pitch at '+onset);
 }
}
// The incoming note swells gradually from quiet through the outgoing pitch.
for(const [onset,pitch] of [[0,174.61],[4,130.81]]){
 assert(pitchPower(shorePad,onset+.2,pitch)*15<pitchPower(shorePad,onset+1.25,pitch));
 assert(pitchPower(shorePad,onset+.65,pitch)*1.4<pitchPower(shorePad,onset+1.25,pitch));
}
// The C4 shared by both voicings retains its level through the transition.
for(const t of [.03,.45,.8,3,4.03,4.45,4.8,9.8]){
 const ratio=pitchPower(shorePad,t,261.626)/pitchPower(shorePad,2,261.626);
 assert(ratio>.7 && ratio<1.3,'common tone level across the seam');
}
assert(Math.abs(shorePad[0]-shorePad[shorePad.length-1])<140);
// At the longest setting the exhale uses the earlier breaker to leave room
// for a full 15-second retreat. Adding holds must never restart its wave.
const longShore=cycle([15,10,15,10],'shorewash');
const longPad=isolatedPad([15,10,15,10]);
assert(longPad.slice(17*audioHz,24*audioHz).every(value=>value===0));
for(let i=audioHz;i<15*audioHz;i++){
 assert.equal(longShore[25*audioHz+i]-longPad[25*audioHz+i],ocean[Math.round(13.95*audioHz)+i]);
}
for(const kind of ['stream','rain','forest','ocean']){
 const bed=ambience(kind);assert(bed.length>=20*audioHz);
 assert(Math.abs(bed[0]-bed[bed.length-1])<2500,'loop boundary');
 assert(bed.some(n=>Math.abs(n)>500));assert(bed.every(n=>Math.abs(n)<16000));
}
const pos=breathPosition([2,1,3,0],2.5);
const solos=voices.map(v=>cycle([3,0,3,0],v));
for(let i=0;i<solos.length;i++)for(let j=0;j<i;j++){
 let dot=0,a=0,b=0;
 for(let k=0;k<solos[i].length;k++){dot+=solos[i][k]*solos[j][k];a+=solos[i][k]**2;b+=solos[j][k]**2;}
 assert(Math.abs(dot/Math.sqrt(a*b))<.15,'solo instruments should have distinct waveforms');
}
assert.equal(pos.name,'Hold in');assert.equal(pos.next,'Exhale');assert.equal(pos.left,.5);
assert.equal(pos.cycleProgress,2.5/6);assert.equal(pos.phaseProgress,.5);
assert.strictEqual(phaseAt([2,0,3,0],2),'Exhale');
assert.strictEqual(phaseAt([2,1,3,1],6.5),'Hold out');
assert.strictEqual(plan().reduce((s,p)=>s+p.seconds,0),1260);
// Development fixture only. Synthetic beats have no production entry point.
let packets=[], t=0;
while(t<120) {
 const ticks=Math.round(1024*60/(65+5*Math.cos(2*Math.PI*0.1*t)));
 t+=ticks/1024;
 if(t<=120) packets.push({t,rr:[ticks],contact:true});
}
const raw=JSON.stringify(packets);
const a=analyze(packets,120,6);
assert(a.eligible && a.amplitude>8 && a.amplitude<12 && a.concentration>0.65);
assert(!analyze(packets.filter(p=>p.t<30||p.t>45),120,6).eligible);
assert(!analyze([],120,6).eligible);
assert.strictEqual(JSON.stringify(packets),raw);
const trial=(rate,amp,concentration)=>({rate,analysis:{eligible:true,amplitude:amp,concentration,coverage:0.99},outcome:'completed'});
const rec={started:'2026-01-01T10:00:00Z',ratings:{6:4,5:4},stages:[trial(6,10,0.8),trial(5,7,0.6)]};
assert(!compare([rec,rec]).rate);
assert.deepStrictEqual(compare([rec]).retest,[5,6]);
assert.strictEqual(plan([5,6]).reduce((total,s)=>total+s.seconds,0),540);
assert.strictEqual(compare([rec,{...rec,started:'2026-01-02T10:00:00Z'}]).rate,6);
assert(!compare([{...rec,ratings:{}}]).rate);
const blank={...rec,ratings:{}};
const other={...blank,localDay:'2026-01-02'};
assert.strictEqual(compare([blank,other]).rate,null);
assert.strictEqual(compare([blank,other],true).rate,6);
const mixed=compare([blank,{...other,stages:[trial(6,10,0.5),trial(5,9.5,0.8)]}],true);
assert.strictEqual(mixed.rate,null);
assert.strictEqual(mixed.leader,6);
assert.strictEqual(compare([blank],true).leader,null);
assert.deepStrictEqual(mixed.choices,[6,5]);
assert(mixed.text.includes('largest heart-rate swing both days'));
assert.deepStrictEqual(compare([blank,{...other,ratings:{6:1}}],true).choices,[5]);
assert.deepStrictEqual(compare([blank,{...other,stages:[trial(6,10,0.8),{rate:5,analysis:{eligible:false}}]}],true).choices,[6]);
const storedFixture=JSON.parse(JSON.stringify({schema:1,stages:[{rawPackets:packets,analysis:a}]}));
assert.deepStrictEqual(storedFixture.stages[0].rawPackets,packets);
console.log('Passed timing, RR flags and batching, dropouts, quality gates, comparisons and JSON round-trip');
