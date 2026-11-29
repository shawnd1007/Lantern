import type { MpvStatus, NativeProgress } from "./desktop";

interface AndroidPort {
  postMessage(message: string): void;
  onmessage: ((event: MessageEvent<string>) => void) | null;
}

type AndroidWindow = Window & {
  lanternAndroidNative?: AndroidPort;
  lanternAndroidBack?: () => boolean;
  lanternAndroidVideoTap?: () => void;
  lanternAndroidSleepElapsed?: () => void;
};

const host = window as AndroidWindow;
if (host.lanternAndroidNative) install(host, host.lanternAndroidNative);

function install(host: AndroidWindow, port: AndroidPort): void {
  document.documentElement.classList.add("lantern-android");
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
      const timeout = setTimeout(() => {
        pending.delete(id);
        reject(new Error("The Android request timed out."));
      }, operation === "requestAddon" ? Math.max(500, Math.min(Number(args[1]) || 12000, 15000)) + 1000 : 22000);
      pending.set(id, (reply) => {
        clearTimeout(timeout);
        pending.delete(id);
        if (reply.ok) resolve(reply.value as T);
        else reject(new Error(String(reply.value)));
      });
      port.postMessage(JSON.stringify({ id, operation, args }));
    });
  }

  globalThis.lantern = {
    platform: "android",
    guided: true,
    shouldOfferSetup: () => request("shouldOfferSetup"),
    saveBackup: (json) => request("saveBackup", json),
    requestAddon: async (url, timeout) => JSON.parse(await request<string>("requestAddon", url, timeout)) as unknown,
    play: (input) => {
      progressAt = 0;
      reportedEnd = false;
      return request("play", input);
    },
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
    layoutVideo: (rect) => request("layoutVideo", rect),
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
    if (!document.querySelector("#player:not(.hidden), #detail-host.active")) return false;
    document.dispatchEvent(new KeyboardEvent("keydown", { key: "Escape", bubbles: true }));
    return true;
  };
  host.lanternAndroidVideoTap = () => document.querySelector("[data-native-video]")?.dispatchEvent(
    new PointerEvent("pointerdown", { bubbles: true, pointerType: "touch" }),
  );
  host.lanternAndroidSleepElapsed = () => { for (const listener of sleep) listener(); };

  document.addEventListener("click", (event) => {
    const link = (event.target as Element | null)?.closest<HTMLAnchorElement>("a[target=_blank][href]");
    if (!event.isTrusted || !link || !/^https?:\/\//.test(link.href)) return;
    event.preventDefault();
    void request("openExternal", link.href).catch(() => undefined);
  }, true);
}
