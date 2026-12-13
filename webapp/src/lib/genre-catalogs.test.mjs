import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import test from "node:test";
import { fileURLToPath } from "node:url";

registerHooks({ resolve(specifier, context, next) {
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const file = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(file))) return { url: file.href, shortCircuit: true };
  }
  return next(specifier, context);
} });

const { createGenreFeed, genreDefinitions, streamingCatalogServices } = await import("./genre-catalogs.ts");
const { hashFor, parseRoute } = await import("./router.ts");
const documentary = genreDefinitions.find((genre) => genre.id === "documentary");
const title = (id, released = "2024-03-01") => ({ id, name: id, type: "movie", released, genres: ["Documentary"] });

test("catalog links restore the provider, genre, type and date filters", () => {
  const route = { name: "catalog", service: "provider:sample", genre: "documentary",
    type: "movie", sort: "newest", decade: 2020, query: "ocean life", fromHome: true };
  globalThis.location = { hash: hashFor(route) };
  assert.deepEqual(parseRoute(), route);
});

test("My Services keeps its scope and filters and merges only the selected provider catalogs", async () => {
  const route = { name: "catalog", service: undefined, myServices: true, genre: "documentary",
    type: "movie", sort: "newest", decade: 2020, query: "ocean", fromHome: true };
  assert.deepEqual(parseRoute(hashFor(route)), route);

  const requests = [];
  globalThis.lantern = { requestServiceCatalog: async (request) => {
    requests.push(request);
    return { items: [title("tt1"), title(request.provider === "nfx" ? "tt2" : "tt3")], country: "US" };
  } };
  const services = streamingCatalogServices([]).filter((entry) => ["nfx", "hbm"].includes(entry.id));
  const feed = createGenreFeed([], { ...route, genre: documentary, services });
  await feed.next();
  assert.deepEqual(requests.map((entry) => entry.provider), ["nfx", "hbm"]);
  assert.ok(requests.every((entry) => entry.type === "movie" && entry.genre === "doc" &&
    entry.sort === "newest" && entry.decade === 2020 && entry.query === "ocean"));
  assert.deepEqual(feed.items.map((item) => item.id), ["tt1", "tt2", "tt3"]);
  assert.equal(createGenreFeed([], { services: [] }).more, false);
});

test("streaming catalog links return to the chosen Movies or TV Shows directory", () => {
  const route = parseRoute(hashFor({ name: "catalog", service: "hlu", type: "series", fromServices: "series" }));
  assert.equal(route.service, "hlu");
  assert.equal(route.type, "series");
  assert.equal(route.fromServices, "series");
  assert.deepEqual(parseRoute(hashFor({ name: "services", type: route.fromServices })), { name: "services", type: "series" });
});

test("provider pages advance independently and de-duplicate titles across pages", async () => {
  const offsets = [];
  globalThis.lantern = { requestServiceCatalog: async (request) => {
    offsets.push(request.offset);
    assert.equal(request.provider, "nfx");
    assert.equal(request.genre, "doc");
    return request.offset
      ? { items: [title("tt1"), title("tt2", "2025-01-01")], country: "US" }
      : { items: [title("tt1")], country: "US", nextOffset: 36 };
  } };
  const service = streamingCatalogServices([]).find((entry) => entry.id === "nfx");
  const feed = createGenreFeed([], { service, type: "movie", genre: documentary, sort: "newest" });
  await feed.next();
  assert.equal(feed.more, true);
  await feed.next();
  assert.deepEqual(offsets, [0, 36]);
  assert.deepEqual(feed.items.map((item) => item.id), ["tt2", "tt1"]);
  assert.equal(feed.more, false);
});

test("provider advances past empty sanitized pages and stops at a repeated set of titles", async () => {
  const offsets = [];
  const items = [title("tt1"), title("tt2")];
  const pages = [[], [], items, items.toReversed()];
  globalThis.lantern = { async requestServiceCatalog({ offset }) {
    offsets.push(offset);
    return { items: pages[offset / 36], country: "US", nextOffset: offset + 36 };
  } };
  const service = streamingCatalogServices([]).find((entry) => entry.id === "nfx");
  const feed = createGenreFeed([], { service, type: "movie" });
  for (let i = 0; i < 4; i++) {
    assert.equal(feed.more, true);
    await feed.next();
  }
  assert.deepEqual(offsets, [0, 36, 72, 108]);
  assert.deepEqual(feed.items.map((item) => item.id), ["tt1", "tt2"]);
  assert.equal(feed.more, false);
});

test("provider failure falls back to its add-on only, and ignores wrong-genre results", async () => {
  const requests = [];
  globalThis.lantern = {
    async requestServiceCatalog() { throw Error("offline"); },
    async requestAddon(url) {
      requests.push(new URL(url).pathname);
      return { metas: [title("tt1"), { ...title("tt2"), genres: ["Horror"] }] };
    },
  };
  const service = streamingCatalogServices([]).find((entry) => entry.id === "hbm");
  const feed = createGenreFeed([], { service, type: "movie", genre: documentary });
  await feed.next();
  assert.deepEqual(requests, ["/catalog/movie/hbm.json"]);
  assert.deepEqual(feed.items.map((item) => item.id), ["tt1"]);
  assert.equal(feed.usingFallback, true);
  assert.equal(feed.more, false);
});

test("popular genre paging uses both Cinemeta types and maintains offsets", async () => {
  const paths = [];
  globalThis.lantern = { async requestAddon(url) {
    paths.push(new URL(url).pathname);
    return { metas: url.includes("skip") ? [] : [title("tt10")] };
  } };
  const feed = createGenreFeed([], { genre: documentary });
  await feed.next();
  await feed.next();
  assert.deepEqual(paths, ["/catalog/movie/top/genre=Documentary.json", "/catalog/series/top/genre=Documentary.json",
    "/catalog/movie/top/genre=Documentary&skip=1.json", "/catalog/series/top/genre=Documentary&skip=1.json"]);
  assert.deepEqual(feed.items.map((item) => item.type), ["movie", "series"]);
  assert.equal(feed.more, false);
});

test("add-on pages keep new results when the first title overlaps", async () => {
  const paths = [];
  const pages = [[title("tt1"), title("tt2")], [title("tt1"), title("tt3")], [title("tt3"), title("tt1")]];
  globalThis.lantern = { async requestAddon(url) {
    paths.push(new URL(url).pathname);
    return { metas: pages[paths.length - 1] };
  } };
  const feed = createGenreFeed([], { genre: documentary, type: "movie" });
  for (let i = 0; i < 3; i++) {
    assert.equal(feed.more, true);
    await feed.next();
  }
  assert.deepEqual(paths, ["/catalog/movie/top/genre=Documentary.json", "/catalog/movie/top/genre=Documentary&skip=2.json",
    "/catalog/movie/top/genre=Documentary&skip=4.json"]);
  assert.deepEqual(feed.items.map((item) => item.id), ["tt1", "tt2", "tt3"]);
  assert.equal(feed.more, false);
});
