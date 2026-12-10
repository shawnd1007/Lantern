import { escapeHtml } from "../lib/dom";
import {
  createGenreFeed, genreDefinitions, mediaLabels, onDemandTypes, streamingCatalogServices,
  type Genre, type OnDemandType,
} from "../lib/genre-catalogs";
import { hashFor, navigate, type CatalogRoute } from "../lib/router";
import { servicePicker, wireServicePicker } from "../lib/streaming-picker";
import type { StreamingService } from "../lib/streaming-catalogs";
import type { Addon, MetaItem } from "../lib/types";
import { catalogPosterCard, railSkeleton } from "./board";

const railLimit = 15;
const filters = new Map<string, string>();
let observer: IntersectionObserver | undefined;

export function disposeGenres(): void {
  observer?.disconnect();
  observer = undefined;
}

function catalogLink(route: Omit<CatalogRoute, "name">): string {
  return escapeHtml(hashFor({ name: "catalog", ...route }));
}

function option(value: string | number, label: string, current?: string | number): string {
  return `<option value="${escapeHtml(String(value))}"${value === current ? " selected" : ""}>${escapeHtml(label)}</option>`;
}

function cards(items: MetaItem[]): string {
  return items.map(catalogPosterCard).join("");
}

export function renderGenres(host: HTMLElement, addons: Addon[]): void {
  const services = streamingCatalogServices(addons);
  host.innerHTML = `<div class="board genre-board">
    <div class="discover-head">
      <h1 class="page-title">Genres</h1>
      <label class="streaming-service-select">Jump to genre
        <select id="genre-jump">${option("", "Choose a genre")}${genreDefinitions.map((genre) => option(genre.id, genre.name)).join("")}</select>
      </label>
    </div>
    ${genreDefinitions.map((genre) => `<section class="rail-section genre-section" id="genre-${genre.id}" aria-labelledby="genre-heading-${genre.id}">
      <div class="rail-head catalog-rail-head">
        <h2 class="rail-title" id="genre-heading-${genre.id}" tabindex="-1">${escapeHtml(genre.name)}</h2>
        <a class="chip catalog-more" href="${catalogLink({ genre: genre.id })}" aria-label="See more ${escapeHtml(genre.name)}">See more</a>
      </div>
      ${servicePicker(services, genre.name + " streaming services", true)}
      <div data-genre-preview aria-busy="true">${previewSkeleton()}</div>
    </section>`).join("")}
  </div>`;
  const jump = host.querySelector<HTMLSelectElement>("#genre-jump");
  if (jump) jump.onchange = () => {
    const section = document.getElementById("genre-" + jump.value);
    if (!section) return;
    section.scrollIntoView({ block: "start" });
    section.querySelector("h2")?.focus({ preventScroll: true });
    jump.value = "";
  };

  const initialLoads = new Map<Element, () => void>();
  const railObserver = new IntersectionObserver((entries) => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      railObserver.unobserve(entry.target);
      initialLoads.get(entry.target)?.();
      initialLoads.delete(entry.target);
    }
  }, { rootMargin: "250px 0px" });
  observer = railObserver;
  for (const genre of genreDefinitions) {
    const section = document.getElementById("genre-" + genre.id);
    if (!section) continue;
    const relevant = genre.seriesOnly ? services.filter((service) => service.catalogs.some((ref) => ref.def.type === "series")) : services;
    mountGenreRail(section, genre, relevant, addons, initialLoads);
    railObserver.observe(section);
  }
}

function previewSkeleton(): string {
  return `<div class="rail">${railSkeleton(8)}</div>`;
}

function mountGenreRail(
  section: HTMLElement, genre: Genre, services: StreamingService[], addons: Addon[],
  initialLoads: Map<Element, () => void>,
): void {
  const body = section.querySelector<HTMLElement>("[data-genre-preview]");
  const link = section.querySelector<HTMLAnchorElement>(".catalog-more");
  if (!body || !link) return;
  let generation = 0;
  let initial = true;
  let selected: string | undefined;
  const cache = new Map<string, string>();

  function load(id: string) {
    if (!body || !section.isConnected || selected === id) return;
    selected = id;
    const token = ++generation;
    const fromCache = cache.get(id);
    if (fromCache) {
      body.innerHTML = fromCache;
      body.setAttribute("aria-busy", "false");
      return;
    }
    body.setAttribute("aria-busy", "true");
    body.innerHTML = previewSkeleton();
    const service = services.find((entry) => entry.id === id);
    const feed = createGenreFeed(addons, { service, genre });
    void feed.next().then(() => {
      if (!section.isConnected || token !== generation) return;
      const label = service ? genre.name + " on " + service.name : "Popular " + genre.name;
      const markup = feed.items.length
        ? `<div class="rail" role="list" aria-label="${escapeHtml(label)}">${cards(feed.items.slice(0, railLimit))}</div>`
        : `<p class="muted genre-preview-empty" role="status">${feed.more ? "Open See more to browse further." :
          feed.failed ? "This catalog is temporarily unavailable." : "No titles found in this catalog."}</p>`;
      if (!feed.failed) cache.set(id, markup);
      else selected = undefined;
      body.innerHTML = markup;
      body.setAttribute("aria-busy", "false");
    });
  }

  const remembered = filters.get(genre.id) ?? "";
  wireServicePicker(section, services.some((service) => service.id === remembered) ? remembered : "", (id) => {
    filters.set(genre.id, id);
    link.href = hashFor({ name: "catalog", service: id || undefined, genre: genre.id });
    if (initial) {
      initial = false;
      initialLoads.set(section, () => load(id));
      return;
    }
    initialLoads.delete(section);
    load(id);
  });
}

export function renderCatalog(host: HTMLElement, addons: Addon[], route: CatalogRoute): void {
  const wasCatalog = !!host.querySelector(".catalog-page");
  const services = streamingCatalogServices(addons);
  const service = services.find((entry) => entry.id === route.service);
  const genre = genreDefinitions.find((entry) => entry.id === route.genre);
  const forType = (entry: StreamingService, type: OnDemandType) => entry.catalogs.some((ref) => ref.def.type === type);
  const types = onDemandTypes.filter((type) => (!genre?.seriesOnly || type === "series") && (!service || forType(service, type)));
  const type = route.type && types.includes(route.type) ? route.type : (types.length === 1 ? types[0] : undefined);
  const title = [service?.name, genre?.name ?? (type ? mediaLabels[type] : "Catalog")].filter(Boolean).join(" ");
  const focused = host.contains(document.activeElement) ? document.activeElement?.id : undefined;
  const backText = route.fromHome ? "Back to Home" : "All genres";
  host.innerHTML = `<div class="discover catalog-page">
    <a class="chip catalog-back" href="${route.fromHome ? "#/" : "#/genres"}">${backText}</a>
    <div class="discover-head"><h1 class="page-title">${escapeHtml(title)}</h1></div>
    <div class="catalog-filters" aria-label="Catalog filters">
      <label class="streaming-service-select">Service
        <select id="catalog-service">${option("", "All services")}${services
          .filter((entry) => !genre?.seriesOnly || forType(entry, "series"))
          .map((entry) => option(entry.id, entry.name, service?.id)).join("")}</select>
      </label>
      <label class="streaming-service-select">Genre
        <select id="catalog-genre">${service ? option("", "All genres") : ""}${genreDefinitions
          .filter((entry) => !entry.seriesOnly || !service || forType(service, "series"))
          .map((entry) => option(entry.id, entry.name, genre?.id)).join("")}</select>
      </label>
      <label class="streaming-service-select">Type
        <select id="catalog-type">${types.length > 1 ? option("", "Movies & TV Shows") : ""}${types
          .map((entry) => option(entry, mediaLabels[entry], type)).join("")}</select>
      </label>
      ${service ? `<label class="streaming-service-select">Sort by
        <select id="catalog-sort">${option("", "Popular")}${option("newest", "Newest releases", route.sort)}</select>
      </label>
      <label class="streaming-service-select">Release decade
        <select id="catalog-decade">${option("", "Any decade")}${decadeOptions(route.decade)}</select>
      </label>` : ""}
    </div>
    ${service ? `<form class="search-form catalog-title-search" role="search" aria-label="Search this catalog">
      <input type="search" class="search-input" id="catalog-query" maxlength="120" placeholder="Search ${escapeHtml(service.name)}"
        value="${escapeHtml(route.query ?? "")}" aria-label="Search ${escapeHtml(service.name)} by title" />
      <button class="chip" type="submit">Search</button>
      ${route.query ? `<a class="chip" href="${catalogLink({ ...route, query: undefined })}">Clear</a>` : ""}
    </form>` : ""}
    <p class="muted catalog-status" role="status" data-catalog-status></p>
    <div class="grid" data-catalog-grid role="list" aria-label="${escapeHtml(title)}" aria-busy="true">${railSkeleton(12)}</div>
    <div class="discover-more-wrap"><button type="button" class="chip discover-more" data-catalog-more hidden>Load more</button></div>
  </div>`;

  document.title = title + " · Lantern Player";
  if (!wasCatalog) window.scrollTo(0, 0);
  const page = host.querySelector<HTMLElement>(".catalog-page")!;
  const grid = page.querySelector<HTMLElement>("[data-catalog-grid]")!;
  const status = page.querySelector<HTMLElement>("[data-catalog-status]")!;
  const more = page.querySelector<HTMLButtonElement>("[data-catalog-more]")!;
  const select = (id: string) => page.querySelector<HTMLSelectElement>("#catalog-" + id);
  page.querySelectorAll<HTMLSelectElement>("select").forEach((control) => {
    control.onchange = () => {
      const nextService = select("service")?.value || undefined;
      const nextGenre = (control.id === "catalog-genre" ? control.value : genre?.id) || undefined;
      if (!nextService && !nextGenre) {
        navigate({ name: "genres" });
        return;
      }
      navigate({
        ...route, service: nextService, genre: nextGenre,
        type: control.id === "catalog-type" ? (control.value as OnDemandType || undefined) : route.type,
        sort: nextService && select("sort")?.value === "newest" ? "newest" : undefined,
        decade: nextService ? Number(select("decade")?.value) || undefined : undefined,
        query: nextService ? route.query : undefined,
      });
    };
  });
  const searchForm = page.querySelector<HTMLFormElement>(".catalog-title-search");
  if (searchForm) searchForm.onsubmit = (event) => {
    event.preventDefault();
    const input = page.querySelector<HTMLInputElement>("#catalog-query");
    navigate({ ...route, query: input?.value.trim().slice(0, 120) || undefined });
  };
  if (focused?.startsWith("catalog-")) document.getElementById(focused)?.focus({ preventScroll: true });

  const missing = !!route.service && !service;
  const feed = createGenreFeed(addons, { service, genre, type, sort: service ? route.sort : undefined,
    decade: service ? route.decade : undefined, query: service ? route.query : undefined });
  let rendered = 0;
  let first = true;
  async function load() {
    more.disabled = true;
    grid.setAttribute("aria-busy", "true");
    status.textContent = "Loading titles…";
    if (!missing) {
      feed.retry();
      // Some pages can be empty after filtering or matching IDs. Keep each click bounded.
      const count = feed.items.length;
      for (let pageIndex = 0; pageIndex < 3 && feed.more && feed.items.length === count; pageIndex++) {
        await feed.next();
        if (!page.isConnected) return;
      }
    }
    const fresh = feed.items;
    if (first || route.sort === "newest") grid.innerHTML = cards(fresh);
    else grid.insertAdjacentHTML("beforeend", cards(fresh.slice(rendered)));
    rendered = fresh.length;
    first = false;
    grid.setAttribute("aria-busy", "false");
    const parts: string[] = [];
    if (fresh.length) parts.push(fresh.length.toLocaleString() + (fresh.length === 1 ? " title shown" : " titles shown"));
    if (!fresh.length && !feed.more && !feed.failed) parts.push("No titles found for these filters.");
    if (!fresh.length && feed.more) parts.push("Keep browsing to check more pages.");
    if (feed.country) parts.push(feed.country + " streaming catalog");
    if (feed.usingFallback) parts.push("Add-on catalog coverage");
    if (feed.failed) parts.push("Some catalog results could not load.");
    status.textContent = missing ? "This streaming service is unavailable." : parts.join(" · ");
    more.hidden = missing || (!feed.more && !feed.failed);
    more.textContent = feed.failed ? "Retry" : "Load more";
    more.disabled = false;
  }
  more.onclick = () => void load();
  void load();
}

function decadeOptions(selected?: number): string {
  const current = Math.floor(new Date().getFullYear() / 10) * 10;
  return Array.from({ length: (current - 1900) / 10 + 1 }, (_, index) => {
    const decade = current - index * 10;
    return option(decade, decade + "s", selected);
  }).join("");
}
