const fs = require("node:fs");
const path = require("node:path");
const { randomBytes } = require("node:crypto");
const origin = "https://lantern-quick-setup.invalid/";
const hosted = "https://aiostreams.elfhosted.com";
const valid = value => typeof value === "string" && /^[a-f0-9]{64}$/.test(value);

async function json(url, init = {}) {
  const response = await fetch(url, { ...init, redirect: "error", signal: AbortSignal.timeout(15000) });
  if (!response.ok) throw Error("Unavailable");
  let size = 0;
  const parts = [];
  for await (const chunk of response.body) {
    size += chunk.length;
    if (size > 12 * 1024 * 1024) throw Error("Oversized response");
    parts.push(chunk);
  }
  return JSON.parse(Buffer.concat(parts).toString("utf8"));
}

function createSetup(directory, storage, send = json) {
  const links = new Map();
  const playback = input => {
    if (!input.url.startsWith(origin + "play/")) return input;
    const link = links.get(input.url);
    if (!link || input.scope !== link.scope || input.revision !== link.revision || !fs.existsSync(file(link)))
      throw Error("Playback registration expired");
    return {...input, url:link.url};
  };
  const file = ({scope, revision}) => {
    if (!valid(scope) || !valid(revision)) throw Error("Invalid registration");
    return path.join(directory, "managed-" + scope + "-" + revision);
  };
  function read(args) {
    return JSON.parse(storage.decryptString(fs.readFileSync(file(args))));
  }
  async function configure(args) {
    const { input, previous, revision } = args;
    const { key, provider } = input;
    if (input.consent !== true || !["realdebrid","torbox"].includes(provider) ||
        typeof key !== "string" || !/^[A-Za-z0-9_-]{16,256}$/.test(key) || previous === revision)
      return { error: "Check your key and confirm permission." };
    const tb = provider === "torbox";
    try {
      const dest = file(args);
      if (!storage.isEncryptionAvailable() || storage.decryptString(storage.encryptString("probe")) !== "probe")
        return { error: "Secure storage is unavailable." };
      const user = await send(tb ? "https://api.torbox.app/v1/api/user/me" : "https://api.real-debrid.com/rest/1.0/user",
        { headers: { Authorization: "Bearer " + key } });
      if (tb ? !(user.success === true && user.data?.id) : user.type !== "premium" || user.premium === 0)
        return { error: "Check your key and subscription." };
      const state = {provider, key, bases:{}};
      let old;
      if (previous) try { old = read({...args, revision:previous}); } catch {}
      const results = await Promise.all(["torrentio","aiostreams"].map(async id => {
        try {
          let base = "https://torrentio.strem.fun/" + provider + "=" + key + "/";
          if (id === "aiostreams") {
            if (old?.provider === provider && old.key === key && old.bases[id]) base = old.bases[id];
            else {
              const config = {
                services:[{id:provider, enabled:true, credentials:{apiKey:key}}],
                presets:[{type:"stremthruStore",instanceId:"lantern-library",enabled:true,
                  options:{name:"Debrid Library",resources:["stream","catalog","meta"],timeout:7000}}],
                formatter:{id:"prism"},sortCriteria:{global:[{key:"cached",direction:"desc"}]}
              };
              const reply = await send(hosted + "/api/v1/user", {method:"POST",
                headers:{"Content-Type":"application/json"},
                body:JSON.stringify({config,password:randomBytes(32).toString("hex")})});
              const {uuid, encryptedPassword:password} = reply.data;
              if (!reply.success || !/^[a-f0-9-]{36}$/i.test(uuid) || typeof password !== "string" ||
                  !password || password.length > 4096 || /^\.{1,2}$/.test(password)) throw Error();
              base = hosted + "/stremio/" + uuid + "/" + encodeURIComponent(password) + "/";
            }
          }
          const manifest = await send(base + "manifest.json");
          if (!(manifest.id + " " + manifest.name).toLowerCase().replace(/[^a-z0-9]/g,"").includes(id) ||
              !manifest.resources.some(r => (r.name ?? r) === "stream")) throw Error();
          state.bases[id] = base;
          return {id, state:"ready", url:origin + id + "/manifest.json"};
        } catch { return {id,state:"unavailable"}; }
      }));
      if (Object.keys(state.bases).length)
        fs.writeFileSync(dest, storage.encryptString(JSON.stringify(state)), {flag:"wx"});
      return {results};
    } catch { return {error:"Connection failed. Check your key and try again."}; }
  }
  async function resolve(args) {
    try {
      const match = /^https:\/\/lantern-quick-setup\.invalid\/(torrentio|aiostreams)\/(manifest\.json|(?:catalog|meta|stream|subtitles)\/[\w-]+\/[^?#\\]+\.json)$/.exec(args.url);
      if (!match || /%(?:2f|5c|25)|(?:^|\/)(?:\.|%2e){1,2}(?:\/|$)/i.test(args.url)) throw Error();
      const state = read(args);
      const base = state.bases[match[1]];
      if (!base || !new URL(match[2],base).href.startsWith(base)) throw Error();
      const data = await send(base + match[2]);
      if (Array.isArray(data.streams)) {
        for (const stream of data.streams) {
          if (typeof stream?.url !== "string" || !stream.url.startsWith("https://")) continue;
          if (!stream.url.includes(state.key) && !stream.url.includes(base)) continue;
          const alias = origin + "play/" + randomBytes(32).toString("hex");
          links.set(alias, {scope:args.scope,revision:args.revision,url:stream.url});
          if (links.size > 2048) links.delete(links.keys().next().value);
          stream.url = alias;
        }
      }
      const payload = JSON.stringify(data);
      if (payload.includes(state.key) || payload.includes(base)) throw Error();
      return data;
    } catch { throw Error("Managed add-on unavailable."); }
  }
  return {configure, resolve, playback, retire(args) { fs.rmSync(file(args), {force:true}); return true; }};
}
module.exports = {createSetup};
