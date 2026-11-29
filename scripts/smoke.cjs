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
  catalogs: [{ type: "movie", id: "matinee", name: "Test Matinee" }]
};

async function run(window, player, videoSurface) {
  const fixtureDir = process.env.LANTERN_TEST_FIXTURE;
  const video = await readFile(path.join(fixtureDir, "matinee.mp4"));
  const requests = new Set();
  const expectedQuery = "?configuration=fixture";
  let local;
  const server = http.createServer(async (req, res) => {
    try {
      const url = new URL(req.url, local);
      const item = { id: titleId, type: "movie", name: title, releaseInfo: "2026",
        description: "A locally generated test clip with color bars and an audio tone." };
      if (url.pathname === "/media/matinee.mp4") {
        requests.add("/media/matinee.mp4");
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
          case "/configured/meta/movie/" + titleId + ".json": data = { meta: item }; break;
          case "/configured/stream/movie/" + titleId + ".json":
            data = { streams: [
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
    await evaluate('location.hash = "#/addons"');
    await until("add-on manager", () => evaluate('!!document.querySelector("#addon-form")'), 30000);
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
    await evaluate('Array.from(document.querySelectorAll("a")).find(a => a.href.includes("lantern-fixture")).click()');
    await until("ranked Watch button", () => evaluate('!!document.querySelector("[data-action=play-best] span")?.textContent.includes("1080p")'));
    assert.ok(requests.has("/configured/catalog/movie/matinee.json"));
    assert.ok(requests.has("/configured/meta/movie/" + titleId + ".json"));
    assert.ok(requests.has("/configured/stream/movie/" + titleId + ".json"));
    await delay(400);
    const detailImage = await window.webContents.capturePage();
    await writeFile(path.join(fixtureDir, "title.png"), detailImage.toPNG());

    window.showInactive();
    await evaluate('document.querySelector("[data-action=play-best]").click()');
    await until("ranked MP4 opened in mpv", () => evaluate('document.querySelector("[data-native-action=pause]")?.disabled === false'));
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
    await evaluate('document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }))');
    await until("Escape exits fullscreen and keeps the player open", async () =>
      !window.isFullScreen() && !(await evaluate('document.querySelector("#player").classList.contains("hidden")')));
    const videoFrame = path.join(fixtureDir, "decoded-video.png");
    assert.ok(await player.command(["screenshot-to-file", videoFrame, "video"]));
    const frame = await readFile(videoFrame);
    assert.ok(frame.length > 5000, "mpv wrote a decoded video frame");
    await delay(300);
    const appFrame = path.join(fixtureDir, "embedded-player.png");
    window.setAlwaysOnTop(true);
    try {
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
    await until("resumed MP4", () => player.current?.loaded && player.current?.position > 8);
    await evaluate('document.querySelector("[data-native-action=close]").click()');
    await until("return from resumed playback", () => evaluate('document.querySelector("#player").classList.contains("hidden")'));

    await evaluate('document.querySelector("[data-action=toggle-sources]").click()');
    await until("manual HLS source", () => evaluate('Array.from(document.querySelectorAll("button")).some(b => b.textContent.includes("720p HLS"))'));
    await evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("720p HLS")).click()');
    await until("HLS plays in the embedded child", async () =>
      player.current?.loaded && requests.has("/media/hls.m3u8") && !!(await embeddedBounds()));
    assert.ok([...requests].some((url) => /^\/media\/hls\d+\.ts$/.test(url)));
    await player.stop();

    console.log("Windows smoke test passed: embedded MP4 and HLS, resize, fullscreen, subtitles, volume, pause, timeline, and resume.");
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
}

module.exports = { run };
