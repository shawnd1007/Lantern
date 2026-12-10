import assert from "node:assert/strict";
import test from "node:test";
import { EXACT_TITLE, normalizeSearchTitle, searchTitleRank } from "./search-relevance.ts";

function rank(title, query) {
  return searchTitleRank(normalizeSearchTitle(title), normalizeSearchTitle(query));
}

test("the original series ranks above documentaries, fan listings, and search noise", () => {
  const query = "Game of Thrones";
  assert.equal(rank("Game of Thrones", query), EXACT_TITLE);
  assert.equal(rank("Game of Thrones: The Last Watch", query), 1);
  assert.equal(rank("Stupid for Game of Thrones", query), 2);
  assert.equal(rank("A Game of Leopard Thrones", query), 3);
  assert.equal(rank("House of the Dragon", query), undefined);
  assert.equal(rank("The Hunger Games", query), undefined);
});

test("title matching handles accents, punctuation, scripts without spaces, and unfinished queries", () => {
  assert.equal(rank("Amélie", " AMELIE "), EXACT_TITLE);
  assert.equal(rank("Spider-Man: No Way Home", "spider man no way home"), EXACT_TITLE);
  assert.equal(rank("Pride & Prejudice", "pride and prejudice"), EXACT_TITLE);
  assert.equal(rank("Schindler’s List", "Schindlers List"), EXACT_TITLE);
  assert.equal(rank("新世紀エヴァンゲリオン", "エヴァンゲリオン"), 2);
  assert.equal(rank("Game of Thrones", "game of thro"), 3);
  assert.equal(rank("Dune", "une"), undefined);
  assert.equal(rank("Dune", "..."), undefined);
});
