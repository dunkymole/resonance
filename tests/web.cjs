// Browser automation uses development fixtures, never a production data source.
const http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const assert=require('node:assert/strict');
const {chromium,devices}=require('playwright');
const mime={'.js':'application/javascript','.css':'text/css','.html':'text/html','.webmanifest':'application/manifest+json','.png':'image/png'};
const root=path.resolve(__dirname,'..');
async function checkRing(page, durations, readings){
  const arcs=await page.locator('#phaseArcs .phase-arc').evaluateAll(paths=>paths.map(path=>({
    phase:path.dataset.phase,length:path.getTotalLength()
  })));
  const phases=['Inhale','Hold in','Exhale','Hold out'];
  assert.deepEqual(arcs.map(a=>a.phase),phases.filter((_,i)=>durations[i]>0));
  const cycleLength=durations.reduce((a,b)=>a+b);
  const ringLength=arcs.reduce((total,arc)=>total+arc.length,0);
  for(const arc of arcs){
    assert(Math.abs(arc.length/ringLength-durations[phases.indexOf(arc.phase)]/cycleLength)<.02,
      'arc length matches '+arc.phase+' duration');
  }
  // Read the rendered marker against the same audio clock that drives practice.
  const positions=await page.evaluate(times=>{
    let seconds=0;
    Object.defineProperty(player,'currentTime',{configurable:true,get:()=>seconds});
    try {
      return times.map(time=>{
        seconds=time;tick();
        const dot=document.querySelector('#phaseMarker'),bounds=dot.ownerSVGElement.viewBox.baseVal;
        const x=dot.cx.baseVal.value-(bounds.x+bounds.width/2);
        const y=dot.cy.baseVal.value-(bounds.y+bounds.height/2);
        return {angle:Math.atan2(x,-y),phase:document.getElementById('phase').textContent};
      });
    }finally{delete player.currentTime;tick();}
  },readings.map(([time])=>time));
  for(const [i,[time,phase]] of readings.entries()){
    const difference=positions[i].angle-time/cycleLength*2*Math.PI;
    assert.equal(positions[i].phase,phase);
    assert(Math.abs(Math.atan2(Math.sin(difference),Math.cos(difference)))<.015,'clockwise marker at '+time);
  }
}
async function main(){
  const server=http.createServer((req,res)=>{
    const url=new URL(req.url,'http://localhost');
    const file=path.resolve(root,'.'+(url.pathname==='/'?'/index.html':url.pathname));
    if(!file.startsWith(root+path.sep)||!fs.existsSync(file)){res.writeHead(404).end();return;}
    res.setHeader('Content-Type',mime[path.extname(file)]||'application/octet-stream');fs.createReadStream(file).pipe(res);
  });
  await new Promise(ok=>server.listen(0,'127.0.0.1',ok));
  const browser=await chromium.launch();
  try{
    const phone=await browser.newContext(devices['iPhone 13']);
    const unsupported=await phone.newPage();
    await unsupported.addInitScript(()=>Object.defineProperty(navigator,'bluetooth',{value:undefined}));
    await unsupported.goto('http://127.0.0.1:'+server.address().port+'/');
    for(const id of ['calibration','calibrationProgress','signal','connect','chooseStrap'])
      assert.equal(await unsupported.locator('#'+id).isVisible(),false,'unsupported browser hides '+id);
    assert(await unsupported.getByRole('heading',{name:'Find your resonance breathing pace'}).isVisible());
    assert(await unsupported.locator('#strapPlatform a').isVisible());
    const paceLink=unsupported.getByRole('link',{name:'resonance pace',exact:true});
    await paceLink.focus();
    await paceLink.press('Enter');
    await unsupported.waitForFunction(()=>{
      const explainer=document.querySelector('#resonance-breathing');
      const summary=explainer.querySelector('summary');
      const bounds=summary.getBoundingClientRect();
      return explainer.open && bounds.top>=0 && bounds.bottom<=innerHeight;
    });
    await unsupported.click('#start');
    await unsupported.waitForFunction(()=>run?.mode==='Practice' && !player.paused);
    assert.equal(await unsupported.locator('#practiceChart').isVisible(),false);
    await unsupported.click('#stop');await phone.close();
    for(const options of [{},devices['Pixel 7']]){
      const context=await browser.newContext(options), page=await context.newPage(), errors=[];
      page.on('pageerror',e=>errors.push(e.message));
      await page.addInitScript(model=>{
        const device=new EventTarget(), measurement=new EventTarget();
        device.id='fixture-strap';device.name='Polar '+model+' TEST';
        window.subscriptionStarts=0;window.subscriptionStops=0;
        window.emitHeart=bytes=>{
          measurement.value=new DataView(Uint8Array.from(bytes).buffer);
          measurement.dispatchEvent(new Event('characteristicvaluechanged'));
        };
        measurement.startNotifications=async()=>{
          window.subscriptionStarts++;
          if(window.failSubscription)throw new DOMException("mock GATT failure","NetworkError");
          if(window.earlyHeart)window.emitHeart([0,62]);
          return measurement;
        };
        measurement.stopNotifications=async()=>{window.subscriptionStops++;return measurement;};
        window.dropStrap=()=>device.gatt.disconnect();
        device.gatt={
          connected:false,
          async connect(){this.connected=true;return this;},
          disconnect(){this.connected=false;device.dispatchEvent(new Event('gattserverdisconnected'));},
          async getPrimaryService(){return {getCharacteristic:async()=>measurement};}
        };
        window.chooserCalls=0;
        Object.defineProperty(navigator,'bluetooth',{value:{
          requestDevice:async({filters,optionalServices})=>{
            if(!filters.some(f=>device.name.startsWith(f.namePrefix)) || !optionalServices.includes('heart_rate'))
              throw Error('Fixture strap is unavailable to the chooser');
            window.chooserCalls++;return device;
          },getDevices:async()=>[device]
        }});
      },options.isMobile?'H9':'H10');
      await page.goto('http://127.0.0.1:'+server.address().port+'/');
      await require('./themes.cjs')(page);
      assert.equal(await page.locator('#endCue').isChecked(),false,'end sound is opt-in');
      for(const id of ['modePicker','calibration','calPrep','calibrationProgress'])
        assert.equal(await page.locator('#'+id).isVisible(),false,'disconnected practice hides '+id);
      assert(await page.locator('#strapPanel #connect').isVisible(),'supported browsers offer optional strap connection');
      await page.click('#audition');await page.waitForFunction(()=>run?.preview && !player.paused);
      assert.equal(await page.locator('#practiceChart').isVisible(),false);
      assert.equal(await page.evaluate(()=>document.activeElement.id),'stop');
      assert.equal(await page.textContent('#clockLabel'),'Preview remaining');
      await page.click('#stop');
      assert.equal(await page.evaluate(()=>document.activeElement.id),'audition');
      assert.equal(await page.textContent('#phase'),'Preview stopped');
      assert(await page.locator('#start').isEnabled(),'practice works without a strap');
      await page.evaluate(()=>{window.earlyHeart=true;});
      await page.getByText('Connect strap',{exact:true}).click();
      await page.waitForFunction(()=>document.querySelector('#signal').textContent.includes('62 bpm'));
      assert.equal(await page.locator('#calibration').isVisible(),false,'heart rate alone does not reveal calibration');
      assert.equal(await page.textContent('#signal'),'Connected · 62 bpm');
      await page.evaluate(()=>window.emitHeart([20,62,0,4]));
      assert.equal(await page.locator('#calibration').isVisible(),false,'poor electrode contact cannot qualify a beat');
      await page.evaluate(()=>window.emitHeart([16,63,0,4]));
      await page.click('#calibration');
      assert(await page.locator('#calPrep').isVisible());
      assert.match(await page.textContent('#calPrep'),/different days|two days/i);
      assert(await page.locator('#start').isEnabled(),'a real-format measured interval enables calibration');
      assert.equal(await page.evaluate(()=>calibrationReady(performance.now()+7000)),false,'readiness expires with stale beats');
      assert.equal(await page.textContent('#signal'),'Connected · 63 bpm');
      await page.evaluate(()=>window.emitHeart([0,63]));
      assert.equal(await page.textContent('#signal'),'Connected · 63 bpm');
      await page.getByText('Disconnect strap',{exact:true}).click();
      assert.equal(await page.locator('#calibration').isVisible(),false);
      assert.equal(await page.locator('#calibrationProgress').isVisible(),false);
      assert.equal(await page.textContent('#start'),'Start practice','idle disconnect returns to practice');
      await page.getByText('Reconnect strap',{exact:true}).click();
      assert.equal(await page.evaluate(()=>window.chooserCalls),1);
      await page.reload();
      await page.getByText('Reconnect strap',{exact:true}).click();
      assert.equal(await page.evaluate(()=>window.chooserCalls),0);
      await page.evaluate(()=>checkStrapSignal(performance.now()+9000));
      assert.equal(await page.evaluate(()=>window.subscriptionStarts),1);
      await page.evaluate(()=>checkStrapSignal(performance.now()+18000));
      assert.equal(await page.evaluate(()=>window.subscriptionStops),0);
      assert.match(await page.textContent('#signal'),/no measurements arrived/);
      await page.evaluate(()=>window.dropStrap());
      assert.match(await page.textContent('#signal'),/disconnected before the first heart-rate reading/);
      assert.equal(await page.locator('#strapDetails, #strapEvents').count(),0);
      await page.evaluate(()=>{window.failSubscription=true;});
      await page.getByText('Reconnect strap',{exact:true}).click();
      assert.match(await page.textContent('#signal'),/Subscribe to heart-rate measurements failed \(NetworkError\)/);
      await page.evaluate(()=>{window.failSubscription=false;});
      await page.getByText('Reconnect strap',{exact:true}).click();
      await page.evaluate(()=>window.emitHeart([16,67,0,4,128,3]));
      assert.equal(await page.textContent('#signal'),'Connected · 67 bpm');
      assert.equal(await page.inputValue('#tone'),'bells');
      await page.evaluate(()=>localStorage.setItem('resonance.tone','handpan'));
      await page.reload();
      assert.equal(await page.inputValue('#tone'),'bells');
      assert.equal(await page.evaluate(()=>localStorage.getItem('resonance.tone')),'bells');
      assert.equal(await page.locator('#tone option[value=flute], #tone option[value=handpan]').count(),0);
      assert.deepEqual(await Promise.all(['#inhale','#exhale'].map(id=>page.inputValue(id))),['4','6']);
      assert.match(await page.textContent('#patternSummary'),/4.*in.*6.*out/i);
      assert(await page.locator('.actions #audition').isVisible());
      const duration=page.locator('#minutes');
      await duration.focus();await duration.press('End');
      assert.equal(await page.textContent('#durationValue'),'60 min');
      const labelBox=await page.locator('label[for=minutes]').boundingBox(),valueBox=await page.locator('#durationValue').boundingBox();
      assert(valueBox.x-(labelBox.x+labelBox.width)>=16,'space between duration label and value');
      await page.reload();assert.equal(await duration.inputValue(),'60');
      await duration.focus();await duration.press('Home');
      assert.equal(await page.textContent('#durationValue'),'1 min');
      await page.selectOption('#bed','off');
      await page.click('#audition');await page.waitForFunction(()=>!player.paused && run.preview);
      await page.emulateMedia({reducedMotion:'reduce'});
      assert.equal(await page.locator('#phaseMarker').isVisible(),false);
      assert.equal(await page.locator('#dialMotion').count(),0);
      assert(await page.locator('#phase').isVisible());
      await page.emulateMedia({reducedMotion:'no-preference'});
      assert(await page.locator('#phaseMarker').isVisible());
      const exactSolo=await page.evaluate(async()=>{
        const body=new DataView(await (await fetch(player.src)).arrayBuffer());
        const expected=cycle(run.stages[0].pattern,'bells');
        return expected.every((s,i)=>body.getInt16(44+2*i,true)===Math.trunc(s*playbackGain(i,expected.length)));
      });
      assert.equal(exactSolo,true,'solo WAV must contain only the selected instrument');
      await page.click('#stop');
      assert.equal(await page.locator('#phaseRing').isVisible(),false);
      await page.fill('#holdIn','1');await page.fill('#holdOut','1');
      await page.click('#audition');await page.waitForFunction(()=>run?.preview && !player.paused);
      await checkRing(page,[4,1,6,1],[[4.5,'Hold in'],[11.5,'Hold out']]);
      await page.click('#stop');
      await page.fill('#holdIn','0');await page.fill('#holdOut','0');
      await page.selectOption('#bed','ocean');await page.click('#audition');
      await page.waitForFunction(()=>run && !player.paused && run.sound.background==='ocean');await page.click('#stop');
      await page.selectOption('#bed','rain');
      await page.click('#audition');await page.waitForFunction(()=>!player.paused && player.currentTime>0);
      assert.equal(await page.locator('#phaseRing').isVisible(),true);
      assert.equal(await page.locator('#timeline, #next').count(),0);
      await page.selectOption('#tone','keys');await page.waitForFunction(()=>run && run.preview && !player.paused && run.sound.tone==='keys');
      await page.selectOption('#tone','rainstick');
      await page.waitForFunction(()=>run && run.preview && !player.paused && run.sound.tone==='rainstick');
      // A timed session can finish partway through a tilt. The cue should
      // settle to zero at that sample while the background retains its level.
      const partialTilt=await page.evaluate(async()=>{
        const stage={pattern:[4,0,6,0],seconds:12.25};
        const track=new DataView(await wave([stage]).arrayBuffer());
        const last=Math.round(stage.seconds*audioHz)-1, bed=ambience(run.sound.background);
        const cue=cycle(stage.pattern,'rainstick');
        for(const boundary of [4,10]){
          for(let i=boundary*audioHz-480;i<boundary*audioHz+480;i++){
            const expected=Math.trunc(cue[i%cue.length]+run.sound.level*bed[i%bed.length]);
            if(track.getInt16(44+2*i,true)!==expected)throw Error('Unexpected fade at breath transition');
          }
        }
        return [track.getInt16(44+2*last,true),Math.trunc(run.sound.level*bed[last%bed.length])];
      });
      assert.equal(partialTilt[0],partialTilt[1]);
      await page.selectOption('#tone','shorewash');
      await page.waitForFunction(()=>run && run.preview && !player.paused && run.sound.tone==='shorewash');
      await page.selectOption('#bed','off');
      await page.waitForFunction(()=>run && run.preview && !player.paused && run.sound.background==='off');
      const shoreSolo=await page.evaluate(async()=>{
        const pcm=cycle(run.stages[0].pattern,'shorewash');
        const wav=new DataView(await (await fetch(player.src)).arrayBuffer());
        return pcm.every((s,i)=>wav.getInt16(44+2*i,true)===Math.trunc(s*playbackGain(i,pcm.length)));
      });
      assert.equal(shoreSolo,true,'Shore wash plays a paced cue with the background off');
      await page.selectOption('#tone','bells');
      await page.waitForFunction(()=>run?.sound.tone==='bells' && player.currentTime>0);
      await page.click('#stop');
      await page.selectOption('#bed','rain');
      assert.equal(await page.locator('#history, #buzz').count(),0);
      await page.check('#endCue');
      await page.evaluate(()=>{
        window.spoken=[];announce=text=>window.spoken.push(text);
        window.endCues=0;
        const play=playPracticeEndCue;
        playPracticeEndCue=()=>{window.endCues++;play();};
      });
      // Let a short, valid breath run all the way through the media pipeline.
      // Seeking into the last audio buffer raced playback startup on macOS.
      await page.fill('#inhale','0.5');await page.fill('#exhale','0.5');
      await page.click('#audition');
      await page.getByRole('heading',{name:'Preview complete',exact:true}).waitFor();
      assert.equal(await page.evaluate(()=>run),null);
      assert.equal(await page.evaluate(()=>document.activeElement.id),'audition');
      assert.equal(await page.evaluate(()=>window.endCues),0,'preview has no end sound');
      await page.fill('#inhale','4');await page.fill('#exhale','6');
      await page.click('#start');
      assert.deepEqual(await page.evaluate(()=>window.spoken),[]);
      assert.equal(await page.textContent('#stop'),'Stop');
      assert.equal(await page.textContent('#clockLabel'),'Session remaining');
      assert.equal(await page.locator('#soundSettings').isVisible(),false);
      assert.equal(await page.locator('#practiceSettings').isVisible(),false);
      await page.waitForFunction(()=>!player.paused && player.currentTime>0);
      await checkRing(page,[4,0,6,0],[[2,'Inhale'],[4,'Exhale'],[9.99,'Exhale'],[10.01,'Inhale']]);
      await page.getByText('Reconnect strap',{exact:true}).click();
      await page.evaluate(()=>window.emitHeart([16,70,0,4,128,3]));
      assert(await page.locator('#practiceChart').isVisible());
      assert.equal(await page.textContent('#telemetryHR'),'70');
      await page.waitForFunction(()=>document.querySelector('#telemetryPlot .trace-hr')?.getAttribute('d')?.startsWith('M'));
      const chart=page.locator('.pacer #practiceChart');
      assert(await chart.isVisible(),'live readings are part of the active pacer');
      const controls=await page.locator('#stop').boundingBox(),panel=await chart.boundingBox();
      assert(panel.y>=controls.y+controls.height-1,'playback controls sit above the chart');
      assert(panel.x>=0 && panel.x+panel.width<=await page.evaluate(()=>innerWidth)+1,'chart fits the viewport');
      await chart.locator('summary').click();
      assert.equal(await page.locator('#telemetryPlot').isVisible(),false);
      assert(await page.locator('#telemetryHR').isVisible(),'collapsed chart retains its live reading');
      await chart.locator('summary').click();
      assert.equal(await page.textContent('#telemetryHRV'),'—');
      // Deliver real-format notifications on a synthetic practice clock. Some
      // updates carry only bpm; each measured beat alternates 1875/2125 ms.
      await page.evaluate(()=>{
        let seconds=4;
        Object.defineProperty(player,'currentTime',{configurable:true,get:()=>seconds});
        try {
          for(let i=0;i<20;i++){
            seconds+=1;
            window.emitHeart([0,30]);
            const raw=i%2===0?1920:2176;
            seconds+=raw/1024-1;
            window.emitHeart([16,30,raw&255,raw>>8]);
          }
          seconds+=1;
          window.emitHeart([0,30]);
        } finally {delete player.currentTime;}
      });
      assert.equal(await page.textContent('#telemetryHRV'),'250');
      await page.waitForFunction(()=>document.querySelector('#telemetryPlot .trace-hrv')?.getAttribute('d')?.includes('L'));
      await page.click('#pause'); await page.waitForFunction(()=>player.paused);
      await page.getByText('Practice paused',{exact:true}).waitFor();
      const frozen=await page.evaluate(async()=>{
        const dot=document.getElementById('phaseMarker');
        const point=()=>[dot.cx.baseVal.value,dot.cy.baseVal.value];
        tick();const start=point();
        await new Promise(resolve=>setTimeout(resolve,120));tick();
        return [start,point()];
      });
      assert.deepEqual(frozen[0],frozen[1],'phase marker freezes with audio');
      await page.click('#pause'); await page.waitForFunction(()=>!player.paused);
      await page.click('#stop');
      assert.equal(await page.evaluate(()=>window.endCues),0,'manual stop has no end sound');
      await page.click('#start');await page.waitForFunction(()=>run && !player.paused && player.currentTime>0);
      // Accelerate the one-minute practice without seeking across its final samples.
      await page.evaluate(()=>{player.playbackRate=8;});
      await page.waitForFunction(()=>!run);
      await page.evaluate(()=>{player.playbackRate=1;});
      assert.equal(await page.textContent('#phase'),'Practice complete');
      assert.equal(await page.evaluate(()=>window.endCues),1,'a completed practice triggers the opted-in cue');
      assert.equal(await page.evaluate(async()=>{
        const db=await database;
        return new Promise((resolve,reject)=>{
          const request=db.transaction('sessions').objectStore('sessions').count();
          request.onsuccess=()=>resolve(request.result);request.onerror=()=>reject(request.error);
        });
      }),0,'previews and regular practice must leave no saved session');
      assert.equal(await page.locator('#calibrationProgress').isVisible(),false);
      await page.evaluate(()=>window.emitHeart([16,70,0,4]));
      await page.click('#calibration');assert(await page.locator('#calibrationProgress').isVisible());
      assert.equal(await duration.isVisible(),false);
      assert.equal(await page.locator('#review').isVisible(),false);
      await page.evaluate(()=>window.emitHeart([16,70,0,4]));
      await page.click('#start');
      await page.waitForFunction(()=>!player.paused && player.currentTime>0);
      assert.equal(await page.textContent('#clockLabel'),'Stage remaining');
      assert.equal(await page.locator('#phaseRing').isVisible(),false,'settling uses natural breathing');
      await page.evaluate(()=>{player.currentTime=182;});
      await page.waitForFunction(()=>{
        if(stageIndex!==2 || player.seeking || player.paused || player.currentTime<182)return false;
        window.emitHeart([16,70,0,4,128,3]);
        return run.stages[2].rawPackets.length>0;
      });
      assert((await page.evaluate(()=>window.spoken)).some(text=>text.includes('6.5 breaths per minute')));
      assert.match(await page.textContent('#guide'),/trial 1 of 5.*6\.5/i);
      assert.equal(await page.locator('#practiceChart').isVisible(),false,'calibration keeps focus on the pacer');
      await page.evaluate(()=>window.dropStrap());
      assert.equal(await page.evaluate(()=>run?.mode),'Calibration','active calibration survives loss of the strap');
      assert(await page.locator('#skip').isVisible());
      assert(await page.locator('#connect').isVisible(),'an active calibration can reconnect');
      await page.click('#skip');await page.locator('#ratings select').selectOption('2');await page.click('#stop');
      await page.waitForFunction(()=>calibrations.length===1 && calibrations[0].stages.length===4 && calibrations[0].stages[3].outcome==='stopped');
      await page.evaluate(()=>navigator.serviceWorker.ready);
      await context.setOffline(true);await page.reload();await page.waitForFunction(()=>calibrations.length===1);
      const data=await page.evaluate(()=>calibrations[0]);
      assert(await page.locator('#endCue').isChecked());
      assert.equal('notes' in data,false);
      assert.deepEqual(data.stages[2].rawPackets[0].rr,[1024,896]);
      assert.equal(data.stages[2].outcome,'skipped');
      assert.equal(data.sound.tone,'bells');assert.equal(data.sound.background,'rain');
      await page.evaluate(async()=>{
        for(const [id,day] of [['a','2026-01-01'],['b','2026-01-08'],['c','2026-01-08']]){
          const stages=[5,6].map(rate=>({rate,outcome:'completed',analysis:{eligible:true,amplitude:rate===5?12:6,concentration:rate===5?.85:.5,coverage:1}}));
          await storeCalibration({id,mode:'Calibration',started:day+'T12:00:00Z',localDay:day,ratings:{5:4,6:4},stages});
        }
      });
      assert.equal(await page.locator('#calibration').isVisible(),false,'saved sessions alone do not reveal calibration');
      await page.getByText('Reconnect strap',{exact:true}).click();
      await page.evaluate(()=>window.emitHeart([16,70,0,4]));
      await page.click('#calibration');
      assert.deepEqual(await page.evaluate(()=>selectedCalibrations().map(s=>s.localDay)),['2026-01-08','2026-01-01']);
      await page.click('#review');await page.click('#savePace');
      assert.equal(await page.locator('#calibrationProgress').isVisible(),false);
      await page.reload();await page.waitForFunction(()=>calibrations.length===4);
      assert.equal(Number(await page.inputValue('#exhale')),6);
      assert.deepEqual(errors,[]);await context.close();
    }
  }finally{await browser.close();server.close();}
}
main().catch(e=>{console.error(e);process.exit(1);});

