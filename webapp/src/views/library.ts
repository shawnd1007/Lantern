import { watchNextPage } from "../lib/tvPaging";
import { browserLibraryItems, continueWatching, hasNativeAccountProjection, libraryViewKey, localPlaybackHistory, nativeLibraryItems, nativeWatchlistItems } from "../lib/store";
import { escapeHtml as esc, httpUrl } from "../lib/dom";
import { hashFor } from "../lib/router";
import { icon } from "../lib/icons";
import type { MetaItem } from "../lib/types";

type Tile = MetaItem & { resumeId?: string; position?: number; duration?: number; episode?: string; watched?: boolean; playedAt?: number };
type Section = { key: string; name: string; glyph: string; empty: string; items: Tile[]; remove?: "cw" | "lib" | "watchlist" };
const PAGE_SIZE = 36;
const fresh = () => ({ collection: "", types: {} as Record<string, string>, alphabetical: false, manage: false, limit: PAGE_SIZE });
let view = fresh(), profile = "";

let openingWatchlist = false;
export function openWatchlistOnLaunch(): void {
  openingWatchlist = true;
}

// Ordering applies to the entire Library. Each collection remembers its own title type.
// Page limits, the initial collection and removal mode are deliberately session-only.
function loadView(key: string, sections: Section[]) {
  const next = fresh();
  try {
    const saved = JSON.parse(localStorage.getItem(key) ?? "null");
    next.alphabetical = saved?.alphabetical === true;
    for (const { key } of sections) {
      const type = saved?.types?.[key];
      if (type === "movie" || type === "series") next.types[key] = type;
    }
  } catch { /* Unavailable or corrupt preferences must not block Library access. */ }
  return next;
}

function collections(): Section[] {
  const account = hasNativeAccountProjection(), app = !!globalThis.lantern;
  const valid = (rows: MetaItem[]): MetaItem[] => rows
    .filter(row => row && typeof row.id === "string" && row.id && typeof row.type === "string" && row.type)
    .map(row => ({ id: row.id, type: row.type, name: typeof row.name === "string" && row.name.trim() ? row.name : row.id,
      poster: typeof row.poster === "string" ? httpUrl(row.poster) : undefined,
      released: typeof row.released === "string" ? row.released : undefined, releaseInfo: typeof row.releaseInfo === "string" ? row.releaseInfo : undefined }));
  const saved = valid(browserLibraryItems()), history = localPlaybackHistory();
  const watching: Tile[] = continueWatching().map(row => ({ id: row.id, type: row.type, name: typeof row.name === "string" ? row.name : row.id,
    poster: typeof row.poster === "string" ? httpUrl(row.poster) : undefined, resumeId: row.resumeId, position: row.position, duration: row.duration }));
  const sections: Section[] = [
    { key: "watching", name: "Continue Watching", glyph: "play", items: watching, remove: "cw", empty: "Start a movie or episode. When you pause, you can pick it up here." },
    { key: "watchlist", name: account ? "Account Watchlist" : "Watchlist", glyph: "bookmark", items: account ? valid(nativeWatchlistItems()) : saved, remove: account ? "watchlist" : "lib",
      empty: account ? "Add a title to your Account Watchlist from its detail page." : "Open a movie or series and save it to your Watchlist to find it here." },
  ];
  if (account) sections.push(
    { key: "account-library", name: "Account Library", glyph: "library", items: valid(nativeLibraryItems()), empty: "Titles in this profile’s VortX library appear here." },
    { key: "local-saves", name: app ? "On-device Watchlist" : "Saved in this browser", glyph: "bookmarkFill", items: saved, remove: "lib", empty: "Save a title on this device to keep it here." },
  );
  if (app || history.length) sections.push({ key: "history", name: "Playback History", glyph: "rewind", items: history, empty: "Movies and episodes you play on this device appear here." });

  // History stores episode labels, but may have no artwork. Match only records from this profile.
  const byEpisode = new Map(history.map(row => [JSON.stringify([row.type, row.resumeId]), row.episode]));
  const posters = new Map<string, string>();
  for (const section of sections) for (const row of section.items) {
    const art = typeof row.poster === "string" ? httpUrl(row.poster) : "";
    if (art) posters.set(JSON.stringify([row.type, row.id]), art);
  }
  for (const section of sections) if (section.key === "watching" || section.key === "history") {
    section.items = section.items.map(row => ({ ...row, poster: (typeof row.poster === "string" && httpUrl(row.poster)) || posters.get(JSON.stringify([row.type, row.id])),
      episode: row.episode || byEpisode.get(JSON.stringify([row.type, row.resumeId])) }));
  }
  return sections;
}

const typeName = (t: string) => t === "movie" ? "Movie" : t === "series" ? "Series" : t;
const date = new Intl.DateTimeFormat(undefined, { month: "short", day: "numeric", year: "numeric" });

function tile(row: Tile, section: Section, index: number): string {
  const name = row.name || row.id, title = esc(name), media = typeName(row.type);
  const ep = row.resumeId && row.resumeId !== row.id && row.resumeId.match(/:(\d+):(\d+)$/);
  const episode = row.episode || (ep ? `S${ep[1]} · E${ep[2]}` : "");
  const progress = Number.isFinite(row.position) && row.duration && row.duration > 0
    ? Math.min(100, Math.max(0, Math.round(100 * row.position! / row.duration))) : undefined;
  const year = String(row.released || row.releaseInfo || "").match(/^\d{4}/)?.[0];
  const meta = [episode || media, row.playedAt ? date.format(row.playedAt) : episode ? "" : year].filter(Boolean).join(" · ");
  const historyDate = row.playedAt && document.documentElement.classList?.contains("lantern-android-tv")
    ? date.format(row.playedAt) : "";
  const art = typeof row.poster === "string" ? httpUrl(row.poster) : "";
  const words = name.trim().split(/\s+/), initials = (words[0]?.charAt(0) || "") + (words.length > 1 ? words[words.length - 1].charAt(0) : "");
  let tint = 0;
  for (let i = 0; i < row.id.length; i++) tint = (tint * 31 + row.id.charCodeAt(i)) >>> 0;
  const removing = view.manage && section.remove;
  const badge = removing ? "Remove" : row.watched ? "Watched" : progress !== undefined ? `${progress}%` : "";
  const badgeIcon = removing ? "bookmark" : row.watched ? "check" : "play";
  const content = `<span class="library-cover library-tint-${tint % 5}"><span class="library-monogram" aria-hidden="true">${esc(initials.toLocaleUpperCase())}</span>
    ${art ? `<img loading="lazy" alt="" referrerpolicy="no-referrer" src="${esc(art)}">` : ""}
    ${badge ? `<span class="library-badge">${icon(badgeIcon)}${badge}</span>` : ""}
    ${progress !== undefined ? `<span class="library-progress" aria-hidden="true"><i style="width:${progress}%"></i></span>` : ""}</span>
    <span class="library-caption"><strong>${title}</strong><small${historyDate ? ` title="${esc(meta)}"` : ""}>${esc(historyDate || meta)}</small></span>`;
  const key = `library-${section.key}-${removing ? "remove" : "open"}-${row.type}-${row.resumeId || row.id}`;
  const attrs = `class="library-card" data-tv-key="${esc(key)}"${section.remove ? ` data-kind="${section.remove}"` : ""}`;
  const href = hashFor({ name: "detail", type: row.type, id: row.id, videoId: row.resumeId !== row.id ? row.resumeId : undefined });
  return `<li class="library-tile">${removing
    ? `<button type="button" ${attrs} data-action="remove-saved" data-library-index="${index}" data-id="${esc(row.id)}" data-type="${esc(row.type)}" aria-label="Remove ${title} from ${esc(section.name)}">${content}</button>`
    : `<a ${attrs} href="${esc(href)}" title="${title}">${content}</a>`}</li>`;
}

function focusKey(host: HTMLElement, key?: string) {
  if (!key) return;
  const target = Array.from(host.querySelectorAll<HTMLElement>("[data-tv-key]")).find(el => el.dataset.tvKey === key);
  target?.focus({ preventScroll: true });
}

export function renderLibrary(host: HTMLElement): void {
  const sections = collections();
  const scope = libraryViewKey();
  if (profile !== scope) { view = loadView(scope, sections); profile = scope; }
  if (openingWatchlist) {
    view.collection = "watchlist";
    openingWatchlist = false;
  }
  const section = sections.find(s => s.key === view.collection)
    || ((!globalThis.lantern && hasNativeAccountProjection()) ? sections[1] : sections.find(s => s.items.length))
    || sections[1];
  view.collection = section.key;
  if (!section.items.length) view.manage = false;
  const selectedType = view.types[section.key] ?? "all";
  const rows = section.items.filter(item => selectedType === "all" || item.type === selectedType);
  if (view.alphabetical) rows.sort((a, b) => (a.name || a.id).localeCompare(b.name || b.id));
  const visible = rows.slice(0, view.limit);
  const previous = host.contains?.(document.activeElement) ? (document.activeElement as HTMLElement)?.dataset.tvKey : undefined;
  const choice = (attr: string, value: string, label: string, selected: boolean, cls: string) =>
    `<button type="button" class="${cls}" data-library-${attr}="${value}" data-tv-key="library-${attr}-${value}" aria-pressed="${selected}">${label}</button>`;

  host.innerHTML = `<div class="library-page">
    <header class="library-mast"><span class="library-eyebrow"><i aria-hidden="true"></i>Personal collection</span>
      <h1>Your Library</h1><p>Pick up where you left off or find what to watch next.</p></header>
    <div class="library-collections" role="group" aria-label="Library collections">${sections.map(s =>
      choice("collection", s.key, `${icon(s.glyph)}<span>${esc(s.name)}</span><b>${s.items.length}</b>`, s === section, "library-collection")).join("")}</div>
    <section class="library-shelf" aria-labelledby="library-section-title">
      <div class="library-heading"><div><h2 id="library-section-title">${esc(section.name)}</h2>
        <p aria-live="polite">${(rows.length === section.items.length ? String(rows.length) : `${rows.length} of ${section.items.length}`) + (section.key === "history" ? (section.items.length === 1 ? " entry" : " entries") : (section.items.length === 1 ? " title" : " titles")) + (view.manage ? " · Choose a title to remove." : "")}</p></div>
      ${section.items.length ? `<div class="library-tools">
        ${choice("sort", "order", view.alphabetical ? "Sort: A–Z" : "Sort: Recent", view.alphabetical, "library-tool")}
        ${section.remove ? choice("manage", "toggle", view.manage ? "Done" : "Manage", view.manage, "library-tool") : ""}</div>` : ""}</div>
      ${section.items.length ? `<div class="library-filters" role="group" aria-label="Title type">${[["all", "All"], ["movie", "Movies"], ["series", "Series"]].map(([type, text]) =>
        choice("type", type, text, type === selectedType, "library-filter")).join("")}</div>` : ""}
      ${visible.length ? `<ul class="library-grid" id="library-grid" aria-labelledby="library-section-title">${visible.map((row, index) => tile(row, section, index)).join("")}</ul>` :
        `<div class="library-empty">${icon(section.glyph)}<div><h3>${section.items.length ? `No ${selectedType === "series" ? "series" : "movies"} here yet` : `Nothing here yet`}</h3><p>${section.items.length ? "Choose All to see the rest of this collection." : esc(section.empty)}</p></div></div>`}
      ${visible.length < rows.length ? `<button type="button" class="library-more" data-library-more data-tv-key="library-more">Show more <span>(${rows.length - visible.length} remaining)</span></button>` : ""}
    </section></div>`;
  const page = host.querySelector?.<HTMLElement>(".library-page");
  if (!page) return;
  const more = page.querySelector?.<HTMLElement>("[data-library-more]");
  const grid = page.querySelector?.<HTMLElement>("#library-grid");
  if (grid && document.documentElement.classList?.contains("lantern-android-tv")) {
    // These titles are already local. A held Down key can outrun IntersectionObserver,
    // so append synchronously as focus approaches the last rendered row.
    const appendNearEnd = () => {
      if (!grid.isConnected || view.limit >= rows.length || grid.scrollTop + 1.6 * grid.clientHeight < grid.scrollHeight) return;
      const start = view.limit;
      view.limit += PAGE_SIZE;
      grid.insertAdjacentHTML("beforeend", rows.slice(start, view.limit)
        .map((row, index) => tile(row, section, start + index)).join(""));
    };
    more?.remove();
    grid.addEventListener("scroll", appendNearEnd, { passive: true });
    // Keep long, ellipsized names readable without changing the height of a row.
    const current = document.createElement("span");
    current.className = "library-current";
    page.querySelector(".library-heading p")?.before(current);
    grid.addEventListener("focusin", event => {
      const card = event.target as HTMLElement;
      const name = card.querySelector("strong")?.textContent ?? "";
      const detail = card.querySelector("small")?.title;
      current.textContent = (view.manage ? "Remove · " : "") + name + (detail ? " · " + detail : "");
      // Older Fire TV WebViews ignore scroll-margin. Leave room for the entire focus ring.
      const viewport = grid.getBoundingClientRect(), rect = card.getBoundingClientRect();
      const inset = parseFloat(getComputedStyle(grid).paddingTop);
      const above = rect.top - viewport.top - inset;
      const below = rect.bottom - viewport.bottom + inset;
      if (above < -1) grid.scrollTop += above;
      else if (below > 1) grid.scrollTop += below;
      appendNearEnd();
    });
    grid.addEventListener("focusout", () => { current.textContent = ""; });
  } else if (more && grid) {
    // Phone scrolling uses the page viewport. Keep Show more as a fallback.
    const append = () => {
      const start = view.limit;
      view.limit += PAGE_SIZE;
      grid.insertAdjacentHTML("beforeend", rows.slice(start, view.limit)
        .map((row, index) => tile(row, section, start + index)).join(""));
      if (view.limit < rows.length) watchNextPage(grid.lastElementChild as HTMLElement, append);
    };
    if (watchNextPage(grid.lastElementChild as HTMLElement, append)) more.remove();
  }
  page.addEventListener("error", event => { if (event.target instanceof HTMLImageElement) event.target.hidden = true; }, true);
  page.onclick = event => {
    if (!(event.target instanceof Element)) return;
    const control = event.target.closest<HTMLButtonElement>("button");
    if (!control || control.dataset.action) return;
    const d = control.dataset;
    if (scope !== profile || scope !== libraryViewKey()) return;
    if (d.libraryCollection) {
      view.collection = d.libraryCollection;
      view.manage = false;
      view.limit = PAGE_SIZE;
    } else if (d.libraryType || d.librarySort) {
      if (d.libraryType) view.types[section.key] = d.libraryType;
      else view.alphabetical = !view.alphabetical;
      view.limit = PAGE_SIZE;
      try {
        localStorage.setItem(scope, JSON.stringify({ alphabetical: view.alphabetical, types: view.types }));
      } catch { /* Keep the live selection if the device cannot save it. */ }
    } else if (d.libraryManage) view.manage = !view.manage;
    else if (d.libraryMore !== undefined) {
      view.limit += PAGE_SIZE;
      renderLibrary(host);
      host.querySelectorAll<HTMLElement>(".library-card")[visible.length]?.focus();
      return;
    } else return;
    renderLibrary(host);
    focusKey(host, d.tvKey);
  };
  focusKey(host, previous);
}

/** A deletion can change counts, the current page, and which tile occupies the remote's focus. */
export function refreshLibraryAfterRemoval(host: HTMLElement, removed: HTMLElement): void {
  const index = Number(removed.dataset.libraryIndex) || 0;
  renderLibrary(host);
  const cards = host.querySelectorAll<HTMLElement>(".library-card");
  const next = cards[Math.min(index, cards.length - 1)] || host.querySelector<HTMLElement>('[data-library-type="all"], [data-library-collection][aria-pressed="true"]');
  next?.focus();
}
