const assert = require("node:assert/strict");
const test = require("node:test");
const { requestServiceCatalog } = require("./service-catalog.cjs");

test("provider paging sends region, genre, release filters and advances over incompatible titles", async () => {
  const result = await requestServiceCatalog({
    provider: "pcp", type: "series", genre: "doc", sort: "newest", decade: 2020, offset: 36
  }, "en-US", async (url, options) => {
    assert.equal(url, "https://apis.justwatch.com/graphql");
    assert.equal(options.method, "POST");
    assert.equal(options.redirect, "error");
    assert.deepEqual(JSON.parse(options.body).variables, {
      country: "US", filter: {
        packages: ["pcp"], objectTypes: ["SHOW"], monetizationTypes: ["FLATRATE", "FREE", "ADS"],
        genres: ["doc"], releaseYear: { min: 2020, max: 2029 }
      }, sort: "RELEASE_YEAR", offset: 36
    });
    return Response.json({ data: { popularTitles: {
      pageInfo: { hasNextPage: true }, edges: [null, { node: { content: {
        title: "Fixture", externalIds: { imdbId: "tt123" }, originalReleaseYear: 2025,
        originalReleaseDate: "2025-07-02", posterUrl: "/poster/123/{profile}/{format}", scoring: { imdbScore: 8.2 }
      } } }]
    } } });
  });
  assert.equal(result.country, "US");
  assert.equal(result.nextOffset, 38);
  assert.deepEqual(result.items, [{
    id: "tt123", type: "series", name: "Fixture", releaseInfo: "2025",
    released: "2025-07-02", poster: "https://images.justwatch.com/poster/123/s332/img", imdbRating: "8.2"
  }]);
});

test("the popular genre feed can use availability across streaming providers", async () => {
  const result = await requestServiceCatalog({ type: "movie", genre: "doc", sort: "popular" }, "en-US",
    async (_url, options) => {
      const { filter } = JSON.parse(options.body).variables;
      assert.deepEqual(filter, { objectTypes: ["MOVIE"], monetizationTypes: ["FLATRATE", "FREE", "ADS"], genres: ["doc"] });
      return Response.json({ data: { popularTitles: { pageInfo: { hasNextPage: false }, edges: [] } } });
    });
  assert.deepEqual(result.items, []);
  assert.equal(result.nextOffset, undefined);
});

test("US HBO Max uses the active package and released-only browsing caps the year", async () => {
  const currentYear = new Date().getFullYear();
  await requestServiceCatalog({ provider: "hbm", type: "movie", sort: "newest", releasedOnly: true }, "en-US",
    async (_url, options) => {
      const { filter } = JSON.parse(options.body).variables;
      assert.deepEqual(filter.packages, ["mxx"]);
      assert.deepEqual(filter.releaseYear, { max: currentYear });
      return Response.json({ data: { popularTitles: { pageInfo: { hasNextPage: false }, edges: [] } } });
    });
});

test("invalid inputs stay local and upstream errors allow the add-on fallback", async () => {
  const valid = { provider: "nfx", type: "movie", sort: "popular" };
  await assert.rejects(requestServiceCatalog({ ...valid, offset: -1 }, "en-US", () => assert.fail("sent invalid input")),
    /Invalid streaming catalog request/);
  await assert.rejects(requestServiceCatalog(valid, "en-US", async () =>
    Response.json({ errors: [{ message: "fixture" }] })), /invalid page/);
});
