import test from "node:test";
import assert from "node:assert/strict";
import { streamSummary } from "./streamSummary.ts";

test("TV stats distinguish quiet downloads from stalls and omit unknown bitrates", () => {
  const sample = { mbps: 0, bufferMs: 12345, stalls: 0, dropped: 0, underruns: 0 };
  assert.equal(streamSummary(undefined), "");
  assert.match(streamSummary(sample), /0.0 Mbps · Buffer 12.3 s/);
  assert.doesNotMatch(streamSummary(sample), /last|Video avg|undefined/);
  const text = streamSummary({ ...sample, video: "video/hevc", audio: "audio/true-hd", height: 2160,
    videoMbps: 75, stalls: 1, lastMbps: 0, dropped: 32, underruns: 2 });
  assert.match(text, /Video avg 75.0 Mbps · 2160p HEVC TRUE-HD/);
  assert.match(text, /Stalls 1 \(last 0.0 Mbps\) · Dropped frames 32 · Audio underruns 2/);
});
