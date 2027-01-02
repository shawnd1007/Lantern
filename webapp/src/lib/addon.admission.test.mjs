import { test } from "node:test";
import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import { fileURLToPath } from "node:url";
registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const candidate = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(candidate))) return { url: candidate.href, shortCircuit: true };
  }
  return next(specifier, context);
} });
const stored = new Map();
globalThis.localStorage = { getItem: (key) => stored.get(key) ?? null, setItem: (key, value) => stored.set(key, String(value)), removeItem: (key) => stored.delete(key) };
const { loadAddon, catalogRefs, supportsResource, fetchSubtitles, streamSubtitles } = await import("./addon.ts");
const { addAddon } = await import("./store.ts");
const base = { id: "synthetic", name: "Synthetic" };
const respond = (manifest) => { globalThis.fetch = async () => new Response(JSON.stringify(manifest), { status: 200 }); };

test("malformed known manifest fields fail admission before catalog/resource code can consume them", async () => {
  const invalid = [
    null, [], "manifest", { id: "missing-name" }, { ...base, name: 7 }, { ...base, version: null },
    { ...base, types: {} }, { ...base, types: [1] },
    { ...base, resources: { catalog: true } }, { ...base, resources: [null] }, { ...base, resources: [1] },
    { ...base, resources: [{ name: null }] }, { ...base, resources: [{ name: "catalog", types: "movie" }] },
    { ...base, resources: [{ name: "meta", idPrefixes: [1] }] },
    { ...base, catalogs: {} }, { ...base, catalogs: [null] }, { ...base, catalogs: [{ type: "movie", id: 1 }] },
    { ...base, catalogs: [{ type: "movie", id: "top", name: 7 }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extra: {} }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extra: [null] }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extra: [{ name: "search", isRequired: "yes" }] }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extra: [{ name: "genre", options: "Drama" }] }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extra: [{ name: "genre", optionsLimit: 1.5 }] }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extraSupported: {} }] },
    { ...base, catalogs: [{ type: "movie", id: "top", extraRequired: [7] }] },
  ];
  for (const [index, manifest] of invalid.entries()) {
    respond(manifest);
    await assert.rejects(loadAddon("https://synthetic.test/manifest.json"), /Not a valid add-on manifest/, `malformed fixture ${index}`);
  }
});

test("minimal optional/default fields remain admitted without rewriting the returned manifest", async () => {
  respond(base); const addon = await loadAddon("https://synthetic.test/manifest.json");
  assert.deepEqual(addon.manifest, base); assert.equal("version" in addon.manifest, false);
  assert.deepEqual(catalogRefs([addon]), []); assert.equal(supportsResource(addon, "catalog"), false);
});

test("valid resource/catalog DTOs retain documented nulls, unknown extensions and configured URL identity", async () => {
  const manifest = {
    ...base, version: "1.0.0", types: ["movie"], idPrefixes: null, description: null,
    resources: ["catalog", { name: "meta", types: ["movie"], idPrefixes: null, futureResource: { retained: true } }],
    catalogs: [{ type: "movie", id: "top", name: null, extraSupported: null, extraRequired: null,
      extra: [{ name: "genre", isRequired: false, options: null, optionsLimit: null, futureExtra: ["retained"] }], futureCatalog: { retained: true } }],
    behaviorHints: { configurable: true, futureHint: "retained" }, futureManifest: { retained: [null, 1, "value"] },
  };
  let requested; globalThis.fetch = async (url) => { requested = url; return new Response(JSON.stringify(manifest), { status: 200 }); };
  const expected = "https://EXAMPLE.test/SecretCase/manifest.json?config=Case%2BValue";
  const addon = await loadAddon("stremio://EXAMPLE.test/SecretCase/manifest.json?config=Case%2BValue");
  assert.equal(requested, expected); assert.equal(addon.transportUrl, expected);
  assert.deepEqual(addon.manifest, manifest); assert.equal(catalogRefs([addon]).length, 1);
  assert.equal(supportsResource(addon, "meta", "movie", "tt1"), true);
});

test("the real installation path rejects a malformed manifest without persisting any add-on", async () => {
  stored.clear(); respond({ ...base, resources: { catalog: true } });
  await assert.rejects(addAddon("https://synthetic.test/manifest.json"), /Not a valid add-on manifest/);
  assert.equal(stored.size, 0);
});

const subtitleAddon = { transportUrl: "https://captions.test/manifest.json",
  manifest: { id: "subtitles", name: "Test captions", resources: ["subtitles"] } };

test("Windows requests the actual episode and release, keeping stream tracks and same-language alternatives", async () => {
  const attached = { lang: "eng", url: "https://media.test/sub.srt", label: "Commentary" };
  const stream = { subtitles: [attached, attached], infoHash: "a".repeat(40), behaviorHints: {
    filename: "Folder/Episode & Cut.mkv", videoHash: "0123456789abcdef", videoSize: "123456789",
  } };
  const alternatives = Array.from({ length: 12 }, (_, i) => ({ lang: "eng",
    url: "https://sub.test/" + i, subtitleFileName: "Release " + i }));
  let requested;
  globalThis.fetch = async url => {
    requested = url;
    return Response.json({ subtitles: [attached, ...alternatives, { url: "file:///bad", lang: "en" }] });
  };
  const tracks = await fetchSubtitles([subtitleAddon], "series", "tt42:1:2", stream);
  assert.equal(requested, "https://captions.test/subtitles/series/tt42:1:2/videoHash=0123456789abcdef&videoSize=123456789&filename=Episode%20%26%20Cut.mkv.json");
  assert.equal(tracks.length, 13);
  assert.deepEqual(tracks[0], streamSubtitles(stream)[0]);
  assert.equal(tracks[0].source, "stream");
  assert.equal(tracks.at(-1).label, "Release 11");
  assert.equal(tracks.at(-1).provider, "Test captions");
  assert.equal(tracks.at(-1).source, "addon");
});

test("legacy subtitle providers fall back to the episode ID and recover the original subtitle URL", async () => {
  const paths = [];
  globalThis.fetch = async url => {
    paths.push(new URL(url).pathname);
    if (paths.length === 1) return new Response(null, { status: 404 });
    return Response.json({ subtitles: [{ lang: "en", forced: true,
      url: "http://127.0.0.1:11470/subtitles.vtt?from=https%3A%2F%2Fsubs.test%2Fepisode.srt" }] });
  };
  const tracks = await fetchSubtitles([subtitleAddon], "series", "tt42:2:3",
    { infoHash: "a".repeat(40), behaviorHints: { filename: "Episode.mkv" } });
  assert.deepEqual(paths, ["/subtitles/series/tt42:2:3/filename=Episode.mkv.json", "/subtitles/series/tt42:2:3.json"]);
  assert.equal(tracks[0].url, "https://subs.test/episode.srt");
  assert.equal(tracks[0].forced, true);
});

test("source-supplied subtitles work without any installed subtitle add-on", async () => {
  const stream = { subtitles: [{ lang: "fr", url: "https://media.test/fr.srt" }] };
  assert.deepEqual(await fetchSubtitles([], "series", "tt42:1:3", stream), streamSubtitles(stream));
  assert.equal(streamSubtitles(stream).length, 1);
});

test("the built-in subtitle service receives only public movie or episode IDs", async () => {
  const { openSubtitles } = await import("./openSubtitles.ts");
  const requests = [];
  globalThis.fetch = async url => {
    requests.push(url);
    return Response.json({ subtitles: [] });
  };
  const stream = { behaviorHints: { filename: "private.mkv", videoHash: "feed", videoSize: 42 } };
  await fetchSubtitles([openSubtitles], "series", "tt42:1:3", stream);
  await fetchSubtitles([openSubtitles], "movie", "tt42-private", stream);
  assert.deepEqual(requests, ["https://opensubtitles-v3.strem.io/subtitles/series/tt42:1:3.json"]);
});
test("matching subtitle release sorts ahead of an unrelated cut without sharing filenames", async () => {
  const {openSubtitles} = await import("./openSubtitles.ts");
  globalThis.fetch = async url => {
    assert.ok(!url.includes("Extended"));
    return Response.json({subtitles:[
      {lang:"eng",url:"https://subs.test/wrong",releaseName:"Sample theatrical"},
      {lang:"eng",url:"https://subs.test/right",releaseName:"Sample.Extended.1080p.en.srt"}
    ]});
  };
  const tracks = await fetchSubtitles([openSubtitles],"movie","tt42",{behaviorHints:{filename:"Sample Extended 1080p.mkv"}});
  assert.equal(tracks[0].url,"https://subs.test/right");
});
