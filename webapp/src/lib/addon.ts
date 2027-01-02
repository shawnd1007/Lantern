import { isOpenSubtitles } from "./openSubtitles";
import type {
  Addon,
  AddonCatalogDef,
  AddonManifest,
  AddonResource,
  CatalogResponse,
  MetaItem,
  MetaResponse,
  Stream,
  StreamResponse,
  SubtitleTrack,
} from "./types";
import { isNativeAddonManifest } from "./nativeSyncProjection";

// The Stremio add-on protocol client. This is the web equivalent of the embedded stremio-core engine:
// instead of dispatching JSON actions to a Rust runtime (the desktop/iOS path), we resolve add-on
// resource URLs and fetch them directly over HTTPS from the browser. The protocol is documented at
// https://github.com/Stremio/stremio-addon-sdk - a resource URL is
// `{addon-dir}/{resource}/{type}/{id}.json` with optional `/{extra}` query-ish path segments.
//
// Cinemeta (the official catalog/meta add-on) and any installed stream add-on with a public HTTPS
// transport work without a server. Torrent infoHash streams are returned but flagged not-playable by
// the ranking layer, because the web client has no streaming server to turn them into HTTP.

/** Cinemeta - Stremio's official catalogs + metadata add-on. The default catalog/meta source. */
export const CINEMETA_URL = "https://v3-cinemeta.strem.io/manifest.json";

/** Reasonable starter stream add-ons that expose direct/HTTPS sources without a streaming server. */
export const DEFAULT_STREAM_ADDONS: string[] = [
  // Public OpenSubtitles-backed sample stream add-on is intentionally omitted; the user installs
  // their own debrid/direct stream add-ons. Cinemeta also exposes YouTube trailer streams.
];

const REQUEST_TIMEOUT_MS = 12_000;

/** Strip a trailing `/manifest.json` (and any trailing slash) to get the add-on resource directory. */
function addonResourceUrl(transportUrl: string, resource: string): string {
  const url = new URL(transportUrl);
  url.pathname = url.pathname.replace(/\/manifest\.json$/i, "").replace(/\/$/, "") + "/" + resource;
  url.hash = "";
  return url.href;
}

/** A bounded fetch + JSON parse. Throws on non-2xx or timeout so callers can fall back per add-on. */
async function fetchJson<T>(url: string, timeout = REQUEST_TIMEOUT_MS, revision?: string): Promise<T> {
  if (globalThis.lantern) {
    if (url.startsWith("https://lantern-quick-setup.invalid/")) {
      const { quickScope, managedRegistration } = await import("./store");
      const scope = quickScope();
      return await globalThis.lantern.requestAddon(url, timeout, revision ?? managedRegistration(scope).revision, scope) as T;
    }
    return await globalThis.lantern.requestAddon(url, timeout) as T;
  }
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), timeout);
  try {
    const res = await fetch(url, { signal: controller.signal, headers: { Accept: "application/json" } });
    if (!res.ok) {
      throw new Error(`Add-on request failed (${res.status})`);
    }
    return (await res.json()) as T;
  } finally {
    clearTimeout(timer);
  }
}

/** Encode an id for a path segment without turning the protocol's `:`-joined ids into `%3A` soup. */
function encodeId(id: string): string {
  return encodeURIComponent(id).replace(/%3A/gi, ":");
}

// ---- Manifest / installation -------------------------------------------------------------------

/** Normalize + validate an add-on transport URL: accept the `stremio://` scheme (rewritten to https) and
 *  require https. Plain http is rejected - it cannot be fetched from the https web app (mixed content) and
 *  would expose the manifest (which can embed debrid API keys) to network tampering. */
export function normalizeAddonUrl(raw: string): string {
  const t = raw.trim().replace(/^stremio:\/\//i, "https://");
  let u: URL;
  try {
    u = new URL(t);
  } catch {
    throw new Error("That is not a valid URL.");
  }
  const local = globalThis.lantern && u.protocol === "http:" && ["localhost", "127.0.0.1", "[::1]"].includes(u.hostname);
  if (u.username || u.password || (u.protocol !== "https:" && !local)) {
    throw new Error("Use an HTTPS add-on URL.");
  }
  return t;
}

/** Load an add-on's manifest from its transport URL, returning the installable Addon record. The returned
 *  transportUrl is the normalized (https) form, so callers persist exactly what was loaded. */
export async function loadAddon(transportUrl: string, revision?: string): Promise<Addon> {
  const url = normalizeAddonUrl(transportUrl);
  const manifest = await fetchJson<AddonManifest>(url, REQUEST_TIMEOUT_MS, revision);
  // Validate every known shape consumed by catalog/resource UI before installation. Public
  // manifests may omit version; supply that default only to the native shape validator, while
  // retaining the original document and all unknown extensions unchanged for callers.
  if (!manifest || typeof manifest !== "object" || Array.isArray(manifest)
    || !isNativeAddonManifest({ ...manifest, version: manifest.version === undefined ? "" : manifest.version })) {
    throw new Error("Not a valid add-on manifest.");
  }
  return { transportUrl: url, manifest };
}

/** The resource names an add-on declares it supports (handles both string and object forms). */
function resourceNames(manifest: AddonManifest): string[] {
  return (manifest.resources ?? []).map((r) => (typeof r === "string" ? r : (r as AddonResource).name));
}

/** Whether the add-on can serve `resource` for `type` (and, optionally, an id with a known prefix). */
export function supportsResource(addon: Addon, resource: string, type?: string, id?: string): boolean {
  const { manifest } = addon;
  const declared = (manifest.resources ?? []).find((r) =>
    typeof r === "string" ? r === resource : (r as AddonResource).name === resource,
  );
  if (!declared) return false;

  // Object-form resources can narrow the types and id prefixes they answer for.
  if (typeof declared !== "string") {
    const obj = declared as AddonResource;
    if (type && obj.types && obj.types.length && !obj.types.includes(type)) return false;
    if (id && obj.idPrefixes && obj.idPrefixes.length && !obj.idPrefixes.some((p) => id.startsWith(p))) {
      return false;
    }
    return true;
  }

  // String-form resources fall back to the manifest-level types / idPrefixes.
  if (type && manifest.types && manifest.types.length && !manifest.types.includes(type)) return false;
  if (id && manifest.idPrefixes && manifest.idPrefixes.length && !manifest.idPrefixes.some((p) => id.startsWith(p))) {
    return false;
  }
  return true;
}

// ---- Catalogs ----------------------------------------------------------------------------------

/** The catalog definitions an add-on exposes, paired with the add-on (for fetching + labels). */
export interface CatalogRef {
  addon: Addon;
  def: AddonCatalogDef;
}

/** Every declared catalog across the installed add-ons, in install order. */
export function catalogDefinitions(addons: Addon[]): CatalogRef[] {
  return addons.filter((addon) => resourceNames(addon.manifest).includes("catalog"))
    .flatMap((addon) => (addon.manifest.catalogs ?? []).map((def) => ({ addon, def })));
}

/** Catalogs that can load as plain rails without required search terms or filters. */
export function catalogRefs(addons: Addon[]): CatalogRef[] {
  return catalogDefinitions(addons).filter(({ def }) => !def.extra?.some((entry) => entry.isRequired)
    && !def.extraRequired?.length);
}

/** Build the resource URL for a catalog page, with an optional `skip` for pagination. */
function catalogUrl(ref: CatalogRef, extra?: Record<string, string | number>): string {
  const { type, id } = ref.def;
  const extras = extra
    ? "/" +
      Object.entries(extra)
        .map(([k, v]) => `${encodeURIComponent(k)}=${encodeURIComponent(String(v))}`)
        .join("&")
    : "";
  return addonResourceUrl(ref.addon.transportUrl, `catalog/${encodeURIComponent(type)}/${encodeURIComponent(id)}${extras}.json`);
}

/** Keep only well-formed meta items (a non-null object with a string id). A misbehaving add-on can
 *  return null / non-object entries (or a non-array `metas`); without this they throw in id de-dup or
 *  blank a whole rail. Mirrors the boundary validation `fetchSubtitles` already does for tracks. */
function validMetas(list: unknown): MetaItem[] {
  if (!Array.isArray(list)) return [];
  return list.filter(
    (m): m is MetaItem => m !== null && typeof m === "object" && typeof (m as MetaItem).id === "string",
  );
}

/** Fetch a catalog page while preserving the difference between exhaustion and a request failure. */
export async function fetchCatalogPage(ref: CatalogRef, skip = 0, genre?: string) {
  const extra: Record<string, string | number> = {};
  if (genre) extra.genre = genre;
  if (skip > 0) extra.skip = skip;
  try {
    const data = await fetchJson<CatalogResponse>(catalogUrl(ref, Object.keys(extra).length ? extra : undefined));
    if (!Array.isArray(data?.metas)) return null;
    return { items: validMetas(data.metas), count: data.metas.length };
  } catch {
    return null;
  }
}

/** Fetch one catalog page's meta items (empty array on failure so one bad add-on never breaks Home). */
export async function fetchCatalog(ref: CatalogRef, skip = 0): Promise<MetaItem[]> {
  return (await fetchCatalogPage(ref, skip))?.items ?? [];
}

/** "More Like This": Cinemeta's public `top` catalog filtered by the title's first genre. Keyless and
 *  account-free (works for everyone), so it is a reliable similar-titles source for the detail page.
 *  Returns [] for unsupported types or on any error (fail-soft, like ratings). */
export async function fetchSimilar(meta: MetaItem): Promise<MetaItem[]> {
  const genre = meta.genres?.[0];
  if (!genre || (meta.type !== "movie" && meta.type !== "series")) return [];
  const base = CINEMETA_URL.replace(/\/manifest\.json$/, "");
  const url = `${base}/catalog/${meta.type}/top/genre=${encodeURIComponent(genre)}.json`;
  try {
    const data = await fetchJson<CatalogResponse>(url);
    return validMetas(data.metas)
      .filter((m) => m.id !== meta.id)
      .slice(0, 18);
  } catch {
    return [];
  }
}

/** "Top Picks for you": aggregate genre-similar titles from the user's recent seeds (watch history +
 *  library). Each seed's meta is fetched for its genres, then its similar list; the lists are interleaved
 *  by seed so the rail reflects multiple tastes (recency-first). Excludes ids the user has already seen.
 *  Keyless; returns [] when there are no usable seeds (cold start). */
export async function fetchTopPicks(
  addons: Addon[],
  seeds: MetaItem[],
  excludeIds: Set<string>,
): Promise<MetaItem[]> {
  const top = seeds.slice(0, 3);
  if (!top.length) return [];
  const metas = await Promise.all(top.map((s) => fetchMeta(addons, s.type, s.id)));
  const lists = await Promise.all(metas.map((m) => (m ? fetchSimilar(m) : Promise.resolve([]))));
  const seen = new Set(excludeIds);
  const out: MetaItem[] = [];
  const maxLen = lists.reduce((n, l) => Math.max(n, l.length), 0);
  for (let i = 0; i < maxLen && out.length < 18; i++) {
    for (const list of lists) {
      const m = list[i];
      if (m && !seen.has(m.id)) {
        seen.add(m.id);
        out.push(m);
        if (out.length >= 18) break;
      }
    }
  }
  return out;
}

// ---- Search ------------------------------------------------------------------------------------

/** Include every catalog that can answer a title query without another required filter. */
export function searchableRefs(addons: Addon[]): CatalogRef[] {
  const seen = new Set<string>();
  return catalogDefinitions(addons).filter(({ addon, def }) => {
    const extras = def.extra ?? [];
    const supportsSearch = extras.some(({ name }) => name === "search") || def.extraSupported?.includes("search");
    if (!supportsSearch || extras.some(({ name, isRequired }) => isRequired && name !== "search") ||
      def.extraRequired?.some((name) => name !== "search")) return false;
    const key = JSON.stringify([addon.transportUrl, def.type, def.id]);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

/** Fetch one searchable catalog's page of results for `query`, with an optional `skip` for paging.
 *  Validated + empty on failure, so one bad add-on never breaks the merged results grid. */
export async function fetchSearchPage(ref: CatalogRef, query: string, skip = 0): Promise<MetaItem[]> {
  const extra: Record<string, string | number> = { search: query };
  if (skip > 0) extra.skip = skip;
  try {
    const data = await fetchJson<CatalogResponse>(catalogUrl(ref, extra));
    return validMetas(data.metas);
  } catch {
    return [];
  }
}

// ---- Meta --------------------------------------------------------------------------------------

/** Fetch a single title's full meta (description, videos/episodes, links) from the first add-on that
 *  serves `meta` for this id. Returns null when no add-on can resolve it. */
export async function fetchMeta(addons: Addon[], type: string, id: string): Promise<MetaItem | null> {
  const candidates = addons.filter((a) => supportsResource(a, "meta", type, id));
  for (const addon of candidates) {
    const url = addonResourceUrl(addon.transportUrl, `meta/${encodeURIComponent(type)}/${encodeId(id)}.json`);
    try {
      const data = await fetchJson<MetaResponse>(url);
      if (data.meta) return data.meta;
    } catch {
      // Try the next add-on that claims to serve this meta.
    }
  }
  return null;
}

// ---- Streams -----------------------------------------------------------------------------------

/** One add-on's stream response for a title/episode, kept grouped so the UI can label + filter. */
export interface StreamGroup {
  addonName: string;
  transportUrl: string;
  streams: Stream[];
}

/** Fetch streams for `id` from every add-on that serves `stream` for `type`, in parallel, grouped.
 *  Each group resolves independently so the Detail page can show progress and partial results. */
export async function fetchStreams(addons: Addon[], type: string, id: string): Promise<StreamGroup[]> {
  const candidates = addons.filter((a) => supportsResource(a, "stream", type, id));
  const groups = await Promise.all(
    candidates.map(async (addon): Promise<StreamGroup | null> => {
      const url = addonResourceUrl(addon.transportUrl, `stream/${encodeURIComponent(type)}/${encodeId(id)}.json`);
      try {
        const data = await fetchJson<StreamResponse>(url);
        const streams = Array.isArray(data.streams)
          ? data.streams.filter((source) => source && typeof source === "object" &&
              [source.url, source.infoHash, source.ytId, source.externalUrl].some((value) => typeof value === "string") &&
              [source.url, source.infoHash, source.ytId, source.externalUrl, source.name, source.title, source.description]
                .every((value) => value === undefined || typeof value === "string"))
          : [];
        if (!streams.length) return null;
        return { addonName: addon.manifest.name, transportUrl: addon.transportUrl, streams };
      } catch {
        return null;
      }
    }),
  );
  return groups.filter((g): g is StreamGroup => g !== null);
}

// ---- Subtitles ---------------------------------------------------------------------------------

export type { SubtitleTrack } from "./types";

function subtitleText(value: unknown, max = 140): string | undefined {
  if (typeof value !== "string") return undefined;
  return value.replace(/[\u0000-\u001f\u007f]/g, " ").trim().slice(0, max) || undefined;
}

function subtitleTracks(value: unknown, source: "stream" | "addon", provider?: string): SubtitleTrack[] {
  if (!Array.isArray(value)) return [];
  const tracks: SubtitleTrack[] = [];
  for (const track of value) {
    if (typeof track?.url !== "string") continue;
    let url: URL;
    try {
      url = new URL(track.url);
      // Some add-ons return a conversion route handled by Stremio's local streaming server.
      if (url.origin === "http://127.0.0.1:11470" && url.pathname === "/subtitles.vtt") {
        url = new URL(url.searchParams.get("from") ?? "");
      }
    } catch { continue; }
    if (!["https:", "http:"].includes(url.protocol) || url.username || url.password) continue;
    const label = [track.label, track.subtitleFileName, track.releaseName, track.release, track.title, track.filename]
      .map((value) => subtitleText(value)).find(Boolean);
    tracks.push({ url: url.href, lang: subtitleText(track.lang, 32) ?? "und", id: subtitleText(track.id),
      label, source, provider, forced: track.forced === true });
  }
  return tracks;
}

function uniqueSubtitles(tracks: SubtitleTrack[]): SubtitleTrack[] {
  const seen = new Set<string>();
  return tracks.filter((track) => {
    if (seen.has(track.url)) return false;
    seen.add(track.url);
    return true;
  });
}

/** Available as soon as the selected stream opens, even if subtitle add-ons are offline. */
export function streamSubtitles(stream: Stream): SubtitleTrack[] {
  return uniqueSubtitles(subtitleTracks(stream.subtitles, "stream"));
}

function subtitleExtras(stream: Stream): string {
  const hints = stream.behaviorHints;
  if (!hints) return "";
  const parts: string[] = [];
  if (typeof hints.videoHash === "string" && /^[\da-f]{1,16}$/i.test(hints.videoHash)) {
    parts.push("videoHash=" + hints.videoHash);
  }
  const size = Number(hints.videoSize);
  if (Number.isSafeInteger(size) && size > 0) parts.push("videoSize=" + size);
  if (typeof hints.filename === "string") {
    // Pass the release filename, never the local directory or a URL's query string.
    const filename = hints.filename.split(/[?#]/, 1)[0].split(/[\\/]/).pop()?.trim();
    if (filename && filename.length <= 1024) {
      try { parts.push("filename=" + encodeURIComponent(filename)); } catch { /* malformed Unicode */ }
    }
  }
  return parts.join("&");
}

/** A native source supplies its own tracks and optional exact-file query hints. A provider receiving
 *  those hints can still return generic results, so only stream-supplied tracks carry that provenance. */
export async function fetchSubtitles(addons: Addon[], type: string, id: string, stream?: Stream): Promise<SubtitleTrack[]> {
  const candidates = addons.filter((a) => supportsResource(a, "subtitles", type, id));
  const resource = `subtitles/${encodeURIComponent(type)}/${encodeId(id)}`;
  const extras = stream && subtitleExtras(stream);
  const paths = extras ? [`${resource}/${extras}.json`, `${resource}.json`] : [`${resource}.json`];
  const groups = await Promise.all(
    candidates.map(async (addon): Promise<SubtitleTrack[]> => {
      // The bundled provider gets only the public movie or episode ID.
      const builtIn = isOpenSubtitles(addon.transportUrl);
      if (builtIn && !/^tt\d+(?::\d+:\d+)?$/.test(id)) return [];
      for (const path of builtIn ? [`${resource}.json`] : paths) {
        try {
          const url = addonResourceUrl(addon.transportUrl, path);
          const data = await fetchJson<{ subtitles?: SubtitleTrack[] }>(url, stream ? 4000 : REQUEST_TIMEOUT_MS);
          if (!stream) return (data.subtitles ?? []).filter((track) =>
            track && typeof track.lang === "string" && typeof track.url === "string" && /^https?:\/\//i.test(track.url));
          const tracks = subtitleTracks(data.subtitles, "addon", subtitleText(addon.manifest.name));
          if (tracks.length) return tracks;
        } catch { /* Older add-ons may only serve the episode ID without file hints. */ }
      }
      return [];
    }),
  );
  if (stream) {
    const external = groups.flat();
    // Compare locally. A provider's first result may be for a different edit.
    const normalize = (s: string) => s.toLowerCase().replace(/\.(mkv|mp4|avi|webm|srt|vtt|ass|ssa)$/i, "")
      .replace(/[^a-z0-9]+/g, " ").trim();
    const filename = stream.behaviorHints?.filename;
    const cut = typeof filename === "string" ? normalize(filename.split(/[?#]/)[0].split(/[\\/]/).pop() ?? "") : "";
    if (cut.length >= 12) {
      const matches = (track: SubtitleTrack) => {
        const label = normalize(track.label ?? "");
        return Number(label === cut || label.startsWith(cut + " "));
      };
      external.sort((a, b) => matches(b) - matches(a));
    }
    return uniqueSubtitles([...streamSubtitles(stream), ...external]);
  }

  // Browser playback downloads every returned subtitle up front. Retain its existing bounded list.
  const seen = new Set<string>();
  const out: SubtitleTrack[] = [];
  for (const s of groups.flat()) {
    const key = s.lang.toLowerCase();
    if (seen.has(key)) continue;
    seen.add(key);
    out.push(s);
    if (out.length >= 8) break;
  }
  return out;
}
