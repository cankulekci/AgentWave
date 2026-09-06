#!/usr/bin/env python3
"""Fetch the checksum-pinned Sparkle maintainer tools."""
import hashlib
import io
from pathlib import Path
import tarfile
import urllib.request

VERSION = "2.9.6"
SHA256 = "52bf9e88cdd972fc0c81501377a880e90d47031bd8ca5462488f843e2609e192"
ROOT = Path(__file__).resolve().parents[1]
DESTINATION = ROOT / ".build" / "sparkle-tools"


def fetch():
    DESTINATION.mkdir(parents=True, exist_ok=True)
    archive = DESTINATION / f"Sparkle-{VERSION}.tar.xz"
    if not archive.exists() or hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        url = f"https://github.com/sparkle-project/Sparkle/releases/download/{VERSION}/{archive.name}"
        with urllib.request.urlopen(url, timeout=120) as response:
            data = response.read(80 * 1024 * 1024 + 1)
        if len(data) > 80 * 1024 * 1024 or hashlib.sha256(data).hexdigest() != SHA256:
            raise RuntimeError("Sparkle tools checksum does not match the pinned release")
        archive.write_bytes(data)
    # The fixed digest authenticates the entire upstream archive before extraction.
    with tarfile.open(fileobj=io.BytesIO(archive.read_bytes()), mode="r:xz") as package:
        package.extractall(DESTINATION)
    return DESTINATION


if __name__ == "__main__":
    print(fetch())
