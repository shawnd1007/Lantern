const STATIC_ERROR = /\/static\/(?:401|403|429|500|content_proxy_limit_reached|download_failed|downloading|no_matching_file|payment_required|store_limit_exceeded|unavailable_for_legal_reasons)\.mp4$/i;
const UNAVAILABLE_LABEL = /^(?:(?:this )?(?:content|video|stream|source)(?: is)? (?:temporarily |currently )?(?:unavailable|not available)(?: right now)?|no matching file|download failed|playback error)$/i;

function unavailableLabel(value) {
  if (typeof value !== "string") return false;
  return UNAVAILABLE_LABEL.test(value.trim().replace(/[\s_-]+/g, " ").replace(/[.!?]+$/, ""));
}

function isAddonErrorVideo(value) {
  try {
    const url = new URL(value, "https://media.invalid");
    const pathname = decodeURIComponent(url.pathname);
    // ElfHosted returns a playable HLS playlist for these provider errors.
    return (url.hostname === "slate.elfhosted.com" && pathname === "/slate.m3u8") ||
      STATIC_ERROR.test(pathname) ||
      /\.(?:mp4|mkv|webm|m3u8)$/i.test(pathname) &&
      unavailableLabel(pathname.split("/").pop().replace(/\.[^.]+$/, ""));
  } catch {
    return false;
  }
}

function isAddonErrorRequest(message) {
  if (!/^(?:curl|ffmpeg)(?:\/|$)/.test(message?.prefix ?? "") || typeof message.text !== "string") return false;
  if (/(?:^|\n)\s*<\s*HTTP\/\S+\s+(?:401|403|404|410|429|451|5\d\d)\b/.test(message.text)) return true;
  const match = /(?:\bGET\s+([^\s]+)\s+HTTP\/|location:\s*([^\s]+)|\[:path:\s*([^\s\]]+)\])/i.exec(message.text);
  return !!match && isAddonErrorVideo(match[1] ?? match[2] ?? match[3]);
}

function isCurlCertificateError(message) {
  return message?.prefix === "curl" && message.level === "error" && typeof message.text === "string" &&
    /(?:^|\n)TLS certificate verification failed\.(?:\r?\n|$)/.test(message.text);
}

function isUnavailableMedia({ title, metadata, format, duration, live = false, longForm = false }) {
  const mediaTitle = Object.entries(metadata ?? {}).find(([key]) => key.toLowerCase() === "title")?.[1];
  if (unavailableLabel(mediaTitle) && !unavailableLabel(title)) return true;
  // A short file can be a provider notice for a live channel. HLS windows and TS segments can
  // legitimately report short, moving durations, so do not use those for this check.
  const progressive = /^(?:mov|mp4|matroska|webm|avi)(?:,|$)/i.test(format ?? "");
  return Number.isFinite(duration) && duration > 0 && duration < 30 && (longForm || live && progressive);
}

function endedNormally(reason, { loaded, live, duration, position }) {
  if (reason !== "eof" || !loaded || live) return false;
  if (duration <= 0) return true;
  return duration - position <= Math.min(8, Math.max(2, duration * 0.03));
}

function englishAudio(tracks) {
  if (!Array.isArray(tracks)) return null;
  let best = null;
  let bestScore = -Infinity;
  for (const track of tracks) {
    if (track?.type !== "audio" || !Number.isInteger(track.id)) continue;
    const language = String(track.lang ?? "").trim();
    const title = String(track.title ?? "");
    const tagged = /^(?:en|eng|english)(?:[-_][a-z0-9]+)*$/i.test(language);
    const named = (!language || /^(?:und|unknown|mul)$/i.test(language)) &&
      /^\s*(?:\[\s*)?(?:English|ENG)\b/i.test(title);
    if (!tagged && !named) continue;
    const alternate = track["visual-impaired"] || track["hearing-impaired"] ||
      /\b(?:commentary|descriptive|described|description|directors commentary)\b/i.test(title);
    const score = (alternate ? 0 : 10) + (tagged ? 2 : 0) + (track.default ? 1 : 0);
    if (score > bestScore) {
      best = track;
      bestScore = score;
    }
  }
  return best;
}

// ISO 639-1/2, legacy codes and common names in subtitle labels.
const subtitleCodes = new Map();
for (const entry of [
  "en eng english",
  "es spa spanish español",
  "fr fra fre french français",
  "de deu ger german deutsch",
  "it ita italian italiano",
  "pt por portuguese português",
  "ru rus russian русский",
  "ja jpn japanese 日本語",
  "ko kor korean 한국어",
  "zh zho chi chinese 中文",
  "hi hin hindi",
  "ar ara arabic العربية",
  "nl nld dut dutch nederlands",
  "da dan danish dansk",
  "fi fin finnish suomi",
  "no nor nb nob nn nno norwegian norsk bokmål nynorsk",
  "sv swe swedish svenska",
  "hu hun hungarian magyar",
  "pl pol polish polski",
  "cs ces cze czech čeština",
  "el ell gre greek ελληνικά",
  "he heb iw hebrew עברית",
  "id ind in indonesian",
  "ro ron rum romanian română",
  "th tha thai ไทย",
  "tr tur turkish türkçe",
  "uk ukr ukrainian українська",
  "vi vie vietnamese",]) {
  const words = entry.split(" ");
  for (const word of words) subtitleCodes.set(word, words[0]);
}

function normalize(value) {
  return String(value ?? "").toLowerCase().replace(/[^\p{L}\p{N}]+/gu, " ").trim();
}

function subtitleLanguage(value) {
  const code = normalize(value).split(" ")[0];
  return /^(und|unknown|undetermined)$/.test(code) ? "" : subtitleCodes.get(code) ?? code;
}

function subtitleScore(track, mode, language) {
  if (!track || track.commentary || (mode !== "always" && mode !== "forced")) return 0;
  const name = normalize(track.title ?? track.label);
  const forced = track.forced || (/\bforced\b/.test(name) &&
    !/\b(?:non|not|no) forced\b|\bforced (?:no|false)\b/.test(name));
  if ((mode === "forced" && !forced) || /\bcommentary\b/.test(name)) return 0;
  const preferred = subtitleLanguage(language);
  if (!preferred) return track.default ? 2 : 1;
  const tagged = subtitleLanguage(track.lang);
  if (tagged && tagged !== preferred) return 0;
  if (!tagged && !name.split(" ").some(word => word !== "in" && subtitleLanguage(word) === preferred)) {
    const generic = /^(?:forced|for|foreign|language|dialogue|dialog|parts|signs|songs|only|subtitles?|subs|\d+|)$/;
    return forced && name.split(" ").every(word => generic.test(word)) ? 1 : 0;
  }
  if (forced) return 2;
  return track["hearing-impaired"] || /\b(?:sdh|cc|closed captions?|hearing impaired)\b/.test(name) ? 3 : 4;
}

function preferredSubtitle(tracks, mode, language) {
  if (!Array.isArray(tracks)) return;
  let best, score = 0;
  for (const track of tracks) {
    if (track?.type !== "sub" || track.external || !Number.isInteger(track.id)) continue;
    const rank = subtitleScore(track, mode, language);
    if (rank > score) { best = track; score = rank; }
  }
  return best;
}

module.exports = { isAddonErrorVideo, isAddonErrorRequest, isCurlCertificateError, isUnavailableMedia, endedNormally, englishAudio, preferredSubtitle, subtitleScore };
