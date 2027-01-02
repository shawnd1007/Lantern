const test = require("node:test");
const assert = require("node:assert/strict");
const { parseTimings, delayAt, DialogueSync, TimingCache, SubtitleController } = require("./subtitle-sync.cjs");

const lines = [];
for (let start = 0, i = 1; start < 3000; i++) {
  const end = start + 1 + Math.sin(i * 17.21) * .6 + i % 3;
  lines.push([start, end]);
  start = end + .1 + (Math.sin(i * 23.56) + 1) * 1.1;
}

function play(sync, at, seconds, offset, rate = 1) {
  let line = 0;
  for (let frame = 0; frame < seconds * 20; frame++) {
    const t = at + frame / 20 + .001;
    const subtitleTime = (t - offset) / rate;
    while (lines[line][1] < subtitleTime) line++;
    sync.frame(t, (subtitleTime >= lines[line][0] ? .1 : .001) * (1 + Math.sin(frame * 1.2) * .5));
  }
}

test("reads SRT and WebVTT cue times, ignoring invalid cues and dialogue text", () => {
  assert.deepEqual(parseTimings("WEBVTT\n\n00:14.507 --> 00:16.504 align:start\nline\n" +
    "01:02:03,320 --> 01:02:05,000\ntext\n00:40.000 --> 00:39.000"), [[14.507, 16.504], [3723.32, 3725]]);
});

test("tracks timing jumps and restores different offsets near different scenes", () => {
  const cache = new TimingCache();
  const sync = new DialogueSync(lines, "test", cache, 0);
  play(sync, 100, 85, 1);
  assert.ok(Math.abs(sync.fit?.shift - 1) <= .1);
  play(sync, 185, 95, 4.5);
  assert.ok(Math.abs(sync.fit?.shift - 4.5) <= .1);
  play(sync, 2080, 85, 6);
  assert.ok(Math.abs(sync.fit?.shift - 6) <= .1);
  sync.reset(123);
  assert.ok(Math.abs(sync.fit?.shift - 1) <= .1);
  assert.equal(new DialogueSync(lines, "other", cache, 123).fit, undefined);
  assert.equal(new DialogueSync(lines.slice(1), "test", cache, 123).fit, undefined);
});

test("matches fast DVD timings even when the drift exceeds a minute", () => {
  const rate = 25 * 1001 / 24000;
  const sync = new DialogueSync(lines, "test", new TimingCache(), 2000);
  play(sync, 2000, 70, -12, rate);
  assert.equal(sync.fit?.rate, rate);
  assert.ok(Math.abs(delayAt(sync.fit, 2060) - (2060 - (2060 + 12) / rate)) < .15);
});

test("silence, sparse captions and a short sample cannot trigger a correction", () => {
  const sync = new DialogueSync(lines, "test", new TimingCache(), 0);
  for (let i = 0; i < 1600; i++) sync.frame(i / 20, 0);
  assert.equal(sync.fit, undefined);
  play(sync, 100, 25, 2);
  assert.equal(sync.fit, undefined);
  const sparse = new DialogueSync(lines.slice(0, 4), "test", new TimingCache(), 0);
  play(sparse, 0, 75, 0);
  assert.equal(sparse.fit, undefined);
});

test("manual adjustments cancel analysis and never bleed into another track", async () => {
  const calls = [];
  const timing = new SubtitleController(async args => { calls.push(args); return { ok: true }; }, new TimingCache(), "test");
  timing.id = 2;
  timing.url = "https://example.test/test.srt";
  timing.sync = new DialogueSync(lines, "test", timing.cache, 0);
  timing.filter = true;
  await timing.adjust(2.5);
  assert.equal(timing.state, "manual");
  assert.equal(timing.sync, undefined);
  timing.select("no", undefined, 0);
  timing.select(2, "https://example.test/test.srt", 0);
  assert.deepEqual(calls.filter(c => c[1] === "sub-delay").map(c => c[2]), [2.5, 0, 2.5]);
});
test("signed corrections for early and late captions, seek and reopened track", () => {
  for (const offset of [-3.4, 2.25]) {
    const cache = new TimingCache();
    const sync = new DialogueSync(lines, "episode", cache, 0);
    play(sync, 100, 195, offset);
    assert.ok(Math.abs(delayAt(sync.fit, 280) - offset) < .11);
    sync.reset(1400);
    assert.ok(Math.abs(delayAt(sync.fit, 1400) - offset) < .11);
    const reopened = new DialogueSync(lines, "episode", cache, 1450);
    assert.ok(Math.abs(delayAt(reopened.fit, 1450) - offset) < .11);
  }
});

test("new frame rate keeps its own intercept when the old delay agrees locally", () => {
  const sync = new DialogueSync(lines, "cut", new TimingCache(), 800);
  const rate = 25 * 1001 / 24000;
  sync.fit = {at:800, shift:delayAt({rate,shift:-12},840),rate:1};
  play(sync, 800, 48, -12, rate);
  assert.equal(sync.fit.rate, rate);
  assert.ok(Math.abs(sync.fit.shift + 12) < .15);
});

test("reads ASS centiseconds without storing dialogue", () => {
  assert.deepEqual(parseTimings("Dialogue: 0,0:01:02.34,0:01:05.00,Default,,0,0,0,,Hello"), [[62.34,65]]);
});
