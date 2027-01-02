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
const seriesId = "lantern-fixture:series";
const series = { id: seriesId, type: "series", name: "Lantern Episodes", videos: [1, 2].map(season => ({
  id: seriesId + ":" + season + ":1", title: "Season " + season + " premiere", season, episode: 1,
})) };
const fixture = {
  id: "org.lanternplayer.fixture", name: "Lantern Test Catalog", version: "1.0.0",
  resources: ["catalog", "meta", "stream", "subtitles"],
  types: ["movie", "series"], idPrefixes: ["lantern-fixture:"],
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
      if (["/media/theatrical.srt", "/media/extended.srt", "/media/missing.srt"].includes(url.pathname)) {
        requests.add(url.pathname);
        if (url.pathname === "/media/missing.srt") { res.writeHead(404).end(); return; }
        const dialogue = url.pathname === "/media/extended.srt" ? "Extended cut." : "Theatrical cut.";
        res.writeHead(200, { "content-type": "text/plain" }).end("1\n00:00:00,000 --> 00:00:23,000\n" + dialogue + "\n");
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
          case "/configured/meta/series/" + seriesId + ".json": data = { meta: series }; break;
          case "/configured/stream/series/" + series.videos[0].id + ".json":
            data = { streams: [{ name: "1080p", url: local + "/media/matinee.mp4?episode=1",
              subtitles: [{ lang: "eng", label: "English (Forced)", url: local + "/media/theatrical.srt" }] }] }; break;
          case "/configured/stream/series/" + series.videos[1].id + ".json":
            data = { streams: [{ name: "1080p", url: local + "/media/matinee.mp4?episode=2" }] }; break;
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
            data = { subtitles: [
              { id: "theatrical", lang: "eng", releaseName: "Theatrical cut", url: local + "/media/theatrical.srt" },
              { id: "extended", lang: "eng", releaseName: "Extended cut", url: local + "/media/extended.srt" },
              { id: "missing", lang: "eng", releaseName: "Unavailable cut", url: local + "/media/missing.srt" },
            ] };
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
      const advanced = async () => {
        await until("provider choice opens", () => evaluate('!!document.querySelector("[data-provider=torbox]")'));
        await evaluate('document.querySelector("[data-provider=torbox]").click()');
        assert.ok(await evaluate('document.querySelector("[data-recipient]").textContent === "TorBox"'));
        await evaluate('document.querySelector("[data-quick-advanced]").click()');
      };
      await advanced();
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
      await advanced();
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
    assert.equal(await evaluate('!!document.querySelector("[data-native-action=next-episode]")'), false);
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
    if (process.env.LANTERN_TEST_SKIP_SCREEN_CAPTURE !== "1") {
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
    }
    await until("MP4 decode and progress", () => player.current?.position > 1 && player.current?.duration > 15);
    await evaluate('document.querySelector("[aria-controls=playback-options]").click()');
    assert.ok(await evaluate('document.querySelector("[data-native-subtitles]").checkVisibility()'));
    const aspectMode = (value) => evaluate(`(() => {
      const control = document.querySelector("[data-native-aspect]");
      control.value = "${value}"; control.dispatchEvent(new Event("change"));
    })()`);
    await aspectMode("zoom");
    await until("Zoom fills the frame", async () => (await player.request(["get_property", "panscan"])).data === 1);
    await aspectMode("fit");
    await until("Fit restores the frame", async () => (await player.request(["get_property", "panscan"])).data === 0);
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
    const subtitleOptions = () => evaluate(`Array.from(document.querySelector("[data-native-subtitles]").options,
      option => ({ label: option.textContent, value: option.value }))`);
    await until("both English cuts appear by release name", async () => {
      const options = await subtitleOptions();
      return ["Theatrical cut", "Extended cut", "Unavailable cut"].every(cut => options.some(o => o.label.includes(cut)));
    });
    const cuts = await subtitleOptions();
    const selectSubtitle = async (value) => {
      await until("the subtitle picker is ready", () => evaluate('document.querySelector("[data-native-subtitles]")?.disabled === false'));
      return evaluate(`(() => {
        const picker = document.querySelector("[data-native-subtitles]");
        picker.value = ${JSON.stringify(value)};
        picker.dispatchEvent(new Event("change")); return true;
      })()`);
    };
    const mpvProperty = async (property) => (await player.request(["get_property", property])).data;
    assert.ok(![...requests].some(url => url.endsWith(".srt")), "No generic subtitle files downloaded before selection");
    await selectSubtitle(cuts.find(o => o.label.includes("Extended cut")).value);
    await until("mpv displays dialogue from the selected English cut", async () =>
      await mpvProperty("sub-text") === "Extended cut.");
    assert.ok(requests.has("/media/extended.srt") && !requests.has("/media/theatrical.srt"));
    await selectSubtitle(cuts.find(o => o.label.includes("Theatrical cut")).value);
    await until("switching between English cuts changes the displayed dialogue", async () =>
      await mpvProperty("sub-text") === "Theatrical cut.");
    const activeSubtitle = await mpvProperty("sid");
    await selectSubtitle(cuts.find(o => o.label.includes("Unavailable cut")).value);
    await until("the player reports an unavailable subtitle", () => requests.has("/media/missing.srt") &&
      evaluate('document.querySelector("[data-native-subtitle-feedback]")?.textContent.includes("Could not load")'));
    assert.equal(await mpvProperty("sid"), activeSubtitle, "Previous subtitle survives a failed selection");
    const clickDelay = async (action) => {
      const button = `document.querySelector("[data-native-subtitle-delay=${action}]")`;
      await until(action + " subtitle timing control is enabled", () => evaluate(button + "?.disabled === false"));
      await evaluate(button + ".click()");
    };
    await clickDelay("earlier");
    await until("Earlier advances subtitles in mpv", async () => (await mpvProperty("sub-delay")) < 0);
    await clickDelay("reset");
    await until("Reset restores original synchronization", async () => (await mpvProperty("sub-delay")) === 0);
    await clickDelay("later");
    await until("Later delays subtitles in mpv", async () => (await mpvProperty("sub-delay")) > 0);
    await selectSubtitle("no");
    await until("Off hides all subtitles", async () => (await mpvProperty("sid")) === false ||
      !(await player.status()).tracks.some(t => t.type === "sub" && t.selected));
    console.log("Windows subtitle smoke verified two English cuts, on-demand loading, failed selection recovery, timing, and Off.");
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
    assert.equal(await mpvProperty("sub-delay"), 0, "timing adjustment resets for a new playback session");
    await until("new playback returns to English", () =>
      player.status().tracks.some(track => track.type === "audio" && track.lang === "eng" && track.selected));
    player.current.child.kill();
    await until("an unexpected mpv exit switches to HLS without a click", async () => player.current?.loaded &&
      requests.has("/media/hls.m3u8") && await evaluate('document.querySelector("[data-native-source]").textContent === "Source 5 of 5"'));
    await evaluate('document.querySelector("[data-native-action=close]").click()');
    await until("return from resumed playback", () => evaluate('document.querySelector("#player").classList.contains("hidden")'));

    await evaluate('location.hash = "#/library"');
    const collectionsReady = () => evaluate(`["watching", "watchlist", "history"].every(name =>
      document.querySelector("[data-library-collection=" + name + "] b")?.textContent === "1")`);
    await until("the Library shows local progress, Watchlist and history", collectionsReady);
    const collection = name => evaluate(`document.querySelector("[data-library-collection=${name}]").click()`);
    await collection("watchlist");
    await evaluate('document.querySelector("[data-library-type=movie]").click()');
    await evaluate('document.querySelector("[data-library-sort]").click()');
    window.webContents.reload();
    await until("Watchlist and history survive a reload without signing in", collectionsReady);
    await collection("watchlist");
    assert.ok(await evaluate(`document.querySelector("[data-library-type=movie]").ariaPressed === "true" &&
      document.querySelector("[data-library-sort]").ariaPressed === "true" &&
      document.querySelector(".library-card").textContent.includes("The Lantern Matinee")`));
    await collection("history");
    assert.equal(await evaluate('document.querySelector("[data-library-type=all]").ariaPressed'), "true");
    await evaluate('document.querySelector("a.library-card").click()');
    await until("history opens the saved title", () => evaluate('!!document.querySelector("[data-action=choose-source]")'));

    await evaluate('document.querySelector("[data-action=choose-source]").click()');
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
      'document.querySelector(".library-badge")?.textContent.includes("Watched") && document.querySelector("[data-library-collection=watching] b")?.textContent === "0"'));

    const seriesHash = "#/detail/series/" + encodeURIComponent(seriesId) + "?episode=" + encodeURIComponent(series.videos[0].id);
    await evaluate("location.hash = " + JSON.stringify(seriesHash));
    await until("first episode has a source", () => evaluate('!!document.querySelector("[data-action=play-best]")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("Next episode is available during the first episode", () => evaluate(
      'document.querySelector("[data-native-action=next-episode]")?.disabled === false'));
    await until("English forced subtitles selected automatically for the episode", () =>
      player.status().tracks.some(track => track.type === "sub" && track.subtitleOption === 0 && track.selected));
    await evaluate('document.querySelector("[data-native-action=next-episode]").click()');
    await until("skip opens the next season's premiere in mpv", async () =>
      player.current?.loaded && (await player.request(["get_property", "path"])).data === local + "/media/matinee.mp4?episode=2" &&
      await evaluate('document.querySelector(".lantern-playback-header h1")?.textContent === "Lantern Episodes · S2E1"'));
    assert.equal(await evaluate('!!document.querySelector("[data-native-action=next-episode]")'), false);
    console.log("Windows episode smoke verified a cross-season skip and finale controls.");
    await evaluate('document.querySelector("[data-native-action=close]").click()');
    await until("return from series playback", () => evaluate('document.querySelector("#player").classList.contains("hidden")'));
    await evaluate('location.hash = "#/settings"');
    await until("28 subtitle languages and English forced by default", () => evaluate(
      'document.querySelector("#subtitle-lang")?.options.length === 28 && document.querySelector("#subtitle-lang").value === "en" && !!document.querySelector("[data-mode=forced].selected")'));
    await until("Windows sleep action defaults to closing Lantern", () => evaluate(
      '!!document.querySelector("[data-timer-action=close].selected")'));
    await evaluate('document.querySelector("[data-timer-action=sleep-displays]").click()');
    window.webContents.reload();
    await until("display sleep preference survives a reload", () => evaluate(
      '!!document.querySelector("[data-timer-action=sleep-displays].selected")'));
    await evaluate('location.hash = "#/library"');
    await until("history is available after returning from Settings", () => evaluate('!!document.querySelector("[data-library-collection=history]")'));
    await collection("history");
    await evaluate(`document.querySelector('a.library-card[href*="/detail/movie/"]').click()`);
    await until("completed title can be replayed", () => evaluate('!!document.querySelector("[data-action=play-best]")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    const moviePlaybackReady = async () => player.current?.loaded && player.status().state === "playing" &&
      (await mpvProperty("path")) === local + "/media/hls.m3u8" &&
      await evaluate('document.querySelector("[data-native-sleep]")?.disabled === false');
    await until("replay remembers the selected HLS source and starts at the beginning", async () => await moviePlaybackReady() && player.current.position < 5);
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
    await until("history is available again", () => evaluate('!!document.querySelector("[data-library-collection=history]")'));
    await collection("history");
    await evaluate(`document.querySelector('a.library-card[href*="/detail/movie/"]').click()`);
    await until("replay is available after display sleep", () => evaluate('!!document.querySelector("[data-action=play-best]")'));
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("replay starts after display sleep", moviePlaybackReady);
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
