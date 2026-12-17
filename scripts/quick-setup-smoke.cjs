// Run after building the Android renderer. Add --slow for a real 23-second provider delay.
const assert = require("node:assert/strict");
const { setTimeout: delay } = require("node:timers/promises");
const smoke = require("./tv-tabs-smoke.cjs");
const phone = Number(process.argv[2]) < 900;

function fixture(phone) {
  window.attempts = 0;
  window.ready = 0;
  window.latency = 30;
  window[phone ? "lanternAndroidNative" : "lanternAndroidTvNative"] = {
    postMessage(raw) {
      const { id, operation, args } = JSON.parse(raw);
      let value = null, wait = 5;
      if (operation === "shouldOfferSetup") value = true;
      if (operation === "requestAddon") {
        const url = new URL(args[0]);
        const name = url.hostname.endsWith(".invalid") ? url.pathname.split("/")[1] : "Cinemeta";
        value = JSON.stringify({ id: name, name, resources: ["stream"], types: ["movie"] });
      }
      if (operation === "configureQuickSetup") {
        window.attempts++;
        if (!args[0].consent || !args[0].key || !args[1] || !args[3]) throw new Error("Missing setup arguments");
        wait = window.latency;
        value = { results: ["torrentio", "aiostreams"].map((id, index) =>
          index < window.ready ? { id, state: "ready", url: "https://lantern-quick-setup.invalid/" + id + "/manifest.json" }
            : { id, state: "unavailable", message: "Try again later." }) };
      }
      setTimeout(() => this.onmessage({ data: JSON.stringify({ id, ok: true, value }) }), wait);
    },
  };
}

async function run({ evaluate, press, waitFor, until, cdp, width }) {
  await waitFor("#quick-key");
  const key = "document.querySelector('#quick-key')";
  const consent = "document.querySelector('[data-quick-consent]')";
  const submit = "document.querySelector('[data-quick-setup] button')";
  const enter = key + ".value='syntheticExample_123456';";
  const click = selector => evaluate("document.querySelector(" + JSON.stringify(selector) + ").click()");
  assert.equal(await evaluate(consent + ".checked"), false);
  assert.equal(await evaluate(key + ".type"), "password");
  assert.ok(await evaluate("document.body.scrollWidth <= innerWidth"));
  if (phone) {
    assert.equal(await evaluate("document.querySelector('.quick-setup a').href"), "https://real-debrid.com/apitoken");
    for (const [w,h] of [[1024,768],[768,1024],[width,width*2]]) {
      await cdp("Emulation.setDeviceMetricsOverride", { width:w, height:h, deviceScaleFactor:2, mobile:true });
      assert.ok(await evaluate("document.body.scrollWidth <= innerWidth"));
    }
    await evaluate(enter + submit + ".click()");
    assert.equal(await evaluate("attempts"), 0);
    await click("[data-quick-consent]");
  } else {
    await until(() => evaluate("document.activeElement.id === 'quick-key'"), "TV API key focus");
    await press("ArrowDown");
    assert.ok(await evaluate("document.activeElement.matches('[data-quick-consent]')"));
    await press("Enter");
    await press("ArrowDown");
    assert.ok(await evaluate("document.activeElement.matches('[data-quick-setup] button')"));
  }
  assert.ok(await evaluate(consent + ".checked"));
  for (const count of [0,1,2]) {
    const slow = count === 1 && process.argv.includes("--slow");
    await evaluate("ready=" + count + ";latency=" + (slow ? 23000 : 40) + ";" + enter + submit + ".click();" + submit + ".click()");
    assert.equal(await evaluate(key + ".value.length"), 0);
    if (slow) await delay(22500);
    await waitFor(".quick-results:not([hidden])");
    assert.equal(await evaluate("attempts"), count + 1);
    assert.equal(await evaluate("document.querySelectorAll('.quick-ready').length"), count);
    assert.equal(await evaluate("document.querySelector('[data-quick-finish]').disabled"), count === 0);
    assert.equal(await evaluate("JSON.stringify(localStorage).includes('syntheticExample')"), false);
  }
  await click("[data-quick-finish]");
  await until(() => evaluate("location.hash === '#/'"), "home");
  await evaluate("location.hash='#/addons'");
  await waitFor(".addons-head a");
  assert.equal(await evaluate("document.querySelectorAll('[data-action=remove-addon]').length"), 2);
  await click(".addons-head a");
  await waitFor("#quick-key");
  await evaluate(enter + consent + ".click(); ready=0; latency=200;" + submit + ".click(); window.lanternAndroidBack()");
  await delay(350);
  assert.ok(await evaluate("location.hash==='#/' && Object.values(localStorage).some(v=>v.includes('aiostreams'))"));
  await evaluate("location.reload()");
  await waitFor(".home-browse");
  assert.equal(await evaluate("!!document.querySelector('#quick-key')"), false);
  await evaluate("location.hash='#/setup'");
  await waitFor("#quick-key");
  await click("[data-quick-advanced]");
  await waitFor("[data-guided-form]");
  assert.equal(await evaluate("!!document.querySelector('.guided-setup img')"), false);
  await click("[data-guided-later]");
  await waitFor(".home-browse");
  await evaluate("window.oldPage=true;localStorage.clear();localStorage.setItem('vortx.web.addons.v1',JSON.stringify(['https://manual.invalid/manifest.json'])); location.reload()");
  await until(() => evaluate("!window.oldPage && !!document.querySelector('.home-browse')"), "manual upgrade");
  assert.equal(await evaluate("location.hash"), "#/");
  console.log(width, "Quick Setup passed", process.argv.includes("--slow") ? "including 23-second delay" : "");
}
smoke({ fixture: "function(){(" + fixture + ")(" + phone + ")}", phone, run })
  .catch(error => { console.error(error); process.exitCode = 1; });
