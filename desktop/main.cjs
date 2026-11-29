const { app, BrowserWindow, ipcMain, protocol, shell } = require("electron");
const path = require("node:path");
const { MpvPlayer } = require("./mpv.cjs");
const { VideoSurface } = require("./video-surface.cjs");
const { appUrl, requestAddon, serveRenderer } = require("./transport.cjs");

app.setName("Lantern Player");
const ROOT_URL = "lantern://app/";
const smoke = !app.isPackaged && process.argv.includes("--smoke-test");
const renderer = path.join(__dirname, "..", "webapp", "dist");

protocol.registerSchemesAsPrivileged([{
  scheme: "lantern",
  privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true }
}]);
if (smoke) {
  app.setPath("userData", process.env.LANTERN_TEST_PROFILE);
}
app.setAppUserModelId("org.lanternplayer.windows");

function addHandlers(window, player, video) {
  function handle(channel, callback) {
    ipcMain.handle(channel, (event, input) => {
      if (event.sender !== window.webContents || event.senderFrame !== window.webContents.mainFrame ||
        !appUrl(event.senderFrame.url)) throw new Error("Request denied.");
      return callback(input);
    });
  }
  handle("lantern:addon", ({ url, timeoutMs }) => requestAddon(url, timeoutMs));
  handle("lantern:video-layout", (rect) => video.layout(rect));
  handle("lantern:play", async (input) => {
    if (!video.bounds) throw new Error("The in-app video surface is not ready.");
    const handle = await video.open();
    try {
      await player.play(input, handle);
      video.show();
    } catch (error) {
      video.hide();
      throw error;
    }
  });
  handle("lantern:stop", () => {
    video.hide();
    if (!window.isDestroyed() && window.isFullScreen()) window.setFullScreen(false);
    return player.stop();
  });
  handle("lantern:status", () => ({ ...player.status(), fullscreen: window.isFullScreen() }));
  handle("lantern:fullscreen", (enabled) => {
    if (typeof enabled === "boolean" && player.status().state === "playing") window.setFullScreen(enabled);
  });
  handle("lantern:seek-to", (seconds) => {
    if (Number.isFinite(seconds) && seconds >= 0 && seconds <= 86400) {
      return player.command(["seek", seconds, "absolute+exact"]);
    }
  });
  handle("lantern:volume", (volume) => {
    if (Number.isFinite(volume) && volume >= 0 && volume <= 100) {
      return player.command(["set_property", "volume", volume]);
    }
  });
  handle("lantern:track", (input) => {
    if (!input || !["audio", "sub"].includes(input.type)) return;
    const { type, id } = input;
    if ((Number.isInteger(id) && id > 0 && id <= 8190) || (type === "sub" && id === "no")) {
      return player.command(["set_property", type === "audio" ? "aid" : "sid", id]);
    }
  });
  handle("lantern:subtitles", (tracks) => player.subtitles(tracks));
  handle("lantern:pause", (paused) => {
    if (typeof paused === "boolean") return player.command(["set_property", "pause", paused]);
  });
  handle("lantern:seek", (seconds) => {
    if (Number.isFinite(seconds) && Math.abs(seconds) <= 3600) return player.command(["seek", seconds, "relative"]);
  });
}

void app.whenReady().then(async () => {
  protocol.handle("lantern", (request) => serveRenderer(request, renderer));
  const window = new BrowserWindow({
    title: "Lantern Player",
    backgroundColor: "#15120e",
    width: 1360,
    height: 860,
    minWidth: 760,
    minHeight: 560,
    show: false,
    autoHideMenuBar: true,
    icon: path.join(__dirname, "..", "webapp", "dist", "favicon.svg"),
    webPreferences: {
      preload: path.join(__dirname, "preload.cjs"),
      nodeIntegration: false,
      contextIsolation: true,
      sandbox: true,
      backgroundThrottling: !smoke,
      webSecurity: true
    }
  });
  window.removeMenu();
  const storage = window.webContents.session;
  storage.setPermissionRequestHandler((_contents, _permission, callback) => callback(false));
  storage.setPermissionCheckHandler(() => false);
  window.webContents.on("will-attach-webview", (event) => event.preventDefault());
  for (const eventName of ["will-navigate", "will-redirect"]) {
    window.webContents.on(eventName, (event, url) => {
      if (!appUrl(url)) event.preventDefault();
    });
  }
  window.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https:\/\//i.test(url)) void shell.openExternal(url).catch(() => {});
    return { action: "deny" };
  });
  const mpvPath = app.isPackaged
    ? path.join(process.resourcesPath, "mpv", "mpv.exe")
    : path.join(__dirname, "..", "vendor", "mpv", "mpv.exe");
  const player = new MpvPlayer(mpvPath, (progress) => {
    if (!window.isDestroyed()) window.webContents.send("lantern:progress", progress);
  }, smoke);
  const hostPath = app.isPackaged
    ? path.join(process.resourcesPath, "window-host", "LanternVideoHost.exe")
    : path.join(__dirname, "..", "vendor", "window-host", "LanternVideoHost.exe");
  const video = new VideoSurface(hostPath, window.getNativeWindowHandle().readBigUInt64LE());
  addHandlers(window, player, video);
  let playerClosed = false;
  app.on("before-quit", (event) => {
    if (playerClosed) return;
    event.preventDefault();
    void player.stop().finally(() => {
      video.close();
      playerClosed = true;
      app.quit();
    });
  });

  if (!smoke) window.once("ready-to-show", () => window.show());
  await window.loadURL(ROOT_URL);
  if (smoke) {
    try {
      await require("../scripts/smoke.cjs").run(window, player, video);
      video.close();
      app.exit(0);
    } catch (error) {
      console.error(error.message);
      await player.stop();
      video.close();
      app.exit(1);
    }
  }
}).catch(() => {
  console.error("Lantern Player could not load its interface.");
  app.exit(1);
});

app.on("window-all-closed", () => app.quit());
