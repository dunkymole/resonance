'use strict';
const assert=require('assert');
const {cycle,phaseAt,parseHR,plan,analyze,compare}=require('../App/core');
assert.deepStrictEqual(parseHR([0x1f,44,1,0,0,0,4,128,3]),{bpm:300,contact:true,rr:[1024,896]});
assert.deepStrictEqual(parseHR([0,50]).rr,[]);
assert.throws(()=>parseHR([16,60,7]));
assert.strictEqual(cycle([2.1,0,3.2,0]).length,42400);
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
const exportFixture=JSON.parse(JSON.stringify({schema:1,stages:[{rawPackets:packets,analysis:a}]}));
assert.deepStrictEqual(exportFixture.stages[0].rawPackets,packets);
console.log('Passed timing, RR flags and batching, dropouts, quality gates, comparisons and JSON round-trip');
