// Run after node scripts/build-renderer.cjs --mode android
//   node scripts/tv-tabs-smoke.cjs [CSS viewport width, default 960]
// Set CHROME_PATH to use another Chromium executable. No live accounts or catalogs.
const { createServer } = require("node:http");
const { readFile, mkdtemp, rm } = require("node:fs/promises");
const { tmpdir } = require("node:os");
const { join, extname } = require("node:path");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { setTimeout: delay } = require("node:timers/promises");
const assert = require("node:assert/strict");

const renderer = process.env.LANTERN_RENDERER || join(__dirname, "../webapp/dist");
const width = Number(process.argv.slice(2).find(arg => !arg.startsWith("--")) || 960);
const mime = { ".html": "text/html", ".js": "text/javascript", ".css": "text/css", ".svg": "image/svg+xml" };

function installFixture() {
  localStorage.setItem("vortx.web.addons.v1", JSON.stringify(Array.from({ length: 10 },
    (_, i) => "https://mock.invalid/" + i + "/manifest.json")));
  const types = ["movie", "series"];
  const manifest = {
    id: "com.linvo.cinemeta", name: "Cinemeta", version: "1.0.0", types, resources: ["catalog"],
    catalogs: types.map(type => ({ type, id: "top", name: "Popular", extraSupported: ["search", "skip", "genre"] })),
  };
  function items(type, offset) {
    return Array.from({ length: Math.min(36, 67 - offset) }, (_, i) => ({
      type, id: "tt" + ((type === "movie" ? 10000 : 20000) + offset + i), name: "Fixture " + type + " " + (offset + i),
      releaseInfo: String(new Date().getFullYear()), imdbRating: "7.6", poster: location.origin + "/favicon.svg",
    }));
  }
  localStorage.setItem("vortx.web.cw.v1", JSON.stringify(items("movie", 0).slice(0, 4).map((item, i) =>
    ({ ...item, resumeId: item.id, updatedAt: Date.now() - i, position: 30, duration: 100 }))));
  window.lanternAndroidTvNative = {
    postMessage(raw) {
      const { id, operation, args: [request] } = JSON.parse(raw);
      let value = null;
      if (operation === "shouldOfferSetup") value = false;
      if (operation === "requestAddon") {
        const url = new URL(request);
        const offset = Number(url.pathname.match(/skip=(\d+)/)?.[1] || 0);
        value = JSON.stringify(url.hostname === "mock.invalid"
          ? { ...manifest, id: url.pathname, name: "Add-on " + url.pathname.split("/")[1], catalogs: [] }
          : url.pathname.endsWith("/manifest.json") ? manifest
          : { metas: items(url.pathname.split("/")[2], offset) });
      }
      if (operation === "requestServiceCatalog") {
        const { type, offset = 0 } = request;
        value = { country: "US", items: items(type, offset), nextOffset: offset === 0 ? 36 : undefined };
      }
      setTimeout(() => this.onmessage({ data: JSON.stringify({ id, ok: true, value }) }), 5);
    },
  };
}

const rendererServer = fixture => createServer(async (req, res) => {
  const url = new URL(req.url, "http://localhost");
  const name = url.pathname === "/" ? "/index.html" : url.pathname;
  if (!/^\/[a-zA-Z0-9./_-]+$/.test(name) || name.includes("..")) return res.writeHead(404).end();
  try {
    const data = await readFile(join(renderer, name));
    res.writeHead(200, { "Content-Type": mime[extname(name)], "Content-Security-Policy": "img-src 'self' data:; connect-src 'self'" });
    res.end(name === "/index.html" ? data.toString().replace("<script", "<script>(" + fixture + ")()</script><script") : data);
  } catch { res.writeHead(404).end(); }
});

async function until(test, description) {
  for (let i = 0; i < 100; i++) {
    const result = await test();
    if (result) return result;
    await delay(50);
  }
  throw Error("Timed out waiting for " + description);
}

async function main({ fixture = installFixture, hash = "#/", run, phone = false } = {}) {
  const server = rendererServer(fixture);
  const profile = await mkdtemp(join(tmpdir(), "lantern-tabs-"));
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const origin = "http://127.0.0.1:" + server.address().port;
  const chrome = spawn(process.env.CHROME_PATH || "C:/Program Files/Google/Chrome/Application/chrome.exe", [
    "--headless", "--disable-gpu", "--no-first-run", "--disable-background-networking", "--disable-default-apps",
    "--remote-debugging-port=0", "--user-data-dir=" + profile, "about:blank",
  ], { windowsHide: true, stdio: "ignore" });
  let socket;
  try {
    await once(chrome, "spawn");
    const portFile = await until(() => readFile(join(profile, "DevToolsActivePort"), "utf8").catch(() => ""), "Chrome");
    const url = "http://127.0.0.1:" + parseInt(portFile) + "/json/list";
    const page = await until(async () => (await (await fetch(url)).json()).find(p => p.type === "page"), "blank tab");
    socket = new WebSocket(page.webSocketDebuggerUrl);
    await once(socket, "open");
    let id = 0;
    const pending = new Map();
    const errors = [];
    socket.onmessage = ({ data }) => {
      const result = JSON.parse(data);
      if (result.method === "Runtime.exceptionThrown") errors.push(result.params.exceptionDetails.exception?.description ?? result.params.exceptionDetails.text);
      pending.get(result.id)?.(result);
      pending.delete(result.id);
    };
    function cdp(method, params) {
      return new Promise((resolve, reject) => {
        pending.set(++id, result => result.error ? reject(result.error) : resolve(result.result));
        socket.send(JSON.stringify({ id, method, params }));
      });
    }
    async function evaluate(expression) {
      const result = await cdp("Runtime.evaluate", { expression, returnByValue: true });
      if (result.exceptionDetails) throw new Error(result.exceptionDetails.exception?.description || result.exceptionDetails.text);
      return result.result.value;
    }
    async function press(key) {
      const keyCode = { ArrowDown: 40, ArrowUp: 38, ArrowRight: 39, ArrowLeft: 37, Enter: 13 }[key];
      for (const type of ["keyDown", "keyUp"]) {
        await cdp("Input.dispatchKeyEvent", { type, key, code: key, windowsVirtualKeyCode: keyCode, nativeVirtualKeyCode: keyCode });
      }
      await delay(32);
    }
    await cdp("Emulation.setDeviceMetricsOverride", phone
      ? { width, height: Math.round(width * 2), deviceScaleFactor: 2, mobile: true }
      : { width, height: Math.round(width * 9 / 16), deviceScaleFactor: 1920 / width, mobile: false });
    if (phone) await cdp("Emulation.setTouchEmulationEnabled", { enabled: true });
    await cdp("Runtime.enable");
    await cdp("Page.navigate", { url: origin + "/" + hash });
    const waitFor = selector => until(() => evaluate("!!document.querySelector(" + JSON.stringify(selector) + ")"), selector);
    if (run) {
      await run({ evaluate, press, waitFor, until, width, cdp });
      assert.deepEqual(errors, []);
      return;
    }
    await waitFor(".featured .btn-primary");
    const background = () => evaluate("getComputedStyle(document.documentElement).getPropertyValue('--bg').trim()");
    assert.equal(await background(), "#000000", "Android TV should start in OLED Black");
    const step = async key => {
      if (key) await press(key);
      const state = await evaluate("(" + focusInfo + ")()");
      if (process.env.TRACE) console.log(key, state.label, state.scroll, state.count);
      assert.ok(state.visible, key + " hid focus " + JSON.stringify(state));
      return state;
    };
    async function walk(direction, stop) {
      for (let i = 1; i <= 120; i++) {
        const state = await step(direction);
        if (stop(state)) return { ...state, steps: i };
        assert.ok(!state.same, direction + " stuck on " + JSON.stringify(state));
      }
      assert.fail(direction + " did not reach its destination");
    }
    async function toTab(tab) {
      let state = await step();
      if (!state.nav) state = await walk("ArrowUp", s => s.nav);
      assert.equal(state.nav, tab, "Up should return to " + tab);
      assert.equal(state.scroll, 0, "Up should expose the top of " + tab);
      return state;
    }
    async function roundTrip(tab, target, expectedCount) {
      await toTab(tab);
      const end = await walk("ArrowDown", s => s.same);
      assert.ok(end.scroll > 0 && !end.nav, tab + " did not scroll");
      assert.ok(await evaluate("document.activeElement.matches('" + target + "')"), "Wrong final section " + JSON.stringify(end));
      if (end.tile) assert.ok(end.lastRow, tab + " missed the final row");
      if (expectedCount) assert.equal(end.count, expectedCount, tab + " paging");
      const top = await toTab(tab);
      assert.ok(top.steps >= 3, tab + " skipped content on Up");
      if (end.tile) {
        const first = await walk("ArrowDown", s => s.tile);
        const key = first.hasLeft ? "ArrowLeft" : "ArrowRight";
        const neighbor = await step(key);
        assert.ok(neighbor.tile && !neighbor.same && neighbor.sameRow, tab + " could not move sideways");
        const back = await step(key === "ArrowRight" ? "ArrowLeft" : "ArrowRight");
        assert.equal(back.label, first.label, tab + " did not return to the same card");
        if (tab === "home") {
          await step("ArrowUp");
          await waitFor(".card-remove:focus");
          assert.equal((await step("ArrowDown")).label, first.label);
          await evaluate("localStorage.removeItem('vortx.web.cw.v1')");
        }
      } else {
        assert.ok(!(await step("ArrowDown")).nav, tab + " could not re-enter content");
      }
      await toTab(tab);
      console.log(width, tab, target, end.steps - 1, "down,", top.steps, "up,", end.count, "titles");
    }
    for (const [name, selector, target, count] of [
      ["home", "#rail-body-1 a.poster", "#rail-body-1 a.poster"],
      ["discover", "#discover-grid a.poster", "#discover-grid a.poster", 67],
      ["genres", ".genre-section a.poster", "#genre-western a.poster"],
      ["services", ".streaming-directory-card", ".streaming-directory-card"],
      ["library", ".library-page"],
      ["search", "#search-tv", "#search-series a.poster", 134],
      ["addons", "#addon-url", ".addon-card:last-child button"],
      ["settings", ".profile-chip", ".settings-page .inline-link"],
    ]) {
      if (name !== "home") {
        await walk("ArrowRight", state => state.nav === name);
        await press("Enter");
      }
      await waitFor(selector);
      await delay(100);
      if (name === "library") {
        await require("./tv-library-scenario.cjs")({ evaluate, press, step, toTab, waitFor, width });
        continue;
      }
      if (name === "search") {
        if ((await step()).nav) await step("ArrowDown");
        await waitFor("#search-tv:focus");
        await press("Enter");
        await waitFor(".tv-catalog-search-form input:focus");
        await cdp("Input.insertText", { text: "Fixture" });
        await press("Enter");
        await waitFor("#search-related a.poster");
      }
      await roundTrip(name, target, count);
      if (name === "settings") {
        assert.ok(await evaluate("!!document.querySelector('[data-bg=oled].selected')"), "OLED Black selected by default");
        let state = await walk("ArrowDown", s => s.bg);
        for (const bg of ["warm", "oled"]) {
          if (state.bg !== bg) await step(bg === "oled" ? "ArrowRight" : "ArrowLeft");
          await press("Enter");
          await waitFor("[data-bg=" + bg + "].selected:focus");
          state = await step();
          assert.equal(await background(), bg === "oled" ? "#000000" : "#15120e");
        }
        await toTab(name);
        console.log(width, "Settings retained focus after changing from OLED Black to Warm and back");
      }
      if (name === "genres" || name === "services") {
        await walk("ArrowDown", s => name === "genres" ? s.more : s.tile);
        await press("Enter");
        await waitFor("[data-catalog-grid] a.poster");
        await roundTrip(name, "[data-catalog-grid] a.poster", name === "genres" ? 134 : 67);
      }
    }
    assert.deepEqual(errors, []);
  } finally {
    socket?.close();
    if (chrome.pid && chrome.exitCode == null) {
      const exited = once(chrome, "exit");
      chrome.kill();
      await exited;
    }
    server.close();
    await rm(profile, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 });
  }
}

function focusInfo() {
  const el = document.activeElement;
  const previous = window.lastFocus;
  window.lastFocus = el;
  const r = el.getBoundingClientRect();
  const nav = el.dataset.nav;
  const boundary = el.closest(".genre-section") ? ".genre-board-head" : ".brandbar";
  const top = nav ? 0 : document.querySelector(boundary).getBoundingClientRect().bottom;
  return {
    nav, same: el === previous, bg: el.dataset.bg, tile: el.matches(".poster, .streaming-directory-card"), more: el.matches(".catalog-more"),
    hasLeft: el.previousElementSibling?.offsetTop === el.offsetTop,
    sameRow: previous?.closest(".rail") && previous.closest(".rail") === el.closest(".rail") ||
      previous?.parentNode === el.parentNode && previous.offsetTop === el.offsetTop,
    lastRow: r.bottom > el.parentNode.lastElementChild.getBoundingClientRect().top,
    y: Math.round(r.top), scroll: Math.round(scrollY), count: document.querySelectorAll("#main a.poster").length,
    visible: r.top >= top - 1 && r.bottom <= innerHeight + 1 && r.left >= -1 && r.right <= innerWidth + 1 &&
      el.contains(document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2)),
    label: (el.closest(".rail-section")?.id || "") + "/" + (nav || el.id || el.dataset.tvKey ||
      el.getAttribute("href") || el.dataset.url || el.dataset.action || el.name || el.className),
  };
}

module.exports = main;
module.exports.installFixture = installFixture;
if (require.main === module) main().catch(error => { console.error(error); process.exitCode = 1; });
