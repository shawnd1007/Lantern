// Other modules seed a local profile at import time. Check for an upgrade before that happens.
export const hasExistingData = (() => {
  try {
    return Object.keys(localStorage).some(key => /^(vortx\.web\.|lantern\.quick-setup\.|vortx\.session\.)/.test(key));
  } catch { return true; }
})();

// Some Android TV systems still ship Chromium 66. Run these shims before the renderer's modules
// evaluate, and only inside Lantern's packaged WebView. Native phones with a current WebView skip them.
if (location.origin === "https://appassets.androidplatform.net" &&
  new URLSearchParams(location.search).get("lantern-tv-port") === "1") {
  const add = (owner: object, name: string, value: unknown): void => {
    if (!(name in owner)) Object.defineProperty(owner, name, { value, configurable: true, writable: true });
  };
  add(window, "globalThis", window);
  add(Object, "fromEntries", (entries: Iterable<readonly [PropertyKey, unknown]>) => {
    const result = {};
    for (const [key, value] of entries) {
      Object.defineProperty(result, key, { value, configurable: true, enumerable: true, writable: true });
    }
    return result;
  });
  const flatten = (values: readonly unknown[], depth: number): unknown[] => {
    const result: unknown[] = [];
    values.forEach((value) => {
      if (depth > 0 && Array.isArray(value)) {
        for (const item of flatten(value, depth - 1)) result.push(item);
      } else result.push(value);
    });
    return result;
  };
  add(Array.prototype, "flat", function (this: unknown[], depth = 1) {
    return flatten(this, Math.trunc(depth));
  });
  add(Array.prototype, "flatMap", function (this: unknown[], map: (value: unknown) => unknown, receiver?: unknown) {
    return flatten(Array.prototype.map.call(this, map, receiver), 1);
  });
  add(Promise, "allSettled", (values: Iterable<unknown>) => Promise.all(Array.from(values, (value) => Promise.resolve(value)
    .then((result) => ({ status: "fulfilled", value: result }), (reason) => ({ status: "rejected", reason })))));
}
