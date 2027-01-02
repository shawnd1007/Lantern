const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("lantern", {
  guided: true,
  platform: process.platform === "darwin" ? "macos" : "windows",
  shouldOfferSetup: () => ipcRenderer.invoke("lantern:offer-setup"),
  ...(process.platform === "win32" ? {
    configureQuickSetup: (input, {scope, previous, revision}) =>
      ipcRenderer.invoke("lantern:configure", {input, scope, previous, revision}),
    retireQuickSetup: (scope, revision) => ipcRenderer.invoke("lantern:retire", {scope, revision}),
  } : {}),
  requestAddon: (url, timeoutMs, revision, scope) => ipcRenderer.invoke("lantern:addon", { url, timeoutMs, revision, scope }),
  requestServiceCatalog: (input) => ipcRenderer.invoke("lantern:service-catalog", input),
  play: (input) => ipcRenderer.invoke("lantern:play", input),
  stop: (keepPlaybackSettings) => ipcRenderer.invoke("lantern:stop", keepPlaybackSettings),
  status: () => ipcRenderer.invoke("lantern:status"),
  sleep: (input) => ipcRenderer.invoke("lantern:sleep", input),
  updateStatus: () => ipcRenderer.invoke("lantern:update-status"),
  updateAction: () => ipcRenderer.invoke("lantern:update-act"),
  onSleepElapsed: (callback) => {
    const handler = () => callback();
    ipcRenderer.on("lantern:sleep-elapsed", handler);
    return () => ipcRenderer.removeListener("lantern:sleep-elapsed", handler);
  },
  layoutVideo: (rect) => ipcRenderer.invoke("lantern:video-layout", rect),
  fullscreen: (enabled) => ipcRenderer.invoke("lantern:fullscreen", enabled),
  seekTo: (seconds) => ipcRenderer.invoke("lantern:seek-to", seconds),
  volume: (volume) => ipcRenderer.invoke("lantern:volume", volume),
  track: (type, id) => ipcRenderer.invoke("lantern:track", { type, id }),
  pause: (paused) => ipcRenderer.invoke("lantern:pause", paused),
  seek: (seconds) => ipcRenderer.invoke("lantern:seek", seconds),
  subtitles: (tracks) => ipcRenderer.invoke("lantern:subtitles", tracks),
  selectSubtitle: (track) => ipcRenderer.invoke("lantern:select-subtitle", track),
  subtitleSync: (enabled) => ipcRenderer.invoke("lantern:subtitle-sync", enabled),
  subtitleDelay: (delay) => ipcRenderer.invoke("lantern:subtitle-delay", delay),
  aspect: (mode) => ipcRenderer.invoke("lantern:aspect", mode),
  subtitleScale: (scale) => ipcRenderer.invoke("lantern:subtitle-scale", scale),
  onProgress: (callback) => {
    const handler = (_event, progress) => callback(progress);
    ipcRenderer.on("lantern:progress", handler);
    return () => ipcRenderer.removeListener("lantern:progress", handler);
  }
});
