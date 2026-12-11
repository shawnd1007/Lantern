import assert from "node:assert/strict";
import { existsSync } from "node:fs";
import { registerHooks } from "node:module";
import test from "node:test";
import { fileURLToPath } from "node:url";

const mocks = {
  "../lib/addon": `export const CINEMETA_URL = "cinemeta";
    export const searchableRefs = () => ["other", "cinemeta"].map(transportUrl => ({ addon: { transportUrl }, def: { type: "movie" } }));
    export const fetchSearchPage = ({ addon }) => addon.transportUrl === "other"
      ? Promise.resolve([{ name: "Obsession", id: "tt123", type: "movie", source: "Other" }])
      : globalThis.cinemetaResult;`,
  "../lib/genre-catalogs": "export const isLiveType = () => false;",
  "../lib/store": "export const addRecentSearch = () => {}; export const recentSearches = () => [];",
  "./board": `export const exactTitlePosterCard = item => item.source;
    export const catalogPosterCard = exactTitlePosterCard;`,
};

registerHooks({ resolve(specifier, context, next) {
  if (context.parentURL?.endsWith("/views/search.ts") && mocks[specifier]) {
    return { url: `data:text/javascript,${encodeURIComponent(mocks[specifier])}`, shortCircuit: true };
  }
  if (specifier.startsWith(".") && !/\.[a-z]+$/i.test(specifier) && context.parentURL) {
    const url = new URL(specifier + ".ts", context.parentURL);
    if (existsSync(fileURLToPath(url))) return { url: url.href, shortCircuit: true };
  }
  return next(specifier, context);
} });

class LegacyElement {
  children = [];
  dataset = {};
  hidden = true;
  isConnected = true;
  selectors = new Map();
  #text = "";

  get firstChild() { return this.children[0]; }
  get childElementCount() { return this.children.length; }
  get textContent() { return this.#text; }
  set textContent(text) {
    this.#text = text;
    for (const child of this.children) child.parentElement = null;
    this.children = [];
  }

  querySelector(selector) { return this.selectors.get(selector) ?? null; }
  querySelectorAll(selector) { return this.selectors.get(selector) ?? []; }
  contains() { return false; }
  addEventListener() {}
  setAttribute() {}
  removeAttribute() {}
  focus() { document.activeElement = this; }

  appendChild(child) { this.insertBefore(child, null); }
  insertBefore(child, sibling) {
    const from = child.parentElement;
    if (from) from.children.splice(from.children.indexOf(child), 1);
    child.parentElement = this;
    this.children.splice(sibling ? this.children.indexOf(sibling) : this.children.length, 0, child);
  }
}

test("search clears stale results and upgrades an existing focused card on older WebView", async () => {
  const host = new LegacyElement();
  const page = new LegacyElement();
  const exact = new LegacyElement();
  const grid = new LegacyElement();
  const more = new LegacyElement();
  const results = new LegacyElement();
  host.selectors.set(".search-page", page);
  for (const selector of ["#search-form", "#search-input", "#search-status", "#search-queries", "#search-related", "#search-related-toggle"]) {
    page.selectors.set(selector, new LegacyElement());
  }
  page.selectors.set("#search-results", results);
  page.selectors.set("#search-exact", exact);
  page.selectors.set("#search-more-wrap", more);
  more.selectors.set("button", new LegacyElement());
  results.selectors.set(".search-group", [exact]);
  exact.selectors.set(".grid", grid);
  grid.appendChild(new LegacyElement());

  globalThis.document = { activeElement: null, createElement() {
    return { set innerHTML(value) {
      const card = new LegacyElement();
      card.title = value;
      const label = new LegacyElement();
      label.textContent = value;
      card.appendChild(label);
      this.content = { firstElementChild: card };
    } };
  } };
  globalThis.location = { hash: "#/search/Obsession" };
  let resolveCinemeta;
  globalThis.cinemetaResult = new Promise(resolve => { resolveCinemeta = resolve; });

  const { renderSearchShell } = await import("../views/search.ts");
  renderSearchShell(host, [], "Obsession");
  assert.equal(grid.children.length, 0);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(grid.children.length, 1);
  const card = grid.firstChild;
  assert.equal(card.firstChild.textContent, "Other");
  card.focus();
  resolveCinemeta([{ name: "Obsession", id: "tt123", type: "movie", source: "Cinemeta" }]);
  await new Promise(resolve => setImmediate(resolve));
  assert.equal(grid.firstChild, card);
  assert.equal(document.activeElement, card);
  assert.equal(card.firstChild.textContent, "Cinemeta");
});
