import type { SubtitleTrack } from "./addon";
import { el, escapeHtml } from "./dom";
import { captureLocalPlayback, captureProgressAdmission, cwPosition, recordProgress } from "./store";
import {
  nativeStatus,
  onNativeProgress,
  playTorrent,
  seekNative,
  setNativePaused,
  stopTorrent,
  type NativeProgress,
} from "./desktop";
import type { Stream } from "./types";
import { getSettings } from "./settings";
import { WindowsPlayback } from "./windowsPlayback";
import { externalPlaybackMessage, isNewsStream, openInExternalPlayer } from "./androidExternal";

// The desktop shell's native player chrome. mpv draws the video; this overlay (the same #player host the
// in-page player uses) carries Back, pause/resume, seek and a status line, and records Continue Watching
// progress from the shell's position reports with the same rules as the in-page player.

interface NativeItem {
  id: string;
  type: string;
  name: string;
  poster?: string;
  resumeId?: string;
  episode?: string;
}

export interface NativePlayOptions {
  fromBeginning?: boolean;
  item?: NativeItem;
  onNextEpisode?: () => void;
  onClose?: () => void;
  subtitles?: (source: Stream) => Promise<SubtitleTrack[]>;
  fallbacks?: Stream[];
  media?: { longForm: boolean; live: boolean };
  onSourcePlayback?: (source: Stream) => void;
}

const SEEK_STEP_SECONDS = 10;
const STATUS_POLL_MS = 2000;
/** Passing this fraction counts as finished, matching the in-page player's Continue Watching rule. */
const FINISHED_FRACTION = 0.95;

let session = 0;
let onClose: (() => void) | undefined;
let paused = false;
let windowsPlayer: WindowsPlayback | null = null;
let unlisten: (() => void) | null = null;
let unlistenSleep: (() => void) | null = null;
let statusTimer: ReturnType<typeof setInterval> | null = null;
let keyHandler: ((event: KeyboardEvent) => void) | null = null;
let remoteHandler: ((event: Event) => void) | null = null;

function render(host: HTMLElement, title: string): void {
  host.innerHTML = `
    <button class="player-close" data-native-action="close">Back</button>
    <div class="player-title">${escapeHtml(title)}</div>
    <div class="native-transport">
      <button data-native-action="back10" aria-label="Back ${SEEK_STEP_SECONDS} seconds">-${SEEK_STEP_SECONDS}s</button>
      <button data-native-action="pause" aria-label="Pause">Pause</button>
      <button data-native-action="fwd10" aria-label="Forward ${SEEK_STEP_SECONDS} seconds">+${SEEK_STEP_SECONDS}s</button>
    </div>
    <p class="player-error" data-native-status></p>`;
}

function setStatus(host: HTMLElement, text: string): void {
  const node = host.querySelector<HTMLElement>("[data-native-status]");
  if (node) node.textContent = text;
}

function teardown(): void {
  unlisten?.();
  unlisten = null;
  unlistenSleep?.();
  unlistenSleep = null;
  if (statusTimer !== null) clearInterval(statusTimer);
  statusTimer = null;
  if (keyHandler) document.removeEventListener("keydown", keyHandler, true);
  keyHandler = null;
  if (remoteHandler) document.removeEventListener("lantern-android-remote", remoteHandler);
  remoteHandler = null;
  windowsPlayer?.dispose();
  windowsPlayer = null;
  paused = false;
}

/** End the native session without touching the overlay, for the in-page player taking over the same host.
 *  Synchronous so the caller stays inside the click's user-activation window. */
export function releaseNative(): void {
  ++session;
  teardown();
  const closed = onClose;
  onClose = undefined;
  el("player")?.classList.remove("lantern-playback");
  void stopTorrent().then(() => closed?.());
}

/** Close the native session and hide the overlay. */
export async function closeNative(): Promise<void> {
  const closing = ++session;
  teardown();
  const closed = onClose;
  onClose = undefined;
  await stopTorrent();
  if (closing !== session) return;
  const host = el("player");
  if (!host) return;
  host.innerHTML = "";
  host.classList.remove("lantern-playback");
  host.classList.add("hidden");
  host.setAttribute("aria-hidden", "true");
  closed?.();
}

async function togglePause(host: HTMLElement, target = !paused): Promise<void> {
  paused = target;
  await setNativePaused(paused);
  const button = host.querySelector<HTMLButtonElement>('[data-native-action="pause"]');
  if (windowsPlayer) {
    windowsPlayer.updatePause(paused);
  } else if (button) {
    button.textContent = paused ? "Play" : "Pause";
    button.setAttribute("aria-label", paused ? "Play" : "Pause");
  }
}

function wireControls(host: HTMLElement, mine: number, skip: number, nextSource: () => void, external: () => void): void {
  const androidTv = document.documentElement.classList.contains("lantern-android-tv");
  host.onclick = (event) => {
    if (mine !== session) return;
    const action = (event.target as HTMLElement | null)?.closest<HTMLElement>("[data-native-action]")?.dataset
      .nativeAction;
    if (action === "close") void closeNative();
    else if (action === "pause") void togglePause(host);
    else if (action === "back10") void seekNative(-skip);
    else if (action === "fwd10") void seekNative(skip);
    else if (action === "fullscreen") windowsPlayer?.toggleFullscreen();
    else if (action === "next-source") nextSource();
    else if (action === "external") external();
  };
  keyHandler = (event: KeyboardEvent) => {
    if (mine !== session) return;
    const back = event.key === "Escape" || androidTv &&
      ["Backspace", "BrowserBack", "GoBack", "XF86Back"].includes(event.key);
    if (back) {
      if ((!androidTv || !event.repeat) && !windowsPlayer?.dismissControlsForBack()) void closeNative();
    } else {
      if (event.target instanceof HTMLInputElement || event.target instanceof HTMLSelectElement) return;
      if (event.key === " " && !(event.target instanceof HTMLButtonElement)) void togglePause(host);
      else if (event.key === "ArrowLeft") void seekNative(-skip);
      else if (event.key === "ArrowRight") void seekNative(skip);
      else if (event.key.toLowerCase() === "f" && windowsPlayer) windowsPlayer.toggleFullscreen();
      else return;
    }
    event.preventDefault();
    event.stopImmediatePropagation();
  };
  document.addEventListener("keydown", keyHandler, true);
  if (androidTv) {
    remoteHandler = (event) => {
      if (mine !== session) return;
      const action = (event as CustomEvent<string>).detail;
      if (action === "back") {
        if (!windowsPlayer?.dismissControlsForBack()) void closeNative();
        return;
      }
      windowsPlayer?.showControlsForRemote();
      switch (action) {
        case "playpause": void togglePause(host); break;
        case "play": void togglePause(host, false); break;
        case "pause": void togglePause(host, true); break;
        case "rewind":
        case "previous": void seekNative(-skip); break;
        case "forward": void seekNative(skip); break;
        case "next": nextSource(); break;
      }
    };
    document.addEventListener("lantern-android-remote", remoteHandler);
  }
}

/** Start with the selected stream. Keep separately authenticated variants of the same URL. */
function sourceQueue(first: Stream, fallbacks: Stream[]): Stream[] {
  const seen = new Set<string>();
  return [first, ...fallbacks].filter((stream) => {
    // Each NZB grab consumes indexer quota. Only grab the chosen release.
    if (!stream.url || isNewsStream(stream.url)) return stream === first;
    const headers = Object.entries(stream.behaviorHints?.proxyHeaders?.request ?? {})
      .filter(([key, value]) => /^(referer|origin|user-agent)$/i.test(key) && typeof value === "string")
      .map(([key, value]) => [key.toLowerCase(), value]).sort(([a], [b]) => a.localeCompare(b));
    const key = JSON.stringify([stream.url, headers]);
    if (seen.has(key)) return false;
    seen.add(key);
    return true;
  });
}

/** Play one source at a time in mpv and switch on failure while retaining the title's playback position. */
export async function playNative(stream: Stream, title: string, options: NativePlayOptions = {}): Promise<void> {
  teardown();
  const mine = ++session;
  onClose = options.onClose;
  const playerHost = el("player");
  if (!playerHost) return;
  const host = playerHost;
  const desktop = !!globalThis.lantern;
  const skip = desktop ? getSettings().skipStep : SEEK_STEP_SECONDS;
  if (desktop) windowsPlayer = new WindowsPlayback(host, title, skip);
  else render(host, title);
  host.classList.remove("hidden");
  host.setAttribute("aria-hidden", "false");
  if (windowsPlayer) {
    host.tabIndex = -1;
    host.focus({ preventScroll: true });
  }

  const sources = sourceQueue(stream, options.fallbacks ?? []);
  const item = options.item;
  const admitted = captureProgressAdmission();
  const saveHistory = desktop && item && !options.media?.live ? captureLocalPlayback(item, admitted) : undefined;
  let historyPhase = 0;
  function rememberPlayback(progress: NativeProgress, finished = false): void {
    if (!saveHistory || progress.durationMs <= 0) return;
    const phase = finished || progress.positionMs / progress.durationMs >= FINISHED_FRACTION ? 2 : progress.positionMs >= 5000 ? 1 : 0;
    if (phase <= historyPhase) return;
    saveHistory(phase === 2);
    historyPhase = phase;
  }
  let resume = item && !options.fromBeginning ? cwPosition(item.resumeId ?? item.id) : 0;
  let last: NativeProgress | null = null;
  let index = -1;
  let rememberedSourceIndex = -1;
  let advancing = false;
  let polling = false;
  let playing = false;
  let choosingPlayer = false;
  let titleSubtitles: Promise<SubtitleTrack[]> | undefined;

  async function advance(): Promise<void> {
    if (mine !== session || advancing) return;
    advancing = true;
    playing = false;
    try {
      while (mine === session && index + 1 < sources.length) {
        const attempt = ++index;
        const external = host.querySelector<HTMLButtonElement>('[data-native-action="external"]');
        if (external) external.hidden = isNewsStream(sources[attempt].url);
        windowsPlayer?.showSource(attempt + 1, sources.length, true);
        const opening = sources.length > 1
          ? (attempt === 0 ? "Opening source " : "Trying source ") + (attempt + 1) + " of " + sources.length + "…"
          : "Opening source…";
        setStatus(host, opening);
        let started = false;
        const findSubtitles = () => options.subtitles?.(sources[attempt]).catch(() => []);
        const subtitleRequest = globalThis.lantern?.platform === "android"
          ? findSubtitles()
          : (titleSubtitles ??= findSubtitles());
        try {
          started = await playTorrent(sources[attempt], resume > 5 ? resume : 0, title,
            desktop ? {
              ...options.media,
              ...(globalThis.lantern?.platform === "android" ? { hasFallback: attempt + 1 < sources.length } : {}),
              subtitleScale: getSettings().subtitleScale,
            } : options.media);
        } catch {
          // Invalid, unavailable, or timed-out sources all advance through the same queue.
        }
        if (mine !== session) return;
        if (!started) continue;
        playing = true;
        setStatus(host, "");
        windowsPlayer?.showSource(attempt + 1, sources.length, false);
        if (subtitleRequest) {
          void subtitleRequest.then((tracks) => {
            if (mine === session && index === attempt && playing && tracks.length) return globalThis.lantern?.subtitles(tracks);
          }).catch(() => {});
        }
        return;
      }
      if (mine !== session) return;
      setStatus(host, sources.length === 1
        ? "This source could not be played. Go back to choose another source or refresh the list."
        : "None of the " + sources.length + " sources could be played. Go back to refresh sources.");
      windowsPlayer?.sync({ state: "failed" });
      await stopTorrent(true);
    } finally {
      advancing = false;
      if (mine === session && playing) void refreshStatus();
    }
  }

  async function refreshStatus(): Promise<void> {
    if (mine !== session || !playing || advancing || polling || choosingPlayer) return;
    const attempt = index;
    polling = true;
    try {
      const status = await nativeStatus();
      if (mine !== session || index !== attempt || !playing || advancing || choosingPlayer) return;
      windowsPlayer?.sync(status);
      if (windowsPlayer) paused = status.paused === true;
      if (status.state === "playing") return;
      if (status.state === "failed") {
        void advance();
        return;
      }
      playing = false;
      const finished = last && last.durationMs > 0 &&
        (status.reason === "eof" || last.positionMs / last.durationMs >= FINISHED_FRACTION);
      if (item && finished && last) {
        rememberPlayback(last, true);
        recordProgress(item, last.durationMs / 1000, last.durationMs / 1000, admitted);
      }
      await closeNative();
      if (finished && mine + 1 === session) options.onNextEpisode?.();
    } catch {
      // Poll again if a status response was interrupted.
    } finally {
      polling = false;
    }
  }

  async function openExternal(): Promise<void> {
    const current = sources[index];
    if (!playing || !current || choosingPlayer) return;
    choosingPlayer = true;
    const result = await openInExternalPlayer(current, title);
    choosingPlayer = false;
    if (mine !== session) return;
    if (result === "launched") {
      await closeNative();
      return;
    }
    if (!playing || current !== sources[index]) return;
    windowsPlayer?.showControlsForRemote();
    if (document.documentElement.classList.contains("lantern-android-tv")) {
      host.querySelector<HTMLElement>('[data-native-action="external"]')?.focus({ preventScroll: true });
    }
    const message = externalPlaybackMessage(result);
    if (!message) return;
    setStatus(host, message);
    setTimeout(() => {
      const status = host.querySelector<HTMLElement>("[data-native-status]");
      if (mine === session && status?.textContent === message) setStatus(host, "");
    }, 5000);
  }

  wireControls(host, mine, skip, () => { if (playing && !choosingPlayer && index + 1 < sources.length) void advance(); },
    () => void openExternal());
  setStatus(host, "Preparing playback…");
  windowsPlayer?.enterTvFullscreen();
  const laidOut = windowsPlayer ? await windowsPlayer.layout() : true;
  if (mine !== session) return;
  if (!laidOut) {
    setStatus(host, "The in-app video surface could not be opened.");
    return;
  }
  const stopListening = await onNativeProgress((progress) => {
    if (mine !== session || !playing || advancing || progress.durationMs <= 0) return;
    last = progress;
    if (!options.media?.live) resume = progress.positionMs / 1000;
    rememberPlayback(progress);
    if (progress.positionMs > 0 && index !== rememberedSourceIndex && admitted()) {
      rememberedSourceIndex = index;
      options.onSourcePlayback?.(sources[index]);
    }
    if (item) recordProgress(item, progress.positionMs / 1000, progress.durationMs / 1000, admitted);
  });
  if (mine !== session) {
    stopListening();
    return;
  }
  unlisten = stopListening;
  unlistenSleep = globalThis.lantern?.onSleepElapsed(() => {
    if (mine === session) void closeNative();
  }) ?? null;
  statusTimer = setInterval(refreshStatus, desktop ? 350 : STATUS_POLL_MS);
  await advance();
}
