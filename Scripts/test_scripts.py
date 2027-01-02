"""python3 -m unittest discover -s Scripts"""
import json
import pathlib
import plistlib
import sys
import tempfile
import unittest
import zipfile

sys.path.insert(0, str(pathlib.Path(__file__).parent))
import game_lists
import ipa

HOME = "Payload/GarlicTransfer.app/"


class IPATests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.folder = pathlib.Path(folder.name)
        self.app = self.folder / "GarlicTransfer.app"
        self.app.mkdir()
        self.facts = {"CFBundleIdentifier": ipa.APP, "CFBundleExecutable": "GarlicTransfer", "CFBundleShortVersionString": "0.9.0", "GarlicBuildVersion": "0.9.0",
                      "CFBundleVersion": "600", "GarlicBuildNumber": "600", "UIDeviceFamily": [2], "MinimumOSVersion": "17.0", "NSLocalNetworkUsageDescription": "To find your PS5."}
        (self.app / "GarlicTransfer").write_bytes(b"program")
        self.put(self.facts)

    def put(self, facts):
        (self.app / "Info.plist").write_bytes(plistlib.dumps(facts))
        ipa.put_icons(self.app)

    def pack(self, more=()):
        place = self.folder / "app.ipa"
        with zipfile.ZipFile(place, "w") as archive:
            for file in sorted(self.app.iterdir()):
                archive.write(file, HOME + file.name)
            for name, data in more:
                archive.writestr(name, data)
        return place

    def refused(self, words, more=(), version="0.9.0", build="600"):
        with self.assertRaisesRegex(ipa.Wrong, words):
            ipa.check(self.pack(more), version, build)

    def test_the_source(self):
        place, log = self.pack().rename(self.folder / "GarlicTransfer-0.9.0-600.ipa"), "# Changelog\n\n## 0.9.0\n\nToday\n\n### New\n\n- One\n\n## 0.8.0\n\n- Old\n"
        value = ipa.source(place, "a" * 40, log, "2026-12-26T00:00:00Z")
        app, release = value["apps"][0], value["apps"][0]["versions"][0]
        self.assertEqual((app["bundleIdentifier"], release["version"], release["buildVersion"], release["size"]), (ipa.APP, "0.9.0", "600", place.stat().st_size))
        self.assertEqual(release["downloadURL"], "https://github.com/Moolynx/GarlicTransfer/releases/download/0.9.0-600/GarlicTransfer-0.9.0-600.ipa")
        self.assertTrue(release["localizedDescription"].endswith("Today\n\nNew\n\n- One"))
        self.assertEqual(app["appPermissions"]["privacy"], {"NSLocalNetworkUsageDescription": "To find your PS5."})
        with self.assertRaisesRegex(ipa.Wrong, "says nothing"):
            ipa.source(place, "a" * 40, "# Changelog\n", "2026-12-26T00:00:00Z")

    def test_a_good_one(self):
        facts = ipa.check(self.pack(), "0.9.0", "600")
        self.assertEqual(facts["CFBundleIcons~ipad"]["CFBundleAlternateIcons"]["EvilOnion"]["CFBundleIconFiles"], ["EvilOnion60", "EvilOnion76", "EvilOnion83_5"])
        self.assertEqual(facts["CFBundleIcons"]["CFBundlePrimaryIcon"]["CFBundleIconName"], "AppIcon")

    def test_another_app_or_version(self):
        self.refused("CFBundleVersion", build="601")
        self.refused("CFBundleShortVersionString", version="0.9.1")
        self.put(self.facts | {"CFBundleIdentifier": "com.example"})
        self.refused("CFBundleIdentifier")
        self.put(self.facts | {"UIDeviceFamily": [1, 2]})
        self.refused("UIDeviceFamily")
        self.put(self.facts | {"CFBundleExecutable": "Other"})
        self.refused("program itself")

    def test_things_that_do_not_belong_there(self):
        self.refused("secret|should not", [(HOME + "embedded.mobileprovision", b"")])
        self.refused("one app", [("Payload/Other.app/x", b"")])
        self.refused("one app", [("readme", b"")])
        self.refused("leads out", [(HOME + "../../x", b"")])
        link = zipfile.ZipInfo(HOME + "link")
        link.external_attr = 0o120777 << 16
        self.refused("link", [(link, b"/etc")])

    def test_wrong_pictures(self):
        name = "GreenOnion76@2x~ipad.png"
        good = (self.app / name).read_bytes()
        for data, words in [(good[:-1], "from the project"), (b"CgBI", "normal PNG"), ((self.app / "GreenOnion60@2x.png").read_bytes(), "pixels"), (good[:25] + b"\x06" + good[26:], "see-through")]:
            (self.app / name).write_bytes(data)
            self.refused(words)

    def test_damage(self):
        place = self.pack()
        data = bytearray(place.read_bytes())
        data[data.find(b"program")] ^= 1
        place.write_bytes(data)
        with self.assertRaises((ipa.Wrong, zipfile.BadZipFile)):
            ipa.check(place, "0.9.0", "600")


class ListTests(unittest.TestCase):
    TITLES = [
        {"titleId": "PPSA00001_00", "conceptId": 7, "region": "US", "name": " A  Game ", "contentId": "UP0001-PPSA00001_00-GAME"},
        {"titleId": "PPSA00002_00", "conceptId": 7, "region": "EP", "name": "A Game", "contentId": "EP0001-PPSA00002_00-GAME"},
        {"titleId": "PPSA00003_00", "conceptId": 7, "region": "US", "name": "A Game Demo", "contentId": "UP0001-PPSA00003_00-X"},
        {"titleId": "PPSA00004_00", "conceptId": 7, "region": "US", "name": "A Game", "contentId": "UP0001-PPSA00004_00-GAMEBETA"},
        {"titleId": "PPSA00005_00", "conceptId": 8, "region": "JP", "name": "Alone", "contentId": "JP0001-PPSA00005_00-GAME"},
        {"titleId": "PPSA00006_00", "conceptId": 7, "region": "US", "name": "Two Minds", "contentId": "a-b-c"},
        {"titleId": "PPSA00006_00", "conceptId": 9, "region": "US", "name": "Two Minds", "contentId": "a-b-c"},
        {"titleId": "CUSA00001_00", "conceptId": 7, "region": "US", "name": "Old", "contentId": "a-b-c"},
        {"titleId": None, "name": None},
    ]

    def test_names_and_regions(self):
        self.assertEqual(list(game_lists.names(self.TITLES)), [f"PPSA0000{number}" for number in range(1, 7)])
        self.assertEqual(game_lists.names(self.TITLES)["PPSA00001"], "A Game")
        self.assertEqual(game_lists.regions(self.TITLES), [("PPSA00001", "7", "US", "A Game"), ("PPSA00002", "7", "EU", "A Game")])

    def test_covers(self):
        cover = "https://image.api.playstation.com/vulcan/a.png"
        found = game_lists.covers([
            {"titleId": "PPSA00001", "allTitleIds": ["PPSA00001", "PPSA00002", "CUSA00001"], "conceptId": 7, "name": "A", "region": "EP", "cover": cover},
            {"titleId": "PPSA00002", "conceptId": 8, "name": "B", "region": "XX", "cover": "https://example.com/vulcan/a.png"},
            {"titleId": "PPSA00003", "conceptId": None, "name": "C"},
        ])
        self.assertEqual(found, {"PPSA00001": {"concept": "7", "name": "A", "locale": "en-GB", "cover": cover}, "PPSA00002": {"concept": "8", "name": "B", "locale": "en-US"}})

    def test_lists_in_the_app(self):
        for name in ("PS5Names.tsv", "PS5Regions.tsv"):
            columns = {line.count("\t") for line in (game_lists.RESOURCES / name).read_text(encoding="utf-8").splitlines()}
            self.assertEqual(len(columns), 1, name)
        self.assertGreater(len(json.loads((game_lists.RESOURCES / "PS5Covers.json").read_text(encoding="utf-8"))), 20_000)


if __name__ == "__main__":
    unittest.main()
