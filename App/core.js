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
  keys:{base:261.63,notes:[196,246.94,293.66],spacing:.35,attack:.018,release:.4,gain:.75}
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
// Keep the original attack, then sustain a section of the ringing sample.
// Align the loop to the instrument's pitch and blend its edges so the
// resonance is continuous, including on long breaths and holds.
function strike(sample,note,settings,attack){
  const ratio=note/settings.base;
  const join=Math.floor(sample.length*.36);
  const wavelength=audioHz/settings.base;
  const period=Math.round(sample.length*.16/wavelength)*wavelength;
  const blend=period*.28;
  return age=>{
    const raw=age*ratio;
    const pos=raw<join?raw:join-period+(raw-join)%period;
    let value=pcmAt(sample,pos);
    if(pos>join-blend){
      const mix=smoothGain((pos-join+blend)/blend);
      value+=(pcmAt(sample,pos-period)-value)*mix;
    }
    return value*smoothGain(age/attack);
  };
}
// Fit a recorded gesture to one breath phase while preserving the pitch of
// its small transients. Blend original-speed grains at nearby matching waves.
function fitRecording(sample,count){
  const output=new Float64Array(count);
  const grain=Math.min(sample.length,count,Math.round(.24*audioHz));
  const sourceLength=Math.min(sample.length,Math.max(grain,Math.round(count*3)));
  if(count===grain || count===sourceLength){
    for(let i=0;i<count;i++)output[i]=sample[i];
    return output;
  }
  const steps=Math.ceil((count-grain)/(grain*.75));
  let previousEnd=0;
  for(let step=0;step<=steps;step++){
    const fraction=step/steps, start=Math.round(fraction*(count-grain));
    const overlap=previousEnd-start, target=Math.round(fraction*(sourceLength-grain));
    let offset=target;
    if(step>0 && step<steps){
      let best=-Infinity;
      const min=Math.max(0,target-90),max=Math.min(sourceLength-grain,target+90);
      for(let candidate=min;candidate<=max;candidate+=3){
        let dot=0,power=1;
        for(let j=0;j<overlap;j+=8){
          const value=sample[candidate+j];
          dot+=value*output[start+j];power+=value*value;
        }
        const correlation=dot/Math.sqrt(power);
        if(correlation>best){best=correlation;offset=candidate;}
      }
    }
    for(let j=0;j<grain;j++){
      const value=sample[offset+j];
      const mix=j<overlap?smoothGain(j/overlap):1;
      output[start+j]+=(value-output[start+j])*mix;
    }
    previousEnd=start+grain;
  }
  return output;
}
function rainstick(sample,phase,count){
  const inhale=phase.name==='Inhale',hold=phase.name.startsWith('Hold');
  // Lower the whole recorded rattle by three semitones for exhale. Fit that
  // recording to the requested phase separately so pitch never dictates pace.
  let source=sample;
  if(!inhale && !hold){
    const speed=Math.pow(2,-3/12);
    source=new Float64Array(Math.floor((sample.length-1)/speed)+1);
    for(let i=0;i<source.length;i++){
      const position=i*speed,index=Math.floor(position),fraction=position-index;
      source[i]=sample[index]+fraction*(sample[Math.min(index+1,sample.length-1)]-sample[index]);
    }
  }
  const audio=fitRecording(source,count);
  const attack=Math.max(1,Math.min(count*.1,.012*audioHz));
  let filtered=0;
  for(let i=0;i<count;i++){
    const x=i/Math.max(1,count-1);
    // Keep the light, close bead rattle on inhale. Exhale sounds rounder
    // from its first impact and softens further as the beads settle.
    const brightness=hold?.66:inhale?.78+.18*x:.84-.08*x;
    filtered+=brightness*(audio[i]-filtered);
    // The shared phase handoff mixes the outgoing beads into the next tilt.
    // Leave the recorded decay intact here to avoid fading the tail twice.
    const gain=(hold?.72:inhale?1.15:1.48)*smoothGain(i/attack);
    audio[i]=Math.round(filtered*gain)||0;
  }
  return audio;
}
function guidanceRecording(voice){
  return voice==='shorewash'?'ocean':voice;
}
function guidanceRecordings(voice){
  return [guidanceRecording(voice)];
}
// Fmaj9 opens the inhale; the lower Cadd9 voicing settles the exhale.
// Each row is [nominal Hz, inhale level, exhale level]. C4 and E4 stay shared.
const shoreVoicing=[
  [130.813,0,340],[174.614,340,0],[195.998,0,240],[220,240,0],
  [261.626,190,190],[293.665,0,235],[329.628,125,125],[391.995,235,0]
];
function shoreWash(sample,parts){
  // Play up to the crest on inhale and continue through it on exhale. Pick
  // the earlier breaker for long exhalations so the retreat fits on tape.
  const exhale=parts.find(p=>p.name==='Exhale');
  const crest=Math.round((exhale && exhale.seconds>11 ? 13.95 : 18.75)*audioHz);
  const splice=Math.round(.28*audioHz);
  let end=0,elapsed=0;
  const clips=parts.map(phase=>{
    const start=end;
    elapsed+=phase.seconds;
    end=Math.round(elapsed*audioHz);
    const count=end-start,hold=phase.name.startsWith('Hold');
    const anchor=hold?24*audioHz:phase.name==='Inhale'?crest-count:crest;
    const source=Math.max(0,Math.min(anchor,sample.length-count-splice));
    const chord=hold?0:phase.name==='Inhale'?1:2;
    return {start,count,source,chord,level:hold?.65:1};
  });
  const output=new Array(end);
  for(const [index,clip] of clips.entries()){
    const previous=clips[(index+clips.length-1)%clips.length];
    const tail=previous.source+previous.count;
    // Most inhale/exhale joins already share a continuous piece of tape.
    // Only crossfade when jumping to a different passage or changing level.
    const blend=tail===clip.source && previous.level===clip.level?0:
      Math.min(splice,Math.floor(clip.count/2),Math.floor(previous.count/2));
    const fade=Math.max(1,Math.min(Math.round(1.2*audioHz),Math.floor(clip.count*.4),Math.floor(previous.count*.4)));
    for(let i=0;i<clip.count;i++){
      let value=sample[clip.source+i]*clip.level;
      if(i<blend){
        const outgoing=sample[tail+i]*previous.level;
        value=outgoing+(value-outgoing)*smoothGain(i/blend);
      }
      output[clip.start+i]=value;
    }
    // Each voice runs on the cycle clock. Fit a whole number of periods in
    // the loop so sustained common tones cross the wrap at the same phase.
    for(const voice of shoreVoicing){
      const from=previous.chord?voice[previous.chord]:0,to=clip.chord?voice[clip.chord]:0;
      if(!from && !to)continue;
      const step=2*Math.PI*Math.round(voice[0]*end/audioHz)/end;
      const length=to?clip.count:fade;
      for(let i=0;i<length;i++){
        const level=i>=fade?to:from+(to-from)*smoothGain(i/fade);
        output[clip.start+i]+=level*Math.sin((clip.start+i)*step);
      }
    }
  }
  return output.map(Math.round);
}
// One recorded strike marks each transition. Leave the rest of the phase
// clear so that the ring itself cannot suggest another change of breath.
function bellCycle(sample,parts){
  const output=new Array(Math.round(parts.reduce((sum,p)=>sum+p.seconds,0)*audioHz)).fill(0);
  let elapsed=0,start=0;
  for(const phase of parts){
    elapsed+=phase.seconds;
    const end=Math.round(elapsed*audioHz);
    const ratio=phase.name==='Inhale'?4/3:phase.name==='Exhale'?1:3/4;
    const length=Math.min(Math.round((end-start)*.7),
      Math.floor((sample.length-1)/ratio));
    // Let the recording supply the decay and changing overtones. Taper only
    // the end of the available ring, where the clip or phase cuts it short.
    const release=Math.max(2,Math.round(length*.32));
    for(let i=0;i<length;i++){
      const attack=smoothGain(i/Math.min(.012*audioHz,Math.max(1,length*.12)));
      const decay=smoothGain((length-1-i)/(release-1));
      output[start+i]=Math.round(.8*pcmAt(sample,i*ratio)*attack*decay);
    }
    start=end;
  }
  return output;
}
function cycle(pattern,voice='bells'){
  const settings=instruments[voice];
  if(!settings && voice!=='bells' && voice!=='rainstick' && voice!=='shorewash')throw Error('Unknown guidance tone: '+voice);
  const sample=ambience(guidanceRecording(voice)), parts=phases(pattern);
  if(voice==='bells')return bellCycle(sample,parts);
  if(voice==='shorewash')return shoreWash(sample,parts);
  const duration=parts.reduce((sum,p)=>sum+p.seconds,0);
  const mix=new Float64Array(Math.round(duration*audioHz));
  let elapsed=0,end=0;
  for(const [index,phase] of parts.entries()){
    const start=end;
    elapsed+=phase.seconds;
    end=Math.round(elapsed*audioHz);
    const count=end-start, nextPhase=parts[(index+1)%parts.length];
    // Carry the release into the following cue. Limit it for brief holds,
    // so an old cue never plays across two phase changes.
    const release=Math.max(1,Math.round(Math.min(settings?settings.release:.45,
      phase.seconds*.42,nextPhase.seconds*.50)*audioHz));
    if(!settings){
      const gesture=rainstick(sample,phase,count+release);
      for(let i=0;i<gesture.length;i++){
        const gain=i<count?1:smoothGain((count+release-1-i)/release);
        mix[(start+i)%mix.length]+=gesture[i]*gain;
      }
      continue;
    }
    const notes=phase.name==='Inhale'?settings.notes:phase.name==='Exhale'?settings.notes.slice().reverse():[settings.base];
    const spacing=Math.min(phase.seconds/(notes.length+.5),
      Math.max(settings.spacing||0,phase.seconds*.52/Math.max(1,notes.length-1)));
    const onsets=notes.map((_,k)=>Math.round(k*spacing*audioHz));
    for(const [k,note] of notes.entries()){
      const onset=onsets[k], last=k===notes.length-1;
      const body=(last?count:onsets[k+1])-onset;
      const tail=last?release:Math.min(release,Math.max(1,Math.round(body*.65)));
      const render=strike(sample,note,settings,Math.max(1,Math.min(settings.attack*audioHz,body/6)));
      const gain=settings.gain;
      for(let age=0;age<body+tail;age++){
        // A slight decay through the body leaves the ringing note audible
        // at the handoff; its final fade happens under the incoming attack.
        const decay=1-.25*smoothGain(age/body);
        const fade=age<body?1:smoothGain((body+tail-1-age)/tail);
        mix[(start+onset+age)%mix.length]+=gain*render(age)*decay*fade;
      }
    }
  }
  return Array.from(mix,Math.round);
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
// The iPhone review allows omitted ratings and the picker's explicit "Unrated" (0).
function usableTrial(session,trial,allowUnrated) {
  const score=session.ratings[String(trial.rate)];
  return trial.analysis && trial.analysis.eligible &&
    (score>=3 || (allowUnrated && (score==null || score===0)));
}
function retest(history,allowUnrated=false) {
  const latest=history.find(s=>s.stages.some(t=>t.rate));
  if(!latest) return [];
  const eligible=latest.stages.filter(s=>usableTrial(latest,s,allowUnrated));
  if(eligible.length<2) return [];
  // Repeat the leaders on both measures, up to three candidates when they disagree.
  const amplitude=[...eligible].sort((a,b)=>b.analysis.amplitude-a.analysis.amplitude);
  const spectral=[...eligible].sort((a,b)=>b.analysis.concentration-a.analysis.concentration);
  const rates=new Set([amplitude[0].rate,spectral[0].rate,amplitude[1].rate]);
  return latest.stages.filter(s=>rates.has(s.rate)).map(s=>s.rate).reverse();
}
function compare(history,allowUnrated=false) {
  const ranked=[];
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
      if(usableTrial(session,s,allowUnrated)) candidates.push(s);
    }
    candidates.sort((x,y)=>y.analysis.amplitude-x.analysis.amplitude);
    ranked.push(candidates);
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
  if(allowUnrated) {
    // Native review supplies at most one session per day, newest first.
    const choices=ranked.length ? ranked[0].map(s=>s.rate).filter(r=>
      ranked.every(day=>day.some(s=>s.rate===r))) : [];
    const leader=choices.find(r=>ranked.length===2 && ranked.every(day=>
      day.length>=2 && day[0].rate===r && day[0].analysis.amplitude>day[1].analysis.amplitude));
    const summary=rate ? 'Suggested pace · '+rate+'/min. Try '+half+' seconds in and '+half+' seconds out.' :
      !choices.length ? 'No pace qualified across the saved trials. Check signal quality and any low ratings in Trial details.' :
      ranked.length<2 ? 'Repeat on another day to check consistency.' :
      (leader ? leader+'/min had the largest heart-rate swing both days. ' : '')+
      'There was no clear winner across both measures on both days.';
    return {rate,choices,leader:leader || null,retest:retest(history,true),text:[summary,...lines].join('\n')};
  }
  const summary=rate?'Try '+half+' seconds in, '+half+' seconds out. Tentative training pace among the comfortable rates compared.':
    'No clear training pace yet. Compare at least two comfortable rates on two different days.';
  return {rate,retest:retest(history),text:[summary,...lines].join('\n')};
}
// Only the outer edges of a playback stage fade. Repeated breaths retain their tails.
function playbackGain(i,count){
  const attack=audioHz*.025,release=audioHz*.18;
  if(i>=attack && i<count-release)return 1;
  return smoothGain(i/attack)*smoothGain((count-1-i)/release);
}
if(typeof module!=='undefined') module.exports={guidanceRecording,guidanceRecordings,playbackGain,cycle,ambience,audioHz,breathPosition,phaseAt,parseHR,plan,analyze,compare};
