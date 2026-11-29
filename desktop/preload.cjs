const { contextBridge, ipcRenderer } = require("electron");

contextBridge.exposeInMainWorld("lantern", {
  requestAddon: (url, timeoutMs) => ipcRenderer.invoke("lantern:addon", { url, timeoutMs }),
  play: (input) => ipcRenderer.invoke("lantern:play", input),
  stop: () => ipcRenderer.invoke("lantern:stop"),
  status: () => ipcRenderer.invoke("lantern:status"),
  layoutVideo: (rect) => ipcRenderer.invoke("lantern:video-layout", rect),
  fullscreen: (enabled) => ipcRenderer.invoke("lantern:fullscreen", enabled),
  seekTo: (seconds) => ipcRenderer.invoke("lantern:seek-to", seconds),
  volume: (volume) => ipcRenderer.invoke("lantern:volume", volume),
  track: (type, id) => ipcRenderer.invoke("lantern:track", { type, id }),
  pause: (paused) => ipcRenderer.invoke("lantern:pause", paused),
  seek: (seconds) => ipcRenderer.invoke("lantern:seek", seconds),
  subtitles: (tracks) => ipcRenderer.invoke("lantern:subtitles", tracks),
  onProgress: (callback) => {
    const handler = (_event, progress) => callback(progress);
    ipcRenderer.on("lantern:progress", handler);
    return () => ipcRenderer.removeListener("lantern:progress", handler);
  }
});
