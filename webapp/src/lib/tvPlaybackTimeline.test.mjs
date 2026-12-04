import assert from "node:assert/strict";
import { test } from "node:test";
import { TvPlaybackTimeline } from "./tvPlaybackTimeline.ts";

function mount(t) {
  const progress = {};
  const attributes = new Map();
  const requests = [];
  const slider = {
    querySelector: () => progress,
    style: { setProperty() {} },
    setAttribute: (name, value) => attributes.set(name, value),
    focus() { document.activeElement = this; },
  };
  const elapsed = {};
  globalThis.document = { activeElement: null };
  globalThis.lantern = { async seekTo(position) { requests.push(position); } };
  t.after(() => {
    delete globalThis.document;
    delete globalThis.lantern;
  });
  return { timeline: new TvPlaybackTimeline(slider, elapsed, String), progress, elapsed, slider, requests, attributes };
}

test("TV timeline accumulates remote presses and commits one absolute seek past playback polls", (t) => {
  const { timeline, progress, elapsed, slider, requests, attributes } = mount(t);
  timeline.sync(7200, 100, true);
  timeline.focus();
  assert.equal(document.activeElement, slider);
  assert.equal(slider.tabIndex, 0);
  assert.equal(timeline.handleKey("ArrowRight"), true);
  timeline.sync(7200, 101, true);
  timeline.handleKey("ArrowRight");
  assert.equal(progress.value, 244);
  assert.equal(elapsed.textContent, "244");
  assert.equal(attributes.get("aria-valuetext"), "244 of 7200");
  assert.deepEqual(requests, []);
  slider.onclick();
  assert.deepEqual(requests, [244]);
  assert.equal(timeline.isPreviewing(), false);
});

test("TV timeline clamps previews and drops them on blur or when the stream becomes unseekable", (t) => {
  const { timeline, progress, slider, requests, attributes } = mount(t);
  timeline.sync(100, 99, true);
  timeline.focus();
  timeline.handleKey("ArrowRight");
  assert.equal(progress.value, 100);
  slider.onblur();
  assert.equal(progress.value, 99);
  timeline.sync(100, 1, true);
  timeline.handleKey("ArrowLeft");
  assert.equal(progress.value, 0);
  timeline.sync(100, 70, false);
  assert.equal(progress.value, 70);
  assert.equal(slider.tabIndex, -1);
  assert.equal(attributes.get("aria-disabled"), "true");
  assert.equal(timeline.handleKey("ArrowRight"), false);
  slider.onclick();
  assert.deepEqual(requests, []);
});
