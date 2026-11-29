const assert = require("node:assert/strict");
const test = require("node:test");
const { physicalViewport } = require("./video-surface.cjs");

test("video bounds use physical pixels with consistent edges at fractional DPI", () => {
  assert.deepEqual(physicalViewport({ left: 12.25, top: 56, right: 956.25, bottom: 602.5, scale: 1.25 }),
    [15, 70, 1180, 683]);
});

test("invalid or collapsed viewports do not reach the Windows child window", () => {
  const base = { left: 12, top: 56, right: 956, bottom: 600, scale: 1 };
  for (const rect of [null, { ...base, right: 12 }, { ...base, scale: 0 }, { ...base, left: Infinity }]) {
    assert.equal(physicalViewport(rect), null);
  }
});
