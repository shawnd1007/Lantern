const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const {createSetup} = require("./quick-setup.cjs");
for (const provider of ["realdebrid","torbox"]) test(provider + " scopes playback and keeps the provider key out of responses", async t => {
  const dir = fs.mkdtempSync(require("node:path").join(require("node:os").tmpdir(),"lantern-setup-"));
  t.after(() => fs.rmSync(dir,{recursive:true,force:true}));
  const key = require("node:crypto").randomBytes(20).toString("hex");
  const api = createSetup(dir, {isEncryptionAvailable:()=>true, encryptString:s=>Buffer.from(s), decryptString:b=>b.toString()}, async (url, init) => {
    if (init?.headers.Authorization) {
      assert.equal(new URL(url).hostname,provider === "torbox" ? "api.torbox.app" : "api.real-debrid.com");
      return {type:"premium",success:true,data:{id:1}};
    }
    if (init?.body) {
      assert.equal(JSON.parse(init.body).config.services[0].id,provider);
      return {success:true,data:{uuid:"a".repeat(36),encryptedPassword:"test"}};
    }
    if (url.includes("/stream/")) return {streams:[{url:"https://torrentio.strem.fun/resolve/"+key}]};
    return {id:url.includes("torrentio")?"torrentio":"aiostreams",resources:["stream"]};
  });
  const binding = {scope:"a".repeat(64),revision:"b".repeat(64)};
  const result = await api.configure({...binding,input:{provider,key,consent:true}});
  assert.deepEqual(result.results.map(r=>r.state),["ready","ready"]);
  const data = await api.resolve({...binding,url:result.results[0].url.replace("manifest.json","stream/movie/tt1.json")});
  assert.ok(!JSON.stringify([result,data]).includes(key));
  const input = {...binding,url:data.streams[0].url};
  assert.ok(api.playback(input).url.endsWith(key));
  assert.throws(()=>api.playback({...input,scope:"c".repeat(64)}));
  api.retire(binding);
  assert.throws(()=>api.playback(input));
});
