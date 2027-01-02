import test from "node:test";
import assert from "node:assert/strict";
import { registerHooks } from "node:module";
import { existsSync } from "node:fs";
import { fileURLToPath } from "node:url";

registerHooks({ resolve(specifier, context, next) {
  if (specifier === "./desktop" && context.parentURL?.endsWith("/streamRanking.ts")) {
    return { url: "data:text/javascript,export const torrentsAvailable=()=>false", shortCircuit: true };
  }
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const url = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(url))) return { url: url.href, shortCircuit: true };
  }
  return next(specifier, context);
} });

const { describeSource, findPreferredSource, parseSourcePreference, sameSourceEdition, sourcePreferenceLabel } =
  await import("./sourcePreference.ts");

const group = (streams, base = "https://addon.invalid/config-manifest-secret/manifest.json") => ({
  addon: "Addon", base, streams,
});
const media = (path, name = "1080p") => ({ url: `https://media.invalid/${path}`, name });
const remember = (stream) => parseSourcePreference(JSON.parse(JSON.stringify(describeSource([group([stream])], stream))));

test("resolves a saved source against fresh reordered results without retaining a signed URL", () => {
  const selected = {
    ...media("shows/episode-1.mkv?sig=old-playback-token&id=selected", "1080p English Dub"),
    behaviorHints: { proxyHeaders: { request: { Referer: "https://auth.invalid/private-header" } } },
  };
  const preference = remember(selected);
  const fresh = { ...selected, url: "https://media.invalid/shows/episode-1.mkv?sig=fresh&id=selected" };
  const other = { ...fresh, url: fresh.url.replace("id=selected", "id=other") };
  const stored = JSON.stringify(preference);
  assert.doesNotMatch(stored, /old-playback-token|config-manifest-secret|private-header|media\.invalid|episode-1/);
  assert.equal(sourcePreferenceLabel(preference), "Dubbed · English audio · 1080p");
  assert.equal(findPreferredSource([group([other, fresh])], preference, true), fresh);
  assert.equal(findPreferredSource([group([other])], preference, true), undefined);
});

test("keeps query-only identity and signed path ambiguity from substituting a different source", () => {
  const selected = media("api/v1/play?token=first&sig=old");
  assert.equal(findPreferredSource([group([media("api/v1/play?token=second&sig=new")])], remember(selected), true), undefined);
  const ambiguous = media("episode.mkv?token=first");
  assert.equal(findPreferredSource([group([media("episode.mkv?token=other")])], remember(ambiguous), true), undefined);
  const signedToken = media("shows/s01e01.mkv?sig=first&token=original");
  assert.equal(findPreferredSource([group([media("shows/s01e01.mkv?sig=other&token=another")])], remember(signedToken), true), undefined);
  const signed = media("shows/s01e01.mkv?sig=first");
  assert.equal(findPreferredSource([group([media("shows/s01e01.mkv?sig=other"), media("shows/s01e01.mkv?sig=another")])], remember(signed), true), undefined);
});

test("uses the torrent file index and a distinctive filename to recognize a freshly resolved release", () => {
  const torrent = { ...media("old/1"), infoHash: "b".repeat(40), fileIdx: 4 };
  const torrentFresh = { ...torrent, url: "https://new-host.invalid/fresh-link" };
  assert.equal(findPreferredSource([group([{ ...torrentFresh, fileIdx: 5 }, torrentFresh])], remember(torrent), true), torrentFresh);
  const selected = { ...media("link/old"), behaviorHints: { filename: "[Group] Show - 01 (1080p).mkv" } };
  const fresh = { ...selected, url: "https://new-host.invalid/fresh" };
  assert.equal(findPreferredSource([group([fresh])], remember(selected), true), fresh);
  assert.equal(findPreferredSource([group([fresh], "other-addon")], remember(selected), true), undefined);
  const titleOnly = { ...media("old/title-link"), title: "[Group] Show - 01 (1080p)\nTorrent details" };
  const titleFresh = { ...titleOnly, url: "https://media.invalid/fresh/title-link" };
  assert.equal(findPreferredSource([group([titleFresh])], remember(titleOnly), true), titleFresh);
  const genericTitle = { ...media("old/unknown"), title: "Episode 1\nTorrent details" };
  assert.equal(findPreferredSource([group([{ ...genericTitle, url: titleFresh.url }])], remember(genericTitle), true), undefined);
});

test("favors the same dubbed release for the next episode and avoids unlabeled or different audio", () => {
  const selected = { ...media("episode-1", "1080p English Dub"), behaviorHints: { bingeGroup: "preferred-release" } };
  const sub = { ...media("wrong", "1080p Subbed"), behaviorHints: selected.behaviorHints };
  const spanish = { ...media("wrong2", "1080p Spanish Dub"), behaviorHints: selected.behaviorHints };
  const unlabeled = { ...media("wrong3"), behaviorHints: selected.behaviorHints };
  const alternate = media("different-release", "1080p English Dub");
  const fresh = { ...media("preferred-release", "720p English Dub"), behaviorHints: selected.behaviorHints };
  const preference = remember(selected);
  assert.equal(sameSourceEdition(preference, sub), false);
  assert.equal(sameSourceEdition(preference, spanish), false);
  assert.equal(sameSourceEdition(preference, unlabeled), false);
  assert.equal(findPreferredSource([group([sub, spanish, unlabeled, alternate, fresh])], preference, false), fresh);
  assert.equal(findPreferredSource([group([alternate, sub])], preference, false), alternate);
  assert.equal(findPreferredSource([group([spanish, sub, unlabeled])], preference, false), undefined);
});

test("recognizes a recurring unlabelled release group without guessing between multiple variants", () => {
  const source = (path, filename) => ({ ...media(path), behaviorHints: { filename } });
  const selected = source("ep1", "[SubsPlease] Anime - 01 (1080p).mkv");
  const current = source("ep2", "[SubsPlease] Anime - 02 (1080p).mkv");
  const sameGroupDub = source("ep2-dub", "[SubsPlease] Anime - 02 (1080p) English Dub.mkv");
  const otherGroup = source("ep2-other", "[OtherGroup] Anime - 02 (1080p).mkv");
  const preference = remember(selected);
  assert.equal(findPreferredSource([group([sameGroupDub, otherGroup, current])], preference, false), current);
  assert.equal(findPreferredSource([group([sameGroupDub, otherGroup])], preference, false), undefined);
  assert.equal(findPreferredSource([group([current, { ...current, url: `${current.url}-ambiguous` }])], preference, false), undefined);
  const alternate = group([current], "https://alternate.invalid/manifest.json");
  assert.equal(findPreferredSource([alternate], preference, false), current);
  assert.equal(findPreferredSource([alternate], preference, true), undefined);
  const original = { ...current, url: current.url + "-original" };
  assert.equal(findPreferredSource([alternate, group([original])], preference, false), original);
  assert.equal(sameSourceEdition(preference, current), true);
  assert.equal(sameSourceEdition(preference, sameGroupDub), false);
  assert.equal(sameSourceEdition(preference, otherGroup), false);
});

test("subtitle languages listed next to audio do not get mistaken for a dual audio release", () => {
  const stream = { ...media("episode-1"), description: "Audio: Japanese, Subtitles: English" };
  assert.equal(sourcePreferenceLabel(remember(stream)), "Japanese audio · 1080p");
});

test("discards unknown fields and rejects preferences without usable source fingerprints", () => {
  const saved = remember(media("example"));
  assert.deepEqual(parseSourcePreference({ ...saved, audio: "https://secret.invalid", url: saved.url, rawUrl: "secret" }), saved);
  assert.equal(parseSourcePreference({ addon: saved.addon, url: "https://secret.invalid" }), undefined);
  assert.equal(parseSourcePreference([]), undefined);
});
