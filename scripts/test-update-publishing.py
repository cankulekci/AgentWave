#!/usr/bin/env python3
import importlib.util
import os
from pathlib import Path
import plistlib
import subprocess
import tempfile
import unittest
from unittest.mock import patch
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location("publisher", Path(__file__).with_name("publish-update.py"))
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)

class PublicationTests(unittest.TestCase):
    def test_bundle_requires_signed_updates_from_public_feed(self):
        manifest = publisher.ROOT / "Resources/Info.plist"
        with manifest.open("rb") as stream:
            info = plistlib.load(stream)
        self.assertEqual(info["SUFeedURL"], publisher.FEED_URL)
        self.assertTrue(info["SURequireSignedFeed"])
        self.assertTrue(info["SUVerifyUpdateBeforeExtraction"])

    def test_publishing_builds_verified_commit_without_stale_products_or_tokens(self):
        with tempfile.TemporaryDirectory(prefix="codexwave-publisher-test-") as temporary:
            repo = Path(temporary)
            def git(*args):
                return subprocess.check_output(["git", *args], cwd=repo, stderr=subprocess.DEVNULL)
            git("init")
            git("config", "user.name", "Test")
            git("config", "user.email", "test@example.invalid")
            (repo / ".gitignore").write_text(".build/\n")
            (repo / "source.txt").write_text("verified commit")
            (repo / "build-app.sh").write_text(
                'set -eu\n'
                'test "$1" = --universal\n'
                'test ! -e .build\n'
                'test -z "${SPARKLE_PRIVATE_KEY:-}${GH_TOKEN:-}${GITHUB_TOKEN:-}"\n'
                'mkdir -p .build/CodexWave.app\n'
                'cp source.txt .build/CodexWave.app/compiled.txt\n')
            git("add", ".")
            git("commit", "-m", "fixture")
            head = git("rev-parse", "HEAD").decode().strip()
            stale = repo / ".build/CodexWave.app"
            stale.mkdir(parents=True)
            (stale / "compiled.txt").write_text("stale executable")
            (repo / "source.txt").write_text("uncommitted changes")
            with patch.object(publisher, "ROOT", repo), patch.dict(os.environ, {
                "SPARKLE_PRIVATE_KEY": "fixture", "GH_TOKEN": "fixture", "GITHUB_TOKEN": "fixture"
            }):
                with publisher.fresh_build(head) as source:
                    self.assertNotEqual(source, repo)
                    self.assertEqual((source / ".build/CodexWave.app/compiled.txt").read_text(), "verified commit")
                self.assertFalse(source.exists())
                with self.assertRaisesRegex(RuntimeError, "publication failed"):
                    with publisher.fresh_build(head) as source:
                        raise RuntimeError("publication failed")
                self.assertFalse(source.exists())
            self.assertEqual((stale / "compiled.txt").read_text(), "stale executable")
            self.assertEqual(git("worktree", "list", "--porcelain").count(b"worktree "), 1)
            (repo / "build-app.sh").write_text("exit 7\n")
            git("add", "build-app.sh")
            git("commit", "-m", "failing build")
            failing = git("rev-parse", "HEAD").decode().strip()
            with patch.object(publisher, "ROOT", repo):
                with self.assertRaises(subprocess.CalledProcessError):
                    with publisher.fresh_build(failing):
                        self.fail("A failed build must not reach publication")
            self.assertEqual(git("worktree", "list", "--porcelain").count(b"worktree "), 1)

    def test_versions_cannot_roll_back_through_loose_parsing(self):
        for value in ["0", "-1", "1.0", "14-preview", "014", "14\n"]:
            with self.assertRaises(ValueError):
                publisher.build_number(value)
        self.assertEqual(publisher.build_number("14"), 14)

    def test_release_notes_cannot_inject_feed_or_remote_content(self):
        info = {"CFBundleVersion": "14", "CFBundleShortVersionString": "1.4.0", "LSMinimumSystemVersion": "14.0"}
        payload = '<img src="https://other.invalid/notes"><enclosure url="bad"/>&'
        feed = publisher.appcast(info, "CodexWave-1.4.0-14-universal.zip", 456, "A" * 86 + "==", payload, "preview-v1.4.0-b14")
        tree = ET.fromstring(feed)
        self.assertEqual(len(list(tree.iter("enclosure"))), 1)
        enclosure = tree.find("./channel/item/enclosure")
        self.assertEqual(enclosure.attrib["url"], "https://github.com/cankulekci/AgentWave/releases/download/preview-v1.4.0-b14/CodexWave-1.4.0-14-universal.zip")
        self.assertIn("&lt;img", tree.findtext("./channel/item/description"))
        self.assertNotIn("<img", tree.findtext("./channel/item/description"))
        self.assertEqual(tree.findtext(f"./channel/item/{{{publisher.SPARKLE}}}version"), "14")

    def test_invalid_asset_or_signature_is_not_published(self):
        info = {"CFBundleVersion": "14", "CFBundleShortVersionString": "1.4.0", "LSMinimumSystemVersion": "14.0"}
        for name, signature in [("../../other.zip", "A" * 86 + "=="), ("CodexWave-1.4.0-15-universal.zip", "A" * 86 + "=="), ("CodexWave-1.4.0-14-universal.zip", "unsigned")]:
            with self.assertRaises(ValueError):
                publisher.appcast(info, name, 20, signature, "Notes", "preview-v1.4.0-b14")

if __name__ == "__main__":
    unittest.main()
