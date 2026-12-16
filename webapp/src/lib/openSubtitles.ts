import type { Addon } from "./types";

// Keep startup independent of this optional service and only expose its subtitle resource.
export const openSubtitles: Addon = {
  transportUrl: "https://opensubtitles-v3.strem.io/manifest.json",
  manifest: {
    id: "org.stremio.opensubtitlesv3", name: "OpenSubtitles v3", version: "1.0.0",
    description: "Subtitles for movies and series in your preferred language.",
    resources: ["subtitles"], types: ["movie", "series"], idPrefixes: ["tt"], catalogs: [],
  },
};

export function isOpenSubtitles(url: string): boolean {
  return url.trim().replace(/\/+$/, "").toLowerCase() === openSubtitles.transportUrl;
}
