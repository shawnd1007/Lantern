"""Prepare pinned Apple TV resources and loopback-only test media."""
import argparse
import hashlib
import io
import re
from pathlib import Path
import tempfile
import urllib.request
import zipfile

ARCHIVE = "https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip"
SHA256 = "c552c260607a86b648392799fc787fc5a51f95e5efbbbfbe81f68351362ea21f"
PREFIX = "Lantern-0.6.4-Apple-source/tvos/"
# Only these local paths can be written, regardless of other files in the ZIP.
FIRE = (
    "LICENSE",
    "THIRD-PARTY-NOTICES.md",
    "ca-bundle.crt",
    "web/assets/browser-xNZ1CcGJ.js",
    "web/assets/hls-rk2nxK37.js",
    "web/assets/index-BTtqr9y7.js",
    "web/assets/index-DQUqwt4G.css",
    "web/catalog.js",
    "web/favicon.svg",
    "web/index.html",
)
ROOT = Path(__file__).resolve().parent


def resources():
    for name in FIRE:
        yield "Fire/" + name
    for ext in ("mkv", "m3u8", "ts"):
        yield "Tests/Media/movie." + ext
    yield "Assets.xcassets/Contents.json"
    brand = "Assets.xcassets/App Icon.brandassets/"
    yield brand + "Contents.json"
    for name in ("Top Shelf", "Top Shelf Wide"):
        yield brand + name + ".imageset/Contents.json"
        yield brand + name + ".imageset/image.png"
    for name in ("App Icon", "App Store Icon"):
        stack = brand + name + ".imagestack/"
        yield stack + "Contents.json"
        for layer in ("Mark", "Background"):
            folder = stack + layer + ".imagestacklayer/"
            yield folder + "Contents.json"
            yield folder + "Content.imageset/Contents.json"
            yield folder + "Content.imageset/image.png"


def configure_renderer(source):
    """Adapt only the checksum-pinned Fire bundle, never the user's saved data."""
    # This archive contains compiled JS. Require a unique match for each edit so
    # upgrading the pin cannot silently re-enable the original fallback paths.
    def replace(old, new):
        nonlocal source
        if source.count(old) != 1:
            raise ValueError(f"Unexpected Fire renderer near {old[:32]!r}")
        source = source.replace(old, new)

    def span(start, end, new):
        if source.count(start) != 1:
            raise ValueError(f"Unexpected Fire renderer near {start!r}")
        begin = source.index(start)
        replace(source[begin:source.index(end, begin)], new)

    # Use the local or account inventory verbatim, subject to profile disables.
    # Removing, syncing and ordering must treat every saved link the same.
    default = source.partition("var be=`")[2].partition("`")[0]
    if not default.endswith("/manifest.json") or source.count(default) != 8:
        raise ValueError("Unexpected default manifest references")
    url = f"`{default}`"
    replace(f"var be={url},xe=12e3", "var xe=12e3")
    replace(f"return[be,...s.filter(e=>e!=={url}&&!u.has(ie(e)))]",
            "return s.filter(e=>!u.has(ie(e)))")
    replace(f"return o.includes({url})?o:[be,...o]", "return o")
    replace(f"mn||e!=={url}&&", "mn||")
    replace(f"typeof e==`string`&&e!=={url}", "typeof e==`string`")
    replace("a=new Set([be])", "a=new Set")
    replace("let o=[be,...i]", "let o=i")
    replace(f"!e.descriptor&&e.url!=={url}", "!e.descriptor")
    replace(f"if(t==={url})continue;", "")
    span(f"d=s==={url}?", "`<button class=\"chip\" data-action=\"remove-addon\"", "d=")

    # Search ranking, related titles and genres may use an installed catalog
    # but must never construct a synthetic add-on when a catalog is absent.
    replace("t.ref.addon.transportUrl===be", "t.ref.addon.manifest.id===`com.linvo.cinemeta`")
    replace("({addon:e})=>e.transportUrl===be", "({addon:e})=>e.manifest.id===`com.linvo.cinemeta`")
    span("var Go={transportUrl:be,", "function Ko(", "")
    span("function Xo(e,t,n,r,i)", "function Zo(", """
function Xo(addons, type) {
  return Ae(addons).find(ref => ref.def.type === type && ref.def.id === 'top');
}
""")
    span("let r=`${be.replace(", "async function Ie(", """
  const ref = Xo(Gy, e.type);
  if (!ref) return [];
  const result = await Ne(ref, 0, n);
  return (result?.items ?? []).filter(item => item.id !== e.id).slice(0, 18);
}
""")
    replace(":[Xo(e,i,r,o,s)]", ":[Xo(e,i)].filter(Boolean).map(ref=>qo(ref,i,r,o,s))")

    # Keep service names and ordering. Only installed manifests supply rows.
    span("var wo={transportUrl:", "To=[{id:`nfx`", "var ")
    replace("e.addon.manifest.id===wo.manifest.id", "e.addon.manifest.id===`pw.ers.netflix-catalog`")
    span("for(let{id:e,types:n=", "return[...t.values()]}", "")
    replace("function ls(e){return globalThis.lantern?", "function ls(e){return globalThis.lantern&&Ro(e).length?")
    replace("i.some(e=>e.id===is)?is:Do[0]", "i.some(e=>e.id===is)?is:i[0]?.id")
    span("Add a catalog or stream add-on to start browsing.", "</p>",
         'Open <a class="chip" href="#/addons">Add-ons</a> to connect a catalog and start browsing.')
    replace('<div class="streaming-directory-grid" role="group"',
            '${a.length ? "" : Bs()}<div class="streaming-directory-grid" role="group"')
    # Keep guided input and validation, without links or QR codes for any host.
    span('id="addon-url" type="text"', ' aria-label="Add-on manifest URL"',
         'id="addon-url" type="text" inputmode="url" autocomplete="off" spellcheck="false" placeholder="Paste a manifest URL"')
    span('identity:`aiometadata`,configureUrl:', '},streams:{name:', 'identity:`aiometadata`')
    span('identity:`aiostreams`,configureUrl:', '}};function ti(', 'identity:`aiostreams`')
    span("function Dc(e){", "function Oc(e,t){", "")
    span('${r?`<div class="guided-tv-link">', '<form data-guided-form=', '<p>${i}</p>')
    span('<h1 class="page-title">Set up Lantern</h1>', '</header>',
         '<h1 class="page-title">Set up Lantern</h1><p>Paste your own install links or set up later in Add-ons.</p>')
    span('let i=e.querySelectorAll(`[data-guided-qr]`)', 'for(let t of e.querySelectorAll(`[data-guided-finish]', '')
    if "configureUrl" in source or "data-guided-qr" in source:
        raise ValueError("Unexpected add-on setup link")
    replace('e.innerHTML=(n?', 'e.innerHTML=gs()+(n?')
    if default in source or "wo.transportUrl" in source or re.search(r'https?://[^\s"\x27`]+/manifest\.json', source):
        raise ValueError("A bundled catalog survived preparation")
    # Reuse the settings controls and the existing playExternal handoff. Only
    # route title/episode Play and source selections, never preview trailers.
    replace("O_(`Playback`,X(`Direct links only`", """O_(`Playback`, X("Default player", G_(window.lanternTVPlayer.options(), "set-tv-player", "player"),
  "External apps receive the stream link. Lantern plays it if the app cannot open.") + X(`Direct links only`""")
    replace("case`set-quality`:return", """
case "set-tv-player": window.lanternTVPlayer.select(n.player); iv(); return true;
case`set-quality`:return""")
    replace("async function da(e,t){", "async function da(e,t,preferred){")
    replace("return await r({url:e.url,title:t,headers:", "return await r({url:e.url,title:t,preferred,headers:")
    replace("c=hd(i);if(globalThis.lantern?", """c=hd(i);
  const preferred = window.lanternTVPlayer.current;
  if (i && preferred !== "Built-in") {
    if (i.externalPending) return;
    i.externalPending = true;
    const result = await da(e, c, preferred);
    i.externalPending = false;
    if (result === "launched" || B !== i || i.openEpisode !== a) return;
  }
  if(globalThis.lantern?""")
    return source


def verified(path):
    if path:
        data = path.read_bytes()
    else:
        with urllib.request.urlopen(ARCHIVE, timeout=60) as response:
            data = response.read()
    if hashlib.sha256(data).hexdigest() != SHA256:
        raise SystemExit("Checksum mismatch. Expected the original Lantern-0.6.4-Apple-source.zip.")
    return data


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--archive", type=Path, help="Use a local Lantern-0.6.4-Apple-source.zip")
    args = parser.parse_args()
    # A checkout may have an old unmodified Fire directory from build 19.
    destination = ROOT / "Prepared"
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        raise SystemExit("Expected tvos/Prepared to be a generated directory.")
    data = verified(args.archive)
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        stage = Path(temp) / "new"
        previous = Path(temp) / "previous"
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for name in resources():
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                content = archive.read(PREFIX + name)
                if name == "Fire/web/assets/index-BTtqr9y7.js":
                    content = configure_renderer(content.decode("utf-8")).encode("utf-8")
                target.write_bytes(content)

        # Replace the entire generated tree so older renderer assets cannot ship.
        if destination.exists():
            destination.rename(previous)
        try:
            stage.rename(destination)
        except OSError:
            if previous.exists():
                previous.rename(destination)
            raise


if __name__ == "__main__":
    main()
