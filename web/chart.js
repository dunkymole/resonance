'use strict';

function setupPracticeChart(){
  const box=document.getElementById('practiceChart');
  const plot=document.getElementById('telemetryPlot');
  const heading=document.getElementById('telemetryHeading');
  const state=document.getElementById('telemetryStatus');
  const labels=[document.getElementById('telemetryHR'),document.getElementById('telemetryHRV')];
  let model,points=[],duration=0,active=false,elapsed=0,frame=0,stale=false,paused=false;
  const svgNS='http://www.w3.org/2000/svg';
  function svg(tag,attrs,parent,text){
    const node=document.createElementNS(svgNS,tag);
    for(const [key,value] of Object.entries(attrs))node.setAttribute(key,value);
    if(text!==undefined)node.textContent=text;
    parent.append(node);
    return node;
  }
  function clock(t){return Math.floor(t/60)+':'+String(Math.floor(t%60)).padStart(2,'0');}
  function render(){
    frame=0;
    if(box.hidden || !box.open)return;
    const width=Math.max(160,Math.floor(plot.clientWidth)),left=44,right=width-10,span=right-left;
    const x=t=>left+span*Math.min(1,Math.max(0,t/duration));
    plot.setAttribute('viewBox','0 0 '+width+' 212');
    const content=document.createDocumentFragment();
    for(const [key,top] of [['hr',20],['hrv',118]]){
      const series=points.filter(p=>p[key]!==null);
      let min=0,max=key==='hr'?100:50;
      if(series.length){
        let lo=Infinity,hi=0;
        for(const p of series){lo=Math.min(lo,p[key]);hi=Math.max(hi,p[key]);}
        min=key==='hr'?Math.max(0,Math.floor((lo-2)/10)*10):0;
        max=Math.max(min+10,Math.ceil((hi+2)/10)*10);
      }
      const y=value=>top+58-58*(value-min)/(max-min);
      for(const value of [min,max]){
        svg('line',{x1:left,x2:right,y1:y(value),y2:y(value),class:'trace-grid'},content);
        svg('text',{x:left-6,y:y(value)+4,'text-anchor':'end'},content,String(value));
      }
      let path='',previous=null;
      for(const p of points){
        if(p[key]===null)continue;
        const join=previous && previous[key+'Segment']===p[key+'Segment'];
        const pos=x(p.t).toFixed(2)+' '+y(p[key]).toFixed(2);
        // A microscopic segment with a round line cap also shows isolated samples.
        path+=(join?'L':'M')+pos+(join?'':'l0 .01');
        previous=p;
      }
      svg('path',{d:path,class:'trace-line trace-'+key},content);
      svg('text',{x:left,y:top-8,class:'trace-axis-unit'},content,key==='hr'?'Heart rate (bpm)':'HRV (ms)');
    }
    for(const fraction of [0,.5,1]){
      svg('text',{x:x(duration*fraction),y:207,'text-anchor':fraction===0?'start':fraction===1?'end':'middle'},
        content,clock(duration*fraction));
    }
    svg('line',{x1:x(elapsed),x2:x(elapsed),y1:16,y2:180,class:'trace-clock'},content);
    plot.replaceChildren(content);
  }
  function draw(){
    if(!frame && !box.hidden && box.open)frame=requestAnimationFrame(render);
  }
  function readouts(point){
    [point.hr,point.hrv].forEach((v,i)=>{labels[i].textContent=v===null?'—':String(Math.round(v));});
  }
  function gap(t){
    if(!active)return;
    practiceTraceBreak(model,t);
    readouts({hr:null,hrv:null});
    stale=true;
    state.textContent='Waiting for fresh strap data';
    draw();
  }
  box.addEventListener('toggle',draw);
  if(typeof ResizeObserver!=='undefined')new ResizeObserver(draw).observe(plot);
  else window.addEventListener('resize',draw);
  return {
    start(seconds){
      points=[];elapsed=0;duration=seconds;active=duration>0;paused=false;stale=false;
      model=createPracticeTrace();box.hidden=true;heading.textContent='Live heart rate and HRV';
    },
    packet(t,measurement){
      if(!active)return;
      const point=practiceTracePacket(model,t,measurement);
      points.push(point);elapsed=t;stale=false;paused=false;
      if(point.hr!==null || point.hrv!==null)box.hidden=false;
      readouts({hr:point.hr,hrv:point.displayHrv});
      state.textContent=measurement.parseError?'Unreadable strap measurement':measurement.contact===false?'Check strap contact':
        point.hrvState==='waiting'?'Waiting for beat intervals from your strap. Check the fit if this persists.':
        point.hrvState==='quality'?'HRV needs a steadier signal. Check strap contact.':
        point.hrvState==='warming'?'Collecting beat intervals for HRV: '+point.progressSeconds+' of 30 seconds.':'';
      draw();
    },
    gap,
    pause(t){if(active){gap(t);paused=true;state.textContent='Practice paused';}},
    resume(t){if(active && paused){gap(t);paused=false;}},
    tick(t){
      if(!active || paused)return;
      if(!stale && model.lastPacket!==null && t-model.lastPacket>3)gap(t);
      if(Math.floor(elapsed)!==Math.floor(t)){elapsed=t;draw();}
    },
    finish(t){
      if(!active)return;
      active=false;elapsed=t;heading.textContent='Practice heart rate and HRV';
      state.textContent='Session ended at '+clock(t);draw();
    },
    hide(){active=false;box.hidden=true;}
  };
}
