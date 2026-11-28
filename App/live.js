'use strict';

// Display-only telemetry. The pacer and calibration analysis never read these values.
function createPracticeTrace(){
  return {lastPacket:null,lastRR:null,boundary:0,firstClean:null,rr:[],recent:[],
    displayHrv:null,progressSeconds:0,hrvState:'waiting',hrSegment:0,hrvSegment:0};
}

function resetTraceIntervals(model, boundary){
  model.rr.length=0;
  model.recent.length=0;
  model.boundary=Math.max(0,boundary);
  model.firstClean=null;
  model.lastRR=null;
  model.displayHrv=null;
  model.progressSeconds=0;
  model.hrvState='waiting';
  model.hrvSegment++;
}

function practiceTraceBreak(model, time){
  resetTraceIntervals(model,time);
  model.hrSegment++;
  model.lastPacket=null;
}

function practiceTracePacket(model,time,packet){
  if(model.lastPacket!==null && (time<model.lastPacket || time-model.lastPacket>3)){
    practiceTraceBreak(model,time);
  }
  let hr=null, hrv=null;
  if(packet.parseError || packet.contact===false){
    practiceTraceBreak(model,time);
  }else{
    if(Number.isFinite(packet.bpm) && packet.bpm>0)hr=packet.bpm;
    else model.hrSegment++;
    // The H10 may send a heart-rate-only update between beats. Keep the
    // last real estimate on screen until intervals actually go stale.
    if(model.lastRR!==null && time-model.lastRR>3){
      resetTraceIntervals(model,time);
    }
    if(packet.rr && packet.rr.length){
      // HRS packs RR values oldest first. Anchor the batch to its actual arrival.
      let beginning=time-packet.rr.reduce((sum,raw)=>sum+raw/1024,0);
      for(const raw of packet.rr){
        const duration=raw/1024, end=beginning+duration;
        const median=model.recent.slice().sort((a,b)=>a-b)[Math.floor(model.recent.length/2)];
        if(duration<.3 || duration>2.5 || !Number.isFinite(duration) ||
           (model.recent.length>=5 && Math.abs(duration/median-1)>.35)){
          resetTraceIntervals(model,end);
        }else if(beginning>=model.boundary-.002){
          if(model.firstClean===null)model.firstClean=beginning;
          model.rr.push({t:end,ms:duration*1000});
          model.recent.push(duration);
          if(model.recent.length>7)model.recent.shift();
        }
        beginning=end;
      }
      model.lastRR=time;
      while(model.rr.length && model.rr[0].t<=time-30)model.rr.shift();
      const window=model.rr;
      // Require 30 elapsed seconds, 90% RR coverage and at least 12 intervals.
      const coverage=window.reduce((sum,beat)=>sum+beat.ms,0);
      model.progressSeconds=Math.max(0,Math.floor(Math.min(30,coverage/1000)));
      model.hrvState=model.firstClean!==null && time-model.firstClean>=30?'quality':'warming';
      if(model.firstClean!==null && time-model.firstClean>=29.998 && coverage>=27000 && window.length>=12){
        let squares=0;
        for(let i=1;i<window.length;i++)squares+=(window[i].ms-window[i-1].ms)**2;
        hrv=Math.sqrt(squares/(window.length-1));
        model.hrvState='ready';
      }else if(model.displayHrv!==null){
        model.hrvSegment++;
      }
      model.displayHrv=hrv;
    }
  }
  model.lastPacket=time;
  return {t:time,hr,hrv,displayHrv:model.displayHrv,progressSeconds:model.progressSeconds,
    hrvState:model.hrvState,hrSegment:model.hrSegment,hrvSegment:model.hrvSegment};
}

if(typeof module!=='undefined')module.exports={createPracticeTrace,practiceTraceBreak,practiceTracePacket};
