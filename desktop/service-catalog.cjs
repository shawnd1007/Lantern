const ENDPOINT = "https://apis.justwatch.com/graphql";

const QUERY = `
  query LanternCatalog($country: Country!, $filter: TitleFilter!, $sort: PopularTitlesSorting!, $offset: Int!) {
    popularTitles(country: $country, filter: $filter, sortBy: $sort, sortRandomSeed: 0, first: 36, offset: $offset) {
      pageInfo { hasNextPage }
      edges {
        node {
          content(country: $country, language: en) {
            title originalReleaseYear originalReleaseDate posterUrl(profile: S718)
            externalIds { imdbId }
            scoring { imdbScore }
          }
        }
      }
    }
  }`;

function posterUrl(value) {
  const id = typeof value === "string" ? /^\/poster\/(\d+)\//.exec(value)?.[1] : undefined;
  return id ? "https://images.justwatch.com/poster/" + id + "/s332/img" : undefined;
}

async function requestServiceCatalog(input, locale, fetcher = fetch) {
  const { provider, type, genre, sort, decade, query, releasedOnly, offset = 0 } = input ?? {};
  if ((provider !== undefined && (typeof provider !== "string" || !/^[a-z0-9]{2,24}$/.test(provider)))
    || !["movie", "series"].includes(type)
    || (genre !== undefined && (typeof genre !== "string" || !/^[a-z]{3}$/.test(genre)))
    || !["popular", "newest"].includes(sort)
    || (decade !== undefined && (!Number.isInteger(decade) || decade < 1900 || decade > 2100 || decade % 10 !== 0))
    || (query !== undefined && (typeof query !== "string" || query.length > 120))
    || (releasedOnly !== undefined && typeof releasedOnly !== "boolean")
    || (!Number.isInteger(offset) || offset < 0 || offset > 1000000)) {
    throw new Error("Invalid streaming catalog request.");
  }
  const country = new Intl.Locale(locale || "en-US").maximize().region;
  const currentYear = new Date().getFullYear();
  if (releasedOnly && decade > currentYear) return { items: [], country };
  const releaseYear = decade ? { min: decade, max: releasedOnly ? Math.min(decade + 9, currentYear) : decade + 9 }
    : releasedOnly ? { max: currentYear } : undefined;
  const availabilityProvider = country === "US" && provider === "hbm" ? "mxx" : provider;
  const filter = {
    ...(availabilityProvider ? { packages: [availabilityProvider] } : {}),
    objectTypes: [type === "movie" ? "MOVIE" : "SHOW"],
    monetizationTypes: ["FLATRATE", "FREE", "ADS"],
    ...(genre ? { genres: [genre] } : {}),
    ...(query ? { searchQuery: query } : {}),
    ...(releaseYear ? { releaseYear } : {})
  };
  const response = await fetcher(ENDPOINT, {
    method: "POST", redirect: "error", signal: AbortSignal.timeout(6500),
    headers: { "content-type": "application/json", accept: "application/json" },
    body: JSON.stringify({
      operationName: "LanternCatalog", query: QUERY,
      variables: { country, filter, sort: sort === "newest" ? "RELEASE_YEAR" : "POPULAR", offset }
    })
  });
  if (!response.ok) throw new Error("Streaming catalog request failed.");
  const result = await response.json();
  const page = result?.data?.popularTitles;
  if (result?.errors?.length || !Array.isArray(page?.edges) || !page.pageInfo) {
    throw new Error("Streaming catalog returned an invalid page.");
  }
  const items = page.edges.flatMap((edge) => {
    const content = edge?.node?.content;
    const id = content?.externalIds?.imdbId;
    if (typeof id !== "string" || !/^tt\d+$/.test(id) || typeof content.title !== "string" || !content.title.trim()) return [];
    return [{
      id, type, name: content.title, poster: posterUrl(content.posterUrl),
      releaseInfo: Number.isInteger(content.originalReleaseYear) ? String(content.originalReleaseYear) : undefined,
      released: typeof content.originalReleaseDate === "string" ? content.originalReleaseDate : undefined,
      imdbRating: Number.isFinite(content.scoring?.imdbScore) ? content.scoring.imdbScore.toFixed(1) : undefined
    }];
  });
  const nextOffset = offset + page.edges.length;
  return {
    items, country,
    nextOffset: page.pageInfo.hasNextPage && nextOffset > offset ? nextOffset : undefined
  };
}

module.exports = { requestServiceCatalog };
