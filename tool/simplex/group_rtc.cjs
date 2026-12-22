// Test only. No signaling endpoint, external ICE server or remote SDP accepted.
const { RTCPeerConnection } = require('@roamhq/wrtc')
const sessions = new Map()
const local = new Set()
function emit(id, kind, value) {
  process.stdout.write(JSON.stringify({id, kind, value}) + '\n')
}
async function handle({id, op, data}) {
  if (op === 'start') {
    if (data && !local.has(data)) throw Error('foreign offer')
    const pc = new RTCPeerConnection({iceServers: []})
    const dc = pc.createDataChannel('messenger', {
      negotiated: true, id: 0, ordered: false, maxRetransmits: 0
    })
    sessions.set(id, {pc, dc})
    dc.binaryType = 'arraybuffer'
    dc.onopen = () => emit(id, 'open', true)
    dc.onclose = () => emit(id, 'open', false)
    dc.onmessage = e => emit(id, 'packet', Buffer.from(e.data).toString('base64'))
    if (data) await pc.setRemoteDescription({type:'offer',sdp:data})
    const gathered = new Promise(resolve => {
      pc.onicecandidate = e => { if (!e.candidate) resolve() }
    })
    await pc.setLocalDescription(data ? await pc.createAnswer() : await pc.createOffer())
    await Promise.race([gathered, new Promise(resolve => setTimeout(resolve,2000))])
    const sdp = pc.localDescription.sdp.split('\r\n')
      .filter(line => !line.startsWith('a=candidate:') || line.split(' ')[2].toLowerCase() === 'udp')
      .join('\r\n')
    local.add(sdp)
    emit(id, 'description', sdp)
    return
  }
  const link = sessions.get(id)
  if (!link) return
  if (op === 'answer') {
    if (!local.has(data)) throw Error('foreign answer')
    await link.pc.setRemoteDescription({type:'answer',sdp:data})
  } else if (op === 'send') {
    if (link.dc.readyState === 'open') link.dc.send(Buffer.from(data,'base64'))
  } else if (op === 'close') {
    sessions.delete(id)
    link.pc.close()
  }
}
require('node:readline').createInterface({input:process.stdin})
  .on('line', line => {
    const msg = JSON.parse(line)
    handle(msg).catch(() => emit(msg.id, 'error', true))
  }).on('close', () => process.exit(0))
