const assert = require("node:assert/strict");

// Exercise the actual catalog redraw and focus handlers with the TV remote. Start on an empty profile.
module.exports = async function library({ evaluate, step, toTab, waitFor, width }) {
  await toTab("library");
  await step("ArrowDown");
  await waitFor(".library-collection:focus");
  await toTab("library");
  await evaluate(`(() => {
    const titles = Array.from({length:42}, (_,i) => ({
      id: "tt" + (30000 + i), name: "Test " + i, type: i % 2 ? "series" : "movie"
    }));
    const list = titles.map((item, i) => ({...item, resumeId:item.id, position:25, duration:100,
      updatedAt:1000000-i, watched:false, playedAt:1000000-i}));
    localStorage.setItem("vortx.web.library.v1", JSON.stringify(titles));
    localStorage.setItem("vortx.web.cw.v1", JSON.stringify(list.slice(0,4)));
    localStorage.setItem("lantern.playback-history.v1", JSON.stringify(list.slice(0,15)));
    window.dispatchEvent(new Event("vortx:watchlist-changed"));
  })()`);
  const at = async (key, selector) => {
    const state = await step(key);
    assert.ok(await evaluate("document.activeElement.matches(" + JSON.stringify(selector) + ")"),
      key + " expected " + selector + ", got " + state.label);
  };
  const watching = '[data-library-collection="watching"]';
  const watchlist = '[data-library-collection="watchlist"]';
  const filter = '[data-library-type="all"]';
  const card = i => ".library-tile:nth-child(" + (i + 1) + ") .library-card";
  const twoRows = async expected => {
    const visible = await evaluate(`(() => {
      const grid = document.querySelector(".library-grid").getBoundingClientRect();
      return Array.from(document.querySelectorAll(".library-card")).filter(card => {
        const b = card.getBoundingClientRect();
        return b.top >= grid.top - 1 && b.bottom <= Math.min(grid.bottom, innerHeight) + 1;
      }).length;
    })()`);
    assert.equal(visible, expected, "complete visible cards");
  };
  await at("ArrowDown", watchlist);
  await at("ArrowDown", filter);
  await at("ArrowDown", card(0));
  await at("ArrowLeft", card(0));
  await twoRows(18);
  for (let i = 1; i <= 8; i++) await at("ArrowRight", card(i));
  await at("ArrowRight", card(8));
  for (const i of [17, 26, 35, 41]) {
    await at("ArrowDown", card(i));
    await twoRows(i === 41 ? 15 : 18);
  }
  await at("ArrowDown", watching);
  await at("Enter", watching);
  await at("ArrowDown", filter);
  await at("ArrowDown", card(0));
  await twoRows(4);
  await at("ArrowDown", watching);
  await at("ArrowRight", watchlist);
  await at("Enter", watchlist);
  await at("ArrowDown", filter);
  for (const i of [0, 9, 18, 27, 36]) await at("ArrowDown", card(i));
  for (const i of [27, 18, 9, 0]) await at("ArrowUp", card(i));
  await at("ArrowUp", filter);
  for (const selector of ["[data-library-type=movie]", "[data-library-type=series]", "[data-library-sort]", "[data-library-manage]"]) {
    await at("ArrowRight", selector);
  }
  await at("ArrowUp", watchlist);
  await at("ArrowRight", "[data-library-collection=history]");
  await step("Enter");
  await at("ArrowDown", filter);
  await at("ArrowDown", card(0));
  await at("ArrowDown", card(9));
  await twoRows(15);
  await at("ArrowDown", watching);
  await at("ArrowUp", ".tab.active[data-nav=library]");
  console.log(width, "Library passed 42-title paging, two rows, all collections, tools, Up and Down wrap");
};
