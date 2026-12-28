const key = "lantern.android.startPage";

export function startPage(): string {
  try { return localStorage.getItem(key) === "watchlist" ? "watchlist" : "home"; }
  catch { return "home"; }
}

export function saveStartPage(page: string): void {
  localStorage.setItem(key, page === "watchlist" ? "watchlist" : "home");
}

export function launchWatchlist(hash: string): boolean {
  return globalThis.lantern?.platform === "android" && !hash && startPage() === "watchlist";
}
