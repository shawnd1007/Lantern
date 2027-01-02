import type { Addon, MetaItem, Stream, Video } from "../lib/types";
import { fetchMeta, fetchSimilar, fetchStreams, fetchSubtitles, type StreamGroup } from "../lib/addon";
import { posterCard, watchedBadge } from "./board";
import {
  applyStreamFilters,
  best,
  hasOnlyUnplayable,
  isTorrent,
  pickPreferred,
  playbackFallbacks,
  rankedGroups,
  sourceTagList,
  tiers,
  variantOptions,
  watchLabel,
  type RankedGroup,
} from "../lib/streamRanking";
import { fetchSkipSegments } from "../lib/skip";
import { paginateSourceRows, sourceRows } from "../lib/sourcePaging";
import { defaultSeason, episodesForSeason, isSeries, seasonsOf, sortedVideos } from "../lib/series";
import { actionOf, escapeHtml, httpUrl, cssImageURL } from "../lib/dom";
import { icon } from "../lib/icons";
import { play, setSkipSegments, currentPlayToken, close as closePlayer, isPlayerOpen } from "../lib/player";
import { isDesktop, nativePlaybackOwned } from "../lib/desktop";
import { playNative, releaseNative } from "../lib/nativePlayer";
import { externalPlaybackMessage, isNewsStream, openInExternalPlayer } from "../lib/androidExternal";
import { correctEpisode, cwPosition, cwProgress, cwResumeId, inLibrary, toggleLibrary, hasNativeAccountProjection, localPlaybackIdentity, localWatchedIds,
  canEditAccountWatchlist, inAccountWatchlist, setAccountWatchlist, savedPlaybackSource, capturePlaybackSource } from "../lib/store";
import { describeSource, findPreferredSource, sameSourceEdition, sourcePreferenceLabel } from "../lib/sourcePreference";
import { getSettings } from "../lib/settings";
import { fetchRatings, ratingsText, type Ratings } from "../lib/mdblist";
import { resolveBackendTrailer, userTrailerLang } from "../lib/trailer";

// The Detail page: a full-bleed backdrop with a gradient scrim, a logo/title hero, a meta row
// (rating, year, runtime, genres), a primary Watch button that plays the best ranked source, a
// two-level quality picker and an "all sources" toggle revealing the per-add-on stream list, plus
// series season/episode handling and a YouTube trailer embed. A web port of desktop/src/detail.ts -
// the structure and ranking are the same; the transport is the add-on protocol (addon.ts) and the
// player is the HTML5 <video>/hls.js sink (player.ts), not the Tauri/mpv path.

const TRAILER_HOST = "https://www.youtube-nocookie.com";

interface DetailState {
  type: string;
  id: string;
  meta: MetaItem | null;
  groups: StreamGroup[]; // streams for the current movie / open episode
  streamsLoading: boolean;
  watchWhenReady: boolean;
  showAllSources: boolean;
  sourceFilter: string | null; // addon transport base, or null for "All"
  sourcePage: number;
  pickerOpen: boolean;
  pickerTier: string | null;
  selectedSeason: number | null;
  guideSeat?: string;
  guideTimer?: number;
  openEpisode: Video | null;
  ratings: Ratings | null; // MDBList IMDb/RT/TMDB, fetched async when an MDBList key is set
  similar: MetaItem[]; // "More Like This" - keyless Cinemeta genre catalog, fetched async
  trailerUrl: string | null; // resolved backend full-trailer mp4 url (trailer.vortx.tv), null until/if resolved
  externalPending?: boolean;
  externalNotice?: { episodeId?: string; message: string };
}

// Aborts the in-flight backend-trailer probe when the user navigates to another title.
let trailerAbort: AbortController | null = null;

let state: DetailState | null = null;
let addons: Addon[] = [];
let hostEl: HTMLElement | null = null;
// Monotonic guard for in-flight stream fetches: only the latest request may apply its results. Without
// it, a slower earlier fetch (e.g. episode A) can resolve after a newer one (episode B) and clobber the
// open episode's streams - so "Watch" would play the wrong episode's source. Latest request wins.
let streamReqToken = 0;

/** Open the Detail surface for a title. Loads meta first (so the page paints), then streams. */
export async function openDetail(host: HTMLElement, installed: Addon[], type: string, id: string, videoId?: string): Promise<void> {
  addons = installed;
  hostEl = host;
  if (fireTv()) host.style.zIndex = "";
  streamReqToken++; // navigating to a new title invalidates any prior in-flight stream fetch
  state = {
    type,
    id,
    meta: null,
    groups: [],
    streamsLoading: false,
    watchWhenReady: false,
    showAllSources: false,
    sourceFilter: null,
    sourcePage: 0,
    pickerOpen: false,
    pickerTier: null,
    selectedSeason: null,
    openEpisode: null,
    ratings: null,
    similar: [],
    trailerUrl: null,
  };
  host.innerHTML = `<div class="detail"><div class="detail-loading">Loading…</div></div>`;

  const openedState = state;
  const meta = await fetchMeta(addons, type, id);
  if (state !== openedState) return; // a later title owns this surface now
  state.meta = meta;
  if (!meta) {
    host.innerHTML = `<div class="detail"><div class="detail-loading">Could not load this title.</div></div>`;
    return;
  }

  // A movie loads its streams immediately; a series waits until an episode is opened.
  if (!isSeries(type, meta)) {
    void loadStreams(type, id);
  } else if (fireTv()) {
    const videos = meta.videos!;
    const initial = (videoId && videos.find(v => localPlaybackIdentity(type, v.id) === localPlaybackIdentity(type, videoId)))
      || seriesPrimaryEpisode(videos)?.video || sortedVideos(videos)[0];
    void openEpisode(initial.id);
  } else if (videoId) {
    const resumeKey = localPlaybackIdentity(type, videoId);
    const video = meta.videos?.find((entry) => localPlaybackIdentity(type, entry.id) === resumeKey);
    if (video) {
      state.openEpisode = video;
      state.selectedSeason = video.season ?? 0;
      void loadStreams(type, video.id);
    }
  }
  void loadRatings(meta); // IMDb/RT/TMDB, only when an MDBList key is set; repaints when it lands
  void loadSimilar(meta); // "More Like This" rail; keyless, repaints when it lands
  void loadTrailer(meta); // full trailer via trailer.vortx.tv; repaints when it resolves (fail-soft)
  render();
}

/** Resolve the FULL trailer for this title from the VortX trailer backend (the same /yt resolver the native
 *  apps use). On success the Trailer button plays the progressive mp4 in the web player; on 404/error the
 *  backend url stays null and the button falls back to the YouTube iframe embed (or hides if neither works).
 *  Fail-soft, aborted on navigation, repaints on arrival. */
async function loadTrailer(meta: MetaItem): Promise<void> {
  const owner = state;
  trailerAbort?.abort();
  trailerAbort = new AbortController();
  const lang = userTrailerLang(getSettings().audioLang);
  const url = await resolveBackendTrailer(meta.id, meta.type, lang, trailerAbort.signal);
  // Staleness is title identity only: the trailer is tied to the title, not to a stream fetch, so it must
  // NOT be gated on streamReqToken (a same-title stream refetch - e.g. opening an episode - bumps that and
  // would wrongly drop a valid trailer). Navigating away is covered by the meta.id check plus trailerAbort.
  if (!state || state !== owner || state.meta?.id !== meta.id) return;
  if (!url) return; // no backend trailer - keep whatever the iframe fallback offers
  state.trailerUrl = url;
  render();
}

/** Fetch keyless "More Like This" titles (Cinemeta genre catalog). Fail-soft; repaints on arrival. */
async function loadSimilar(meta: MetaItem): Promise<void> {
  const owner = state;
  const similar = await fetchSimilar(meta);
  if (!state || state !== owner || state.meta?.id !== meta.id) return;
  if (!similar.length) return;
  state.similar = similar;
  render();
}

/** Fetch MDBList ratings for this title (no-op without a key / imdb id). Fail-soft; repaints on arrival. */
async function loadRatings(meta: MetaItem): Promise<void> {
  const key = getSettings().mdblistKey;
  const imdb = imdbId(meta);
  if (!key || !imdb) return;
  const owner = state;
  const r = await fetchRatings(imdb, meta.type, key);
  if (!state || state !== owner || state.meta?.id !== meta.id) return;
  state.ratings = r;
  render();
}

/** The IMDb id for a title (Cinemeta ids are already tt...; otherwise none). */
function imdbId(meta: MetaItem): string | undefined {
  return meta.id.startsWith("tt") ? meta.id : undefined;
}

/** state.groups after the user's Streams filters (Hide/Require/Safety/HDR-only/Max-quality/size/...). */
function filteredGroups(): StreamGroup[] {
  return state ? applyStreamFilters(state.groups, getSettings()) : [];
}

/** The filtered groups, ranked - honoring the "Use add-on ranking order" setting. Every stream list,
 *  the auto-pick, and the quality picker route through this so settings apply everywhere consistently. */
function rankedFiltered(): RankedGroup[] {
  return rankedGroups(filteredGroups(), getSettings().useAddonOrder);
}

/** Fetch streams for a movie or episode id; only the newest request may repaint the surface. */
async function loadStreams(type: string, id: string, playWhenReady = false): Promise<void> {
  if (!state) return;
  const owner = state;
  const token = ++streamReqToken;
  state.streamsLoading = true;
  state.watchWhenReady = playWhenReady;
  state.sourcePage = 0;
  state.groups = [];
  render();
  // The series and all its episodes can share a route. Start on Watch once, even if
  // Episodes was previously focused. Later redraws respect any deliberate D-pad move.
  if (hostEl && !fireTv() && isAndroidEpisode() && !isPlayerOpen()) {
    hostEl.scrollTop = 0;
    const watch = hostEl.querySelector<HTMLElement>('[data-action="play-best"]');
    if (document.documentElement.classList.contains("lantern-android-phone")) {
      if (watch && watch.getBoundingClientRect().bottom > window.innerHeight - 72) {
        watch.scrollIntoView({ block: "center" });
      }
    } else watch?.focus();
  }
  const groups = await fetchStreams(addons, type, id);
  if (state !== owner || token !== streamReqToken) return;
  const start = state.watchWhenReady;
  state.watchWhenReady = false;
  state.groups = groups;
  state.streamsLoading = false;
  render();
  if (start) await playBest();
}

async function refreshStreams(): Promise<boolean> {
  if (!state || state.streamsLoading) return true;
  const targetId = state.openEpisode?.id ?? state.id;
  await loadStreams(state.type, targetId);
  return true;
}

/** Tear down the Detail surface (called by the router when leaving the route). */
export function closeDetail(): void {
  trailerAbort?.abort();
  trailerAbort = null;
  state = null;
  addons = [];
  if (hostEl && fireTv()) hostEl.style.zIndex = "";
  hostEl = null;
}

/** Handle a click inside the Detail surface. Returns true if it consumed the event. */
export async function handleDetailClick(target: EventTarget | null): Promise<boolean> {
  if (!state) return false;
  const hit = actionOf(target);
  if (!hit) return false;

  switch (hit.action) {
    case "guide-return":
      state.showAllSources = state.pickerOpen = state.watchWhenReady = false;
      state.guideSeat = "2";
      render();
      return true;
    case "guide-mark": {
      const v = state.openEpisode;
      const m = state.meta;
      if (m && v) {
        correctEpisode({ id: m.id, type: m.type, name: m.name, poster: m.poster, resumeId: v.id,
          episode: `S${v.season ?? 0}E${v.episode ?? 0}` }, !localWatchedIds().has(localPlaybackIdentity(m.type, v.id)));
        render();
      }
      return true;
    }
    case "guide-next": {
      const next = state.openEpisode && nextEpisode(state.openEpisode);
      return next ? openEpisode(next.id) : true;
    }
    case "play-beginning":
      return playBest(true);
    case "play-best":
      return playBest();
    case "play-external":
      return playExternal();
    case "play-variant":
      return playVariant(hit.node);
    case "play-stream":
      return playStreamRow(hit.node);
    case "refresh-sources":
      return refreshStreams();
    case "source-page": {
      const page = Number(hit.node.dataset.page);
      if (Number.isInteger(page) && page >= 0) {
        state.sourcePage = page;
        render();
      }
      return true;
    }
    case "play-trailer":
      return playTrailer();
    case "close-trailer":
      closeTrailer();
      return true;
    case "toggle-sources":
      if (!state.showAllSources) return showSourcePicker();
      state.showAllSources = false;
      render();
      return true;
    case "choose-source":
      return showSourcePicker();
    case "toggle-picker":
      state.pickerOpen = !state.pickerOpen;
      state.pickerTier = null;
      render();
      return true;
    case "picker-tier":
      state.pickerTier = hit.node.dataset.tier ?? null;
      render();
      return true;
    case "picker-back":
      state.pickerTier = null;
      render();
      return true;
    case "filter":
      state.sourceFilter = hit.node.dataset.base || null;
      state.sourcePage = 0;
      render();
      return true;
    case "select-season":
      return selectSeason(hit.node);
    case "play-episode":
      return openEpisode(hit.node.dataset.videoId, true);
    case "open-episode":
      return openEpisode(hit.node.dataset.videoId);
    case "close-episode":
      return closeEpisode();
    case "toggle-library":
      if (state.meta) {
        toggleLibrary(state.meta);
        render();
      }
      return true;
    case "toggle-account-watchlist":
      if (state.meta) { setAccountWatchlist(state.meta, !inAccountWatchlist(state.meta.id, state.meta.type ?? "")); render(); }
      return true;
    case "share":
      return shareTitle();
    default:
      return false;
  }
}

// ---- Render ------------------------------------------------------------------------------------

function render(): void {
  if (!hostEl || !state?.meta) return;
  document.title = `${state.meta.name} · Lantern Player`;
  if (isSeries(state.type, state.meta)) {
    renderSeries(hostEl, state.meta);
    return;
  }
  renderMovie(hostEl, state.meta);
}

function renderMovie(host: HTMLElement, meta: MetaItem): void {
  if (!state) return;
  const groups = rankedFiltered();
  const source = sourceForPlayback(groups);
  const bg = httpUrl(meta.background) || httpUrl(meta.poster);
  const logo = httpUrl(meta.logo);
  const extra = `${hasTrailer(meta) ? trailerButton() : ""}${libraryButton(meta)}${shareButton()}`;
  host.innerHTML = detailShell(
    bg,
    "",
    `${titleBlock(meta, logo)}
     ${heroActions(groups, source, extra)}
     ${externalPlayerStatus()}
     ${streamStatusNote(groups, source)}
     ${meta.description ? `<p class="desc t-body">${escapeHtml(meta.description)}</p>` : ""}
     ${streamPanel(groups, source.saved ? source.stream : undefined)}
     ${creditsRow(meta)}
     ${moreLikeThis()}`,
  );
}

function renderSeries(host: HTMLElement, meta: MetaItem): void {
  if (!state) return;
  const videos = meta.videos ?? [];
  const seasons = seasonsOf(videos);
  if (state.selectedSeason === null || !seasons.includes(state.selectedSeason)) {
    state.selectedSeason = defaultSeason(seasons);
  }
  if (fireTv() && state.openEpisode) {
    renderGuide(host, meta, seasons, state.openEpisode);
    return;
  }
  const open = state.openEpisode;
  const logo = httpUrl(meta.logo);

  if (open) {
    const bg = httpUrl(open.thumbnail) || httpUrl(meta.background) || httpUrl(meta.poster);
    const groups = rankedFiltered();
    const source = sourceForPlayback(groups);
    const overview = open.overview || open.description;
    host.innerHTML = detailShell(
      bg,
      `<button class="back" data-action="close-episode">${icon("back")}<span>Episodes</span></button>`,
      `${titleBlock(meta, logo, open)}
       ${heroActions(groups, source, "")}
       ${externalPlayerStatus()}
       ${streamStatusNote(groups, source)}
       ${overview ? `<p class="desc t-body">${escapeHtml(overview)}</p>` : ""}
       ${streamPanel(groups, source.saved ? source.stream : undefined)}`,
    );
    return;
  }
  const bg = httpUrl(meta.background) || httpUrl(meta.poster);
  const extra = `${hasTrailer(meta) ? trailerButton() : ""}${libraryButton(meta)}${shareButton()}`;
  host.innerHTML = detailShell(
    bg,
    "",
    `${titleBlock(meta, logo)}
     <div class="hero-actions">${seriesPrimaryButton(videos)}${extra}</div>
     ${meta.description ? `<p class="desc t-body">${escapeHtml(meta.description)}</p>` : ""}
     ${creditsRow(meta)}
     ${seasonSelector(seasons)}
     ${episodeList(videos, state.selectedSeason)}
     ${moreLikeThis()}`,
  );
}

/** The "More Like This" rail: keyless genre-similar posters, reusing the board's poster card + rail. */
function moreLikeThis(): string {
  if (!state || !state.similar.length) return "";
  const cards = state.similar.map((m) => posterCard(m)).join("");
  return `
    <section class="rail-section detail-rail" aria-labelledby="rail-more">
      <div class="rail-head"><h2 class="rail-title" id="rail-more">More Like This</h2></div>
      <div class="rail" role="list">${cards}</div>
    </section>`;
}

/** The immersive detail shell: a tall full-bleed backdrop + dual scrim filling the first screen, with
 *  the content block (`body`) overlaid bottom-left over the backdrop and flowing onto the canvas below
 *  (the scrim fades the backdrop into the canvas so the seam is invisible). Mirrors the Mac app, where
 *  the title / meta / actions / synopsis all sit over one immersive backdrop, not a short banner. */
function detailShell(bg: string, back: string, body: string): string {
  const pageBack = globalThis.lantern
    ? `<button type="button" class="chip detail-page-back${back ? " detail-page-back-episode" : ""}" data-action="detail-back">Back</button>` : "";
  return `
    <div class="detail detail-immersive">
      <div class="detail-bg"${bg ? ` style="background-image:${escapeHtml(cssImageURL(bg))}"` : ""}></div>
      <div class="detail-scrim"></div>
      ${back}
      <div class="detail-body">${pageBack}${body}</div>
    </div>`;
}

/** The title block: logo-or-serif-title (with a series eyebrow for an open episode) + the meta row. */
function titleBlock(meta: MetaItem, logo: string, episode?: Video): string {
  const epTitle = episode ? episode.title || episode.name || `Episode ${episode.episode ?? 0}` : "";
  const titleHtml = episode
    ? `<span class="detail-eyebrow t-eyebrow">${escapeHtml(meta.name)}</span><h1 class="detail-title t-hero">${escapeHtml(epTitle)}</h1>`
    : logo
      ? `<img class="detail-logo" src="${escapeHtml(logo)}" alt="${escapeHtml(meta.name)}" />`
      : `<h1 class="detail-title t-hero">${escapeHtml(meta.name)}</h1>`;
  const watched = globalThis.lantern && (episode || meta.type === "movie") &&
    localWatchedIds().has(localPlaybackIdentity(meta.type, episode?.id ?? meta.id));
  return `<div class="detail-titleblock">${titleHtml}${episode ? episodeMetaRow(episode, meta) : metaRow(meta)}${watched ? watchedBadge() : ""}${ratingsRow()}${episode ? "" : reviewLink(meta)}</div>`;
}

function reviewLink(meta: MetaItem): string {
  const id = imdbId(meta);
  return globalThis.lantern && id && /^tt\d+$/.test(id)
    ? `<a class="chip detail-reviews" href="https://www.imdb.com/title/${id}/reviews/" target="_blank" rel="noopener noreferrer">IMDb user reviews</a>` : "";
}

/** Cross-provider ratings line (IMDb / RT / TMDB), shown only once MDBList ratings have loaded. */
function ratingsRow(): string {
  if (!state?.ratings) return "";
  const text = ratingsText(state.ratings);
  return text ? `<div class="ratings-row t-label">${escapeHtml(text)}</div>` : "";
}

/** Single-line meta row (rating star + year/runtime/genres joined), so it never forces the hero wider. */
function metaRow(meta: MetaItem): string {
  const facts: string[] = [];
  if (meta.releaseInfo) facts.push(meta.releaseInfo);
  if (meta.runtime) facts.push(formatRuntime(meta.runtime));
  const g = genres(meta).slice(0, 3);
  if (g.length) facts.push(g.join(" · "));
  const imdb = imdbRating(meta);
  const star = imdb ? `<span class="rating">★ ${escapeHtml(imdb)}</span>` : "";
  const line = facts.length ? `<span class="meta-facts">${escapeHtml(facts.join("  ·  "))}</span>` : "";
  if (!star && !line) return "";
  return `<div class="meta-row t-label">${star}${line}</div>`;
}

function episodeMetaRow(episode: Video, meta: MetaItem): string {
  const facts: string[] = [`S${episode.season ?? 0} · E${episode.episode ?? 0}`];
  const date = episode.released && episode.released.length >= 10 ? episode.released.slice(0, 10) : "";
  if (date) facts.push(date);
  if (meta.runtime) facts.push(formatRuntime(meta.runtime));
  const imdb = imdbRating(meta);
  const star = imdb ? `<span class="rating">★ ${escapeHtml(imdb)}</span>` : "";
  return `<div class="meta-row t-label">${star}<span class="meta-facts">${escapeHtml(facts.join("  ·  "))}</span></div>`;
}

// ---- Stream section (movie + episode share this) -----------------------------------------------
// The action cluster, the status note, and the sources panel are rendered separately so they slot into
// the immersive hero body in the app's order: title -> actions -> note -> synopsis -> panel.

function sourceForPlayback(groups: RankedGroup[]) {
  const meta = state?.meta;
  const videoId = state?.openEpisode?.id ?? meta?.id;
  const saved = meta && videoId && state?.type !== "tv" && state?.type !== "channel"
    ? savedPlaybackSource(meta.type, meta.id, videoId) : undefined;
  const stream = saved
    ? findPreferredSource(groups, saved.preference, saved.sameVideo)
    : pickPreferred(groups, getSettings().preferredQuality);
  return { saved, stream };
}

function showSourcePicker(): true {
  if (state) {
    state.showAllSources = true;
    state.sourceFilter = null;
    state.sourcePage = 0;
    render();
    hostEl?.querySelector<HTMLElement>('[data-action="play-stream"]')?.focus();
  }
  return true;
}

function isAndroidEpisode(): boolean {
  return !!state?.openEpisode && document.documentElement.classList.contains("lantern-android");
}

/** The action cluster: the one primary CTA (Watch / Resume / loading / no-source) + Quality + Sources +
 *  the extra chips (Save / Share / Trailer), all one wrapping, equal-height row. */
function heroActions(groups: RankedGroup[], { saved, stream }: ReturnType<typeof sourceForPlayback>, extraActions: string): string {
  if (!state) return "";
  const streamCount = groups.reduce((n, g) => n + g.streams.length, 0);

  if (!streamCount && !state.streamsLoading) {
    return `<div class="hero-actions">
      <button class="btn-primary is-disabled" disabled>${icon("play")}<span>No playable sources</span></button>
      <button class="chip" data-action="refresh-sources">Refresh sources</button>
      ${extraActions}</div>`;
  }
  if (!streamCount) {
    // Keep the same focus identity while waiting. A disabled button would send
    // the remote to the first enabled action, which is the way back to Episodes.
    if (isAndroidEpisode()) {
      const label = state.watchWhenReady ? "Starting when ready…" : "Watch · Finding the best source…";
      return `<div class="hero-actions">
        <button class="btn-primary" data-action="play-best" aria-busy="true"><span class="spinner" aria-hidden="true"></span><span>${label}</span></button>
        ${extraActions}</div>`;
    }
    return `<div class="hero-actions">
      <button class="btn-primary is-disabled" disabled><span class="spinner" aria-hidden="true"></span><span>Finding the best source…</span></button>
      ${extraActions}</div>`;
  }

  // Saved resume position -> the primary reads "Resume · 12:34" (playback already seeks to it).
  const resumeId = state.openEpisode?.id ?? state.meta?.id;
  const resumePos = resumeId ? cwPosition(resumeId) : 0;
  const needsChoice = !!saved && !stream;
  let watchText = "Watch";
  if (needsChoice) watchText = "Choose source";
  else if (resumePos > 0) watchText = `Resume · ${formatTime(resumePos)}`;
  else if (stream) watchText = `Watch · ${escapeHtml(watchLabel(stream))}`;
  const sourcesText = state.showAllSources ? "Hide sources" : saved || resumePos > 0 ? "Choose source" : `Sources · ${streamCount}`;
  return `<div class="hero-actions">
    <button class="btn-primary" data-action="${needsChoice ? "choose-source" : "play-best"}">${icon(needsChoice ? "sources" : "play")}<span>${watchText}</span></button>
    ${globalThis.lantern?.platform === "android" && resumePos > 0 && !needsChoice ? '<button class="chip" data-action="play-beginning">Play from beginning</button>' : ""}
    ${globalThis.lantern?.playExternal && !needsChoice && !isNewsStream(stream?.url) ? '<button class="chip" data-action="play-external">External player</button>' : ""}
    <button class="chip" data-action="toggle-picker" aria-expanded="${state.pickerOpen}">${icon("quality")}<span>Quality</span></button>
    ${needsChoice && !state.showAllSources ? "" : `<button class="chip${state.showAllSources ? " selected" : ""}" data-action="toggle-sources" aria-expanded="${state.showAllSources}">${icon("sources")}<span>${sourcesText}</span></button>`}
    <button class="chip" data-action="refresh-sources" ${state.streamsLoading ? "disabled" : ""}>Refresh sources</button>
    ${extraActions}</div>`;
}

function externalPlayerStatus(): string {
  if (!globalThis.lantern?.playExternal) return "";
  const notice = state?.externalNotice;
  const message = notice && notice.episodeId === state?.openEpisode?.id ? notice.message : "";
  return `<p role="status" class="stream-note external-player-status" data-external-player-status>${escapeHtml(message)}</p>`;
}

/** A slim status line under the actions: the "no playable web source" explainer, or "still finding more". */
function streamStatusNote(groups: RankedGroup[], { saved, stream }: ReturnType<typeof sourceForPlayback>): string {
  if (!state) return "";
  const top = best(groups);
  if (!top && !state.streamsLoading) {
    const onlyTorrents = hasOnlyUnplayable(filteredGroups());
    const explain = onlyTorrents
      ? `These sources require a torrent engine. A debrid-configured add-on can return a direct link for Lantern Player.`
      : `None of your add-ons returned a playable source. Add a stream add-on that serves direct or
         debrid links.`;
    return `<p class="stream-note">${explain} <a class="inline-link" href="#/addons" data-action="nav-addons">Manage add-ons</a></p>`;
  }
  if (top && state.streamsLoading) return `<p class="muted small">Still finding more sources…</p>`;
  if (saved && !stream) return `<p class="stream-note">Your saved source is unavailable. Choose another source to continue.</p>`;
  if (!saved) return "";
  const label = sourcePreferenceLabel(saved.preference);
  const provider = groups.find((group) => stream && group.streams.includes(stream))?.addon;
  const source = [provider, label === "Saved source" ? undefined : label].filter(Boolean).join(" · ");
  return `<p class="stream-note">Saved source${source ? ` · ${escapeHtml(source)}` : ""}</p>`;
}

/** The elevated panel holding the quality picker + the all-sources list, shown only when toggled open. */
function streamPanel(groups: RankedGroup[], savedStream?: Stream): string {
  if (!state || !(state.pickerOpen || state.showAllSources)) return "";
  const streamCount = groups.reduce((n, g) => n + g.streams.length, 0);
  return `<div class="surface-card stream-panel">${qualityPicker(groups)}${
    state.showAllSources ? sourceList(groups, streamCount, savedStream) : ""
  }</div>`;
}

function qualityPicker(groups: RankedGroup[]): string {
  if (!state?.pickerOpen) return "";
  if (state.pickerTier) {
    const variants = variantOptions(groups, state.pickerTier);
    const back = `<button class="chip" data-action="picker-back">${icon("back")}<span>${escapeHtml(state.pickerTier)}</span></button>`;
    const opts = variants
      .map(
        (v, i) =>
          `<button class="quality-variant" data-action="play-variant" data-tier="${escapeHtml(
            state!.pickerTier as string,
          )}" data-index="${i}">${escapeHtml(v.label)}</button>`,
      )
      .join("");
    return `<div class="quality-panel">${back}<div class="quality-variants">${opts}</div></div>`;
  }
  const chips = tiers(groups)
    .map((t) => `<button class="chip" data-action="picker-tier" data-tier="${escapeHtml(t)}">${escapeHtml(t)}</button>`)
    .join("");
  return `<div class="quality-panel"><span class="quality-eyebrow">Pick a quality</span><div class="quality-tiers">${chips}</div></div>`;
}

function sourceList(groups: RankedGroup[], total: number, savedStream?: Stream): string {
  if (!state) return "";
  const filterBar =
    groups.length > 1
      ? `<div class="source-filter">
          <button class="chip${state.sourceFilter === null ? " selected" : ""}" data-action="filter" data-base="">All (${total})</button>
          ${groups
            .map(
              (g) =>
                `<button class="chip${state!.sourceFilter === g.base ? " selected" : ""}" data-action="filter" data-base="${escapeHtml(
                  g.base,
                )}">${escapeHtml(g.addon)} (${g.streams.length})</button>`,
            )
            .join("")}
        </div>`
      : "";
  const visible = groups.filter((g) => state!.sourceFilter === null || g.base === state!.sourceFilter);
  const page = paginateSourceRows(sourceRows(visible), state.sourcePage);
  const rows = page.rows.map(({ group, stream, index }) => streamRow(group, stream, index, stream === savedStream)).join("");
  const pageNav = page.pageCount > 1
    ? `<nav class="source-filter source-pagination" aria-label="Source pages">
        <button class="chip" data-action="source-page" data-page="${page.page - 1}" ${page.page === 0 ? "disabled" : ""}>Previous</button>
        <span class="muted small" role="status">Sources ${page.first}–${page.last} of ${page.total}</span>
        <button class="chip" data-action="source-page" data-page="${page.page + 1}" ${page.page === page.pageCount - 1 ? "disabled" : ""}>Next</button>
      </nav>` : "";
  return `${filterBar}<div class="streams">${rows}</div>${pageNav}`;
}

/** Classify a quality tag for chip coloring (resolution / source / HDR / audio / cached). */
function qtagKind(tag: string): string {
  if (tag === "Cached") return "cached";
  if (tag === "DV" || tag === "HDR") return "hdr";
  if (tag === "Remux" || tag === "BluRay" || tag === "WEB") return "src";
  if (tag === "Atmos" || tag === "DTS-HD" || tag === "DTS") return "audio";
  return "res";
}

function streamRow(group: RankedGroup, stream: Stream, index: number, saved: boolean): string {
  const badge = `<span class="badge">${escapeHtml(group.addon.toUpperCase())}</span>`;
  const torrentBadge = isTorrent(stream) ? `<span class="badge badge-torrent">TORRENT</span>` : "";
  const tags = sourceTagList(stream)
    .map((tag) => `<span class="qtag qtag-${qtagKind(tag)}">${escapeHtml(tag)}</span>`)
    .join("");
  const label = stream.name || stream.title;
  const name = label ? `<div class="stream-name">${escapeHtml(label)}</div>` : "";
  const desc = stream.description ? `<div class="stream-desc">${escapeHtml(stream.description)}</div>` : "";
  return `
    <button class="stream" data-action="play-stream" data-base="${escapeHtml(group.base)}" data-index="${index}">
      <span class="stream-icon">${icon("play")}</span>
      <span class="stream-text">
        <span class="stream-meta">${badge}${saved ? '<span class="badge">Saved</span>' : ""}${torrentBadge}${tags}</span>
        ${name}${desc}
      </span>
    </button>`;
}

// ---- Series: season selector + episode list ----------------------------------------------------

function seasonLabel(season: number): string {
  return season === 0 ? "Specials" : `Season ${season}`;
}

function seasonSelector(seasons: number[]): string {
  if (!state || seasons.length === 0) return "";
  const chips = seasons
    .map(
      (s) =>
        `<button class="chip${state!.selectedSeason === s ? " selected" : ""}" data-action="select-season" data-season="${s}">${escapeHtml(
          seasonLabel(s),
        )}</button>`,
    )
    .join("");
  return `<div class="season-selector">${chips}</div>`;
}

/** The series hero on Android starts the chosen episode in one press. */
function seriesPrimaryButton(videos: Video[]): string {
  const pick = seriesPrimaryEpisode(videos);
  if (!pick) return "";
  const action = document.documentElement.classList.contains("lantern-android") ? "play-episode" : "open-episode";
  return `<button class="btn-primary" data-action="${action}" data-video-id="${escapeHtml(pick.video.id)}">${icon("play")}<span>${escapeHtml(pick.label)}</span></button>`;
}

/** Pick the episode the hero action should target: the series' in-progress episode (Resume), else the
 *  first episode (Play). */
function seriesPrimaryEpisode(videos: Video[]): { video: Video; label: string } | null {
  const eps = videos.filter((v) => v.episode !== undefined || v.season !== undefined);
  if (!eps.length) return null;
  const rid = state?.meta ? cwResumeId(state.meta.id) : null;
  if (rid) {
    const type = state?.type ?? "series";
    const resumeKey = localPlaybackIdentity(type, rid);
    const v = eps.find((e) => localPlaybackIdentity(type, e.id) === resumeKey);
    if (v) return { video: v, label: `Resume S${v.season ?? 0}E${v.episode ?? 0}` };
  }
  // First episode of the DEFAULT season (skips season-0 specials, matching the episode list), not the
  // globally-first video - otherwise a Special would be labelled S0E1.
  const first = episodesForSeason(eps, defaultSeason(seasonsOf(eps)))[0];
  if (first && globalThis.lantern) {
    const watched = localWatchedIds();
    const next = sortedVideos(eps).find((video) => (video.season ?? 0) >= (first.season ?? 0) &&
      !watched.has(localPlaybackIdentity("series", video.id)));
    if (next && next.id !== first.id) return { video: next, label: `Play S${next.season ?? 0}E${next.episode ?? 0}` };
  }
  if (!first) return null;
  return { video: first, label: `Play S${first.season ?? 0}E${first.episode ?? 0}` };
}

function episodeList(videos: Video[], season: number): string {
  const episodes = episodesForSeason(videos, season);
  const eyebrow = `${episodes.length} episode${episodes.length === 1 ? "" : "s"}`;
  if (!episodes.length) {
    return `<div class="episodes-section"><span class="episodes-eyebrow">${eyebrow}</span></div>`;
  }
  const watched = globalThis.lantern ? localWatchedIds() : new Set<string>();
  const rows = episodes.map((video) => episodeRow(video, watched.has(localPlaybackIdentity("series", video.id)))).join("");
  return `<div class="episodes-section">
      <span class="episodes-eyebrow">${eyebrow}</span>
      <div class="episodes">${rows}</div>
    </div>`;
}

function episodeRow(v: Video, watched: boolean): string {
  const epNum = v.episode ?? 0;
  const season = v.season ?? 0;
  const code = `S${season}E${epNum}`;
  const title = v.title || v.name || `Episode ${epNum}`;
  const thumb = httpUrl(v.thumbnail);
  const art = thumb
    ? `<img class="episode-thumb" loading="lazy" src="${escapeHtml(thumb)}" alt="${escapeHtml(title)}" />`
    : `<div class="episode-thumb episode-thumb-empty" aria-hidden="true">${icon("play")}</div>`;
  const date = v.released && v.released.length >= 10 ? v.released.slice(0, 10) : "";
  const meta = [code, date].filter(Boolean).join(" · ");
  const overview = v.overview || v.description;
  const overviewHtml = overview ? `<div class="episode-overview">${escapeHtml(overview)}</div>` : "";
  // A watched-progress track for an episode that has been started (keyed by the episode video id).
  const prog = cwProgress(v.id);
  const bar =
    prog > 0
      ? `<span class="cw-progress" aria-hidden="true"><span style="width:${Math.min(100, Math.round(prog * 100))}%"></span></span>`
      : "";
  return `
    <button class="episode" data-action="open-episode" data-video-id="${escapeHtml(v.id)}">
      ${art}
      <span class="episode-text">
        <span class="episode-meta">${escapeHtml(meta)}${watched ? watchedBadge() : ""}</span>
        <span class="episode-title">${escapeHtml(title)}</span>
        ${overviewHtml}${bar}
      </span>
    </button>`;
}

// ---- Links / rating / trailer helpers ----------------------------------------------------------

/** Seconds to a compact timecode: "M:SS" under an hour, "H:MM:SS" past it. */
function formatTime(seconds: number): string {
  const s = Math.max(0, Math.floor(seconds));
  const h = Math.floor(s / 3600);
  const m = Math.floor((s % 3600) / 60);
  const sec = s % 60;
  const pad = (n: number) => String(n).padStart(2, "0");
  return h > 0 ? `${h}:${pad(m)}:${pad(sec)}` : `${m}:${pad(sec)}`;
}

/** Runtime to the app's "2h 28min" form. Cinemeta gives "148 min"; we keep an already-formatted value
 *  (e.g. "2h 28min") or a non-numeric string as-is. */
function formatRuntime(runtime: string): string {
  const m = /^(\d+)\s*min/i.exec(runtime.trim());
  if (!m) return runtime;
  const mins = parseInt(m[1], 10);
  if (mins < 60) return `${mins}min`;
  const h = Math.floor(mins / 60);
  const rem = mins % 60;
  return rem ? `${h}h ${rem}min` : `${h}h`;
}

function genres(meta: MetaItem): string[] {
  if (meta.genres?.length) return meta.genres;
  return (meta.links ?? []).filter((l) => l.category.toLowerCase() === "genre").map((l) => l.name);
}

/** People from the meta's typed links by category, e.g. cast or directors. Category strings mirror the
 *  Apple app's CoreModels.credits(), which is proven against real Cinemeta data. */
function credits(meta: MetaItem, categories: string[]): string[] {
  const set = new Set(categories);
  return (meta.links ?? []).filter((l) => set.has(l.category.toLowerCase())).map((l) => l.name);
}

/** Cast / Director / Writer lines under the synopsis, each shown only when present and name-capped so a
 *  long IMDb cast list doesn't push the action row away (mirrors iOSDetailView's credit lines). */
function creditsRow(meta: MetaItem): string {
  const line = (role: string, names: string[]): string =>
    names.length
      ? `<div class="credit"><span class="credit-role">${role}</span><span class="credit-names">${escapeHtml(names.join(", "))}</span></div>`
      : "";
  const html =
    line("Cast", credits(meta, ["cast", "actors", "actor"]).slice(0, 5)) +
    line("Director", credits(meta, ["director", "directors"]).slice(0, 3)) +
    line("Writer", credits(meta, ["writer", "writers"]).slice(0, 3));
  return html ? `<div class="credits">${html}</div>` : "";
}

function imdbRating(meta: MetaItem): string | undefined {
  if (meta.imdbRating) return meta.imdbRating;
  return (meta.links ?? []).find((l) => l.category.toLowerCase() === "imdb")?.name;
}

function trailerYouTubeID(meta: MetaItem): string | undefined {
  // Validate against the exact 11-char YouTube id format so an add-on-supplied trailerStreams.ytId can't
  // smuggle anything into the iframe src (defense-in-depth on top of encodeURIComponent).
  const YT_ID = /^[A-Za-z0-9_-]{11}$/;
  const candidate =
    (meta.trailerStreams ?? []).map((s) => s.ytId).find((id) => id && YT_ID.test(id)) ??
    youTubeID((meta.links ?? []).find((l) => l.category.toLowerCase() === "trailer")?.name ?? "");
  return candidate && YT_ID.test(candidate) ? candidate : undefined;
}

function youTubeID(value: string): string | undefined {
  const trimmed = value.trim();
  try {
    const url = new URL(trimmed);
    const host = url.hostname.toLowerCase();
    if (host === "youtu.be" || host.endsWith(".youtu.be")) return url.pathname.slice(1) || undefined;
    if (host === "youtube.com" || host.endsWith(".youtube.com")) {
      const v = url.searchParams.get("v");
      if (v) return v;
      return url.pathname.split("/").filter(Boolean).pop() || undefined;
    }
  } catch {
    // not a URL - fall through to the bare-id check
  }
  return /^[A-Za-z0-9_-]{11}$/.test(trimmed) ? trimmed : undefined;
}

/** Whether a Trailer affordance should show at all: a resolved backend full trailer, or a YouTube id we can
 *  embed as the fallback. When neither exists the button is hidden (fail-soft - never a broken player). */
function hasTrailer(meta: MetaItem): boolean {
  return !!state?.trailerUrl || !!trailerYouTubeID(meta);
}

function trailerButton(): string {
  return `<button class="chip trailer-chip" data-action="play-trailer">${icon("trailer")}<span>Trailer</span></button>`;
}

/** Add to Library / In Library toggle (the app's wording), adding the title to the local Library. */
function libraryButton(meta: MetaItem): string {
  const saved = inLibrary(meta.id);
  const native = hasNativeAccountProjection();
  const local = `<button class="chip lib-chip${saved ? " selected" : ""}" data-action="toggle-library" aria-pressed="${saved}">${
    saved ? `${icon("bookmarkFill")}<span>${globalThis.lantern ? "On Watchlist" : native ? "Saved in this browser" : "In Library"}</span>` : `${icon("bookmark")}<span>${globalThis.lantern ? "Add to Watchlist" : native ? "Save in this browser" : "Add to Library"}</span>`
  }</button>`;
  if (!native || !["movie", "series"].includes(meta.type ?? "")) return local;
  const listed = inAccountWatchlist(meta.id, meta.type!);
  return local + `<button class="chip${listed ? " selected" : ""}" data-action="toggle-account-watchlist" aria-pressed="${listed}"${canEditAccountWatchlist() ? "" : " disabled"}>${icon("bookmark")}<span>${listed ? "On Account Watchlist" : "Add to Account Watchlist"}</span></button>`;
}

/** Share the current title. The detail route already lives in the URL, so location.href is the link. */
function shareButton(): string {
  return `<button class="chip" data-action="share">${icon("share")}<span>Share</span></button>`;
}
async function shareTitle(): Promise<boolean> {
  if (!state?.meta) return true;
  const url = location.href; // the detail route (#/detail/type/id) is the shareable link
  try {
    if (navigator.share) {
      await navigator.share({ title: state.meta.name, url });
    } else if (navigator.clipboard) {
      await navigator.clipboard.writeText(url);
      flashShareCopied();
    }
  } catch {
    // User dismissed the share sheet, or clipboard write was denied - nothing to recover.
  }
  return true;
}
/** Brief "Link copied" confirmation on the Share button after a clipboard-fallback copy. */
function flashShareCopied(): void {
  // Swap only the label span, not the whole button - setting textContent would wipe the leading icon.
  const span = hostEl?.querySelector<HTMLElement>('[data-action="share"] span');
  if (!span) return;
  const prev = span.textContent ?? "Share";
  span.textContent = "Link copied";
  setTimeout(() => {
    if (span.textContent === "Link copied") span.textContent = prev;
  }, 1500);
}

function openTrailer(youtubeId: string): void {
  if (!hostEl) return;
  const overlay = hostEl.querySelector<HTMLElement>(".detail");
  if (!overlay) return;
  let frame = overlay.querySelector<HTMLDivElement>(".trailer-overlay");
  if (!frame) {
    frame = document.createElement("div");
    frame.className = "trailer-overlay";
    overlay.appendChild(frame);
  }
  const src = `${TRAILER_HOST}/embed/${encodeURIComponent(youtubeId)}?autoplay=1&rel=0`;
  frame.innerHTML = `
    <button class="back trailer-close" data-action="close-trailer">${icon("back")}<span>Close</span></button>
    <iframe class="trailer-frame" src="${escapeHtml(src)}" allow="autoplay; encrypted-media; fullscreen"
            sandbox="allow-scripts allow-same-origin allow-presentation"
            allowfullscreen referrerpolicy="strict-origin"></iframe>`;
}

function closeTrailer(): void {
  hostEl?.querySelector(".trailer-overlay")?.remove();
}

// ---- Playback wiring ---------------------------------------------------------------------------

/** Play the requested stream. Automatic playback can try ranked alternatives if it fails. */
async function playStream(stream: Stream, selection: "automatic" | "manual", fromBeginning = false): Promise<void> {
  const detail = state;
  const episode = detail?.openEpisode;
  const meta = detail?.meta;
  const live = detail?.type === "tv" || detail?.type === "channel";
  const groups = rankedFiltered();
  const saved = selection === "automatic" ? sourceForPlayback(groups).saved : undefined;
  const edition = saved?.preference ?? describeSource(groups, stream);
  const playback = getSettings();
  const fallbackOptions = globalThis.lantern ? {
    maxResolution: playback.preferredQuality,
    keepAddonOrder: playback.useAddonOrder,
  } : undefined;
  const fallbacks = selection === "automatic"
    ? playbackFallbacks(groups, fallbackOptions).filter((candidate) => !edition || sameSourceEdition(edition, candidate))
    : undefined;
  const saveSource = meta && !live ? capturePlaybackSource(meta.type, meta.id, episode?.id ?? meta.id) : undefined;
  const onSourcePlayback = saveSource ? (source: Stream) => {
    // A temporary failure must not replace a saved choice with a different release.
    if (saved && source !== stream) return;
    const preference = describeSource(groups, source);
    if (preference) saveSource({
      ...preference,
      edition: preference.edition ?? saved?.preference.edition,
      audio: preference.audio ?? saved?.preference.audio,
    }, selection === "manual");
  } : undefined;
  const next = episode ? nextEpisode(episode) : null;
  const onNextEpisode = next ? () => {
    if (state === detail && detail?.openEpisode === episode) void openEpisode(next.id, true);
  } : undefined;
  const title = playbackTitle(detail);
  if (globalThis.lantern ? !!stream.url && /^https?:\/\//i.test(stream.url) : isDesktop() && isTorrent(stream)) {
    // One player at a time: the native session takes over the host from a running in-page player.
    if (isPlayerOpen()) closePlayer();
    const subtitleAddons = addons;
    const runtimeMinutes = Number(/^(\d+)\s*min/i.exec(meta?.runtime ?? "")?.[1] ?? 0);
    await playNative(stream, title, {
      fromBeginning,
      fallbacks: globalThis.lantern ? fallbacks : undefined,
      onSourcePlayback,
      media: {
        longForm: (detail?.type === "movie" || !!episode) && runtimeMinutes >= 5,
        live,
      },
      item: meta
        ? {
            id: meta.id,
            type: meta.type,
            name: meta.name,
            poster: meta.poster,
            resumeId: episode?.id ?? meta.id,
            episode: episode ? `S${episode.season ?? 0}E${episode.episode ?? 0} · ${episode.title || episode.name || `Episode ${episode.episode ?? 0}`}` : undefined,
          }
        : undefined,
      onNextEpisode,
      onClose: () => {
        if (state !== detail) return;
        if (detail?.guideSeat === "restart") detail.guideSeat = "0";
        render();
      },
      subtitles: globalThis.lantern && meta
        ? (source) => fetchSubtitles(subtitleAddons, meta.type, episode?.id ?? meta.id,
          globalThis.lantern?.platform === "android" ? source : undefined, getSettings().subtitleLang)
        : undefined,
    });
    return;
  }
  if (!stream.url || !/^https?:\/\//i.test(stream.url)) return;
  // One player at a time: an in-page source revokes an active or pending native request (synchronously, so play()
  // below still starts inside the click's user-activation window).
  if (nativePlaybackOwned()) releaseNative();

  const browserSources = [stream, ...(fallbacks ?? []).filter((candidate) => candidate.url !== stream.url)];
  const browserUrls = browserSources.map((candidate) => candidate.url).filter((url): url is string => !!url && /^https?:\/\//i.test(url));

  // Start playback SYNCHRONOUSLY inside the click's user-activation window: any `await` between the click and
  // play() (e.g. fetching skip segments) consumes the gesture, so the browser rejects unmuted autoplay and
  // the player falls back to a muted start - the "no sound" bug. So we launch play() with no pre-play await.
  const playing = play(stream.url, title, {
    item: meta
      ? {
          id: meta.id,
          type: meta.type,
          name: meta.name,
          poster: meta.poster,
          resumeId: episode?.id ?? meta.id,
        }
      : undefined,
    subtitles: meta ? fetchSubtitles(addons, meta.type, episode?.id ?? meta.id) : undefined,
    fallbacks: browserUrls,
    onSourcePlayback: onSourcePlayback && ((url) => {
      const source = browserSources.find((candidate) => candidate.url === url);
      if (source) onSourcePlayback(source);
    }),
    onNextEpisode,
  });

  // Skip segments are a playback nicety that only matters minutes in, so they're fetched OFF the gesture path
  // and fed into the live player once resolved. The session token guards against a stale fetch from a prior
  // title landing on the source now playing. Fail-soft: no segments simply means no Skip button.
  const token = currentPlayToken();
  if (meta) {
    void fetchSkipSegments(meta.id, episode?.season, episode?.episode)
      .then((segs) => setSkipSegments(token, segs))
      .catch(() => undefined);
  }

  await playing;
}

function playbackTitle(detail: DetailState | null): string {
  const name = detail?.meta?.name ?? "Lantern Player";
  const episode = detail?.openEpisode;
  return episode ? `${name} · S${episode.season ?? 0}E${episode.episode ?? 0}` : name;
}

async function playExternal(): Promise<boolean> {
  const detail = state;
  if (!detail || detail.externalPending || !globalThis.lantern?.playExternal) return true;
  const { saved, stream } = sourceForPlayback(rankedFiltered());
  if (!stream) return saved ? showSourcePicker() : true;
  const episodeId = detail.openEpisode?.id;
  const showNotice = (message: string) => {
    detail.externalNotice = { episodeId, message };
    const note = hostEl?.querySelector<HTMLElement>("[data-external-player-status]");
    if (note) note.textContent = message;
  };
  detail.externalPending = true;
  showNotice("");
  const result = await openInExternalPlayer(stream, playbackTitle(detail));
  detail.externalPending = false;
  if (state === detail && detail.openEpisode?.id === episodeId) showNotice(externalPlaybackMessage(result));
  return true;
}

/** The episode that follows `current` in play order (next episode this season, else first of the next
 *  season), or null when it's the last one. Drives the player's Next Episode button + binge auto-advance. */
function nextEpisode(current: Video): Video | null {
  const videos = state?.meta?.videos ?? [];
  const eps = videos.filter((v) => v.episode !== undefined || v.season !== undefined);
  // Drop season-0 specials from the binge chain so it never routes a special ahead of the real premiere
  // (season 0 would otherwise sort first), matching the "skip specials" order used elsewhere. Keep them
  // only when the currently-open item is itself a special, so Next still works from within the specials run.
  const isSpecial = (current.season ?? 0) <= 0;
  const ordered = sortedVideos(isSpecial ? eps : eps.filter((v) => (v.season ?? 0) > 0));
  const i = ordered.findIndex((v) => v.id === current.id);
  return i >= 0 && i < ordered.length - 1 ? ordered[i + 1] : null;
}

async function playBest(fromBeginning = false): Promise<boolean> {
  if (!state) return true;
  if (state.streamsLoading) {
    if (isAndroidEpisode() && !state.watchWhenReady) {
      state.watchWhenReady = true;
      render();
    }
    return true;
  }
  const { saved, stream } = sourceForPlayback(rankedFiltered());
  if (!stream && saved) return showSourcePicker();
  if (stream) await playStream(stream, "automatic", fromBeginning);
  return true;
}

async function playVariant(node: HTMLElement): Promise<boolean> {
  if (!state) return true;
  const tier = node.dataset.tier;
  const index = Number(node.dataset.index);
  if (!tier || Number.isNaN(index)) return true;
  const variants = variantOptions(rankedFiltered(), tier);
  const stream = variants[index]?.stream;
  if (stream) await playStream(stream, "manual");
  return true;
}

async function playStreamRow(node: HTMLElement): Promise<boolean> {
  if (!state) return true;
  const base = node.dataset.base;
  const index = Number(node.dataset.index);
  if (Number.isNaN(index)) return true;
  const groups = rankedFiltered();
  const group = groups.find((g) => g.base === base);
  const stream = group?.streams[index];
  if (stream) await playStream(stream, "manual");
  return true;
}

async function playTrailer(): Promise<boolean> {
  if (!state?.meta) return true;
  // PRIMARY: the backend full trailer (progressive mp4 via trailer.vortx.tv), played in the web player -
  // the same /yt resolver path the native apps use, so web stays consistent. It is NOT HLS, so play() hands
  // it straight to the <video> element (no hls.js). No CW item / subtitles: a trailer must not record
  // Continue Watching progress or pull subtitle tracks.
  if (state.trailerUrl) {
    if (fireTv() && state.openEpisode) {
      const owner = state;
      await playNative({url: state.trailerUrl}, state.meta.name + " · Trailer", {
        onClose: () => { if (state === owner) render(); },
      });
      return true;
    }
    await play(state.trailerUrl, `${state.meta.name} · Trailer`);
    return true;
  }
  // FALLBACK: the YouTube iframe embed, when the backend has no trailer but the meta carries a YouTube id.
  const id = trailerYouTubeID(state.meta);
  if (id) openTrailer(id);
  return true;
}

function selectSeason(node: HTMLElement): boolean {
  if (!state) return true;
  const raw = node.dataset.season;
  if (raw === undefined) return true;
  state.selectedSeason = Number(raw);
  render();
  return true;
}

async function openEpisode(videoId: string | undefined, playWhenReady = false): Promise<boolean> {
  const detail = state;
  if (!videoId || !detail?.meta) return true;
  const episode = detail.meta.videos?.find((v) => v.id === videoId);
  if (!episode) return true;
  if (detail.guideTimer !== undefined) clearTimeout(detail.guideTimer);
  detail.guideSeat = "0";
  detail.openEpisode = episode;
  detail.selectedSeason = episode.season ?? 0;
  detail.showAllSources = false;
  detail.sourceFilter = null;
  detail.pickerOpen = false;
  detail.pickerTier = null;
  await loadStreams(detail.type, episode.id, playWhenReady);
  return true;
}

async function closeEpisode(): Promise<boolean> {
  if (!state) return true;
  const returnId = isAndroidEpisode() ? state.openEpisode?.id : undefined;
  streamReqToken++; // do not publish the closed episode's in-flight sources onto the series page
  state.openEpisode = null;
  state.groups = [];
  state.streamsLoading = false;
  state.watchWhenReady = false;
  state.sourcePage = 0;
  state.showAllSources = false;
  state.sourceFilter = null;
  state.pickerOpen = false;
  state.pickerTier = null;
  render();
  if (returnId) {
    const list = hostEl?.querySelector(".episodes");
    const row = list && Array.from(list.querySelectorAll<HTMLButtonElement>(".episode"))
      .find(row => row.dataset.videoId === returnId);
    if (document.documentElement.classList.contains("lantern-android-phone")) row?.scrollIntoView({ block: "center" });
    else row?.focus();
  }
  return true;
}
function fireTv(): boolean {
  return document.documentElement.classList.contains("lantern-android-tv");
}

function renderGuide(host: HTMLElement, meta: MetaItem, seasons: number[], current: Video): void {
  const owner = state!;
  const seat = owner.guideSeat ?? "0";
  const season = current.season ?? 0;
  const episodes = episodesForSeason(meta.videos!, season);
  const i = episodes.indexOf(current);
  const s = seasons.indexOf(season);
  const watched = localWatchedIds();
  const seen = (v: Video) => watched.has(localPlaybackIdentity(meta.type, v.id));
  const title = (v: Video) => escapeHtml(v.title || v.name || "Episode " + (v.episode ?? 0));
  const bg = httpUrl(meta.background) || httpUrl(current.thumbnail) || httpUrl(meta.poster);
  const groups = rankedFiltered();
  const source = sourceForPlayback(groups);
  const count = groups.reduce((sum,g) => sum + g.streams.length, 0);
  const panel = owner.showAllSources || owner.pickerOpen;
  const browsing = seat === "episodes" || seat === "seasons";
  const start = Math.max(0, Math.min(i - 2, episodes.length - 6));
  const first = Math.max(0, Math.min(s - 3, seasons.length - 8));
  const pos = cwPosition(current.id);
  const restart = pos > 0 && !!source.stream && !owner.streamsLoading;
  const watch = owner.watchWhenReady ? "Starting…" : pos ? "Resume " + formatTime(pos) : "Watch";
  const button = (id: string, action: string, text: string) =>
    `<button data-seat="${id}" data-action="${action}" ${id === "0" && owner.streamsLoading ? 'aria-busy="true"' : ""} ${action ? "" : "disabled"}>${text}</button>`;
  const credit = (category: string) => credits(meta, category === "cast" ? ["cast","actors","actor"] : ["writer","writers"])
    .slice(0,3).map(escapeHtml).join(", ");
  const facts = ["cast", "writer"].map(k => credit(k) ? `<p><b>${k}</b> ${credit(k)}</p>` : "").join("");
  const old = (document.activeElement as HTMLElement)?.dataset;
  const guide = document.createElement("div");
  guide.className = "fire-guide";
  if (panel || browsing || owner.watchWhenReady) guide.dataset.guideBack = "";
  if (panel) {
    guide.innerHTML = detailShell(bg, "", `<h2>S${season}E${current.episode ?? 0} · ${title(current)}</h2>
      ${heroActions(groups, source, "")}${externalPlayerStatus()}${streamStatusNote(groups, source)}
      ${streamPanel(groups, source.saved ? source.stream : undefined)}`);
    guide.querySelector(".detail-page-back")?.setAttribute("data-action","guide-return");
  } else {
    guide.innerHTML = `<div class="fg-layout" style="background-image:linear-gradient(90deg,#000 20%,rgba(0,0,0,.65)),linear-gradient(transparent,#000),${bg ? escapeHtml(cssImageURL(bg)) : "none"}">
      <section><strong>SERIES　 /　 ${seasons.length} SEASON${seasons.length === 1 ? "" : "S"}</strong>
      <h1>${escapeHtml(meta.name)}</h1>${metaRow(meta)}
      <p class="fg-copy">${escapeHtml(meta.description || "")}</p>${facts}
      <article><h3>S${season}E${current.episode ?? 0}　${title(current)}</h3>
      <div class="fg-copy">${escapeHtml(current.overview || current.description || "")}</div></article>
      <div class="fg-buttons${restart ? " fg-restart" : ""}">
      ${button("0", !count && !owner.streamsLoading ? "refresh-sources" : "play-best", !count && !owner.streamsLoading ? "Retry sources" : watch)}
      ${restart ? button("restart","play-beginning","Play from beginning") : ""}
      ${button("1","toggle-library", inLibrary(meta.id) ? "Remove from Watchlist" : "Add to Watchlist")}
      ${button("2","choose-source",count ? "Sources (" + count + ")" : "Sources")}
      ${button("3",owner.trailerUrl ? "play-trailer" : "","Trailer")}
      ${button("4","guide-mark",seen(current) ? "Mark unwatched" : "Mark watched")}
      ${button("5",nextEpisode(current) ? "guide-next" : "", "Next Episode")}
      </div><small>${owner.streamsLoading ? "Finding sources…" : !count ? "No playable sources" : source.stream ? escapeHtml(watchLabel(source.stream)) : "Choose a source"}　 ·　↑ Episodes</small></section>
      <section><header><h2>${season ? "Season " + season : "Specials"}</h2>${i+1} / ${episodes.length} episodes</header>
      <div class="fg-seasons">${seasons.slice(first,first+8).map(n =>
        `<button data-season="${n}" ${season === n ? 'data-seat="seasons"' : ""}>S${n}</button>`).join("")}</div>
      <div class="fg-rows">${episodes.slice(start,start+6).map(v =>
        `<button data-ep="${escapeHtml(v.id)}" ${current === v ? 'data-seat="episodes"' : ""}><b>E${v.episode ?? 0}</b><span>${title(v)}
        <small>${escapeHtml(v.released?.slice(0,10) || "")} ${v.imdbRating ? " · ★ " + escapeHtml(String(v.imdbRating)) : ""}${seen(v) ? " · ✓ Watched" : ""}</small></span></button>`).join("")}</div>
      <small>${seat === "seasons" ? "← → Change season　 ↓ Episodes" : "← Controls　 ↑ ↓ Episodes　 → Seasons"}</small></section></div>`;
  }
  // Above the TV brand and tab bars, below the native player.
  host.style.zIndex = panel ? "" : "17";
  host.innerHTML = "";
  host.appendChild(guide);
  const focus = (id: string) => {
    const target = guide.querySelector<HTMLButtonElement>(`[data-seat="${id}"]:not(:disabled)`);
    if (!target) return;
    owner.guideSeat = id;
    if (panel || id === "episodes" || id === "seasons" || owner.watchWhenReady) guide.dataset.guideBack = "";
    else delete guide.dataset.guideBack;
    target.focus({preventScroll:true});
  };
  if (!isPlayerOpen() && host.classList.contains("active")) {
    if (!panel) { host.scrollTop = 0; focus(seat); }
    else {
      const actions = Array.from(guide.querySelectorAll<HTMLButtonElement>("button:not(:disabled)"));
      (actions.find(b => b.dataset.action === old?.action && b.dataset.index === old?.index && b.dataset.base === old?.base)
        ?? guide.querySelector<HTMLButtonElement>('[data-action="play-stream"]') ?? actions[0])?.focus();
    }
  }

  // Invalidate immediately, even when delaying network work during held D-pad input.
  function preview(video: Video | undefined, id: string) {
    if (!video || video === current) return;
    window.clearTimeout(owner.guideTimer);
    const token = ++streamReqToken;
    owner.openEpisode = video;
    owner.selectedSeason = video.season ?? 0;
    owner.guideSeat = id;
    owner.sourceFilter = owner.pickerTier = null;
    owner.groups = [];
    owner.streamsLoading = true;
    owner.watchWhenReady = false;
    owner.guideTimer = window.setTimeout(() => {
      if (state === owner && token === streamReqToken) void loadStreams(owner.type, video.id, owner.watchWhenReady);
    }, 240);
    render();
  }
  guide.onclick = event => {
    const hit = (event.target as Element).closest("button")?.dataset;
    if (hit?.ep) { preview(episodes.find(v => v.id === hit.ep),"0"); if (hit.ep === current.id) focus("0"); }
    if (hit?.season) preview(episodesForSeason(meta.videos!,Number(hit.season))[0],"seasons");
  };
  guide.addEventListener("guide-key", event => {
    const key = (event as CustomEvent<KeyboardEvent>).detail;
    const id = owner.guideSeat ?? "0";
    const back = !key.key.startsWith("Arrow") && key.key !== "Enter";
    if (panel && !back) return;
    if (back && !guide.hasAttribute("data-guide-back")) return;
    event.preventDefault();
    if (back) {
      owner.guideSeat = panel ? "2" : "0";
      owner.showAllSources = owner.pickerOpen = owner.watchWhenReady = false;
      render();
      return;
    }
    if (owner.watchWhenReady && key.key !== "Enter") {
      owner.watchWhenReady = false;
      const watch = guide.querySelector('[data-seat="0"]');
      if (watch) watch.textContent = "Watch";
    }
    const left = key.key === "ArrowLeft", right = key.key === "ArrowRight";
    const up = key.key === "ArrowUp", down = key.key === "ArrowDown";
    if (key.key === "Enter" && key.repeat) return;
    if (id === "seasons") {
      if (down || key.key === "Enter") focus("episodes");
      else if (left || right) {
        const n = seasons[s + (left ? -1 : 1)];
        if (n !== undefined) preview(episodesForSeason(meta.videos!,n)[0],"seasons");
      }
    } else if (id === "episodes") {
      if (right || (up && !i)) focus("seasons");
      else if (up || down) preview(episodes[i + (up ? -1 : 1)],id);
      else focus("0");
    } else {
      const n = Number(id);
      if (key.key === "Enter") guide.querySelector<HTMLButtonElement>(`[data-seat="${id}"]`)?.click();
      else if (id === "restart") focus(up ? "episodes" : down ? "4" : left ? "0" : "1");
      else if (restart && ((id === "0" && right) || (id === "1" && left))) focus("restart");
      else if ((up && n < 3) || (right && n % 3 === 2)) focus("episodes");
      else if (left || right) {
        for (let j=n+(left?-1:1); Math.floor(j/3) === Math.floor(n/3); j+=left?-1:1) {
          focus(String(j));
          if (owner.guideSeat !== id) return;
        }
        if (right) focus("episodes");
      } else if (up || down) focus(String(n + (up ? -3 : 3)));
    }
  });
}
