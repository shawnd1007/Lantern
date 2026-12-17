// Run against an Android renderer with node scripts/phone-smoke.cjs 390.
const assert = require("node:assert/strict");
const { setTimeout: delay } = require("node:timers/promises");
const smoke = require("./tv-tabs-smoke.cjs");
const episode = require("./tv-episode-smoke.cjs");

function install() {
  window.lanternAndroidNative = window.lanternAndroidTvNative;
  delete window.lanternAndroidTvNative;
  const library = Array.from({ length: 42 }, (_, i) => ({
    id: "tt" + (90001 + i), type: i % 2 ? "series" : "movie", name: "Example " + i,
  }));
  localStorage.setItem("vortx.web.library.v1", JSON.stringify(library));
  window.boots = Number(sessionStorage.getItem("boots")) + 1;
  sessionStorage.setItem("boots", window.boots);
}

async function run({ evaluate, waitFor, until, width, cdp }) {
  const tap = async (selector, hold = 55) => {
    await waitFor(selector);
    const point = await evaluate(`(() => {
      const node = document.querySelector(${JSON.stringify(selector)});
      if (!node.closest(".tabbar")) node.scrollIntoView({ block: "center" });
      const r = node.getBoundingClientRect();
      const x = r.left + r.width / 2, y = r.top + r.height / 2;
      return node.contains(document.elementFromPoint(x,y)) && { x, y };
    })()`);
    assert.ok(point, "Unreachable " + selector);
    await cdp("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [point] });
    await delay(hold);
    await cdp("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await delay(80);
  };
  const tabs = "Array.from(document.querySelectorAll('.tab'))";
  await waitFor("#subtitle-lang");
  assert.equal(await evaluate("document.querySelector('#subtitle-lang').options.length"), 28);
  assert.equal(await evaluate("document.querySelector('#subtitle-lang').value"), "en");
  await waitFor("[data-mode=forced].selected");
  await waitFor("[data-bg=oled].selected");
  await evaluate("const lang=document.querySelector('#subtitle-lang'); lang.value='es'; lang.dispatchEvent(new Event('change'))");
  await tap("[data-mode=always]");
  await tap("[data-bg=warm]");
  await evaluate("location.reload()");
  await until(() => evaluate("window.boots===2 && !!document.querySelector('#subtitle-lang')").catch(() => false), "restart");
  await waitFor("[data-mode=always].selected");
  await waitFor("[data-bg=warm].selected");
  assert.equal(await evaluate("document.querySelector('#subtitle-lang').value"), "es");
  await tap("[data-nav=addons]");
  await waitFor(".addon-name");
  assert.equal(await evaluate("Array.from(document.querySelectorAll('.addon-name')).filter(n=>n.textContent.includes('OpenSubtitles v3')).length"), 1);
  await tap("[data-nav=library]");
  await waitFor(".library-card");
  await evaluate("window.scrollTo(0,document.body.scrollHeight)");
  await waitFor(".library-tile:nth-child(42)");
  await tap(".library-tile:last-child a", 600);
  await waitFor(".ctx-menu");
  assert.equal(await evaluate("location.hash"), "#/library");
  await evaluate("window.lanternAndroidBack()");
  assert.equal(await evaluate("!!document.querySelector('.ctx-menu')"), false);
  await tap(".library-tile:last-child a");
  await waitFor(".episode");
  await evaluate("window.lanternAndroidBack()");
  await waitFor(".library-tile:nth-child(42)");
  assert.ok(await evaluate("document.querySelector('.library-tile:last-child').getBoundingClientRect().bottom <= innerHeight"));
  await tap("[data-library-type=series]");
  await tap("[data-library-sort]");
  await evaluate("location.reload()");
  await until(() => evaluate("window.boots===3 && !!document.querySelector('.library-card')").catch(() => false), "Library restart");
  assert.equal(await evaluate("document.querySelectorAll('.library-card').length"), 21);
  await waitFor('[data-library-sort][aria-pressed="true"]');
  await tap(".library-card");
  await tap('[data-season="6"]');
  const selected = '.episode[data-video-id="tt90001:6:2"]';
  await tap(selected);
  await waitFor(".hero-actions .spinner");
  await evaluate("window.lanternAndroidBack()");
  await waitFor(selected);
  await tap(selected);
  await tap("[data-action=play-best]");
  await tap("[data-action=play-best]");
  assert.deepEqual(await evaluate("window.plays"), []);
  await evaluate("window.releaseSources()");
  await until(() => evaluate("window.plays.length"), "native play");
  const plays = await evaluate("window.plays");
  assert.equal(plays.length, 1);
  assert.equal(plays[0].title, "Sample series · S6E2");
  assert.equal(plays[0].subtitleLang, "es");
  assert.equal(plays[0].subtitlesMode, "always");
  await tap("[data-phone-options]");
  await waitFor('[data-phone-options][aria-expanded="true"]');
  await evaluate("window.lanternAndroidBack()");
  await waitFor('[data-phone-options][aria-expanded="false"]');
  await tap('.lantern-playback-back');
  await tap("[data-nav=library]");
  for (const [w,h] of [[width,width*2],[width*2,width]]) {
    await cdp("Emulation.setDeviceMetricsOverride", {width:w,height:h,mobile:true,deviceScaleFactor:2});
    await delay(100);
    assert.equal(await evaluate(tabs+".length"),8);
    assert.ok(await evaluate(tabs+".every(t=>{const r=t.getBoundingClientRect(); return r.left>=0 && r.right<=innerWidth+1 && r.height>=44 && r.bottom<=innerHeight+1})"));
  }
  await tap("[data-nav=settings]");
  await waitFor("#subtitle-lang");
  for (const [boot, mode, expected] of [[4, "off", "off"], [5, "always", "forced"]]) {
    await evaluate(`localStorage.setItem("vortx.web.settings.v1", JSON.stringify({
      subtitleLang: "", subtitlesMode: "${mode}", background: "warm"
    })); location.reload()`);
    await until(() => evaluate("window.boots===" + boot + " && !!document.querySelector('#subtitle-lang')").catch(() => false), "upgrade");
    await waitFor("[data-mode=" + expected + "].selected");
    await waitFor("[data-bg=warm].selected");
    assert.equal(await evaluate("document.querySelector('#subtitle-lang').value"), "en");
  }
  console.log(width, "phone touch, menu, Library restore, subtitle migration, OpenSubtitles, queued Watch and player Options passed");
}

async function browse({ evaluate, waitFor, until, width, cdp }) {
  await waitFor(".featured .btn-primary");
  for (const [tab, ready] of Object.entries({
    home: "#rail-body-1 a.poster", discover: "#discover-grid a.poster", genres: ".genre-section a.poster",
    services: ".streaming-directory-card", library: ".library-page", search: "#search-input",
    addons: "#addon-url", settings: "#subtitle-lang",
  })) {
    const point = await evaluate(`(() => {
      const r = document.querySelector('[data-nav=${tab}]').getBoundingClientRect();
      return { x: r.left + r.width / 2, y: r.top + r.height / 2 };
    })()`);
    await cdp("Input.dispatchTouchEvent", { type: "touchStart", touchPoints: [point] });
    await cdp("Input.dispatchTouchEvent", { type: "touchEnd", touchPoints: [] });
    await waitFor(ready);
    await delay(70);
    if (tab === "search") {
      await evaluate("document.getElementById('search-input').focus()");
      await cdp("Input.insertText", { text: "Fixture" });
      await waitFor("#search-series a.poster");
    }
    if (tab === "discover" || tab === "search") {
      const grid = tab === "discover" ? "#discover-grid" : "#search-results";
      await evaluate("window.scrollTo(0,document.documentElement.scrollHeight)");
      await until(() => evaluate(`document.querySelectorAll('${grid} a.poster').length >= ${tab === "discover" ? 67 : 134}`), tab + " pagination");
    }
    const clipped = await evaluate(`Array.from(document.querySelectorAll("#main button,#main input,#main select,#main a.chip"))
      .filter(n => {const r=n.getBoundingClientRect();return r.width && !n.closest(".rail,.catalog-switch") &&
        (r.left < -1 || r.right > innerWidth+1);}).map(n=>n.id||n.textContent.trim()).slice(0,5)`);
    assert.deepEqual(clipped, [], tab + " clipped controls " + clipped);
  }
  console.log(width, "all eight tabs reachable, Discover and Search loaded more results");
}

const fixture = `function(){(${episode})();(${install})();}`;
smoke({ phone: true, fixture, hash: "#/settings", run })
  .then(() => smoke({ phone: true, fixture: `function(){(${smoke.installFixture})();(${install})();}`, run: browse }))
  .catch(error => { console.error(error); process.exitCode = 1; });
