import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const candidate = new URL(`${specifier}.ts`, context.parentURL);
    if (existsSync(fileURLToPath(candidate))) return { url: candidate.href, shortCircuit: true };
  }
  return next(specifier, context);
} });

const { fetchSubtitles } = await import("./addon.ts");
const addon = {
  transportUrl: "https://addon.example/config/manifest.json",
  manifest: { id: "subtitle-addon", name: "Subtitle add-on", resources: ["subtitles"], types: ["series"] },
};
const titlePath = "https://addon.example/config/subtitles/series/tt123:1:2.json";
const track = (name, lang = "eng", label) => ({ url: `https://subs.example/${name}`, lang, label });

test("Android sends file hints and keeps stream subtitles plus distinct releases", async () => {
  const exact = track("release.srt", "eng", "Release captions");
  const common = track("download?id=11", "spa");
  const direct = track("stream.srt");
  const alternative = track("alternative.vtt");
  globalThis.lantern = { requestAddon: async (url) => {
    assert.equal(url, "https://addon.example/config/subtitles/series/tt123:1:2/" +
      "videoHash=1234567890abcdef&videoSize=123456&filename=Show%20%231%2B2.mkv.json");
    return { subtitles: [exact, common, exact, alternative] };
  } };
  const tracks = await fetchSubtitles([addon], "series", "tt123:1:2", {
    subtitles: [{ ...direct, url: "http://127.0.0.1:11470/subtitles.vtt?from=" + encodeURIComponent(direct.url) },
      { ...direct, url: "file:///malformed" }],
    behaviorHints: { filename: "Show #1+2.mkv", videoHash: "1234567890abcdef", videoSize: 123456 },
  });
  assert.deepEqual(tracks.map(({ url, label }) => [url, label]), [
    [direct.url, undefined], [common.url, undefined], [exact.url, exact.label], [alternative.url, "eng (3)"],
  ]);
});

test("Android retries add-ons that only respond to title requests", async () => {
  const urls = [];
  const generic = track("generic.vtt");
  globalThis.lantern = { requestAddon: async (url) => {
    urls.push(url);
    return url === titlePath ? { subtitles: [generic] } : { subtitles: { malformed: true } };
  } };
  const tracks = await fetchSubtitles([addon], "series", "tt123:1:2", { behaviorHints: { filename: "Show.mkv" } });
  assert.deepEqual(urls, ["https://addon.example/config/subtitles/series/tt123:1:2/filename=Show.mkv.json", titlePath]);
  assert.deepEqual(tracks.map(({ url }) => url), [generic.url]);
});

test("a malformed filename does not block stream subtitles", async () => {
  const direct = track("stream.srt");
  const tracks = await fetchSubtitles([], "series", "tt123:1:2", {
    subtitles: [direct], behaviorHints: { filename: "\ud800" },
  });
  assert.deepEqual(tracks.map(({ url }) => url), [direct.url]);
});

test("existing title-only consumers still get one option per language", async () => {
  globalThis.lantern = { requestAddon: async (url) => {
    assert.equal(url, titlePath);
    return { subtitles: [track("first.srt"), track("second.srt"), track("third.srt", "fra")] };
  } };
  const tracks = await fetchSubtitles([addon], "series", "tt123:1:2");
  assert.deepEqual(tracks.map(({ lang }) => lang), ["eng", "fra"]);
});
