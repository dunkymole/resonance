'use strict';
const el = id => document.getElementById(id);
el('resonancePaceLink').addEventListener('click', event => {
  event.preventDefault();
  const explainer = el('resonance-breathing');
  explainer.open = true;
  const heading = explainer.querySelector('summary');
  heading.focus({preventScroll: true});
  heading.scrollIntoView({block: 'center'});
});
const fields = ['inhale','holdIn','exhale','holdOut','minutes'];
const supportsStrap=typeof navigator.bluetooth?.requestDevice==='function';
const player = new Audio();
const livePracticeChart=setupPracticeChart();
// Coordinate browser tabs so an older preview cannot sound underneath a new one.
const audioFocus = 'BroadcastChannel' in window ? new BroadcastChannel('resonance-audio-focus') : null;
if(audioFocus)audioFocus.onmessage=()=>{
  if(!run || player.paused)return;
  if(run.preview)finish('stopped');else{player.pause();message('Paused because Resonance started playing in another tab.');}
};
let mode='Practice', run=null, last=null, stageIndex=0, confirmed=null, repeatRates=[];
let audioURL=null, sensor=null, reading=null, calibrations=[];
const database = new Promise((resolve,reject)=>{
  const req=indexedDB.open('resonance-sessions',1);
  req.onupgradeneeded=()=>req.result.createObjectStore('sessions',{keyPath:'id'});
  req.onsuccess=()=>resolve(req.result);
  req.onerror=()=>reject(req.error);
});
function message(text){el('message').textContent=text;}
async function storeCalibration(record){
  if(record.mode!=='Calibration' || record.preview)return;
  try {
    const db=await database;
    const tx=db.transaction('sessions','readwrite');
    tx.objectStore('sessions').put(record);
    await new Promise((ok,fail)=>{tx.oncomplete=ok;tx.onerror=()=>fail(tx.error);tx.onabort=()=>fail(tx.error);});
    await loadCalibrations();
  } catch(e){message('Could not save this calibration on this device. '+e.message);}
}
async function loadCalibrations(){
  const db=await database;
  const records=await new Promise((ok,fail)=>{const req=db.transaction('sessions').objectStore('sessions').getAll();
    req.onsuccess=()=>ok(req.result);req.onerror=()=>fail(req.error);});
  calibrations=records.filter(s=>s.mode==='Calibration' && !s.preview).sort((a,b)=>b.started.localeCompare(a.started));
  renderPair();
}
function selectedCalibrations(){
  const pair=[], days=new Set();
  for(const record of calibrations){
    if(!record.stages.some(t=>t.rate && t.outcome==='completed') ||
       record.stages.some(t=>t.outcome==='active'||t.outcome==='pending'))continue;
    const day=record.localDay || record.started.slice(0,10);
    if(days.has(day))continue;
    days.add(day);pair.push(record);
    if(pair.length===2)break;
  }
  return pair;
}
function renderPair(){
  const pair=selectedCalibrations();
  const dates=pair.map(s=>s.localDay || s.started.slice(0,10));
  el('pairStatus').textContent=pair.length===0?'Your first completed calibration will appear here.':
    pair.length===1?'Calibration saved for '+dates[0]+'. Come back on another day to repeat it.':
    'Your latest calibrations from different days are ready to compare: '+dates.reverse().join(' and ')+'.';
  el('review').hidden=pair.length<2;el('review').disabled=!!run;
  confirmed=null;el('report').textContent='';el('savePace').hidden=true;
  repeatRates=retest(pair);el('repeat').hidden=!repeatRates.length;controls();
}
function announce(text){
  if('speechSynthesis' in window){speechSynthesis.cancel();speechSynthesis.speak(new SpeechSynthesisUtterance(text));}
}
function practiceGuide(){
  if(el('tone').value==='bells')return 'Breathe in on the higher bell and out on the lower bell. A deeper bell marks a hold.';
  if(el('tone').value==='shorewash')return 'Breathe in with the brighter chord and out with the deeper chord.';
  return el('tone').value==='rainstick'?'Breathe in as the beads grow brighter. Breathe out as they grow softer and lower.':'Breathe in as the tone rises. Breathe out as it falls.';
}
function modeView(next){
  if(next==='Calibration' && !run && !calibrationReady() &&
     !(mode==='Calibration' && subscription?.device.gatt.connected))next='Practice';
  mode=next;const cal=mode==='Calibration';
  if(cal)livePracticeChart.hide();
  el('guide').textContent=cal?'21 minutes to settle, record your baseline and compare five breathing rates.':practiceGuide();
  el('start').textContent='Start '+mode.toLowerCase();
  for(const id of ['practice','calibration'])el(id).setAttribute('aria-pressed',String(id===mode.toLowerCase()));
  el('phase').textContent='Ready';el('clock').textContent='';el('clockLabel').textContent='';
  message('');updatePatternSummary();controls();
}
function updatePatternSummary(){
  const [i,hi,e,ho]=fields.slice(0,4).map(id=>Number(el(id).value));
  const parts=[i+' s in',hi>0?hi+' s hold':'',e+' s out',ho>0?ho+' s hold':''];
  el('patternSummary').textContent=i>0&&e>0?parts.filter(Boolean).join(' · '):'';
}
function calibrationReady(now=performance.now()){
  return !!(subscription?.ready && subscription.device.gatt.connected &&
    subscription.lastRR!=null && now-subscription.lastRR<=6000);
}
let readinessState='';
function updateCalibrationReadiness(now=performance.now(),force=false){
  const ready=calibrationReady(now);
  const connected=!!subscription?.device.gatt.connected;
  const state=ready?'ready':connected?'waiting':'disconnected';
  if(!force && readinessState===state)return;
  readinessState=state;
  if(!connected && mode==='Calibration' && !run){modeView('Practice');return;}
  // Keep the selected calibration workflow stable through short signal gaps.
  el('modePicker').hidden=!(ready || mode==='Calibration');
  el('strapIntro').hidden=connected;
  if(mode!=='Calibration'||run)return;
  el('start').disabled=el('repeat').disabled=!ready;
  const text=ready?'Beat intervals received. Ready to calibrate.':'Waiting for beat intervals from your strap.';
  if(el('calReadiness').textContent!==text)el('calReadiness').textContent=text;
}
function controls(){
  const cal=mode==='Calibration',prep=cal&&!run,active=!!run&&!run.preview;
  const slot=el(prep?'calStrapSlot':'practiceStrapSlot');
  if(el('strapPanel').parentElement!==slot)slot.append(el('strapPanel'));
  el('practiceStrapSlot').hidden=prep;
  el('strapControls').hidden=!supportsStrap;
  el('strapPlatform').hidden=supportsStrap;
  el('practiceStrapSlot').parentElement.hidden=!supportsStrap&&active;
  el('calPrep').hidden=!prep;
  el('calibrationProgress').hidden=!prep;
  el('ratings').hidden=!cal||!!run?.preview;
  el('patternSummary').hidden=cal||!!run;
  el('soundSettings').hidden=active;
  el('practiceSettings').hidden=cal||active;
  el('clockLabel').hidden=!run;
  el('review').disabled=!!run;
  el('practiceDuration').hidden=!!run || cal;
  el('breathingTips').hidden=!!run;
  el('audition').hidden=el('audition').disabled=!!run;
  for(const id of ['tone','bed','level'])el(id).disabled=!!run&&!run.preview;
  for(const id of ['practice','calibration','start','repeat','savePace'])el(id).disabled=!!run;
  el('start').hidden=!!run;el('pause').hidden=el('stop').hidden=!run;
  el('stop').textContent=run && run.preview?'Stop preview':'Stop';
  el('settings').querySelector('fieldset').disabled=!!run || mode==='Calibration';
  el('skip').hidden=!run || !run.stages[stageIndex].rate;
  el('pause').textContent=player.paused?'Resume':'Pause';
  updateCalibrationReadiness(performance.now(),true);
}
function wave(stages){
  const samples=stages.reduce((sum,s)=>sum+Math.round(s.seconds*audioHz),0);
  const bytes=new Uint8Array(44+samples*2), h=new DataView(bytes.buffer);
  const tag=(i,t)=>bytes.set(new TextEncoder().encode(t),i);
  tag(0,'RIFF');h.setUint32(4,36+samples*2,true);tag(8,'WAVEfmt ');h.setUint32(16,16,true);
  h.setUint16(20,1,true);h.setUint16(22,1,true);h.setUint32(24,audioHz,true);h.setUint32(28,audioHz*2,true);
  h.setUint16(32,2,true);h.setUint16(34,16,true);tag(36,'data');h.setUint32(40,samples*2,true);
  const bed=ambience(run.sound.background),level=run.sound.level;
  let pos=0;
  for(const stage of stages){
    const pcm=stage.pattern?cycle(stage.pattern,run.sound.tone):[0];
    const count=Math.round(stage.seconds*audioHz);
    for(let i=0;i<count;i++,pos++){
      const gain=playbackGain(i,count);
      h.setInt16(44+2*pos,pcm[i%pcm.length]*gain+level*bed[pos%bed.length],true);
    }
  }
  return new Blob([bytes],{type:'audio/wav'});
}
function stageLabel(s){
  if(run.preview)return 'One-breath preview';
  if(run.mode==='Practice')return '';
  if(!s.rate)return s.name==='Settle'?'Settle in':s.name==='Rest'?'Rest between trials':'Normal-breathing baseline';
  const trials=run.stages.filter(stage=>stage.rate);
  return 'Trial '+(trials.indexOf(s)+1)+' of '+trials.length+' · '+s.rate+' breaths/min';
}
function ringPoint(turn,radius=105){
  const angle=turn*2*Math.PI;
  return [120+radius*Math.sin(angle),120-radius*Math.cos(angle)];
}
function phaseRing(pattern){
  const ring=el('phaseRing'),arcs=el('phaseArcs'),labels=el('phaseLabels');
  ring.hidden=!pattern;
  arcs.replaceChildren();labels.replaceChildren();
  if(!pattern)return;
  const parts=phases(pattern),total=parts.reduce((sum,p)=>sum+p.seconds,0);
  el('ringTitle').textContent='Clockwise breathing cycle. '+parts.map(p=>p.name+' '+Number(p.seconds.toFixed(1))+' seconds').join(', ')+'.';
  const svgNS='http://www.w3.org/2000/svg';
  let start=0;
  for(const p of parts){
    const span=p.seconds/total,end=start+span,mid=start+span/2;
    // Cap the space at either end so even a tenth-second hold has a visible arc.
    const gap=Math.min(.003,span*.15),from=start+gap,to=end-gap;
    const path=document.createElementNS(svgNS,'path');
    path.setAttribute('d','M '+ringPoint(from).join(' ')+' A 105 105 0 '+(to-from>.5?1:0)+' 1 '+ringPoint(to).join(' '));
    path.setAttribute('class','phase-arc');path.dataset.phase=p.name;arcs.append(path);
    if(span*2*Math.PI*90>=p.name.length*7+10){
      const [x,y]=ringPoint(mid,90),label=document.createElementNS(svgNS,'text');
      label.setAttribute('transform','translate('+x+' '+y+') rotate('+(mid*360+(mid>.25 && mid<=.75?180:0))+')');
      label.setAttribute('text-anchor','middle');label.setAttribute('dominant-baseline','central');
      label.textContent=p.name;labels.append(label);
    }
    start=end;
  }
}
function enter(){
  const s=run.stages[stageIndex];s.outcome='active';
  phaseRing(s.pattern);
  el('guide').textContent=stageLabel(s);
  el('clockLabel').textContent=run.preview?'Preview remaining':run.mode==='Calibration'?'Stage remaining':'Session remaining';
  if(run.mode==='Calibration' && !run.preview)announce(s.rate?'Trial. '+s.rate+' breaths per minute.':'Breathe normally. '+s.name+'.');
  controls();ratings();
}
function closeStage(outcome){
  const s=run.stages[stageIndex];s.outcome=outcome;
  s.elapsedSeconds=outcome==='completed'?s.seconds:Math.max(0,Math.min(s.seconds,player.currentTime-s.offset));
  if(s.rate){
    s.analysis=analyze(s.rawPackets,s.seconds,s.rate);
    if(outcome!=='completed'||s.interrupted||s.rawPackets.some(p=>p.parseError))s.analysis.eligible=false;
  }
}
function sync(){
  if(!run)return;
  while(stageIndex+1<run.stages.length && player.currentTime>=run.stages[stageIndex+1].offset){
    closeStage('completed');stageIndex++;enter();storeCalibration(run);
  }
}
function finish(outcome,restoreFocus=true){
  if(!run)return;
  livePracticeChart.finish(player.currentTime);
  sync();closeStage(outcome);const record=run;run=null;player.pause();
  record.stages=record.stages.slice(0,stageIndex+1);phaseRing(null);
  player.removeAttribute('src');player.load();URL.revokeObjectURL(audioURL);audioURL=null;
  if('speechSynthesis' in window)speechSynthesis.cancel();
  modeView(mode);el('disc').style.transform='';
  el('phase').textContent=(record.preview?'Preview':record.mode)+(outcome==='completed'?' complete':' stopped');
  ratings();if(record.mode==='Calibration' && !record.preview)storeCalibration(record);
  if(outcome==='completed' && record.mode==='Practice' && !record.preview)playPracticeEndCue();
  else clearPracticeEndCue();
  if(restoreFocus && record.preview)el('audition').focus();
}
const pendingSounds=new Map();
function loadSound(kind){
  if(soundSamples.has(kind))return;
  if(!pendingSounds.has(kind)){
    const request=fetch('App/Sounds/'+kind+'.pcm').then(response=>{
      if(!response.ok)throw Error('Could not load '+kind);
      return response.arrayBuffer();
    }).then(buffer=>installSound(kind,new Int16Array(buffer))).finally(()=>pendingSounds.delete(kind));
    pendingSounds.set(kind,request);
  }
  return pendingSounds.get(kind);
}
let startRequest=0;
async function start(rates,preview=false,focusPreview=preview){
  if(run || ((preview||mode==='Practice')&&!el('settings').reportValidity()))return;
  if(!preview && mode==='Calibration' && !calibrationReady()){updateCalibrationReadiness();return;}
  clearPracticeEndCue();
  if(!preview && mode==='Practice')preparePracticeEndCue();
  const request=++startRequest, selectedMode=mode, tone=el('tone').value, bed=el('bed').value;
  const recordings=[...new Set([...guidanceRecordings(tone),bed])];
  if(recordings.some(name=>!soundSamples.has(name))){
    try{await Promise.all(recordings.map(loadSound));}
    catch(e){if(request===startRequest){clearPracticeEndCue();message('Sound unavailable. Try again. '+e.message);}return;}
    if(request!==startRequest || mode!==selectedMode || tone!==el('tone').value || bed!==el('bed').value)return;
  }
  if(run || ((preview||mode==='Practice')&&!el('settings').reportValidity()))return;
  // Loading the sound can outlast the connection that enabled Start.
  if(!preview && mode==='Calibration' && !calibrationReady()){updateCalibrationReadiness();return;}
  const nums=fields.map(id=>Number(el(id).value)), now=new Date();
  const stages=preview?[{name:'Preview',pattern:nums.slice(0,4),seconds:nums.slice(0,4).reduce((a,b)=>a+b,0)}]:mode==='Calibration'?plan(rates):[{name:'Practice',pattern:nums.slice(0,4),seconds:nums[4]*60}];
  let offset=0;
  for(const s of stages){s.offset=offset;offset+=s.seconds;s.rawPackets=[];s.interrupted=false;s.outcome='pending';}
  const day=[now.getFullYear(),String(now.getMonth()+1).padStart(2,'0'),String(now.getDate()).padStart(2,'0')].join('-');
  run={schema:1,id:crypto.randomUUID(),mode,started:now.toISOString(),localDay:day,rrUnit:'1/1024 s',respiration:'commanded only',source:'Bluetooth Heart Rate Service notifications when available',ratings:{},stages};
  run.preview=preview;run.sound={tone:el('tone').value,background:el('bed').value,level:Number(el('level').value)};
  if(mode==='Calibration' && !preview)last=run;
  stageIndex=0;message('');el('report').textContent='';el('repeat').hidden=el('savePace').hidden=true;
  audioURL=URL.createObjectURL(wave(stages));player.src=audioURL;
  livePracticeChart.start(!preview && mode==='Practice'?stages[0].seconds:0);
  enter();player.play().catch(e=>{if(run)message('Audio could not start. Tap Resume. '+e.message);});controls();tick();
  if(focusPreview)el('stop').focus();
}
function ratings(){
  const box=el('ratings');box.replaceChildren();if(!last)return;
  for(const s of last.stages.filter(s=>s.rate && ['completed','skipped','stopped'].includes(s.outcome))){
    const label=document.createElement('label');label.textContent='Comfort at '+s.rate+' breaths/min';
    const select=document.createElement('select');
    ['Unrated','1 · uncomfortable','2','3','4','5 · easy'].forEach((name,i)=>select.add(new Option(name,String(i))));
    select.value=String(last.ratings[s.rate]||0);
    select.onchange=()=>{last.ratings[s.rate]=Number(select.value);storeCalibration(last);};label.append(select);box.append(label);
  }
}
function drawPacer(){
  const s=run.stages[stageIndex],t=Math.max(0,player.currentTime-s.offset);
  const b=s.pattern?breathPosition(s.pattern,t):null;
  const phase=player.paused?'Paused':b?b.name:'Breathe normally';
  if(el('phase').textContent!==phase)el('phase').textContent=phase;
  const left=Math.max(0,Math.ceil(s.seconds-t));
  const time=Math.floor(left/60)+':'+String(left%60).padStart(2,'0');
  if(el('clock').textContent!==time)el('clock').textContent=time;
  let scale=.78;
  if(b){
    const [x,y]=ringPoint(b.cycleProgress);
    el('phaseMarker').setAttribute('cx',x);el('phaseMarker').setAttribute('cy',y);
    const expansion=b.name==='Inhale'?b.phaseProgress:b.name==='Exhale'?1-b.phaseProgress:b.name==='Hold in'?1:0;
    scale=.65+.35*expansion;
  }
  el('disc').style.transform='scale('+scale+')';
}
let pacerFrame=0;
function animatePacer(){
  pacerFrame=0;
  if(!run || player.paused)return;
  sync();drawPacer();
  pacerFrame=requestAnimationFrame(animatePacer);
}
function tick(){
  checkStrapSignal();
  if(!run)return;
  livePracticeChart.tick(player.currentTime);
  sync();drawPacer();
  if(!pacerFrame && !player.paused)pacerFrame=requestAnimationFrame(animatePacer);
}
let subscription=null;
let attempt=null;
const windowsPairHint=/Windows/i.test(navigator.userAgentData?.platform || navigator.userAgent)
  ? ' If Windows shows Add a device for your strap, open it and choose Pair or Connect.' : '';
const strapHelp='Moisten the strap electrodes and close other apps using the strap.';

function sensorStatus(text){
  if(el('signal').textContent!==text)el('signal').textContent=text;
}
function markSensorGap(){
  if(run && !run.preview && !player.paused){
    run.stages[stageIndex].interrupted=true;
    if(run.mode==='Practice')livePracticeChart.gap(player.currentTime);
  }
}
function checkStrapSignal(now=performance.now()){
  updateCalibrationReadiness(now);
  const sub=subscription;
  if(!sub || !sub.ready || !sub.device.gatt.connected)return;
  const silent=now-(sub.lastPacket ?? sub.started);
  if(silent<=3500)return;
  if(sub.lastPacket!==null && !sub.gap){
    sub.gap=true;markSensorGap();
  }
  if(silent<8000){
    if(sub.lastPacket!==null)sensorStatus('Strap connected. Waiting for the next measurement.');
    return;
  }
  sensorStatus((sub.lastPacket!==null?'Strap stopped sending measurements. ':'Strap connected, but no measurements arrived. ')+strapHelp+(sub.lastPacket!==null?'':windowsPairHint)+' The app is still listening.');
}
function packet(event){
  const sub=subscription;
  if(!sub || event.target!==sub.characteristic || !sub.device.gatt.connected)return;
  const view=event.target.value;
  if(!view)return;
  sub.lastPacket=performance.now();sub.gap=false;
  attempt.received=true;
  const bytes=new Uint8Array(view.buffer,view.byteOffset,view.byteLength);
  let data;try{data=parseHR(bytes);}catch{data={rr:[],parseError:true};}
  if(data.contact===false || data.parseError)sub.lastRR=null;
  else if(data.rr.some(interval=>interval>0))sub.lastRR=sub.lastPacket;
  updateCalibrationReadiness();
  sensorStatus(data.parseError?'Strap sent an unreadable measurement.':
    data.contact===false?'Strap reports poor electrode contact. Moisten and adjust the strap.':
    data.bpm>0?'Connected · '+data.bpm+' bpm':'Connected · Waiting for heart rate');
  if(!run || run.preview || player.paused || player.ended || player.seeking)return;
  if(run.mode==='Practice'){livePracticeChart.packet(player.currentTime,data);return;}
  sync();const s=run.stages[stageIndex];
  s.rawPackets.push({...data,t:player.currentTime-s.offset,arrivalUptime:sub.lastPacket/1000,payloadHex:Array.from(bytes,n=>n.toString(16).padStart(2,'0')).join('')});
}
function clearSubscription(){
  if(reading)reading.removeEventListener('characteristicvaluechanged',packet);
  subscription=null;reading=null;
  updateCalibrationReadiness();
}
function strapDisconnected(event){
  if(event.target!==sensor || sensor.gatt.connected)return;
  clearSubscription();
  let reason='Strap disconnected while connecting.';
  if(attempt?.subscribed)reason='Strap disconnected before the first heart-rate reading.';
  if(attempt?.received)reason='Strap connection lost after receiving measurements.';
  sensorStatus(attempt?.failure || (attempt?.intentional?'Strap disconnected by you.':reason+(attempt?.received?'':windowsPairHint)+' '+strapHelp+' Then reconnect.'));

  el('connect').textContent='Reconnect strap';el('chooseStrap').hidden=false;
  markSensorGap();
}
async function restoreStrap(){
  try{
    const id=localStorage.getItem('resonance.strapId');
    if(!id || !navigator.bluetooth?.getDevices)return;
    const devices=await navigator.bluetooth.getDevices();
    const remembered=devices.find(device=>device.id===id);
    if(!sensor && !el('connect').disabled && remembered){
      sensor=remembered;el('connect').textContent='Reconnect strap';
      el('signal').textContent='Previously selected strap';el('chooseStrap').hidden=false;
    }
  }catch{/* Device access can expire; the chooser remains available. */}
}
async function connect(choose=false){
  el('connect').disabled=true;
  el('chooseStrap').disabled=true;

  try{
    if(sensor && sensor.gatt.connected){
      if(attempt)attempt.intentional=true;
      sensor.gatt.disconnect();return;
    }
    attempt={step:'Choose a strap',failure:'',intentional:false,subscribed:false,received:false};
    if(choose || !sensor){
      const next=await navigator.bluetooth.requestDevice({filters:[{namePrefix:'Polar H10'},{namePrefix:'Polar H9'}],optionalServices:['heart_rate']});
      if(sensor)sensor.removeEventListener('gattserverdisconnected',strapDisconnected);
      sensor=next;
    }
    clearSubscription();
    sensor.addEventListener('gattserverdisconnected',strapDisconnected);
    attempt.step='Connect to strap';sensorStatus('Connecting to strap…'+windowsPairHint);
    const gatt=await sensor.gatt.connect();
    attempt.step='Find the heart-rate service';sensorStatus('Connected. Finding heart-rate service…'+windowsPairHint);
    const service=await gatt.getPrimaryService('heart_rate');
    attempt.step='Find heart-rate measurements';
    reading=await service.getCharacteristic('heart_rate_measurement');
    attempt.step='Subscribe to heart-rate measurements';sensorStatus('Enabling heart-rate notifications…'+windowsPairHint);
    const sub={device:sensor,characteristic:reading,ready:false,lastPacket:null,lastRR:null,gap:false};
    subscription=sub;
    reading.addEventListener('characteristicvaluechanged',packet);
    await reading.startNotifications();
    if(sub!==subscription || !sensor.gatt.connected)return;
    sub.started=performance.now();sub.ready=true;attempt.subscribed=true;
    updateCalibrationReadiness();
    if(sub.lastPacket===null)sensorStatus('Strap connected. Waiting for its first heart-rate measurement.'+windowsPairHint);
    el('connect').textContent='Disconnect strap';el('chooseStrap').hidden=true;
    try{localStorage.setItem('resonance.strapId',sensor.id);}catch{}
  }catch(e){
    if(attempt.step==='Choose a strap' && e.name==='NotFoundError'){
      return;
    }
    const errorName=e.name || 'Error';
    attempt.failure=attempt.step+' failed ('+errorName+').'+windowsPairHint+' '+strapHelp;
    clearSubscription();sensorStatus(attempt.failure);
    if(sensor?.gatt.connected)sensor.gatt.disconnect();
  }finally{
    el('connect').disabled=false;el('chooseStrap').disabled=false;
    if(sensor && !sensor.gatt.connected){el('chooseStrap').hidden=false;el('connect').textContent='Reconnect strap';}
  }
}
el('start').onclick=()=>start();el('practice').onclick=()=>modeView('Practice');el('calibration').onclick=()=>modeView('Calibration');
el('strapFree').onclick=()=>{modeView('Practice');el('start').focus();};
el('connect').onclick=()=>connect();
el('chooseStrap').onclick=()=>connect(true);
restoreStrap();
el('audition').onclick=()=>start(undefined,true);
for(const id of ['tone','bed','level']){
  try{
    const key='resonance.'+id, value=localStorage.getItem(key);
    if(id==='tone' && value!==null && !Array.from(el(id).options).some(option=>option.value===value)){
      el(id).value='bells';
      localStorage.setItem(key,'bells');
    }else if(value!==null){el(id).value=value;}
  }catch{}
  el(id).onchange=()=>{
    try{localStorage.setItem('resonance.'+id,el(id).value);}catch{}
    if(id==='tone' && !run && mode==='Practice')el('guide').textContent=practiceGuide();
    if(run && run.preview){finish('stopped',false);start(undefined,true,false);}
  };
}
el('guide').textContent=practiceGuide();
Promise.all([...new Set([...guidanceRecordings(el('tone').value),el('bed').value])].map(loadSound)).catch(()=>{});
el('stop').onclick=()=>finish('stopped');player.onended=()=>finish('completed');
player.onpause=()=>{if(run&&!player.ended){livePracticeChart.pause(player.currentTime);run.stages[stageIndex].interrupted=true;controls();if('speechSynthesis'in window)speechSynthesis.cancel();}};
player.onplay=()=>{livePracticeChart.resume(player.currentTime);controls();if(audioFocus)audioFocus.postMessage('playing');};
el('pause').onclick=()=>{if(player.paused)player.play().catch(e=>message(e.message));else player.pause();};
el('skip').onclick=()=>{
  sync();if(!run.stages[stageIndex].rate)return;
  if(stageIndex+1===run.stages.length){finish('skipped');return;}
  closeStage('skipped');stageIndex++;player.currentTime=run.stages[stageIndex].offset;enter();storeCalibration(run);
};
el('review').onclick=()=>{try{const result=compare(selectedCalibrations());el('report').textContent=result.text;
  confirmed=result.rate;repeatRates=result.retest;el('savePace').hidden=!confirmed;el('repeat').hidden=!repeatRates.length;}catch(e){message(e.message);}};
el('savePace').onclick=()=>{for(const id of ['inhale','exhale'])el(id).value=(30/confirmed).toFixed(1);
  el('holdIn').value=el('holdOut').value=0;savePrefs();modeView('Practice');message('Daily pattern saved.');};
el('repeat').onclick=()=>{modeView('Calibration');start(repeatRates);};
function savePrefs(){try{localStorage.setItem('resonance.pattern',JSON.stringify(fields.map(id=>el(id).value)));}catch{message('Pattern storage unavailable.');}}
try{const values=JSON.parse(localStorage.getItem('resonance.pattern'));if(Array.isArray(values)&&values.length===5)fields.forEach((id,i)=>el(id).value=values[i]);}catch{}
function showDuration(){
  const minutes=el('minutes').value;
  el('durationValue').textContent=minutes+' min';
  el('minutes').setAttribute('aria-valuetext',minutes+(minutes==='1'?' minute':' minutes'));
}
showDuration();
modeView('Practice');
el('minutes').oninput=showDuration;
el('minutes').onchange=()=>{showDuration();savePrefs();};
el('settings').oninput=updatePatternSummary;
el('settings').onchange=()=>{updatePatternSummary();if(el('settings').checkValidity())savePrefs();};
player.ontimeupdate=tick;setInterval(tick,160);loadCalibrations().catch(e=>message('Calibration storage unavailable. '+e.message));
if('serviceWorker' in navigator)navigator.serviceWorker.register('sw.js').catch(e=>message('Offline installation unavailable. '+e.message));

