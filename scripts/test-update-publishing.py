#!/usr/bin/env python3
import importlib.util
from pathlib import Path
import unittest
import xml.etree.ElementTree as ET

spec = importlib.util.spec_from_file_location("publisher", Path(__file__).with_name("publish-private-update.py"))
publisher = importlib.util.module_from_spec(spec)
spec.loader.exec_module(publisher)

class PublicationTests(unittest.TestCase):
    def test_versions_cannot_roll_back_through_loose_parsing(self):
        for value in ["0", "-1", "1.0", "14-preview", "014", "14\n"]:
            with self.assertRaises(ValueError):
                publisher.build_number(value)
        self.assertEqual(publisher.build_number("14"), 14)

    def test_release_notes_cannot_inject_feed_or_remote_content(self):
        info = {"CFBundleVersion": "14", "CFBundleShortVersionString": "1.4.0", "LSMinimumSystemVersion": "14.0"}
        payload = '<img src="https://other.invalid/notes"><enclosure url="bad"/>&'
        feed = publisher.appcast(info, 123, 456, "A" * 86 + "==", payload, "preview-v1.4.0-b14")
        tree = ET.fromstring(feed)
        self.assertEqual(len(list(tree.iter("enclosure"))), 1)
        enclosure = tree.find("./channel/item/enclosure")
        self.assertEqual(enclosure.attrib["url"], "https://api.github.com/repos/cankulekci/CodexWave/releases/assets/123")
        self.assertIn("&lt;img", tree.findtext("./channel/item/description"))
        self.assertNotIn("<img", tree.findtext("./channel/item/description"))
        self.assertEqual(tree.findtext(f"./channel/item/{{{publisher.SPARKLE}}}version"), "14")

    def test_invalid_asset_or_signature_is_not_published(self):
        info = {"CFBundleVersion": "14", "CFBundleShortVersionString": "1.4.0", "LSMinimumSystemVersion": "14.0"}
        for identifier, signature in [(-1, "A" * 86 + "=="), ("123/other", "A" * 86 + "=="), (123, "unsigned")]:
            with self.assertRaises(ValueError):
                publisher.appcast(info, identifier, 20, signature, "Notes", "preview")

if __name__ == "__main__":
    unittest.main()
