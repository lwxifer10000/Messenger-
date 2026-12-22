import hashlib
from pathlib import Path
from tempfile import TemporaryDirectory
import unittest

from check_update_assets import BASE, check


class UpdateAssets(unittest.TestCase):
    def setUp(self):
        folder = TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.apk = Path(folder.name) / "Messenger-v1.2.3-arm64-v8a.apk"
        self.sums = Path(folder.name) / "SHA256SUMS-1.2.3.txt"
        self.apk.write_bytes(b"synthetic test data only")
        self.sha = hashlib.sha256(self.apk.read_bytes()).hexdigest()
        self.line = f"{self.sha}  {self.apk.name}\n"
        self.sums.write_text(self.line)
        self.info = dict(tag_name="v1.2.3", draft=False, prerelease=False,
                         body="<!-- messenger-abi -->\n" + self.line,
                         assets=[dict(name=p.name, state="uploaded", size=p.stat().st_size,
                                      browser_download_url=f"{BASE}/v1.2.3/{p.name}",
                                      digest="sha256:" + hashlib.sha256(p.read_bytes()).hexdigest())
                                 for p in (self.apk, self.sums)])

    def test_channels_and_draft(self):
        self.assertEqual(check(self.info, self.apk, self.sums), ("v1.2.3", self.sha))
        for flag in ("draft", "prerelease"):
            modified = dict(self.info, **{flag: True})
            with self.assertRaises(ValueError):
                check(modified, self.apk, self.sums)
            check(modified, self.apk, self.sums, draft=flag == "draft", beta=flag == "prerelease")

    def test_ambiguity_and_partial_upload(self):
        assets = self.info["assets"]
        for change in (dict(assets=assets * 2), dict(assets=assets[:1]),
                       dict(body=self.line), dict(body=self.info["body"] + self.line),
                       dict(tag_name="v1.2.4")):
            with self.assertRaises(ValueError):
                check(dict(self.info, **change), self.apk, self.sums)
        for key in ("size", "browser_download_url", "digest", "state"):
            with self.assertRaises(ValueError):
                check(dict(self.info, assets=[dict(assets[0], **{key: None}), assets[1]]),
                      self.apk, self.sums)

    def test_untagged_only_in_draft_and_consistent_across_assets(self):
        for item in self.info["assets"]:
            url = item["browser_download_url"]
            item["browser_download_url"] = url.replace("/v1.2.3/", "/untagged-12345678/")
        with self.assertRaises(ValueError):
            check(self.info, self.apk, self.sums)
        self.info["draft"] = True
        check(self.info, self.apk, self.sums, draft=True)
        self.info["assets"][1]["browser_download_url"] = url
        with self.assertRaises(ValueError):
            check(self.info, self.apk, self.sums, draft=True)

    def test_changed_bytes(self):
        self.apk.write_bytes(b"x" * self.apk.stat().st_size)
        with self.assertRaises(ValueError):
            check(self.info, self.apk, self.sums)
