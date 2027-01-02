import type { MpvStatus, NativeProgress } from "./desktop";
import type { SubtitleTrack } from "./addon";
import type { ServiceCatalogPage, ServiceCatalogRequest } from "./genre-catalogs";
import type { ExternalPlaybackResult } from "./androidExternal";

type SleepOption = "off" | "end" | 15 | 30 | 60 | 90 | 120;
export type AndroidAspectRatio = "fit" | "zoom" | "stretch" | "16:9" | "4:3";
type SleepStatus = { option: SleepOption; deadline?: number };
type UpdateStatus = { version: string; phase: "idle" | "uninstalled" | "checking" | "available" | "current" |
  "downloading" | "ready" | "installing" | "no-release" | "error"; latest?: string; percent?: number };

declare global {
  var lantern: {
    platform?: "android";
    guided?: boolean;
    saveBackup?(json: string): Promise<boolean>;
    shouldOfferSetup?(): Promise<boolean>;
    retireQuickSetup?(scope: string, revision: string): Promise<boolean>;
    configureQuickSetup?(input: { provider: "realdebrid" | "torbox"; key: string; consent: boolean } |
      { usenet: { user: string; password: string; apiKey: string }; consent: boolean },
      attempt: { scope: string; previous: string; revision: string }): Promise<{
        error?: string; results?: { id: "torrentio" | "aiostreams" | "usenet"; state: "ready" | "unavailable"; url?: string; message?: string }[];
      }>;
    requestAddon(url: string, timeoutMs?: number, revision?: string): Promise<unknown>;
    requestServiceCatalog?(input: ServiceCatalogRequest): Promise<ServiceCatalogPage>;
    play(input: { url: string; start: number | null; title?: string; headers?: Record<string, string>;
      longForm?: boolean; live?: boolean; subtitleScale?: number }): Promise<boolean>;
    playExternal?(input: { url: string; title: string; headers?: Record<string, string> }): Promise<ExternalPlaybackResult>;
    aspectRatio?(ratio: AndroidAspectRatio): Promise<boolean>;
    stop(keepPlaybackSettings?: boolean): Promise<void>;
    status(): Promise<MpvStatus>;
    sleep(input: { option: SleepOption }): Promise<SleepStatus>;
    updateStatus?(): Promise<UpdateStatus>;
    updateAction?(): Promise<UpdateStatus>;
    onSleepElapsed(callback: () => void): () => void;
    layoutVideo(rect: { left: number; top: number; right: number; bottom: number; scale: number }): Promise<boolean>;
    fullscreen(enabled: boolean): Promise<void>;
    seekTo(seconds: number): Promise<void>;
    volume(volume: number): Promise<void>;
    track(type: "audio" | "sub", id: number | "no"): Promise<void>;
    pause(paused: boolean): Promise<void>;
    seek(seconds: number): Promise<void>;
    subtitles(tracks: SubtitleTrack[]): Promise<void>;
    subtitleScale(scale: number): Promise<boolean>;
    onProgress(callback: (progress: NativeProgress) => void): () => void;
  } | undefined;
}
