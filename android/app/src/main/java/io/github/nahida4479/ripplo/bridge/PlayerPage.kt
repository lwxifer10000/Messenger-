package io.github.nahida4479.ripplo.bridge

// The provider owns its frame. Messenger's accessible controls occupy a
// separate row, use the public APIs, and do not obscure the video.
internal object PlayerPage {
    // Meta owns playback and audio controls. Do not overlay a second set of controls. Only VideoProvider URLs reach here.
    fun providerFrame(url: String, title: String): String = """
        <!doctype html><meta name="viewport" content="width=device-width,initial-scale=1">
        <meta name="referrer" content="no-referrer">
        <style>body{margin:0;background:#000;display:grid;place-items:center;height:100vh}
        iframe{display:block;border:0;width:100%;height:100%;max-width:${if (title == "Instagram") "540px" else "100%"}}</style>
        <iframe title="$title" src="${url.replace("&","&amp;")}" allow="autoplay; fullscreen; encrypted-media; picture-in-picture" allowfullscreen></iframe>
    """.trimIndent()

    fun render(youtube: Boolean, url: String, origin: String, ro: Boolean): String {
        val src = if (youtube) "$url&origin=$origin" else url
        val ratio = if (youtube) "16/9" else "9/16"
        val width = if (youtube) "calc((100vh - 74px)*16/9)" else "calc((100vh - 74px)*9/16)"
        return """<!doctype html><html lang="${if (ro) "ro" else "en"}"><head>
<meta name="viewport" content="width=device-width,initial-scale=1,viewport-fit=cover">
<meta name="referrer" content="strict-origin-when-cross-origin">
<style>
*{box-sizing:border-box}body{margin:0;background:#000;color:#f5f7fb;font:14px sans-serif;display:flex;flex-direction:column;height:100vh}
main{flex:1;display:grid;place-items:center;min-height:0}iframe{border:0;width:min(100vw,$width);aspect-ratio:$ratio}
footer{height:74px;padding:0 12px 6px;background:#111316;color-scheme:dark;display:flex;flex-wrap:wrap;align-items:center}
button{color:inherit;background:transparent;border:0;border-radius:20px;display:grid;place-items:center;height:44px;width:44px}
button:active{background:#26384b}svg{width:24px;height:24px;fill:currentColor}input{width:100%;margin:0 4px;accent-color:#66adff;height:22px}
time{font-variant-numeric:tabular-nums;margin-left:4px}small{margin-left:auto;color:#9acbff;line-height:20px;font-size:13px;font-weight:600}
</style></head><body>
<main><iframe id="clip" allowfullscreen allow="autoplay; encrypted-media; fullscreen; picture-in-picture"></iframe></main>
<footer>
<input id="seek" type="range" min="0" max="1" value="0" step="0.1" aria-label="${if(ro) "Poziție" else "Position"}">
<button id="play"><svg viewBox="0 0 24 24"><path/></svg></button>
<time id="clock">0:00 / –:––</time>
<small id="status">${if (youtube) "Auto" else if(ro) "În buclă" else "Loop"}</small>
<button id="sound"><svg viewBox="0 0 24 24"><path/></svg></button>
</footer>
<script>
'use strict';
const byId=id=>document.getElementById(id);
const frame=byId('clip'), toggle=byId('play'), sound=byId('sound'), seek=byId('seek');
const yt=$youtube, ro=$ro;
let playing=false, muted=false, dragging=false, player=null, ready=false;
function state(on){
 playing=on;
 toggle.setAttribute('aria-label',on?(ro?'Pauză':'Pause'):(ro?'Redă':'Play'));
 toggle.querySelector('path').setAttribute('d',on?'M6 4h4v16H6z M14 4h4v16h-4z':'M6 3l15 9L6 21z');
}
function volume(off){
 muted=off;
 sound.setAttribute('aria-label',off?(ro?'Pornește sunetul':'Unmute'):(ro?'Oprește sunetul':'Mute'));
 sound.querySelector('path').setAttribute('d','M2 9h4l6-5v16l-6-5H2z '+(off?'M15 10l1-1 6 6-1 1z M15 15l6-6 1 1-6 6z':
 'M15 8a5 5 0 010 8v-2a3 3 0 000-4z M17 4a9 9 0 010 16v-2a7 7 0 000-12z'));
}
state(false);volume(false);
function time(n){return Math.floor(n/60)+':'+String(Math.floor(n%60)).padStart(2,'0')}
function progress(n,d){
 if(dragging || !Number.isFinite(d) || !Number.isFinite(n) || d<=0 || n<0)return;
 seek.max=d;seek.value=n;byId('clock').textContent=time(n)+' / '+time(d);
}
const tt='https://www.tiktok.com';
function send(type,value){
 frame.contentWindow.postMessage({'x-tiktok-player':true,type:type,value:value},tt);
}
toggle.onclick=()=>{
 if(yt){if(player)playing?player.pauseVideo():player.playVideo()}
 else send(playing?'pause':'play');
};
// Keep a tap during loading local until the provider can accept it.
function applySound(){
 if(yt){
  if(muted)player.mute();
  else {player.setVolume(100);player.unMute()}
 }
 else if(muted)send('mute');
 else send('unMute');
}
sound.onclick=()=>{
 volume(!muted);
 if(ready)applySound();
};
seek.oninput=()=>dragging=true;
seek.onpointercancel=()=>dragging=false;
seek.onchange=()=>{
 dragging=false;
 if(yt){if(player)player.seekTo(Number(seek.value),true)}
 else send('seekTo',Number(seek.value));
};
if(yt){
 window.onYouTubeIframeAPIReady=function(){
  new YT.Player('clip',{events:{
   onReady:e=>{
    if(ready)return;
    ready=true;
    player=e.target;
    // Unity gain inside the iframe. Android applies the device level once.
    applySound();
    player.playVideo();
    setInterval(()=>{progress(player.getCurrentTime(),player.getDuration());volume(player.isMuted())},400);
   },
   onStateChange:e=>state(e.data===1 || e.data===3),
   onPlaybackQualityChange:e=>{
    const names={hd2160:'2160p',hd1440:'1440p',hd1080:'1080p',hd720:'720p',large:'480p',medium:'360p',small:'240p',tiny:'144p'};
    byId('status').textContent=Object.hasOwn(names,e.data)?names[e.data]:'Auto';
   }
  }});
 };
 frame.src='$src';
 const script=document.createElement('script');script.src='https://www.youtube.com/iframe_api';document.head.appendChild(script);
}else{
 window.addEventListener('message',e=>{
  if(e.origin!==tt || e.source!==frame.contentWindow)return;
  const m=e.data;
  if(!m || m['x-tiktok-player']!==true)return;
  if(m.type==='onPlayerReady' && !ready){ready=true;applySound();send('play')}
  if(!ready)return;
  if(m.type==='onMute')volume(m.value===true);
  if(m.type==='onStateChange'){state(m.value===1 || m.value===3);if(m.value===0)send('play')}
  if(m.type==='onCurrentTime' && m.value)progress(m.value.currentTime,m.value.duration);
 });
 frame.src='$src';
}
</script></body></html>"""
    }
}
