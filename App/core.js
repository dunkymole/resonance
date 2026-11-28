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
// Mono 12 kHz PCM. Hosts supply the selected field recording and instrument.
const soundSamples=new Map([['off',[0]]]);
function installSound(kind,samples){soundSamples.set(kind,samples);}
function ambience(kind){
  if(!soundSamples.has(kind) && typeof module!=='undefined'){
    const data=require('fs').readFileSync(require('path').join(__dirname,'Sounds',kind+'.pcm'));
    installSound(kind,new Int16Array(data.buffer,data.byteOffset,data.length/2));
  }
  if(!soundSamples.has(kind))throw Error('Missing sound: '+kind);
  return soundSamples.get(kind);
}
const instruments={
  handpan:{base:220,notes:[146.83,174.61,220,293.66],onsets:[0,.19,.43,.65],weights:[1,.68,.84,.78],attack:.035,release:1.2,gain:.78},
  keys:{base:261.63,notes:[196,246.94,293.66],spacing:.35,attack:.018,release:.4,gain:.75},
  bells:{base:392,notes:[392,523.25],spacing:.9,attack:.045,release:.8,gain:.8}
};
// Smoothstep reaches both ends with zero slope. Apply it to the instrument
// amplitude, never the background: the water continues through each breath.
function smoothGain(x){
  if(x>=1)return 1;
  if(x<=0)return 0;
  return x*x*(3-2*x);
}
function pcmAt(sample,pos){
  const index=Math.floor(pos);
  return sample[index]+(pos-index)*(sample[index+1]-sample[index]);
}
function strike(sample,note,settings,start,length,attack,release){
  const ratio=note/settings.base;
  // Extend only the resonant body of a note when it would run out before
  // its successor. Keep its recorded attack and final decay intact.
  const join=Math.floor(sample.length*.38), period=Math.floor(sample.length*.19);
  const blend=Math.floor(period*.28), extra=Math.max(0,length*ratio-sample.length);
  const repeats=Math.ceil(extra/period);
  return i=>{
    const age=i-start;
    if(age<0)return 0;
    const raw=age*ratio;
    let pos=raw;
    if(repeats && raw>=join)pos-=Math.min(repeats,1+Math.floor((raw-join)/period))*period;
    if(pos>=sample.length-1)return 0;
    let value=pcmAt(sample,pos);
    if(repeats && raw<join+(repeats-1)*period && pos>=join-blend){
      const mix=smoothGain((pos-join+blend)/blend);
      value+=(pcmAt(sample,pos-period)-value)*mix;
    }
    const tail=(sample.length-1-pos)/ratio;
    return value*smoothGain(age/attack)*smoothGain(tail/release);
  };
}
// A tipped rainstick makes many brief impacts. Each excites the hollow
// body and a shorter, brighter rattle; impact density thins as it empties.
function rainstick(phase,count,result){
  const inhale=phase.name==='Inhale', hold=phase.name.startsWith('Hold');
  let seed=inhale?3919:hold?5723:2917;
  function random(){
    seed=(Math.imul(1664525,seed)+1013904223)>>>0;
    return seed/4294967296;
  }
  const taps=new Float64Array(count);
  for(let i=0;i<count;){
    const x=i/count, direction=hold?.46:inhale?x:1-x;
    const frequency=(700+1650*direction)*(.63+.72*random());
    const strength=(hold?.65:1)*(.35+random()*.65);
    const angle=2*Math.PI*frequency/audioHz;
    // Small grains have a noisy attack and a quickly damped wooden ring.
    const damping=.895+.061*random(), end=Math.min(count,i+130);
    let amp=strength;
    for(let j=i;j<end;j++){
      const n=j-i;
      taps[j]+=amp*(Math.sin(n*angle)+.47*Math.sin(n*angle*.57)+.42*(2*random()-1));
      amp*=damping;
    }
    const rate=(hold?300:850)*(.17+.83*(1-x));
    i+=Math.max(1,Math.round(-Math.log(1-random())*audioHz/rate));
  }
  const attack=Math.max(1,Math.min(count*.16,.12*audioHz));
  const release=Math.max(1,Math.min(count*.45,1.65*audioHz));
  for(let i=0;i<count;i++){
    const envelope=smoothGain(i/attack)*smoothGain((count-1-i)/release)*(1-.53*i/count);
    result.push(Math.round(3300*Math.tanh(taps[i]*.8)*envelope)||0);
  }
}
function cycle(pattern,voice='bells'){
  const settings=instruments[voice];
  if(!settings && voice!=='rainstick')throw Error('Unknown guidance tone: '+voice);
  const sample=settings?ambience(voice):null, result=[];
  let endTime=0;
  for(const phase of phases(pattern)){
    endTime+=phase.seconds;
    const count=Math.round(endTime*audioHz)-result.length;
    if(voice==='rainstick'){rainstick(phase,count,result);continue;}
    const notes=phase.name==='Inhale'?settings.notes:phase.name==='Exhale'?settings.notes.slice().reverse():[settings.base];
    const spacing=settings.onsets?0:Math.min(phase.seconds/(notes.length+.5),
      Math.max(settings.spacing,phase.seconds*.52/Math.max(1,notes.length-1)));
    const attack=Math.min(settings.attack,phase.seconds/12)*audioHz;
    const release=Math.min(settings.release,phase.seconds*.38)*audioHz;
    const strikes=notes.map((note,k)=>{
      const start=settings.onsets?Math.round(settings.onsets[k]*count):Math.round(k*spacing*audioHz);
      const next=settings.onsets?settings.onsets[k+1]*count:start+spacing*audioHz;
      const length=k===notes.length-1?count-start:Math.min(count-start,next-start+.4*audioHz);
      if(settings.weights){
        // Let adjacent handpan strikes share a short ringing tail. The final
        // strike keeps its resonance under the release right to the boundary.
        const overlap=Math.min(.72*audioHz,count*.14);
        const end=k===notes.length-1?count:Math.min(count,next+overlap);
        const render=strike(sample,note,settings,start,end-start+release,attack,release);
        return i=>settings.weights[k]*render(i)*(end===count?1:smoothGain((end-i)/overlap));
      }
      return strike(sample,note,settings,start,length,attack,release);
    });
    for(let i=0;i<count;i++){
      let value=0;
      for(const render of strikes)value+=render(i);
      const gain=settings.gain*smoothGain((count-1-i)/release);
      result.push(Math.round(value*gain)||0);
    }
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
