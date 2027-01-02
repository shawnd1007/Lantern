import type { MpvStatus, NativeProgress } from "./desktop";
import { getSettings } from "./settings";
import { isNewsStream } from "./androidExternal";
import { isNewsAddon, managedRegistration, quickScope, reservedAddon } from "./store";

interface AndroidPort {
  postMessage(message: string): void;
  onmessage: ((event: Pick<MessageEvent<string>, "data">) => void) | null;
}

type AndroidWindow = Window & {
  lanternAndroidNative?: AndroidPort;
  lanternAndroidTvNative?: AndroidPort;
  lanternAndroidBack?: () => boolean | "exit";
  lanternAndroidRemote?: (action: string) => void;
  lanternAndroidVideoTap?: () => void;
  lanternAndroidSleepElapsed?: () => void;
};

const host = window as AndroidWindow;
const tvPort = host.lanternAndroidTvNative ?? tvLegacyPort(host);
const port = tvPort ?? host.lanternAndroidNative;
if (port) install(host, port, !!tvPort);

function tvLegacyPort(host: AndroidWindow): AndroidPort | undefined {
  if (location.origin !== "https://appassets.androidplatform.net" ||
    new URLSearchParams(location.search).get("lantern-tv-port") !== "1") return;
  let channel: MessagePort | undefined;
  const queued: string[] = [];
  const bridge: AndroidPort = {
    onmessage: null,
    postMessage(message) {
      if (channel) channel.postMessage(message);
      else queued.push(message);
    },
  };
  function connect(event: MessageEvent): void {
    if (!event.isTrusted || event.data !== "LanternAndroidTvPort" || event.ports.length !== 1) return;
    if (event.origin && event.origin !== "null" && event.origin !== location.origin) return;
    host.removeEventListener("message", connect);
    channel = event.ports[0];
    channel.onmessage = (reply) => bridge.onmessage?.(reply);
    channel.start();
    for (const message of queued.splice(0)) channel.postMessage(message);
  }
  host.addEventListener("message", connect);
  return bridge;
}

function install(host: AndroidWindow, port: AndroidPort, tv: boolean): void {
  document.documentElement.classList.add("lantern-android");
  document.documentElement.classList.add(tv ? "lantern-android-tv" : "lantern-android-phone");
  let requestId = 0;
  let progressAt = 0;
  let reportedEnd = false;
  const pending = new Map<number, (response: { ok: boolean; value: unknown }) => void>();
  const progress = new Set<(sample: NativeProgress) => void>();
  const sleep = new Set<() => void>();

  port.onmessage = ({ data }) => {
    try {
      const reply = JSON.parse(data);
      pending.get(reply.id)?.(reply);
    } catch {
      // Reject malformed or incomplete responses at the request deadline.
    }
  };

  function request<T>(operation: string, ...args: unknown[]): Promise<T> {
    const id = ++requestId;
    return new Promise<T>((resolve, reject) => {
      // The external player picker stays open until the user selects an app or presses Back.
      const timeout = operation === "playExternal" ? undefined : setTimeout(() => {
        pending.delete(id);
        reject(new Error("The Android request timed out."));
      }, operation === "configureQuickSetup" ? 53000 :
        operation === "play" && isNewsStream((args[0] as { url: string }).url) ? 63000 :
        operation === "requestAddon" ? Math.max(500, Math.min(Number(args[1]) || 12000, 15000)) + 1000 : 22000);
      pending.set(id, (reply) => {
        clearTimeout(timeout);
        pending.delete(id);
        if (reply.ok) resolve(reply.value as T);
        else reject(new Error(String(reply.value)));
      });
      try {
        port.postMessage(JSON.stringify({ id, operation, args }));
      } catch (error) {
        clearTimeout(timeout);
        pending.delete(id);
        reject(error);
      }
    });
  }

  function binding(url: string, revision?: string): string[] {
    if (!reservedAddon(url) && !url.startsWith("https://lantern-playback.invalid/")) return [];
    const scope = quickScope(isNewsAddon(url) || isNewsStream(url));
    return [scope, revision ?? managedRegistration(scope).revision];
  }

  globalThis.lantern = {
    platform: "android",
    guided: true,
    shouldOfferSetup: () => request("shouldOfferSetup"),
    retireQuickSetup: (scope, revision) => request("retireQuickSetup", scope, revision),
    configureQuickSetup: (input, attempt) =>
      request("configureQuickSetup", input, attempt.scope, attempt.previous, attempt.revision),
    saveBackup: (json) => request("saveBackup", json),
    requestAddon: async (url, timeout, revision) =>
      JSON.parse(await request<string>("requestAddon", url, timeout, ...binding(url, revision))) as unknown,
    requestServiceCatalog: (input) => request("requestServiceCatalog", input),
    play: (input) => {
      progressAt = 0;
      reportedEnd = false;
      const { subtitlesMode, subtitleLang } = getSettings();
      return request("play", { ...input, subtitlesMode, subtitleLang }, ...binding(input.url));
    },
    playExternal: (input) => request("playExternal", input, ...binding(input.url)),
    aspectRatio: (ratio) => request("aspectRatio", ratio),
    stop: (keep) => request("stop", keep),
    status: async () => {
      const status = await request<MpvStatus>("status");
      const ended = status.reason === "eof";
      const now = performance.now();
      if (typeof status.positionMs === "number" && typeof status.durationMs === "number" && status.durationMs > 0 &&
        !reportedEnd && (ended || !progressAt || now - progressAt >= 1500)) {
        progressAt = now;
        reportedEnd = ended;
        for (const listener of progress) listener({ positionMs: status.positionMs, durationMs: status.durationMs });
      }
      return status;
    },
    layoutVideo: (rect) => request("layoutVideo", tv ? {
      ...rect, viewportWidth: host.innerWidth, viewportHeight: host.innerHeight,
    } : rect),
    fullscreen: (enabled) => request("fullscreen", enabled),
    seekTo: (seconds) => request("seekTo", seconds),
    seek: (seconds) => request("seek", seconds),
    pause: (paused) => request("pause", paused),
    volume: (value) => request("volume", value),
    track: (type, id) => request("track", type, id),
    subtitles: (tracks) => request("subtitles", tracks),
    subtitleScale: (scale) => request("subtitleScale", scale),
    sleep: (input) => request("sleep", input),
    onProgress: (listener) => { progress.add(listener); return () => progress.delete(listener); },
    onSleepElapsed: (listener) => { sleep.add(listener); return () => sleep.delete(listener); },
  };

  host.lanternAndroidBack = () => {
    const dismiss = document.querySelector<HTMLButtonElement>(
      "#lantern-tv-link-dialog button, [data-tv-catalog-picker] [data-tv-catalog-done]",
    );
    if (dismiss) { dismiss.click(); return true; }
    const later = document.querySelector<HTMLButtonElement>("[data-quick-later], [data-guided-later]");
    if (later) { later.click(); return true; }
    if (document.querySelector(".ctx-menu")) {
      document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
      return true;
    }
    if (tv && !document.querySelector("#player:not(.hidden)")) {
      // Dispatch directly. Old WebViews can also run the document Escape handler
      // after handling a synthetic key at the document capture phase.
      const guide = document.querySelector("#detail-host.active [data-guide-back]");
      if (guide && !guide.dispatchEvent(new CustomEvent("guide-key", {
        detail: { key: "Escape" }, cancelable: true,
      }))) return true;
      if (document.querySelector("#detail-host.active") && history.length > 1) return false;
      if (location.hash === "" || location.hash === "#/") return "exit";
    }
    if (!document.querySelector("#player:not(.hidden), #detail-host.active")) return false;
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    return true;
  };
  if (tv) host.lanternAndroidRemote = (action) => {
    document.dispatchEvent(new CustomEvent("lantern-android-remote", { detail: action }));
  };
  host.lanternAndroidVideoTap = () => document.querySelector("[data-native-video]")?.dispatchEvent(
    new PointerEvent("pointerdown", { bubbles: true, pointerType: "touch" }),
  );
  host.lanternAndroidSleepElapsed = () => { for (const listener of sleep) listener(); };

  document.addEventListener("click", (event) => {
    const link = (event.target as Element | null)?.closest<HTMLAnchorElement>("a[target=_blank][href]");
    if ((!event.isTrusted && !tv) || !link || !/^https?:\/\//.test(link.href)) return;
    event.preventDefault();
    if (tv) showTvLink(link);
    else void request("openExternal", link.href).catch(() => undefined);
  }, true);
}

function showTvLink(link: HTMLAnchorElement): void {
  if (document.getElementById("lantern-tv-link-dialog")) return;
  const dialog = document.createElement("section");
  dialog.id = "lantern-tv-link-dialog";
  dialog.setAttribute("role", "dialog");
  dialog.setAttribute("aria-modal", "true");
  dialog.setAttribute("aria-labelledby", "lantern-tv-link-title");
  dialog.innerHTML = `<div class="surface-card"><h2 id="lantern-tv-link-title">Open on your phone</h2>
    <p></p><button type="button" class="btn-primary">Done</button></div>`;
  const host = new URL(link.href).hostname;
  const instruction = dialog.querySelector("p")!;
  instruction.textContent = `Open ${host} on your phone to continue.`;
  const done = dialog.querySelector("button")!;
  if (/^https:\/\/www\.imdb\.com\/title\/tt[0-9]+\/reviews\/$/.test(link.href)) {
    const reviewUrl = link.href;
    instruction.textContent = `On your phone, visit ${reviewUrl.slice("https://".length)}`;
    void import("qrcode").then(({ toDataURL }) => toDataURL(reviewUrl, { width: 208, margin: 4 })).then((data) => {
      if (!dialog.isConnected) return;
      const code = document.createElement("img");
      code.className = "lantern-tv-link-qr";
      code.width = 208;
      code.height = 208;
      code.alt = "QR code for IMDb user reviews";
      code.src = data;
      done.before(code);
      instruction.textContent = "Scan to open IMDb user reviews on your phone.";
    }).catch(() => undefined);
  }
  done.onclick = () => { dialog.remove(); link.focus({ preventScroll: true }); };
  document.body.append(dialog);
  done.focus({ preventScroll: true });
}
