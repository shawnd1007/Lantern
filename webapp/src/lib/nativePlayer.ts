import { streamSubtitles, type SubtitleTrack } from "./addon";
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
  onNextEpisode?: (canContinue?: () => boolean) => void | Promise<void>;
  onClose?: () => void;
  subtitles?: (source: Stream) => Promise<SubtitleTrack[]>;
  fallbacks?: Stream[];
  onSourceStarted?: (stream: Stream, changedManually: boolean) => void;
  media?: { longForm: boolean; live: boolean };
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

async function togglePause(host: HTMLElement): Promise<void> {
  paused = !paused;
  await setNativePaused(paused);
  const button = host.querySelector<HTMLButtonElement>('[data-native-action="pause"]');
  if (windowsPlayer) {
    windowsPlayer.updatePause(paused);
  } else if (button) {
    button.textContent = paused ? "Play" : "Pause";
    button.setAttribute("aria-label", paused ? "Play" : "Pause");
  }
}

function wireControls(host: HTMLElement, mine: number, skip: number, nextSource: () => void, nextEpisode?: () => void): void {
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
    else if (action === "next-episode") nextEpisode?.();
  };
  keyHandler = (event: KeyboardEvent) => {
    if (mine !== session) return;
    if (event.key === "Escape") {
      if (!windowsPlayer?.leaveFullscreen()) void closeNative();
    } else {
      if (event.target instanceof HTMLInputElement || event.target instanceof HTMLSelectElement) return;
      if (event.key === " " && !(event.target instanceof HTMLButtonElement)) void togglePause(host);
      else if (event.key === "ArrowLeft") void seekNative(-skip);
      else if (event.key === "ArrowRight") void seekNative(skip);
      else if (event.key.toLowerCase() === "f" && windowsPlayer) windowsPlayer.toggleFullscreen();
      else if (event.key.toLowerCase() === "n" && nextEpisode && !event.repeat && !event.ctrlKey && !event.altKey && !event.metaKey) nextEpisode();
      else return;
    }
    event.preventDefault();
    event.stopImmediatePropagation();
  };
  document.addEventListener("keydown", keyHandler, true);
}

/** Start with the selected stream. Keep separately authenticated variants of the same URL. */
function sourceQueue(first: Stream, fallbacks: Stream[]): Stream[] {
  const seen = new Set<string>();
  return [first, ...fallbacks].filter((stream) => {
    if (!stream.url) return stream === first;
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
  const windows = desktop && globalThis.lantern?.platform !== "macos";
  const skip = desktop ? getSettings().skipStep : SEEK_STEP_SECONDS;
  if (desktop) windowsPlayer = new WindowsPlayback(host, title, skip, windows && !!options.onNextEpisode);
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
  let advancing = false;
  let changingEpisode = false;
  let polling = false;
  let playing = false;

  async function advance(manual = false): Promise<void> {
    if (mine !== session || advancing || changingEpisode) return;
    advancing = true;
    playing = false;
    try {
      while (mine === session && index + 1 < sources.length) {
        const attempt = ++index;
        windowsPlayer?.showSource(attempt + 1, sources.length, true);
        const opening = sources.length > 1
          ? (attempt === 0 ? "Opening source " : "Trying source ") + (attempt + 1) + " of " + sources.length + "…"
          : "Opening source…";
        setStatus(host, opening);
        let started = false;
        try {
          const { subtitleScale, subtitlesMode, subtitleLang } = getSettings();
          started = await playTorrent(sources[attempt], resume > 5 ? resume : 0, title,
            desktop ? { ...options.media, subtitleScale, ...(windows ? { subtitlesMode, subtitleLang } : {}) } : options.media);
        } catch {
          // Invalid, unavailable, or timed-out sources all advance through the same queue.
        }
        if (mine !== session) return;
        if (!started) continue;
        playing = true;
        if (attempt === 0 || manual) options.onSourceStarted?.(sources[attempt], manual);
        setStatus(host, "");
        windowsPlayer?.showSource(attempt + 1, sources.length, false);
        const source = sources[attempt];
        if (windows) windowsPlayer?.setSubtitleOptions(streamSubtitles(source));
        if (desktop && options.subtitles) {
          void options.subtitles(source).then((tracks) => {
            if (mine !== session || index !== attempt || !playing) return;
            if (windows) windowsPlayer?.setSubtitleOptions(tracks);
            else return globalThis.lantern?.subtitles(tracks);
          }).catch(() => {});
        }
        return;
      }
      if (mine !== session) return;
      setStatus(host, sources.length === 1
        ? "This source could not be played. Go back to refresh sources."
        : "None of the " + sources.length + " sources could be played. Go back to refresh sources.");
      windowsPlayer?.sync({ state: "failed" });
      await stopTorrent(true);
    } finally {
      advancing = false;
      if (mine === session && playing) void refreshStatus();
    }
  }

  async function startNextEpisode(): Promise<void> {
    if (mine !== session || changingEpisode || !options.onNextEpisode) return;
    changingEpisode = true;
    windowsPlayer?.showSource(index + 1, sources.length, true);
    setStatus(host, "Loading next episode…");
    try {
      // Manual skips stop the current file and let its final progress report through. Keep the sleep timer
      // and fullscreen settings, and keep Back and sleep expiry active while the next sources load.
      if (playing) await stopTorrent(true);
      playing = false;
      if (mine === session) await options.onNextEpisode(() => mine === session);
    } catch {
      // A lookup or playback failure returns to the episode's source list below.
    } finally {
      if (mine === session) await closeNative();
    }
  }

  async function refreshStatus(): Promise<void> {
    if (mine !== session || !playing || advancing || changingEpisode || polling) return;
    const attempt = index;
    polling = true;
    try {
      const status = await nativeStatus();
      if (mine !== session || index !== attempt || !playing || advancing || changingEpisode) return;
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
      if (desktop && status.reason === "eof" && options.onNextEpisode) {
        await startNextEpisode();
        return;
      }
      await closeNative();
      if (!desktop && finished && mine + 1 === session) await options.onNextEpisode?.();
    } catch {
      // Poll again if a status response was interrupted.
    } finally {
      polling = false;
    }
  }

  wireControls(host, mine, skip,
    () => { if (playing && index + 1 < sources.length) void advance(true); },
    windows && options.onNextEpisode ? () => { if (playing) void startNextEpisode(); } : undefined);
  unlistenSleep = globalThis.lantern?.onSleepElapsed(() => {
    if (mine === session) void closeNative();
  }) ?? null;
  setStatus(host, "Preparing playback…");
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
    if (item) recordProgress(item, progress.positionMs / 1000, progress.durationMs / 1000, admitted);
  });
  if (mine !== session) {
    stopListening();
    return;
  }
  unlisten = stopListening;
  statusTimer = setInterval(refreshStatus, desktop ? 350 : STATUS_POLL_MS);
  await advance();
}
