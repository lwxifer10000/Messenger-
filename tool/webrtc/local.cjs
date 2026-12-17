// Two libwebrtc endpoints with the application's Kotlin ICE code between them.
// No camera, microphone, public discovery service or external peer is needed.
const assert = require('node:assert/strict');
const { spawnSync } = require('node:child_process');
const udp = require('node:dgram');
const { RTCPeerConnection, nonstandard } = require('@roamhq/wrtc');
const { RTCAudioSource, RTCVideoSource, RTCAudioSink, RTCVideoSink } = nonstandard;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

function filter(input, media, policy) {
  const result = spawnSync('java', ['-cp', process.env.ICE_TEST_CP,
    'SessionFilter', String(media), policy], { input, encoding: 'utf8' });
  assert.equal(result.status, 0, 'SessionFilter rejected the local description');
  return result.stdout;
}

async function gather(pc, media, stage, separate, policy) {
  const events = [];
  const done = new Promise(resolve => {
    pc.onicecandidate = event => {
      if (event.candidate) events.push(event.candidate.toJSON());
      else resolve();
    };
  });
  const description = stage === 'offer' ? await pc.createOffer() : await pc.createAnswer();
  await pc.setLocalDescription(description);
  await Promise.race([done, pause(3500)]);
  let input = pc.localDescription.sdp;
  if (separate) {
    // Some builds include all candidates in the answer without separate callbacks.
    // Exercise the alternate delivery path for the first bundled section as well.
    if (!events.length) {
      for (const line of input.split('\r\n')) {
        if (line.startsWith('a=candidate:')) {
          events.push({ sdpMLineIndex: 0, sdpMid: '0', candidate: line.slice(2) });
        }
      }
    }
    input = events.map(e => [e.sdpMLineIndex, e.sdpMid, e.candidate].join('\t') + '\n').join('') +
      input.replace(/^a=candidate:.*\r\n/gm, '');
  }
  return { type: description.type, sdp: filter(input, media, policy) };
}

async function connect(media, separate, policy) {
  const peers = [0, 1].map(() => new RTCPeerConnection({
    iceServers: [], bundlePolicy: 'max-bundle', sdpSemantics: 'unified-plan'
  }));
  const counts = [0, 0], sounds = [0, 0], sinks = [], sources = [], channels = [];
  const received = new Set();
  let timer;
  try {
    for (const [i, pc] of peers.entries()) {
      if (media) {
        pc.ontrack = ({track}) => {
          if (track.kind === 'video') {
            const sink = new RTCVideoSink(track);
            sink.onframe = () => counts[i]++;
            sinks.push(sink);
          } else {
            const sink = new RTCAudioSink(track);
            sink.ondata = () => sounds[i]++;
            sinks.push(sink);
          }
        };
        const mic = new RTCAudioSource(), cam = new RTCVideoSource();
        sources.push({mic, cam});
        pc.addTrack(mic.createTrack());
        pc.addTrack(cam.createTrack());
      }
      const dc = pc.createDataChannel('test', { negotiated: true, id: 0,
        ordered: media, ...(!media ? {maxRetransmits: 0} : {}) });
      channels.push(dc);
      dc.onmessage = event => { if (event.data === 'ok') received.add(i); };
      dc.onopen = () => dc.send('ok');
    }
    const [a, b] = peers;
    await b.setRemoteDescription(await gather(a, media, 'offer', separate, policy));
    await a.setRemoteDescription(await gather(b, media, 'answer', separate, policy));
    const frame = {width: 1280, height: 720, data: new Uint8ClampedArray(1280*720*3/2).fill(127)};
    let seq = 0;
    if (media) timer = setInterval(() => {
      seq++;
      for (const {mic, cam} of sources) {
        if (seq % 4 === 0) cam.onFrame(frame);
        mic.onData({samples: new Int16Array(480).fill(1200), sampleRate: 48000,
          channelCount: 1, bitsPerSample: 16, numberOfFrames: 480});
      }
    }, 10);
    const ready = () => received.size === 2 &&
      (!media || (counts.every(n => n >= 5) && sounds.every(n => n >= 5)));
    for (let i = 0; i < 80 && !ready(); i++) await pause(100);
    assert.ok(ready(), 'no bidirectional traffic');
    console.log({policy, separate, control: received.size, video: counts, audio: sounds});
  } finally {
    clearInterval(timer);
    sinks.forEach(s => s.stop());
    channels.forEach(dc => dc.close());
    peers.forEach(pc => pc.close());
  }
}

// Minimal test-only IPv4 binding responder, restricted to loopback. Return
// TEST-NET-1 instead of any actual public address. Never dial the result.
async function discovery() {
  const sock = udp.createSocket('udp4');
  sock.on('message', (buf, src) => {
    if (buf.length < 20 || buf.readUInt16BE(0) !== 1 || buf.readUInt32BE(4) !== 0x2112a442) return;
    const response = Buffer.alloc(32);
    response.writeUInt16BE(0x101, 0);
    response.writeUInt16BE(12, 2);
    buf.copy(response, 4, 4, 20);
    response.writeUInt16BE(0x20, 20);
    response.writeUInt16BE(8, 22);
    response[25] = 1;
    response.writeUInt16BE(54321 ^ 0x2112, 26);
    response.writeUInt32BE((0xc0000267 ^ 0x2112a442) >>> 0, 28);
    sock.send(response, src.port, src.address);
  });
  await new Promise(resolve => sock.bind(0, '127.0.0.1', resolve));
  const pc = new RTCPeerConnection({iceServers: [{urls: 'stun:127.0.0.1:' + sock.address().port}]});
  try {
    pc.createDataChannel('probe', {negotiated: true, id: 0});
    const {sdp} = await gather(pc, false, 'offer', true, 'internet');
    assert.match(sdp, /192\.0\.2\.103 54321 typ srflx/);
    assert.doesNotMatch(filter(sdp, false, 'lan'), /typ srflx/);
    console.log('Local binding response confirmed, LAN filter passed');
  } finally {
    pc.close();
    sock.close();
  }
}

async function main() {
  await discovery();
  for (const [policy, separate] of [['lan', false], ['lan', true], ['internet', true]]) {
    for (const media of [false, true]) await connect(media, separate, policy);
  }
}
main().then(() => process.exit(0)).catch(e => { console.error(e.message); process.exit(1); });
