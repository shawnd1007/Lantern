// Observe one page at a time. Re-arm after appending so short pages fill the screen.
const observers = new WeakMap<HTMLElement, IntersectionObserver>();

export function watchNextPage(marker: HTMLElement, load?: () => void, rows?: HTMLElement) {
  if (!document.documentElement?.classList?.contains("lantern-android-tv") ||
      typeof IntersectionObserver === "undefined") return false;
  observers.get(marker)?.disconnect();
  observers.delete(marker);
  if (!load) return false;
  const observer = new IntersectionObserver(entries => {
    if (observers.get(marker) !== observer) return;
    if (!marker.isConnected) {
      observer.disconnect();
      return;
    }
    if (!entries.some(entry => entry.isIntersecting)) return;
    observer.disconnect();
    observers.delete(marker);
    load();
  }, { rootMargin: "0px 0px " + window.innerHeight + "px 0px" });
  observers.set(marker, observer);
  const rails = rows?.querySelectorAll("[data-browse-row]");
  if (rails?.length) {
    // Rows grow horizontally, so a footer could stay visible indefinitely.
    rails.forEach(rail => {
      const cards = rail.querySelectorAll("a.poster");
      if (cards.length) observer.observe(cards[Math.max(0, cards.length - 3)]);
    });
  } else {
    marker.style.minHeight = "1px";
    observer.observe(marker);
  }
  return true;
}
