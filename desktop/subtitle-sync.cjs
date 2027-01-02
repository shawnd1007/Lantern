// Measure timing from the decoded audio. Only timestamps and a rolling energy
// envelope are used. No microphone, second video stream or transcription.
const { createHash } = require("node:crypto");
const { readFileSync, writeFileSync } = require("node:fs");
const { networkUrl } = require("./transport.cjs");

const RATE = 20; // 50 ms bins
const RANGE = 45 * RATE;
const FILTER = "@lanternSync:lavfi=[asetnsamples=n=960:p=0,astats=metadata=1:reset=1:measure_perchannel=none:measure_overall=RMS_difference,ametadata=mode=print:key=lavfi.astats.Overall.RMS_difference]";
const digest = value => createHash("sha256").update(JSON.stringify(value)).digest("hex");

function parseTimings(text) {
  const cues = [];
  const time = (hours, minutes, seconds, ms) => Number(hours || 0) * 3600 + Number(minutes) * 60 + Number(seconds) + Number(ms) / 1000;
  const stamp = /^(?:(\d{1,3}):)?(\d\d):(\d\d)[.,](\d{3})\s*-->\s*(?:(\d{1,3}):)?(\d\d):(\d\d)[.,](\d{3})/gm;
  for (const match of text.matchAll(stamp)) {
    const start = time(...match.slice(1, 5)), end = time(...match.slice(5, 9));
    if (end > start && end - start < 20) cues.push([start, end]);
    if (cues.length > 18000) return [];
  }
  // ASS/SSA uses centiseconds and a leading layer or Marked field.
  if (!cues.length) {
    const dialogue = /^Dialogue:\s*[^,]*,(\d+):(\d\d):(\d\d)\.(\d\d),(\d+):(\d\d):(\d\d)\.(\d\d),/gim;
    for (const match of text.matchAll(dialogue)) {
      const start = time(...match.slice(1, 4), match[4] + "0");
      const end = time(...match.slice(5, 8), match[8] + "0");
      if (end > start && end - start < 20) cues.push([start, end]);
      if (cues.length > 18000) return [];
    }
  }
  return cues.sort((a, b) => a[0] - b[0]);
}

async function loadTimings(url, signal) {
  // Only the selected track is read. Do not send playback headers or credentials.
  const response = await fetch(networkUrl(url, { addon: true }), {
    signal: AbortSignal.any([signal, AbortSignal.timeout(10000)]), credentials: "omit"
  });
  if (!response.ok || !response.body) return [];
  const chunks = [];
  let length = 0;
  for await (const chunk of response.body) {
    length += chunk.length;
    if (length > 2 * 1024 * 1024) return [];
    chunks.push(chunk);
  }
  const bytes = Buffer.concat(chunks);
  const encoding = bytes[0] === 255 && bytes[1] === 254 ? "utf-16le" :
    bytes[0] === 254 && bytes[1] === 255 ? "utf-16be" : "utf-8";
  return parseTimings(new TextDecoder(encoding).decode(bytes));
}

// Compare speech activity against cue coverage. Prefix sums make the work per
// candidate proportional to the number of lines, not the number of audio frames.
function matchTiming(cues, start, levels) {
  const n = levels.length;
  if (n < RATE * 28 || cues.length < 10) return;
  const sorted = levels.slice().sort((a, b) => a - b);
  const lo = sorted[Math.floor(n * 0.25)], hi = sorted[Math.floor(n * 0.8)];
  if (!Number.isFinite(hi - lo) || hi - lo < 0.25) return;
  const sum = new Float64Array(n + 1);
  let energy = 0;
  for (let i = 0; i < n; i++) {
    const v = Math.min(1, Math.max(0, (levels[i] - lo) / (hi - lo)));
    sum[i + 1] = sum[i] + v;
    energy += v * v;
  }
  const mean = sum[n] / n;
  energy -= mean * mean * n;
  const scores = [];
  for (const rate of [1, 25 * 1001 / 24000, 24000 / (25 * 1001)]) {
    const spans = [];
    for (const [from, to] of cues) {
      const a = Math.round((from * rate - start) * RATE);
      const b = Math.round((to * rate - start) * RATE);
      if (b < -RANGE) continue;
      if (a > n + RANGE) break;
      const prev = spans.at(-1);
      if (prev && prev[1] >= a) prev[1] = Math.max(prev[1], b);
      else spans.push([a, b]);
    }
    for (let shift = -RANGE; shift <= RANGE; shift++) {
      let total = 0, frames = 0, lines = 0;
      for (const span of spans) {
        const a = Math.max(0, span[0] + shift), b = Math.min(n, span[1] + shift);
        if (a >= n) break;
        if (b <= a) continue;
        frames += b - a;
        total += sum[b] - sum[a];
        lines++;
      }
      if (lines < 7 || frames < n * .2 || frames > n * .94) continue;
      const score = (total - mean * frames) / Math.sqrt(energy * frames * (1 - frames / n));
      scores.push({ rate, shift: shift / RATE, score });
    }
  }
  if (!scores.length) return;
  const best = scores.reduce((a, b) => a.score >= b.score ? a : b);
  const end = start + n / RATE;
  // Ambiguous peaks often mean music, repetitive dialogue or an unrelated cut.
  const rival = scores.reduce((top, b) => Math.abs(delayAt(b, end) - delayAt(best, end)) > 1.6
    ? Math.max(top, b.score) : top, 0);
  return { ...best, margin: best.score - rival, end };
}

function delayAt(fit, position) {
  return position - (position - fit.shift) / fit.rate;
}

// Keep a bounded, local map of validated offsets. The key is a digest of the
// actual media and caption timings, never a stream URL or a title on disk.
class TimingCache {
  constructor(file) {
    this.file = file;
    this.entries = new Map();
    try {
      const stored = JSON.parse(readFileSync(file, "utf8"));
      for (const [key, points] of Object.entries(stored).slice(-100)) {
        if (!/^[a-f0-9]{64}$/.test(key) || !Array.isArray(points)) continue;
        this.entries.set(key, points.slice(-120).filter(p => Number.isFinite(p?.at) &&
          Number.isFinite(p.shift) && Math.abs(p.shift) <= 45 && p.rate >= .94 && p.rate <= 1.06));
      }
    } catch { /* First run or an unreadable optional cache. */ }
  }

  nearest(key, position) {
    const points = this.entries.get(key) ?? [];
    let nearest;
    for (const point of points) {
      const distance = Math.abs(position - point.at);
      if (distance < 180 && (!nearest || distance < Math.abs(position - nearest.at))) nearest = point;
    }
    if (nearest) return nearest;
    // A long seek can leave the sampled scene. Extrapolate only a consistent
    // timebase corroborated in several separate scenes of this exact cut.
    if (points.length < 3) return;
    const last = points.at(-1);
    if (points.every(p => p.rate === last.rate && Math.abs(p.shift - last.shift) <= .15) &&
        Math.max(...points.map(p => p.at)) - Math.min(...points.map(p => p.at)) >= 100) return last;
  }

  save(key, point) {
    const points = (this.entries.get(key) ?? []).filter(p => Math.abs(p.at - point.at) > 24);
    this.entries.delete(key);
    this.entries.set(key, [...points.slice(-119), point]);
    if (this.entries.size > 100) this.entries.delete(this.entries.keys().next().value);
    if (this.file) {
      try { writeFileSync(this.file, JSON.stringify(Object.fromEntries(this.entries))); } catch { /* memory only */ }
    }
  }
}

class DialogueSync {
  constructor(cues, identity, cache, position) {
    this.cues = cues;
    this.key = digest([identity, cues]);
    this.cache = cache;
    this.reset(position);
  }

  reset(position) {
    this.levels = [];
    this.lastCheck = -Infinity;
    this.lastFrame = undefined;
    this.candidate = undefined;
    this.fit = this.cache.nearest(this.key, position);
  }

  frame(time, amplitude) {
    if (!Number.isFinite(time) || !Number.isFinite(amplitude) || amplitude < 0) return;
    const tick = Math.floor(time * RATE);
    if (this.lastFrame !== undefined && (tick < this.lastFrame || tick > this.lastFrame + 5)) this.reset(time);
    const level = Math.log(Math.max(1e-9, amplitude));
    if (tick === this.lastFrame) {
      this.levels[this.levels.length - 1] = Math.max(level, this.levels.at(-1));
      return;
    }
    const gap = this.lastFrame === undefined ? 1 : tick - this.lastFrame;
    for (let i = 0; i < gap; i++) this.levels.push(level);
    this.lastFrame = tick;
    if (this.levels.length > RATE * 65) this.levels.splice(0, this.levels.length - RATE * 65);
    if (time - this.lastCheck < 10 || this.levels.length < RATE * 30) return;
    this.lastCheck = time;
    let result = matchTiming(this.cues, (tick + 1 - this.levels.length) / RATE, this.levels);
    // A single long window can straddle two edits. Check the latest scene
    // separately when its speech pattern is much clearer than the full window.
    if (this.levels.length >= RATE * 50) {
      const recent = matchTiming(this.cues, (tick + 1) / RATE - 32, this.levels.slice(-32 * RATE));
      if (recent && recent.margin >= .14 && recent.score >= .47 &&
          (!result || recent.score > result.score + .12)) result = recent;
    }
    if (!result || result.score < .29 || result.margin < .065) return;
    const previous = this.candidate;
    this.candidate = result;
    if (!previous || result.end - previous.end > 32 || previous.rate !== result.rate ||
        Math.abs(result.shift - previous.shift) > .45) return;
    const point = { at: time - this.levels.length / (2 * RATE), rate: result.rate,
      shift: Math.round((result.shift + previous.shift) * 10) / 20 };
    // Shift is the intercept, not the delay at the current playhead. Mixing
    // intercepts across frame rates can move captions by tens of seconds.
    if (this.fit?.rate === point.rate && Math.abs(this.fit.shift - point.shift) < .10)
      point.shift = this.fit.shift;
    this.fit = point;
    const nearest = this.cache.nearest(this.key, point.at);
    if (!nearest || Math.abs(nearest.at - point.at) > 55 || nearest.shift !== point.shift ||
        nearest.rate !== point.rate) this.cache.save(this.key, point);
  }
}

// One controller per playback session. Every player command remains bound to
// that session, including commands following an asynchronous subtitle read.
class SubtitleController {
  constructor(request, cache, identity) {
    this.request = request;
    this.cache = cache;
    this.identity = identity;
    this.manual = new Map();
    this.state = "unavailable";
    this.applied = 0;
  }

  dispose() {
    this.pending?.abort();
    this.pending = undefined;
    this.sync = undefined;
    this.timestamp = undefined;
    this.lastPosition = undefined;
  }

  detach() {
    this.dispose();
    if (this.filter) {
      this.filter = false;
      void this.request(["af", "remove", "@lanternSync"]);
      void this.request(["request_log_messages", "no"]);
    }
  }

  async setDelay(value) {
    const delay = Math.round(value * 100) / 100;
    if (!Number.isFinite(delay) || Math.abs(delay) > 600) return false;
    const request = this.revision = (this.revision ?? 0) + 1;
    this.applied = delay;
    const { ok } = await this.request(["set_property", "sub-delay", delay]);
    if (!ok && request === this.revision) {
      this.applied = undefined;
      this.state = "failed";
    }
    return ok;
  }

  adjust(delay) {
    this.manual.set(this.id, delay);
    this.detach();
    this.state = this.url ? "manual" : "unavailable";
    return this.setDelay(delay);
  }

  select(id, url, position) {
    this.detach();
    this.id = id;
    this.url = url;
    const saved = this.manual.get(id);
    this.state = url ? "manual" : "unavailable";
    if (this.applied !== (saved ?? 0)) void this.setDelay(saved ?? 0);
    if (url && saved === undefined) void this.enable(position);
  }

  async enable(position) {
    if (!this.url || this.pending) return false;
    const pending = this.pending = new AbortController();
    this.state = "measuring";
    this.manual.delete(this.id);
    if (this.applied) void this.setDelay(0);
    try {
      const cues = await loadTimings(this.url, pending.signal);
      if (pending.signal.aborted) return false;
      if (cues.length < 10) {
        this.state = "unavailable";
        this.dispose();
        return false;
      }
      this.sync = new DialogueSync(cues, this.identity, this.cache, position);
      this.update(position);
      this.filter = true;
      void this.request(["request_log_messages", "v"]);
      const result = await this.request(["af", "add", FILTER]);
      if (pending.signal.aborted) return false;
      if (!result.ok) throw Error("Audio analysis unavailable");
      return true;
    } catch {
      if (!pending.signal.aborted) {
        this.detach();
        this.state = "failed";
      }
      return false;
    }
  }

  read(message) {
    if (!this.sync || !message.prefix?.startsWith("ffmpeg") || !message.text?.includes("Parsed_ametadata_")) return;
    const stamp = message.text.match(/pts_time:([-\d.e+]+)/);
    if (stamp) this.timestamp = Number(stamp[1]);
    const amplitude = message.text.match(/RMS_difference=([-\d.e+]+)/);
    if (amplitude && this.timestamp !== undefined) {
      this.sync.frame(this.timestamp, Number(amplitude[1]));
      this.timestamp = undefined;
    }
  }

  update(position) {
    if (!this.sync || this.state === "failed") return;
    // The audio frames handle discontinuities themselves. A delayed position
    // event must not erase a window that has already been measured after a seek.
    if (Math.abs(position - (this.lastPosition ?? position)) > 3 &&
        (this.sync.lastFrame === undefined || Math.abs(this.sync.lastFrame / RATE - position) > 3)) {
      this.sync.reset(position);
    }
    this.lastPosition = position;
    const fit = this.sync.fit;
    this.state = fit ? "matched" : "measuring";
    // For PAL/NTSC conversions the required delay changes continuously.
    const offset = fit ? delayAt(fit, position) : 0;
    if (Math.abs(offset - this.applied) >= .045) void this.setDelay(offset);
  }
}

module.exports = { SubtitleController, FILTER, parseTimings, loadTimings, matchTiming, delayAt, TimingCache, DialogueSync, digest };
