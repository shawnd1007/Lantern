const { spawn } = require("node:child_process");
const { randomUUID } = require("node:crypto");
const { once } = require("node:events");
const { existsSync } = require("node:fs");
const net = require("node:net");
const { createInterface } = require("node:readline");
const { setTimeout: delay } = require("node:timers/promises");
const { networkUrl } = require("./transport.cjs");
const { isAddonErrorVideo, isAddonErrorRequest, isCurlCertificateError, isUnavailableMedia, endedNormally, englishAudio } = require("./playback-policy.cjs");

const START_TIMEOUT = 15000;
const STALL_TIMEOUT = 15000;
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

function launchWindows(binary, options, windowHandle) {
  if (typeof windowHandle !== "string" || !/^[1-9]\d{0,9}$/.test(windowHandle) ||
    Number(windowHandle) > 0xffffffff) throw new Error("The in-app video surface is missing.");
  if (!existsSync(binary)) throw new Error("The bundled mpv player is missing.");
  const endpoint = "\\\\.\\pipe\\lantern-player-" + randomUUID();
  const args = options.map((option) => "--" + option);
  args.push("--input-ipc-server=" + endpoint, "--wid=" + windowHandle, "--hwdec=auto-safe",
    "--no-input-cursor", "--no-window-dragging", "--no-taskbar-progress");
  const child = spawn(binary, args, { stdio: "ignore", windowsHide: true, shell: false });
  return { child, endpoint };
}

class MpvPlayer {
  constructor(binary, onProgress = () => {}, muteOutput = false, onEnded = () => {}, launch = launchWindows) {
    this.binary = binary;
    this.onProgress = onProgress;
    this.muteOutput = muteOutput;
    this.onEnded = onEnded;
    this.current = null;
    this.launch = launch;
    this.launchGeneration = 0;
  }

  async play(input, windowHandle) {
    const source = playbackInput(input);
    if (isAddonErrorVideo(source.url)) throw new Error("The add-on returned an unavailable video.");
    const generation = ++this.launchGeneration;
    await this.stop(false);
    if (generation !== this.launchGeneration) throw new Error("Playback was superseded.");

    try {
      await this.openSource(input, source, windowHandle);
    } catch (error) {
      if (process.platform !== "win32" || generation !== this.launchGeneration ||
        this.current?.reason !== "tls-certificate") throw error;
      // FFmpeg uses Schannel on Windows, which can fetch missing trust roots via CryptoAPI.
      await this.openSource(input, source, windowHandle, true);
    }
  }

  async openSource(input, { url, headers, start, title }, windowHandle, useWindowsTrust = false) {
    const scale = input.subtitleScale;
    const args = ["config=no", "terminal=no", "idle=yes", "ytdl=no", "load-scripts=no",
      "resume-playback=no", "save-position-on-quit=no", "load-unsafe-playlists=no", "tls-verify=yes",
      "alang=eng,en", "network-timeout=10", "osc=no", "input-default-bindings=no", "input-vo-keyboard=no",
      "sub-scale=" + (Number.isFinite(scale) ? Math.min(1.8, Math.max(0.6, scale)) : 1)];
    if (this.muteOutput) args.push("ao=null");
    if (useWindowsTrust) args.push("curl-enabled=no");
    const { child, endpoint } = this.launch(this.binary, args, windowHandle);

    const session = { child, conn: null, state: "playing", ended: false, stopped: false,
      loaded: false, live: input.live === true, position: 0, duration: 0, paused: false, volume: this.volume ?? 100,
      lastAdvance: performance.now(), reason: undefined, tracks: [], nextId: 10, requests: new Map() };
    this.current = session;
    let loaded;
    let curlCertificateFailed = false;
    const ready = new Promise((resolve) => { loaded = resolve; });
    const finish = (state) => {
      session.ended = true;
      session.state = state;
      session.conn?.destroy();
      for (const resolve of session.requests.values()) resolve({ ok: false });
      session.requests.clear();
      loaded(false);
    };
    child.once("error", () => finish("failed"));
    child.once("exit", () => finish(session.stopped || session.state === "idle" ? session.state : "failed"));
    const timeout = setTimeout(() => {
      session.reason = "startup-timeout";
      loaded(false);
    }, START_TIMEOUT);
    try {
      const conn = await connectPipe(endpoint, () => session.ended || session.stopped);
      if (session.ended || session.stopped || this.current !== session) {
        conn.destroy();
        throw new Error("Playback was superseded.");
      }
      session.conn = conn;
      child.setConnection?.(conn);
      const pipeFailed = () => {
        if (session.ended || session.stopped) return;
        session.reason ??= "pipe-closed";
        loaded(false);
        child.kill();
      };
      conn.on("error", pipeFailed);
      const lines = createInterface({ input: conn });
      // readline forwards input errors even when the socket has its own listener.
      lines.on("error", pipeFailed);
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
          resolve({ ok: message.error === "success", data: message.data });
        }
        switch (message.event) {
          case "playback-restart":
            loaded(true);
            break;
          case "log-message":
            if (!session.loaded && isCurlCertificateError(message)) curlCertificateFailed = true;
            // mpv sees the provider redirect during its own request. Match only known error assets.
            if (!session.loaded && isAddonErrorRequest(message)) {
              session.reason = "provider-error";
              loaded(false);
            }
            break;
          case "property-change":
            if (message.name === "pause" && typeof message.data === "boolean") {
              session.paused = message.data;
              session.lastAdvance = performance.now();
            }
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
            if (message.name === "time-pos") {
              if (message.data !== session.position) session.lastAdvance = performance.now();
              session.position = message.data;
            }
            if (message.name === "duration") session.duration = message.data;
            if (session.loaded && (message.name === "duration" ||
              session.position < (session.reportedAt ?? 0) || session.position - (session.reportedAt ?? 0) >= 1)) {
              session.reportedAt = session.position;
              report();
            }
            break;
          case "end-file": {
            const complete = endedNormally(message.reason, session);
            session.state = complete ? "idle" : "failed";
            const failure = !session.loaded && message.reason === "error" && curlCertificateFailed
              ? "tls-certificate" : "stream-ended";
            session.reason = complete ? "eof" : session.reason ?? failure;
            if (complete) {
              if (session.duration > 0) {
                session.position = session.duration;
                report();
              }
              this.onEnded();
            }
            loaded(false);
            if (!session.stopped) void this.command(["quit"]);
            break;
          }
        }
      });
      await this.command(["set_property", "volume", session.volume]);
      await Promise.all(["time-pos", "duration", "pause", "volume", "track-list"].map((property, index) =>
        this.command(["observe_property", index + 1, property])));
      if (title) await this.command(["set_property", "force-media-title", title]);
      if (headers.length) await this.command(["set_property", "http-header-fields", headers]);
      if (start > 0) await this.command(["set_property", "start", String(start)]);
      await this.command(["request_log_messages", "trace"]);
      void this.command(["loadfile", url, "replace"]).then((ok) => { if (!ok) loaded(false); });
      if (!(await ready) || session.stopped || session.ended || session.reason === "provider-error") {
        throw new Error("mpv could not open the source.");
      }
      const [metadata, duration, format, tracks] = await Promise.all(
        ["metadata", "duration", "file-format", "track-list"].map((property) => this.request(["get_property", property])));
      if (session.reason === "provider-error" || isUnavailableMedia({
        title, metadata: metadata.data, format: format.data,
        duration: Number(duration.data ?? session.duration), live: session.live, longForm: input.longForm === true
      })) {
        session.reason = "provider-error";
        throw new Error("The source is an unavailable video.");
      }
      if (session.stopped || session.ended || session.state !== "playing") throw new Error("The source stopped.");
      const audio = englishAudio(tracks.data);
      if (audio && !audio.selected) await this.command(["set_property", "aid", audio.id]);
      if (session.stopped || session.ended || session.state !== "playing" || session.reason === "provider-error") {
        throw new Error("The source stopped.");
      }
      void this.command(["request_log_messages", "no"]);
      session.loaded = true;
      session.lastAdvance = performance.now();
    } catch {
      if (this.current === session) {
        await this.stop(false);
        session.state = "failed";
      }
      throw new Error("This source could not be opened. Refresh sources or select another link.");
    } finally {
      clearTimeout(timeout);
    }
  }

  command(command) {
    return this.request(command).then((result) => result.ok);
  }

  request(command) {
    const session = this.current;
    if (!session?.conn?.writable || session.stopped) return Promise.resolve({ ok: false });
    const requestId = session.nextId++;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        session.requests.delete(requestId);
        resolve({ ok: false });
      }, 2500);
      session.requests.set(requestId, (result) => {
        clearTimeout(timer);
        resolve(result);
      });
      session.conn.write(JSON.stringify({ command, request_id: requestId }) + "\n", (error) => {
        if (!error) return;
        session.requests.get(requestId)?.({ ok: false });
        session.requests.delete(requestId);
      });
    });
  }

  status() {
    const session = this.current;
    if (!session) return { state: "idle" };
    if (session.loaded && session.state === "playing" && !session.paused &&
      performance.now() - session.lastAdvance >= STALL_TIMEOUT) {
      session.state = "failed";
      session.reason = "stalled";
    }
    return { state: session.state, reason: session.reason, paused: session.paused, volume: session.volume,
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

  async stop(cancelPending = true) {
    if (cancelPending) ++this.launchGeneration;
    const session = this.current;
    if (!session || session.ended) return;
    if (session.stopping) return session.stopping;
    if (session.loaded && session.position > 0 && session.duration > 0) {
      this.onProgress({ positionMs: Math.round(session.position * 1000), durationMs: Math.round(session.duration * 1000) });
    }
    session.stopped = true;
    session.state = "idle";
    if (session.conn?.writable) session.conn.write('{"command":["quit"]}\n', (error) => {
      if (error && !session.ended) session.child.kill();
    });
    session.stopping = Promise.race([
      once(session.child, "exit").then(() => true, () => true), delay(END_TIMEOUT, false)
    ]).then(async (exited) => {
      if (!exited) await session.child.kill();
    });
    return session.stopping;
  }
}

module.exports = { MpvPlayer, playbackInput };
