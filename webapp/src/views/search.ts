import type { Addon, MetaItem } from "../lib/types";
import { fetchSearchPage, searchableRefs, type CatalogRef } from "../lib/addon";
import { isLiveType } from "../lib/genre-catalogs";
import { escapeHtml } from "../lib/dom";
import { hashFor } from "../lib/router";
import { catalogPosterCard } from "./board";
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
  catalogs: SearchCatalog[];
  seen: Set<string>;
  suggestions: Map<string, { title: string; rank: number }>;
  loading: boolean;
}

function groupFor(type: string) {
  if (type === "movie") return "movies";
  if (type === "series") return "series";
  if (type === "collection" || type === "collections") return "collections";
  return "other";
}

function normalized(value: string): string {
  return value.normalize("NFKD").replace(/[\u0300-\u036f]/g, "").toLowerCase().trim().replace(/\s+/g, " ");
}

function matchRank(name: string, query: string): number {
  if (name === query) return 0;
  if (name.startsWith(query)) return 1;
  if (name.includes(query)) return 2;
  return 3;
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
        ${groups.map(({ id, label }) => `<section id="search-${id}" class="search-group rail-section" aria-labelledby="search-title-${id}" hidden>
          <h2 class="rail-title" id="search-title-${id}">${label}</h2>
          <div class="grid" role="list"></div>
        </section>`).join("")}
      </div>
      <div class="search-more-wrap" id="search-more-wrap" hidden><button class="chip search-more" type="button">Load more</button></div>
    </div>`;

  const page = host.querySelector<HTMLElement>(".search-page")!;
  const form = page.querySelector<HTMLFormElement>("#search-form")!;
  const input = page.querySelector<HTMLInputElement>("#search-input")!;
  const results = page.querySelector<HTMLElement>("#search-results")!;
  const status = page.querySelector<HTMLElement>("#search-status")!;
  const queries = page.querySelector<HTMLElement>("#search-queries")!;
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

  function paintQueries(label: string, values: string[]) {
    if (queries.contains(document.activeElement)) return;
    queries.hidden = values.length === 0;
    queries.innerHTML = values.length
      ? `<div class="recent-searches"><span class="muted">${label}</span>${values.map(queryLink).join("")}</div>`
      : "";
  }

  function reset(query: string) {
    run = undefined;
    lastResult = undefined;
    for (const section of sections) {
      section.hidden = true;
      section.querySelector(".grid")!.replaceChildren();
    }
    more.hidden = true;
    paintQueries("Recent searches", query ? [] : recentSearches());
    status.textContent = query.length >= 2 ? "Searching…" : query ? "Enter at least two characters." :
      "Search across your installed catalog add-ons.";
  }

  function appendResults(items: MetaItem[], search: SearchRun): HTMLAnchorElement | undefined {
    const query = normalized(search.query);
    const template = document.createElement("template");
    let first: HTMLAnchorElement | undefined;
    for (const item of items) {
      if (typeof item.type !== "string" || typeof item.name !== "string" || !item.name.trim()) continue;
      const key = itemKey(item);
      if (search.seen.has(key)) continue;
      search.seen.add(key);
      const name = normalized(item.name);
      const rank = matchRank(name, query);
      const section = page.querySelector<HTMLElement>("#search-" + groupFor(item.type))!;
      const grid = section.querySelector<HTMLElement>(".grid")!;
      template.innerHTML = catalogPosterCard(item);
      const card = template.content.firstElementChild as HTMLAnchorElement;
      card.dataset.searchRank = String(rank);
      const next = Array.from(grid.children).find((child) => Number((child as HTMLElement).dataset.searchRank) > rank);
      grid.insertBefore(card, next ?? null);
      section.hidden = false;
      first ??= card;
      if (rank > 0 && rank < 3 && !search.suggestions.has(name)) {
        search.suggestions.set(name, { title: item.name, rank });
      }
    }
    if (search.seen.size) status.textContent = "";
    if (onSearchRoute()) {
      const titles = [...search.suggestions.values()].sort((a, b) => a.rank - b.rank).slice(0, 5).map(({ title }) => title);
      paintQueries("Suggestions", titles);
    }
    return first;
  }

  async function loadPage(search: SearchRun) {
    if (search.loading) return;
    search.loading = true;
    moreButton.setAttribute("aria-disabled", "true");
    moreButton.textContent = "Loading…";
    let first: HTMLAnchorElement | undefined;
    await Promise.all(search.catalogs.filter((catalog) => !catalog.done).map(async (catalog) => {
      const items = await fetchSearchPage(catalog.ref, search.query, catalog.skip);
      if (!isCurrent(search)) return;
      const key = items.length ? itemKey(items[0]) : undefined;
      if (!key || key === catalog.lastFirst) {
        catalog.done = true;
        return;
      }
      catalog.lastFirst = key;
      catalog.skip += items.length;
      const appended = appendResults(items, search);
      first ??= appended;
    }));
    if (!isCurrent(search)) return;
    search.loading = false;
    moreButton.removeAttribute("aria-disabled");
    moreButton.textContent = "Load more";
    if (!search.seen.size) status.textContent = `No results for “${search.query}”.`;
    if (search.catalogs.every(({ done }) => done) && document.activeElement === moreButton) {
      (first ?? results.querySelector<HTMLElement>("a.poster") ?? input).focus();
    }
    more.hidden = search.catalogs.every(({ done }) => done);
  }

  function search(query: string) {
    if (!onSearchRoute() || query.length < 2 || run?.query === query) return;
    if (!refs.length) {
      status.textContent = "None of your installed catalog add-ons support title search.";
      return;
    }
    run = {
      query, catalogs: refs.map((ref) => ({ ref, skip: 0, done: false })),
      seen: new Set(), suggestions: new Map(), loading: false,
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
  moreButton.addEventListener("click", () => { if (run) void loadPage(run); });

  const query = initialQuery.trim();
  input.value = query;
  reset(query);
  search(query);
}
