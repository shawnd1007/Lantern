import assert from "node:assert/strict";
import test from "node:test";
import { streamingServices } from "./streaming-catalogs.ts";

const ref = (id, name, type = "movie", addon = "Fixture Catalogs") => ({
  addon: { transportUrl: "https://catalog.example/manifest.json", manifest: { id: "fixture", name: addon } },
  def: { id, name, type },
});

test("the public lineup includes 37 services and shows only available media types", () => {
  const providers = new Map(streamingServices([]).map((provider) => [provider.id, provider]));
  assert.equal(providers.size, 37);
  assert.deepEqual(providers.get("pcp").catalogs.map((ref) => ref.def.type), ["movie", "series"]);
  assert.equal(providers.get("pmp").name, "Paramount+ / CBS");
  assert.deepEqual(providers.get("dpe").catalogs.map((ref) => ref.def.type), ["series"]);
  assert.deepEqual(providers.get("crc").catalogs.map((ref) => ref.def.type), ["movie"]);
  assert.equal(providers.has("tubi"), false);
});

test("installed provider feeds are preferred, including standalone live and newly declared providers", () => {
  const kids = ref("kid-films", "Netflix Kids Movies");
  const tubi = ref("movies", "Movies", "movie", "Tubi Catalogs");
  const cbs = ref("live", "CBS Live TV", "tv");
  const newProvider = ref("streaming-provider:mystery", "Mystery Cinema TV Shows", "series");
  const unrelated = ref("popular", "Binge-worthy Movies");
  const providers = new Map(streamingServices([kids, tubi, cbs, newProvider, unrelated]).map((provider) => [provider.id, provider]));
  assert.strictEqual(providers.get("nfk").catalogs[0], kids);
  assert.equal(providers.get("nfx").catalogs.includes(kids), false);
  assert.strictEqual(providers.get("tubi").catalogs[0], tubi);
  assert.strictEqual(providers.get("cbs").catalogs[0], cbs);
  assert.equal(providers.get("provider:mystery").name, "Mystery Cinema");
  assert.equal(providers.has("binge"), false);
});
