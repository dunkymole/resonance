// Browser automation uses development fixtures, never a production data source.
const http=require('node:http'),fs=require('node:fs'),path=require('node:path');
const assert=require('node:assert/strict');
const {chromium,devices}=require('playwright');
const mime={'.js':'application/javascript','.css':'text/css','.html':'text/html','.webmanifest':'application/manifest+json','.png':'image/png'};
const root=path.resolve(__dirname,'..');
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
    for(const options of [{},devices['Pixel 7']]){
      const context=await browser.newContext(options), page=await context.newPage(), errors=[];
      page.on('pageerror',e=>errors.push(e.message));
      await page.goto('http://127.0.0.1:'+server.address().port+'/');
      await page.selectOption('#bed','rain');await page.selectOption('#tone','bells');
      await page.click('#solo');await page.waitForFunction(()=>!player.paused && run.solo);
      const exactSolo=await page.evaluate(async()=>{
        const body=new DataView(await (await fetch(player.src)).arrayBuffer());
        const expected=cycle(run.stages[0].pattern,'bells');
        return expected.every((s,i)=>body.getInt16(44+2*i,true)===s);
      });
      assert.equal(exactSolo,true,'solo WAV must contain only the selected instrument');
      await page.click('#stop');
      await page.click('#audition');await page.waitForFunction(()=>!player.paused && player.currentTime>0);
      assert.equal(await page.locator('#timeline').isVisible(),true);
      await page.selectOption('#tone','flute');await page.waitForFunction(()=>run.preview && !player.paused && run.sound.tone==='flute');
      await page.selectOption('#tone','bells');
      await page.click('#stop');assert.equal(await page.locator('.record').count(),0);
      await page.click('#start');
      await page.waitForFunction(()=>!player.paused && player.currentTime>0);
      await page.evaluate(()=>packet({target:{value:new DataView(Uint8Array.of(16,70,0,4,128,3).buffer)}}));
      await page.click('#pause'); await page.waitForFunction(()=>player.paused);
      await page.click('#pause'); await page.waitForFunction(()=>!player.paused);
      await page.click('#stop');
      const downloading=page.waitForEvent('download');await page.getByText('Export JSON',{exact:true}).click();
      const data=JSON.parse(fs.readFileSync(await (await downloading).path(),'utf8'));
      assert.deepEqual(data.stages[0].rawPackets[0].rr,[1024,896]);assert.equal(data.stages[0].interrupted,true);
      assert.equal(data.sound.tone,'bells');assert.equal(data.sound.background,'rain');
      await page.click('#calibration');await page.click('#start');
      await page.evaluate(()=>{player.currentTime=182;});
      await page.waitForFunction(()=>stageIndex===2);
      await page.click('#skip');await page.locator('#ratings select').selectOption('2');await page.click('#stop');
      await page.evaluate(()=>navigator.serviceWorker.ready);
      await context.setOffline(true);await page.reload();await page.getByText('Export JSON',{exact:true}).first().waitFor();
      assert.equal(await page.getByText('Export JSON',{exact:true}).count(),2);
      assert.deepEqual(errors,[]);await context.close();
    }
  }finally{await browser.close();server.close();}
}
main().catch(e=>{console.error(e);process.exit(1);});

