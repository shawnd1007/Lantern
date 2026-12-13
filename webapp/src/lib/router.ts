// A minimal hash router. Routes are shareable (the URL fully describes the surface) per the web rules'
// "URL as state" guidance: filters/search/active title all live in the hash, so a refresh or a shared
// link restores the same view. Hash routing keeps Cloudflare Pages config trivial (no SPA rewrite
// needed for navigation, only the index fallback for deep links - see public/_redirects).

import type { OnDemandType } from "./genre-catalogs";

export interface CatalogRoute {
  name: "catalog";
  genre?: string;
  service?: string;
  myServices?: boolean;
  type?: OnDemandType;
  sort?: "newest";
  decade?: number;
  query?: string;
  fromHome?: boolean;
  fromServices?: OnDemandType;
}

export type Route =
  | { name: "home" }
  | { name: "discover"; type: string }
  | { name: "search"; query: string }
  | { name: "detail"; type: string; id: string; videoId?: string }
  | { name: "addons" }
  | { name: "setup" }
  | { name: "library" }
  | { name: "live" }
  | { name: "genres" }
  | { name: "services"; type: OnDemandType }
  | CatalogRoute
  | { name: "settings" }
  | { name: "login" }
  | { name: "approve" }; // QR device approval; ?c=&k= ride in the hash query, read by the approve view

/** Parse the current `location.hash` into a typed Route, defaulting to Home. */
export function parseRoute(hash = location.hash): Route {
  try {
    return parseHash(hash);
  } catch {
    // A malformed percent escape in a shared/hand-edited hash must not disable navigation.
    return { name: "home" };
  }
}

function parseHash(rawHash: string): Route {
  const hash = rawHash.replace(/^#\/?/, "");
  const [rawPath, ...rest] = hash.split("/");
  const path = rawPath.split("?")[0]; // strip a query string (e.g. #/approve?c=..&k=..)
  const tail = rest.join("/");

  switch (path) {
    case "discover":
      return { name: "discover", type: decodeURIComponent(rest[0] ?? "movie") };
    case "search":
      return { name: "search", query: decodeURIComponent(tail) };
    case "detail": {
      const type = decodeURIComponent(rest[0] ?? "");
      const [encodedId, episode] = rest.slice(1).join("/").split("?episode=", 2);
      const id = decodeURIComponent(encodedId);
      if (type && id) return episode ? { name: "detail", type, id, videoId: decodeURIComponent(episode) } : { name: "detail", type, id };
      return { name: "home" };
    }
    case "addons":
      return { name: "addons" };
    case "setup":
      return { name: "setup" };
    case "library":
      return { name: "library" };
    case "live":
      return { name: "live" };
    case "genres":
      return { name: "genres" };
    case "services":
      return { name: "services", type: tail === "series" ? "series" : "movie" };
    case "catalog": {
      const query = new URLSearchParams(rawPath.split("?")[1]);
      const type = query.get("type");
      const decade = Number(query.get("decade"));
      const from = query.get("from");
      return {
        name: "catalog", genre: query.get("genre") || undefined, service: query.get("service") || undefined,
        ...(query.get("services") === "mine" && !query.get("service") ? { myServices: true } : {}),
        type: type === "movie" || type === "series" ? type : undefined,
        sort: query.get("sort") === "newest" ? "newest" : undefined,
        decade: decade >= 1900 && decade <= 2100 && decade % 10 === 0 ? decade : undefined,
        query: query.get("q")?.trim().slice(0, 120) || undefined,
        fromHome: from === "home" || undefined,
        ...(from === "services-movie" || from === "services-series"
          ? { fromServices: from === "services-series" ? "series" : "movie" } as const : {}),
      };
    }
    case "settings":
      return { name: "settings" };
    case "login":
      return { name: "login" };
    case "approve":
      return { name: "approve" };
    default:
      return { name: "home" };
  }
}

/** Build a hash for a route (used by anchors + programmatic navigation). */
export function hashFor(route: Route): string {
  switch (route.name) {
    case "home":
      return "#/";
    case "discover":
      return `#/discover/${encodeURIComponent(route.type)}`;
    case "search":
      return `#/search/${encodeURIComponent(route.query)}`;
    case "detail":
      return `#/detail/${encodeURIComponent(route.type)}/${encodeURIComponent(route.id)}` +
        (route.videoId ? `?episode=${encodeURIComponent(route.videoId)}` : "");
    case "addons":
      return "#/addons";
    case "setup":
      return "#/setup";
    case "library":
      return "#/library";
    case "live":
      return "#/live";
    case "genres":
      return "#/genres";
    case "services":
      return "#/services/" + route.type;
    case "catalog": {
      const query = new URLSearchParams();
      if (route.service) query.set("service", route.service);
      else if (route.myServices) query.set("services", "mine");
      if (route.genre) query.set("genre", route.genre);
      if (route.type) query.set("type", route.type);
      if (route.sort) query.set("sort", route.sort);
      if (route.decade) query.set("decade", String(route.decade));
      if (route.query) query.set("q", route.query);
      if (route.fromHome) query.set("from", "home");
      else if (route.fromServices) query.set("from", "services-" + route.fromServices);
      return "#/catalog?" + query;
    }
    case "settings":
      return "#/settings";
    case "login":
      return "#/login";
    case "approve":
      return "#/approve";
  }
}

/** Navigate to a route (updates the hash, which triggers the onRouteChange listener). */
export function navigate(route: Route, { replace = false } = {}): void {
  const hash = hashFor(route);
  if (!replace) {
    location.hash = hash;
  } else if (location.hash !== hash) {
    history.replaceState(history.state, "", hash);
    window.dispatchEvent(new Event("hashchange"));
  }
}

/** Subscribe to route changes; fires once immediately with the current route. */
export function onRouteChange(handler: (route: Route) => void): void {
  window.addEventListener("hashchange", () => handler(parseRoute()));
  handler(parseRoute());
}
