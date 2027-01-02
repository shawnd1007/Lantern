import { hasExistingData } from "./lib/androidCompat";
import "./styles/app.css";
import "./styles/phone.css";
import "./styles/tv.css"; // 10-foot presentation; scoped under html.tv, inert unless the TV layer turns on
import "./lib/androidBridge";

import type { Addon } from "./lib/types";
import { loadInstalledAddons, isNewsAddon, reservedAddon } from "./lib/store";
import { actionOf, el } from "./lib/dom";
import { clearProgress, removeFromLibrary, hideRail, clearHiddenRails, hiddenRailCount, setAccountWatchlist, nativeWatchlistItems } from "./lib/store";
import { hashFor, navigate, onRouteChange, parseRoute, type Route } from "./lib/router";
import { needsGuidedSetup, prioritizeGuidedMetadata } from "./lib/guided-setup";
import { close as closePlayer, isPlayerOpen } from "./lib/player";
import { isDesktop, primeTorrentServer } from "./lib/desktop";
import { icon } from "./lib/icons";
import { initCardMenu } from "./lib/cardmenu";
import { continueWatchingRail, disposeFeatured, loadBoard, renderBoardShell } from "./views/board";
import {
  discoverTypes,
  loadDiscover,
  loadMoreDiscover,
  renderDiscoverShell,
  selectDiscoverCatalog,
} from "./views/discover";
import { renderSearchShell, restoreSearchFocus } from "./views/search";
import { enhanceTvSearchForm } from "./lib/tvCatalogPicker";
import { renderAddons, wireAddons } from "./views/addons";
import { renderGuidedSetup } from "./views/guided-setup";
import { launchWatchlist } from "./lib/startPage";
import { openWatchlistOnLaunch, renderLibrary, refreshLibraryAfterRemoval } from "./views/library";
import { loadLive, renderLive } from "./views/live";
import { disposeGenres, renderCatalog, renderGenres } from "./views/genres";
import { renderStreamingServices } from "./views/streaming-services";
import { isLiveType } from "./lib/genre-catalogs";
import { closeDetail, handleDetailClick, openDetail } from "./views/detail";
import { handleSettingsClick, renderSettings } from "./views/settings";
import { handleLoginClick, renderLogin, disposeLogin } from "./views/login";
import { renderApprove, handleApproveClick, disposeApprove } from "./views/approve";
import { applySettings } from "./lib/settings";
import { ensureValidSession, startAccountSync } from "./lib/account";
import { startSessionAuthority } from "./lib/vault";
import { initTvPlatform } from "./lib/tvnav";

// VortX web client entry point. Flow: load installed add-ons (Cinemeta + user stream add-ons) ->
// hash-routed surfaces (Home board, Discover grid, Search, Detail, Add-ons). Detail resolves streams
// straight from the add-on protocol and plays direct/debrid/HLS sources in an HTML5 <video> (hls.js
// for .m3u8). This is the browser-only counterpart to the native apps + the Tauri desktop shell - no
// engine, no streaming server, so it is direct/debrid/HLS-first by design (see README).

let addons: Addon[] = [];
let addonReloadGeneration = 0;
let newLanternProfile = false;
const orderedAddons = (list: Addon[]) => newLanternProfile ? prioritizeGuidedMetadata(list) : list;

const APP_SHELL = `
  <a class="skip-link" href="#main">Skip to content</a>
  <header class="brandbar">
    <a class="brand" href="#/" aria-label="Lantern Player home"><img class="brand-mark" src="/favicon.svg" alt="" />Lantern</a>
  </header>
  <main class="content" id="main"></main>
  <div class="overlay detail-overlay" id="detail-host"></div>
  <div class="overlay player-overlay hidden" id="player" aria-hidden="true"></div>
  <nav class="tabbar" aria-label="Primary">
    <a class="tab" data-nav="home" href="#/">${icon("home")}<span>Home</span></a>
    <a class="tab" data-nav="discover" href="#/discover/movie">${icon("discover")}<span>Discover</span></a>
    ${globalThis.lantern
      ? `<a class="tab" data-nav="genres" href="#/genres">${icon("genres")}<span>Genres</span></a>`
      : `<a class="tab" data-nav="live" href="#/live">${icon("live")}<span>Live</span></a>`}
    ${globalThis.lantern
      ? `<a class="tab" data-nav="services" aria-label="Streaming Services" href="#/services/movie">${icon("pip")}<span>${document.documentElement.classList.contains("lantern-android-phone") ? "Services" : "Streaming Services"}</span></a>` : ""}
    <a class="tab" data-nav="library" href="#/library">${icon("library")}<span>Library</span></a>
    <a class="tab" data-nav="search" href="#/search/">${icon("search")}<span>Search</span></a>
    <a class="tab" data-nav="addons" href="#/addons">${icon("addons")}<span>Add-ons</span></a>
    <a class="tab" data-nav="settings" href="#/settings">${icon("settings")}<span>Settings</span></a>
  </nav>`;

/** The main content host (everything except the Detail + Player overlays). */
function mainHost(): HTMLElement {
  return el("main") as HTMLElement;
}

/** Highlight the active top-nav link for the current route. */
function markActiveNav(route: Route): void {
  const active = route.name === "setup" ? "addons"
    : route.name === "catalog" ? (route.fromServices ? "services" : route.fromHome ? "home" : "genres") : route.name;
  document.querySelectorAll<HTMLElement>(".tab").forEach((link) => {
    const current = link.dataset.nav === active;
    link.classList.toggle("active", current);
    if (current) link.setAttribute("aria-current", "page");
    else link.removeAttribute("aria-current");
  });
}

/** Show or hide the Detail overlay (Detail is an overlay so it sits over the current surface). */
function setDetailVisible(visible: boolean): void {
  const host = el("detail-host");
  if (!host) return;
  host.classList.toggle("active", visible);
  if (!visible) {
    host.innerHTML = "";
    closeDetail();
  }
}

/** The browser tab / history / shared-link title for a route. Detail sets its own (the title name) once
 *  the meta loads, so it falls through to the bare brand here. */
function pageTitle(route: Route): string {
  switch (route.name) {
    case "discover":
      return "Discover · Lantern Player";
    case "genres":
      return "Genres · Lantern Player";
    case "services":
      return "Streaming Services · Lantern Player";
    case "search":
      return route.query ? `${route.query} · Search · Lantern Player` : "Search · Lantern Player";
    case "library":
      return "Library · Lantern Player";
    case "addons":
      return "Add-ons · Lantern Player";
    case "setup":
      return "Setup · Lantern Player";
    default:
      return "Lantern Player";
  }
}

/** Render a route. Async surfaces paint a shell synchronously, then stream content in. */
let lastSurface: Route["name"] = "home";
let previousRoute: Route["name"] = "home";
let browseHash: string | undefined;
let browseReturn: HTMLAnchorElement | null = null;
let libraryReturn: { key: string; scroll: number; gridScroll: number } | undefined;

function closeDetailPage(): void {
  if (history.length > 1 && (["genres", "catalog", "search", "library"].includes(lastSurface) ||
      document.documentElement.classList.contains("lantern-android-phone"))) history.back();
  else navigate({ name: "home" });
}

async function renderRoute(route: Route): Promise<void> {
  document.querySelectorAll<HTMLInputElement>("[data-quick-setup] .search-input").forEach(field => { field.value = ""; });
  const returningToLibrary = previousRoute === "detail" && route.name === "library";
  if (route.name !== "detail" && route.name !== "library") libraryReturn = undefined;
  const returningToSearch = previousRoute === "detail" && route.name === "search";
  const phone = document.documentElement.classList.contains("lantern-android-phone");
  const keepBoard = phone && (lastSurface === "home" || lastSurface === "discover") &&
    !!mainHost().querySelector("#featured");
  const returningToBrowse = previousRoute === "detail" && location.hash === browseHash
    && (route.name === "genres" || route.name === "catalog" || (keepBoard && route.name === lastSurface));
  const changingSurface = route.name !== lastSurface;
  previousRoute = route.name;
  if (route.name !== "detail") lastSurface = route.name;
  disposeLogin(); disposeApprove();
  // A route change (e.g. browser back/forward) while the player overlay is open means the user navigated
  // away from playback, so tear the player down: otherwise it stays on top of the new route, the video
  // keeps playing audio, and its global key handler keeps capturing keystrokes.
  if (isPlayerOpen()) closePlayer();

  markActiveNav(route);
  document.title = pageTitle(route);

  // Leaving Detail for any non-detail route tears the overlay down.
  if (route.name !== "detail") setDetailVisible(false);

  // Phone details overlay the current board. Keep loaded pages and rail positions until the board is replaced.
  if (!keepBoard || (route.name !== "detail" && !returningToBrowse)) disposeFeatured();
  if (returningToSearch && restoreSearchFocus(route.query, addons)) return;
  if (returningToBrowse) {
    if (route.name === "home") {
      const rail = mainHost().querySelector('[aria-labelledby="rail-cw"]');
      const offset = rail?.querySelector(".rail")?.scrollLeft ?? 0;
      const top = browseReturn?.getBoundingClientRect().top;
      rail?.remove();
      mainHost().querySelector("#featured")?.insertAdjacentHTML("afterend", continueWatchingRail());
      const updated = mainHost().querySelector('[aria-labelledby="rail-cw"] .rail');
      if (updated) updated.scrollLeft = offset;
      if (top !== undefined && browseReturn?.isConnected) window.scrollBy(0, browseReturn.getBoundingClientRect().top - top);
    }
    const title = mainHost().querySelector("h1")?.textContent;
    if (title) document.title = title + " · Lantern Player";
    if (browseReturn?.isConnected) browseReturn.focus({ preventScroll: true });
    browseReturn = null;
    return;
  }
  if (route.name !== "detail") {
    if (changingSurface && document.documentElement.classList.contains("lantern-android")) window.scrollTo(0, 0);
    disposeGenres();
    browseHash = undefined;
    browseReturn = null;
  }

  switch (route.name) {
    case "home": {
      if (phone) browseHash = location.hash;
      renderBoardShell(mainHost(), addons);
      await loadBoard(addons);
      return;
    }
    case "discover": {
      const types = discoverTypes(addons);
      const type = types.includes(route.type) ? route.type : (types[0] ?? "movie");
      if (phone) browseHash = location.hash;
      renderDiscoverShell(mainHost(), addons, type);
      await loadDiscover(addons, type);
      return;
    }
    case "search": {
      renderSearchShell(mainHost(), addons, route.query);
      enhanceTvSearchForm(mainHost());
      return;
    }
    case "addons": {
      const host = mainHost();
      renderAddons(host, addons, () => void reloadAddonsAndRender());
      wireAddons(host);
      return;
    }
    case "setup": {
      if (!globalThis.lantern?.guided) { navigate({ name: "addons" }); return; }
      renderGuidedSetup(mainHost(), addons, (addon) => {
        addons = orderedAddons([...addons.filter((entry) => entry.transportUrl !== addon.transportUrl), addon]);
      }, (ready) => {
        if (!ready.length) return;
        const news = isNewsAddon(ready[0].transportUrl);
        addons = orderedAddons([...addons.filter(entry => !reservedAddon(entry.transportUrl) ||
          isNewsAddon(entry.transportUrl) !== news), ...ready]);
      });
      return;
    }
    case "library": {
      const host = mainHost();
      renderLibrary(host);
      if (returningToLibrary && libraryReturn) {
        const { key, scroll, gridScroll } = libraryReturn;
        const tiles = Array.from(host.querySelectorAll<HTMLAnchorElement>("#library-grid a[data-tv-key]"));
        const target = tiles.find((tile) => tile.dataset.tvKey === key) ?? tiles[0];
        window.scrollTo(0, scroll);
        const grid = host.querySelector("#library-grid");
        if (grid) grid.scrollTop = gridScroll;
        target?.focus({ preventScroll: true });
      }
      return;
    }
    case "genres": {
      if (!globalThis.lantern) { navigate({ name: "home" }); return; }
      browseHash = location.hash;
      renderGenres(mainHost(), addons);
      return;
    }
    case "services": {
      if (!globalThis.lantern) { navigate({ name: "genres" }); return; }
      renderStreamingServices(mainHost(), addons, route.type);
      return;
    }
    case "catalog": {
      if (!globalThis.lantern) { navigate({ name: "home" }); return; }
      browseHash = location.hash;
      renderCatalog(mainHost(), addons, route);
      return;
    }
    case "live": {
      // Live TV: its own page (channels grid, or a clean empty state when no live add-on is installed).
      const host = mainHost();
      renderLive(host, addons);
      await loadLive(addons);
      return;
    }
    case "settings": {
      renderSettings(mainHost());
      return;
    }
    case "login": {
      if (globalThis.lantern) { navigate({ name: "settings" }); return; }
      renderLogin(mainHost());
      return;
    }
    case "approve": {
      if (globalThis.lantern) { navigate({ name: "settings" }); return; }
      renderApprove(mainHost());
      return;
    }
    case "detail": {
      if (globalThis.lantern && isLiveType(route.type)) { navigate({ name: "genres" }, { replace: true }); return; }
      const host = el("detail-host");
      if (!host) return;
      setDetailVisible(true);
      await openDetail(host, addons, route.type, route.id, route.videoId);
      return;
    }
  }
}

/** Reload the installed add-ons (after an install/remove) and re-render the current route. */
async function reloadAddonsAndRender(preservePlayback = false): Promise<void> {
  const generation = ++addonReloadGeneration;
  const loaded = await loadInstalledAddons();
  if (generation !== addonReloadGeneration) return;
  addons = orderedAddons(loaded);
  if (preservePlayback && isPlayerOpen()) return;
  await renderRoute(parseRoute());
}

/** Global click delegation: Detail overlay clicks, player close, Escape-like back affordances. */
function wireGlobalClicks(): void {
  document.body.addEventListener("click", (ev) => {
    // The player overlay owns its own close button.
    const tile = ev.target instanceof Element ? ev.target.closest<HTMLAnchorElement>("#library-grid a[data-tv-key]") : null;
    if (tile?.dataset.tvKey) libraryReturn = {
      key: tile.dataset.tvKey, scroll: window.scrollY, gridScroll: tile.closest("#library-grid")?.scrollTop ?? 0,
    };
    if (globalThis.lantern && ev.target instanceof Element) {
      const card = ev.target.closest<HTMLAnchorElement>("#main a.poster");
      if (card) browseReturn = card;
    }
    const hit = actionOf(ev.target);
    if (hit?.action === "detail-back") {
      closeDetailPage();
      return;
    }
    if (hit?.action === "close-player") {
      ev.preventDefault();
      closePlayer();
      return;
    }
    if (hit?.action === "remove-saved") {
      // The × on a Continue Watching / Library card: drop it from the store and yank the card from the DOM
      // (no full re-render, so the rest of the rail stays put).
      ev.preventDefault();
      const id = hit.node.dataset.id;
      if (id) {
        if (hit.node.dataset.kind === "watchlist") {
          const item = nativeWatchlistItems().find((row) => row.id === id && row.type === hit.node.dataset.type);
          if (!item || !setAccountWatchlist(item, false)) return;
        } else if (hit.node.dataset.kind === "cw") clearProgress(id);
        else removeFromLibrary(id);
        if (parseRoute().name === "library") refreshLibraryAfterRemoval(mainHost(), hit.node);
        else hit.node.closest(".card-wrap")?.remove();
      }
      return;
    }
    if (hit?.action === "hide-rail") {
      // The × on a Home rail header: hide that catalog row (persisted) and yank the section from the DOM,
      // then surface the "Show N hidden rows" control without a full re-render.
      ev.preventDefault();
      const key = hit.node.dataset.railKey;
      if (key) {
        hideRail(key);
        hit.node.closest(".rail-section")?.remove();
        const btn = document.getElementById("rail-unhide");
        if (btn) {
          const n = hiddenRailCount();
          btn.textContent = `Show ${n} hidden row${n === 1 ? "" : "s"}`;
          btn.hidden = n === 0;
        }
      }
      return;
    }
    if (hit?.action === "show-hidden") {
      // Restore every hidden rail and re-render Home.
      ev.preventDefault();
      clearHiddenRails();
      void renderRoute(parseRoute());
      return;
    }
    if (hit?.action === "discover-more") {
      // The Discover "Load more" control: append the selected catalog's next page.
      ev.preventDefault();
      void loadMoreDiscover();
      return;
    }
    if (hit?.action === "discover-catalog") {
      // A Discover catalog chip: switch the shown catalog (no route change).
      ev.preventDefault();
      const key = hit.node.dataset.key;
      if (key) void selectDiscoverCatalog(key);
      return;
    }
    if (hit?.action === "nav-home") {
      // Anchor already sets the hash; nothing extra needed, but stop the Detail handler eating it.
      return;
    }
    // Settings + Login are normal content routes (not overlays), so route their action clicks by route.
    if (parseRoute().name === "settings" && handleSettingsClick(ev.target)) {
      ev.preventDefault();
      return;
    }
    if (parseRoute().name === "login" && handleLoginClick(ev.target)) {
      ev.preventDefault();
      return;
    }
    if (parseRoute().name === "approve" && handleApproveClick(ev.target)) {
      ev.preventDefault();
      return;
    }
    // While the Detail overlay is active, route its action clicks to the Detail handler.
    if (el("detail-host")?.classList.contains("active")) {
      void handleDetailClick(ev.target);
    }
  });

  // Escape closes the player, then the detail overlay.
  document.addEventListener("keydown", (ev) => {
    if (ev.key !== "Escape") return;
    if (isPlayerOpen()) {
      closePlayer();
      return;
    }
    if (el("detail-host")?.classList.contains("active")) {
      const episodes = document.querySelector<HTMLButtonElement>('#detail-host [data-action="close-episode"]');
      if (episodes && document.documentElement.classList.contains("lantern-android-phone")) episodes.click();
      else closeDetailPage();
    }
  });
}

/** Dismiss the branded splash (in index.html, painted before any JS). Mirrors the website's
 *  Splash.astro: the CSS `splashOut` keyframe lifts it on its own (~2.25s), so JS only gates it to
 *  once per session and removes the node after the animation; reduced motion / a repeat load skip it. */
function dismissSplash(): void {
  const splash = document.getElementById("splash");
  if (!splash) return;
  const reduced = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  let seen = false;
  try { seen = !!sessionStorage.getItem("vx-splash"); } catch { /* the splash cannot block startup when storage is denied */ }
  if (reduced || seen) {
    splash.remove();
    return;
  }
  try { sessionStorage.setItem("vx-splash", "1"); } catch { /* optional once-per-tab hint */ }
  window.setTimeout(() => splash.remove(), 3000);
}

/** QR sign-in compatibility (#153). The tvOS/iOS joiner historically encoded the approval link as the real
 *  path /approve?c=..&k=.. (params in the query string), but this client is hash-routed, so that URL boots
 *  on the default Home route and the approve view never renders, so the signing-in device waits forever.
 *  If we booted on the /approve path with no hash route, fold the path + query into the #/approve?c=..&k=..
 *  hash the router understands. beta.7 encodes the hash form directly (pathname "/"), so this only rescues
 *  links already in the field and a hand-typed vortx.tv/approve visit. */
function normalizeApproveEntry(): void {
  if (!/\/approve\/?$/.test(location.pathname)) return; // not the legacy /approve path
  if (location.hash && location.hash !== "#" && location.hash !== "#/") return; // a hash route was given; leave it
  const query = location.search.replace(/^\?/, "");
  history.replaceState(null, "", location.pathname + (query ? `#/approve?${query}` : "#/approve"));
}

async function start(): Promise<void> {
  const returning = !!globalThis.lantern?.configureQuickSetup && hasExistingData;
  startSessionAuthority();
  const app = el("app");
  if (!app) return;
  normalizeApproveEntry(); // rescue the legacy /approve?c=..&k=.. path form into the hash route (#153)
  if (launchWatchlist(location.hash)) {
    openWatchlistOnLaunch();
    history.replaceState(null, "", hashFor({ name: "library" }));
  }
  applySettings(); // theme + text size live before first paint (overrides the default :root tokens)
  dismissSplash();
  app.innerHTML = APP_SHELL;
  initCardMenu(); // Let an open poster menu consume Back before the detail page.
  wireGlobalClicks();
  window.addEventListener("pagehide", () => {
    document.querySelectorAll<HTMLInputElement>("[data-quick-setup] .search-input").forEach(field => { field.value = ""; });
  });
  initTvPlatform(); // Remote input on Android TV, webOS and Tizen.

  // Install receiving listeners before the first async load so a fast account GET cannot be missed.
  window.addEventListener("vortx:addons-changed", () => void reloadAddonsAndRender(true));
  window.addEventListener("vortx:watchlist-changed", () => { if (parseRoute().name === "library") renderLibrary(mainHost()); });
  window.addEventListener("vortx:profile-changed", (event) => {
    if (event instanceof CustomEvent && event.detail?.fromSync && isPlayerOpen()) return;
    void reloadAddonsAndRender();
  });
  // Validate the token in the background, then pull the account sync doc so a returning (already signed-in)
  // user's add-ons, library, and Continue Watching refresh on load - not only on a fresh sign-in. Never
  // blocks first paint; applySyncDoc fires vortx:addons-changed to re-render when something merges.
  if (!globalThis.lantern) void ensureValidSession().then(() => startAccountSync(), () => startAccountSync());
  // Desktop shell: learn the embedded streaming server's address while add-ons load, so torrent sources
  // are playable on the first render. A browser skips this entirely.
  const torrentServer = isDesktop() ? primeTorrentServer() : Promise.resolve(false);
  const generation = ++addonReloadGeneration;
  const [initialAddons, firstRun] = await Promise.all([
    loadInstalledAddons(),
    globalThis.lantern?.shouldOfferSetup?.().catch(() => false) ?? false,
  ]);
  newLanternProfile = firstRun;
  await torrentServer;
  if (generation === addonReloadGeneration) addons = orderedAddons(initialAddons);
  if (newLanternProfile && !returning && needsGuidedSetup()) history.replaceState(null, "", hashFor({ name: "setup" }));
  // Registering routing immediately emits the current route. A newer sync reload may already
  // have rendered it and started playback while the original boot load was pending.
  let initialRouteNotification = true;
  onRouteChange((route) => {
    const preservePlayback = initialRouteNotification && isPlayerOpen();
    initialRouteNotification = false;
    if (!preservePlayback) void renderRoute(route);
  });
}

void start();
