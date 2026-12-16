#!/usr/bin/env python3
"""Regenerate the compact Division I TEAMS table embedded in college_sports_hub.star.

ESPN uses a different team id per sport (Arkansas is 8 in football and
basketball, 58 in baseball, 470 in softball; id 8 in baseball is Korea).
School name (ESPN "location") is the matching key across sports.

Row format (10 pipe-separated columns):
  location|nick|abbr|color|base|fb|wbb|bsb|sb|ncaa
- nick: displayName suffix after location (or "=Full Name" if it does not start with location)
- base: primary ESPN id (mbb, or wbb if no mbb)
- fb, wbb: "=" when equal to base, "" when absent, else explicit id
- ncaa: optional NCAA.com seo slug override when generic normalization cannot derive it

Usage: python3 tools/gen_teams.py > tools/teams_table.txt
       python3 tools/build.py --refresh-teams
Free, keyless: only reads site.api.espn.com team lists.
"""
import gzip, json, sys, urllib.request

B = "https://site.api.espn.com/apis/site/v2/sports/"
SPORTS = [  # key, path
    ("fb", "football/college-football"),
    ("mbb", "basketball/mens-college-basketball"),
    ("wbb", "basketball/womens-college-basketball"),
    ("bsb", "baseball/college-baseball"),
    ("sb", "baseball/college-softball"),
]

# Merge ESPN softball/sport location aliases onto the main school row so all 5 sports live on one row.
LOCATION_ALIASES = {
    "Miami (FL)": "Miami",
    "Virginia Commonwealth": "VCU",
    "Virginia Military": "VMI",
}

# Explicit NCAA.com seo slugs for D1 schools that cannot be derived by generic State->St./state-abbr rules.
NCAA_SEO_OVERRIDES = {
    "Alcorn State": "alcorn",
    "American University": "american",
    "App State": "appalachian-st",
    "Arkansas-Pine Bluff": "ark-pine-bluff",
    "Boston University": "boston-u",
    "Cal State Bakersfield": "bakersfield",
    "Central Connecticut": "central-conn-st",
    "Charleston": "col-of-charleston",
    "East Tennessee State": "east-tenn-st",
    "East Texas A&M": "texas-am-commerce",
    "FDU": "fairleigh-dickinson",
    "Florida International": "fiu",
    "Georgia Southern": "ga-southern",
    "Hawai'i": "hawaii",
    "Incarnate Word": "uiw",
    "IU Indianapolis": "iu-indy",
    "Kansas City": "umkc",
    "LIU": "long-island",
    "Little Rock": "ualr",
    "Miami": "miami-fl",
    "Middle Tennessee": "middle-tenn",
    "Mississippi Valley State": "mississippi-val",
    "Mount St. Mary's": "mt-st-marys",
    "NC State": "north-carolina-st",
    "Nicholls": "nicholls-st",
    "North Carolina A&T": "nc-at",
    "North Carolina Central": "nc-central",
    "Northern Iowa": "uni",
    "Omaha": "neb-omaha",
    "Penn": "pennsylvania",
    "Prairie View A&M": "prairie-view",
    "Purdue Fort Wayne": "fort-wayne",
    "Queens University": "queens-nc",
    "Saint Mary's": "st-marys-ca",
    "Sam Houston": "sam-houston-st",
    "San José State": "san-jose-st",
    "Seattle U": "seattle",
    "SE Louisiana": "southeastern-la",
    "SE Missouri State": "southeast-mo-st",
    "South Carolina Upstate": "usc-upstate",
    "Southeast Missouri State": "southeast-mo-st",
    "Southern": "southern-u",
    "St. John's": "st-johns-ny",
    "St. Thomas": "st-thomas-mn",
    "Tennessee-Martin": "ut-martin",
    "Texas A&M-Corpus Christi": "am-corpus-chris",
    "UAlbany": "albany-ny",
    "UIC": "ill-chicago",
    "UL Monroe": "la-monroe",
    "UMass": "massachusetts",
    "UMass Lowell": "mass-lowell",
    "USC": "southern-california",
    "UT Rio Grande Valley": "utrgv",
}


def lum(h):
    if len(h) != 6:
        return 0.0
    try:
        r, g, b = int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16)
    except ValueError:
        return 0.0
    return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0


def pick_color(ref):
    col = (ref.get("color") or "").lstrip("#").upper()
    alt = (ref.get("alternateColor") or "").lstrip("#").upper()
    if len(col) == 6 and lum(col) >= 0.10:
        return col
    if len(alt) == 6 and 0.10 <= lum(alt) <= 0.92:
        return alt
    return "334155"


def get(path):
    req = urllib.request.Request(
        B + path + "/teams?limit=1000",
        headers={"Accept-Encoding": "gzip", "User-Agent": "college-sports-hub/gen_teams"},
    )
    raw = urllib.request.urlopen(req, timeout=30).read()
    try:
        raw = gzip.decompress(raw)
    except OSError:
        pass
    return [x["team"] for x in json.loads(raw)["sports"][0]["leagues"][0]["teams"]]


lists = {k: get(p) for k, p in SPORTS}
by_loc = {}
for k, teams in lists.items():
    for t in teams:
        loc = t.get("location")
        if not loc or loc == "TBD" or "|" in loc:
            continue
        loc = LOCATION_ALIASES.get(loc, loc)
        by_loc.setdefault(loc, {}).setdefault(k, []).append(t)

def starlark_escape(value):
    """Escape a field for the pipe-separated TEAMS table inside a Starlark triple-quoted string.

    Backslashes, double quotes and newlines/control characters are escaped, and the "|" column
    separator is replaced with "/", so a surprising ESPN value cannot break out of the string or
    shift the table columns.
    """
    out = []
    for ch in str(value):
        if ch == "\\":
            out.append("\\\\")
        elif ch == '"':
            out.append('\\"')
        elif ch == "|":
            out.append("/")  # "|" separates columns, and Starlark decodes escapes before the split
        elif ord(ch) < 32 or ord(ch) == 127:
            out.append("\\u%04x" % ord(ch))
        else:
            out.append(ch)
    return "".join(out)

rows = []
for loc, d in sorted(by_loc.items(), key=lambda kv: kv[0].lower()):
    # Division I only: keep schools present in D1 men's or women's basketball.
    if not ("mbb" in d or "wbb" in d):
        continue
    ref = (d.get("mbb") or d.get("wbb"))[0]
    ids = {}
    for k, _ in SPORTS:
        c = d.get(k, [])
        pick = ""
        if c:
            same = [t for t in c if t.get("abbreviation") == ref.get("abbreviation")]
            pick = str((same or c)[0]["id"])
        ids[k] = pick

    disp = ref.get("displayName") or loc
    if disp == loc:
        nick = ""
    elif disp.startswith(loc + " "):
        nick = disp[len(loc) + 1:]
    else:
        nick = "=" + disp

    base = ids["mbb"] or ids["wbb"]
    fb_c = "=" if (ids["fb"] != "" and ids["fb"] == base) else ids["fb"]
    wbb_c = "=" if (ids["wbb"] != "" and ids["wbb"] == base) else ids["wbb"]
    # If mbb was absent and base came from wbb, encode explicitly via mbb="" marker?
    # Wait: verify whether any D1 school has wbb without mbb.
    if ids["mbb"] == "" and ids["wbb"] != "":
        base = ""
        wbb_c = ids["wbb"]
        fb_c = ids["fb"]

    color = pick_color(ref)
    abbr = ref.get("abbreviation") or loc[:4].upper()
    ncaa = NCAA_SEO_OVERRIDES.get(loc, "")
    fields = [loc, nick, abbr, color, base, fb_c, wbb_c, ids["bsb"], ids["sb"]]
    if ncaa:
        fields.append(ncaa)
    rows.append("|".join(starlark_escape(f) for f in fields))

sys.stdout.write("\n".join(rows) + "\n")
sys.stderr.write("%d D1 teams (%d bytes)\n" % (len(rows), sum(len(r) + 1 for r in rows)))
