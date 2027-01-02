import type { Stream } from "./types";

export const isNewsStream = (url?: string): boolean => !!url?.startsWith("https://lantern-playback.invalid/usenet/");

export type ExternalPlaybackResult = "launched" | "cancelled" | "no-player" | "unsupported-headers" | "failed";

export async function openInExternalPlayer(stream: Stream, title: string): Promise<ExternalPlaybackResult> {
  const launch = globalThis.lantern?.playExternal;
  if (!launch || !stream.url || isNewsStream(stream.url)) return "failed";
  try {
    return await launch({ url: stream.url, title, headers: stream.behaviorHints?.proxyHeaders?.request });
  } catch {
    return "failed";
  }
}

export function externalPlaybackMessage(result: ExternalPlaybackResult): string {
  if (result === "no-player") return "Install VLC or another video player, then try again.";
  if (result === "unsupported-headers") return "This source needs request headers. Use Lantern’s built-in player for this source.";
  if (result === "failed") return "The external player could not be opened.";
  return "";
}
