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
assert.equal(point.displayHrv,complete.hrv);assert.equal(point.hrvState,'ready');
assert.equal(point.hrSegment,complete.hrSegment);assert.equal(point.hrvSegment,complete.hrvSegment);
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
// At 40 bpm, one-second notifications can legitimately carry no intervals.
// Alternate 1400 and 1600 ticks (RMSSD exactly 195.3125 ms).
const slow=createPracticeTrace();
let nextBeat=1400/1024,raw=1400,lastEstimate=null,segment=null;
for(let now=1;now<=90;now++){
  const intervals=[];
  while(nextBeat<=now){
    intervals.push(raw);
    raw=raw===1400?1600:1400;
    nextBeat+=raw/1024;
  }
  point=practiceTracePacket(slow,now,{bpm:40,rr:intervals});
  if(point.hrv!==null){
    assert(intervals.length>0);
    assert.equal(point.hrv,195.3125);
    lastEstimate=point.hrv;
    segment=point.hrvSegment;
  }else if(!intervals.length && lastEstimate!==null){
    assert.equal(point.displayHrv,lastEstimate);
    assert.equal(point.hrvState,'ready');
    assert.equal(point.hrvSegment,segment);
  }
}
assert.equal(lastEstimate,195.3125);
// A continuous HR stream without intervals eventually clears the readout.
for(let now=91;now<=97;now++)point=practiceTracePacket(slow,now,{bpm:41,rr:[]});
assert.equal(point.hr,41);assert.equal(point.displayHrv,null);
assert.equal(point.hrvState,'waiting');assert.notEqual(point.hrvSegment,segment);
point=practiceTracePacket(slow,99,{bpm:41,rr:[1400]});
assert.equal(point.hrv,null);assert.equal(point.hrvState,'warming');assert.equal(point.progressSeconds,1);
console.log('Passed rolling RMSSD, batched RR, signal loss, outlier, and pause checks');
