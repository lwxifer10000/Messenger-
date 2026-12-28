import test from 'node:test';
import assert from 'node:assert/strict';
import {issue} from './worker.mjs';
const request = new Request('https://example.org/v1/turn',{
  method:'POST',headers:{'CF-Connecting-IP':'192.0.2.1'}});
const env = {TURN_KEY_ID:'id',TURN_KEY_API_TOKEN:'mock',LEASES:{limit:async()=>({success:true})}};
test('short-lived TURN response excludes STUN and operator credentials',async()=>{
  const result = await issue(request,env,async(url,init)=>{
    assert.equal(JSON.parse(init.body).ttl,14400);
    assert.equal(init.headers.Authorization,'Bearer mock');
    return Response.json({iceServers:[{urls:['stun:example.org:3478']},
      {urls:['turns:turn.cloudflare.com:443?transport=tcp'],username:'a',credential:'b'}]});
  });
  assert.equal(result.headers.get('cache-control'),'private, no-store');
  assert.deepEqual(await result.json(),{username:'a',credential:'b',ttl:14400});
});
test('unprovisioned, limited or invalid provider responses fail closed',async()=>{
  assert.equal((await issue(request,{})).status,503);
  assert.equal((await issue(request,{...env,LEASES:{limit:async()=>({success:false})}})).status,429);
  assert.equal((await issue(request,env,async()=>Response.json({iceServers:[]}))).status,503);
  assert.equal((await issue(request,env,async()=>{throw Error('offline')})).status,503);
});
