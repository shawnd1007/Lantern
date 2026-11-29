import type { MpvStatus, NativeProgress } from "./desktop";
import type { SubtitleTrack } from "./addon";

declare global {
  var lantern: {
    requestAddon(url: string, timeoutMs?: number): Promise<unknown>;
    play(input: { url: string; start: number | null; title?: string; headers?: Record<string, string> }): Promise<void>;
    stop(): Promise<void>;
    status(): Promise<MpvStatus>;
    layoutVideo(rect: { left: number; top: number; right: number; bottom: number; scale: number }): Promise<boolean>;
    fullscreen(enabled: boolean): Promise<void>;
    seekTo(seconds: number): Promise<void>;
    volume(volume: number): Promise<void>;
    track(type: "audio" | "sub", id: number | "no"): Promise<void>;
    pause(paused: boolean): Promise<void>;
    seek(seconds: number): Promise<void>;
    subtitles(tracks: SubtitleTrack[]): Promise<void>;
    onProgress(callback: (progress: NativeProgress) => void): () => void;
  } | undefined;
}
