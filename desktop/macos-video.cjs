const { execFile } = require("node:child_process");
const { EventEmitter } = require("node:events");
const { mkdtempSync, rmSync } = require("node:fs");
const { join } = require("node:path");
const { physicalViewport } = require("./video-surface.cjs");

class MacVideoSurface {
  constructor(bindingPath, parent) {
    this.bindingPath = bindingPath;
    this.parent = parent;
    this.bounds = null;
    this.child = null;
  }

  layout(rect) {
    const bounds = physicalViewport(rect);
    if (!bounds) return false;
    this.bounds = bounds;
    if (this.child) this.binding.layout(...bounds);
    return true;
  }

  open() { return this.parent; }

  launch(options, parent) {
    if (this.child) throw new Error("The previous Mac playback session is still closing.");
    this.binding ??= require(this.bindingPath);
    // macOS limits the encoded pathname length for Unix domain sockets.
    const directory = mkdtempSync("/tmp/lantern-mpv-");
    const endpoint = join(directory, "ipc");
    try {
      this.binding.start(parent, [...options, `input-ipc-server=${endpoint}`, "vo=libmpv", "hwdec=auto-safe"]);
      this.binding.layout(...this.bounds);
    } catch (error) {
      this.binding.stop();
      rmSync(directory, { recursive: true, force: true });
      throw error;
    }
    const child = new EventEmitter();
    let connection;
    let closing;
    child.setConnection = (socket) => { connection = socket; };
    child.kill = () => {
      closing ??= Promise.resolve().then(async () => {
        clearInterval(poll);
        // libmpv joins its IPC clients while destroying the engine. Close the
        // Node socket first so a pending event write can finish during teardown.
        if (connection && !connection.closed) {
          const closed = new Promise((resolve) => connection.once("close", resolve));
          connection.destroy();
          await closed;
        }
        try {
          this.binding.stop();
        } finally {
          this.child = null;
          rmSync(directory, { recursive: true, force: true });
          child.emit("exit");
        }
      });
      return closing;
    };
    const poll = setInterval(() => {
      if (this.binding.pollShutdown()) void child.kill();
    }, 25);
    poll.unref();
    this.child = child;
    return { child, endpoint };
  }

  show() { if (this.child) this.binding.visible(true); }
  hide() { if (this.child) this.binding.visible(false); }
  close() { return this.child?.kill(); }

  sleepDisplays() {
    execFile("/usr/bin/pmset", ["displaysleepnow"], { timeout: 3000 }, (error) => {
      if (error) console.error("Lantern could not put the displays to sleep.", error.message);
    });
  }
}

module.exports = { MacVideoSurface };
