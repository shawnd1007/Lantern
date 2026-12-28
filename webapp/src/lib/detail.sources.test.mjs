import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

// Real detail rendering/actions/ranking/paging; only transport, storage and the video sink are fixtures.
const mocks = {
  "../lib/addon": `export const fetchMeta=(a,t,id)=>globalThis.detailFixture.meta(id);
    export const fetchStreams=(a,t,id)=>globalThis.detailFixture.streams(id);
    export const fetchSimilar=async()=>[]; export const fetchSubtitles=async()=>[];`,
  "../lib/player": `export const play=async(url,title,options)=>{globalThis.detailFixture.played.push({url,title,options});};
    export const currentPlayToken=()=>1; export const setSkipSegments=()=>{};
    export const close=()=>{}; export const isPlayerOpen=()=>false;`,
  "../lib/desktop": `export const isDesktop=()=>false; export const nativePlaybackOwned=()=>false;`,
  "../lib/nativePlayer": `export const playNative=async(stream,title,options)=>{globalThis.detailFixture.played.push({url:stream.url,stream,title,options});};
    export const releaseNative=()=>{};`,
  "../lib/store": `export const correctEpisode=()=>{}; export const cwPosition=()=>globalThis.detailFixture.position??0; export const cwProgress=()=>0;
    export const cwResumeId=()=>globalThis.detailFixture.resumeId??null;
    export const savedPlaybackSource=(type,title,video)=>{
      const fixture=globalThis.detailFixture;
      const exact=fixture.sourcesByVideo.get(video);
      return exact ? {preference:exact,sameVideo:true} : fixture.seriesChoice && video!==title
        ? {preference:fixture.seriesChoice,sameVideo:false} : undefined;
    };
    export const capturePlaybackSource=(type,title,video)=>(preference,seriesChoice)=>{
      const fixture=globalThis.detailFixture;
      fixture.sourcesByVideo.set(video,preference);
      if (seriesChoice) fixture.seriesChoice=preference;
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
registerHooks({ resolve(specifier, context, next) {
  if (context.parentURL?.endsWith("/views/detail.ts") && mocks[specifier]) {
    return { url: `data:text/javascript,${encodeURIComponent(mocks[specifier])}`, shortCircuit: true };
  }
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const url = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(url))) return { url: url.href, shortCircuit: true };
  }
  return next(specifier, context);
} });
class Element {
  innerHTML = "";
  style = {};
  classList = { contains: () => false };
  appendChild(child) { this.innerHTML = child.innerHTML; }
  addEventListener() {}
  dataset;
  constructor(dataset = {}) { this.dataset = dataset; }
  closest() { return this; }
  querySelector() { return null; }
}
globalThis.HTMLElement = Element;
const documentClasses = new Set();
globalThis.document = { createElement: () => new Element(), title: "", documentElement: { classList: { contains: entry => documentClasses.has(entry) } } };
const { openDetail, closeDetail, handleDetailClick } = await import("../views/detail.ts");
const flush = () => new Promise(resolve => setImmediate(resolve));
const action = (name, data = {}) => handleDetailClick(new Element({ action: name, ...data }));
const group = (base, count = 1) => ({ transportUrl: base, addonName: base,
  streams: Array.from({ length: count }, (_, i) => ({ url: `https://media.invalid/${base}/${i}`, name: "1080p" })) });
const movie = id => ({ id, type: "movie", name: id });
const series = { id: "tt123", type: "series", name: "Series", videos: [1, 2, 3].map(episode =>
  ({ id: `tt123:1:${episode}`, season: 1, episode, title: `Episode ${episode}` })) };
function fixture(meta = movie, streams = async () => []) {
  globalThis.detailFixture = { meta: async id => meta(id), streams, played: [], sourcesByVideo: new Map() };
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
test("Android manual source and quality selections play only the requested stream", async t => {
  documentClasses.add("lantern-android");
  documentClasses.add("lantern-android-tv");
  globalThis.lantern = { platform: "android" };
  t.after(() => {
    documentClasses.clear();
    delete globalThis.lantern;
    closeDetail();
  });
  const f = fixture(movie, async () => {
    const first = group("a", 3);
    first.streams[0].name = "1080p WEB";
    return [first, group("b", 2)];
  });
  const host = new Element();
  await openDetail(host, [], "movie", "tt1");
  await flush();
  await action("toggle-sources");
  await action("play-stream", { base: "b", index: "1" });
  assert.equal(f.played[0].url, "https://media.invalid/b/1");
  assert.equal(f.played[0].options.fallbacks, undefined);

  await action("toggle-picker");
  await action("picker-tier", { tier: "1080p" });
  await action("play-variant", { tier: "1080p", index: "1" });
  assert.equal(f.played[1].url, "https://media.invalid/a/1");
  assert.equal(f.played[1].options.fallbacks, undefined);

  await action("play-best");
  assert.equal(f.played[2].url, "https://media.invalid/a/0");
  f.position = 12;
  await action("play-beginning");
  assert.equal(f.played[3].options.fromBeginning, true);
  assert.equal(f.played[3].url, f.played[2].url);
  await action("play-best");
  assert.equal(f.played[4].options.fromBeginning, false);
  assert.ok(f.played[2].options.fallbacks.some(stream => stream.url === "https://media.invalid/b/1"));
});

test("Android reopens a manually chosen dub after source links rotate, and keeps it for the next episode", async t => {
  globalThis.lantern = { platform: "android" };
  t.after(() => { delete globalThis.lantern; closeDetail(); });
  let signature = "before";
  let hasThirdEpisodeDub = false;
  const addOn = "https://addon.invalid/manifest.json";
  const f = fixture(() => series, async id => {
    const sub = { url: `https://media.invalid/anime/${id}/sub.mkv?sig=${signature}`, name: "4K Subbed" };
    const dub = { url: `https://media.invalid/anime/${id}/dub.mkv?sig=${signature}`, name: "1080p English Dub",
      behaviorHints: { bingeGroup: "dub-release" } };
    return [{ transportUrl: addOn, addonName: "Anime add-on", streams: id.endsWith(":3") && !hasThirdEpisodeDub ? [sub] : [sub, dub] }];
  });
  const [first, second, third] = series.videos;
  const host = new Element();
  await openDetail(host, [], "series", series.id, first.id);
  await flush();
  await action("toggle-sources");
  await action("play-stream", { base: addOn, index: "1" });
  const chosen = f.played[0];
  assert.match(chosen.url, /dub\.mkv\?sig=before$/);
  assert.equal(f.sourcesByVideo.size, 0, "opening a source alone does not save a failed attempt");
  chosen.options.onSourcePlayback(chosen.stream);

  f.position = 120;
  signature = "updated";
  await openDetail(host, [], "series", series.id, first.id);
  await flush();
  assert.match(host.innerHTML, /Resume.+2:00/);
  assert.match(host.innerHTML, /Saved source.+Anime add-on.+Dubbed/);
  await action("play-best");
  const resumed = f.played[1];
  assert.equal(resumed.options.item.resumeId, first.id);
  assert.match(resumed.url, /dub\.mkv\?sig=updated$/);
  assert.ok(resumed.options.fallbacks.every(({ name }) => name.includes("English Dub")));
  resumed.options.onNextEpisode(); await flush();
  const advanced = f.played[2];
  assert.equal(advanced.options.item.resumeId, second.id);
  assert.match(advanced.url, /dub\.mkv/);
  advanced.options.onSourcePlayback(advanced.stream);
  advanced.options.onNextEpisode(); await flush();
  assert.equal(f.played.length, 3, "a subbed release cannot silently replace the chosen dub");
  assert.match(host.innerHTML, /Your saved source is unavailable/);
  assert.match(host.innerHTML, /data-action="play-stream"/);

  await action("play-stream", { base: addOn, index: "0" });
  const switched = f.played[3];
  assert.equal(switched.options.item.resumeId, third.id);
  assert.match(switched.url, /sub\.mkv/);
  switched.options.onSourcePlayback(switched.stream);
  hasThirdEpisodeDub = true;
  await openDetail(host, [], "series", series.id, third.id); await flush();
  await action("play-best");
  assert.match(f.played[4].url, /sub\.mkv/);
});

test("Android remembers ordinary automatic playback without requiring a choice for the next episode", async t => {
  globalThis.lantern = { platform: "android" };
  t.after(() => { delete globalThis.lantern; closeDetail(); });
  const f = fixture(() => series, async id => [group(id)]);
  const host = new Element();
  await openDetail(host, [], "series", series.id, series.videos[0].id); await flush();
  await action("play-best");
  const first = f.played[0];
  first.options.onSourcePlayback(first.stream);
  assert.ok(f.sourcesByVideo.has(series.videos[0].id));
  first.options.onNextEpisode(); await flush();
  assert.equal(f.played[1].options.item.resumeId, series.videos[1].id);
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
test("Android TV plays the next unwatched episode from the series hero and still allows browsing sources by episode", async t => {
  documentClasses.add("lantern-android");
  documentClasses.add("lantern-android-tv");
  globalThis.lantern = { platform: "android" };
  t.after(() => {
    documentClasses.clear();
    delete globalThis.lantern;
    closeDetail();
  });
  const f = fixture(() => series, async id => {
    const sources = group(id);
    sources.streams.unshift(
      { name: "4K HDR Remux", infoHash: "a".repeat(40) },
      { name: "4K HDR Remux", externalUrl: "https://media.invalid/external" },
      { name: "4K HDR Remux", url: "file:///unsupported.mkv" },
    );
    return [sources, group("backup")];
  });
  f.watched = new Set(["series:tt123:1:1"]);
  const host = new Element();
  await openDetail(host, [], "series", series.id);
  await flush();
  assert.match(host.innerHTML, /data-ep="tt123:1:2" data-seat="episodes"/);
  await action("play-best");
  assert.equal(f.played[0].url, "https://media.invalid/tt123:1:2/0");
  assert.equal(f.played[0].options.item.resumeId, "tt123:1:2");
  assert.deepEqual(f.played[0].options.fallbacks.map(stream => stream.url), [
    "https://media.invalid/tt123:1:2/0", "https://media.invalid/backup/0",
  ]);
  await action("close-episode");
  f.resumeId = "tt123:1:3";
  await openDetail(host, [], "series", series.id);
  await flush();
  assert.match(host.innerHTML, /data-ep="tt123:1:3" data-seat="episodes"/);
  await action("play-best");
  assert.equal(f.played[1].options.item.resumeId, "tt123:1:3");
  await action("close-episode");
  await action("open-episode", { videoId: "tt123:1:1" });
  assert.equal(f.played.length, 2);
  assert.match(host.innerHTML, /data-action="choose-source"/);
});
test("TV Watch can be pressed while S6E2 loads and starts that episode just once", async t => {
  documentClasses.add("lantern-android");
  documentClasses.add("lantern-android-tv");
  t.after(() => { documentClasses.clear(); closeDetail(); });
  const videoId = "tt123:6:2";
  const later = { ...series, videos: [...series.videos, { id: videoId, season: 6, episode: 2, title: "Later" }] };
  const pending = deferred();
  const f = fixture(() => later, async id => { assert.equal(id, videoId); return pending.promise; });
  const host = new Element();
  await openDetail(host, [], "series", series.id, videoId);
  assert.match(host.innerHTML, /data-seat="0" data-action="play-best" aria-busy="true".*Watch/);
  await action("play-best");
  await action("play-best");
  assert.equal(f.played.length, 0);
  pending.resolve([group(videoId)]);
  await flush();
  assert.equal(f.played.length, 1);
  assert.equal(f.played[0].options.item.resumeId, videoId);
  assert.equal(f.played[0].url, "https://media.invalid/tt123:6:2/0");
});
test("leaving a loading TV episode cancels Watch even if its sources arrive after another episode", async t => {
  documentClasses.add("lantern-android");
  documentClasses.add("lantern-android-tv");
  t.after(() => { documentClasses.clear(); closeDetail(); });
  const late = deferred();
  const f = fixture(() => series, async id => id.endsWith(":2") ? late.promise : [group(id)]);
  const host = new Element();
  await openDetail(host, [], "series", series.id);
  const loading = action("open-episode", { videoId: "tt123:1:2" });
  await action("play-best");
  await action("close-episode");
  await action("open-episode", { videoId: "tt123:1:3" });
  late.resolve([group("stale")]);
  await loading;
  assert.equal(f.played.length, 0);
  await action("play-best");
  assert.equal(f.played[0].options.item.resumeId, "tt123:1:3");
});
test("an empty TV episode result offers refresh and does not carry the Watch request into a retry", async t => {
  documentClasses.add("lantern-android");
  documentClasses.add("lantern-android-tv");
  t.after(() => { documentClasses.clear(); closeDetail(); });
  const pending = deferred();
  let calls = 0;
  const f = fixture(() => series, async id => calls++ ? [group(id)] : pending.promise);
  const host = new Element();
  await openDetail(host, [], "series", series.id, "tt123:1:3");
  await action("play-best");
  pending.resolve([]);
  await flush();
  assert.match(host.innerHTML, /No playable sources/);
  assert.match(host.innerHTML, /data-action="refresh-sources"/);
  await action("refresh-sources");
  assert.equal(f.played.length, 0);
  await action("play-best");
  assert.equal(f.played.length, 1);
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
test("closing an episode cancels pending auto-play and keeps late sources off the series overview", async () => {
  const pending = deferred();
  const f = fixture(() => series, async () => pending.promise);
  const host = new Element();
  await openDetail(host, [], "series", series.id);
  const opening = action("play-episode", { videoId: "tt123:1:1" });
  await action("close-episode");
  pending.resolve([group("late")]); await opening;
  assert.equal(f.played.length, 0);
  assert.doesNotMatch(host.innerHTML, /data-action="play-best"|data-action="refresh-sources"/);
  closeDetail();
});
