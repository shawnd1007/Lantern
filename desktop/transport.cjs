const { readFile } = require("node:fs/promises");
const path = require("node:path");

const MAX_ADDON_BYTES = 8 * 1024 * 1024;
const MAX_REDIRECTS = 5;

function networkUrl(value, { addon = false } = {}) {
  if (typeof value !== "string" || value.length > 32768 || /[\x00-\x20\x7f]/.test(value)) {
    throw new Error("Invalid network URL.");
  }
  let url;
  try {
    url = new URL(value);
  } catch {
    throw new Error("Invalid network URL.");
  }
  const loopback = ["localhost", "127.0.0.1", "[::1]"].includes(url.hostname);
  if (url.username || url.password || (url.protocol !== "https:" &&
    (url.protocol !== "http:" || (addon && !loopback)))) {
    throw new Error("Use an HTTPS URL or a local add-on URL.");
  }
  return url;
}

async function requestAddon(value, timeoutMs, { sameOrigin = false } = {}) {
  let url = networkUrl(value, { addon: true });
  const delay = Number.isFinite(timeoutMs) ? Math.max(500, Math.min(timeoutMs, 15000)) : 12000;
  const signal = AbortSignal.timeout(delay);
  try {
    for (let redirects = 0; redirects <= MAX_REDIRECTS; redirects++) {
      const response = await fetch(url, {
        headers: { accept: "application/json" },
        redirect: "manual",
        signal
      });
      const location = response.headers.get("location");
      if ([301, 302, 303, 307, 308].includes(response.status) && location) {
        await response.body?.cancel();
        const next = networkUrl(new URL(location, url).href, { addon: true });
        if (url.protocol === "https:" && next.protocol !== "https:") break;
        if (sameOrigin && next.origin !== url.origin) break;
        url = next;
        continue;
      }
      if (!response.ok || !response.body) {
        await response.body?.cancel();
        throw new Error("Add-on request failed.");
      }
      const reader = response.body.getReader();
      const chunks = [];
      let size = 0;
      for (;;) {
        const { done, value: chunk } = await reader.read();
        if (done) break;
        size += chunk.byteLength;
        if (size > MAX_ADDON_BYTES) {
          await reader.cancel();
          throw new Error("Add-on response is too large.");
        }
        chunks.push(chunk);
      }
      return JSON.parse(Buffer.concat(chunks, size).toString("utf8"));
    }
  } catch {
    throw new Error("The add-on did not return a valid response.");
  }
  throw new Error("The add-on could not be reached after redirects.");
}

const CONTENT_TYPES = {
  ".css": "text/css", ".html": "text/html; charset=utf-8", ".js": "text/javascript",
  ".svg": "image/svg+xml", ".png": "image/png", ".woff2": "font/woff2"
};
const CSP = [
  "default-src 'self'", "script-src 'self'", "style-src 'self' 'unsafe-inline'",
  "img-src 'self' https: http://127.0.0.1:* http://localhost:* data: blob:", "media-src 'self' https: blob:",
  "connect-src 'self' https:", "worker-src 'self' blob:",
  "frame-src https://www.youtube-nocookie.com", "object-src 'none'", "base-uri 'none'",
  "form-action 'self'", "frame-ancestors 'none'"
].join("; ");

function appUrl(value) {
  try {
    const url = new URL(value);
    return url.protocol === "lantern:" && url.host === "app" && !url.username && !url.password;
  } catch {
    return false;
  }
}

async function serveRenderer(request, directory) {
  if (!appUrl(request.url) || request.method !== "GET") return new Response(null, { status: 404 });
  try {
    const pathname = decodeURIComponent(new URL(request.url).pathname);
    const file = path.resolve(directory, "." + (pathname === "/" ? "/index.html" : pathname));
    const relative = path.relative(directory, file);
    const contentType = CONTENT_TYPES[path.extname(file)];
    if (relative.startsWith("..") || path.isAbsolute(relative) || !contentType) {
      return new Response(null, { status: 404 });
    }
    return new Response(await readFile(file), {
      headers: { "Content-Type": contentType, "Content-Security-Policy": CSP,
        "X-Content-Type-Options": "nosniff", "Referrer-Policy": "no-referrer" }
    });
  } catch {
    return new Response(null, { status: 404 });
  }
}

module.exports = { appUrl, networkUrl, requestAddon, serveRenderer };
