// Shared by JavaScriptCore on iPhone and Node's development tests.
'use strict';
function phases(pattern) {
  return ['Inhale','Hold in','Exhale','Hold out'].map((name,i) => ({
    name, seconds: pattern[i]
  })).filter(p => p.seconds > 0);
}
function breathPosition(pattern, seconds) {
  const parts = phases(pattern);
  const total=parts.reduce((n,p)=>n+p.seconds,0);
  const elapsed=Math.max(0,seconds)%total;
  let boundary=0;
  for(let i=0;i<parts.length;i++){
    const p=parts[i]; boundary+=p.seconds;
    if(elapsed<boundary || i===parts.length-1)
      return {name:p.name,next:parts[(i+1)%parts.length].name,left:boundary-elapsed,
        phaseProgress:1-(boundary-elapsed)/p.seconds,cycleProgress:elapsed/total,
        boundaries:parts.map(p=>p.seconds/total)};
  }
}
function phaseAt(pattern,seconds){return breathPosition(pattern,seconds).name;}
const audioHz=12000;
// Each renderer owns its pitches, excitation and envelope. The common layer
// only clocks phases and fades boundaries; it produces no audible carrier.
function keysVoice(p) {
  const notes=p.name==='Inhale'?[164.81,220,277.18]:p.name==='Exhale'?[277.18,220,164.81]:[207.65];
  const spacing=Math.min(.32,p.seconds*.18);
  return t=>{
    let sum=0;
    notes.forEach((f,k)=>{
      const age=t-k*spacing;
      if(age<=0)return;
      const a=2*Math.PI*f*age;
      const body=.72*Math.sin(a)+.26*Math.sin(2.002*a)*Math.exp(-2.8*age)+.10*Math.sin(3.01*a)*Math.exp(-4*age);
      sum+=body*(1-Math.exp(-age/.026))*Math.exp(-age/.53);
    });
    return 5200*sum;
  };
}
function fluteVoice(p) {
  const up=p.name==='Inhale', hold=p.name.startsWith('Hold');
  let angle=0,noise=0,seed=7549;
  return t=>{
    const x=t/p.seconds, sweep=x*x*(3-2*x);
    const f=hold?392:(up?349.23:440)*Math.pow(440/349.23,up?sweep:-sweep);
    angle+=2*Math.PI*f*(1+.0025*Math.sin(2*Math.PI*4.6*t))/audioHz;
    seed=(Math.imul(seed,1664525)+1013904223)>>>0;
    noise=.62*noise+.38*(seed/2147483648-1);
    const air=.12*noise, bore=Math.sin(angle+.18*Math.sin(2*angle));
    const breath=Math.sin(Math.PI*x)**.65;
    return 3400*breath*(bore+air);
  };
}
function bellVoice(p) {
  const notes=p.name==='Inhale'?[392,523.25]:p.name==='Exhale'?[523.25,392]:[466.16];
  return t=>{
    let sum=0;
    notes.forEach((f,k)=>{
      const age=t-k*Math.min(1.18,p.seconds*.38);
      if(age<=0)return;
      const a=2*Math.PI*f*age;
      const resonance=.50*Math.sin(a)*Math.exp(-age/1.35)+.44*Math.sin(2.41*a)*Math.exp(-age/.61)+.16*Math.sin(3.74*a)*Math.exp(-age/.25);
      sum+=resonance*(1-Math.exp(-age/.022));
    });
    return 4800*sum;
  };
}
function cycle(pattern,voice='bells') {
  const instruments={keys:keysVoice,flute:fluteVoice,bells:bellVoice};
  const instrument=instruments[voice];
  if(!instrument)throw Error('Unknown guidance instrument');
  const samples=[];
  for(const p of phases(pattern)){
    const count=Math.round(p.seconds*audioHz), render=instrument(p);
    const release=audioHz*Math.min(.16,p.seconds/3);
    for(let i=0;i<count;i++)samples.push(Math.round(render(i/audioHz)*Math.min(1,(count-1-i)/release)));
  }
  return samples;
}
// Seeded procedural ambience has no recording or sample-pack dependencies.
function ambience(kind){
  if(kind==='off')return [0];
  const length=audioHz*17, overlap=audioHz, samples=new Float64Array(length+overlap);
  let seed=91243,low=0,mid=0,ripple=0,angle=0,drop=0,freq=450;
  const rand=()=>{seed=(Math.imul(1664525,seed)+1013904223)>>>0;return seed/4294967296;};
  for(let i=0;i<samples.length;i++){
    const t=i/audioHz, white=2*rand()-1;
    low+=.045*(white-low);mid+=.27*(white-mid);
    if(rand()<.0016){drop=.4+.6*rand();freq=310+650*rand();}
    angle+=2*Math.PI*freq*(1+.17*drop)/audioHz;drop*=.995;
    ripple=.95*ripple+.05*drop*Math.sin(angle);
    let v;
    if(kind==='stream')v=1.8*low+.75*mid+.46*ripple;
    else if(kind==='rain')v=(.47*white+.62*mid+.6*low)*(.82+.12*Math.sin(t*.85));
    else{
      const chirp=t%4.13, u=chirp%0.27;
      const bird=chirp<.81 && u<.17?Math.sin(Math.PI*u/.17)**2*Math.sin(2*Math.PI*(1250*u+1150*u*u)):0;
      v=1.2*low+.28*mid+.15*bird+.035*Math.sin(2*Math.PI*2200*t)*(1+Math.sin(29*t));
    }
    samples[i]=v*6200;
  }
  const result=new Array(length);
  for(let i=0;i<length;i++){
    const x=Math.min(1,i/overlap);
    result[i]=Math.round(i<overlap?samples[length+i]*(1-x)+samples[i]*x:samples[i]);
  }
  return result;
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
if(typeof module!=='undefined') module.exports={cycle,ambience,audioHz,breathPosition,phaseAt,parseHR,plan,analyze,compare};
