import { libraryItems, browserLibraryItems, nativeLibraryItems, nativeWatchlistItems, hasNativeAccountProjection, localPlaybackHistory } from "../lib/store";
import { escapeHtml } from "../lib/dom";
import { hashFor } from "../lib/router";
import { continueWatchingRail, removableCard, posterCard, watchedBadge } from "./board";

// The Library surface: titles the user saved from a Detail page, newest first. localStorage-backed and
// separate from the native apps' account library (the web client has no account sync). Reuses the Home
// poster card + rail markup so it looks identical to the catalog rails.

/** Render the Library grid (or an empty state) into the main host. */
export function renderLibrary(host: HTMLElement): void {
  const desktop = !!globalThis.lantern;
  if (hasNativeAccountProjection()) {
    const watchlist = nativeWatchlistItems(), library = nativeLibraryItems(), saved = browserLibraryItems();
    const rail = (id: string, label: string, items: ReturnType<typeof libraryItems>, local = false): string =>
      `<section class="rail-section" aria-labelledby="${id}"><h2 class="rail-title" id="${id}">${label}</h2>` +
      (items.length ? `<div class="rail" role="list">${items.map((item) => local ? removableCard(item, "lib", "Remove browser save") : id === "rail-watchlist" ? removableCard(item, "watchlist", "Remove from Account Watchlist") : posterCard(item)).join("")}</div>` : `<p>No titles in this profile.</p>`) + `</section>`;
    host.innerHTML = `<div class="board">${rail("rail-watchlist", "Account Watchlist", watchlist)}${rail("rail-library", "Account Library", library)}${rail("rail-browser-saved", desktop ? "On-device Watchlist" : "Saved in this browser", saved, true)}${desktop ? continueWatchingRail() + historySection() : "<p>Account Watchlist changes sync automatically and stay queued offline. Save keeps a separate browser-local bookmark; native Account Library membership is managed in VortX.</p>"}</div>`;
    return;
  }
  const items = libraryItems();
  if (desktop) {
    host.innerHTML = `<div class="board">${continueWatchingRail()}
      <section class="rail-section" aria-labelledby="rail-local-watchlist">
        <h2 class="rail-title" id="rail-local-watchlist">Watchlist</h2>
        ${items.length ? `<div class="rail" role="list">${items.map((item) => removableCard(item, "lib", "Remove from Watchlist")).join("")}</div>`
          : "<p>Choose Add to Watchlist on a title to save it here.</p>"}
      </section>${historySection()}</div>`;
    return;
  }
  if (!items.length) {
    host.innerHTML = `
      <div class="board">
        <div class="empty-state">
          <h2>Your Library is empty</h2>
          <p>Open any title and tap Save to keep it here. The web Library lives in this browser; your
            account library on the apps is separate.</p>
        </div>
      </div>`;
    return;
  }
  host.innerHTML = `
    <div class="board">
      <section class="rail-section" aria-labelledby="rail-library">
        <h2 class="rail-title" id="rail-library">Library</h2>
        <div class="rail" role="list">${items.map((item) => removableCard(item, "lib", "Remove from Library")).join("")}</div>
      </section>
    </div>`;
}

function historySection(): string {
  const history = localPlaybackHistory();
  const dates = new Intl.DateTimeFormat(undefined, { dateStyle: "medium", timeStyle: "short" });
  return `<section class="rail-section" aria-labelledby="rail-local-history">
    <h2 class="rail-title" id="rail-local-history">Playback History</h2>
    ${history.length ? `<ol class="playback-history">${history.map((item) => {
      const href = hashFor({ name: "detail", type: item.type, id: item.id, videoId: item.resumeId !== item.id ? item.resumeId : undefined });
      const date = new Date(item.playedAt);
      return `<li><a href="${escapeHtml(href)}"><span class="playback-history-title">
        <strong>${escapeHtml(item.name)}</strong>${item.episode ? `<span>${escapeHtml(item.episode)}</span>` : ""}
        </span>${item.watched ? watchedBadge() : ""}<time datetime="${date.toISOString()}">${escapeHtml(dates.format(date))}</time></a></li>`;
    }).join("")}</ol>` : "<p>Movies and episodes you play will appear here.</p>"}
  </section>`;
}
