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
    this.close();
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
    child.kill = () => {
      if (this.child !== child) return;
      this.child = null;
      clearInterval(poll);
      try {
        this.binding.stop();
      } finally {
        rmSync(directory, { recursive: true, force: true });
        child.emit("exit");
      }
    };
    const poll = setInterval(() => {
      if (this.binding.pollShutdown()) child.kill();
    }, 25);
    poll.unref();
    this.child = child;
    return { child, endpoint };
  }

  show() { if (this.child) this.binding.visible(true); }
  hide() { if (this.child) this.binding.visible(false); }
  close() { this.child?.kill(); }

  sleepDisplays() {
    execFile("/usr/bin/pmset", ["displaysleepnow"], { timeout: 3000 }, (error) => {
      if (error) console.error("Lantern could not put the displays to sleep.", error.message);
    });
  }
}

module.exports = { MacVideoSurface };
