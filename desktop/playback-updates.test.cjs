const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { endedNormally, isAddonErrorVideo, isAddonErrorRequest, isCurlCertificateError, isUnavailableMedia, englishAudio } = require("./playback-policy.cjs");
const { SleepTimer } = require("./sleep-timer.cjs");
const { createWindowsUpdates } = require("./updates.cjs");

test("known playback error redirects are recognized without treating ordinary paths or headers as errors", () => {
  assert.equal(isAddonErrorVideo("https://example.invalid/static/no_matching_file.mp4?test=1"), true);
  assert.equal(isAddonErrorVideo("https://example.invalid/movies/500.mp4"), false);
  assert.equal(isAddonErrorVideo("https://example.invalid/error/This%20content%20is%20unavailable.mp4"), true);
  assert.equal(isAddonErrorRequest({ prefix: "curl", text: "> GET /static/403.mp4 HTTP/1.1" }), true);
  assert.equal(isAddonErrorRequest({ prefix: "curl", text: "< location: /static/downloading.mp4" }), true);
  assert.equal(isAddonErrorRequest({ prefix: "curl", text: "< HTTP/2 503" }), true);
  assert.equal(isAddonErrorRequest({ prefix: "curl", text: "< HTTP/1.1 416 Range Not Satisfiable" }), false);
  assert.equal(isAddonErrorRequest({ prefix: "cplayer", text: "> GET /static/403.mp4 HTTP/1.1" }), false);
});

test("ElfHosted's playable HLS error slate is rejected before playback starts", () => {
  const slate = "https://slate.elfhosted.com/slate.m3u8?ticket=fixture";
  assert.equal(isAddonErrorVideo(slate), true);
  assert.equal(isAddonErrorRequest({ prefix: "curl", text: "< location: " + slate }), true);
  assert.equal(isAddonErrorVideo("https://media.example/slate.m3u8"), false);
  assert.equal(isAddonErrorVideo("https://slate.elfhosted.com.example/slate.m3u8"), false);
  assert.equal(isAddonErrorVideo("https://media.example/episode.m3u8?redirect=" + slate), false);
});

test("only the native curl certificate verification error requests Windows trust", () => {
  const error = { prefix: "curl", level: "error", text: "TLS certificate verification failed.\nThis usually means an outdated CA bundle." };
  assert.equal(isCurlCertificateError(error), true);
  assert.equal(isCurlCertificateError({ ...error, level: "trace" }), false);
  assert.equal(isCurlCertificateError({ ...error, prefix: "ffmpeg/tls" }), false);
  assert.equal(isCurlCertificateError({ ...error, text: "The requested title is TLS certificate verification failed." }), false);
  assert.equal(isCurlCertificateError({ ...error, text: "error: Timeout was reached" }), false);
});

test("premature termination advances sources and a genuine finish ends the video", () => {
  assert.equal(endedNormally("eof", { loaded: true, live: false, duration: 1200, position: 353 }), false);
  assert.equal(endedNormally("eof", { loaded: true, live: false, duration: 24, position: 23.8 }), true);
  assert.equal(endedNormally("error", { loaded: true, live: false, duration: 24, position: 23.8 }), false);
  assert.equal(endedNormally("eof", { loaded: false, live: false, duration: 24, position: 24 }), false);
  assert.equal(endedNormally("eof", { loaded: true, live: true, duration: 0, position: 10 }), false);
  assert.equal(endedNormally("eof", { loaded: true, live: true, duration: 12, position: 12 }), false);
});

test("an error clip can load as ordinary playable media", () => {
  const error = { metadata: { TITLE: "This content is currently unavailable." }, format: "mov,mp4", duration: 8 };
  assert.equal(isUnavailableMedia(error), true);
  assert.equal(isUnavailableMedia({ ...error, title: "This content is currently unavailable." }), false);
  assert.equal(isUnavailableMedia({ metadata: {}, format: "mov,mp4", duration: 8, live: true }), true);
  assert.equal(isUnavailableMedia({ metadata: {}, format: "hls", duration: 8, live: true }), false);
  assert.equal(isUnavailableMedia({ metadata: {}, format: "mov,mp4", duration: 8 }), false);
});

test("English dialogue wins over default foreign audio and English commentary", () => {
  const tracks = [
    { type: "audio", id: 1, lang: "fra", default: true, selected: true },
    { type: "audio", id: 2, lang: "eng", title: "Director commentary" },
    { type: "audio", id: 3, lang: "en-US", title: "English" },
  ];
  assert.equal(englishAudio(tracks)?.id, 3);
  assert.equal(englishAudio([tracks[0], { type: "audio", id: 4, title: "English 5.1" }])?.id, 4);
  assert.equal(englishAudio([tracks[0], { type: "audio", id: 5, lang: "jpn", title: "Japanese with English subs" }]), null);
  assert.equal(englishAudio([tracks[0]]), null);
});

test("sleep timer runs the selected action on schedule or at the end and cancels prior deadlines", () => {
  const actions = [];
  const callbacks = new Map();
  const clock = {
    now: () => 6000,
    schedule: (callback, ms) => { callbacks.set(ms, callback); return ms; },
    clear: (id) => callbacks.delete(id)
  };
  const sleep = new SleepTimer((action) => actions.push(action), clock);
  assert.deepEqual(sleep.set({ option: 15 }), { option: 15, action: "close", deadline: 906000 });
  sleep.endVideo();
  assert.deepEqual(actions, []);
  callbacks.get(900000)();
  assert.deepEqual(actions, ["close"]);
  sleep.set({ option: "end", action: "sleep-displays" });
  sleep.endVideo();
  sleep.endVideo();
  assert.deepEqual(actions, ["close", "sleep-displays"]);
  sleep.set({ option: 30 });
  assert.deepEqual(sleep.set({ option: 15, action: "sleep-displays" }),
    { option: 15, action: "sleep-displays", deadline: 906000 });
  assert.equal(callbacks.has(1800000), false);
  callbacks.get(900000)();
  sleep.set({ option: 30, action: "invalid" });
  assert.equal(sleep.status().action, "close");
  sleep.cancel();
  assert.equal(callbacks.size, 0);
  assert.deepEqual(actions, ["close", "sleep-displays", "sleep-displays"]);
});

test("Windows updates require an installed app and a user action at download and install", async () => {
  const updater = new EventEmitter();
  const calls = [];
  updater.checkForUpdates = async () => { calls.push("check"); updater.emit("update-available", { version: "0.4.0" }); return {}; };
  updater.downloadUpdate = async () => { calls.push("download"); updater.emit("update-downloaded", { version: "0.4.0" }); };
  updater.quitAndInstall = (...args) => calls.push(args);
  const portable = createWindowsUpdates(null, { version: "0.3.0", installed: false });
  assert.equal(portable.act().phase, "uninstalled");
  const updates = createWindowsUpdates(updater, { version: "0.3.0", installed: true });
  assert.equal(updater.autoDownload, false);
  assert.equal(updater.autoInstallOnAppQuit, false);
  assert.equal(updates.act().phase, "available");
  assert.deepEqual(calls, ["check"]);
  assert.equal(updates.act().phase, "ready");
  assert.deepEqual(calls, ["check", "download"]);
  assert.equal(updates.act().phase, "installing");
  assert.deepEqual(calls, ["check", "download", [true, true]]);
});

test("a missing release feed stays in the no-release state when both error paths report it", async () => {
  const updater = new EventEmitter();
  updater.checkForUpdates = async () => {
    const error = new Error("HTTP 404 while fetching latest.yml");
    updater.emit("error", error);
    throw error;
  };
  const updates = createWindowsUpdates(updater, { version: "0.3.0", installed: true });
  updates.act();
  await new Promise(setImmediate);
  assert.equal(updates.status().phase, "no-release");
});
