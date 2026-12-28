// The deployment operator supplies both secrets in Workers, never in the app.
const ttl = 14400;
const deny = status => new Response(null, {status, headers: {'cache-control':'no-store'}});

export async function issue(req, env, send = fetch) {
  const url = new URL(req.url);
  if (url.pathname !== '/v1/turn' || url.search || url.protocol !== 'https:') return deny(404);
  if (req.method !== 'POST' || req.headers.has('origin')) return deny(403);
  const ip = req.headers.get('CF-Connecting-IP');
  if (!env.TURN_KEY_ID || !env.TURN_KEY_API_TOKEN || !ip) return deny(503);
  try {
    if (!(await env.LEASES.limit({key:ip})).success) return deny(429);
    const res = await send('https://rtc.live.cloudflare.com/v1/turn/keys/' +
      encodeURIComponent(env.TURN_KEY_ID) + '/credentials/generate-ice-servers', {
      method:'POST', redirect:'error', signal:AbortSignal.timeout(4500),
      headers:{'Content-Type':'application/json', Authorization:'Bearer '+env.TURN_KEY_API_TOKEN},
      body:JSON.stringify({ttl}),
    });
    if (!res.ok) return deny(503);
    const data = await res.json();
    const relay = data.iceServers.find(s=>Array.isArray(s.urls) &&
        s.urls.includes('turns:turn.cloudflare.com:443?transport=tcp'));
    const valid = v=>typeof v==='string' && /^[!-~]{1,256}$/.test(v);
    if (!valid(relay?.username) || !valid(relay?.credential)) return deny(503);
    return Response.json({username:relay.username,credential:relay.credential,ttl},
      {headers:{'cache-control':'private, no-store'}});
  } catch {
    return deny(503);
  }
}
export default {fetch:(req,env)=>issue(req,env)};
