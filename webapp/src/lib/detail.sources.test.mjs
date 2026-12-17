import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";
import { SleepTimer } from "../../../desktop/sleep-timer.cjs";

// Real detail rendering/actions/ranking/paging; only transport, storage and the video sink are fixtures.
const mocks = {
  "../lib/addon": `export const fetchMeta=(a,t,id)=>globalThis.detailFixture.meta(id);
    export const fetchStreams=(a,t,id)=>globalThis.detailFixture.streams(id);
    export const fetchSimilar=async()=>[];
    export const fetchSubtitles=async(a,t,id,stream)=>globalThis.detailFixture.subtitleLookup?.(id,stream) ?? [];`,
  "../lib/player": `export const play=async(url,title,options)=>{globalThis.detailFixture.played.push({url,title,options});};
    export const currentPlayToken=()=>1; export const setSkipSegments=()=>{};
    export const close=()=>globalThis.detailFixture.closePlayer?.();
    export const isPlayerOpen=()=>globalThis.detailFixture.playerOpen?.() ?? false;`,
  "../lib/desktop": `export const isDesktop=()=>false; export const nativePlaybackOwned=()=>false;`,
  "../lib/store": `export const cwPosition=(id)=>globalThis.detailFixture.positions?.get(id) ?? 0;
    export const cwProgress=()=>0; export const cwResumeId=()=>null;
    export const capturePlaybackSource=(type,title,video)=>(preference,seriesChoice)=>{
      const sources=globalThis.detailFixture.sources;
      sources.set(video, preference);
      if(seriesChoice) sources.set(title, preference);
    };
    export const savedPlaybackSource=(type,title,video)=>{
      const sources=globalThis.detailFixture.sources;
      if(sources.has(video)) return {preference:sources.get(video),sameVideo:true};
      if(sources.has(title)) return {preference:sources.get(title),sameVideo:false};
    };
    export const inLibrary=()=>false; export const toggleLibrary=()=>{};
    export const localPlaybackIdentity=(type,id)=>type+":"+id;
    export const localWatchedIds=()=>globalThis.detailFixture.watched??new Set();
    export const hasNativeAccountProjection=()=>false; export const canEditAccountWatchlist=()=>false;
    export const inAccountWatchlist=()=>false; export const setAccountWatchlist=()=>false;`,
  "../lib/settings": `export const getSettings=()=>({useAddonOrder:true,hideWords:"",requireWords:"",safetyFilter:"off"});`,
  "../lib/trailer": `export const resolveBackendTrailer=async()=>null; export const userTrailerLang=()=>"en";`,
  "../lib/skip": `export const fetchSkipSegments=async()=>[];`,
  "./board": `export const posterCard=()=>""; export const watchedBadge=()=>"Watched";`,
};
const nativeMocks = {
  "./store": `export const cwPosition=(id)=>globalThis.detailFixture.positions?.get(id) ?? 0;
    export const captureLocalPlayback=()=>()=>{};
    export const captureProgressAdmission=()=>null; export const recordProgress=(item,position,duration)=>globalThis.detailFixture.progress.push({id:item.resumeId,position,duration});`,
  "./settings": `export const getSettings=()=>({skipStep:10,subtitleScale:1});`,
  "./windowsPlayback": `export class WindowsPlayback {
    constructor(host, title, skip, hasNextEpisode) { host.hasNextEpisode = hasNextEpisode; }
    async layout() { return true; }
    dispose() {}
    showSource() {}
    setSubtitleOptions(tracks) { globalThis.detailFixture.subtitleSelections?.push(tracks); }
    sync() {}
  }`,
};
registerHooks({ resolve(specifier, context, next) {
  const mock = context.parentURL?.endsWith("/views/detail.ts") ? mocks[specifier]
    : context.parentURL?.endsWith("/lib/nativePlayer.ts") ? nativeMocks[specifier] : undefined;
  if (mock) {
    return { url: `data:text/javascript,${encodeURIComponent(mock)}`, shortCircuit: true };
  }
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const url = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(url))) return { url: url.href, shortCircuit: true };
  }
  return next(specifier, context);
} });
class Element {
  innerHTML = "";
  dataset;
  constructor(dataset = {}) { this.dataset = dataset; }
  closest() { return this; }
  querySelector() { return null; }
}
globalThis.HTMLElement = Element;
globalThis.HTMLInputElement = class extends Element {};
globalThis.HTMLSelectElement = class extends Element {};
const documentEvents = new EventTarget();
globalThis.document = {
  title: "",
  addEventListener: (type, listener) => documentEvents.addEventListener(type, listener),
  removeEventListener: (type, listener) => documentEvents.removeEventListener(type, listener),
  dispatchEvent: event => documentEvents.dispatchEvent(event),
  getElementById: () => globalThis.detailFixture?.playerHost ?? null,
};
const { openDetail, closeDetail, handleDetailClick } = await import("../views/detail.ts");
const { closeNative } = await import("./nativePlayer.ts");
const flush = () => new Promise(resolve => setImmediate(resolve));
const action = (name, data = {}) => handleDetailClick(new Element({ action: name, ...data }));
const group = (base, count = 1) => ({ transportUrl: base, addonName: base,
  streams: Array.from({ length: count }, (_, i) => ({ url: `https://media.invalid/${base}/${i}`, name: "1080p" })) });
const movie = id => ({ id, type: "movie", name: id });
const series = { id: "tt123", type: "series", name: "Series", videos: [1, 2, 3].map(episode =>
  ({ id: `tt123:1:${episode}`, season: 1, episode, title: `Episode ${episode}` })) };
function fixture(meta = movie, streams = async () => []) {
  globalThis.detailFixture = { meta: async id => meta(id), streams, played: [], sources: new Map(), positions: new Map() };
  return globalThis.detailFixture;
}
function deferred() { let resolve; const promise = new Promise(done => { resolve = done; }); return { promise, resolve }; }

test("source pages keep add-on order, exact click identity and reset on filtering", async () => {
  const f = fixture(movie, async () => [group("a", 50), group("b", 50)]);
  const host = new Element();
  await openDetail(host, [], "movie", "tt1"); await flush();
  await action("toggle-sources");
  assert.equal((host.innerHTML.match(/data-action="play-stream"/g) ?? []).length, 40);
  await action("source-page", { page: "1" });
  assert.match(host.innerHTML, /Sources 41–80 of 100/);
  await action("play-stream", { base: "b", index: "0" });
  assert.equal(f.played[0].url, "https://media.invalid/b/0");
  await action("filter", { base: "b" });
  assert.match(host.innerHTML, /Sources 1–40 of 50/);
  closeDetail();
});
test("no-source refresh is recoverable and double clicks start only one request", async () => {
  const pending = deferred(); let calls = 0;
  fixture(movie, async () => ++calls === 1 ? [] : pending.promise);
  const host = new Element();
  await openDetail(host, [], "movie", "tt1"); await flush();
  assert.match(host.innerHTML, /data-action="refresh-sources"/);
  const refresh = action("refresh-sources");
  await action("refresh-sources");
  assert.equal(calls, 2);
  pending.resolve([group("recovered")]); await refresh;
  assert.match(host.innerHTML, /data-action="play-best"/);
  closeDetail();
});
test("a slower previous title cannot repaint a newer title", async () => {
  const pending = deferred();
  fixture(id => id === "ttA" ? pending.promise : movie(id), async id => [group(id)]);
  const host = new Element();
  const old = openDetail(host, [], "movie", "ttA");
  await openDetail(host, [], "movie", "ttB"); await flush();
  pending.resolve(movie("ttA")); await old;
  assert.match(host.innerHTML, />ttB</); assert.doesNotMatch(host.innerHTML, />ttA</);
  closeDetail();
});
test("closing an episode invalidates its sources and next-episode callback cannot play a later title", async () => {
  const pending = deferred();
  const f = fixture(id => id === series.id ? series : movie(id), async id => id === "tt123:1:2" ? pending.promise : [group(id)]);
  const host = new Element();
  await openDetail(host, [], "series", series.id);
  await action("open-episode", { videoId: "tt123:1:1" });
  await action("play-best");
  assert.equal(f.played.length, 1);
  f.played[0].options.onNextEpisode(); await flush();
  await openDetail(host, [], "movie", "ttOther"); await flush();
  pending.resolve([group("stale-episode")]); await flush();
  assert.equal(f.played.length, 1, "stale next callback must not auto-play the new title's sources");
  assert.doesNotMatch(host.innerHTML, /stale-episode/);
  closeDetail();
});
test("closing an episode prevents late sources from appearing on the series overview", async () => {
  const pending = deferred();
  fixture(() => series, async () => pending.promise);
  const host = new Element();
  await openDetail(host, [], "series", series.id);
  const opening = action("open-episode", { videoId: "tt123:1:1" });
  await action("close-episode");
  pending.resolve([group("late")]); await opening;
  assert.doesNotMatch(host.innerHTML, /data-action="play-best"|data-action="refresh-sources"/);
  closeDetail();
});

async function windowsSeries(t, streams = async id => [group(id)], { platform, choose, subtitleLookup } = {}) {
  t.mock.timers.enable({ apis: ["setInterval"] });
  const show = { ...series, videos: [...series.videos, { id: "tt123:2:1", season: 2, episode: 1 }] };
  const f = fixture(() => show, streams);
  f.subtitleLookup = subtitleLookup;
  f.subtitleSelections = [];
  f.progress = [];
  f.detailHost = new Element();
  const classes = new Set(["hidden"]);
  f.playerHost = Object.assign(new Element(), {
    classList: { add: name => classes.add(name), remove: name => classes.delete(name) },
    setAttribute() {}, focus() {},
  });
  f.playerOpen = () => !classes.has("hidden");
  f.closePlayer = closeNative;
  let state = { state: "idle" };
  let elapsed, progress;
  const sleep = new SleepTimer(() => elapsed?.(), { now: () => 10000, schedule: () => 1, clear() {} });
  globalThis.lantern = {
    platform,
    async stop(keepPlaybackSettings) {
      if (!keepPlaybackSettings) sleep.cancel();
      if (state.state === "playing" && state.durationMs > 0) progress?.(state);
      state = { state: "idle" };
    },
    async play(input) {
      f.played.push(input);
      state = { state: "playing" };
      return true;
    },
    async status() { return { ...state, sleep: sleep.status() }; },
    onProgress(handler) { progress = handler; return () => { progress = undefined; }; },
    onSleepElapsed(handler) { elapsed = handler; return () => { elapsed = undefined; }; },
    async subtitles() {},
  };
  t.after(async () => {
    await closeNative();
    delete globalThis.lantern;
    closeDetail();
  });
  const host = f.detailHost;
  const open = () => openDetail(host, [], "series", show.id, "tt123:1:2");
  await open(); await flush();
  if (choose) await action("play-stream", { base: "anime", index: "1" });
  else await action("play-best");
  return {
    ...f, sleep, host, open,
    clickNext() { f.playerHost.onclick({ target: new Element({ nativeAction: "next-episode" }) }); },
    setPosition(positionMs, durationMs) { Object.assign(state, { positionMs, durationMs }); },
    async endEpisode() {
      progress?.({ positionMs: 24000, durationMs: 24000 });
      state = { state: "idle", reason: "eof" };
      sleep.endVideo();
      t.mock.timers.tick(350);
      await flush();
    },
  };
}

test("Windows autoplay keeps the original sleep deadline across episodes and seasons", async t => {
  const f = await windowsSeries(t, undefined, { platform: "windows" });
  const armed = f.sleep.set({ option: 15, action: "sleep-displays" });
  await f.endEpisode();
  assert.equal(f.played[1]?.title, "Series · S1E3");
  assert.deepEqual(f.sleep.status(), armed);
  await f.endEpisode();
  assert.equal(f.played[2]?.title, "Series · S2E1");
  assert.deepEqual(f.sleep.status(), armed);
});

test("macOS autoplay keeps the original sleep deadline across episodes and seasons", async t => {
  const f = await windowsSeries(t, undefined, { platform: "macos" });
  const armed = f.sleep.set({ option: 15, action: "sleep-displays" });
  await f.endEpisode();
  assert.equal(f.played[1]?.title, "Series · S1E3");
  assert.deepEqual(f.sleep.status(), armed);
  await f.endEpisode();
  assert.equal(f.played[2]?.title, "Series · S2E1");
  assert.deepEqual(f.sleep.status(), armed);
});

function animeGroup(id, { skipDub = false, ticket = "first" } = {}) {
  const streams = ["Sub", "Dub"].filter((edition) => !skipDub || edition !== "Dub").map((edition) => ({
    name: `1080p ${edition}`,
    url: `https://media.invalid/${id}/${edition}.mkv?token=${ticket}`,
    behaviorHints: { filename: `Series - ${id.split(":").at(-1)} [${edition}].mkv`, bingeGroup: `Series-${edition}-1080p` },
  }));
  return { transportUrl: "anime", addonName: "Anime", streams };
}

test("Windows resumes the selected dub with a fresh link and carries it into autoplay", async t => {
  let ticket = "first";
  const f = await windowsSeries(t, async id => [animeGroup(id, { ticket })], { platform: "windows", choose: true });
  assert.match(f.played[0].url, /Dub\.mkv/);
  await closeNative();
  ticket = "refreshed";
  f.positions.set("tt123:1:2", 18);
  await f.open(); await flush();
  assert.match(f.host.innerHTML, /Saved source/);
  assert.match(f.host.innerHTML, /Choose source/);
  await action("choose-source");
  assert.match(f.host.innerHTML, /class="badge">Saved</);
  await action("play-best");
  assert.match(f.played[1].url, /Dub\.mkv\?token=refreshed/);
  assert.equal(f.played[1].start, 18);
  await f.endEpisode();
  assert.match(f.played[2].url, /tt123:1:3\/Dub\.mkv/);
});

test("macOS resumes the selected dub with a fresh link and carries it into autoplay", async t => {
  let ticket = "first";
  const f = await windowsSeries(t, async id => [animeGroup(id, { ticket })], { platform: "macos", choose: true });
  assert.match(f.played[0].url, /Dub\.mkv/);
  await closeNative();
  ticket = "refreshed";
  f.positions.set("tt123:1:2", 18);
  await f.open(); await flush();
  assert.match(f.host.innerHTML, /Saved source/);
  assert.match(f.host.innerHTML, /Choose source/);
  await action("choose-source");
  assert.match(f.host.innerHTML, /class="badge">Saved</);
  await action("play-best");
  assert.match(f.played[1].url, /Dub\.mkv\?token=refreshed/);
  assert.equal(f.played[1].start, 18);
  await f.endEpisode();
  assert.match(f.played[2].url, /tt123:1:3\/Dub\.mkv/);
});

test("Windows offers source selection if the saved edition is gone and keeps the episode position", async t => {
  let skipDub = false;
  const f = await windowsSeries(t, async id => [animeGroup(id, { skipDub })], { platform: "windows", choose: true });
  await closeNative();
  skipDub = true;
  f.positions.set("tt123:1:2", 27);
  await f.open(); await flush();
  await action("play-best");
  assert.equal(f.played.length, 1);
  assert.match(f.host.innerHTML, /Saved source unavailable/);
  assert.match(f.host.innerHTML, /data-action="play-stream"/);
  await action("play-stream", { base: "anime", index: "0" });
  assert.match(f.played[1].url, /Sub\.mkv/);
  assert.equal(f.played[1].start, 27);
  await f.endEpisode();
  assert.match(f.played[2].url, /tt123:1:3\/Sub\.mkv/);
});

test("macOS offers source selection if the saved edition is gone and keeps the episode position", async t => {
  let skipDub = false;
  const f = await windowsSeries(t, async id => [animeGroup(id, { skipDub })], { platform: "macos", choose: true });
  await closeNative();
  skipDub = true;
  f.positions.set("tt123:1:2", 27);
  await f.open(); await flush();
  await action("play-best");
  assert.equal(f.played.length, 1);
  assert.match(f.host.innerHTML, /Saved source unavailable/);
  assert.match(f.host.innerHTML, /data-action="play-stream"/);
  await action("play-stream", { base: "anime", index: "0" });
  assert.match(f.played[1].url, /Sub\.mkv/);
  assert.equal(f.played[1].start, 27);
  await f.endEpisode();
  assert.match(f.played[2].url, /tt123:1:3\/Sub\.mkv/);
});

test("subtitle discovery follows the active episode source and ignores a late response for a different cut", async t => {
  const firstLookup = deferred();
  const ids = [];
  const f = await windowsSeries(t, async id => [group(id, 2)], { subtitleLookup: async (id, stream) => {
    ids.push([id, stream.url]);
    if (ids.length === 1) return firstLookup.promise;
    return [{ url: "https://sub.invalid/new-cut.srt", lang: "en" }];
  } });
  f.playerHost.onclick({ target: new Element({ nativeAction: "next-source" }) });
  await flush();
  assert.equal(f.played.length, 2);
  assert.deepEqual(ids, f.played.map(input => ["tt123:1:2", input.url]));
  firstLookup.resolve([{ url: "https://sub.invalid/old-cut.srt", lang: "en" }]);
  await flush();
  assert.deepEqual(f.subtitleSelections.flat().map(track => track.url), ["https://sub.invalid/new-cut.srt"]);
});

test("manual Windows skip saves the partial position, crosses seasons once and stops at the finale", async t => {
  const f = await windowsSeries(t);
  const armed = f.sleep.set({ option: 15, action: "sleep-displays" });
  assert.equal(f.playerHost.hasNextEpisode, true);
  f.setPosition(9000, 24000);
  f.clickNext();
  f.clickNext();
  await flush();
  assert.deepEqual(f.progress, [{ id: "tt123:1:2", position: 9, duration: 24 }]);
  assert.deepEqual(f.played.map(p => p.title), ["Series · S1E2", "Series · S1E3"]);
  const pressN = extra => document.dispatchEvent(Object.assign(new Event("keydown", { cancelable: true }), { key: "n", ...extra }));
  assert.equal(pressN({ repeat: true }), true);
  assert.equal(pressN({ ctrlKey: true }), true);
  assert.equal(pressN(), false);
  await flush();
  assert.equal(f.played[2].title, "Series · S2E1");
  assert.equal(f.playerHost.hasNextEpisode, false);
  assert.equal(pressN(), true);
  f.clickNext();
  await flush();
  assert.equal(f.played.length, 3);
  assert.deepEqual(f.sleep.status(), armed);
});

test("manual skip opens the next episode's source list when no source is playable", async t => {
  const f = await windowsSeries(t, async id => id === "tt123:1:3" ? [] : [group(id)]);
  f.clickNext();
  await flush();
  assert.equal(f.playerOpen(), false);
  assert.equal(f.played.length, 1);
  assert.match(f.detailHost.innerHTML, /Episode 3/);
  assert.match(f.detailHost.innerHTML, /data-action="refresh-sources"/);
});

test("Back cancels a manual skip while the next episode's sources load", async t => {
  const pending = deferred();
  const f = await windowsSeries(t, async id => id === "tt123:1:3" ? pending.promise : [group(id)]);
  f.clickNext();
  await flush();
  await closeNative();
  pending.resolve([group("late")]);
  await flush();
  assert.equal(f.playerOpen(), false);
  assert.equal(f.played.length, 1);
});

test("end-of-video sleep wins over Windows episode autoplay", async t => {
  const f = await windowsSeries(t);
  f.sleep.set({ option: "end", action: "sleep-displays" });
  await f.endEpisode();
  assert.equal(f.played.length, 1);
  assert.equal(f.playerOpen(), false);
});

test("an expiring Windows timer prevents a late next-episode source from starting", async t => {
  const pending = deferred();
  const f = await windowsSeries(t, async id => id === "tt123:1:3" ? pending.promise : [group(id)]);
  f.sleep.set({ option: 15, action: "sleep-displays" });
  await f.endEpisode();
  assert.equal(f.playerOpen(), true);
  f.sleep.finish();
  pending.resolve([group("late")]);
  await flush();
  assert.equal(f.played.length, 1);
  assert.equal(f.playerOpen(), false);
});

test("Windows queues Watch once during lookup and cancels on Episodes", async t => {
  const pending = deferred();
  const f = await windowsSeries(t, async id => id.endsWith(":3") ? pending.promise : [group(id)], { platform: "windows" });
  await closeNative();
  const opening = action("open-episode", { videoId: "tt123:1:3" });
  await action("play-best");
  await action("play-best");
  assert.match(f.host.innerHTML, /Starting when ready/);
  pending.resolve([group("episode-three")]);
  await opening;
  await flush();
  assert.deepEqual(f.played.map(p => p.title), ["Series · S1E2", "Series · S1E3"]);
  await closeNative();
  const cancelled = action("play-episode", { videoId: "tt123:2:1" });
  await action("close-episode");
  await cancelled;
  await flush();
  assert.equal(f.played.length, 2);
});
