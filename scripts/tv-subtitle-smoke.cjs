// Run node scripts/tv-subtitle-smoke.cjs [width] against the Android renderer.
const assert = require("node:assert/strict");
const smoke = require("./tv-tabs-smoke.cjs");

function fixture() {
  const url = "https://opensubtitles-v3.strem.io/manifest.json";
  window.boot = Number(sessionStorage.getItem("boots")) + 1;
  sessionStorage.setItem("boots", String(window.boot));
  if (window.boot === 1) {
    localStorage.setItem("vortx.web.settings.v1", JSON.stringify({ subtitleLang: "", subtitlesMode: "always" }));
    localStorage.setItem("vortx.web.addons.v1", JSON.stringify([url]));
  }
  window.plays = [];
  window.lanternAndroidTvNative = {
    postMessage(raw) {
      const { id, operation, args: [request] } = JSON.parse(raw);
      const reply = value => this.onmessage({ data: JSON.stringify({ id, ok: true, value }) });
      if (operation === "requestAddon") {
        const path = new URL(request).pathname;
        if (request === url) return reply(JSON.stringify({
          id: "org.stremio.opensubtitlesv3", name: "OpenSubtitles v3", version: "1.0.0",
          resources: ["subtitles"], types: ["series"], catalogs: [],
        }));
        if (path.endsWith("/manifest.json")) return reply(JSON.stringify({
          id: "test", name: "Test", version: "1.0.0", types: ["series"], resources: ["meta", "stream"], catalogs: [],
        }));
        if (path.startsWith("/meta/")) return reply(JSON.stringify({
          meta: { type: "series", id: "tt90001", name: "Sample series",
            videos: [{ id: "tt90001:6:2", title: "Episode 2", season: 6, episode: 2 }] },
        }));
        if (path === "/stream/series/tt90001:6:2.json") return reply(JSON.stringify({
          streams: [{ name: "Test 1080p", url: "https://mock.invalid/episode.mp4" }],
        }));
        return reply(JSON.stringify({ subtitles: [] }));
      }
      if (operation === "play") { window.plays.push(request); return reply(true); }
      if (operation === "status") return reply({ state: "playing", durationMs: 300000, positionMs: 1000 });
      reply(operation !== "shouldOfferSetup");
    },
  };
}

async function run({ evaluate, press, waitFor, until, width }) {
  const at = selector => evaluate("document.activeElement.matches(" + JSON.stringify(selector) + ")");
  async function move(key, selector, limit = 45) {
    for (let i = 0; i < limit && !await at(selector); i++) await press(key);
    assert.ok(await at(selector), key + " missed " + selector + " and reached " +
      await evaluate("document.activeElement.outerHTML.slice(0, 128)"));
  }
  const settings = () => evaluate(`[
    document.querySelector("#subtitle-lang").value,
    document.querySelector("#subtitle-lang-tv .tv-catalog-picker-value").textContent,
    document.querySelector("[data-action=subtitles-mode].selected").dataset.mode,
  ]`);
  await waitFor("#subtitle-lang-tv");
  assert.deepEqual(await settings(), ["en", "English", "forced"], "legacy TV default");
  await move("ArrowDown", "#subtitle-lang-tv");
  await press("Enter");
  await waitFor(".tv-catalog-picker-list");
  assert.equal(await evaluate("document.activeElement.textContent"), "English");
  await press("ArrowRight");
  assert.equal(await evaluate("document.activeElement.textContent"), "Spanish");
  await press("Enter");
  assert.ok(await at("#subtitle-lang-tv"));
  await press("ArrowDown");
  await move("ArrowRight", "[data-action=subtitles-mode][data-mode=always]", 2);
  await press("Enter");
  await waitFor("[data-action=subtitles-mode][data-mode=always].selected");
  assert.deepEqual(await settings(), ["es", "Spanish", "always"]);

  // Throw away the renderer's in-memory cache, retaining only the browser profile.
  await evaluate("location.reload()");
  await until(() => evaluate("window.boot === 2 && !!document.querySelector('#subtitle-lang-tv')").catch(() => false), "cold reload");
  assert.deepEqual(await settings(), ["es", "Spanish", "always"], "saved TV preferences");
  await move("ArrowUp", "[data-nav=settings]");
  await press("ArrowLeft");
  assert.ok(await at("[data-nav=addons]"));
  await press("Enter");
  await waitFor(".addon-list");
  assert.equal(await evaluate(`Array.from(document.querySelectorAll(".addon-name"))
    .filter(node => node.textContent.includes("OpenSubtitles v3")).length`), 1);
  assert.equal(await evaluate(`document.querySelectorAll('[data-health-url="https://opensubtitles-v3.strem.io/manifest.json"]').length`), 1);

  await evaluate("location.hash = '#/detail/series/tt90001?episode=tt90001:6:2'");
  await waitFor("[data-action=toggle-sources]");
  await until(() => at("[data-action=play-best]"), "Watch on S6E2");
  await press("Enter");
  await until(() => evaluate("window.plays.length"), "native play");
  const plays = await evaluate("window.plays");
  assert.equal(plays.length, 1);
  assert.equal(plays[0].title, "Sample series · S6E2");
  assert.equal(plays[0].subtitlesMode, "always");
  assert.equal(plays[0].subtitleLang, "es");
  console.log(width, "Legacy English Forced, D-pad Spanish Always, cold reload, single OpenSubtitles v3 and S6E2 Android payload passed");
}

smoke({ fixture, hash: "#/settings", run }).catch(error => { console.error(error); process.exitCode = 1; });
