const { spawn } = require("node:child_process");
const { randomUUID } = require("node:crypto");
const { once } = require("node:events");
const { existsSync } = require("node:fs");
const net = require("node:net");
const { createInterface } = require("node:readline");
const { setTimeout: delay } = require("node:timers/promises");
const { networkUrl } = require("./transport.cjs");

const START_TIMEOUT = 20000;
const END_TIMEOUT = 500;
const SAFE_HEADERS = new Set(["referer", "origin", "user-agent"]);

function playbackInput(input) {
  const url = networkUrl(input?.url);
  const requested = input?.headers;
  const headers = Object.entries(requested && typeof requested === "object" ? requested : {})
    .filter(([name, value]) => SAFE_HEADERS.has(name.toLowerCase()) && typeof value === "string" &&
      value.length <= 2048 && !/[\x00-\x1f\x7f]/.test(value))
    .map(([name, value]) => name + ": " + value);
  const start = Number.isFinite(input?.start) ? Math.max(0, Math.min(input.start, 86400)) : 0;
  const title = typeof input?.title === "string" ? input.title.replace(/[\x00-\x1f\x7f]/g, "").slice(0, 200) : "";
  return { url: url.href, headers: url.protocol === "https:" ? headers : [], start, title };
}

async function connectPipe(name, processEnded) {
  for (let attempt = 0; attempt < 60 && !processEnded(); attempt++) {
    const conn = net.createConnection(name);
    try {
      await once(conn, "connect");
      return conn;
    } catch {
      conn.destroy();
      await delay(50);
    }
  }
  throw new Error("mpv could not be started.");
}

class MpvPlayer {
  constructor(binary, onProgress = () => {}, muteOutput = false) {
    this.binary = binary;
    this.onProgress = onProgress;
    this.muteOutput = muteOutput;
    this.current = null;
  }

  async play(input, windowHandle) {
    const { url, headers, start, title } = playbackInput(input);
    if (typeof windowHandle !== "string" || !/^[1-9]\d{0,9}$/.test(windowHandle) ||
      Number(windowHandle) > 0xffffffff) throw new Error("The in-app video surface is missing.");
    if (!existsSync(this.binary)) throw new Error("The bundled mpv player is missing.");
    await this.stop();
    const pipe = "\\\\.\\pipe\\lantern-player-" + randomUUID();
    const args = ["--no-config", "--no-terminal", "--idle=yes", "--no-ytdl", "--load-scripts=no",
      "--no-resume-playback", "--no-save-position-on-quit", "--load-unsafe-playlists=no", "--tls-verify=yes",
      "--input-ipc-server=" + pipe];
    args.push("--wid=" + windowHandle, "--hwdec=auto-safe", "--no-osc", "--no-input-cursor",
      "--no-input-default-bindings", "--no-input-vo-keyboard", "--no-window-dragging", "--no-taskbar-progress");
    if (this.muteOutput) args.push("--ao=null");
    const child = spawn(this.binary, args, { stdio: "ignore", windowsHide: true, shell: false });

    const session = { child, conn: null, state: "playing", ended: false, stopped: false,
      loaded: false, position: 0, duration: 0, paused: false, volume: this.volume ?? 100,
      tracks: [], nextId: 10, requests: new Map() };
    this.current = session;
    let loaded;
    const ready = new Promise((resolve) => { loaded = resolve; });
    const finish = (state) => {
      session.ended = true;
      session.state = state;
      session.conn?.destroy();
      for (const resolve of session.requests.values()) resolve(false);
      session.requests.clear();
      loaded(false);
    };
    child.once("error", () => finish("failed"));
    child.once("exit", (code) => finish(session.stopped || code === 0 ? session.state : "failed"));
    const timeout = setTimeout(() => loaded(false), START_TIMEOUT);
    try {
      const conn = await connectPipe(pipe, () => session.ended || session.stopped);
      session.conn = conn;
      conn.on("error", () => {
        if (!session.ended && !session.stopped) child.kill();
      });
      const lines = createInterface({ input: conn });
      const report = () => {
        if (this.current === session && session.duration > 0) {
          this.onProgress({
            positionMs: Math.round(session.position * 1000),
            durationMs: Math.round(session.duration * 1000)
          });
        }
      };
      lines.on("line", (line) => {
        let message;
        try { message = JSON.parse(line); } catch { return; }
        if (session.stopped || this.current !== session) return;
        if (message.request_id && session.requests.has(message.request_id)) {
          const resolve = session.requests.get(message.request_id);
          session.requests.delete(message.request_id);
          resolve(message.error === "success");
        }
        switch (message.event) {
          case "file-loaded":
            session.loaded = true;
            loaded(true);
            break;
          case "property-change":
            if (message.name === "pause" && typeof message.data === "boolean") session.paused = message.data;
            if (message.name === "volume" && Number.isFinite(message.data)) {
              this.volume = session.volume = message.data;
            }
            if (message.name === "track-list" && Array.isArray(message.data)) {
              session.tracks = message.data.filter((track) => ["audio", "sub"].includes(track.type) &&
                Number.isInteger(track.id)).slice(0, 64).map((track) => ({
                id: track.id, type: track.type, selected: track.selected === true,
                title: typeof track.title === "string" ? track.title.slice(0, 120) : "",
                lang: typeof track.lang === "string" ? track.lang.slice(0, 24) : ""
              }));
            }
            if (!Number.isFinite(message.data)) break;
            if (message.name === "time-pos") session.position = message.data;
            if (message.name === "duration") session.duration = message.data;
            if (session.loaded && (message.name === "duration" ||
              session.position < (session.reportedAt ?? 0) || session.position - (session.reportedAt ?? 0) >= 1)) {
              session.reportedAt = session.position;
              report();
            }
            break;
          case "end-file":
            if (message.reason === "eof" && session.duration > 0) {
              session.position = session.duration;
              report();
            }
            session.state = message.reason === "error" ? "failed" : "idle";
            loaded(false);
            void this.command(["quit"]);
            break;
        }
      });
      await this.command(["set_property", "volume", session.volume]);
      await Promise.all(["time-pos", "duration", "pause", "volume", "track-list"].map((property, index) =>
        this.command(["observe_property", index + 1, property])));
      if (title) await this.command(["set_property", "force-media-title", title]);
      if (headers.length) await this.command(["set_property", "http-header-fields", headers]);
      if (start > 0) await this.command(["set_property", "start", String(start)]);
      void this.command(["loadfile", url, "replace"]).then((ok) => { if (!ok) loaded(false); });
      if (!(await ready) || session.stopped) throw new Error("mpv could not open the source.");
    } catch {
      if (this.current === session) {
        await this.stop();
        session.state = "failed";
      }
      throw new Error("This source could not be opened. Refresh sources or select another link.");
    } finally {
      clearTimeout(timeout);
    }
  }

  command(command) {
    const session = this.current;
    if (!session?.conn?.writable || session.stopped) return Promise.resolve(false);
    const requestId = session.nextId++;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        session.requests.delete(requestId);
        resolve(false);
      }, 2500);
      session.requests.set(requestId, (ok) => {
        clearTimeout(timer);
        resolve(ok);
      });
      session.conn.write(JSON.stringify({ command, request_id: requestId }) + "\n");
    });
  }

  status() {
    const session = this.current;
    if (!session) return { state: "idle" };
    if (session.ended && session.state === "playing") return { state: "idle" };
    return { state: session.state, paused: session.paused, volume: session.volume,
      tracks: session.tracks, positionMs: Math.round(session.position * 1000),
      durationMs: Math.round(session.duration * 1000) };
  }

  async subtitles(tracks) {
    if (!Array.isArray(tracks)) return;
    const session = this.current;
    for (const track of tracks.slice(0, 8)) {
      if (this.current !== session || session?.ended || session?.stopped) break;
      let url;
      try { url = networkUrl(track?.url).href; } catch { continue; }
      const language = typeof track?.lang === "string" && /^[a-zA-Z0-9_-]{1,24}$/.test(track.lang) ? track.lang : "";
      await this.command(["sub-add", url, "auto", language, language]);
    }
  }

  async stop() {
    const session = this.current;
    if (!session || session.stopped || session.ended) return;
    if (session.position > 0 && session.duration > 0) {
      this.onProgress({ positionMs: Math.round(session.position * 1000), durationMs: Math.round(session.duration * 1000) });
    }
    if (session.conn?.writable) session.conn.write('{"command":["quit"]}\n');
    session.stopped = true;
    session.state = "idle";
    const exited = await Promise.race([once(session.child, "exit").then(() => true, () => true), delay(END_TIMEOUT, false)]);
    if (!exited) session.child.kill();
  }
}

module.exports = { MpvPlayer, playbackInput };
