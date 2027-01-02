#!/usr/bin/env python3
"""Makes the lists of games inside the app from two public ones:

- andshrew/PlayStation-Titles: every title ID with its name and region
- sharpemu/sharpemu-site: which game of the PlayStation Store a title ID belongs to, and its cover

Run it in the main folder of the project. It downloads both, unless they are given:

    python3 Scripts/game_lists.py [PS5_Titles.json games.json]
"""
import collections
import json
import pathlib
import re
import sys
import urllib.request

RESOURCES = pathlib.Path("App/Resources")
TITLES = "https://raw.githubusercontent.com/andshrew/PlayStation-Titles/main/Json/PS5_Titles.json"
COVERS = "https://raw.githubusercontent.com/sharpemu/sharpemu-site/11a5671ee8fff5d3ab2b509796528f6c1bcfd393/src/data/games.json"

ID = re.compile(r"PPSA\d{5}", re.ASCII)
# The first letters of a store code say where it is from. The app only tells five regions apart.
REGIONS = {"US": "US UP UM UT UB UA", "EU": "EU EP EM ET EB", "AS": "AS HA HT HP HB", "JP": "JP JA JB", "KR": "KR KP"}
REGION_OF = {code: region for region, codes in REGIONS.items() for code in codes.split()}
LANGUAGES = {"UP": "en-US", "EP": "en-GB", "JP": "ja-JP", "HP": "en-HK", "KP": "ko-KR"}
# Things with a title ID of their own that have no saves of the game.
EXTRAS = re.compile(r"\b(soundtrack|art\s*book|bonus\s*content|demo|trial|beta|alpha|test build)\b"
                    r"|サウンドトラック|アートブック|ボーナスコンテンツ|体験版|原声带|试玩版|美术设定集", re.IGNORECASE | re.ASCII)
UNFINISHED = re.compile(r"beta|demo|trial|alpha", re.IGNORECASE)


def one_line(text):
    return " ".join((text or "").split())


def title_of(entry):
    """The ID and the name of an entry, or nothing when it is of no use."""
    title, name = (entry.get("titleId") or "").split("_")[0], one_line(entry.get("name"))
    return (title, name) if ID.fullmatch(title) and name else None


def names(titles):
    """ID and name. When a title is listed twice, the last one counts."""
    return dict(sorted(filter(None, map(title_of, titles))))


def regions(titles):
    """ID, game, region and name of every game that has more than one version."""
    rows, unclear = {}, set()
    for entry in titles:
        known, game, region = title_of(entry), entry.get("conceptId"), REGION_OF.get(entry.get("region"))
        content = (entry.get("contentId") or "").split("-")[-1]
        if not known or not isinstance(game, int) or game <= 0 or not region or not content:
            continue
        if EXTRAS.search(known[1]) or UNFINISHED.search(content):
            continue
        title, row = known[0], (known[0], str(game), region, known[1])
        if rows.setdefault(title, row)[1:3] != row[1:3]:
            unclear.add(title)
        rows[title] = row
    rows = {title: row for title, row in rows.items() if title not in unclear}
    versions = collections.Counter(row[1] for row in rows.values())
    return [row for _, row in sorted(rows.items()) if versions[row[1]] > 1]


def covers(games):
    """What the app needs to ask the store for a cover, and where the cover was, by ID."""
    found = {}
    for game in games:
        concept, name = game.get("conceptId"), one_line(game.get("name"))
        if not isinstance(concept, int) or concept <= 0 or not name:
            continue
        row = {"concept": str(concept), "name": name, "locale": LANGUAGES.get(game.get("region"), "en-US")}
        cover = game.get("cover")
        if isinstance(cover, str) and re.fullmatch(r"https://image\.api\.playstation\.com/vulcan/[^\s#]+", cover):
            row["cover"] = cover
        # An ID can also stand among the other versions of another game. Its own entry knows better.
        for title in game.get("allTitleIds") or []:
            if isinstance(title, str) and ID.fullmatch(title):
                found.setdefault(title, row)
        if ID.fullmatch(game.get("titleId") or ""):
            found[game["titleId"]] = row
    return dict(sorted(found.items()))


def read(place):
    if place.startswith("https://"):
        with urllib.request.urlopen(place, timeout=120) as answer:
            return json.load(answer)
    return json.loads(pathlib.Path(place).read_text(encoding="utf-8"))


def table(rows):
    return "".join("\t".join(row) + "\n" for row in rows)


def main(arguments):
    titles, games = map(read, arguments or [TITLES, COVERS])
    files = {"PS5Names.tsv": table(names(titles).items()), "PS5Regions.tsv": table(regions(titles)),
             "PS5Covers.json": json.dumps(covers(games), ensure_ascii=False, separators=(",", ":")) + "\n"}
    for name, text in files.items():
        # A list that is far too short means that the source has changed.
        if len(text) < 100_000:
            raise SystemExit(f"{name} would be almost empty. Nothing was changed.")
    for name, text in files.items():
        (RESOURCES / name).write_text(text, encoding="utf-8")
        print(f"{name}: {len(text):,} characters")


if __name__ == "__main__":
    main(sys.argv[1:])
