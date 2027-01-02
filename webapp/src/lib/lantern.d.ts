import type { MpvStatus, NativeProgress, SleepAction, SleepOption, SleepStatus } from "./desktop";
import type { SubtitleTrack } from "./addon";
import type { SubtitlesMode } from "./settings";
import type { ServiceCatalogPage, ServiceCatalogRequest } from "./genre-catalogs";

type UpdateStatus = { version: string; phase: "idle" | "uninstalled" | "checking" | "available" | "current" |
  "downloading" | "ready" | "installing" | "no-release" | "error"; latest?: string; percent?: number };

declare global {
  var lantern: {
    guided?: boolean;
    platform?: "macos" | "windows";
    shouldOfferSetup?(): Promise<boolean>;
    retireQuickSetup?(scope: string, revision: string): Promise<boolean>;
    configureQuickSetup?(input: { provider: "realdebrid" | "torbox"; key: string; consent: boolean },
      attempt: { scope: string; previous: string; revision: string }): Promise<{
        error?: string; results?: { id: "torrentio" | "aiostreams"; state: "ready" | "unavailable"; url?: string; message?: string }[];
      }>;
    requestAddon(url: string, timeoutMs?: number, revision?: string, scope?: string): Promise<unknown>;
    requestServiceCatalog?(input: ServiceCatalogRequest): Promise<ServiceCatalogPage>;
    play(input: { scope?: string; revision?: string; url: string; start: number | null; title?: string; headers?: Record<string, string>;
      longForm?: boolean; live?: boolean; subtitleScale?: number; subtitlesMode?: SubtitlesMode; subtitleLang?: string }): Promise<boolean>;
    stop(keepPlaybackSettings?: boolean): Promise<void>;
    status(): Promise<MpvStatus>;
    sleep(input: { option: SleepOption; action?: SleepAction }): Promise<SleepStatus>;
    updateStatus(): Promise<UpdateStatus>;
    updateAction(): Promise<UpdateStatus>;
    onSleepElapsed(callback: () => void): () => void;
    layoutVideo(rect: { left: number; top: number; right: number; bottom: number; scale: number }): Promise<boolean>;
    fullscreen(enabled: boolean): Promise<void>;
    seekTo(seconds: number): Promise<void>;
    volume(volume: number): Promise<void>;
    track(type: "audio" | "sub", id: number | "no"): Promise<boolean>;
    pause(paused: boolean): Promise<void>;
    seek(seconds: number): Promise<void>;
    subtitles(tracks: SubtitleTrack[]): Promise<void>;
    selectSubtitle(track: SubtitleTrack & { index: number }): Promise<boolean>;
    subtitleSync(enabled: boolean): Promise<boolean>;
    subtitleDelay(delay: number): Promise<boolean>;
    aspect(mode: string): Promise<boolean>;
    subtitleScale(scale: number): Promise<boolean>;
    onProgress(callback: (progress: NativeProgress) => void): () => void;
  } | undefined;
}
