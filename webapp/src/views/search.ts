import { watchNextPage } from "../lib/tvPaging";
import type { Addon, MetaItem } from "../lib/types";
import { CINEMETA_URL, fetchSearchPage, searchableRefs, type CatalogRef } from "../lib/addon";
import { isLiveType } from "../lib/genre-catalogs";
import { escapeHtml } from "../lib/dom";
import { hashFor } from "../lib/router";
import { EXACT_TITLE, normalizeSearchTitle, searchTitleRank } from "../lib/search-relevance";
import { catalogPosterCard, exactTitlePosterCard } from "./board";
import { addRecentSearch, recentSearches } from "../lib/store";

const groups = [
  { id: "movies", label: "Movies" },
  { id: "series", label: "Series" },
  { id: "collections", label: "Collections" },
  { id: "other", label: "Other" },
] as const;

interface SearchCatalog {
  ref: CatalogRef;
  skip: number;
  done: boolean;
  lastFirst?: string;
}

interface SearchRun {
  query: string;
  titleQuery: string;
  catalogs: SearchCatalog[];
  cards: Map<string, { card: HTMLAnchorElement; score: number }>;
  pendingCinemeta: number;
  showRelated: boolean;
  loading: boolean;
}

function groupFor(type: string) {
  if (type === "movie") return "movies";
  if (type === "series") return "series";
  if (type === "collection" || type === "collections") return "collections";
  return "other";
}

function itemKey(item: MetaItem): string {
  return JSON.stringify([item.type, item.id]);
}

function queryLink(query: string): string {
  return `<a class="chip recent-chip" href="${escapeHtml(hashFor({ name: "search", query }))}">${escapeHtml(query)}</a>`;
}

let restoreResultFocus: ((query: string, addons: Addon[]) => boolean) | undefined;

export function restoreSearchFocus(query: string, addons: Addon[]): boolean {
  return restoreResultFocus?.(query, addons) ?? false;
}

/** One search field and one request per catalog. Keep returned cards mounted while slower catalogs settle. */
export function renderSearchShell(host: HTMLElement, addons: Addon[], initialQuery: string): void {
  host.innerHTML = `
    <div class="discover search-page">
      <div class="search-bar">
        <h1 class="page-title">Search</h1>
        <form class="search-form" id="search-form" role="search">
          <input class="search-input" id="search-input" type="search" name="q" autocomplete="off"
                 enterkeyhint="search" placeholder="Search movies and series" value="${escapeHtml(initialQuery)}"
                 aria-label="Search movies and series" />
          <button class="chip" type="submit">Search</button>
        </form>
      </div>
      <div class="search-queries" id="search-queries" hidden></div>
      <p class="muted search-status" id="search-status" role="status"></p>
      <div id="search-results">
        ${resultSection("exact", "Exact matches")}
        <button class="chip search-related-toggle" id="search-related-toggle" type="button" aria-controls="search-related" aria-expanded="false" hidden>Show related results</button>
        <div id="search-related" hidden>
          ${groups.map(({ id, label }) => resultSection(id, label)).join("")}
          <div class="search-more-wrap" id="search-more-wrap" hidden><button class="chip search-more" type="button">Load more</button></div>
        </div>
      </div>
    </div>`;

  function resultSection(id: string, label: string): string {
    return `<section id="search-${id}" class="search-group rail-section" aria-labelledby="search-title-${id}" hidden>
          <h2 class="rail-title" id="search-title-${id}">${label}</h2>
          <div class="grid" role="list"></div>
        </section>`;
  }

  const page = host.querySelector<HTMLElement>(".search-page")!;
  const form = page.querySelector<HTMLFormElement>("#search-form")!;
  const input = page.querySelector<HTMLInputElement>("#search-input")!;
  const results = page.querySelector<HTMLElement>("#search-results")!;
  const status = page.querySelector<HTMLElement>("#search-status")!;
  const queries = page.querySelector<HTMLElement>("#search-queries")!;
  const exact = page.querySelector<HTMLElement>("#search-exact")!;
  const related = page.querySelector<HTMLElement>("#search-related")!;
  const relatedToggle = page.querySelector<HTMLButtonElement>("#search-related-toggle")!;
  const more = page.querySelector<HTMLElement>("#search-more-wrap")!;
  const moreButton = more.querySelector<HTMLButtonElement>("button")!;
  const sections = Array.from(results.querySelectorAll<HTMLElement>(".search-group"));
  const refs = searchableRefs(addons).filter(({ def }) => !globalThis.lantern || !isLiveType(def.type));
  let run: SearchRun | undefined;
  let debounce = 0;
  let lastResult: HTMLAnchorElement | undefined;

  const onSearchRoute = () => page.isConnected && (
    location.hash.startsWith("#/search/") || location.hash === "#/search"
  );
  const isCurrent = (search: SearchRun) => page.isConnected && run === search;

  restoreResultFocus = (query, currentAddons) => {
    if (!onSearchRoute() || query !== input.value.trim() || currentAddons !== addons) return false;
    const searchControl = page.querySelector<HTMLElement>("#search-tv") ?? input;
    (lastResult?.isConnected ? lastResult : searchControl).focus({ preventScroll: true });
    return true;
  };

  function paintRecentQueries(values: string[]) {
    if (queries.contains(document.activeElement)) return;
    queries.hidden = values.length === 0;
    queries.innerHTML = values.length
      ? `<div class="recent-searches"><span class="muted">Recent searches</span>${values.map(queryLink).join("")}</div>`
      : "";
  }

  function reset(query: string) {
    run = undefined;
    lastResult = undefined;
    for (const section of sections) {
      section.hidden = true;
      section.querySelector(".grid")!.textContent = "";
    }
    watchNextPage(more);
    relatedToggle.hidden = related.hidden = more.hidden = true;
    paintRecentQueries(query ? [] : recentSearches());
    status.textContent = query.length >= 2 ? "Searching…" : query ? "Enter at least two characters." :
      "Search across your installed catalog add-ons.";
  }

  function appendResults(items: MetaItem[], search: SearchRun, fromCinemeta: boolean) {
    const template = document.createElement("template");
    for (const item of items) {
      if (typeof item.type !== "string" || typeof item.name !== "string" || !item.name.trim()) continue;
      const rank = searchTitleRank(normalizeSearchTitle(item.name), search.titleQuery);
      if (rank === undefined) continue;
      const score = rank + (fromCinemeta ? 0 : 0.5);
      const key = itemKey(item);
      const prior = search.cards.get(key);
      if (prior && prior.score <= score) continue;
      const isExact = rank === EXACT_TITLE;
      const section = isExact ? exact : page.querySelector<HTMLElement>("#search-" + groupFor(item.type))!;
      const grid = section.querySelector<HTMLElement>(".grid")!;
      template.innerHTML = isExact ? exactTitlePosterCard(item) : catalogPosterCard(item);
      const updated = template.content.firstElementChild as HTMLAnchorElement;
      const card = prior?.card ?? updated;
      const oldGrid = card.parentElement;
      const focused = document.activeElement === card;
      if (prior) {
        card.title = updated.title;
        card.textContent = "";
        while (updated.firstChild) card.appendChild(updated.firstChild);
      }
      card.dataset.searchRank = String(score);
      const next = Array.from(grid.children).find((child) => Number((child as HTMLElement).dataset.searchRank) > score);
      grid.insertBefore(card, next ?? null);
      section.hidden = false;
      if (oldGrid && !oldGrid.childElementCount) oldGrid.parentElement!.hidden = true;
      if (focused) card.focus({ preventScroll: true });
      search.cards.set(key, { card, score });
    }
  }

  function paintResults(search: SearchRun) {
    const hasExact = !exact.hidden;
    const hasRelated = Boolean(related.querySelector("a.poster"));
    const hasMore = !more.hidden;
    // If an exact result arrives while someone is already browsing, keep their focused card visible.
    if (hasExact && related.contains(document.activeElement)) search.showRelated = true;
    relatedToggle.hidden = !hasExact || !(hasRelated || hasMore);
    relatedToggle.setAttribute("aria-expanded", String(search.showRelated));
    relatedToggle.textContent = search.showRelated ? "Hide related results" : "Show related results";
    related.hidden = hasExact ? !search.showRelated : search.pendingCinemeta > 0 || !(hasRelated || hasMore);
    status.textContent = hasExact || (hasRelated && !related.hidden) ? "" :
      search.loading ? "Searching…" : `No matching titles for “${search.query}”.`;
  }

  async function loadPage(search: SearchRun) {
    if (search.loading) return;
    search.loading = true;
    moreButton.setAttribute("aria-disabled", "true");
    moreButton.textContent = "Loading…";
    await Promise.all(search.catalogs.filter((catalog) => !catalog.done).map(async (catalog) => {
      const fromCinemeta = catalog.ref.addon.transportUrl === CINEMETA_URL;
      const firstPage = catalog.skip === 0;
      const items = await fetchSearchPage(catalog.ref, search.query, catalog.skip);
      if (!isCurrent(search)) return;
      // Paging Movies can insert several rows above a focused Series result.
      const classes = document.documentElement?.classList;
      const phone = classes?.contains("lantern-android-phone");
      const anchor = phone ? document.elementFromPoint(innerWidth / 2, innerHeight / 2)?.closest("a.poster")
        : classes?.contains("lantern-android-tv") && results.contains(document.activeElement) ? document.activeElement : null;
      const before = anchor?.getBoundingClientRect().top;
      if (fromCinemeta && firstPage) search.pendingCinemeta--;
      const key = items.length ? itemKey(items[0]) : undefined;
      if (!key || key === catalog.lastFirst) {
        catalog.done = true;
      } else {
        catalog.lastFirst = key;
        catalog.skip += items.length;
        appendResults(items, search, fromCinemeta);
      }
      paintResults(search);
      if (anchor && before !== undefined && (phone ? results.contains(anchor) : anchor === document.activeElement)) {
        window.scrollBy(0, anchor.getBoundingClientRect().top - before);
      }
    }));
    if (!isCurrent(search)) return;
    search.loading = false;
    moreButton.removeAttribute("aria-disabled");
    moreButton.textContent = "Load more";
    const exhausted = search.catalogs.every(({ done }) => done);
    if (exhausted && document.activeElement === moreButton) {
      (related.querySelector<HTMLElement>("a.poster") ?? exact.querySelector<HTMLElement>("a.poster") ?? input).focus();
    }
    more.hidden = exhausted;
    moreButton.hidden = watchNextPage(more, exhausted ? undefined : () => {
      if (isCurrent(search)) void loadPage(search);
    });
    if (!related.querySelector("a.poster") && exhausted && document.activeElement === relatedToggle) {
      (exact.querySelector<HTMLElement>("a.poster") ?? input).focus();
    }
    paintResults(search);
  }

  function search(query: string) {
    if (!onSearchRoute() || query.length < 2 || run?.query === query) return;
    const titleQuery = normalizeSearchTitle(query);
    if (!titleQuery) {
      status.textContent = "Enter a title to search.";
      return;
    }
    if (!refs.length) {
      status.textContent = "None of your installed catalog add-ons support title search.";
      return;
    }
    run = {
      query, titleQuery, catalogs: refs.map((ref) => ({ ref, skip: 0, done: false })),
      cards: new Map(), pendingCinemeta: refs.filter(({ addon }) => addon.transportUrl === CINEMETA_URL).length,
      showRelated: false, loading: false,
    };
    void loadPage(run);
  }

  function update(query: string, submit = false) {
    window.clearTimeout(debounce);
    const hash = hashFor({ name: "search", query });
    if (location.hash !== hash) history.replaceState(null, "", hash);
    if (submit && query.length >= 2) addRecentSearch(query);
    if (!run || run.query !== query) reset(query);
    if (submit) search(query);
    else debounce = window.setTimeout(() => search(query), 250);
  }

  input.addEventListener("input", (event) => {
    if (!(event as InputEvent).isComposing) update(input.value.trim());
  });
  input.addEventListener("compositionend", () => update(input.value.trim()));
  form.addEventListener("submit", (event) => {
    event.preventDefault();
    update(input.value.trim(), true);
  });
  results.addEventListener("click", (event) => {
    const card = (event.target as Element).closest<HTMLAnchorElement>("a.poster");
    if (!card || !run) return;
    lastResult = card;
    addRecentSearch(run.query);
  });
  relatedToggle.addEventListener("click", () => {
    if (!run) return;
    run.showRelated = !run.showRelated;
    paintResults(run);
  });
  moreButton.addEventListener("click", () => { if (run) void loadPage(run); });

  const query = initialQuery.trim();
  input.value = query;
  reset(query);
  search(query);
}
