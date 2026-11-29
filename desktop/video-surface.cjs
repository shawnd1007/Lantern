const { execFile, spawn } = require("node:child_process");
const { EventEmitter } = require("node:events");
const { createInterface } = require("node:readline");

function physicalViewport(rect) {
  const fields = [rect?.left, rect?.top, rect?.right, rect?.bottom, rect?.scale];
  if (!fields.every(Number.isFinite) || rect.scale < 0.5 || rect.scale > 8 ||
    rect.right <= rect.left || rect.bottom <= rect.top || fields.some((value) => Math.abs(value) > 16384)) return null;
  const [left, top, right, bottom] = fields.slice(0, 4).map((edge) => Math.round(edge * rect.scale));
  return [left, top, Math.max(1, right - left), Math.max(1, bottom - top)];
}

class VideoSurface {
  constructor(binary, parent) {
    this.binary = binary;
    this.parent = parent;
    this.events = new EventEmitter();
    this.child = null;
    this.starting = null;
    this.bounds = null;
  }

  send(command) {
    if (this.child?.stdin.writable) this.child.stdin.write(command + "\n");
  }

  layout(rect) {
    const bounds = physicalViewport(rect);
    if (!bounds) return false;
    if (!this.bounds || bounds.some((edge, index) => edge !== this.bounds[index])) {
      this.bounds = bounds;
      this.send("position " + bounds.join(" "));
    }
    return true;
  }

  open() {
    if (this.starting) return this.starting;
    const child = spawn(this.binary, [String(this.parent), String(process.pid)], {
      stdio: ["pipe", "pipe", "ignore"], windowsHide: true
    });
    this.child = child;
    child.stdin.on("error", () => {});
    let settle;
    this.starting = new Promise((resolve, reject) => {
      settle = (handle) => {
        clearTimeout(timeout);
        if (handle) resolve(handle);
        else reject(new Error("The in-app video surface could not be opened."));
      };
      const timeout = setTimeout(() => {
        settle(null);
        child.kill();
      }, 3000);
    });
    createInterface({ input: child.stdout }).on("line", (line) => {
      const match = /^ready ([1-9]\d{0,9})$/.exec(line);
      if (match) {
        if (this.bounds) this.send("position " + this.bounds.join(" "));
        settle(match[1]);
      } else if (line.startsWith("video ")) {
        this.events.emit("inspection", line.slice(6));
      }
    });
    const closed = () => {
      settle(null);
      if (this.child === child) {
        this.child = null;
        this.starting = null;
      }
    };
    child.once("error", closed);
    child.once("exit", closed);
    return this.starting;
  }

  show() { this.send("show"); }
  hide() { this.send("hide"); }

  sleepDisplays() {
    execFile(this.binary, ["--sleep-displays"], { windowsHide: true, timeout: 3000 }, (error) => {
      if (error) console.error("Lantern could not put the displays to sleep.", error.message);
    });
  }

  close() {
    const child = this.child;
    if (!child) return;
    this.send("quit");
    child.stdin.end();
    const timer = setTimeout(() => child.kill(), 750);
    timer.unref();
    child.once("exit", () => clearTimeout(timer));
  }

  inspect(pid) {
    return new Promise((resolve) => {
      const received = (result) => {
        clearTimeout(timer);
        resolve(result);
      };
      const timer = setTimeout(() => {
        this.events.removeListener("inspection", received);
        resolve("none");
      }, 1000);
      this.events.once("inspection", received);
      this.send("inspect " + pid);
    });
  }
}

module.exports = { VideoSurface, physicalViewport };
