import type { MpvStatus } from "./desktop";

export function streamSummary(s: MpvStatus["streamStats"]): string {
  if (!s) return "";
  const codec = (name?: string) => name?.split("/").pop()?.toUpperCase();
  const formats = [s.height && s.height + "p", codec(s.video), codec(s.audio)].filter(Boolean).join(" ");
  const video = s.videoMbps ? " · Video avg " + s.videoMbps.toFixed(1) + " Mbps" : "";
  const last = s.lastMbps == null ? "" : " (last " + s.lastMbps.toFixed(1) + " Mbps)";
  return "Download (3s) " + s.mbps.toFixed(1) + " Mbps · Buffer " + (s.bufferMs / 1000).toFixed(1) + " s" +
    video + (formats ? " · " + formats : "") + "\nStalls " + s.stalls + last +
    " · Dropped frames " + s.dropped + " · Audio underruns " + s.underruns;
}
