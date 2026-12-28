import { test } from "node:test";
import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { Storage } from "./auth-adoption.fixtures.mjs";

globalThis.localStorage = new Storage();
globalThis.window = new EventTarget();
globalThis.document = { activeElement: null, documentElement: { dataset: {}, style: { setProperty() {}, removeProperty() {} } } };
globalThis.matchMedia = () => ({ matches: false });
globalThis.lantern = {};
globalThis.Element = class {
  constructor(dataset) { this.dataset = dataset; }
  closest() { return this; }
};
const { renderLibrary, refreshLibraryAfterRemoval } = await import("../views/library.ts");
const put = (key, value) => localStorage.setItem(key, JSON.stringify(value));

test("Library remembers the order and each type across restarts and keeps profiles independent", async () => {
  const { activeProfileId, addProfile, setActiveProfile } = await import("./profiles.ts");
  const { libraryViewKey } = await import("./store.ts");
  const owner = activeProfileId();
  const entries = [
    { id: "m2", type: "movie", name: "Zulu" },
    { id: "s", type: "series", name: "Series" },
    { id: "m1", type: "movie", name: "Alpha" },
  ];
  put("vortx.web.library.v1", entries);
  put("vortx.web.cw.v1", [{ ...entries[1], resumeId: "s:1:1", position: 5, duration: 15, updatedAt: 12 }]);
  const initial = await import("../views/library.ts?before");
  const host = hostFixture();
  initial.renderLibrary(host);
  host.click({ libraryType: "series" });
  host.click({ libraryCollection: "watchlist" });
  host.click({ libraryType: "movie" });
  host.click({ librarySort: "order" });
  host.click({ libraryManage: "toggle" });
  const reopened = await import("../views/library.ts?after");
  reopened.renderLibrary(host);
  assert.match(host.innerHTML, /Sort: A–Z/);
  assert.match(host.innerHTML, /library-type-series" aria-pressed="true"/);
  host.click({ libraryCollection: "watchlist" });
  assert.match(host.innerHTML, /library-type-movie" aria-pressed="true"/);
  assert.doesNotMatch(host.innerHTML, /data-action="remove-saved"/);
  const captions = () => Array.from(host.innerHTML.matchAll(/<strong>(.*?)<\/strong>/g), m => m[1]);
  assert.deepEqual(captions(), ["Alpha", "Zulu"]);
  const other = addProfile("Other", "🦊");
  put("vortx.web.library.v1." + other.id, entries);
  reopened.renderLibrary(host);
  assert.match(host.innerHTML, /Sort: Recent/);
  assert.deepEqual(captions(), ["Zulu", "Series", "Alpha"]);
  setActiveProfile(owner);
  reopened.renderLibrary(host);
  host.click({ libraryCollection: "watchlist" });
  assert.deepEqual(captions(), ["Alpha", "Zulu"]);
  host.click({ librarySort: "order" });
  host.click({ libraryType: "all" });
  const reset = await import("../views/library.ts?reset");
  reset.renderLibrary(host);
  host.click({ libraryCollection: "watchlist" });
  assert.match(host.innerHTML, /Sort: Recent/);
  assert.deepEqual(captions(), ["Zulu", "Series", "Alpha"]);
  localStorage.setItem(libraryViewKey(), "{bad");
  const corrupt = await import("../views/library.ts?corrupt");
  corrupt.renderLibrary(host);
  assert.match(host.innerHTML, /Sort: Recent/);
  localStorage.removeItem(libraryViewKey());
});

// Exercise the view's delegated controls using the same scoped local storage as the renderer.
function hostFixture() {
  const page = { addEventListener() {} };
  return { innerHTML: "", focused: null,
    querySelector(sel) { return sel === ".library-page" ? page : null; },
    querySelectorAll(sel) {
      if (sel !== ".library-card") return [];
      return Array.from(this.innerHTML.matchAll(/class="library-card" data-tv-key="([^"]+)"/g), ([, key]) =>
        ({ focus: () => { this.focused = key; } }));
    },
    contains() { return false; },
    click(dataset) { page.onclick({ target: new Element(dataset) }); },
  };
}

test("Library collections keep episode links, progress, title counts, and accessible multi-row tiles", () => {
  const host = hostFixture(), titles = Array.from({ length: 39 }, (_, i) => ({
    id: "title" + i, type: i % 2 ? "series" : "movie", name: "Title " + (39 - i),
  }));
  titles.push({ id: "legacy", type: "short", name: { old: "shape" }, poster: ["https://example.invalid/"], playedAt: "not a date" });
  put("vortx.web.library.v1", [...titles, null, { name: "no id" }]);
  put("vortx.web.cw.v1", [{ ...titles[1], name: "<Series & friends>", resumeId: "title1:2:3", position: 25, duration: 100, updatedAt: 12 }]);
  put("lantern.playback-history.v1", [{ ...titles[1], resumeId: "title1:2:3", episode: "S2E3 · Storm", playedAt: 42, watched: true }]);
  renderLibrary(host);
  assert.match(host.innerHTML, /<ul class="library-grid"/);
  assert.doesNotMatch(host.innerHTML, /class="rail"/);
  assert.match(host.innerHTML, /href="#\/detail\/series\/title1\?episode=title1%3A2%3A3"/);
  assert.match(host.innerHTML, /&lt;Series &amp; friends&gt;/);
  assert.match(host.innerHTML, /S2E3 · Storm/);
  assert.match(host.innerHTML, />25%<\/span>/);
  assert.match(host.innerHTML, /data-tv-key="library-watching-open-series-title1:2:3"/);

  host.click({ libraryCollection: "watchlist" });
  assert.match(host.innerHTML, /40 titles/);
  assert.equal(host.querySelectorAll(".library-card").length, 36);
  assert.doesNotMatch(host.innerHTML, /data-action="remove-saved"/);
  host.click({ libraryMore: "" });
  assert.equal(host.querySelectorAll(".library-card").length, 40);
  assert.equal(host.focused, "library-watchlist-open-movie-title36");
  assert.match(host.innerHTML, /<strong>legacy<\/strong><small>short<\/small>/);
  assert.doesNotMatch(host.innerHTML, /<img[^>]*example\.invalid/);
  renderLibrary(host);
  assert.equal(host.querySelectorAll(".library-card").length, 40, "returning to Library preserves the loaded page");

  host.click({ libraryType: "series" });
  assert.match(host.innerHTML, /19 of 40 titles/);
  host.click({ librarySort: "order" });
  const captions = [...host.innerHTML.matchAll(/<strong>(Title \d+)<\/strong>/g)].map(([,name]) => name);
  assert.deepEqual(captions, [...captions].sort((a,b) => a.localeCompare(b)));
  host.click({ libraryManage: "toggle" });
  assert.equal((host.innerHTML.match(/data-action="remove-saved"/g) || []).length, 19);
  const rmId = /data-library-index="2" data-id="([^"]+)"/.exec(host.innerHTML)[1];
  put("vortx.web.library.v1", titles.filter(t => t.id !== rmId));
  refreshLibraryAfterRemoval(host, { dataset: { libraryIndex: "2" } });
  assert.match(host.innerHTML, /18 of 39 titles/);
  assert.equal(host.focused, [...host.innerHTML.matchAll(/class="library-card" data-tv-key="([^"]+)"/g)][2][1]);
  host.click({ libraryCollection: "history" });
  assert.match(host.innerHTML, />Watched<\/span>/);
  assert.match(host.innerHTML, /1 entry</);
  assert.doesNotMatch(host.innerHTML, /data-library-manage/);

  const css = readFileSync(new URL("../styles/library.css", import.meta.url), "utf8");
  assert.match(css, /\.library-grid\s*\{[^}]*display:\s*grid[^}]*repeat\(2,\s*minmax\(0,\s*1fr\)\)/);
  assert.match(css, /\.tv \.library-grid\s*\{[^}]*repeat\(6,/);
});

test("Android launch selects Watchlist once and preserves explicit routes", async () => {
  globalThis.localStorage = new Storage();
  globalThis.lantern = { platform: "android" };
  const { saveStartPage, launchWatchlist } = await import("./startPage.ts");
  assert.equal(launchWatchlist(""), false);
  saveStartPage("watchlist");
  assert.equal(launchWatchlist("#/approve"), false);
  assert.equal(launchWatchlist(""), true);
  const item = { id: "film", name: "Film", type: "movie" };
  put("vortx.web.cw.v1", [{ ...item, resumeId: "film", position: 5, duration: 15, updatedAt: Date.now() }]);
  const lib = await import("../views/library.ts?launch");
  const host = hostFixture();
  lib.openWatchlistOnLaunch();
  lib.renderLibrary(host);
  assert.match(host.innerHTML, /library-collection-watchlist" aria-pressed="true"/);
  host.click({ libraryCollection: "watching" });
  lib.renderLibrary(host);
  assert.match(host.innerHTML, /library-collection-watching" aria-pressed="true"/);
  saveStartPage("home");
  assert.equal(launchWatchlist(""), false);
});
