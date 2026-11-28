// Shared by JavaScriptCore on iPhone and Node's development tests.
'use strict';
function phases(pattern) {
  return ['Inhale','Hold in','Exhale','Hold out'].map((name,i) => ({
    name, seconds: pattern[i]
  })).filter(p => p.seconds > 0);
}
function phaseAt(pattern, seconds) {
  const parts = phases(pattern);
  let t = seconds % parts.reduce((n,p) => n+p.seconds,0);
  for (const p of parts) {
    if (t < p.seconds) return p.name;
    t -= p.seconds;
  }
  return parts[0].name;
}
// Mono unsigned 8-bit PCM. Hold cues are steady, inhale rises and exhale falls.
function cycle(pattern) {
  const bytes = [];
  for (const p of phases(pattern)) {
    const count = Math.round(p.seconds*8000);
    let angle = 0;
    for (let i=0;i<count;i++) {
      const x=i/count, f=p.name==='Inhale'?240+130*x:p.name==='Exhale'?330-150*x:195;
      angle += 2*Math.PI*f/8000;
      const envelope=Math.min(1,i/240,(count-1-i)/240);
      bytes.push(Math.round(128+32*envelope*Math.sin(angle)));
    }
  }
  return bytes;
}
function parseHR(bytes) {
  if (bytes.length<2) throw Error('Short heart-rate notification');
  const flags=bytes[0], wide=flags&1;
  let index=wide?3:2;
  if (flags&8) index+=2;
  if (bytes.length<index || ((flags&16) && (bytes.length===index || (bytes.length-index)%2)))
    throw Error('Incomplete heart-rate notification');
  const rr=[];
  if (flags&16) for (;index<bytes.length;index+=2) rr.push(bytes[index]+256*bytes[index+1]);
  return {bpm:bytes[1]+(wide?256*bytes[2]:0),contact:flags&4?!!(flags&2):null,rr};
}
function plan(rates=[6.5,6,5.5,5,4.5]) {
  const stages=[{name:'Settle',seconds:60},{name:'Baseline',seconds:120}];
  rates.forEach((rate,i)=>{
    if(i) stages.push({name:'Rest',seconds:120});
    stages.push({name:'Trial',seconds:120,rate,pattern:[30/rate,0,30/rate,0]});
  });
  return stages;
}
// Packet times are monotonic notification arrival times relative to stage start.
// Reconstruct within-packet offsets backwards. Never bridge an absent packet.
function analyze(packets, seconds, rate) {
  const clean=[], excluded=[], recent=[];
  let prior=null, gaps=0, covered=0;
  for(const packet of packets) {
    let t=packet.t;
    const observations=[];
    for(const ticks of [...packet.rr].reverse()) {
      const duration=ticks/1024;
      observations.unshift({t, duration, ticks});
      t-=duration;
    }
    for(const obs of observations) {
      const reason=packet.contact===false?'contact lost':obs.duration<0.3||obs.duration>2.5?'interval range':
        obs.t-obs.duration < -0.002 || obs.t>seconds?'stage boundary':
        recent.length>=5 && Math.abs(obs.duration/[...recent].sort((a,b)=>a-b)[Math.floor(recent.length/2)]-1)>0.35?'local interval outlier':null;
      if (packet.contact!==false && obs.duration>=0.3 && obs.duration<=2.5) {
        recent.push(obs.duration);
        if(recent.length>7) recent.shift();
      }
      if(reason) excluded.push({...obs,reason});
      else {clean.push(obs); covered+=obs.duration;}
    }
    if(prior!==null && packet.t-prior>3) gaps++;
    prior=packet.t;
  }
  const coverage=Math.min(1,covered/seconds);
  const quality={clean,excluded,gaps,coverage};
  if(!rate || clean.length<40 || coverage<0.85 || gaps || excluded.length>0.1*(clean.length+excluded.length))
    return {...quality,eligible:false};
  // Floating-mean least squares on irregular beat times, in bpm.
  const y=clean.map(b=>60/b.duration), mean=a=>a.reduce((s,v)=>s+v,0)/a.length;
  const ym=mean(y), variance=mean(y.map(v=>(v-ym)**2));
  function fit(f) {
    const c=clean.map(b=>Math.cos(2*Math.PI*f*b.t)), s=clean.map(b=>Math.sin(2*Math.PI*f*b.t));
    const cm=mean(c),sm=mean(s);
    let cc=0,ss=0,cs=0,cy=0,sy=0;
    for(let i=0;i<c.length;i++){
      const a=c[i]-cm,b=s[i]-sm,d=y[i]-ym;
      cc+=a*a;ss+=b*b;cs+=a*b;cy+=a*d;sy+=b*d;
    }
    const det=cc*ss-cs*cs;
    if(det<=1e-8) return {amplitude:0,power:0};
    const a=(cy*ss-sy*cs)/det,b=(sy*cc-cy*cs)/det;
    return {amplitude:2*Math.hypot(a,b),power:Math.max(0,(a*cy+b*sy)/c.length)};
  }
  let target=0,total=0;
  for(let i=0;i<=104;i++) {
    const f=0.04+0.0025*i,p=fit(f).power;
    total+=p;
    if(Math.abs(f-rate/60)<=1/seconds) target+=p;
  }
  return {...quality,eligible:variance>1e-8 && total>0,amplitude:fit(rate/60).amplitude,concentration:total?target/total:0};
}
function retest(history) {
  const latest=history.find(s=>s.stages.some(t=>t.rate));
  if(!latest) return [];
  const eligible=latest.stages.filter(s=>s.analysis && s.analysis.eligible && latest.ratings[String(s.rate)]>=3);
  if(eligible.length<2) return [];
  // Repeat the leaders on both measures, up to three candidates when they disagree.
  const amplitude=[...eligible].sort((a,b)=>b.analysis.amplitude-a.analysis.amplitude);
  const spectral=[...eligible].sort((a,b)=>b.analysis.concentration-a.analysis.concentration);
  const rates=new Set([amplitude[0].rate,spectral[0].rate,amplitude[1].rate]);
  return latest.stages.filter(s=>rates.has(s.rate)).map(s=>s.rate).reverse();
}
function compare(history) {
  const days=new Map(), lines=[];
  for(const session of history) {
    const trials=session.stages.filter(s=>s.rate);
    if(!trials.length) continue;
    const date=session.localDay || session.started.slice(0,10);
    const candidates=[];
    for(const s of trials) {
      const a=s.analysis || {}, comfort=session.ratings[String(s.rate)] || 0;
      const detail=a.eligible ? a.amplitude.toFixed(1)+' bpm swing, '+Math.round(a.concentration*100)+'% near target' : 'insufficient signal or incomplete trial';
      lines.push(date+' · '+s.rate+'/min · '+detail+' · '+Math.round((a.coverage||0)*100)+'% coverage · comfort '+(comfort?comfort+'/5':'unrated'));
      if(a.eligible && comfort>=3) candidates.push(s);
    }
    candidates.sort((x,y)=>y.analysis.amplitude-x.analysis.amplitude);
    const best=candidates[0];
    if(!days.has(date)) days.set(date,[]);
    const clear=candidates.length>=2 && candidates.slice(1).every(s=>
      best.analysis.amplitude>1.1*s.analysis.amplitude &&
      best.analysis.concentration>s.analysis.concentration+0.05);
    days.get(date).push(clear?best.rate:null);
  }
  const latest=[...days.keys()].sort().reverse().slice(0,2);
  const votes=latest.reduce((all,d)=>all.concat(days.get(d)),[]);
  const rate=latest.length===2 && votes[0] && votes.every(v=>v===votes[0])?votes[0]:null;
  const half=rate?(30/rate).toFixed(1):null;
  const summary=rate?'Try '+half+' seconds in, '+half+' seconds out. Tentative training pace among the comfortable rates compared.':
    'No clear training pace yet. Compare at least two comfortable rates on two different days.';
  return {rate,retest:retest(history),text:[summary,...lines].join('\n')};
}
if(typeof module!=='undefined') module.exports={cycle,phaseAt,parseHR,plan,analyze,compare};
