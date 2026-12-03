#!/usr/bin/env python3
"""Contract tests for the canonical artifact names.

Run with ``python3 Scripts/test_artifact_naming.py`` from the repository root.
The suite is deliberately dependency-free so it runs on every runner without a
package install.
"""

from __future__ import annotations

import datetime as dt
import sys
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))

import artifact_naming as naming  # noqa: E402  (path set above)


class VersionParsingTests(unittest.TestCase):
    def test_splits_core_and_prerelease(self):
        self.assertEqual(naming.split_version("1.2.3"), (1, 2, 3, None))
        self.assertEqual(naming.split_version("1.2.3-beta.2"), (1, 2, 3, "beta.2"))

    def test_rejects_non_semantic_versions(self):
        for bad in ("1.2", "v1.2.3", "1.2.3.4", "1.2.3-", "", "one.two.three"):
            with self.subTest(bad=bad), self.assertRaises(naming.NamingError):
                naming.split_version(bad)

    def test_marketing_version_drops_the_prerelease(self):
        self.assertEqual(naming.marketing_version("0.1.0-rc.4"), "0.1.0")


class ChannelTests(unittest.TestCase):
    def test_infers_each_channel(self):
        self.assertEqual(naming.channel_for("1.0.0"), "stable")
        self.assertEqual(naming.channel_for("1.0.0-beta.1"), "beta")
        self.assertEqual(naming.channel_for("1.0.0-rc.1"), "rc")
        self.assertEqual(naming.channel_for("1.0.0-nightly.5"), "nightly")
        self.assertEqual(naming.channel_for("1.0.0-dev.5"), "dev")

    def test_unknown_prerelease_is_rejected(self):
        with self.assertRaises(naming.NamingError):
            naming.channel_for("1.0.0-gamma.1")

    def test_tag_is_the_version_with_a_leading_v(self):
        self.assertEqual(naming.tag_for("1.0.0-beta.1"), "v1.0.0-beta.1")


class NameTests(unittest.TestCase):
    def test_stable_name(self):
        self.assertEqual(naming.artifact_name("1.0.0", "stable"), "IyanZign-v1.0.0.ipa")

    def test_beta_and_rc_names_keep_the_prerelease(self):
        self.assertEqual(naming.artifact_name("1.0.0-beta.1", "beta"), "IyanZign-v1.0.0-beta.1.ipa")
        self.assertEqual(naming.artifact_name("1.0.0-rc.2", "rc"), "IyanZign-v1.0.0-rc.2.ipa")

    def test_dev_name_requires_a_numeric_build(self):
        self.assertEqual(
            naming.artifact_name("1.0.0", "dev", build="12"),
            "IyanZign-v1.0.0-Dev-12.ipa",
        )
        with self.assertRaises(naming.NamingError):
            naming.artifact_name("1.0.0", "dev")
        with self.assertRaises(naming.NamingError):
            naming.artifact_name("1.0.0", "dev", build="nightly")

    def test_nightly_name_uses_the_utc_date(self):
        self.assertEqual(
            naming.artifact_name("1.0.0", "nightly", date=dt.date(2026, 12, 3)),
            "IyanZign-v1.0.0-Nightly-2026.12.03.ipa",
        )

    def test_stable_rejects_a_prerelease(self):
        with self.assertRaises(naming.NamingError):
            naming.artifact_name("1.0.0-beta.1", "stable")

    def test_beta_rejects_a_mismatched_prerelease(self):
        with self.assertRaises(naming.NamingError):
            naming.artifact_name("1.0.0-rc.1", "beta")

    def test_unknown_extension_is_rejected(self):
        with self.assertRaises(naming.NamingError):
            naming.artifact_name("1.0.0", "stable", extension="exe")


if __name__ == "__main__":
    unittest.main(verbosity=2)
