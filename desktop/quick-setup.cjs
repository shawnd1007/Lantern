"use strict";
const { randomBytes, createHash } = require("node:crypto");
const { readFile, writeFile, rename, rm } = require("node:fs/promises");
const path = require("node:path");
const { requestAddon } = require("./transport.cjs");

const ALIAS_ORIGIN = "https://lantern-quick-setup.invalid";
const RD_USER = "https://api.real-debrid.com/rest/1.0/user";
const TORRENTIO = "https://torrentio.strem.fun";
const AIO = "https://aiostreams.elfhosted.com";
const IDS = ["torrentio", "aiostreams"];
const alias = id => ALIAS_ORIGIN + "/" + id + "/manifest.json";

function cleanKey(value) {
  const key = typeof value === "string" ? value.trim() : "";
  // Do not accept URL delimiters, control characters or a pasted manifest.
  if (!/^[A-Za-z0-9_-]{16,256}$/.test(key)) throw new Error("Enter a Real-Debrid API key, not an add-on link.");
  return key;
}

async function providerJson(fetcher, url, options = {}) {
  const response = await fetcher(url, {
    ...options, redirect: "error", signal: AbortSignal.timeout(15000),
    headers: { Accept: "application/json", ...options.headers },
  });
  if (!response.ok) {
    await response.body?.cancel();
    return { status: response.status };
  }
  // Limit even malicious or unexpectedly large successful bodies.
  const reader = response.body?.getReader();
  if (!reader) throw new Error("Empty response.");
  const chunks = [];
  let size = 0;
  for (;;) {
    const { value, done } = await reader.read();
    if (done) break;
    if ((size += value.byteLength) > 2 * 1024 * 1024) {
      await reader.cancel();
      throw new Error("Response was too large.");
    }
    chunks.push(value);
  }
  return { status: response.status, data: JSON.parse(Buffer.concat(chunks, size).toString("utf8")) };
}

function torrentioManifest(key) {
  return TORRENTIO + "/realdebrid=" + encodeURIComponent(key) + "/manifest.json";
}

// AIOStreams complements Torrentio with the user's own debrid library, not a
// second copy of Torrentio. The public instance may disallow some presets.
function aioConfig(key) {
  return {
    services: [{ id: "realdebrid", enabled: true, credentials: { apiKey: key } }],
    presets: [{ type: "stremthruStore", instanceId: "lantern-library", enabled: true,
      options: { name: "Debrid Library", resources: ["stream", "catalog", "meta"], timeout: 7000 } }],
    formatter: { id: "prism" },
    sortCriteria: { global: [{ key: "cached", direction: "desc" }] },
  };
}

function validManifest(manifest, id) {
  return manifest && typeof manifest.id === "string" && typeof manifest.name === "string" &&
    [manifest.id, manifest.name].some(v => v.toLowerCase().replace(/[^a-z0-9]/g, "").includes(id)) &&
    Array.isArray(manifest.resources) && manifest.resources.some(r => r === "stream" || r?.name === "stream");
}

function validProviderUrl(value, id) {
  try {
    const u = new URL(value);
    return u.origin === (id === "torrentio" ? TORRENTIO : AIO) && !u.username && !u.password &&
      !u.search && !u.hash && u.pathname.endsWith("/manifest.json");
  } catch { return false; }
}

class QuickSetup {
  constructor(profile, safeStorage, dependencies = {}) {
    this.file = path.join(profile, "quick-setup-v1.enc");
    this.safeStorage = safeStorage;
    this.fetch = dependencies.fetch || globalThis.fetch;
    this.getManifest = dependencies.requestAddon || ((url, timeout) => requestAddon(url, timeout, { sameOrigin: true }));
    this.current = null;
    this.busy = false;
  }

  async read() {
    if (this.current) return this.current;
    try {
      if (!this.safeStorage.isEncryptionAvailable()) return null;
      const value = JSON.parse(this.safeStorage.decryptString(await readFile(this.file)));
      if (value.version !== 1 || typeof value.keyHash !== "string" || !value.urls ||
        IDS.some(id => value.urls[id] && !validProviderUrl(value.urls[id], id))) return null;
      this.current = value;
      return value;
    } catch { return null; }
  }

  async save(value) {
    const temporary = this.file + "." + randomBytes(8).toString("hex");
    try {
      const encrypted = this.safeStorage.encryptString(JSON.stringify(value));
      await writeFile(temporary, encrypted, { mode: 0o600, flag: "wx" });
      await rename(temporary, this.file);
      this.current = value;
    } finally { await rm(temporary, { force: true }).catch(() => {}); }
  }

  async configure(input) {
    if (this.busy) return { error: "Setup is already running." };
    this.busy = true;
    try {
      if (input?.consent !== true) return { error: "Confirm that Lantern may configure the two providers." };
      let key;
      try { key = cleanKey(input.key); } catch (error) { return { error: error.message }; }
      if (!this.safeStorage.isEncryptionAvailable()) return { error: "Secure macOS storage is unavailable. No key was sent." };
      let account;
      try {
        const checked = await providerJson(this.fetch, RD_USER, { headers: { Authorization: "Bearer " + key } });
        if ([401, 403].includes(checked.status)) return { error: "Real-Debrid rejected this key. Check it and try again." };
        account = checked.data;
      } catch { return { error: "Real-Debrid is unavailable. Try again later." }; }
      if (!account) return { error: "Real-Debrid is unavailable. Try again later." };
      if (account.type !== "premium" || (Number.isFinite(account.premium) && account.premium <= 0)) {
        return { error: "This account does not have an active premium subscription." };
      }

      const keyHash = createHash("sha256").update(key).digest("hex");
      const previous = await this.read();
      const same = previous?.keyHash === keyHash;
      const urls = {};
      const results = await Promise.all(IDS.map(async id => {
        let candidate;
        try {
          candidate = same ? previous.urls[id] : undefined;
          if (id === "torrentio") candidate = torrentioManifest(key);
          if (id === "aiostreams" && !candidate) {
            const created = await providerJson(this.fetch, AIO + "/api/v1/user", {
              method: "POST", headers: { "Content-Type": "application/json" },
              body: JSON.stringify({ config: aioConfig(key), password: randomBytes(32).toString("hex") }),
            });
            const { uuid, encryptedPassword } = created.data?.data ?? {};
            if (created.data?.success !== true ||
              !/^[a-f0-9-]{36}$/i.test(uuid ?? "") ||
              typeof encryptedPassword !== "string" || !encryptedPassword || encryptedPassword.length > 4096) {
              return { id, state: "unavailable", message: "AIOStreams did not accept automatic configuration. The instance may restrict it." };
            }
            candidate = AIO + "/stremio/" + encodeURIComponent(uuid) + "/" + encodeURIComponent(encryptedPassword) + "/manifest.json";
          }
          if (!validProviderUrl(candidate, id)) throw new Error("Invalid configured endpoint.");
          // Keep a successfully created AIO configuration for safe retry, even if its manifest is temporarily offline.
          urls[id] = candidate;
          const manifest = await this.getManifest(candidate, 15000);
          if (!validManifest(manifest, id)) throw new Error("Missing stream resource.");
          return { id, state: "ready", url: alias(id) };
        } catch {
          return { id, state: "unavailable", message: id === "torrentio" ?
            "Torrentio could not be verified. Try again later." : "AIOStreams could not be verified. Try again later." };
        }
      }));
      if (!Object.keys(urls).length) return { results };
      try { await this.save({ version: 1, keyHash, urls }); }
      catch { return { error: "Could not save the configuration securely. No add-ons were installed." }; }
      return { results };
    } catch { return { error: "Setup could not be completed. Try again." }; }
    finally { this.busy = false; }
  }

  async resolve(value) {
    let u;
    try { u = new URL(value); } catch { return null; }
    if (u.hostname !== "lantern-quick-setup.invalid") return null;
    if (u.origin !== ALIAS_ORIGIN || u.username || u.password || u.search || u.hash ||
      /(?:%2f|%5c|%00)/i.test(u.pathname)) throw new Error("Invalid managed provider request.");
    const match = /^\/(torrentio|aiostreams)\/(manifest\.json|(?:catalog|meta|stream|subtitles)\/.+\.json)$/.exec(u.pathname);
    if (!match) throw new Error("Invalid managed provider request.");
    const state = await this.read();
    const configured = state?.urls[match[1]];
    if (!configured || !validProviderUrl(configured, match[1])) throw new Error("Provider is not configured.");
    const target = new URL(configured);
    target.pathname = target.pathname.replace(/\/manifest\.json$/, "/") + match[2];
    return target.href;
  }

  async request(url, timeout) {
    const target = await this.resolve(url);
    return target ? this.getManifest(target, timeout) : requestAddon(url, timeout);
  }
}

module.exports = { QuickSetup, alias, aioConfig, cleanKey, torrentioManifest };
