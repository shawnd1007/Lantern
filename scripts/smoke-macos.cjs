const assert = require("node:assert/strict");
const { execFile } = require("node:child_process");
const { readFile, mkdir, rm } = require("node:fs/promises");
const http = require("node:http");
const path = require("node:path");
const { setTimeout: delay } = require("node:timers/promises");
const { promisify } = require("node:util");

const runFile = promisify(execFile);

async function until(label, predicate, timeout = 8000) {
  const deadline = Date.now() + timeout;
  do {
    if (await predicate()) return;
    await delay(100);
  } while (Date.now() < deadline);
  throw new Error("Timed out waiting for " + label);
}

async function run(window, player) {
  const fixture = path.join(process.env.LANTERN_TEST_PROFILE, "media");
  await mkdir(fixture, { recursive: true });
  const ffmpeg = process.env.LANTERN_TEST_FFMPEG ?? "ffmpeg";
  const mp4 = path.join(fixture, "fixture.mp4");
  await runFile(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
    "-f", "lavfi", "-i", "smptebars=size=640x360:rate=24",
    "-f", "lavfi", "-i", "sine=frequency=480",
    "-t", "12", "-pix_fmt", "yuv420p", "-c:v", "libx264", "-preset", "ultrafast",
    "-g", "48", "-c:a", "aac", "-movflags", "+faststart", mp4]);
  await runFile(ffmpeg, ["-hide_banner", "-loglevel", "error", "-y",
    "-i", mp4, "-c", "copy", "-hls_time", "2", "-hls_list_size", "0", path.join(fixture, "fixture.m3u8")]);

  const server = http.createServer(async (request, response) => {
    const filename = request.url?.slice(1) ?? "";
    const title = { id: "lantern-mac-test:movie", type: "movie", name: "Lantern Mac Test Clip", releaseInfo: "2026" };
    const origin = "http://127.0.0.1:" + server.address().port;
    const routes = {
      "addon/manifest.json": { id: "org.lanternplayer.mac-test", name: "Lantern Mac Test Add-on",
        version: "1.0.0", types: ["movie"], idPrefixes: ["lantern-mac-test:"], resources: ["meta", "stream"] },
      "addon/meta/movie/lantern-mac-test:movie.json": { meta: title },
      "addon/stream/movie/lantern-mac-test:movie.json": { streams: [
        { name: "1080p in-app fixture", url: origin + "/fixture.mp4" },
      ] },
    };
    const data = routes[decodeURIComponent(filename)];
    if (data) return response.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify(data));
    if (!/^fixture(?:\.mp4|\.m3u8|\d+\.ts)$/.test(filename)) return response.writeHead(404).end();
    try {
      const media = await readFile(path.join(fixture, filename));
      if (filename.endsWith(".m3u8")) response.setHeader("Content-Type", "application/vnd.apple.mpegurl");
      const range = /^bytes=(\d+)-(\d*)$/.exec(request.headers.range ?? "");
      if (range) {
        const first = Number(range[1]);
        const last = range[2] ? Math.min(Number(range[2]), media.length - 1) : media.length - 1;
        if (first > last) return response.writeHead(416).end();
        response.writeHead(206, { "Content-Range": `bytes ${first}-${last}/${media.length}` });
        return response.end(media.subarray(first, last + 1));
      }
      response.writeHead(200, { "Content-Length": media.length }).end(media);
    } catch {
      response.writeHead(404).end();
    }
  });

  await new Promise((resolve) => server.listen(0, "127.0.0.1", resolve));
  try {
    window.show();
    const origin = "http://127.0.0.1:" + server.address().port;
    const invoke = (body) => window.webContents.executeJavaScript(body);
    await until("fresh key-only setup", () => invoke('!!document.querySelector("#quick-key")'), 30000);
    assert.equal(await invoke('document.querySelector("#quick-key").type'), "password");
    assert.equal(await invoke('document.querySelectorAll("[data-guided-form]").length'), 0);
    assert.equal(await invoke('localStorage.getItem("vortx.web.addons.v1")'), null);
    await invoke('document.querySelector("[data-quick-advanced]").click()');
    await until("advanced setup fallback", () => invoke('!!document.querySelector("#addon-form")'));
    assert.equal(await invoke("lantern.layoutVideo({left:40,top:160,right:680,bottom:520,scale:devicePixelRatio})"), true);
    assert.equal(await invoke(`lantern.play({url:${JSON.stringify(origin + "/missing")},start:0,title:"Missing"})`), false);
    for (const format of ["mp4", "m3u8"]) {
      const url = JSON.stringify(origin + "/fixture." + format);
      assert.equal(await invoke(`lantern.play({url:${url},start:0,title:"Lantern playback fixture"})`), true,
        format + " should open in libmpv");
      await until(format + " playback position", () => player.status().positionMs > 250);
      const decoded = path.join(fixture, format + ".png");
      assert.equal(await player.command(["screenshot-to-file", decoded, "video"]), true);
      const image = await readFile(decoded);
      assert.ok(image.length > 1000 && image.subarray(1, 4).toString() === "PNG");
      assert.equal(await invoke("lantern.pause(true)"), true);
      await until("pause", () => player.status().paused);
      assert.equal(await invoke("lantern.seekTo(5)"), true);
      await until("seek", () => player.status().positionMs >= 4900);
      assert.equal(await invoke("lantern.layoutVideo({left:70,top:120,right:780,bottom:540,scale:devicePixelRatio})"), true);
      await invoke("lantern.stop()");
      assert.equal(player.status().state, "idle");
    }
    await invoke('location.hash = "#/addons"');
    await until("Add-ons page", () => invoke('!!document.querySelector("#addon-form")'));
    await invoke(`document.querySelector("#addon-url").value = ${JSON.stringify(origin + "/addon/manifest.json")};
      document.querySelector("#addon-form").requestSubmit()`);
    await until("test add-on", () => invoke('document.querySelector(".addon-list")?.textContent.includes("Lantern Mac Test Add-on")'));
    await invoke('location.hash = "#/detail/movie/lantern-mac-test%3Amovie"');
    await until("Watch action", () => invoke('!!document.querySelector("[data-action=play-best]")'));
    await invoke('document.querySelector("[data-action=play-best]").click()');
    await until("in-app playback progress", () => player.current?.loaded && player.status().positionMs > 250);
    await until("player controls after loading", () =>
      invoke('document.querySelector("[data-native-status]")?.textContent.trim() === ""'));
    await delay(450);
    assert.equal(await invoke('!!document.querySelector("#player:not(.hidden) [data-native-video]")'), true);
    if (process.env.LANTERN_TEST_CAPTURE) {
      const windowId = window.getMediaSourceId().split(":")[1];
      const capture = process.env.LANTERN_TEST_CAPTURE;
      await runFile("/usr/sbin/screencapture", ["-x", "-o", "-l", windowId, capture]);
      const { stdout: pixels } = await runFile(ffmpeg, ["-hide_banner", "-loglevel", "error", "-i", capture,
        "-vf", "crop=iw/3:ih/3,scale=12:12", "-frames:v", "1", "-pix_fmt", "rgb24", "-f", "rawvideo", "-"],
      { encoding: "buffer" });
      assert.ok(pixels.some((value) => value > 120), "decoded video must be visible inside the captured app window");
    }
    await invoke('document.querySelector("[data-native-action=close]").click()');
    await until("in-app playback closed", () => player.status().state === "idle");
    console.log("Mac playback passed for MP4 and HLS, decoded frames, pause, seek, resize, stop, failed-source recovery, and playback from the Watch button.");
  } finally {
    await player.stop();
    server.close();
    server.closeAllConnections();
    await rm(fixture, { recursive: true, force: true });
  }
}

module.exports = { run };
