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

test("provider pages advance independently and de-duplicate titles across pages", async () => {
  const offsets = [];
  globalThis.lantern = { requestServiceCatalog: async (request) => {
    offsets.push(request.offset);
    assert.equal(request.provider, "nfx");
    assert.equal(request.genre, "doc");
    return request.offset
      ? { items: [title("tt2", "2025-01-01"), title("tt1")], country: "US" }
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
