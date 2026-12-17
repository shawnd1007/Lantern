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
const { installedUrls, installQuickSetupAddons, loadInstalledAddons } = await import("./store.ts");
const { CINEMETA_URL } = await import("./addon.ts");
const { openSubtitles } = await import("./openSubtitles.ts");
const a = "https://lantern-quick-setup.invalid/torrentio/manifest.json";
const b = "https://lantern-quick-setup.invalid/aiostreams/manifest.json";
const manual = "https://example.test/manifest.json";
function bridge(fail) {
  globalThis.lantern = { platform: "macos", requestAddon: async url => {
    if (url === fail) throw new Error("test outage");
    return { id: url, name: "Fixture", resources: ["stream"], types: ["movie"] };
  } };
}
test("fresh Mac has only built-in metadata and subtitles, then registers opaque aliases", async () => {
  data.clear(); bridge();
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
  assert.deepEqual((await loadInstalledAddons()).map(x => x.transportUrl), [CINEMETA_URL, openSubtitles.transportUrl]);
  assert.equal((await installQuickSetupAddons([a, b], () => true)).length, 2);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, a, b]);
  assert.equal((await loadInstalledAddons()).length, 4);
});
test("retry replaces only managed aliases and preserves independent add-ons and settings", async () => {
  data.set("vortx.web.addons.v1", JSON.stringify([CINEMETA_URL, manual, a, b]));
  data.set("unrelated-profile-data", "keep");
  bridge(b);
  const ready = await installQuickSetupAddons([a, b], () => true);
  assert.deepEqual(ready.map(x => x.transportUrl), [a]);
  assert.deepEqual(installedUrls(), [CINEMETA_URL, manual, a]);
  assert.equal(data.get("unrelated-profile-data"), "keep");
});
test("rejects non-managed links and interrupted registration", async () => {
  data.clear(); bridge();
  await assert.rejects(installQuickSetupAddons([manual], () => true), /Invalid managed/);
  let current = true;
  globalThis.lantern.requestAddon = async () => { current = false; return { id: "x", name: "Fixture" }; };
  await assert.rejects(installQuickSetupAddons([a], () => current), /interrupted/);
  assert.deepEqual(installedUrls(), [CINEMETA_URL]);
});
