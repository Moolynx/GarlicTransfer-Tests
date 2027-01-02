#!/usr/bin/env python3
"""Puts the app icons into a finished app, checks an IPA before anybody installs it, and
writes the source that Feather and similar apps read.

    python3 Scripts/ipa.py icons GarlicTransfer.app
    python3 Scripts/ipa.py check GarlicTransfer-0.9.0-600.ipa --version 0.9.0 --build 600
    python3 Scripts/ipa.py source GarlicTransfer-0.9.0-600.ipa --commit 0123abc... --to sideload-source.json
"""
import argparse
import datetime
import hashlib
import json
import pathlib
import plistlib
import re
import struct
import sys
import zipfile

APP = "com.moolynx.garlictransfer"
PROJECT = "Moolynx/GarlicTransfer"
PICTURES = pathlib.Path("App/Resources/AppIcons")
# The first one is the normal icon. The same names stand in project.yml and App/AppIcons.swift.
ICONS = ["GarlicClassic", "SpicyGarlic", "ChillOnion", "EvilOnion", "GreenOnion", "OnionIcon"]
SIZES = {"60@2x": 120, "60@3x": 180, "76@2x~ipad": 152, "83_5@2x~ipad": 167}
# Nothing of the kind belongs into an app. It would be somebody's secret.
SECRETS = re.compile(r"\.(p12|mobileprovision|key|pem|db|sqlite3?)$", re.IGNORECASE)


class Wrong(Exception):
    pass


def expect(is_so, problem):
    if not is_so:
        raise Wrong(problem)


def pictures():
    return [(f"{icon}{size}.png", pixels) for icon in ICONS for size, pixels in SIZES.items()]


def check_picture(name, data, pixels):
    expect(data.startswith(b"\x89PNG\r\n\x1a\n") and data[12:16] == b"IHDR", f"{name} is not a normal PNG")
    width, height, _, colours = struct.unpack(">IIBB", data[16:26])
    expect((width, height) == (pixels, pixels), f"{name} has {width} × {height} pixels instead of {pixels}")
    expect(colours in (0, 2), f"{name} is see-through, which iPadOS does not allow")


def icon_entries():
    """What the app says about its icons. iPadOS reads the second part, and some signing apps the first."""
    def files(icon, sizes):
        return {"CFBundleIconFiles": [icon + size for size in sizes], "UIPrerenderedIcon": False}
    def entries(sizes):
        return {"CFBundlePrimaryIcon": files(ICONS[0], sizes) | {"CFBundleIconName": "AppIcon"},
                "CFBundleAlternateIcons": {icon: files(icon, sizes) for icon in ICONS[1:]}}
    return {"CFBundleIcons": entries(["60"]), "CFBundleIcons~ipad": entries(["60", "76", "83_5"])}


def put_icons(app):
    """Xcode only keeps the other icons in its own archive, and an app that was signed again
    cannot always find them there. So they also lie next to the program as normal pictures."""
    files = {name: (PICTURES / name).read_bytes() for name, _ in pictures()}
    for name, pixels in pictures():
        check_picture(name, files[name], pixels)
    for name, data in files.items():
        (app / name).write_bytes(data)
    facts = app / "Info.plist"
    facts.write_bytes(plistlib.dumps(plistlib.loads(facts.read_bytes()) | icon_entries(), fmt=plistlib.FMT_BINARY))


def check(ipa, version, build):
    """Returns what the app says about itself."""
    with zipfile.ZipFile(ipa) as archive:
        names = archive.namelist()
        homes = {name.split("/")[1] for name in names if name.startswith("Payload/") and name != "Payload/"}
        expect(len(homes) == 1 and all(name.startswith("Payload/") for name in names), "There has to be one app in the IPA and nothing else")
        home = f"Payload/{homes.pop()}/"
        expect(home.endswith(".app/"), "There is no app in the IPA")
        for item in archive.infolist():
            expect(".." not in item.filename.split("/") and "\\" not in item.filename, f"{item.filename} leads out of the IPA")
            expect((item.external_attr >> 16) & 0o170000 != 0o120000, f"{item.filename} is only a link")
            expect(not SECRETS.search(item.filename), f"{item.filename} should not be in an app")
        expect(archive.testzip() is None, "The IPA is damaged")

        facts = plistlib.loads(archive.read(home + "Info.plist"))
        wanted = {"CFBundleIdentifier": APP, "CFBundleShortVersionString": version, "GarlicBuildVersion": version,
                  "CFBundleVersion": build, "GarlicBuildNumber": build, "UIDeviceFamily": [2]} | icon_entries()
        for key, value in wanted.items():
            expect(facts.get(key) == value, f"{key} is {facts.get(key)!r} instead of {value!r}")
        expect(home + facts.get("CFBundleExecutable", "?") in names, "The program itself is missing")
        for name, pixels in pictures():
            data = archive.read(home + name)
            check_picture(name, data, pixels)
            expect(data == (PICTURES / name).read_bytes(), f"{name} is not the picture from the project")
    return facts


def changes(version, log):
    """What the changelog says about a version, without its heading."""
    part = re.search(rf"^## {re.escape(version)}\n(.*?)(?=^## |\Z)", log, re.MULTILINE | re.DOTALL)
    expect(part, f"The changelog says nothing about {version}")
    return re.sub(r"^#+ ", "", part[1].strip(), flags=re.MULTILINE)


def source(ipa, commit, log, date):
    """The list with one app in it, for Feather and similar apps."""
    named = re.fullmatch(r"GarlicTransfer-(\d+\.\d+\.\d+)-(\d+)\.ipa", ipa.name)
    expect(named, f"{ipa.name} does not say its version and build")
    expect(re.fullmatch(r"[0-9a-f]{40}", commit), "The commit has to be written out")
    version, build = named.groups()
    facts, data = check(ipa, version, build), ipa.read_bytes()
    icon = f"https://raw.githubusercontent.com/{PROJECT}/{commit}/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
    look = {"iconURL": icon, "tintColor": "#40C9D8"}
    release = {"version": version, "buildVersion": build, "date": date, "size": len(data), "sha256": hashlib.sha256(data).hexdigest(), "minOSVersion": facts["MinimumOSVersion"],
               "downloadURL": f"https://github.com/{PROJECT}/releases/download/{version}-{build}/{ipa.name}",
               "localizedDescription": f"Build {build}. Keep a copy of your saves before you upload any to your PS5.\n\n{changes(version, log)}"}
    app = {"name": "GarlicTransfer", "bundleIdentifier": APP, "developerName": "Moolynx", "subtitle": "Keep your PS5 saves on your iPad", "category": "utilities",
           "localizedDescription": "A companion app for GarlicSaves. Copies your PS5 saves to your iPad, keeps them organised, and sends them back when you need them.",
           "appPermissions": {"entitlements": [], "privacy": {key: text for key, text in facts.items() if key.endswith("UsageDescription")}}, "versions": [release],
           # Older signing apps look for the newest version here.
           "version": version, "versionDate": date, "versionDescription": release["localizedDescription"], "downloadURL": release["downloadURL"], "size": release["size"]}
    return {"name": "GarlicTransfer", "identifier": "io.github.moolynx.garlictransfer.source", "subtitle": "Companion app for GarlicSaves", "website": f"https://github.com/{PROJECT}",
            "description": "A companion app for GarlicSaves on iPad. Based on GarlicTransfer by earthonion and contributors. Licensed under GPL-3.0."} | look | {"apps": [app | look], "news": []}


def main(arguments=None):
    reader = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    jobs = reader.add_subparsers(dest="job", required=True)
    jobs.add_parser("icons").add_argument("app", type=pathlib.Path)
    job = jobs.add_parser("check")
    job.add_argument("ipa", type=pathlib.Path)
    job.add_argument("--version", required=True)
    job.add_argument("--build", required=True)
    job = jobs.add_parser("source")
    job.add_argument("ipa", type=pathlib.Path)
    job.add_argument("--commit", required=True)
    job.add_argument("--to", type=pathlib.Path, required=True)
    given = reader.parse_args(arguments)
    try:
        if given.job == "icons":
            put_icons(given.app)
            print(f"{len(pictures())} pictures for {len(ICONS)} icons are in place")
        elif given.job == "source":
            now = datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ")
            text = json.dumps(source(given.ipa, given.commit, pathlib.Path("CHANGELOG.md").read_text("utf-8"), now), indent=2, ensure_ascii=False)
            given.to.write_text(text + "\n", "utf-8")
            print(text)
        else:
            check(given.ipa, given.version, given.build)
            data = given.ipa.read_bytes()
            print(f"{given.ipa.name} is fine: {len(data) / 1e6:.1f} MB, SHA-256 {hashlib.sha256(data).hexdigest()}")
    except (Wrong, OSError, KeyError, ValueError, zipfile.BadZipFile) as problem:
        sys.exit(f"::error::{problem}")


if __name__ == "__main__":
    main()
