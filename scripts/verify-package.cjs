const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { once } = require("node:events");
const { mkdtemp, readFile, unlink, writeFile } = require("node:fs/promises");
const path = require("node:path");
const http = require("node:http");
const { setTimeout: delay } = require("node:timers/promises");

async function waitFor(callback, label, timeout = 20000) {
  const deadline = Date.now() + timeout;
  while (Date.now() < deadline) {
    try {
      const result = await callback();
      if (result) return result;
    } catch {
      // Chromium is still starting or the target has not registered yet.
    }
    await delay(150);
  }
  throw new Error("Timed out waiting for " + label + ".");
}

async function verifyPlayback(evaluate, file) {
  const media = await readFile(file);
  const server = http.createServer((request, response) => {
    if (request.url !== "/fixture.mp4") { response.writeHead(404).end(); return; }
    response.writeHead(200, { "Content-Type": "video/mp4", "Content-Length": media.length }).end(media);
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  try {
    const url = "http://127.0.0.1:" + server.address().port + "/fixture.mp4";
    const start = "(async () => {" +
      "await window.lantern.layoutVideo({left:20,top:70,right:innerWidth-20,bottom:innerHeight-110,scale:devicePixelRatio});" +
      "return await window.lantern.play({url:" + JSON.stringify(url) + ",start:0,title:'Packaged fixture'}); })()";
    assert.equal(await evaluate(start), true);
    await waitFor(() => evaluate('window.lantern.status().then(s => s.state === "playing" && s.positionMs >= 500)'),
      "playback from the packaged native host");
    await evaluate("window.lantern.stop().then(() => true)");
    console.log("Packaged mpv and Windows video host played a local fixture.");
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
}

async function withPackagedApp(app, profile, run) {
  const possibleProfiles = [profile, path.join(profile, "Lantern Player")];
  await Promise.all(possibleProfiles.map((base) => unlink(path.join(base, "DevToolsActivePort")).catch((error) => {
    if (error.code !== "ENOENT") throw error;
  })));
  const child = spawn(app, ["--user-data-dir=" + profile, "--remote-debugging-port=0"], {
    stdio: "ignore", windowsHide: true, env: { ...process.env, APPDATA: profile }
  });
  child.on("error", () => {});
  let socket;
  try {
    const port = await waitFor(async () => {
      for (const base of possibleProfiles) {
        const contents = await readFile(path.join(base, "DevToolsActivePort"), "utf8").catch(() => "");
        const number = Number(contents.split(/\r?\n/)[0]);
        if (number > 0) return number;
      }
      return null;
    }, "Chromium debugging pipe");
    const target = await waitFor(async () => {
      const response = await fetch("http://127.0.0.1:" + port + "/json/list");
      const list = await response.json();
      return list.find((item) => item.type === "page" && item.url.startsWith("lantern://app/"));
    }, "packaged app window");
    socket = new WebSocket(target.webSocketDebuggerUrl);
    await once(socket, "open");
    let id = 0;
    function call(method, params) {
      const commandId = ++id;
      return new Promise((resolve, reject) => {
        const timer = setTimeout(() => {
          socket.removeEventListener("message", onMessage);
          reject(new Error("Timed out calling " + method));
        }, 8000);
        function onMessage(event) {
          const message = JSON.parse(event.data);
          if (message.id !== commandId) return;
          socket.removeEventListener("message", onMessage);
          clearTimeout(timer);
          if (message.error) reject(new Error("Failed to call " + method));
          else resolve(message.result);
        }
        socket.addEventListener("message", onMessage);
        socket.send(JSON.stringify({ id: commandId, method, params }));
      });
    }
    const evaluate = async (expression) =>
      (await call("Runtime.evaluate", { expression, returnByValue: true, awaitPromise: true })).result.value;
    await run(evaluate, call);
  } finally {
    if (child.exitCode === null && socket?.readyState === WebSocket.OPEN) {
      socket.send(JSON.stringify({ id: 0, method: "Browser.close" }));
      await Promise.race([once(child, "exit"), delay(3000)]);
    }
    socket?.close();
    if (child.exitCode === null) {
      child.kill();
      await Promise.race([once(child, "exit"), delay(2000)]);
    }
  }
}

async function verifyUpgrade(previous, app, directory) {
  const profile = await mkdtemp(path.join(directory, "upgrade-profile-"));
  const manifest = { id: "org.lantern.upgrade-fixture", name: "Legacy Fixture Add-on", version: "1.0.0",
    types: ["movie"], resources: ["stream"] };
  const server = http.createServer((_request, response) => {
    response.writeHead(200, { "Content-Type": "application/json" }).end(JSON.stringify(manifest));
  });
  server.listen(0, "127.0.0.1");
  await once(server, "listening");
  const url = "http://127.0.0.1:" + server.address().port + "/manifest.json";
  const saved = {
    "vortx.web.addons.v1": JSON.stringify([url]),
    "vortx.web.settings.v1": JSON.stringify({ skipStep: 30 }),
    "vortx.web.library.v1": JSON.stringify([{ id: "fixture:legacy", type: "movie", name: "Legacy Fixture" }]),
    "vortx.web.cw.v1": JSON.stringify([{ id: "fixture:legacy", type: "movie", name: "Legacy Fixture",
      resumeId: "fixture:legacy", position: 32, duration: 210, updatedAt: 1770000000000 }]),
    "lantern.playback-history.v1": JSON.stringify([{ id: "fixture:legacy", type: "movie", name: "Legacy Fixture",
      resumeId: "fixture:legacy", playedAt: 1770000000000, watched: false }]),
  };
  const script = JSON.stringify(saved);
  try {
    await withPackagedApp(previous, profile, async (evaluate) => {
      await waitFor(() => evaluate('!!document.querySelector("[data-nav=home]")'), "previous Lantern version");
      await waitFor(() => evaluate('!!document.querySelector("[data-guided-later], #streaming-services")'), "previous profile ready");
      await evaluate('document.querySelector("[data-guided-later]")?.click(); true');
      await waitFor(() => evaluate('!!document.querySelector("#streaming-services")'), "previous Home after completing setup");
      assert.equal(await evaluate(`(() => { for (const [key, value] of Object.entries(${script})) localStorage.setItem(key, value); return true; })()`), true);
    });
    await withPackagedApp(app, profile, async (evaluate) => {
      await waitFor(() => evaluate('!!document.querySelector("#streaming-services")'), "Home opens on the upgraded profile");
      assert.equal(await evaluate('!!document.querySelector(".guided-setup")'), false);
      assert.equal(await evaluate(`Object.entries(${script}).every(([key, value]) => localStorage.getItem(key) === value)`), true);
      await evaluate('location.hash = "#/addons"; true');
      await waitFor(() => evaluate('document.querySelector(".addon-list")?.textContent.includes("Legacy Fixture Add-on")'), "old add-on loads after upgrading");
      await evaluate('document.querySelector(\'a[href="#/setup"]\').click(); true');
      await waitFor(() => evaluate('!!document.querySelector(".guided-setup")'), "the guide can still be opened manually");
      console.log("Upgrade verified: previous profile opens normally, retains add-ons, settings, Watchlist and progress, and offers the guide on demand.");
    });
  } finally {
    server.closeAllConnections();
    await new Promise((resolve) => server.close(resolve));
  }
}

async function verify() {
  const app = path.resolve(process.argv[2]);
  const directory = path.resolve(process.argv[3]);
  const profile = await mkdtemp(path.join(directory, "package-profile-"));
  await withPackagedApp(app, profile, async (evaluate, call) => {
    const guided = await evaluate("window.lantern?.guided === true");
    if (guided) {
      await waitFor(() => evaluate('!!document.querySelector(".guided-setup [data-quick-later]")'), "first-run setup in a clean profile");
      assert.equal(await evaluate('window.lantern.shouldOfferSetup()'), true);
      const welcome = await call("Page.captureScreenshot", { format: "png" });
      await writeFile(path.join(directory, "lantern-guided-setup.png"), Buffer.from(welcome.data, "base64"));
      await evaluate('document.querySelector("[data-quick-later]").click(); true');
    }
    await waitFor(() => evaluate("location.hash === '#/' && !!document.querySelector('[data-nav=home]')"),
      "Home screen");
    await waitFor(() => evaluate('Array.from(document.querySelectorAll("img")).filter(img => img.complete && img.naturalWidth > 0 && img.src.startsWith("https://")).length >= 4'), "live Cinemeta artwork");
    assert.equal(await evaluate('typeof require === "undefined" && typeof window.lantern.play === "function"'), true);
    if (await evaluate('!!document.querySelector("#streaming-services")')) {
      await waitFor(() => evaluate('!!document.querySelector("[aria-label=\\\"Netflix Movies\\\"] a.poster") && ' +
        '!!document.querySelector("[aria-label=\\\"Netflix TV Shows\\\"] a.poster")'), "Netflix movies and series on Home");
      await evaluate('document.querySelector("[data-streaming-service=hbm]").click(); true');
      await waitFor(() => evaluate('!!document.querySelector("[aria-label=\\\"HBO Max Movies\\\"] a.poster") && ' +
        '!!document.querySelector("[aria-label=\\\"HBO Max TV Shows\\\"] a.poster")'), "switching Home to HBO Max catalogs");
      assert.ok(await evaluate('document.querySelector("[data-service-select]").options.length >= 37'));
      await evaluate('document.querySelector("[data-streaming-service=pcp]").click(); true');
      await waitFor(() => evaluate(`!!document.querySelector('[aria-label="Peacock TV Shows"] a.poster')`), "Peacock TV shows");
      await evaluate(`(() => { const picker = document.querySelector('[data-service-select]');
        picker.value = 'pmp'; picker.dispatchEvent(new Event('change')); return true; })()`);
      await waitFor(() => evaluate(`!!document.querySelector('[aria-label="Paramount+ / CBS TV Shows"] a.poster')`), "Paramount+ / CBS TV shows");
      console.log("Packaged Home browsed Netflix, HBO Max, Peacock, and Paramount+ / CBS from the expanded picker.");
    }
    await delay(1200);
    const screenshot = await call("Page.captureScreenshot", { format: "png" });
    await writeFile(path.join(directory, "lantern-home.png"), Buffer.from(screenshot.data, "base64"));

    await evaluate('document.querySelector("[data-nav=addons]").click(); true');
    await waitFor(() => evaluate('document.querySelector(".addon-list")?.textContent.includes("Cinemeta")'), "default add-on");
    const online = await evaluate(
      'window.lantern.requestAddon("https://v3-cinemeta.strem.io/manifest.json").then(x => x.name === "Cinemeta")');
    assert.equal(online, true);
    console.log("Packaged x64 executable launched with real Cinemeta catalogs and artwork.");
    if (await evaluate('typeof window.lantern.updateStatus === "function"')) {
      await evaluate('document.querySelector("[data-nav=settings]").click(); true');
      await waitFor(() => evaluate('document.querySelector("[data-update-message]")?.textContent.includes("installer once")'),
        "Updates panel explains the installed-app requirement");
      console.log("Packaged Updates panel is available in Settings.");
    }
    if (process.argv[4]) await verifyPlayback(evaluate, process.argv[4]);
  });
  if (process.argv[5]) await verifyUpgrade(path.resolve(process.argv[5]), app, directory);
}

verify().catch((error) => {
  console.error(error.message);
  process.exitCode = 1;
});
