import assert from "node:assert/strict";
import test from "node:test";
import { watchNextPage } from "./tvPaging.ts";

test("TV paging fires once, ignores replaced and detached markers, and leaves desktop manual", () => {
  let tv = false, calls = 0, current;
  globalThis.document = { documentElement: { classList: { contains: () => tv } } };
  globalThis.window = { innerHeight: 720 };
  globalThis.IntersectionObserver = class {
    constructor(callback) { current = callback; }
    observe() {}
    disconnect() {}
  };
  const marker = { isConnected: true, style: {} };
  const load = () => calls++;
  const visible = [{ isIntersecting: true }];
  assert.equal(watchNextPage(marker, load), false);
  tv = true;
  assert.equal(watchNextPage(marker, load), true);
  const stale = current;
  watchNextPage(marker, load);
  stale(visible);
  current([{ isIntersecting: false }]);
  assert.equal(calls, 0);
  current(visible);
  current(visible);
  assert.equal(calls, 1);
  watchNextPage(marker, load);
  marker.isConnected = false;
  current(visible);
  assert.equal(calls, 1);
});
