import type { CatalogRef } from "./addon";
import type { Addon } from "./types";

type ServiceDefinition = {
  id: string;
  name: string;
  aliases?: string[];
  types?: ("movie" | "series")[];
};

export type StreamingService = { id: string; name: string; catalogs: CatalogRef[]; availabilityId?: string };

const publicCatalogAddon: Addon = {
  transportUrl: "https://7a82163c306e-stremio-netflix-catalog-addon.baby-beamup.club/manifest.json",
  manifest: { id: "pw.ers.netflix-catalog", name: "Streaming Catalogs", resources: ["catalog"] },
};

// The public catalog's configured manifest lists these providers. Only routes that returned titles
// are enabled here, including providers whose feed is limited to movies or TV shows.
const publicProviders: ServiceDefinition[] = [
  { id: "nfx", name: "Netflix" },
  { id: "hbm", name: "HBO Max", aliases: ["HBO", "Max Originals", "Max Movies", "Max TV Shows"] },
  { id: "dnp", name: "Disney+" },
  { id: "amp", name: "Prime Video", aliases: ["Amazon Prime"] },
  { id: "atp", name: "Apple TV+", aliases: ["Apple TV"] },
  { id: "pmp", name: "Paramount+ / CBS", aliases: ["Paramount+", "CBS All Access"] },
  { id: "pcp", name: "Peacock", aliases: ["Peacock Premium", "pct"] },
  { id: "hlu", name: "Hulu" },
  { id: "cru", name: "Crunchyroll", aliases: ["fmn"] },
  { id: "stz", name: "STARZ" },
  { id: "act", name: "Acorn TV" },
  { id: "bbc", name: "BBC iPlayer" },
  { id: "bbo", name: "BritBox" },
  { id: "cpd", name: "Canal+" },
  { id: "al4", name: "Channel 4", aliases: ["All 4"] },
  { id: "clv", name: "Claro video", aliases: ["Clarovideo"] },
  { id: "crc", name: "Criterion Channel", types: ["movie"] },
  { id: "cts", name: "Curiosity Stream", aliases: ["CuriosityStream"] },
  { id: "dpe", name: "Discovery+", types: ["series"] },
  { id: "gop", name: "Globoplay" },
  { id: "hay", name: "Hayu", types: ["series"] },
  { id: "iqi", name: "iQIYI" },
  { id: "itv", name: "ITVX", aliases: ["ITV Hub"] },
  { id: "jhs", name: "JioHotstar", aliases: ["Jio Hotstar", "Hotstar", "hst"] },
  { id: "mgl", name: "MagellanTV", aliases: ["Magellan TV"] },
  { id: "mp9", name: "Movistar+" },
  { id: "mbi", name: "MUBI", types: ["movie"] },
  { id: "nfk", name: "Netflix Kids" },
  { id: "nlz", name: "NLZIET" },
  { id: "vik", name: "Rakuten Viki", aliases: ["Viki"] },
  { id: "sha", name: "Shahid VIP", aliases: ["Shahid"] },
  { id: "shd", name: "Shudder" },
  { id: "sgo", name: "Sky Go" },
  { id: "sst", name: "SkyShowtime", aliases: ["Sky Showtime"] },
  { id: "sonyliv", name: "SonyLIV", aliases: ["Sony Liv"] },
  { id: "vil", name: "Videoland" },
  { id: "zee", name: "ZEE5", aliases: ["Zee 5"] },
];

const additionalProviders: ServiceDefinition[] = [
  { id: "abc", name: "ABC" },
  { id: "amc", name: "AMC+", aliases: ["AMC Plus"] },
  { id: "binge", name: "Binge" },
  { id: "cbs", name: "CBS" },
  { id: "cbssports", name: "CBS Sports" },
  { id: "cbcgem", name: "CBC Gem" },
  { id: "crave", name: "Crave" },
  { id: "espn", name: "ESPN+", aliases: ["ESPN Plus", "ESPN"] },
  { id: "fandango", name: "Fandango at Home", aliases: ["Vudu"] },
  { id: "fawesome", name: "Fawesome" },
  { id: "fox", name: "FOX" },
  { id: "fubo", name: "Fubo", aliases: ["FuboTV"] },
  { id: "hallmark", name: "Hallmark+", aliases: ["Hallmark Movies Now"] },
  { id: "kanopy", name: "Kanopy" },
  { id: "nbc", name: "NBC" },
  { id: "pbs", name: "PBS", aliases: ["PBS Passport"] },
  { id: "pbskids", name: "PBS Kids" },
  { id: "plex", name: "Plex" },
  { id: "pluto", name: "Pluto TV", aliases: ["Pluto"] },
  { id: "roku", name: "The Roku Channel", aliases: ["Roku Channel"] },
  { id: "samsung", name: "Samsung TV Plus" },
  { id: "showtime", name: "Showtime" },
  { id: "sling", name: "Sling TV", aliases: ["Sling Freestream"] },
  { id: "stan", name: "Stan" },
  { id: "tubi", name: "Tubi", aliases: ["Tubi TV"] },
  { id: "xumo", name: "Xumo Play", aliases: ["Xumo"] },
  { id: "youtube", name: "YouTube", aliases: ["YouTube Movies"] },
];

export const featuredServiceIds = publicProviders.slice(0, 10).map((service) => service.id);
export const streamingMediaTypes = ["movie", "series", "tv", "channel"] as const;

function normalize(value: string): string {
  return value.normalize("NFKD").toLowerCase().replace(/\p{M}/gu, "").replace(/\+/g, " plus ")
    .replace(/[^a-z0-9]+/g, " ").trim();
}

const knownProviders = [...publicProviders, ...additionalProviders];
const names = knownProviders.flatMap((service) => [service.name, ...(service.aliases ?? [])]
  .map((name) => ({ service, name: normalize(name) }))).sort((a, b) => b.name.length - a.name.length);

function providerFor(ref: CatalogRef): { id: string; name: string } | undefined {
  const label = normalize(ref.def.name ?? "");
  const addonName = normalize(ref.addon.manifest.name).replace(/ (?:catalogs?|addon)$/, "");
  const nameOnly = label.replace(/ (?:movies|tv shows|series|live tv|channels)$/, "");
  if (nameOnly === "max" || addonName === "max") return publicProviders.find((entry) => entry.id === "hbm");
  const service = names.find((entry) => ["binge", "stan"].includes(entry.name)
    ? entry.name === nameOnly : ` ${label} `.includes(` ${entry.name} `));
  if (service) return service.service;

  const catalogId = normalize(ref.def.id);
  const owned = knownProviders.find((entry) => entry.id === catalogId);
  if (owned && ref.addon.manifest.id === publicCatalogAddon.manifest.id) return owned;
  const exact = names.find((entry) => entry.name === catalogId || entry.name === addonName);
  if (exact) return exact.service;

  // Catalogs can explicitly name a provider that Lantern has not seen before.
  const declared = /^(?:streaming|watch) provider (.+)$/.exec(catalogId) || /^provider (.+)$/.exec(catalogId);
  if (!declared) return;
  const name = ref.def.name?.replace(/\s*[-–:]?\s+\b(?:movies|tv shows|series|live channels)$/i, "").trim();
  if (name) return { id: `provider:${declared[1].replace(/ /g, "-")}`, name };
}

export function streamingServices(installed: CatalogRef[]): StreamingService[] {
  const groups = new Map<string, StreamingService>();
  for (const provider of publicProviders) groups.set(provider.id, { id: provider.id, name: provider.name, catalogs: [], availabilityId: provider.id });

  for (const ref of installed) {
    if (!streamingMediaTypes.some((type) => type === ref.def.type)) continue;
    const provider = providerFor(ref);
    if (!provider) continue;
    const group = groups.get(provider.id) ?? { ...provider, catalogs: [] };
    group.catalogs.push(ref);
    groups.set(provider.id, group);
  }

  for (const { id, types = ["movie", "series"] } of publicProviders) {
    const group = groups.get(id)!;
    for (const type of types) {
      if (group.catalogs.some((ref) => ref.addon.transportUrl === publicCatalogAddon.transportUrl && ref.def.type === type && ref.def.id === id)) continue;
      group.catalogs.push({ addon: publicCatalogAddon, def: { id, type } });
    }
  }
  return [...groups.values()];
}
