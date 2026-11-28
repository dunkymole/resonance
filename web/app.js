'use strict';
const el = id => document.getElementById(id);
const fields = ['inhale','holdIn','exhale','holdOut','minutes'];
const player = new Audio();
const livePracticeChart=setupPracticeChart();
// Coordinate browser tabs so an older preview cannot sound underneath a new one.
const audioFocus = 'BroadcastChannel' in window ? new BroadcastChannel('resonance-audio-focus') : null;
if(audioFocus)audioFocus.onmessage=()=>{
  if(!run || player.paused)return;
  if(run.preview)finish('stopped');else{player.pause();message('Paused because Resonance started playing in another tab.');}
};
let mode='Practice', run=null, last=null, stageIndex=0, confirmed=null, repeatRates=[];
let audioURL=null, sensor=null, reading=null, speakPhase='', saved=[];
const database = new Promise((resolve,reject)=>{
  const req=indexedDB.open('resonance-sessions',1);
  req.onupgradeneeded=()=>req.result.createObjectStore('sessions',{keyPath:'id'});
  req.onsuccess=()=>resolve(req.result);
  req.onerror=()=>reject(req.error);
});
function message(text){el('message').textContent=text;}
async function storeRecord(record){
  try {
    const db=await database;
    const tx=db.transaction('sessions','readwrite');
    tx.objectStore('sessions').put(record);
    await new Promise((ok,fail)=>{tx.oncomplete=ok;tx.onerror=()=>fail(tx.error);tx.onabort=()=>fail(tx.error);});
    await loadHistory();
  } catch(e){message('Could not save this session on this device. '+e.message);}
}
async function loadHistory(){
  const db=await database;
  const records=await new Promise((ok,fail)=>{const req=db.transaction('sessions').objectStore('sessions').getAll();
    req.onsuccess=()=>ok(req.result);req.onerror=()=>fail(req.error);});
  saved=records.sort((a,b)=>b.started.localeCompare(a.started)); historyView(saved);renderPair();
}
function selectedCalibrations(){
  const pair=[], days=new Set();
  for(const record of saved){
    if(record.mode!=='Calibration' || record.preview || !record.stages.some(t=>t.rate && t.outcome==='completed') ||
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
  el('pairStatus').textContent=pair.length===0?'Start your first calibration above. You can compare your pace after recording on two different days.':
    pair.length===1?'Calibration saved for '+dates[0]+'. Come back on another day to repeat it.':
    'Your latest calibrations from different days are ready to compare: '+dates.reverse().join(' and ')+'.';
  el('review').hidden=pair.length<2;el('review').disabled=!!run;
  confirmed=null;el('report').textContent='';el('savePace').hidden=true;
  repeatRates=retest(pair);el('repeat').hidden=!repeatRates.length;el('repeat').disabled=!!run;
}
function historyView(records){
  el('history').replaceChildren();
  if(!records.length) el('history').textContent='Your saved sessions will appear here.';
  for(const s of records){
    const row=document.createElement('div');row.className='record';
    row.textContent=new Date(s.started).toLocaleString()+' · '+s.mode;
    el('history').append(row);
  }
}
function announce(text){
  if('speechSynthesis' in window){speechSynthesis.cancel();speechSynthesis.speak(new SpeechSynthesisUtterance(text));}
}
function modeView(next){
  mode=next;const cal=mode==='Calibration';
  if(cal)livePracticeChart.hide();
  el('calibrationProgress').hidden=!cal;el('ratings').hidden=!cal;el('settings').hidden=cal;el('practiceDuration').hidden=cal || !!run;
  el('guide').textContent=cal?'21 minutes · Settle, breathe normally, then compare five rates. The H10 measures heartbeats; the pacer sets the breathing target.':'Breathe in as the tone rises. Breathe out as it falls.';
  el('start').textContent='Start '+mode.toLowerCase();
  for(const id of ['practice','calibration'])el(id).setAttribute('aria-pressed',String(id===mode.toLowerCase()));
  el('settings').querySelector('fieldset').disabled=cal;
}
function controls(){
  el('review').disabled=!!run;
  el('practiceDuration').hidden=!!run || mode==='Calibration';
  el('audition').disabled=!!run;
  for(const id of ['tone','bed','level'])el(id).disabled=!!run&&!run.preview;
  for(const id of ['practice','calibration','start','repeat','savePace'])el(id).disabled=!!run;
  el('start').hidden=!!run;el('pause').hidden=el('stop').hidden=!run;
  el('stop').textContent=run && run.preview?'Stop preview':'Stop & save';
  el('settings').querySelector('fieldset').disabled=!!run || mode==='Calibration';
  el('skip').hidden=!run || !run.stages[stageIndex].rate;
  el('pause').textContent=player.paused?'Resume':'Pause';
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
    const pcm=stage.pattern?cycle(stage.pattern,el('tone').value):[0];
    const count=Math.round(stage.seconds*audioHz);
    for(let i=0;i<count;i++,pos++)h.setInt16(44+2*pos,pcm[i%pcm.length]+level*bed[pos%bed.length],true);
  }
  return new Blob([bytes],{type:'audio/wav'});
}
function stageLabel(s){return s.rate?s.rate+' breaths/min':s.name;}
function enter(){
  const s=run.stages[stageIndex];s.outcome='active';
  el('segments').replaceChildren();
  if(s.pattern)for(const p of phases(s.pattern)){const seg=document.createElement('span');seg.textContent=p.name;seg.style.flex=String(p.seconds)+' 1 0';el('segments').append(seg);}
  el('guide').textContent=stageLabel(s);
  if(!run.preview)announce(s.rate?'Trial. '+s.rate+' breaths per minute.':s.pattern?'Begin practice.':'Breathe normally. '+s.name+'.');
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
    closeStage('completed');stageIndex++;enter();storeRecord(run);
  }
}
function finish(outcome){
  if(!run)return;
  livePracticeChart.finish(player.currentTime);
  sync();closeStage(outcome);const record=run;run=null;last=record;player.pause();
  record.stages=record.stages.slice(0,stageIndex+1);el('timeline').hidden=true;el('next').textContent='';
  player.removeAttribute('src');player.load();URL.revokeObjectURL(audioURL);audioURL=null;
  if('speechSynthesis' in window)speechSynthesis.cancel();
  modeView(mode);el('phase').textContent='Finished';el('clock').textContent='';el('disc').style.transform='';
  if(record.preview)last=saved[0]||null;
  controls();ratings();if(!record.preview)storeRecord(record);message(record.preview?'Preview ended.':'Session ended.');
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
async function start(rates,preview=false){
  const request=++startRequest, selectedMode=mode, tone=el('tone').value, bed=el('bed').value;
  if(!soundSamples.has(tone) || !soundSamples.has(bed)){
    try{await Promise.all([loadSound(tone),loadSound(bed)]);}
    catch(e){if(request===startRequest)message('Sound unavailable. Try again. '+e.message);return;}
    if(request!==startRequest || mode!==selectedMode || tone!==el('tone').value || bed!==el('bed').value)return;
  }
  if(run || ((preview||mode==='Practice')&&!el('settings').reportValidity()))return;
  const nums=fields.map(id=>Number(el(id).value)), now=new Date();
  const stages=preview?[{name:'Preview',pattern:nums.slice(0,4),seconds:nums.slice(0,4).reduce((a,b)=>a+b,0)}]:mode==='Calibration'?plan(rates):[{name:'Practice',pattern:nums.slice(0,4),seconds:nums[4]*60}];
  let offset=0;
  for(const s of stages){s.offset=offset;offset+=s.seconds;s.rawPackets=[];s.interrupted=false;s.outcome='pending';}
  const day=[now.getFullYear(),String(now.getMonth()+1).padStart(2,'0'),String(now.getDate()).padStart(2,'0')].join('-');
  run={schema:1,id:crypto.randomUUID(),mode,started:now.toISOString(),localDay:day,rrUnit:'1/1024 s',respiration:'commanded only',source:'Web Bluetooth H10 when available',ratings:{},stages};
  run.preview=preview;run.sound={tone:el('tone').value,background:el('bed').value,level:Number(el('level').value)};
  last=run;stageIndex=0;speakPhase='';message('');el('report').textContent='';el('repeat').hidden=el('savePace').hidden=true;
  audioURL=URL.createObjectURL(wave(stages));player.src=audioURL;
  livePracticeChart.start(!preview && mode==='Practice'?stages[0].seconds:0);
  enter();player.play().catch(e=>{if(run)message('Audio could not start. Tap Resume. '+e.message);});controls();tick();
}
function ratings(){
  const box=el('ratings');box.replaceChildren();if(!last)return;
  for(const s of last.stages.filter(s=>s.rate && ['completed','skipped','stopped'].includes(s.outcome))){
    const label=document.createElement('label');label.textContent='Comfort at '+s.rate+' breaths/min';
    const select=document.createElement('select');
    ['Unrated','1 · uncomfortable','2','3','4','5 · easy'].forEach((name,i)=>select.add(new Option(name,String(i))));
    select.value=String(last.ratings[s.rate]||0);
    select.onchange=()=>{last.ratings[s.rate]=Number(select.value);storeRecord(last);};label.append(select);box.append(label);
  }
}
function tick(){
  checkStrapSignal();
  if(!run)return;
  livePracticeChart.tick(player.currentTime);
  sync();const s=run.stages[stageIndex], t=Math.max(0,player.currentTime-s.offset);
  const phase=s.pattern?phaseAt(s.pattern,t):'Breathe normally';
  const show=!!s.pattern&&el('visual').checked;el('timeline').hidden=!show;
  if(show){const b=breathPosition(s.pattern,t);el('cursor').style.left=b.cycleProgress*100+'%';el('next').textContent=b.next+' in '+b.left.toFixed(1)+' s';}
  else el('next').textContent='';
  el('phase').textContent=player.paused?'Paused':phase;
  const left=Math.max(0,Math.ceil(s.seconds-t));
  el('clock').textContent=Math.floor(left/60)+':'+String(left%60).padStart(2,'0');
  if(!player.paused && phase!==speakPhase && el('buzz').checked && navigator.vibrate)navigator.vibrate(40);
  speakPhase=phase;let scale=.78;
  if(s.pattern){const [i,h,e]=s.pattern, p=t%s.pattern.reduce((a,b)=>a+b,0);
    const expansion=p<i?p/i:p<i+h?1:p<i+h+e?1-(p-i-h)/e:0;scale=.65+.35*expansion;}
  el('disc').style.transform='scale('+(el('visual').checked?scale:.78)+')';
}
let subscription=null;
let attempt=null;
function beginAttempt(){
  attempt={started:performance.now(),step:'Choose a strap',failure:'',intentional:false,subscribed:false,received:false};
  el('strapEvents').replaceChildren();el('strapDetails').hidden=false;
}
function traceConnection(text){
  if(!attempt)return;
  const list=el('strapEvents');
  if(list.children.length>=16)return;
  const entry=document.createElement('li');
  entry.textContent=((performance.now()-attempt.started)/1000).toFixed(1)+' s · '+text;
  list.append(entry);
}
function beginStep(step){
  attempt.step=step;
  traceConnection(step);
}

const windowsPairHint=/Windows/i.test(navigator.userAgentData?.platform || navigator.userAgent)
  ? ' If Windows shows Add a device for your H10, open it and choose Pair or Connect.' : '';
const strapHelp='Moisten the strap electrodes and close other apps using the H10.';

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
  const sub=subscription;
  if(!sub || !sub.ready || !sub.device.gatt.connected)return;
  const silent=now-(sub.lastPacket ?? sub.started);
  if(silent<=3500)return;
  if(sub.lastPacket!==null && !sub.gap){
    sub.gap=true;markSensorGap();
  }
  if(silent<8000){
    if(sub.lastPacket!==null)sensorStatus('H10 connected. Waiting for the next measurement.');
    return;
  }
  if(!sub.silenceLogged){
    sub.silenceLogged=true;
    traceConnection(sub.count?'Measurements paused':'No first notification after 8 seconds');
  }
  sensorStatus((sub.count?'H10 stopped sending measurements. ':'H10 connected, but no measurements arrived. ')+strapHelp+(sub.count?'':windowsPairHint)+' The app is still listening.');
}
function packet(event){
  const sub=subscription;
  if(!sub || event.target!==sub.characteristic || !sub.device.gatt.connected)return;
  const view=event.target.value;
  if(!view)return;
  sub.lastPacket=performance.now();sub.count++;sub.gap=false;
  if(!attempt.received){attempt.received=true;traceConnection('First notification received');}
  const bytes=new Uint8Array(view.buffer,view.byteOffset,view.byteLength);
  let data;try{data=parseHR(bytes);}catch{data={rr:[],parseError:true};}
  sensorStatus(data.parseError?'H10 sent an unreadable measurement.':
    data.contact===false?'H10 reports poor electrode contact. Moisten and adjust the strap.':
    data.bpm+' bpm · '+(data.rr.length?data.rr.length+' RR in last packet':'Heart rate received; no RR intervals in this packet'));
  if(!run || run.preview || player.paused || player.ended || player.seeking)return;
  sync();const s=run.stages[stageIndex];
  s.rawPackets.push({...data,t:player.currentTime-s.offset,arrivalUptime:sub.lastPacket/1000,payloadHex:Array.from(bytes,n=>n.toString(16).padStart(2,'0')).join('')});
  if(run.mode==='Practice')livePracticeChart.packet(player.currentTime,data);
}
function clearSubscription(){
  if(reading)reading.removeEventListener('characteristicvaluechanged',packet);
  subscription=null;reading=null;
}
function strapDisconnected(event){
  if(event.target!==sensor || sensor.gatt.connected)return;
  traceConnection('GATT disconnected');
  clearSubscription();
  let reason='H10 disconnected during setup ('+(attempt?.step || 'connecting')+').';
  if(attempt?.subscribed)reason='H10 subscribed, then disconnected before the first measurement.';
  if(attempt?.received)reason='H10 connection lost after receiving measurements.';
  sensorStatus(attempt?.failure || (attempt?.intentional?'H10 disconnected by you.':reason+(attempt?.received?'':windowsPairHint)+' '+strapHelp+' Then reconnect.'));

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
      el('signal').textContent='Previously selected H10';el('chooseStrap').hidden=false;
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
    beginAttempt();
    if(choose || !sensor){
      beginStep('Choose a strap');
      const next=await navigator.bluetooth.requestDevice({filters:[{namePrefix:'Polar H10'}],optionalServices:['heart_rate']});
      if(sensor)sensor.removeEventListener('gattserverdisconnected',strapDisconnected);
      sensor=next;
    }
    clearSubscription();
    sensor.addEventListener('gattserverdisconnected',strapDisconnected);
    beginStep('Connect to H10');sensorStatus('Connecting to H10…'+windowsPairHint);
    const gatt=await sensor.gatt.connect();
    beginStep('Find the heart-rate service');sensorStatus('Connected. Finding heart-rate service…'+windowsPairHint);
    const service=await gatt.getPrimaryService('heart_rate');
    beginStep('Find heart-rate measurements');
    reading=await service.getCharacteristic('heart_rate_measurement');
    beginStep('Subscribe to heart-rate measurements');sensorStatus('Enabling heart-rate notifications…'+windowsPairHint);
    const sub={device:sensor,characteristic:reading,ready:false,count:0,lastPacket:null,silenceLogged:false,gap:false};
    subscription=sub;
    reading.addEventListener('characteristicvaluechanged',packet);
    await reading.startNotifications();
    if(sub!==subscription || !sensor.gatt.connected)return;
    sub.started=performance.now();sub.ready=true;attempt.subscribed=true;traceConnection('Notifications enabled');
    if(!sub.count)sensorStatus('H10 connected. Waiting for its first heart-rate measurement.'+windowsPairHint);
    el('connect').textContent='Disconnect strap';el('chooseStrap').hidden=true;
    try{localStorage.setItem('resonance.strapId',sensor.id);}catch{}
  }catch(e){
    if(attempt.step==='Choose a strap' && e.name==='NotFoundError'){
      traceConnection('Device selection cancelled');return;
    }
    // DOMException names identify GATT failures without exposing device IDs or names in traces.
    const errorName=e.name || 'Error';
    attempt.failure=attempt.step+' failed ('+errorName+').'+windowsPairHint+' '+strapHelp;
    traceConnection(attempt.step+' failed ('+errorName+')');
    clearSubscription();sensorStatus(attempt.failure);
    if(sensor?.gatt.connected)sensor.gatt.disconnect();
  }finally{
    el('connect').disabled=false;el('chooseStrap').disabled=false;
    if(sensor && !sensor.gatt.connected){el('chooseStrap').hidden=false;el('connect').textContent='Reconnect strap';}
  }
}
el('start').onclick=()=>start();el('practice').onclick=()=>modeView('Practice');el('calibration').onclick=()=>modeView('Calibration');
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
    if(run && run.preview){finish('stopped');start(undefined,true);}
  };
}
Promise.all([loadSound(el('tone').value),loadSound(el('bed').value)]).catch(()=>{});
if(!navigator.bluetooth){el('connect').disabled=true;el('signal').textContent=/CriOS/.test(navigator.userAgent)?'Chrome on iPhone and iPad supports audio practice only. To record H10 beats on iPhone, use the native Resonance app.':'Audio practice is available. To record H10 beats, use a browser with Web Bluetooth or the native iPhone app.';}
el('stop').onclick=()=>finish('stopped');player.onended=()=>finish('completed');
player.onpause=()=>{if(run&&!player.ended){livePracticeChart.pause(player.currentTime);run.stages[stageIndex].interrupted=true;controls();if('speechSynthesis'in window)speechSynthesis.cancel();}};
player.onplay=()=>{livePracticeChart.resume(player.currentTime);controls();if(audioFocus)audioFocus.postMessage('playing');};
el('pause').onclick=()=>{if(player.paused)player.play().catch(e=>message(e.message));else player.pause();};
el('skip').onclick=()=>{
  sync();if(!run.stages[stageIndex].rate)return;
  if(stageIndex+1===run.stages.length){finish('skipped');return;}
  closeStage('skipped');stageIndex++;player.currentTime=run.stages[stageIndex].offset;enter();storeRecord(run);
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
el('minutes').oninput=showDuration;
el('minutes').onchange=()=>{showDuration();savePrefs();};
el('settings').onchange=()=>{if(el('settings').checkValidity())savePrefs();};
player.ontimeupdate=tick;setInterval(tick,160);loadHistory().catch(e=>message('Local history unavailable. '+e.message));
if('serviceWorker' in navigator)navigator.serviceWorker.register('sw.js').catch(e=>message('Offline installation unavailable. '+e.message));

