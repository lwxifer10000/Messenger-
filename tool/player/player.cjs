const {chromium}=require("playwright");
const fs=require('node:fs');
fs.mkdirSync('docs',{recursive:true});
const assert=require('node:assert/strict');
(async()=>{
 const browser=await chromium.launch({executablePath:'/usr/bin/chromium',headless:true,args:['--disable-background-networking']});
 try{
 for (const kind of ['youtube','tiktok']){
 const yt=kind==='youtube';
 const page=await browser.newPage({viewport:yt?{width:760,height:502}:{width:362,height:712},deviceScaleFactor:1.35});
 const errors=[];
 page.on('pageerror',e=>errors.push(e.message));
 const log=[];
 page.on('console',m=>{if(m.text().startsWith('fixture '))log.push(m.text())});
 const poster=fs.readFileSync('tool/fixtures/'+kind+'.png').toString('base64');
 await page.route('**/*',route=>{
   const url=new URL(route.request().url());
   if(url.host==='org.meshchat.messenger'){
     const html=fs.readFileSync(process.argv[2]+'/'+kind+'.html','utf8');
     return route.fulfill({contentType:'text/html; charset=utf-8',body:url.search?html.replace('id="clip"','id="clip" name="delayed"'):html});
   }
   if(url.pathname==='/iframe_api')return route.fulfill({contentType:'text/javascript',body:`
     let mockMuted=true, mockGain=17;
     window.YT={Player:class {
       constructor(id,{events}){
        this.events=events;
        window.fireReady=()=>events.onReady({target:this});
        if(!location.search)window.fireReady();
        events.onPlaybackQualityChange({data:'hd1080'});
       }
       getCurrentTime(){return 74} getDuration(){return 221} isMuted(){return mockMuted}
       setVolume(v){mockGain=v;console.log('fixture gain '+v)}
       playVideo(){console.log('fixture play '+mockGain+' '+mockMuted);this.events.onStateChange({data:1})}
       pauseVideo(){this.events.onStateChange({data:2})}
       mute(){mockMuted=true;console.log('fixture mute')}
       unMute(){mockMuted=false;console.log('fixture unMute')}
       seekTo(t){console.log('fixture seekTo')}
     }};
     window.onYouTubeIframeAPIReady();
   `});
   if(url.host==='www.tiktok.com' || url.host==='www.youtube-nocookie.com')return route.fulfill({contentType:'text/html; charset=utf-8',body:`
     <style>body{margin:0;background:#000 url(data:image/png;base64,${poster}) center/cover no-repeat}</style>
     <script>
      function reply(type,value){parent.postMessage({'x-tiktok-player':true,type,value},'https://org.meshchat.messenger')}
      window.addEventListener('message',e=>{
       const type=e.data.type;
       console.log('fixture '+type);
       if(type==='play'||type==='pause')reply('onStateChange',type==='play'?1:2);
       if(type==='mute'||type==='unMute')reply('onMute',type==='mute');
      });
      if(!window.name)reply('onPlayerReady');
      reply('onCurrentTime',{currentTime:7,duration:23});
      <\/script>`});
   return route.abort();
 });
 await page.goto('https://org.meshchat.messenger/');
 await page.waitForTimeout(300);console.log(kind, errors,log,await page.locator('#play').getAttribute('aria-label'));
 await page.waitForSelector('#play[aria-label="Pauză"]',{timeout:2400});
 await page.waitForTimeout(500);
 assert.equal(await page.locator('#clock').textContent(),yt?'1:14 / 3:41':'0:07 / 0:23');
 const box=await page.locator('#clip').boundingBox();
 assert.ok(box.height>200 && box.width>200,JSON.stringify(box));
 assert.ok(box.height+box.y<=(await page.locator('footer').boundingBox()).y+1);
 assert.deepEqual(log,yt?['fixture gain 100','fixture unMute','fixture play 100 false']:['fixture unMute','fixture play']);
 await page.screenshot({path:'docs/player-0.66.68-'+kind+'.png'});
 await page.click('#play');
 await page.waitForSelector('#play[aria-label="Redă"]',{timeout:2100});
 await page.click('#sound');
 await page.waitForSelector('#sound[aria-label="Pornește sunetul"]',{timeout:2100});
 await page.click('#seek');
 await page.waitForTimeout(180);
 assert(log.includes('fixture seekTo'));
 // A loop, resume or a repeated ready event must not override manual mute.
 if(yt){
 await page.click('#play');
 }else{
 await page.frames()[1].evaluate(()=>{reply('onPlayerReady');reply('onStateChange',0)});
 }
 await page.waitForSelector('#play[aria-label="Pauză"]',{timeout:2100});
 assert.equal(log.at(-1),yt?'fixture play 100 true':'fixture play');
 assert.equal(log.filter(s=>s==='fixture unMute').length,1);
 assert.equal(await page.locator('#sound').getAttribute('aria-label'),'Pornește sunetul');
 await page.click('#sound');
 await page.waitForSelector('#sound[aria-label="Oprește sunetul"]',{timeout:2100});
 assert.equal(log.filter(s=>s==='fixture unMute').length,2);
 // The user can tap Mute while the provider is still initializing.
 log.length=0;
 await page.goto('https://org.meshchat.messenger/?delayed');
 await page.click('#sound');
 const ready=()=>yt?page.evaluate(()=>window.fireReady()):page.frames()[1].evaluate(()=>reply('onPlayerReady'));
 await ready();
 await page.waitForSelector('#play[aria-label="Pauză"]',{timeout:2100});
 await ready();
 await page.waitForTimeout(500);
 assert.deepEqual(log,yt?['fixture gain 100','fixture mute','fixture play 100 true']:['fixture mute','fixture play']);
 assert.equal(await page.locator('#sound').getAttribute('aria-label'),'Pornește sunetul');
 // A fresh clip starts with normal gain again, independent of the last clip.
 log.length=0;
 await page.goto('https://org.meshchat.messenger/');
 await page.waitForSelector('#play[aria-label="Pauză"]',{timeout:2100});
 assert.deepEqual(log,yt?['fixture gain 100','fixture unMute','fixture play 100 false']:['fixture unMute','fixture play']);
 assert.deepEqual(errors,[]);
 console.log(kind,box,log);
 await page.close();
 }
 } finally {await browser.close()}
})().catch(err=>{console.error(err);process.exit(1)})
