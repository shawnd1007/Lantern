const assert = require("node:assert/strict");
const { EventEmitter } = require("node:events");
const test = require("node:test");
const { endedNormally, isAddonErrorVideo, isAddonErrorRequest, isCurlCertificateError, isUnavailableMedia, englishAudio, preferredSubtitle } = require("./playback-policy.cjs");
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

test("embedded subtitle selection respects language, forced tracks and Off", () => {
  const tracks = [
    { type: "sub", id: 1, lang: "fra", default: true },
    { type: "sub", id: 2, lang: "eng", forced: true },
    { type: "sub", id: 3, lang: "en-US", "hearing-impaired": true },
    { type: "sub", id: 4, lang: "eng", external: true },
    { type: "sub", id: 5, lang: "eng", commentary: true },
    { type: "sub", id: 6, lang: "eng" },
  ];
  assert.equal(preferredSubtitle(tracks, "always", "en")?.id, 6);
  assert.equal(preferredSubtitle(tracks, "always", "")?.id, 1);
  assert.equal(preferredSubtitle(tracks, "forced", "en")?.id, 2);
  assert.equal(preferredSubtitle(tracks, "forced", "fr"), undefined);
  assert.equal(preferredSubtitle(tracks, "always", "es"), undefined);
  assert.equal(preferredSubtitle(tracks, "off", "en"), undefined);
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

test("Windows uses language names, forced markers and accessibility flags to rank subtitles", () => {
  const sub = (id, title, lang = "und", forced = false) => ({ type: "sub", id, lang, title, forced });
  const list = [
    sub(1, "French forced"), sub(2, "English non-forced commentary"), sub(3, "Forced only"),
    sub(4, "English.Forced"), sub(5, "English [SDH]"), sub(6, "English", "eng_US"),
  ];
  assert.equal(preferredSubtitle(list, "forced", "en").id, 4);
  assert.equal(preferredSubtitle(list, "always", "en").id, 6);
  assert.equal(preferredSubtitle(list.slice(0, 5), "always", "en").id, 5);
  assert.equal(preferredSubtitle(list.slice(0, 3), "forced", "en").id, 3);
  assert.equal(preferredSubtitle(list, "forced", "fre").id, 1);
  assert.equal(preferredSubtitle([sub(1, "Forced: false", "en"), sub(2, "non-forced", "en")], "forced", "en"), undefined);
  assert.equal(preferredSubtitle([sub(1, "", "nob", true)], "forced", "no").id, 1);
});

test("delayed subtitle add-ons cannot replace a manual selection or Off", async () => {
  const { MpvPlayer } = require("./mpv.cjs");
  const player = new MpvPlayer();
  const url = "https://example.test/en.srt";
  const changes = [];
  player.current = { loaded: true, state: "playing", tracks: [], subtitleMode: "forced",
    subtitleLang: "en", subtitleGeneration: 0, subtitleRank: 0, subtitleOptions: new Map() };
  let loaded;
  const opened = new Promise(resolve => { loaded = resolve; });
  player.request = async args => {
    if (args[0] === "sub-add") return opened;
    if (args[0] === "get_property") return { data: [{ type: "sub", id: 3, "external-filename": url }] };
    changes.push(args);
    return { ok: true };
  };
  const tracks = [{ lang: "en", label: "Forced", url }];
  const pending = player.subtitles(tracks);
  assert.equal(player.current.subtitleOptions.get(url), 0);
  await player.chooseSubtitle("no");
  loaded({ ok: true });
  await pending;
  await player.subtitles(tracks);
  assert.deepEqual(changes, [["set_property", "sid", "no"]]);
});
