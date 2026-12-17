// After building the Android renderer, run node scripts/tv-episode-smoke.cjs [width] [--early].
// Set LANTERN_RENDERER to an extracted APK's web directory to check a previous release.
const assert = require("node:assert/strict");
const smoke = require("./tv-tabs-smoke.cjs");

function fixture() {
  const videos = Array.from({ length: 18 }, (_, i) => {
    const season = 1 + Math.floor(i / 3), episode = i % 3 + 1;
    return { id: "tt90001:" + season + ":" + episode, title: "Episode " + episode, season, episode };
  });
  window.plays = [];
  window.lanternAndroidTvNative = {
    postMessage(raw) {
      const { id, operation, args: [request] } = JSON.parse(raw);
      const reply = value => this.onmessage({ data: JSON.stringify({ id, ok: true, value }) });
      if (operation === "requestAddon") {
        const path = new URL(request).pathname;
        if (path.endsWith("/manifest.json")) return reply(JSON.stringify({
          id: "test", name: "Test", version: "1.0.0", types: ["series"], resources: ["meta", "stream"], catalogs: [],
        }));
        if (path.startsWith("/meta/")) return reply(JSON.stringify({
          meta: { type: "series", id: "tt90001", name: "Sample series", videos },
        }));
        if (path.startsWith("/stream/")) {
          // Hold the network result until both the loading UI and remote input have been checked.
          window.releaseSources = () => {
            delete window.releaseSources;
            const url = "https://mock.invalid" + path.replace(".json", ".mp4");
            reply(JSON.stringify({ streams: [{ name: "Test 1080p", url }] }));
          };
          return;
        }
        return reply("{}");
      }
      if (operation === "play") { window.plays.push(request); return reply(true); }
      if (operation === "status") return reply({ state: "playing", durationMs: 300000, positionMs: 1000 });
      reply(operation !== "shouldOfferSetup");
    },
  };
}

async function run({ evaluate, press, waitFor, until, width }) {
  const early = process.argv.includes("--early");
  const focused = () => evaluate("document.activeElement.textContent.trim().slice(0, 80)");
  const at = selector => evaluate("document.activeElement.matches(" + JSON.stringify(selector) + ")");
  const expectFocus = async selector => {
    await until(() => at(selector), "focus on " + selector + ", found " + await focused());
    assert.ok(await evaluate(`(() => {
      const node = document.activeElement, rect = node.getBoundingClientRect();
      return rect.top >= 0 && rect.bottom <= innerHeight &&
        node.contains(document.elementFromPoint(rect.left + rect.width / 2, rect.top + rect.height / 2));
    })()`), "Invisible focus on " + selector);
  };
  const moveTo = async (key, selector) => {
    for (let i = 0; i < 8 && !await at(selector); i++) {
      if (process.env.TRACE) console.log(key, await focused());
      await press(key);
    }
    assert.ok(await at(selector), key + " missed " + selector + " at " + await focused());
  };
  const watch = '[data-action="play-best"]';
  const episodes = '[data-action="close-episode"]';
  const selected = '[data-video-id="tt90001:6:2"].episode';
  await waitFor(".hero-actions .btn-primary");
  await expectFocus(".hero-actions .btn-primary");
  await moveTo("ArrowDown", "[data-season]");
  await moveTo("ArrowRight", '[data-season="6"]');
  await press("Enter");
  await waitFor('[data-season="6"].selected');
  await moveTo("ArrowDown", selected);
  await press("Enter");
  await waitFor(".hero-actions .spinner");
  const initial = await focused();
  if (!await at(watch)) {
    await evaluate("window.releaseSources()");
    await waitFor('[data-action="toggle-sources"]');
    await until(() => evaluate("document.activeElement !== document.body"), "focus after loading");
    assert.fail("Expected Watch on S6E2, got " + initial + " while loading and " + await focused() + " after");
  }
  assert.match(initial, /^Watch/);
  await expectFocus(watch);
  if (early) {
    // Two center presses during a slow request still represent a single queued start.
    await press("Enter");
    await expectFocus(watch);
    assert.match(await focused(), /Starting when ready/);
    await press("Enter");
    assert.deepEqual(await evaluate("window.plays"), []);
    await evaluate("window.releaseSources()");
  } else {
    await press("ArrowUp");
    await expectFocus(episodes);
    await evaluate("window.releaseSources()");
    await waitFor('[data-action="toggle-sources"]');
    await expectFocus(episodes);
    await press("Enter");
    await expectFocus(selected);
    await press("Enter");
    await waitFor(".hero-actions .spinner");
    await expectFocus(watch);
    await evaluate("window.releaseSources()");
    await waitFor('[data-action="toggle-sources"]');
    await expectFocus(watch);
    assert.match(await focused(), /^Watch/);
    assert.deepEqual(await evaluate("window.plays"), []);
    await press("Enter");
  }
  await until(() => evaluate("window.plays.length"), "native play");
  const plays = await evaluate("window.plays");
  assert.equal(plays.length, 1);
  assert.equal(plays[0].title, "Sample series · S6E2");
  assert.equal(plays[0].url, "https://mock.invalid/stream/series/tt90001:6:2.mp4");
  console.log(width, early ? "S6E2 queued Watch started once" :
    "S6E2 restored the exact row, honored Up to Episodes, kept Watch focused and played the selected source once");
}

module.exports = fixture;
if (require.main === module) smoke({ fixture, hash: "#/detail/series/tt90001", run }).catch(error => { console.error(error); process.exitCode = 1; });
