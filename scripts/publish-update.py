#!/usr/bin/env python3
"""Publish an Ed25519-signed update to the CodexWave GitHub update channel."""
import argparse
import base64
from contextlib import contextmanager
from datetime import datetime, timezone
import hashlib
import html
import importlib.util
import json
import os
from pathlib import Path
import plistlib
import re
import subprocess
import sys
import tempfile
import xml.etree.ElementTree as ET

ROOT = Path(__file__).resolve().parents[1]
REPOSITORY = "cankulekci/AgentWave"
ACCOUNT = "com.codexwave.CodexWave.updates"
SPARKLE = "http://www.andymatuschak.org/xml-namespaces/sparkle"
FEED_URL = f"https://raw.githubusercontent.com/{REPOSITORY}/updates/appcast.xml"
REQUIRED_CHECKS = {"macOS 26 · Apple Silicon", "macOS 15 · Apple Silicon", "macOS 15 · Intel"}
ET.register_namespace("sparkle", SPARKLE)


def run(*args, input=None):
    return subprocess.check_output(args, input=input, cwd=ROOT)


def api(endpoint, payload=None):
    command = ["gh", "api", endpoint]
    if payload is not None:
        command += ["--method", "POST", "--input", "-"]
    return json.loads(run(*command, input=json.dumps(payload).encode() if payload is not None else None))


def optional_ref():
    result = subprocess.run(["gh", "api", f"repos/{REPOSITORY}/git/ref/heads/updates"], capture_output=True, cwd=ROOT)
    if result.returncode == 0:
        return json.loads(result.stdout)["object"]["sha"]
    if b"HTTP 404" in result.stderr:
        return None
    raise RuntimeError("Could not read the GitHub update branch")


def build_number(value):
    if not re.fullmatch(r"[1-9][0-9]*", str(value)):
        raise ValueError("CFBundleVersion must be a positive integer")
    return int(value)


def appcast(info, archive_name, size, signature, notes, tag):
    build = build_number(info["CFBundleVersion"])
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise ValueError("Invalid release version")
    if archive_name != f"CodexWave-{version}-{build}-universal.zip" or tag != f"preview-v{version}-b{build}":
        raise ValueError("Archive name and tag must match the app version")
    if not re.fullmatch(r"[A-Za-z0-9+/]{86}==", signature):
        raise ValueError("Invalid Ed25519 signature")
    root = ET.Element("rss", version="2.0")
    channel = ET.SubElement(root, "channel")
    ET.SubElement(channel, "title").text = "CodexWave updates"
    ET.SubElement(channel, "link").text = f"https://github.com/{REPOSITORY}"
    item = ET.SubElement(channel, "item")
    ET.SubElement(item, "title").text = f"CodexWave {info['CFBundleShortVersionString']}"
    ET.SubElement(item, "pubDate").text = datetime.now(timezone.utc).strftime("%a, %d %b %Y %H:%M:%S %z")
    ET.SubElement(item, f"{{{SPARKLE}}}version").text = str(info["CFBundleVersion"])
    ET.SubElement(item, f"{{{SPARKLE}}}shortVersionString").text = info["CFBundleShortVersionString"]
    ET.SubElement(item, f"{{{SPARKLE}}}minimumSystemVersion").text = info["LSMinimumSystemVersion"]
    ET.SubElement(item, "description").text = "<p>" + html.escape(notes).replace("\n", "<br>") + "</p>"
    ET.SubElement(item, "link").text = f"https://github.com/{REPOSITORY}/releases/tag/{tag}"
    ET.SubElement(item, "enclosure", {
        "url": f"https://github.com/{REPOSITORY}/releases/download/{tag}/{archive_name}",
        "length": str(size), "type": "application/zip",
        f"{{{SPARKLE}}}edSignature": signature,
        f"{{{SPARKLE}}}installationType": "application",
    })
    return ET.tostring(root, encoding="utf-8", xml_declaration=True) + b"\n"



@contextmanager
def fresh_build(head):
    # A detached worktree has no ignored .build products from the maintainer checkout.
    with tempfile.TemporaryDirectory(prefix="codexwave-publish-") as temporary:
        source = Path(temporary) / "source"
        run("git", "-c", "core.hooksPath=/dev/null", "worktree", "add", "--detach", str(source), head)
        try:
            environment = os.environ.copy()
            for key in ("SPARKLE_PRIVATE_KEY", "GH_TOKEN", "GITHUB_TOKEN"):
                environment.pop(key, None)
            subprocess.run(["/bin/bash", str(source / "build-app.sh"), "--universal"],
                           cwd=source, env=environment, check=True)
            yield source
        finally:
            run("git", "worktree", "remove", "--force", str(source))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--notes-file", type=Path)
    args = parser.parse_args()
    os.umask(0o077)
    os.chdir(ROOT)
    # Do not pass the signing secret to Git, GitHub CLI, or the network fetcher.
    private_key = os.environ.pop("SPARKLE_PRIVATE_KEY", None)
    metadata = api(f"repos/{REPOSITORY}")
    head = run("git", "rev-parse", "HEAD").decode().strip()
    if head != api(f"repos/{REPOSITORY}/commits/main")["sha"]:
        raise RuntimeError("Publish only the current GitHub main commit")
    if run("git", "status", "--porcelain").strip():
        raise RuntimeError("Publish from a clean checkout")
    checks = api(f"repos/{REPOSITORY}/commits/{head}/check-runs?per_page=100")["check_runs"]
    latest = {}
    for check in sorted(checks, key=lambda value: value["id"]):
        latest[check["name"]] = check["conclusion"]
    if any(latest.get(name) != "success" for name in REQUIRED_CHECKS):
        raise RuntimeError("All three native CI checks must pass for this exact main commit")

    with fresh_build(head) as source:
        publish_built_update(source, head, private_key, metadata, args.notes_file)


def publish_built_update(source, head, private_key, metadata, notes_file):
    bundle = source / ".build/CodexWave.app"
    info = plistlib.loads((bundle / "Contents/Info.plist").read_bytes())
    if info != plistlib.loads((source / "Resources/Info.plist").read_bytes()):
        raise RuntimeError("App metadata does not match the checked-out source")
    if info.get("CFBundleIdentifier") != "com.codexwave.CodexWave" or info.get("SUFeedURL") != FEED_URL:
        raise RuntimeError("Incorrect app identity or update feed")
    if not info.get("SURequireSignedFeed") or not info.get("SUVerifyUpdateBeforeExtraction"):
        raise RuntimeError("The app must require signed feeds and archives")
    version = info["CFBundleShortVersionString"]
    if not re.fullmatch(r"[0-9]+\.[0-9]+\.[0-9]+", version):
        raise RuntimeError("Use a three-part release version")
    build = build_number(info["CFBundleVersion"])
    for executable in ["CodexWave", "codexwave-hook"]:
        for architecture in ("arm64", "x86_64"):
            run("lipo", str(bundle / "Contents/MacOS" / executable), "-verify_arch", architecture)
    run("codesign", "--verify", "--deep", "--strict", "--all-architectures", str(bundle))

    spec = importlib.util.spec_from_file_location("fetch_sparkle", source / "scripts/fetch-sparkle-tools.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    tools = module.fetch() / "bin"
    if private_key:
        public = run("swift", str(source / "scripts/update-public-key.swift"), input=private_key.encode()).decode().strip()
        signing_args = ["--ed-key-file", "-"]
        signing_input = private_key.encode()
    else:
        public = run(str(tools / "generate_keys"), "--account", ACCOUNT, "-p").decode().strip()
        signing_args = ["--account", ACCOUNT]
        signing_input = None
    if public != info["SUPublicEDKey"]:
        raise RuntimeError("The signing key does not match the key embedded in CodexWave")

    def sign(*arguments):
        return run(str(tools / "sign_update"), *signing_args, *arguments, input=signing_input)

    previous = optional_ref()
    work = source / ".build/update-release"
    work.mkdir(parents=True, exist_ok=True)
    if previous:
        old = api(f"repos/{REPOSITORY}/contents/appcast.xml?ref={previous}")
        old_path = work / "previous-appcast.xml"
        old_path.write_bytes(base64.b64decode(old["content"]))
        sign("--verify", str(old_path))
        old_builds = [build_number(item.text) for item in ET.fromstring(old_path.read_bytes()).iter(f"{{{SPARKLE}}}version")]
        if old_builds and build <= max(old_builds):
            raise RuntimeError("Increment CFBundleVersion before publishing another update")

    archive = work / f"CodexWave-{version}-{build}-universal.zip"
    if archive.exists():
        archive.unlink()
    run("ditto", "-c", "-k", "--sequesterRsrc", "--keepParent", str(bundle), str(archive))
    digest = hashlib.sha256(archive.read_bytes()).hexdigest()
    signature = sign("-p", str(archive)).decode().strip()
    sign("--verify", str(archive), signature)
    checksum = archive.with_suffix(".zip.sha256")
    checksum.write_text(f"{digest}  {archive.name}\n")
    tag = f"preview-v{version}-b{build}"
    notes = (notes_file or source / "docs/update-notes.md").read_text().strip()
    release = api(f"repos/{REPOSITORY}/releases", {
        "tag_name": tag, "target_commitish": head,
        "name": f"CodexWave {version} · Preview",
        "body": notes + "\n\nPreview. Updates are Ed25519 signed; this build is not Apple-notarized.\n",
        "draft": True, "prerelease": True, "make_latest": "false",
    })
    run("gh", "release", "upload", tag, str(archive), str(checksum), "--repo", REPOSITORY)
    # Draft releases are readable by ID; the tag endpoint only resolves published releases.
    release = api(f"repos/{REPOSITORY}/releases/{release['id']}")
    asset = next(item for item in release["assets"] if item["name"] == archive.name)
    if asset.get("digest") != f"sha256:{digest}" or asset["size"] != archive.stat().st_size:
        raise RuntimeError("GitHub's uploaded archive does not match the signed package")
    feed = work / "appcast.xml"
    feed.write_bytes(appcast(info, asset["name"], archive.stat().st_size, signature, notes, tag))
    sign(str(feed))
    sign("--verify", str(feed))
    run("gh", "release", "edit", tag, "--repo", REPOSITORY, "--draft=false", "--prerelease", "--latest=false")

    # Advance the feed only after its immutable versioned archive is available.
    blob = api(f"repos/{REPOSITORY}/git/blobs", {"content": base64.b64encode(feed.read_bytes()).decode(), "encoding": "base64"})
    tree = api(f"repos/{REPOSITORY}/git/trees", {"tree": [{"path": "appcast.xml", "mode": "100644", "type": "blob", "sha": blob["sha"]}]})
    commit = api(f"repos/{REPOSITORY}/git/commits", {"message": f"Publish CodexWave {version} ({build}) update", "tree": tree["sha"], "parents": [previous] if previous else []})
    if previous:
        run("gh", "api", f"repos/{REPOSITORY}/git/refs/heads/updates", "--method", "PATCH", "--input", "-",
            input=json.dumps({"sha": commit["sha"], "force": False}).encode())
    else:
        api(f"repos/{REPOSITORY}/git/refs", {"ref": "refs/heads/updates", "sha": commit["sha"]})
    published = api(f"repos/{REPOSITORY}/contents/appcast.xml?ref=updates")
    if base64.b64decode(published["content"]) != feed.read_bytes():
        raise RuntimeError("Published feed does not match the signed feed")
    print(f"Published CodexWave {version} ({build}) to the update channel.")
    print(f"https://github.com/{REPOSITORY}/releases/tag/{tag}")
    if metadata["private"]:
        print("The feed is prepared. Anonymous access becomes available when the repository is made public.")


if __name__ == "__main__":
    try:
        main()
    except (RuntimeError, ValueError) as error:
        sys.exit(str(error))
