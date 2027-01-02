import test from "node:test";
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { fileURLToPath } from "node:url";
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const candidate = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(candidate))) return { url: candidate.href, shortCircuit: true };
  }
  return next(specifier, context);
} });
const data = new Map();
globalThis.localStorage = { getItem: key => data.get(key) ?? null,
  setItem: (key, value) => data.set(key, String(value)), removeItem: key => data.delete(key) };
globalThis.sessionStorage = { getItem: () => null };
globalThis.document = { documentElement: { dataset: {}, style: { setProperty() {}, removeProperty() {} } } };
const { installedUrls, installQuickSetupAddons, loadInstalledAddons, exportBackup, removeAddon,
  registerAddonsSyncPusher, beginQuickSetup, setNativeAccountProjection, blockNativeAccountProjection } = await import("./store.ts");
const { activeProfileId, setActiveProfile, addProfile } = await import("./profiles.ts");
const { CINEMETA_URL } = await import("./addon.ts");
const { openSubtitles } = await import("./openSubtitles.ts");
const a = "https://lantern-quick-setup.invalid/torrentio/manifest.json";
const b = "https://lantern-quick-setup.invalid/aiostreams/manifest.json";
const manual = "https://example.test/manifest.json";
function bridge(fail) {
  globalThis.lantern = { platform: "android", configureQuickSetup: async () => ({}), requestAddon: async url => {
    if (url === fail) throw new Error("test outage");
    return { id: url, name: "Fixture", resources: ["stream"], types: ["movie"] };
  } };
}
test("fresh Android keeps metadata and subtitles and registers opaque aliases once", async () => {
  data.clear(); bridge();
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
  assert.deepEqual((await loadInstalledAddons()).map(x => x.transportUrl), [CINEMETA_URL, openSubtitles.transportUrl]);
  assert.equal((await installQuickSetupAddons([a, b], () => true)).length, 2);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b]);
  assert.equal((await loadInstalledAddons()).length, 4);
  await installQuickSetupAddons([a, a, b], () => true);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b]);
  assert.doesNotMatch(exportBackup(), /lantern-quick-setup/);
});
test("retry replaces only managed aliases and preserves independent add-ons and settings", async () => {
  data.set("vortx.web.addons.v1", JSON.stringify([CINEMETA_URL, manual]));
  data.set("unrelated-profile-data", "keep");
  bridge(b);
  const ready = await installQuickSetupAddons([a, b], () => true);
  assert.deepEqual(ready.map(x => x.transportUrl), [a]);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, manual, a]);
  assert.equal(data.get("unrelated-profile-data"), "keep");
  assert.ok(exportBackup().includes(manual));
  assert.doesNotMatch(exportBackup(), /lantern-quick-setup/);
});
test("rejects non-managed links and interrupted registration", async () => {
  data.clear(); bridge();
  await assert.rejects(installQuickSetupAddons([manual], () => true), /Invalid managed/);
  let current = true;
  globalThis.lantern.requestAddon = async () => { current = false; return { id: "x", name: "Fixture" }; };
  await assert.rejects(installQuickSetupAddons([a], () => current), /interrupted/);
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
});
test("profile switches isolate aliases, retire pending registration and never sync removals", async () => {
  data.clear(); bridge();
  const changes = [];
  registerAddonsSyncPusher(hint => changes.push(hint));
  await installQuickSetupAddons([a], () => true);
  const id = activeProfileId(), attempt = beginQuickSetup();
  addProfile("Second", "X");
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
  await assert.rejects(installQuickSetupAddons([b], () => true, attempt), /interrupted/);
  setActiveProfile(id);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a]);
  removeAddon(a);
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
  assert.deepEqual(changes, []);
});
test("disabled subtitles stay disabled and restricted profiles cannot install", async () => {
  data.clear(); bridge();
  const id = activeProfileId();
  const profile = { id, binding: "test", settings: { disabledAddons: [openSubtitles.transportUrl] } };
  setNativeAccountProjection({ scope: "test", profiles: [profile], addonsByProfile: {}, addonOrderByProfile: {} });
  await installQuickSetupAddons([a], () => true);
  assert.deepEqual((await loadInstalledAddons()).map(x => x.transportUrl), [CINEMETA_URL, a]);
  profile.kids = true;
  assert.deepEqual(installedUrls(), []);
  await assert.rejects(installQuickSetupAddons([b], () => true), /interrupted/);
  blockNativeAccountProjection("test");
  await assert.rejects(installQuickSetupAddons([a], () => true), /interrupted/);
  setNativeAccountProjection(null);
});

test("Usenet can be added, retried and removed independently of Real-Debrid", async () => {
  data.clear(); bridge();
  const news = "https://lantern-quick-setup.invalid/usenet/manifest.json";
  await installQuickSetupAddons([a, b], () => true);
  const rd = beginQuickSetup();
  const attempt = beginQuickSetup(true);
  assert.notEqual(attempt.scope, rd.scope);
  await assert.rejects(installQuickSetupAddons([news], () => true, rd), /Invalid managed/);
  await installQuickSetupAddons([news], () => true, attempt);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b, news]);
  assert.doesNotMatch(exportBackup(), /lantern-quick-setup/);
  bridge(news);
  assert.equal((await installQuickSetupAddons([news], () => true, beginQuickSetup(true))).length, 0);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b, news]);
  const id = activeProfileId();
  addProfile("News test", "N");
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
  setActiveProfile(id);
  removeAddon(news);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b]);
  assert.equal(beginQuickSetup().previous, rd.previous);
  assert.equal(beginQuickSetup(true).previous, "");
});
