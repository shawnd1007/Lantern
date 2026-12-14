"""Prepare the pinned Fire renderer and trust roots for the Apple TV target."""
import argparse
import hashlib
import io
from pathlib import Path
import tempfile
import urllib.request
import zipfile

ARCHIVE = "https://github.com/shawnd1007/Lantern/releases/download/apple-preview-v0.6.4/Lantern-0.6.4-Apple-source.zip"
SHA256 = "c552c260607a86b648392799fc787fc5a51f95e5efbbbfbe81f68351362ea21f"
PREFIX = "Lantern-0.6.4-Apple-source/tvos/Fire/"
# Only these local paths can be written, regardless of other files in the ZIP.
RESOURCES = (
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
    destination = ROOT / "Fire"
    if destination.is_symlink() or (destination.exists() and not destination.is_dir()):
        raise SystemExit("Expected tvos/Fire to be a generated directory.")
    data = verified(args.archive)
    with tempfile.TemporaryDirectory(dir=ROOT) as temp:
        stage = Path(temp) / "new"
        previous = Path(temp) / "previous"
        with zipfile.ZipFile(io.BytesIO(data)) as archive:
            for name in RESOURCES:
                target = stage / name
                target.parent.mkdir(parents=True, exist_ok=True)
                target.write_bytes(archive.read(PREFIX + name))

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
