import type { Addon, MetaItem } from "../lib/types";
import { catalogRefs, fetchCatalog, fetchTopPicks, type CatalogRef } from "../lib/addon";
import { escapeHtml, httpUrl, cssImageURL } from "../lib/dom";
import { hashFor } from "../lib/router";
import { icon } from "../lib/icons";
import { continueWatching, hiddenRailCount, isRailHidden, libraryItems, localPlaybackHistory, type CWEntry } from "../lib/store";
import { featuredServiceIds } from "../lib/streaming-catalogs";
import { createGenreFeed, isLiveType, mediaLabels, onDemandTypes, streamingCatalogServices } from "../lib/genre-catalogs";
import { servicePicker, wireServicePicker } from "../lib/streaming-picker";

// The Home board: one poster rail per loadable catalog across the installed add-ons (the same shape as
// desktop/src/main.ts renderBoard, but fetched directly from the add-on protocol instead of read from
// the engine's `board` model). Rails stream in as their fetches resolve so the page fills progressively.
// A route disposal or newer board load invalidates all callbacks owned by the previous surface.
let boardGeneration = 0;

let selectedService = featuredServiceIds[0];

function boardCatalogs(addons: Addon[]): CatalogRef[] {
  return catalogRefs(addons).filter((ref) => !globalThis.lantern || !isLiveType(ref.def.type));
}

function homeBrowse(): string {
  if (!globalThis.lantern) return "";
  return `<nav class="home-browse" aria-label="Browse">
    <a class="chip" href="${hashFor({ name: "catalog", type: "movie", fromHome: true })}">${icon("trailer")}Movies</a>
    <a class="chip" href="${hashFor({ name: "catalog", type: "series", fromHome: true })}">${icon("pip")}TV Shows</a>
    <a class="chip" href="${hashFor({ name: "catalog", myServices: true, fromHome: true })}">${icon("bookmark")}My Services</a>
    <a class="chip" href="#/live">${icon("live")}Live TV</a>
  </nav>`;
}

function newReleasesSection(): string {
  if (!globalThis.lantern) return "";
  const href = hashFor({ name: "catalog", sort: "newest", fromHome: true });
  return `<section class="rail-section" id="new-releases" aria-labelledby="new-releases-heading" hidden>
    <div class="rail-head catalog-rail-head"><h2 class="rail-title" id="new-releases-heading">New releases</h2>
      <a class="chip catalog-more" href="${href}" aria-label="See more new releases">See more</a>
    </div>
    <div class="rail" id="new-releases-body" role="list" aria-labelledby="new-releases-heading"></div>
  </section>`;
}

async function loadNewReleases(addons: Addon[], generation: number): Promise<void> {
  const section = document.getElementById("new-releases");
  const body = document.getElementById("new-releases-body");
  if (!section || !body) return;
  const feed = createGenreFeed(addons, { sort: "newest", releasedOnly: true });
  await feed.next();
  if (generation !== boardGeneration || !section.isConnected) return;
  const today = new Date();
  const currentYear = today.getFullYear();
  const latest = feed.items.filter((item) => {
    const year = Number(String(item.released ?? item.releaseInfo ?? "").match(/^\d{4}/)?.[0]);
    return year >= currentYear - 1 && year <= currentYear &&
      (!item.released || item.released <= today.toISOString().slice(0, 10));
  }).slice(0, 18);
  if (!latest.length) return;
  body.innerHTML = latest.map(exactTitlePosterCard).join("");
  section.hidden = false;
}

function streamingServicesSection(addons: Addon[]): string {
  if (!globalThis.lantern) return "";
  const services = streamingCatalogServices(addons);
  const title = '<a href="#/services/movie">Streaming Services</a>';
  return `<section class="rail-section" id="streaming-services" aria-labelledby="streaming-services-heading">
    <h2 class="rail-title" id="streaming-services-heading">${title}</h2>
    ${servicePicker(services, "Streaming services")}
    <div data-service-catalogs aria-busy="false"></div>
  </section>`;
}

function loadStreamingServices(addons: Addon[], generation: number): void {
  const section = document.getElementById("streaming-services");
  const body = section?.querySelector<HTMLElement>("[data-service-catalogs]");
  if (!section || !body) return;
  const services = streamingCatalogServices(addons);
  let request = 0;

  async function select(id: string): Promise<void> {
    const service = services.find((item) => item.id === id);
    if (!service || !body) return;
    selectedService = id;
    const token = ++request;
    body.setAttribute("aria-busy", "true");
    const tv = document.documentElement.classList.contains("lantern-android-tv");
    const types = onDemandTypes.filter((type) => service.catalogs.some((ref) => ref.def.type === type));
    body.innerHTML = types.map((type) => {
      const label = escapeHtml(service.name + " " + mediaLabels[type]);
      const href = escapeHtml(hashFor({ name: "catalog", service: id, type, fromHome: true }));
      return `<div class="streaming-catalog-section">
        <div class="rail-head catalog-rail-head"><h3>${tv ? label : `<a href="${href}">${label}</a>`}</h3>
          <a class="chip catalog-more" href="${href}" data-tv-key="service-${escapeHtml(id)}-${type}" aria-label="See more ${label}">See more</a>
        </div>
        <div class="rail" data-service-row="${type}" role="list" aria-label="${label}">${railSkeleton()}</div>
      </div>`;
    }).join("");
    function current() {
      return generation === boardGeneration && token === request && section?.isConnected;
    }
    await Promise.all(types.map(async (type) => {
      const feed = createGenreFeed(addons, { service, type });
      await feed.next();
      if (!current()) return;
      const row = body.querySelector<HTMLElement>(`[data-service-row="${type}"]`);
      if (!row) return;
      row.innerHTML = feed.items.length
        ? feed.items.slice(0, 20).map(catalogPosterCard).join("")
        : `<p class="muted genre-preview-empty">Open this catalog to browse titles.</p>`;
    }));
    if (current()) body.setAttribute("aria-busy", "false");
  }

  wireServicePicker(section, services.some((service) => service.id === selectedService) ? selectedService : featuredServiceIds[0],
    (id) => void select(id));
}

/** Stable identity for a catalog rail (type:id:addon), used to remember which rails the user hid. */
function railKey(ref: CatalogRef): string {
  return `${ref.def.type}:${ref.def.id}:${ref.addon.manifest.id ?? ""}`;
}

/** Render the static Home shell; rails are filled in by loadBoard as catalogs resolve. */
export function renderBoardShell(host: HTMLElement, addons: Addon[]): void {
  const refs = boardCatalogs(addons);
  if (!refs.length) {
    const services = streamingServicesSection(addons);
    host.innerHTML = (services ? `<div class="board">${homeBrowse()}${newReleasesSection()}${services}</div>` : "") + emptyBoard();
    return;
  }
  // Skip hidden rails, but keep the ORIGINAL index so loadBoard's rail-body-${i} lookups stay aligned
  // (a hidden rail simply has no body element, so loadBoard skips it).
  const rails = refs
    .map((ref, i) => {
      if (isRailHidden(railKey(ref))) return "";
      const title = escapeHtml(railTitle(ref));
      return `
      <section class="rail-section" aria-labelledby="rail-${i}">
        <div class="rail-head">
          <h2 class="rail-title" id="rail-${i}">${title}</h2>
          <button class="rail-hide" data-action="hide-rail" data-rail-key="${escapeHtml(railKey(ref))}" title="Hide this row" aria-label="Hide ${title}">×</button>
        </div>
        <div class="rail" id="rail-body-${i}" role="list">${railSkeleton()}</div>
      </section>`;
    })
    .join("");
  const hidden = hiddenRailCount();
  const tools = `<div class="board-tools"><button id="rail-unhide" class="board-unhide" data-action="show-hidden"${hidden ? "" : " hidden"}>Show ${hidden} hidden row${hidden === 1 ? "" : "s"}</button></div>`;
  const services = streamingServicesSection(addons);
  const picks = topPicksPlaceholder();
  const discovery = globalThis.lantern ? newReleasesSection() + picks + services : services + picks;
  host.innerHTML = `<div class="board"><section class="featured" id="featured" aria-label="Featured" hidden></section>${homeBrowse()}${tools}${continueWatchingRail()}${discovery}${rails}</div>`;
}

/** The seed titles for Top Picks: recent watch history then library, de-duped by id (recency-first). */
function topPicksSeeds(): MetaItem[] {
  const seen = new Set<string>();
  const seeds: MetaItem[] = [];
  for (const e of [...continueWatching(), ...libraryItems()]) {
    if (seen.has(e.id)) continue;
    seen.add(e.id);
    seeds.push(e);
  }
  return seeds;
}

/** A hidden "Top Picks for You" placeholder, rendered only when the user has seeds (watch history /
 *  library). loadTopPicks fills + reveals it, or removes it if there are no recommendations. */
function topPicksPlaceholder(): string {
  const hasWatched = globalThis.lantern && localPlaybackHistory().some((item) => item.watched);
  if (!hasWatched && !topPicksSeeds().length) return "";
  return `
    <section class="rail-section" id="top-picks" aria-labelledby="rail-top-picks" hidden>
      <h2 class="rail-title" id="rail-top-picks">Top Picks for You</h2>
      <div class="rail" id="top-picks-body" role="list">${railSkeleton()}</div>
    </section>`;
}

/** Fill the Top Picks rail from genre-similar recommendations off the user's seeds; removes the section
 *  on cold start / no results. Fail-soft, async (does not block the catalog rails). */
async function loadTopPicks(addons: Addon[], generation: number): Promise<void> {
  const section = document.getElementById("top-picks");
  const body = document.getElementById("top-picks-body");
  if (!section || !body) return;
  const history = globalThis.lantern ? localPlaybackHistory() : [];
  const watched = history.find((item) => item.watched);
  const seeds = watched ? [watched] : topPicksSeeds();
  const exclude = new Set((watched ? history : seeds).map((s) => s.id));
  const picks = await fetchTopPicks(addons, seeds, exclude);
  if (generation !== boardGeneration || document.getElementById("top-picks") !== section
    || document.getElementById("top-picks-body") !== body) return;
  if (!picks.length) {
    section.remove();
    return;
  }
  if (watched) {
    const heading = section.querySelector("h2");
    if (heading) heading.textContent = "Because you watched " + watched.name;
  }
  body.innerHTML = picks.map((m) => posterCard(m)).join("");
  section.hidden = false;
}

/** A "Continue Watching" rail of in-progress titles, shown at the top of Home. Empty when nothing is
 *  in progress. Cards reuse posterCard and link to Detail (where re-playing resumes from the saved spot). */
export function continueWatchingRail(): string {
  const cw = continueWatching();
  if (!cw.length) return "";
  return `
    <section class="rail-section" aria-labelledby="rail-cw">
      <h2 class="rail-title" id="rail-cw">Continue Watching</h2>
      <div class="rail" role="list">${cw
        .map((item) =>
          removableCard(
            item,
            "cw",
            "Remove from Continue Watching",
            item.duration > 0 ? item.position / item.duration : undefined,
          ),
        )
        .join("")}</div>
    </section>`;
}

export function watchedBadge(): string {
  return `<span class="watched-badge">${icon("check")}<span>Watched</span></span>`;
}

/** Fetch each catalog and paint its rail; bad add-ons leave an empty rail rather than failing Home. */
export async function loadBoard(addons: Addon[]): Promise<void> {
  const generation = ++boardGeneration;
  const refs = boardCatalogs(addons);
  loadStreamingServices(addons, generation);
  void loadNewReleases(addons, generation);
  void loadTopPicks(addons, generation); // personalized rail; fills/removes itself, never blocks the catalog rails
  let heroSeeded = false;
  await Promise.all(
    refs.map(async (ref, i) => {
      const body = document.getElementById(`rail-body-${i}`);
      const metas = await fetchCatalog(ref);
      if (generation !== boardGeneration || !body || document.getElementById(`rail-body-${i}`) !== body) return;
      const section = body.closest(".rail-section");
      if (!metas.length) {
        section?.classList.add("rail-empty");
        body.innerHTML = "";
        return;
      }
      // Wrap posterCard so map's index isn't passed as the `progress` arg (which would draw a full
      // progress track under every poster but the first).
      body.innerHTML = metas.slice(0, 30).map((m) => posterCard(m)).join("");
      // Seed the featured hero from the first catalog that returns art-bearing items (usually the first
      // rail, Cinemeta's popular). Top items become the rotation pool, mirroring the Apple home hero.
      if (!heroSeeded) {
        const pool = metas.filter((m) => Boolean(httpUrl(m.background) || httpUrl(m.poster))).slice(0, 5);
        if (pool.length) {
          heroSeeded = true;
          mountFeatured(pool);
        }
      }
    }),
  );
}

// ---- Featured hero (the Home billboard) ----
// A faithful port of the Apple `FeaturedHeroView`: a full-bleed `background` still with the dual scrim,
// a logo-or-serif-title, the ★rating · year · runtime · genres meta row, a Play action, and a 3-line
// synopsis (max-width 760, like the app). It rotates through a small pool of top items with an ambient
// cross-fade, pausing on hover and when the tab is hidden; reduced-motion shows a single static item.

const HERO_ROTATE_MS = 6000; // matches FeaturedHeroModel's ~6s ambient rotation
const HERO_FADE_MS = 280; // cross-fade out before swapping art + overlay, then fade back in

let heroPool: MetaItem[] = [];
let heroIndex = 0;
let heroTimer: number | undefined;
let heroFadeTimer: number | undefined;
let heroGeneration = 0;

/** One featured item's billboard markup (art layer + scrim + bottom-left content block). */
function featuredHero(item: MetaItem): string {
  const name = escapeHtml(item.name ?? "");
  const bg = httpUrl(item.background) || httpUrl(item.poster);
  const logo = httpUrl(item.logo);
  const href = hashFor({ name: "detail", type: item.type, id: item.id });
  const title = logo
    ? `<img class="featured-logo" src="${escapeHtml(logo)}" alt="${name}" />`
    : `<h2 class="featured-title t-hero">${name}</h2>`;
  const synopsis = item.description
    ? `<p class="featured-synopsis">${escapeHtml(item.description)}</p>`
    : "";
  return `
    <div class="featured-bg" style="background-image:${escapeHtml(cssImageURL(bg))}"></div>
    <div class="featured-scrim" aria-hidden="true"></div>
    <div class="featured-content">
      ${title}
      ${featuredMeta(item)}
      <div class="featured-actions">
        <a class="btn-primary" href="${escapeHtml(href)}">${icon("play")}<span>Play</span></a>
      </div>
      ${synopsis}
    </div>`;
}

/** ★ imdb · year · runtime · genres(3) — same order + tokens as the app's hero meta row. */
function featuredMeta(item: MetaItem): string {
  const star = item.imdbRating
    ? `<span class="featured-rating">${icon("star")}${escapeHtml(item.imdbRating)}</span>`
    : "";
  const facts: string[] = [];
  if (item.releaseInfo) facts.push(escapeHtml(item.releaseInfo));
  if (item.runtime) facts.push(escapeHtml(item.runtime));
  const genres = (item.genres ?? []).slice(0, 3).join(" · ");
  if (genres) facts.push(escapeHtml(genres));
  if (!star && !facts.length) return "";
  const factSpan = facts.length ? `<span>${facts.join("  ·  ")}</span>` : "";
  return `<div class="featured-meta">${star}${factSpan}</div>`;
}

/** Paint the featured hero from a pool of top items and start the ambient rotation. Shared by Home +
 *  Discover (both render a `#featured` slot; only one is in the DOM at a time). */
export function mountFeatured(pool: MetaItem[]): void {
  stopHeroTimer();
  heroGeneration++;
  const host = document.getElementById("featured");
  if (!host || !pool.length) return;
  heroPool = pool;
  heroIndex = 0;
  host.hidden = false;
  host.innerHTML = featuredHero(pool[0]);
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  if (reduced || pool.length < 2) return;
  host.addEventListener("mouseenter", stopHeroTimer);
  host.addEventListener("mouseleave", startHeroTimer);
  startHeroTimer();
}

function startHeroTimer(): void {
  stopHeroTimer();
  const generation = heroGeneration;
  const host = document.getElementById("featured");
  heroTimer = window.setInterval(() => {
    if (generation !== heroGeneration) return;
    if (document.hidden || document.getElementById("detail-host")?.classList.contains("active")) return;
    if (!host || document.getElementById("featured") !== host || heroPool.length < 2) {
      disposeFeatured();
      return;
    }
    if (document.documentElement.classList.contains("lantern-android-tv") && host.contains(document.activeElement)) return;
    heroIndex = (heroIndex + 1) % heroPool.length;
    const item = heroPool[heroIndex];
    host.classList.add("is-swapping");
    heroFadeTimer = window.setTimeout(() => {
      if (generation !== heroGeneration || document.getElementById("featured") !== host) return;
      heroFadeTimer = undefined;
      if (!document.documentElement.classList.contains("lantern-android-tv") || !host.contains(document.activeElement)) {
        host.innerHTML = featuredHero(item);
      }
      host.classList.remove("is-swapping");
    }, HERO_FADE_MS);
  }, HERO_ROTATE_MS);
}

function stopHeroTimer(): void {
  if (heroTimer !== undefined) {
    window.clearInterval(heroTimer);
    heroTimer = undefined;
  }
  if (heroFadeTimer !== undefined) {
    window.clearTimeout(heroFadeTimer);
    heroFadeTimer = undefined;
  }
  document.getElementById("featured")?.classList.remove("is-swapping");
}

/** Stop the rotation and drop references. The router calls this before leaving Home so the interval
 *  never fires against a detached DOM. */
export function disposeFeatured(): void {
  boardGeneration++;
  heroGeneration++;
  stopHeroTimer();
  heroPool = [];
  heroIndex = 0;
}

/** A single poster card linking to the detail route (an anchor, so it is keyboard-focusable). When a
 *  `progress` fraction (0..1) is given, a thin watched-progress track is drawn under the art (used by
 *  the Continue Watching rail); omitted everywhere else, so other grids are unchanged. */
export function posterCard(item: MetaItem, progress?: number): string {
  return renderPosterCard(item, progress, false);
}

export function catalogPosterCard(item: MetaItem): string {
  return renderPosterCard(item, undefined, true);
}

export function exactTitlePosterCard(item: MetaItem): string {
  const label = item.type === "movie" ? "Movie" : item.type === "series" ? "Series" : undefined;
  return renderPosterCard(item, undefined, true, label);
}

function renderPosterCard(item: MetaItem, progress: number | undefined, showMetadata: boolean, mediaLabel?: string, videoId?: string): string {
  const name = escapeHtml(item.name ?? "");
  const art = httpUrl(item.poster);
  const href = hashFor({ name: "detail", type: item.type, id: item.id, videoId });
  const inner = art
    ? `<img class="poster-art" loading="lazy" referrerpolicy="no-referrer" src="${escapeHtml(art)}" alt="${name}" />`
    : `<div class="poster-art poster-art-empty" aria-hidden="true">${name.slice(0, 1)}</div>`;
  const bar =
    progress !== undefined && progress > 0
      ? `<span class="cw-progress" aria-hidden="true"><span style="width:${Math.min(100, Math.round(progress * 100))}%"></span></span>`
      : "";
  const year = showMetadata ? String(item.released ?? item.releaseInfo ?? "").match(/^\d{4}/)?.[0] : undefined;
  const rating = typeof item.imdbRating === "string" && /^\d{1,2}(?:\.\d{1,2})?$/.test(item.imdbRating) ? item.imdbRating : "";
  const details = [mediaLabel, year, rating ? "IMDb " + rating : ""].filter(Boolean).join(" · ");
  const episode = videoId ? localPlaybackHistory().find(row => row.resumeId === videoId && row.type === item.type)?.episode : "";
  const metadata = episode ? '<span class="resume-episode">' + escapeHtml(episode) + '</span>' : showMetadata && details ? `<span class="catalog-card-meta">${escapeHtml(details)}</span>` : "";
  return `
    <a class="poster" role="listitem" href="${escapeHtml(href)}" title="${name}">
      ${inner}${bar}
      <span class="poster-name">${name}</span>${metadata}
    </a>`;
}

/** A poster card wrapped with a remove (×) control, for the Continue Watching + Library rails. The button
 *  is a SIBLING of the card anchor (not nested) so clicking it removes rather than navigating. */
export function removableCard(item: MetaItem | CWEntry, kind: "cw" | "lib" | "watchlist", label: string, progress?: number): string {
  const videoId = kind === "cw" && "resumeId" in item && item.resumeId !== item.id ? item.resumeId : undefined;
  return `<div class="card-wrap">${renderPosterCard(item, progress, false, undefined, videoId)}<button class="card-remove" type="button" data-action="remove-saved" data-id="${escapeHtml(item.id)}" data-type="${escapeHtml(item.type ?? "")}" data-kind="${kind}" aria-label="${escapeHtml(label)}">×</button></div>`;
}

const RAIL_TYPE_LABEL: Record<string, string> = { movie: "Movies", series: "Series", channel: "Channels", tv: "TV" };

function railTitle(ref: CatalogRef): string {
  const base = ref.def.name?.trim() || ref.def.id?.trim() || "Catalog";
  // Qualify with the content type so Cinemeta's duplicate "Popular"/"Featured" movie + series catalogs
  // are distinguishable ("Popular Movies" vs "Popular Series") instead of two identical rail titles.
  const typeLabel = RAIL_TYPE_LABEL[ref.def.type] ?? "";
  if (!typeLabel) return base;
  const lc = base.toLowerCase();
  // Skip if the name already names the type (avoids "Top Movies Movies").
  if (lc.includes(ref.def.type.toLowerCase()) || lc.includes(typeLabel.toLowerCase())) return base;
  return `${base} ${typeLabel}`;
}

export function railSkeleton(count = 8): string {
  return Array.from({ length: count })
    .map(() => `<div class="poster poster-skeleton" aria-hidden="true"><div class="poster-art"></div></div>`)
    .join("");
}

function emptyBoard(): string {
  return `
    <div class="empty-state">
      <h2>No catalogs yet</h2>
      <p>Add a catalog or stream add-on to start browsing. Cinemeta should load by default - if you see
        this, the network blocked it. Check your connection and reload.</p>
    </div>`;
}
