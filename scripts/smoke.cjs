const assert = require("node:assert/strict");
const { execFile } = require("node:child_process");
const { promisify } = require("node:util");
const runFile = promisify(execFile);
const http = require("node:http");
const { readFile, writeFile } = require("node:fs/promises");
const { once } = require("node:events");
const { setTimeout: delay } = require("node:timers/promises");
const path = require("node:path");

const titleId = "lantern-fixture:movie";
const title = "The Lantern Matinee";
const fixture = {
  id: "org.lanternplayer.fixture", name: "Lantern Test Catalog", version: "1.0.0",
  resources: ["catalog", "meta", "stream", "subtitles"],
  types: ["movie"], idPrefixes: ["lantern-fixture:"],
  catalogs: [
    { type: "movie", id: "matinee", name: "Test Matinee" },
    { type: "movie", id: "tubi-fixture", name: "Tubi Movies" }
  ]
};

async function run(window, player, videoSurface, app) {
  const fixtureDir = process.env.LANTERN_TEST_FIXTURE;
  const goodVideo = await readFile(path.join(fixtureDir, "matinee.mp4"));
  const notice = await readFile(path.join(fixtureDir, "provider-notice.mp4"));
  const hls = await readFile(path.join(fixtureDir, "hls.m3u8"), "utf8");
  const segments = hls.match(/#EXTINF:[^\r\n]+\r?\nhls\d+\.ts/g);
  assert.ok(segments?.length, "the HLS fixture has media segments");
  const requests = new Set();
  const expectedQuery = "?configuration=fixture";
  let local;
  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url, local);
      const item = { id: titleId, type: "movie", name: title, releaseInfo: "2026",
        description: "A locally generated test clip with color bars and an audio tone." };
      if (url.pathname.startsWith("/guided/")) {
        const name = "AIO Metadata · Fixture";
        const common = { id: "com.aio.metadata", name, version: "1.0.0", types: ["movie", "series"] };
        const manifests = {
          "/guided/unconfigured/manifest.json": { ...common, catalogs: [], resources: [] },
          "/guided/metadata/manifest.json": { ...common, resources: ["catalog", "meta"],
            catalogs: [{ id: "guide", name: "Guided Fixture", type: "movie" }] },
          "/guided/streams/manifest.json": { id: "com.aiostreams.fixture", name: "AIOStreams · Fixture",
            version: "1.0.0", types: ["movie", "series"], resources: ["stream"], catalogs: [] },
        };
        let data = manifests[url.pathname];
        if (url.pathname === "/guided/metadata/catalog/movie/guide.json") data = { metas: [item] };
        else if (url.pathname.startsWith("/guided/metadata/meta/")) data = { meta: null };
        else if (url.pathname.startsWith("/guided/streams/stream/")) data = { streams: [] };
        if (!data) { res.writeHead(404).end(); return; }
        res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(data));
        return;
      }
      if (url.hostname === "slate.elfhosted.com" && url.pathname === "/slate.m3u8") {
        // A loopback HTTP proxy serves a playable two-minute stand-in for the provider's error HLS.
        const media = segments.join("\n").replace(/hls\d+\.ts/g, (name) => local + "/media/" + name);
        const header = hls.slice(0, hls.indexOf("#EXTINF:"));
        res.writeHead(200, { "content-type": "application/vnd.apple.mpegurl" }).end(
          header + Array(5).fill(media).join("\n#EXT-X-DISCONTINUITY\n") + "\n#EXT-X-ENDLIST\n");
        return;
      }
      if (url.pathname === "/media/provider-redirect") {
        requests.add(url.pathname);
        res.writeHead(307, { location: "http://slate.elfhosted.com/slate.m3u8?ticket=fixture" }).end();
        return;
      }
      if (url.pathname === "/media/unavailable") {
        requests.add(url.pathname);
        res.writeHead(503).end("Content unavailable");
        return;
      }
      if (["/media/matinee.mp4", "/media/opaque.mp4"].includes(url.pathname)) {
        const video = url.pathname === "/media/opaque.mp4" ? notice : goodVideo;
        requests.add(url.pathname);
        const range = /^bytes=(\d+)-(\d*)$/.exec(req.headers.range ?? "");
        if (range) {
          const start = Number(range[1]);
          const end = Math.min(range[2] ? Number(range[2]) : video.length - 1, video.length - 1);
          if (start > end) {
            res.writeHead(416, { "content-range": "bytes */" + video.length }).end();
            return;
          }
          res.writeHead(206, { "content-type": "video/mp4", "accept-ranges": "bytes",
            "content-length": end - start + 1, "content-range": "bytes " + start + "-" + end + "/" + video.length });
          res.end(video.subarray(start, end + 1));
          return;
        }
        res.writeHead(200, { "content-type": "video/mp4", "content-length": video.length, "accept-ranges": "bytes" });
        res.end(video);
        return;
      }
      if (url.pathname === "/media/matinee.srt") {
        requests.add("/media/matinee.srt");
        res.writeHead(200, { "content-type": "text/plain" }).end("1\n00:00:01,000 --> 00:00:09,000\nLantern playback test.\n");
        return;
      }
      if (/^\/media\/(hls\.m3u8|hls\d+\.ts)$/.test(url.pathname)) {
        requests.add(url.pathname);
        const file = await readFile(path.join(fixtureDir, path.basename(url.pathname)));
        const type = url.pathname.endsWith(".m3u8") ? "application/vnd.apple.mpegurl" : "video/mp2t";
        res.writeHead(200, { "content-type": type, "content-length": file.length }).end(file);
        return;
      }
      let data;
      if (url.search === expectedQuery) {
        requests.add(url.pathname);
        switch (url.pathname) {
          case "/configured/manifest.json": data = fixture; break;
          case "/configured/catalog/movie/matinee.json": data = { metas: [item] }; break;
          case "/configured/catalog/movie/tubi-fixture.json": data = { metas: [item] }; break;
          case "/configured/meta/movie/" + titleId + ".json": data = { meta: item }; break;
          case "/configured/stream/movie/" + titleId + ".json":
            data = { streams: [
              { name: "4K broken provider redirect", url: local + "/media/provider-redirect" },
              { name: "1440p unavailable", url: local + "/media/unavailable" },
              { name: "1440p provider response", url: local + "/media/opaque.mp4" },
              { name: "1080p MP4", url: local + "/media/matinee.mp4" },
              { name: "720p HLS", url: local + "/media/hls.m3u8" }
            ] };
            break;
          case "/configured/subtitles/movie/" + titleId + ".json":
            data = { subtitles: [{ id: "fixture-subtitle", lang: "eng", url: local + "/media/matinee.srt" }] };
            break;
        }
      }
      if (!data) {
        res.writeHead(404).end();
        return;
      }
      res.writeHead(200, { "content-type": "application/json" }).end(JSON.stringify(data));
    } catch {
      res.writeHead(500).end();
    }
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  local = "http://127.0.0.1:" + server.address().port;
  const previousProxy = process.env.http_proxy;
  const previousNoProxy = process.env.no_proxy;
  process.env.http_proxy = local;
  process.env.no_proxy = "127.0.0.1";

  const evaluate = (code) => window.webContents.executeJavaScript(code);
  async function until(label, test, timeout = 15000) {
    const deadline = Date.now() + timeout;
    while (Date.now() < deadline) {
      if (await test()) return;
      await delay(150);
    }
    throw new Error("Timed out: " + label);
  }
  try {
    if (await evaluate('window.lantern?.guided === true')) {
      await until("fresh Guided profile opens setup", () => evaluate('document.querySelector(".guided-setup h1")?.textContent === "Set up Lantern"'));
      assert.ok(await evaluate(`document.querySelector('a[href="https://aiometadata.elfhosted.com/configure"]') &&
        document.querySelector('a[href="https://aiostreams.elfhosted.com/stremio/configure"]') &&
        document.querySelector('[data-guided-finish]').disabled`));
      const submit = (kind, endpoint) => evaluate(`(() => {
        const form = document.querySelector('[data-guided-form="${kind}"]');
        form.querySelector('input').value = ${JSON.stringify(local + endpoint)};
        form.requestSubmit(); return true;
      })()`);
      await submit("metadata", "/guided/unconfigured/manifest.json");
      await until("wizard rejects the unconfigured metadata manifest", () => evaluate(
        'document.querySelector("[data-guided-form=metadata] [role=alert]")?.textContent.includes("enable a catalog")'));
      await submit("metadata", "/guided/streams/manifest.json");
      await until("wizard rejects the wrong add-on", () => evaluate(
        'document.querySelector("[data-guided-form=metadata] [role=alert]")?.textContent.includes("generated by AIOMetadata")'));
      assert.ok(await evaluate('!(localStorage.getItem("vortx.web.addons.v1") ?? "").includes("/guided/")'));
      await submit("metadata", "/guided/metadata/manifest.json");
      await until("wizard stores the configuration", () => evaluate('!!document.querySelector("[data-guided-ready=metadata]")'));
      window.webContents.reload();
      await until("partial setup survives restart without completing", () => evaluate(
        '!!document.querySelector("[data-guided-ready=metadata]") && document.querySelector("[data-guided-finish]")?.disabled'));
      await submit("streams", "/guided/streams/manifest.json");
      await until("both validated add-ons unlock the finish action", () => evaluate('document.querySelector("[data-guided-finish]")?.disabled === false'));
      await evaluate('document.querySelector("[data-guided-finish]").click()');
      await until("finish opens Home", () => evaluate('location.hash === "#/" && !document.querySelector(".guided-setup")'));
      console.log("Guided smoke test connected two synthetic add-ons, rejected invalid links, and resumed setup after reload.");
    }
    await evaluate('location.hash = "#/addons"');
    await until("add-on manager", () => evaluate('!!document.querySelector("#addon-form")'), 30000);
    if (await evaluate('window.lantern?.guided === true')) {
      assert.ok(await evaluate('!!document.querySelector("#main a[href=\\\"#/setup\\\"]")'));
    }
    const manifestUrl = local + "/configured/manifest.json" + expectedQuery;
    await evaluate('document.querySelector("#addon-url").value = ' + JSON.stringify(manifestUrl) +
      '; document.querySelector("#addon-form").requestSubmit()');
    await until("add-on installed", () => evaluate('document.querySelector(".addon-list")?.textContent.includes("Lantern Test Catalog")'));
    assert.ok(requests.has("/configured/manifest.json"));
    assert.ok(await evaluate('typeof require === "undefined" && typeof window.lantern.play === "function"'));
    const addonImage = await window.webContents.capturePage();
    await writeFile(path.join(fixtureDir, "addons.png"), addonImage.toPNG());

    await evaluate('document.querySelector("[data-nav=home]").click()');
    await until("add-on catalog in Home", () => evaluate('!!Array.from(document.querySelectorAll("a")).find(a => a.href.includes("lantern-fixture"))'), 25000);
    await until("installed Tubi feed appears in the services picker", () => evaluate(
      '!!document.querySelector("[data-service-select] option[value=tubi]")'));
    await evaluate(`(() => { const picker = document.querySelector('[data-service-select]');
      picker.value = 'tubi'; picker.dispatchEvent(new Event('change')); return true; })()`);
    await until("selecting a service loads that installed provider feed", () => evaluate(
      `!!document.querySelector('[aria-label="Tubi Movies"] a.poster')`));
    await evaluate('Array.from(document.querySelectorAll("a")).find(a => a.href.includes("lantern-fixture")).click()');
    await until("ranked Watch button", () => evaluate('!!document.querySelector("[data-action=play-best] span")?.textContent.includes("4K")'));
    assert.ok(requests.has("/configured/catalog/movie/matinee.json"));
    assert.ok(requests.has("/configured/meta/movie/" + titleId + ".json"));
    assert.ok(requests.has("/configured/stream/movie/" + titleId + ".json"));
    await delay(400);
    const detailImage = await window.webContents.capturePage();
    await writeFile(path.join(fixtureDir, "title.png"), detailImage.toPNG());

    await evaluate('document.querySelector("[data-action=toggle-library]").click()');
    assert.ok(await evaluate('document.querySelector("[data-action=toggle-library]").textContent.includes("On Watchlist")'));
    window.showInactive();
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("ranked MP4 opened after the ElfHosted HLS redirect and the other failed sources", () => evaluate(
      'document.querySelector("[data-native-action=pause]")?.disabled === false && ' +
      'document.querySelector("[data-native-source]")?.textContent === "Source 4 of 5"'));
    assert.ok(requests.has("/media/provider-redirect"));
    assert.ok(requests.has("/media/unavailable"));
    assert.ok(requests.has("/media/opaque.mp4"));
    assert.ok(requests.has("/media/matinee.mp4"));
    await until("English plays even though the French audio track is marked default", () =>
      player.status().tracks.some(track => track.type === "audio" && track.lang === "eng" && track.selected));
    async function embeddedBounds() {
      const result = await videoSurface.inspect(player.current?.child.pid);
      if (!result.startsWith("visible ")) return null;
      return result.slice(8).split(" ").map(Number);
    }
    await until("mpv draws in an actual child window owned by Lantern", async () => {
      const bounds = await embeddedBounds();
      return bounds?.[0] > 600 && bounds?.[1] > 300 &&
        Math.abs(bounds[0] - bounds[2]) < 3 && Math.abs(bounds[1] - bounds[3]) < 3;
    });
    const originalBounds = await embeddedBounds();
    window.setSize(1100, 760);
    await until("embedded video follows a resized window", async () => {
      const bounds = await embeddedBounds();
      return bounds?.[0] < originalBounds[0] && Math.abs(bounds[0] - bounds[2]) < 3 &&
        Math.abs(bounds[1] - bounds[3]) < 3;
    });
    await evaluate('document.querySelector("[data-native-action=fullscreen]").click()');
    await until("fullscreen state and embedded video", async () => window.isFullScreen() && !!(await embeddedBounds()));
    await until("fullscreen controls hide and the native video fills the window", async () => {
      const hidden = await evaluate('document.querySelector("#player").classList.contains("lantern-controls-hidden")');
      if (!hidden) return false;
      const bounds = await embeddedBounds();
      const height = await evaluate('Math.round(innerHeight * devicePixelRatio)');
      return bounds && Math.abs(bounds[1] - height) < 3;
    }, 7000);
    await evaluate('document.querySelector("[data-native-video]").dispatchEvent(new PointerEvent("pointermove", { bubbles: true, clientX: 100, clientY: 100 }))');
    await until("mouse movement restores fullscreen controls", () => evaluate('!document.querySelector("#player").classList.contains("lantern-controls-hidden")'));
    await until("fullscreen controls hide again after the mouse stops", () => evaluate('document.querySelector("#player").classList.contains("lantern-controls-hidden")'), 7000);
    await evaluate('document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }))');
    await until("Escape exits fullscreen and keeps the player open", async () =>
      !window.isFullScreen() && !(await evaluate('document.querySelector("#player").matches(".hidden, .lantern-controls-hidden")')));
    const videoFrame = path.join(fixtureDir, "decoded-video.png");
    assert.ok(await player.command(["screenshot-to-file", videoFrame, "video"]));
    const frame = await readFile(videoFrame);
    assert.ok(frame.length > 5000, "mpv wrote a decoded video frame");
    const chrome = await window.webContents.capturePage();
    await writeFile(path.join(fixtureDir, "player-controls.png"), chrome.toPNG());
    const appFrame = path.join(fixtureDir, "embedded-player.png");
    window.setAlwaysOnTop(true);
    try {
      await delay(600);
      const hwnd = window.getNativeWindowHandle().readBigUInt64LE();
      await runFile("powershell.exe", ["-NoProfile", "-ExecutionPolicy", "Bypass", "-File",
        path.join(__dirname, "Capture-TestWindow.ps1"), "-WindowHandle", String(hwnd), "-OutputPath", appFrame],
        { windowsHide: true, timeout: 8000 });
    } finally {
      window.setAlwaysOnTop(false);
    }
    await until("MP4 decode and progress", () => player.current?.position > 1 && player.current?.duration > 15);
    await until("add-on subtitle loaded", () => requests.has("/media/matinee.srt"));
    await until("audio and subtitle selectors populate", () => evaluate(
      '!document.querySelector("[data-native-audio]").disabled && !document.querySelector("[data-native-subtitles]").disabled'));
    await evaluate('const s = document.querySelector("[data-native-subtitles]"); s.selectedIndex = 1; s.dispatchEvent(new Event("change")); true');
    await until("subtitle selection applies to mpv", () => player.status().tracks.some(t => t.type === "sub" && t.selected));
    await evaluate('const size = document.querySelector("[data-native-subtitle-size]"); size.value = "1.4"; ' +
      'size.dispatchEvent(new Event("input")); size.dispatchEvent(new Event("change")); true');
    await until("subtitle size changes in mpv", async () => (await player.request(["get_property", "sub-scale"])).data === 1.4);
    assert.equal(await evaluate('document.querySelector("[data-native-subtitle-size-output]").value'), "140%");
    const french = player.status().tracks.find(track => track.type === "audio" && track.lang === "fra");
    assert.ok(french, "alternate audio is present");
    await evaluate('const a = document.querySelector("[data-native-audio]"); a.value = ' +
      JSON.stringify(String(french.id)) + '; a.dispatchEvent(new Event("change")); true');
    await until("manual audio selection still works", () => player.status().tracks.some(t => t.id === french.id && t.type === "audio" && t.selected));
    await evaluate('const v = document.querySelector("[data-native-volume]"); v.value = "72"; v.dispatchEvent(new Event("input")); true');
    await until("volume control applies to mpv", () => player.status().volume === 72);
    assert.ok(requests.has("/media/matinee.mp4"));
    await evaluate('document.querySelector("[data-native-action=pause]").click()');
    await delay(300);
    const pausedPosition = player.current.position;
    await delay(650);
    assert.ok(Math.abs(player.current.position - pausedPosition) < 0.25, "Pause keeps position still");
    await evaluate('document.querySelector("[data-native-action=fwd10]").click()');
    await until("relative seek", () => player.current?.position > 9);
    await evaluate('const p = document.querySelector("[data-native-position]"); p.value = "14"; p.dispatchEvent(new Event("change")); true');
    await until("timeline seek", () => Math.abs(player.current?.position - 14) < 1);
    const oldPid = player.current.child.pid;
    await evaluate('document.querySelector("[data-native-action=close]").click()');
    await until("return to detail", () => evaluate('document.querySelector("#player").classList.contains("hidden")'));
    await until("native child leaves after playback closes", async () => (await videoSurface.inspect(oldPid)) === "none");
    await until("resume action", () => evaluate('document.querySelector("[data-action=play-best]")?.textContent.includes("Resume")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("resumed MP4 and enabled Next source control", async () =>
      player.current?.loaded && player.current?.position > 8 &&
      await evaluate('document.querySelector("[data-native-action=next-source]")?.disabled === false'));
    assert.equal((await player.request(["get_property", "sub-scale"])).data, 1.4, "subtitle size carries to the next playback");
    await until("new playback returns to English", () =>
      player.status().tracks.some(track => track.type === "audio" && track.lang === "eng" && track.selected));
    player.current.child.kill();
    await until("an unexpected mpv exit switches to HLS without a click", async () => player.current?.loaded &&
      requests.has("/media/hls.m3u8") && await evaluate('document.querySelector("[data-native-source]").textContent === "Source 5 of 5"'));
    await evaluate('document.querySelector("[data-native-action=close]").click()');
    await until("return from resumed playback", () => evaluate('document.querySelector("#player").classList.contains("hidden")'));

    await evaluate('location.hash = "#/library"');
    await until("the Library shows local progress, Watchlist and history", () => evaluate(
      '["rail-cw", "rail-local-watchlist", "rail-local-history"].every(id => document.getElementById(id)) && ' +
      'document.querySelector(".playback-history").textContent.includes("The Lantern Matinee")'));
    window.webContents.reload();
    await until("Watchlist and history survive a reload without signing in", () => evaluate(
      'document.querySelector(".playback-history a") && document.querySelector("[aria-labelledby=rail-local-watchlist] .card-wrap")'));
    await evaluate('document.querySelector(".playback-history a").click()');
    await until("history opens the saved title", () => evaluate('!!document.querySelector("[data-action=toggle-sources]")'));

    await evaluate('document.querySelector("[data-action=toggle-sources]").click()');
    await until("manual HLS source", () => evaluate('Array.from(document.querySelectorAll("button")).some(b => b.textContent.includes("720p HLS"))'));
    await evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("720p HLS")).click()');
    await until("HLS plays in the embedded child", async () =>
      player.current?.loaded && requests.has("/media/hls.m3u8") && !!(await embeddedBounds()));
    assert.ok([...requests].some((url) => /^\/media\/hls\d+\.ts$/.test(url)));
    await evaluate('window.lantern.seekTo(23.4).then(() => true)');
    await until("a completed movie earns the green watched check", () => evaluate(
      'document.querySelector("#player").classList.contains("hidden") && ' +
      'document.querySelector("#detail-host .watched-badge")?.textContent.includes("Watched")'));
    await evaluate('location.hash = "#/library"');
    await until("completed movie stays in history after leaving Continue Watching", () => evaluate(
      'document.querySelector(".playback-history .watched-badge") && !document.getElementById("rail-cw")'));
    await evaluate('location.hash = "#/settings"');
    await until("Windows sleep action defaults to closing Lantern", () => evaluate(
      '!!document.querySelector("[data-timer-action=close].selected")'));
    await evaluate('document.querySelector("[data-timer-action=sleep-displays]").click()');
    window.webContents.reload();
    await until("display sleep preference survives a reload", () => evaluate(
      '!!document.querySelector("[data-timer-action=sleep-displays].selected")'));
    await evaluate('location.hash = "#/library"');
    await until("history is available after returning from Settings", () => evaluate('!!document.querySelector(".playback-history a")'));
    await evaluate('document.querySelector(".playback-history a").click()');
    await until("completed title can be replayed", () => evaluate('!!document.querySelector("[data-action=play-best]")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("replay starts without a saved resume", () => player.current?.loaded && player.current.position < 5);
    const armEndTimer = '(() => { const timer = document.querySelector("[data-native-sleep]"); ' +
      'timer.value = "end"; return timer.dispatchEvent(new Event("change")); })()';
    await evaluate(armEndTimer);
    await until("end-of-video timer is armed to sleep displays", () => evaluate(
      'window.lantern.status().then(s => s.sleep.option === "end" && s.sleep.action === "sleep-displays")'));
    let displaySleepRequested = false;
    videoSurface.sleepDisplays = () => {
      displaySleepRequested = !player.current || player.current.ended;
    };
    await evaluate('window.lantern.seekTo(22).then(() => true)');
    await until("display sleep follows playback shutdown and Lantern stays open", () => displaySleepRequested && evaluate(
      'document.querySelector("#player").classList.contains("hidden")'));
    await evaluate('location.hash = "#/settings"');
    await until("close action is available", () => evaluate('!!document.querySelector("[data-timer-action=close]")'));
    await evaluate('document.querySelector("[data-timer-action=close]").click(); location.hash = "#/library"');
    await until("history is available again", () => evaluate('!!document.querySelector(".playback-history a")'));
    await evaluate('document.querySelector(".playback-history a").click()');
    await until("replay is available after display sleep", () => evaluate('!!document.querySelector("[data-action=play-best]")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("replay starts after display sleep", () => player.current?.loaded && !player.current.ended);
    await evaluate(armEndTimer);
    await until("end-of-video timer is armed to close Lantern", () => evaluate(
      'window.lantern.status().then(s => s.sleep.option === "end" && s.sleep.action === "close")'));
    const quit = once(app, "before-quit");
    await evaluate('window.lantern.seekTo(22).then(() => true)');
    await Promise.race([quit, delay(15000).then(() => { throw Error("The sleep option did not close Lantern."); })]);
    assert.equal(player.status().state, "idle", "playback stops before the app starts quitting");

    console.log("Windows smoke test passed: source fallback, fullscreen controls, local history and Watchlist, English audio, subtitle size, and sleep timer.");
  } finally {
    if (previousProxy === undefined) delete process.env.http_proxy;
    else process.env.http_proxy = previousProxy;
    if (previousNoProxy === undefined) delete process.env.no_proxy;
    else process.env.no_proxy = previousNoProxy;
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
}

module.exports = { run };
