import { catalogDefinitions, catalogRefs, CINEMETA_URL, fetchCatalogPage, type CatalogRef } from "./addon";
import { streamingServices, type StreamingService } from "./streaming-catalogs";
import type { Addon, MetaItem } from "./types";

export const onDemandTypes = ["movie", "series"] as const;
export type OnDemandType = typeof onDemandTypes[number];
export const mediaLabels = { movie: "Movies", series: "TV Shows" };
export const genreDefinitions: ReadonlyArray<{
  id: string;
  name: string;
  catalog: string;
  providerCode?: string;
  seriesOnly?: boolean;
  aliases?: string[];
}> = [
  { id: "action", name: "Action", catalog: "Action", providerCode: "act", aliases: ["Action & Adventure"] },
  { id: "adventure", name: "Adventure", catalog: "Adventure", aliases: ["Action & Adventure"] },
  { id: "animation", name: "Animation", catalog: "Animation", providerCode: "ani" },
  { id: "biography", name: "Biography", catalog: "Biography", aliases: ["Biographical"] },
  { id: "comedy", name: "Comedy", catalog: "Comedy", providerCode: "cmy" },
  { id: "crime", name: "Crime", catalog: "Crime", providerCode: "crm" },
  { id: "documentary", name: "Documentaries", catalog: "Documentary", providerCode: "doc" },
  { id: "drama", name: "Drama", catalog: "Drama", providerCode: "drm" },
  { id: "family", name: "Family", catalog: "Family", providerCode: "fml", aliases: ["Kids & Family"] },
  { id: "fantasy", name: "Fantasy", catalog: "Fantasy", providerCode: "fnt" },
  { id: "game-show", name: "Game Shows", catalog: "Game-Show", seriesOnly: true },
  { id: "history", name: "History", catalog: "History", providerCode: "hst" },
  { id: "horror", name: "Horror", catalog: "Horror", providerCode: "hrr" },
  { id: "mystery", name: "Mystery", catalog: "Mystery", aliases: ["Mystery & Thriller"] },
  { id: "reality-tv", name: "Reality TV", catalog: "Reality-TV", providerCode: "rly", seriesOnly: true },
  { id: "romance", name: "Romance", catalog: "Romance", providerCode: "rma" },
  { id: "sci-fi", name: "Sci-Fi", catalog: "Sci-Fi", providerCode: "scf", aliases: ["Science Fiction", "Sci-Fi & Fantasy"] },
  { id: "sport", name: "Sports", catalog: "Sport", providerCode: "spt", aliases: ["Sports"] },
  { id: "talk-show", name: "Talk Shows", catalog: "Talk-Show", seriesOnly: true, aliases: ["Talk"] },
  { id: "thriller", name: "Thriller", catalog: "Thriller", providerCode: "trl", aliases: ["Mystery & Thriller", "Mystery & Suspense"] },
  { id: "war", name: "War", catalog: "War", providerCode: "war", aliases: ["War & Military"] },
  { id: "western", name: "Western", catalog: "Western", providerCode: "wsn" },
];
export type Genre = typeof genreDefinitions[number];

export interface ServiceCatalogRequest {
  provider?: string;
  type: OnDemandType;
  genre?: string;
  sort: "popular" | "newest";
  decade?: number;
  offset?: number;
  query?: string;
  releasedOnly?: boolean;
}

export interface ServiceCatalogPage {
  items: MetaItem[];
  country: string;
  nextOffset?: number;
}

export function isLiveType(type: string): boolean {
  return type === "tv" || type === "channel";
}

export function streamingCatalogServices(addons: Addon[]): StreamingService[] {
  // Keep genre-required catalogs that the unfiltered Home rails cannot use.
  return streamingServices(catalogDefinitions(addons))
    .map((service) => ({ ...service, catalogs: service.catalogs.filter((ref) =>
      onDemandTypes.some((type) => type === ref.def.type)
      && !ref.def.id.startsWith("netflix-top10-") && !hasRequiredExtra(ref, "genre")) }))
    .filter((service) => service.catalogs.length);
}

function hasRequiredExtra(ref: CatalogRef, allowed: string): boolean {
  return (ref.def.extraRequired ?? []).some((name) => name !== allowed)
    || (ref.def.extra ?? []).some((entry) => entry.isRequired && entry.name !== allowed);
}

function normalizeGenre(value: string): string {
  return value.toLowerCase().replace(/[^a-z0-9]+/g, "");
}

function matchesGenre(value: unknown, genre: Genre): boolean {
  return typeof value === "string" && [genre.catalog, genre.name, ...(genre.aliases ?? [])]
    .some((name) => normalizeGenre(name) === normalizeGenre(value));
}

function genreExtra(ref: CatalogRef, genre: Genre) {
  const extra = ref.def.extra?.find((entry) => entry.name === "genre");
  if (!extra && !ref.def.extraSupported?.includes("genre")) return;
  const options = extra?.options;
  return options?.length ? options.find((option) => matchesGenre(option, genre)) : genre.catalog;
}

function titleYear(item: MetaItem): number {
  const year = String(item.released ?? item.releaseInfo ?? "").match(/^\d{4}/)?.[0];
  return year ? Number(year) : 0;
}

function newest(a: MetaItem, b: MetaItem): number {
  const date = (item: MetaItem) => /^\d{4}-\d{2}-\d{2}$/.test(item.released ?? "")
    ? item.released! : titleYear(item) ? String(titleYear(item)) : "";
  return date(b).localeCompare(date(a));
}

const cinemeta: Addon = {
  transportUrl: CINEMETA_URL, manifest: { id: "com.linvo.cinemeta", name: "Cinemeta", resources: ["catalog"] },
};

type Source = {
  load: () => Promise<MetaItem[]>;
  done: boolean;
  failed: boolean;
  hasLoaded?: boolean;
  retry: () => void;
};

function pageSignature(items: MetaItem[]): string | undefined {
  const ids = Array.from(new Set(items.map((item) => item.id).filter(Boolean))).sort();
  return ids.length ? JSON.stringify(ids) : undefined;
}

function addonSource(ref: CatalogRef, type: OnDemandType, genre?: Genre, decade?: number, query?: string): Source {
  const genreParam = genre && genreExtra(ref, genre);
  const search = query?.toLowerCase();
  let skip = 0;
  let previousPage: string | undefined;
  const required = ref.def.extraRequired?.includes("genre")
    || ref.def.extra?.some((entry) => entry.name === "genre" && entry.isRequired);
  const hasSkip = ref.def.extra?.some((entry) => entry.name === "skip") || ref.def.extraSupported?.includes("skip");
  const source: Source = {
    done: Boolean(required && !genreParam),
    failed: false,
    retry() { source.failed = false; },
    async load() {
      const response = await fetchCatalogPage(ref, skip, genreParam);
      source.failed = response === null;
      if (response === null) return [];
      const { items, count } = response;
      const signature = pageSignature(items);
      const repeated = signature !== undefined && signature === previousPage;
      source.done = !count || repeated || !hasSkip;
      if (repeated) return [];
      previousPage = signature;
      skip += count;
      return items.filter((item) => item.id && typeof item.name === "string" && item.name.trim()
        && (!genre || genreParam || (Array.isArray(item.genres) && item.genres.some((value) => matchesGenre(value, genre))))
        && (!decade || (titleYear(item) >= decade && titleYear(item) < decade + 10))
        && (!search || item.name.toLowerCase().includes(search)))
        .map((item) => ({ ...item, type }));
    },
  };
  return source;
}

function providerSource(request: ServiceCatalogRequest, onCountry: (country: string) => void): Source {
  const bridge = globalThis.lantern?.requestServiceCatalog;
  let offset = 0;
  let previousPage: string | undefined;
  const source: Source = {
    done: !bridge,
    failed: false,
    retry() { source.failed = false; },
    async load() {
      try {
        const page = await bridge!({ ...request, offset });
        source.hasLoaded = true;
        onCountry(page.country);
        const signature = pageSignature(page.items);
        const repeated = signature !== undefined && signature === previousPage;
        previousPage = signature;
        source.done = repeated || page.nextOffset === undefined || page.nextOffset <= offset;
        offset = page.nextOffset ?? offset;
        return repeated ? [] : page.items;
      } catch {
        source.failed = true;
        return [];
      }
    },
  };
  return source;
}

function roundRobin(pages: MetaItem[][]): MetaItem[] {
  const items: MetaItem[] = [];
  const max = Math.max(0, ...pages.map((page) => page.length));
  for (let index = 0; index < max; index++) {
    for (const page of pages) if (page[index]) items.push(page[index]);
  }
  return items;
}

function popularGenreSource(addons: Addon[], type: OnDemandType, genre?: Genre, decade?: number, query?: string): Source {
  const ref = catalogRefs(addons).find((entry) => entry.addon.manifest.id === cinemeta.manifest.id
    && entry.def.type === type && entry.def.id === "top");
  return addonSource(ref ?? { addon: cinemeta, def: {
    id: "top", type, extraSupported: ["genre", "skip"],
  } }, type, genre, decade, query);
}

export function createGenreFeed(
  addons: Addon[],
  { service, services, genre, type, sort = "popular", decade, query, releasedOnly }: {
    service?: StreamingService;
    services?: readonly StreamingService[];
    genre?: Genre;
    type?: OnDemandType;
    sort?: "popular" | "newest";
    decade?: number;
    query?: string;
    releasedOnly?: boolean;
  },
) {
  const types = onDemandTypes.filter((entry) => (!type || type === entry) && (!genre?.seriesOnly || entry === "series"));
  let country: string | undefined;
  let usingFallback = false;
  let loading = false;
  const seen = new Set<string>();
  const items: MetaItem[] = [];
  const releaseCutoff = releasedOnly ? new Date() : undefined;
  const sources = types.flatMap((mediaType) => (services ?? [service]).map((entry) => {
    const fallback = entry
      ? entry.catalogs.filter((ref) => ref.def.type === mediaType)
        .map((ref) => addonSource(ref, mediaType, genre, decade, query))
      : [popularGenreSource(addons, mediaType, genre, decade, query)];
    if (!fallback.length) return { active: [], fallback: [] };
    if ((entry && !entry.availabilityId) || (genre && !genre.providerCode) || !globalThis.lantern?.requestServiceCatalog) {
      usingFallback ||= !!entry;
      return { active: fallback, fallback: [] };
    }
    const primary = providerSource({
      provider: entry?.availabilityId, type: mediaType, genre: genre?.providerCode, sort, decade, query,
      ...(releasedOnly ? { releasedOnly } : {}),
    }, (region) => { country = region; });
    return { active: [primary], fallback };
  }));

  async function loadSources(sourcesForType: Source[]): Promise<MetaItem[]> {
    return roundRobin(await Promise.all(sourcesForType.filter((source) => !source.done && !source.failed)
      .map((source) => source.load())));
  }

  return {
    items,
    get country() { return country; },
    get usingFallback() { return usingFallback; },
    get more() { return sources.some(({ active }) => active.some((source) => !source.done && !source.failed)); },
    get failed() { return sources.some(({ active }) => active.some((source) => source.failed)); },
    retry() { for (const { active } of sources) active.forEach((source) => source.retry()); },
    async next(): Promise<MetaItem[]> {
      if (loading) return [];
      loading = true;
      try {
        const pages = await Promise.all(sources.map(async (source) => {
          const page = await loadSources(source.active);
          if (!source.fallback.length || !source.active[0].failed || source.active[0].hasLoaded) return page;
          usingFallback = true;
          source.active = source.fallback;
          source.fallback = [];
          return loadSources(source.active);
        }));
        const fresh = roundRobin(pages).filter((item) => {
          if (releaseCutoff && (titleYear(item) > releaseCutoff.getFullYear()
            || (item.released && /^\d{4}-\d{2}-\d{2}$/.test(item.released) && Date.parse(item.released) > releaseCutoff.getTime()))) return false;
          const key = item.type + ":" + item.id;
          if (seen.has(key)) return false;
          seen.add(key);
          return true;
        });
        items.push(...fresh);
        if (sort === "newest") items.sort(newest);
        return fresh;
      } finally {
        loading = false;
      }
    },
  };
}
