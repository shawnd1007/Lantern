import { canonicalJSONHashSync } from "./nativeProfileEvents";
import { qualityLabel, type RankedGroup } from "./streamRanking";
import type { Stream } from "./types";

type Edition = "sub" | "dub" | "dual";
const audioLanguages = ["English", "Japanese", "Spanish", "French", "German", "Portuguese", "Italian", "Hindi",
  "Korean", "Chinese", "Russian", "Arabic", "Turkish", "Tamil", "Telugu", "Indonesian"] as const;
type AudioLanguage = typeof audioLanguages[number];
const qualities = ["4K", "1440p", "1080p", "720p", "540p", "480p"] as const;
type Quality = typeof qualities[number];

interface SourceFingerprint {
  torrent?: string;
  url?: string;
  signedPath?: string;
  filename?: string;
  bingeGroup?: string;
  releaseGroup?: string;
  edition?: Edition;
  audio?: AudioLanguage;
  quality?: Quality;
}

/** Content fingerprints and fixed labels only. Playback always uses a newly fetched Stream. */
export interface SourcePreference extends SourceFingerprint {
  addon: string;
}

const hashFields = ["torrent", "url", "signedPath", "filename", "bingeGroup", "releaseGroup"] as const;
const hashFormat = /^[0-9a-f]{64}$/;
const fingerprints = new WeakMap<Stream, SourceFingerprint>();

function fingerprint(kind: string, value: string | unknown[]): string {
  return canonicalJSONHashSync(["lantern.source.v1", kind, value]);
}

export function parseSourcePreference(value: unknown): SourcePreference | undefined {
  if (!value || typeof value !== "object") return undefined;
  const raw = value as Record<string, unknown>;
  if (typeof raw.addon !== "string" || !hashFormat.test(raw.addon)) return undefined;
  const parsed: SourcePreference = { addon: raw.addon };
  for (const key of hashFields) {
    const digest = raw[key];
    if (typeof digest === "string" && hashFormat.test(digest)) parsed[key] = digest;
  }
  if (raw.edition === "sub" || raw.edition === "dub" || raw.edition === "dual") parsed.edition = raw.edition;
  if (audioLanguages.includes(raw.audio as AudioLanguage)) parsed.audio = raw.audio as AudioLanguage;
  if (qualities.includes(raw.quality as Quality)) parsed.quality = raw.quality as Quality;
  return parsed.torrent || parsed.url ? parsed : undefined;
}

const dubPattern = /(?:^|[^a-z0-9])dub(?:s|bed|bing)?(?:[^a-z0-9]|$)/i;
const subPattern = /(?:^|[^a-z0-9])(?:sub|subbed|subtitled|hardsubs?|softsubs?)(?:[^a-z0-9]|$)/i;
const namedAudio = audioLanguages.map((language) => {
  const word = `\\b${language}\\b`;
  return { language, field: new RegExp(word, "i"),
    tag: new RegExp(`${word}[ ._-]+(?:audio|dub(?:bed)?)\\b|\\bdub(?:bed)?[ ._:-]+${word}`, "i") };
});

function audioLabels(text: string): { edition?: Edition; audio?: AudioLanguage } {
  const fields: string[] = [];
  for (const match of text.split(/(?:\baudio\s*[:=]|🔊)\s*/i).slice(1)) {
    fields.push(match.split(/[\n|]|\b(?:subs?|subtitles?|captions?)\s*[:=]/i)[0]);
  }
  const audioFields = fields.join(" ");
  const languages = namedAudio.filter(({ field, tag }) => field.test(audioFields) || tag.test(text));
  const dual = /\b(?:dual|multi)[ ._-]*audio\b/i.test(text) || languages.length > 1;
  const dub = dubPattern.test(text);
  const sub = subPattern.test(text);
  const edition = dual ? "dual" : dub && !sub ? "dub" : sub && !dub ? "sub" : undefined;
  return { edition, audio: languages.length === 1 ? languages[0].language : undefined };
}

const genericFile = /^(?:(?:api|v|hls|dash|master|index|playlist|manifest|streams?|watch|play|videos?|movie|episode|file|media|download|source|proxy)[._ -]*)?\d*(?:\.[a-z0-9]+)?$/i;
const signatureParam = /^(?:x-amz-.+|x-goog-.+|signature|sig|expires?|exp|policy|key-pair-id|hdnea|hdnts)$/i;
const signatureProof = /^(?:x-amz-signature|x-goog-signature|signature|sig|key-pair-id|hdnea|hdnts)$/i;
const mediaExtension = /\.(?:mkv|mp4|avi|webm|m4v|mov)$/i;
const episodeMarker = /\bs\d{1,3}e\d{1,4}\b|\s-\s\d{1,4}(?:v\d)?(?:[\s.(\[]|$)/i;

function streamUrlFingerprint(stream: Stream): Pick<SourceFingerprint, "url" | "signedPath"> {
  if (!stream.url || !/^https?:\/\//i.test(stream.url)) return {};
  try {
    const url = new URL(stream.url);
    const headers = Object.entries(stream.behaviorHints?.proxyHeaders?.request ?? {})
      .filter(([, value]) => typeof value === "string")
      .map(([name, value]) => [name.toLowerCase(), value]);
    headers.sort(([left], [right]) => left < right ? -1 : left > right ? 1 : 0);
    const auth = [url.username, url.password, headers];
    const originPath = url.origin + url.pathname;
    const exact = fingerprint("url", [originPath + url.search, auth]);
    const toRemove: string[] = [];
    url.searchParams.forEach((_, key) => { if (signatureParam.test(key)) toRemove.push(key); });
    const segments = url.pathname.split("/").filter(Boolean);
    const specificPath = segments.some((segment) => !genericFile.test(segment));
    // Keep queries as identity when the URL uses a generic path such as /play?token=clipId.
    // Only named signing parameters may rotate. All remaining query fields and request headers must match.
    const signed = toRemove.some((key) => signatureProof.test(key));
    if (signed) for (const key of toRemove) url.searchParams.delete(key);
    const signedPath = (signed || !url.search) && (specificPath || !!url.search)
      ? fingerprint("signedPath", [originPath + url.search, auth])
      : undefined;
    return { url: exact, signedPath };
  } catch {
    return {};
  }
}

function sourceFingerprint(stream: Stream): SourceFingerprint {
  const cached = fingerprints.get(stream);
  if (cached) return cached;
  const hints = stream.behaviorHints;
  const hintFile = typeof hints?.filename === "string" ? hints.filename.split(/[\\/]/).pop()?.trim() : undefined;
  const titleLine = stream.title?.split("\n")[0]?.trim() ?? "";
  const titleFile = mediaExtension.test(titleLine) || (episodeMarker.test(titleLine) &&
    (/^\[[\w-]{2,32}\]/.test(titleLine) || /\b(?:2160|1440|1080|720|576|480)p\b/i.test(titleLine)));
  const filename = hintFile && !genericFile.test(hintFile) ? hintFile : titleFile && !genericFile.test(titleLine) ? titleLine : undefined;
  const text = [stream.name, stream.title, stream.description, filename]
    .filter((value): value is string => typeof value === "string")
    .join("\n");
  const namedRelease = filename || titleLine;
  const release = episodeMarker.test(namedRelease) ? /^\[([\w-]{2,32})\]/.exec(namedRelease)?.[1] ||
    /-(\w[\w-]{1,31})(?=\.(?:mkv|mp4|avi|webm)$)/i.exec(namedRelease)?.[1] : undefined;
  const infoHash = typeof stream.infoHash === "string" && /^(?:[0-9a-f]{40}|[a-z2-7]{32})$/i.test(stream.infoHash)
    ? stream.infoHash.toLowerCase() : undefined;
  const bingeGroup = typeof hints?.bingeGroup === "string" ? hints.bingeGroup.trim() : "";
  const quality = qualityLabel(stream);
  const result: SourceFingerprint = {
    ...streamUrlFingerprint(stream),
    ...audioLabels(text),
    torrent: infoHash ? fingerprint("torrent", [infoHash, Number.isSafeInteger(stream.fileIdx) ? stream.fileIdx : null]) : undefined,
    filename: filename ? fingerprint("filename", filename.toLowerCase()) : undefined,
    bingeGroup: bingeGroup ? fingerprint("bingeGroup", bingeGroup) : undefined,
    releaseGroup: release && !/^(?:sub|subbed|dub|dubbed|raw|multi|anime|\d+p)$/i.test(release)
      ? fingerprint("releaseGroup", release.toLowerCase()) : undefined,
    quality: qualities.includes(quality as Quality) ? quality as Quality : undefined,
  };
  fingerprints.set(stream, result);
  return result;
}

export function describeSource(groups: RankedGroup[], stream: Stream): SourcePreference | undefined {
  const group = groups.find(({ streams }) => streams.includes(stream));
  if (!group) return undefined;
  const source = sourceFingerprint(stream);
  if (source.torrent || source.url) return { ...source, addon: fingerprint("addon", group.base) };
}

function matchesAudioLabels(preference: SourcePreference, candidate: SourceFingerprint): boolean {
  return (!preference.edition || candidate.edition === preference.edition) &&
    (!preference.audio || candidate.audio === preference.audio);
}

function matchesRelease(preference: SourcePreference, candidate: SourceFingerprint): boolean {
  return (!!preference.bingeGroup && candidate.bingeGroup === preference.bingeGroup) ||
    (!!preference.releaseGroup && candidate.releaseGroup === preference.releaseGroup);
}

/** A fallback must confirm a known edition or preserve the unlabeled release the viewer chose. */
export function sameSourceEdition(preference: SourcePreference, stream: Stream): boolean {
  const candidate = sourceFingerprint(stream);
  if (preference.edition || preference.audio) return matchesAudioLabels(preference, candidate);
  if (!preference.bingeGroup && !preference.releaseGroup) return true;
  return !candidate.edition && !candidate.audio && matchesRelease(preference, candidate);
}

/** Match on exact media for a resume, or on a release/edition when advancing to another episode. */
export function findPreferredSource(groups: RankedGroup[], preference: SourcePreference, sameVideo: boolean): Stream | undefined {
  const candidates = groups.flatMap(({ base, streams }) => {
    const sameAddon = fingerprint("addon", base) === preference.addon;
    return streams.map((stream) => ({ stream, sameAddon, source: sourceFingerprint(stream) }));
  });
  if (sameVideo) {
    for (const field of ["url", "torrent", "signedPath", "filename"] as const) {
      if (!preference[field]) continue;
      const matches = candidates.filter(({ sameAddon, source }) => {
        if (!sameAddon || source[field] !== preference[field] ||
            (preference.torrent && source.torrent && preference.torrent !== source.torrent)) return false;
        if (field === "signedPath" || field === "filename") return matchesAudioLabels(preference, source);
        return (!preference.edition || !source.edition || source.edition === preference.edition) &&
          (!preference.audio || !source.audio || source.audio === preference.audio);
      });
      if (matches.length === 1 || (field === "url" && matches.length)) return matches[0].stream;
    }
    return undefined;
  }

  const matchingEditions = candidates.filter(({ source }) => matchesAudioLabels(preference, source));
  const matchingRelease = matchingEditions.filter(({ sameAddon, source }) =>
    sameAddon && matchesRelease(preference, source));
  const matchingAddon = matchingEditions.filter(({ sameAddon }) => sameAddon);
  const bestIn = (matches: typeof candidates) =>
    matches.find(({ source }) => source.quality === preference.quality)?.stream ?? matches[0]?.stream;

  if (preference.edition || preference.audio) {
    return bestIn(matchingRelease) ?? bestIn(matchingAddon) ?? bestIn(matchingEditions);
  }
  // A provider can reuse a release hint across variants. With no audio label, a unique group/quality
  // pairing is needed before we can carry the choice forward without guessing an edition.
  // Only cross add-ons if the original has no matching release. Keep ambiguous matches manual.
  const pool = matchingRelease.length ? matchingRelease :
    matchingEditions.filter(({ source }) => matchesRelease(preference, source));
  const unlabelledRelease = pool.filter(({ source }) => !source.edition && !source.audio);
  const sameQuality = unlabelledRelease.filter(({ source }) => source.quality === preference.quality);
  if (sameQuality.length === 1) return sameQuality[0].stream;
  if (unlabelledRelease.length === 1) return unlabelledRelease[0].stream;
}

export function sourcePreferenceLabel(preference: SourcePreference): string {
  const edition = preference.edition === "dub" ? "Dubbed" : preference.edition === "sub" ? "Subbed" :
    preference.edition === "dual" ? "Dual audio" : undefined;
  return [edition, preference.audio && `${preference.audio} audio`, preference.quality].filter(Boolean).join(" · ") || "Saved source";
}
