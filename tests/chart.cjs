'use strict';
const assert=require('assert').strict;
const {createPracticeTrace,practiceTracePacket,practiceTraceBreak}=require('../App/live.js');
const model=createPracticeTrace();
let t=0,point;
function packet(rr,extra={}){
  t+=rr.reduce((sum,x)=>sum+x/1024,0);
  return practiceTracePacket(model,t,{bpm:71,contact:true,rr,...extra});
}
// An alternating 0.875s / 1.125s RR sequence has RMSSD exactly 250ms.
for(let i=0;i<14;i++){
  point=packet([896,1152]);
  assert.equal(point.hr,71);
  assert.equal(point.hrv,null);
}
assert.equal(packet([896,1152]).hrv,250);
const complete=packet([896,1152]);
point=practiceTracePacket(model,++t,{bpm:72,contact:true,rr:[]});
assert.equal(point.hr,72);assert.equal(point.hrv,null);
assert.equal(point.hrSegment,complete.hrSegment);assert.notEqual(point.hrvSegment,complete.hrvSegment);
point=packet([900],{contact:false});
assert.equal(point.hr,null);assert.equal(point.hrv,null);
assert.notEqual(point.hrSegment,complete.hrSegment);
for(let i=0;i<30;i++)point=packet([1024]);
assert.equal(point.hrv,0);
const before=point;
point=packet([512]); // locally aberrant interval, within absolute range
assert.equal(point.hrv,null);assert.notEqual(point.hrvSegment,before.hrvSegment);
for(let i=0;i<30;i++)point=packet([1024]);
assert.equal(point.hrv,0);
point=packet([20]);assert.equal(point.hrv,null);
point=packet([],{parseError:true});assert.equal(point.hr,null);
t+=5;
const afterGap=packet([1024]);assert.notEqual(afterGap.hrSegment,point.hrSegment);
assert.equal(afterGap.hrv,null);
practiceTraceBreak(model,t);
for(let i=0;i<29;i++)assert.equal(packet([1024]).hrv,null);
assert.equal(packet([1024]).hrv,0);
console.log('Passed rolling RMSSD, batched RR, signal loss, outlier, and pause checks');
