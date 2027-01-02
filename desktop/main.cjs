const { app, BrowserWindow, ipcMain, Menu, protocol, screen, shell } = require("electron");
const path = require("node:path");
const { existsSync, mkdirSync } = require("node:fs");
const { SleepTimer } = require("./sleep-timer.cjs");
const { createWindowsUpdates } = require("./updates.cjs");
const { MpvPlayer } = require("./mpv.cjs");
const { shouldOfferSetup } = require("./setup-profile.cjs");
const { VideoSurface } = require("./video-surface.cjs");
const { MacVideoSurface } = require("./macos-video.cjs");
const { appUrl, requestAddon, serveRenderer } = require("./transport.cjs");
const { requestServiceCatalog } = require("./service-catalog.cjs");

const { productName } = require("../package.json");
app.setName(productName);
const mac = process.platform === "darwin";
const ROOT_URL = "lantern://app/";
const smoke = !app.isPackaged && process.argv.includes("--smoke-test");
const renderer = path.join(__dirname, "..", "webapp", "dist");

protocol.registerSchemesAsPrivileged([{
  scheme: "lantern",
  privileges: { standard: true, secure: true, supportFetchAPI: true, corsEnabled: true }
}]);
const profile = smoke ? process.env.LANTERN_TEST_PROFILE :
  app.commandLine.getSwitchValue("user-data-dir") || path.join(app.getPath("appData"), productName);
mkdirSync(profile, { recursive: true });
const showInitialSetup = shouldOfferSetup(profile);
app.setPath("userData", profile);
app.setPath("sessionData", profile);
if (process.platform === "win32") app.setAppUserModelId("org.lanternplayer.windows");

function addHandlers(window, player, video) {
  let playbackRequest = 0;
  const sleep = new SleepTimer((action) => {
    const stopped = stopPlayback(false);
    if (!window.isDestroyed()) window.webContents.send("lantern:sleep-elapsed");
    void stopped.finally(() => {
      if (action === "close") app.quit();
      else if (!window.isDestroyed()) video.sleepDisplays();
    });
  });
  const installed = !mac && app.isPackaged && existsSync(path.join(path.dirname(process.execPath), `Uninstall ${productName}.exe`));
  const updates = createWindowsUpdates(installed ? require("electron-updater").autoUpdater : null,
    { version: app.getVersion(), installed });

  function stopPlayback(keepPlaybackSettings) {
    ++playbackRequest;
    video.hide();
    if (keepPlaybackSettings !== true) {
      sleep.cancel();
      if (!window.isDestroyed() && window.isFullScreen()) window.setFullScreen(false);
    }
    return player.stop();
  }

  function handle(channel, callback) {
    ipcMain.handle(channel, (event, input) => {
      if (event.sender !== window.webContents || event.senderFrame !== window.webContents.mainFrame ||
        !appUrl(event.senderFrame.url)) throw new Error("Request denied.");
      return callback(input);
    });
  }
  const quick = require("./quick-setup.cjs").createSetup(app.getPath("userData"), require("electron").safeStorage);
  if (!mac) {
    handle("lantern:configure", quick.configure);
    handle("lantern:retire", quick.retire);
  }
  handle("lantern:addon", args => args.url.startsWith("https://lantern-quick-setup.invalid/")
    ? quick.resolve(args) : requestAddon(args.url, args.timeoutMs));
  handle("lantern:service-catalog", (input) => requestServiceCatalog(input, app.getLocale()));
  handle("lantern:offer-setup", () => showInitialSetup);
  handle("lantern:video-layout", (rect) => video.layout(rect));
  handle("lantern:play", async (input) => {
    if (!video.bounds) return false;
    const playback = ++playbackRequest;
    try {
      const handle = await video.open();
      if (playback !== playbackRequest) return false;
      await player.play(quick.playback(input), handle);
      if (playback !== playbackRequest) return false;
      video.show();
      return true;
    } catch {
      if (playback === playbackRequest) video.hide();
      return false;
    }
  });
  handle("lantern:stop", stopPlayback);
  handle("lantern:status", () => {
    const fullscreen = window.isFullScreen();
    let pointer;
    if (fullscreen && window.isFocused()) {
      const { x, y } = screen.getCursorScreenPoint();
      const bounds = window.getContentBounds();
      if (x >= bounds.x && x < bounds.x + bounds.width && y >= bounds.y && y < bounds.y + bounds.height) {
        pointer = { x, y };
      }
    }
    return { ...player.status(), fullscreen, pointer, sleep: sleep.status() };
  });
  handle("lantern:sleep", (input) => {
    if (input?.option === "off" || player.status().state === "playing") return sleep.set(input);
    return sleep.status();
  });
  handle("lantern:update-status", updates.status);
  handle("lantern:update-act", updates.act);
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
      return type === "sub" ? player.chooseSubtitle(id) : player.command(["set_property", "aid", id]);
    }
  });
  handle("lantern:subtitles", (tracks) => player.subtitles(tracks));
  handle("lantern:select-subtitle", (track) => player.selectSubtitle(track));
  handle("lantern:subtitle-sync", (enabled) => {
    const active = player.current;
    if (!active?.timing || active.stopped || typeof enabled !== "boolean") return false;
    return enabled ? active.timing.enable(active.position) : active.timing.adjust(0);
  });
  handle("lantern:subtitle-delay", (delay) => {
    if (!Number.isFinite(delay) || Math.abs(delay) > 600) return false;
    return player.current?.timing?.adjust(delay) ?? player.command(["set_property", "sub-delay", delay]);
  });
  handle("lantern:aspect", async (mode) => {
    if (!["fit", "zoom", "stretch", "16:9", "4:3"].includes(mode)) return false;
    const ratio = mode === "16:9" ? 16 / 9 : mode === "4:3" ? 4 / 3 : -1;
    const results = await Promise.all([
      player.command(["set_property", "keepaspect", mode !== "stretch"]),
      player.command(["set_property", "panscan", mode === "zoom" ? 1 : 0]),
      player.command(["set_property", "video-aspect-override", ratio]),
    ]);
    return results.every(Boolean);
  });
  handle("lantern:subtitle-scale", (scale) => {
    if (Number.isFinite(scale) && scale >= 0.6 && scale <= 1.8) {
      return player.command(["set_property", "sub-scale", scale]);
    }
  });
  handle("lantern:pause", (paused) => {
    if (typeof paused === "boolean") return player.command(["set_property", "pause", paused]);
  });
  handle("lantern:seek", (seconds) => {
    if (Number.isFinite(seconds) && Math.abs(seconds) <= 3600) return player.command(["seek", seconds, "relative"]);
  });
  return sleep;
}

void app.whenReady().then(async () => {
  protocol.handle("lantern", (request) => serveRenderer(request, renderer));
  const window = new BrowserWindow({
    title: productName,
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
  if (mac) {
    Menu.setApplicationMenu(Menu.buildFromTemplate([
      { role: "appMenu" }, { role: "editMenu" }, { role: "windowMenu" },
    ]));
  } else {
    window.removeMenu();
  }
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
  const resources = app.isPackaged ? process.resourcesPath : path.join(__dirname, "..", "vendor");
  const parent = window.getNativeWindowHandle();
  const video = mac
    ? new MacVideoSurface(path.join(resources, "macos", "video.node"), parent)
    : new VideoSurface(path.join(resources, "window-host", "LanternVideoHost.exe"), parent.readBigUInt64LE());
  const launch = mac ? (_binary, options, handle) => video.launch(options, handle) : undefined;
  const player = new MpvPlayer(path.join(resources, "mpv", "mpv.exe"), (progress) => {
    if (!window.isDestroyed()) window.webContents.send("lantern:progress", progress);
  }, smoke, () => sleep.endVideo(), launch, mac ? undefined : path.join(profile, "subtitle-sync-v1.json"));
  const sleep = addHandlers(window, player, video);
  let playerClosed = false;
  app.on("before-quit", (event) => {
    if (playerClosed) return;
    event.preventDefault();
    sleep.cancel();
    void player.stop().finally(() => video.close()).finally(() => {
      playerClosed = true;
      app.quit();
    });
  });

  if (!smoke) window.once("ready-to-show", () => window.show());
  await window.loadURL(ROOT_URL);
  if (smoke) {
    try {
      const checks = mac ? require("../scripts/smoke-macos.cjs") : require("../scripts/smoke.cjs");
      await checks.run(window, player, video, app);
      await video.close();
      app.exit(0);
    } catch (error) {
      console.error(error.message);
      await player.stop();
      await video.close();
      app.exit(1);
    }
  }
}).catch(() => {
  console.error(productName + " could not load its interface.");
  app.exit(1);
});

app.on("window-all-closed", () => app.quit());
