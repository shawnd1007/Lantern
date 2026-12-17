const assert = require("node:assert/strict");
const { test } = require("node:test");
const { mkdtemp, readFile, rm } = require("node:fs/promises");
const { tmpdir } = require("node:os");
const path = require("node:path");
const { QuickSetup, alias } = require("./quick-setup.cjs");

const KEY = "fixtureKey12345678901234567890";
const UUID = "12345678-1234-4321-8123-123456789012";
const json = (data, status = 200) => new Response(JSON.stringify(data), { status });
async function fixture(t, overrides = {}) {
  const profile = await mkdtemp(path.join(tmpdir(), "lantern-quick-"));
  t.after(() => rm(profile, { recursive: true, force: true }));
  const calls = [], manifests = [];
  // Test double for OS encryption; assert the hand-off, never use a live key or provider.
  const secure = { isEncryptionAvailable: () => true,
    encryptString: value => Buffer.from(value).map(n => n ^ 0x6d),
    decryptString: bytes => Buffer.from(bytes).map(n => n ^ 0x6d).toString() };
  const deps = {
    fetch: async (url, options) => {
      calls.push({ url, options });
      if (url.includes("real-debrid.com")) return overrides.account?.() ?? json({ type: "premium", premium: 1234 });
      return overrides.aio?.() ?? json({ success: true, data: { uuid: UUID, encryptedPassword: "encrypted-fixture" } }, 201);
    },
    requestAddon: async url => {
      manifests.push(url);
      if (overrides.manifest) return overrides.manifest(url);
      return { id: url.includes("torrentio") ? "org.torrentio" : "org.aiostreams",
        name: "Test provider", resources: ["stream"], types: ["movie"] };
    },
  };
  const setup = new QuickSetup(profile, secure, deps);
  return { setup, profile, calls, manifests, secure, deps };
}

test("requires consent and rejects URLs before making any requests", async t => {
  const { setup, calls } = await fixture(t);
  assert.ok((await setup.configure({ key: KEY })).error);
  for (const key of ["https://example.test/manifest.json", "bad", "key|extra=bad"]) {
    assert.ok((await setup.configure({ key, consent: true })).error);
  }
  assert.equal(calls.length, 0);
});

test("invalid or expired subscriptions never provision third parties", async t => {
  const { setup, calls, manifests } = await fixture(t, { account: () => json({}, 401) });
  assert.match((await setup.configure({ key: KEY, consent: true })).error, /rejected/);
  assert.equal(calls.length, 1);
  assert.equal(manifests.length, 0);
  const expired = await fixture(t, { account: () => json({ type: "free", premium: 0 }) });
  assert.match((await expired.setup.configure({ key: KEY, consent: true })).error, /premium/);
  assert.equal(expired.calls.length, 1);
});

test("one key provisions both providers and only returns credential-free aliases", async t => {
  const { setup, profile, calls, manifests, secure, deps } = await fixture(t);
  const result = await setup.configure({ key: KEY, consent: true });
  assert.deepEqual(result.results.map(r => [r.id, r.state, r.url]), [
    ["torrentio", "ready", alias("torrentio")], ["aiostreams", "ready", alias("aiostreams")],
  ]);
  assert.equal(calls[0].options.headers.Authorization, "Bearer " + KEY);
  const aio = JSON.parse(calls[1].options.body);
  assert.deepEqual(aio.config.services, [{ id: "realdebrid", enabled: true, credentials: { apiKey: KEY } }]);
  assert.equal(aio.config.presets[0].type, "stremthruStore");
  assert.equal(aio.password.length, 64);
  assert.equal(calls.every(call => call.options.redirect === "error"), true);
  assert.equal(manifests.length, 2);
  assert.ok(!JSON.stringify(result).includes(KEY));
  assert.ok(!(await readFile(path.join(profile, "quick-setup-v1.enc"))).includes(KEY));
  const nextLaunch = new QuickSetup(profile, secure, deps);
  assert.match(await nextLaunch.resolve(alias("torrentio")), /realdebrid=fixtureKey/);
  assert.match(await nextLaunch.resolve("https://lantern-quick-setup.invalid/aiostreams/stream/movie/tt123.json"), /encrypted-fixture\/stream\/movie\/tt123.json$/);
  assert.equal(await nextLaunch.resolve("https://example.test/manifest.json"), null);
  for (const path of ["unknown/manifest.json", "torrentio/configure", "torrentio/stream/movie/a%2Fb.json", "torrentio/manifest.json?key=other"]) {
    await assert.rejects(nextLaunch.resolve("https://lantern-quick-setup.invalid/" + path), /Invalid managed/);
  }
});

test("secure storage unavailable does not send the key", async t => {
  const { setup, calls, secure } = await fixture(t);
  secure.isEncryptionAvailable = () => false;
  assert.match((await setup.configure({ key: KEY, consent: true })).error, /Secure macOS storage/);
  assert.equal(calls.length, 0);
});

test("partial failure is explicit and retry reuses a previously created AIOStreams configuration", async t => {
  let offline = true;
  const { setup, calls } = await fixture(t, {
    manifest: url => {
      if (url.includes("aiostreams") && offline) throw new Error("Sensitive network URL " + KEY);
      return { id: url.includes("torrentio") ? "org.torrentio" : "org.aiostreams", name: "Provider", resources: ["stream"] };
    }
  });
  const first = await setup.configure({ key: KEY, consent: true });
  assert.deepEqual(first.results.map(x => x.state), ["ready", "unavailable"]);
  assert.ok(!JSON.stringify(first).includes(KEY));
  offline = false;
  const second = await setup.configure({ key: KEY, consent: true });
  assert.deepEqual(second.results.map(x => x.state), ["ready", "ready"]);
  assert.equal(calls.filter(x => x.url.includes("/api/v1/user")).length, 1);
});

test("AIOStreams instance policy failure leaves a working Torrentio configuration", async t => {
  const { setup } = await fixture(t, { aio: () => json({}, 403) });
  const result = await setup.configure({ key: KEY, consent: true });
  assert.equal(result.results[0].state, "ready");
  assert.equal(result.results[1].state, "unavailable");
  await assert.rejects(setup.resolve(alias("aiostreams")), /not configured/);
});
