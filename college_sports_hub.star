"""
Applet: College Sports
Summary: Game-day card for any Division I college team
Description: Shows a Division I college team's football, basketball, baseball (and optionally women's basketball and softball) games from 48 hours before kickoff to 48 hours after the final. Upcoming games show date, time and TV. Live games show score, clock and game situation. Finished games show the result, with optional spoiler-free mode. Hides itself when nothing qualifies. Uses ESPN's team schedule with automatic fallback to ESPN's filtered scoreboard and an optional NCAA scoreboard mirror.
Author: Andrew Holmes
"""

load("encoding/base64.star", "base64")
load("encoding/json.star", "json")
load("http.star", "http")
load("math.star", "math")
load("render.star", "render")
load("schema.star", "schema")
load("time.star", "time")

# ---------------------------------------------------------------- constants

DEFAULT_TIMEZONE = "America/Chicago"
DEFAULT_ACCENT = "#4C6A92"
DARK_HEADER_FALLBACK = "#2C3440"

HOUR = 3600
DEFAULT_HOURS_AHEAD = 48
DEFAULT_HOURS_AFTER = 48
DEFAULT_MAX_SCREENS = 3
DEFAULT_PAGE = 1
MAX_SCREENS_CAP = 3  # 4 screens would be ~3.75 s each, too quick to read across a room
ANIMATION_MS = 15000  # Pixlet caps an animation at 15 s
WINDOW_BEFORE = DEFAULT_HOURS_AHEAD * HOUR
WINDOW_AFTER = DEFAULT_HOURS_AFTER * HOUR

ESPN = "https://site.api.espn.com/apis/site/v2/sports/"
EASTERN_TZ = "America/New_York"

WHITE = "#FFFFFF"
GOLD = "#FFD24A"
GRAY = "#B0B0B0"
DIM_GRAY = "#686868"
GREEN = "#4CD964"
RED = "#FF7070"
HEX_CHARS = "0123456789abcdefABCDEF"

SPORTS = {
    "football": {
        "label": "FB",
        "cfg": "football",
        "default": True,
        "espn": "football/college-football",
        "sb_group": "80",
        "ncaa": "football/fbs",
        "hours": 4,
        "icon": "FOOTBALL",
        "months": [8, 9, 10, 11, 12, 1],
        "post_months": [12, 1],
    },
    "mens_basketball": {
        "label": "MBB",
        "cfg": "mens_basketball",
        "default": True,
        "espn": "basketball/mens-college-basketball",
        "sb_group": "50",
        "ncaa": "basketball-men/d1",
        "hours": 3,
        "icon": "BASKETBALL",
        "months": [11, 12, 1, 2, 3, 4],
        "post_months": [2, 3, 4],
    },
    "baseball": {
        "label": "BSB",
        "cfg": "baseball",
        "default": True,
        "espn": "baseball/college-baseball",
        "sb_group": "",
        "ncaa": "baseball/d1",
        "hours": 4,
        "icon": "BASEBALL",
        "months": [2, 3, 4, 5, 6],
        "post_months": [5, 6],
    },
    "womens_basketball": {
        "label": "WBB",
        "cfg": "womens_basketball",
        "default": False,
        "espn": "basketball/womens-college-basketball",
        "sb_group": "50",
        "ncaa": "basketball-women/d1",
        "hours": 3,
        "icon": "BASKETBALL",
        "months": [11, 12, 1, 2, 3, 4],
        "post_months": [2, 3, 4],
    },
    "softball": {
        "label": "SB",
        "cfg": "softball",
        "default": False,
        "espn": "baseball/college-softball",
        "sb_group": "",
        "ncaa": "softball/d1",
        "hours": 3,
        "icon": "SOFTBALL",
        "months": [2, 3, 4, 5, 6],
        "post_months": [5, 6],
    },
}
SPORT_ORDER = ["football", "mens_basketball", "baseball", "womens_basketball", "softball"]

TV_SHORT = {
    "SEC Network": "SECN",
    "SEC Network+": "SECN+",
    "ACC Network": "ACCN",
    "ACC Network Extra": "ACCNX",
    "Big Ten Network": "BTN",
    "Big Ten Network+": "BTN+",
    "B1G+": "BTN+",
    "Big 12 Now": "B12N",
    "BIG12N+": "B12N+",
    "ESPN Unlimited": "ESPN+",
    "ESPN App": "ESPN+",
    "Longhorn Network": "LHN",
    "CBS Sports Network": "CBSSN",
    "Peacock": "PCOCK",
    "Prime Video": "PRIME",
    "truTV": "TRUTV",
    "The CW Network": "CW",
    "The CW": "CW",
    "Paramount+": "PRMT+",
    "NBC Sports": "NBCSN",
    "Fox Sports 1": "FS1",
    "Fox Sports 2": "FS2",
    "PAC-12 Network": "PAC12",
    "Mountain West Network": "MWN",
    "FloCollege": "FLO",
    "FloSports": "FLO",
}

STATE_ABBR_RULES = [
    ("-illinois", "-ill"),
    ("-kentucky", "-ky"),
    ("-michigan", "-mich"),
    ("-washington", "-wash"),
    ("-carolina", "-caro"),
    ("-arkansas", "-ark"),
    ("-connecticut", "-conn"),
    ("-colorado", "-colo"),
    ("-indiana", "-ind"),
    ("-louisiana", "-la"),
    ("-alabama", "-ala"),
    ("-georgia", "-ga"),
    ("-tennessee", "-tenn"),
    ("-valley-state", "-val"),
    ("-southern", "-so"),
]

# ---------------------------------------------------------------- main

def main(config):
    tz = get_timezone(config)
    now = time.now()
    raw_team = team_from_config(config)
    if raw_team == "":
        return pick_team_root()
    info = team_info(raw_team)
    if info == None:
        return unknown_team_root(raw_team)

    if config.bool("use_team_color", True):
        accent = normalize_hex("#" + info["color"], DEFAULT_ACCENT)
    else:
        accent = normalize_hex(config.str("accent_color", DEFAULT_ACCENT), DEFAULT_ACCENT)

    source = config.str("data_source", "auto")
    ncaa_base = normalize_ncaa_base(config.str("ncaa_api_url", ""))
    spoiler = config.str("spoiler_mode", "off")
    if spoiler != "finals" and spoiler != "all":
        spoiler = "off"
    allow_live_bust = not config.bool("no_live_bust", False)

    ahead_h = int_setting(config, "hours_ahead", DEFAULT_HOURS_AHEAD, 12, 96)
    after_h = int_setting(config, "hours_after", DEFAULT_HOURS_AFTER, 12, 96)
    max_screens = int_setting(config, "max_screens", DEFAULT_MAX_SCREENS, 1, MAX_SCREENS_CAP)
    page = int_setting(config, "page", DEFAULT_PAGE, 1, 2)

    games = []
    for key in SPORT_ORDER:
        sport = SPORTS[key]
        if not config.bool(sport["cfg"], sport["default"]):
            continue
        found = load_games(key, info, now, source, ahead_h, after_h, ncaa_base, allow_live_bust)
        games.extend(select_games(found, now, ahead_h * HOUR, after_h * HOUR))

    chosen = prioritize(games, max_screens, page)
    if config.bool("emit_state", False):
        print("CSH_STATE=" + compute_poll_state(chosen, now))
    if len(chosen) == 0:
        return []  # nothing qualifies (or this page is empty): Tidbyt skips the app
    return build_root(chosen, accent, tz, now, spoiler)

def compute_poll_state(games, now):
    if len(games) == 0:
        return "idle"
    near = False
    for g in games:
        st = g["state"]
        if st == "in" or st == "susp" or st == "delay":
            return "live"
        if st == "pre" and g["start"] - now.unix <= 2 * HOUR and now.unix - g["start"] <= 4 * HOUR:
            near = True
    return "near" if near else "active"

# ---------------------------------------------------------------- settings

def get_timezone(config):
    tz = config.str("timezone", "auto").strip()
    if tz == "" or tz == "auto":
        tz = str(config.get("$tz") or "").strip()
    if tz != "" and time.is_valid_timezone(tz):
        return tz
    return DEFAULT_TIMEZONE

def team_from_config(config):
    """Return the configured team, or "" when the user has not picked one yet."""
    raw = config.get("team", "")
    if raw == None:
        return ""
    s = str(raw).strip()
    if s.startswith("{"):  # typeahead stores {"display": ..., "value": ...}
        decoded = json.decode(s, None)
        if type(decoded) == "dict":
            v = decoded.get("value") or decoded.get("display") or ""
            s = str(v).strip()
    return s

def normalize_ncaa_base(url):
    """Validate the optional NCAA mirror URL. Blank or unsafe URLs disable the mirror."""
    u = (url or "").strip()
    if u == "":
        return ""
    if not ncaa_url_is_safe(u):
        return ""
    u = "https://" + u[8:]  # normalize the scheme so the request URL is always lowercase https
    u = u.rstrip("/")
    if not u.endswith("/scoreboard"):
        u = u + "/scoreboard"
    return u + "/"

_URL_BAD_CHARS = [" ", "@", "?", "#", "%", "\\"]
_BLOCKED_HOST_SUFFIXES = [".localhost", ".local", ".internal", ".lan", ".home", ".home.arpa", ".intranet", ".corp"]

def _all_digits(s):
    return s != "" and s.isdigit()

def _is_hex(s):
    if s == "":
        return False
    for ch in s.lower().elems():
        if ch not in "0123456789abcdef":
            return False
    return True

def _ipv4_octets(host):
    """Return [a, b, c, d] for a strict dotted-decimal IPv4 literal, else None."""
    parts = host.split(".")
    if len(parts) != 4:
        return None
    out = []
    for p in parts:
        if not _all_digits(p) or len(p) > 3 or (len(p) > 1 and p.startswith("0")):
            return None
        n = int(p)
        if n > 255:
            return None
        out.append(n)
    return out

def _ipv4_blocked(o):
    a, b = o[0], o[1]
    if a in [0, 10, 127] or a >= 224:
        return True  # this-network, private, loopback, multicast/reserved
    if a == 100 and b >= 64 and b <= 127:
        return True  # carrier-grade NAT
    if a == 169 and b == 254:
        return True  # link-local (includes cloud metadata)
    if a == 172 and b >= 16 and b <= 31:
        return True  # private
    if a == 192 and b == 168:
        return True  # private
    if a == 192 and b == 0 and o[2] == 0:
        return True
    if a == 198 and (b == 18 or b == 19):
        return True  # benchmarking
    return False

def _split_groups(h):
    """Parse colon-separated IPv6 groups; None if malformed."""
    if h == "":
        return []
    out = []
    for g in h.split(":"):
        if not _is_hex(g) or len(g) > 4:
            return None
        out.append(int(g, 16))
    return out

def _ipv6_blocked(addr):
    """True when an IPv6 literal is malformed or not a public global-unicast address."""
    a = addr.lower()
    if a == "":
        return True
    if "." in a:  # embedded IPv4 tail, e.g. ::ffff:127.0.0.1
        i = a.rfind(":")
        tail = _ipv4_octets(a[i + 1:]) if i >= 0 else None
        if tail == None or _ipv4_blocked(tail):
            return True
        a = a[:i + 1] + "0:0"
    halves = a.split("::")
    if len(halves) > 2:
        return True
    left = _split_groups(halves[0])
    if left == None:
        return True
    if len(halves) == 1:
        full = left
        if len(full) != 8:
            return True
    else:
        right = _split_groups(halves[1])
        if right == None or len(left) + len(right) > 7:
            return True
        full = left + [0] * (8 - len(left) - len(right)) + right
    if full[0] < 0x2000 or full[0] > 0x3FFF:
        return True  # not global unicast: ::, ::1, fc00::/7, fe80::/10, ff00::/8, IPv4-mapped
    if full[0] == 0x2001 and full[1] == 0x0DB8:
        return True  # documentation range
    return False

def ncaa_url_is_safe(u):
    """Allow only https:// URLs on public hosts (no localhost, loopback, private or link-local)."""
    if len(u) < 9 or u[:8].lower() != "https://":
        return False
    for ch in u.elems():
        if ch in _URL_BAD_CHARS or ord(ch) < 33 or ord(ch) > 126:
            return False
    rest = u[8:]
    hostport = rest.split("/")[0]
    if hostport == "":
        return False
    if hostport.startswith("["):
        end = hostport.find("]")
        if end < 0:
            return False
        after = hostport[end + 1:]
        if after != "" and (not after.startswith(":") or not _all_digits(after[1:])):
            return False
        return not _ipv6_blocked(hostport[1:end])
    host = hostport
    if ":" in hostport:
        hp = hostport.split(":")
        if len(hp) != 2 or not _all_digits(hp[1]):
            return False
        host = hp[0]
    host = host.lower()
    if host.endswith("."):
        host = host[:-1]
    if host == "" or len(host) > 253:
        return False
    octets = _ipv4_octets(host)
    if octets != None:
        return not _ipv4_blocked(octets)
    labels = host.split(".")

    # Reject numeric-looking hosts that are not strict dotted decimal (decimal, hex or octal IPv4 forms).
    numeric = True
    for lab in labels:
        if lab == "":
            return False
        if not (_all_digits(lab) or (lab.startswith("0x") and _is_hex(lab[2:]))):
            numeric = False
        for ch in lab.elems():
            if not (ch.isalnum() or ch == "-"):
                return False
    if numeric or host.startswith("0x"):
        return False
    if len(labels) < 2:
        return False  # single-label names are local
    if host == "localhost":
        return False
    for suf in _BLOCKED_HOST_SUFFIXES:
        if host.endswith(suf):
            return False
    return True

def decode_team_row(row):
    p = row.split("|")
    if len(p) < 9:
        return None
    loc = p[0]
    nick = p[1]
    if nick == "":
        disp = loc
    elif nick.startswith("="):
        disp = nick[1:]
    else:
        disp = loc + " " + nick
    base = p[4]
    fb_id = base if p[5] == "=" else p[5]
    wbb_id = base if p[6] == "=" else p[6]
    ncaa_seo = p[9] if len(p) > 9 else ""
    return {
        "location": loc,
        "name": disp,
        "abbr": p[2],
        "color": p[3],
        "ncaa_seo": ncaa_seo,
        "ids": {
            "football": fb_id,
            "mens_basketball": base,
            "womens_basketball": wbb_id,
            "baseball": p[7],
            "softball": p[8],
        },
    }

def team_info(location):
    """Look up a D1 school in TEAMS by location, full display name, or unambiguous abbr."""
    want_raw = (location or "").strip()
    if want_raw == "":
        return None
    at = TEAMS.find("\n" + want_raw + "|")
    if at >= 0:
        end = TEAMS.find("\n", at + 1)
        row = TEAMS[at + 1:end] if end >= 0 else TEAMS[at + 1:]
        return decode_team_row(row)

    want = want_raw.lower()
    disp_hit = None
    abbr_hits = []
    for line in TEAMS.split("\n"):
        if line == "":
            continue
        info = decode_team_row(line)
        if info == None:
            continue
        if info["location"].lower() == want:
            return info
        if disp_hit == None and info["name"].lower() == want:
            disp_hit = info
        if info["abbr"].lower() == want:
            abbr_hits.append(info)
    if disp_hit != None:
        return disp_hit
    if len(abbr_hits) == 1:
        return abbr_hits[0]
    return None

def search_teams(pattern):
    """Typeahead handler: school-name prefix matches first, then name or abbreviation."""
    want = (pattern or "").lower().strip()
    first = []
    rest = []
    for line in TEAMS.split("\n"):
        if line == "":
            continue
        info = decode_team_row(line)
        if info == None:
            continue
        loc_l = info["location"].lower()
        name_l = info["name"].lower()
        abbr_l = info["abbr"].lower()
        if want == "" or loc_l.startswith(want):
            first.append(schema.Option(display = info["name"], value = info["location"]))
        elif want in loc_l or want in name_l or want == abbr_l:
            rest.append(schema.Option(display = info["name"], value = info["location"]))
    return (first + rest)[:40]

def _accent_fields(use_team_color):
    if use_team_color == "true":
        return []
    return [
        schema.Color(
            id = "accent_color",
            name = "Custom header color",
            desc = "Header bar color when team color is disabled.",
            icon = "brush",
            default = DEFAULT_ACCENT,
        ),
    ]

def _advanced_fields(show_advanced):
    if show_advanced != "true":
        return []
    return [
        schema.Dropdown(
            id = "hours_ahead",
            name = "Hours ahead",
            desc = "Show upcoming games this many hours before start.",
            icon = "hourglassStart",
            default = "48",
            options = [schema.Option(display = "%d hours" % h, value = str(h)) for h in [12, 24, 48, 72, 96]],
        ),
        schema.Dropdown(
            id = "hours_after",
            name = "Hours after",
            desc = "Keep final scores this many hours after the game ends.",
            icon = "hourglassEnd",
            default = "48",
            options = [schema.Option(display = "%d hours" % h, value = str(h)) for h in [12, 24, 48, 72, 96]],
        ),
        schema.Dropdown(
            id = "max_screens",
            name = "Max screens",
            desc = "Games shown per installation. Total animation stays under 15 seconds.",
            icon = "clone",
            default = "3",
            options = [
                schema.Option(display = "1 screen", value = "1"),
                schema.Option(display = "2 screens", value = "2"),
                schema.Option(display = "3 screens", value = "3"),
            ],
        ),
        schema.Dropdown(
            id = "page",
            name = "Page",
            desc = "Page 1 shows games 1 to N; Page 2 shows games N+1 to 2N and hides when empty.",
            icon = "copy",
            default = "1",
            options = [
                schema.Option(display = "Page 1 (games 1 to N)", value = "1"),
                schema.Option(display = "Page 2 (games N+1 to 2N)", value = "2"),
            ],
        ),
        schema.Dropdown(
            id = "data_source",
            name = "Data source",
            desc = "Auto uses ESPN schedule, then ESPN scoreboard, then optional NCAA mirror.",
            icon = "database",
            default = "auto",
            options = [
                schema.Option(display = "Auto (recommended)", value = "auto"),
                schema.Option(display = "ESPN schedule only", value = "espn"),
                schema.Option(display = "ESPN scoreboard only", value = "espn_scoreboard"),
                schema.Option(display = "NCAA mirror only", value = "ncaa"),
            ],
        ),
        schema.Text(
            id = "ncaa_api_url",
            name = "NCAA mirror URL (optional)",
            desc = "Optional self-hosted ncaa-api base URL for tertiary fallback (leave blank to disable). Must be https on a public host.",
            icon = "server",
            default = "",
        ),
    ]

def get_schema():
    zones = [
        ["Auto (device time zone)", "auto"],
        ["Eastern (New York)", "America/New_York"],
        ["Central (Chicago)", "America/Chicago"],
        ["Mountain (Denver)", "America/Denver"],
        ["Arizona (Phoenix)", "America/Phoenix"],
        ["Pacific (Los Angeles)", "America/Los_Angeles"],
        ["Alaska (Anchorage)", "America/Anchorage"],
        ["Hawaii (Honolulu)", "Pacific/Honolulu"],
        ["Puerto Rico", "America/Puerto_Rico"],
        ["UTC", "UTC"],
    ]
    return schema.Schema(
        version = "1",
        fields = [
            schema.Typeahead(
                id = "team",
                name = "College team",
                desc = "Search Division I college teams.",
                icon = "graduationCap",
                handler = search_teams,
            ),
            schema.Toggle(id = "football", name = "Football", desc = "Include football.", icon = "football", default = True),
            schema.Toggle(id = "mens_basketball", name = "Men's basketball", desc = "Include men's basketball.", icon = "basketball", default = True),
            schema.Toggle(id = "baseball", name = "Baseball", desc = "Include baseball.", icon = "baseball", default = True),
            schema.Toggle(id = "womens_basketball", name = "Women's basketball", desc = "Include women's basketball.", icon = "basketball", default = False),
            schema.Toggle(id = "softball", name = "Softball", desc = "Include softball.", icon = "baseball", default = False),
            schema.Dropdown(
                id = "timezone",
                name = "Time zone",
                desc = "Time zone for game times (Auto uses your device setting).",
                icon = "clock",
                default = "auto",
                options = [schema.Option(display = z[0], value = z[1]) for z in zones],
            ),
            schema.Dropdown(
                id = "spoiler_mode",
                name = "Spoiler-free mode",
                desc = "Hide scores so recorded games are not spoiled.",
                icon = "eyeSlash",
                default = "off",
                options = [
                    schema.Option(display = "Off (show all scores)", value = "off"),
                    schema.Option(display = "Hide final scores", value = "finals"),
                    schema.Option(display = "Hide live & final scores", value = "all"),
                ],
            ),
            schema.Toggle(
                id = "use_team_color",
                name = "Use team color",
                desc = "Color the header using the school's primary color.",
                icon = "palette",
                default = True,
            ),
            schema.Generated(
                id = "color_picker",
                source = "use_team_color",
                handler = _accent_fields,
            ),
            schema.Toggle(
                id = "show_advanced",
                name = "Advanced settings",
                desc = "Show window hours, paging, and data source options.",
                icon = "sliders",
                default = False,
            ),
            schema.Generated(
                id = "advanced_opts",
                source = "show_advanced",
                handler = _advanced_fields,
            ),
        ],
    )

# ---------------------------------------------------------------- game model
#
# All three sources normalize into this dict:
#   id, sport, src, start (unix s), time_ok, state ("pre"|"in"|"post"|"ppd"|"delay"|"susp"),
#   us/opp: {abbr, score, rank}, loc ("home"|"away"|"neutral"),
#   tv, live (clock text), detail (down/dist, outs, bonus), poss (""|"us"|"opp"),
#   bases ([b1, b2, b3]), fin_tag (""|"OT"|"2OT"|"11"), won (True/False/None)

def mk_game(gid, sport, src, start, time_ok, state, us, opp, loc, tv, live, won, detail = "", poss = "", bases = None, fin_tag = ""):
    return {
        "id": gid,
        "sport": sport,
        "src": src,
        "start": start,
        "time_ok": time_ok,
        "state": state,
        "us": us,
        "opp": opp,
        "loc": loc,
        "tv": tv,
        "live": live,
        "won": won,
        "detail": detail,
        "poss": poss,
        "bases": bases if bases != None else [False, False, False],
        "fin_tag": fin_tag,
    }

def load_games(key, info, now, source, ahead_h = DEFAULT_HOURS_AHEAD, after_h = DEFAULT_HOURS_AFTER, ncaa_base = "", allow_live_bust = True):
    """Tier 1: ESPN schedule -> Tier 2: ESPN scoreboard -> Tier 3: optional NCAA mirror."""
    tid = info["ids"][key]
    if source == "espn":
        if tid == "":
            return []
        games = espn_games(key, tid, now, ahead_h, after_h, allow_live_bust)
        return games if games != None else []

    if source == "espn_scoreboard":
        if tid == "":
            return []
        games = espn_scoreboard_games(key, tid, now, ahead_h, after_h)
        return games if games != None else []

    if source == "ncaa":
        if ncaa_base == "":
            return []
        games = ncaa_games(key, info, now, ahead_h, after_h, ncaa_base)
        return games if games != None else []

    # source == "auto"
    if tid != "":
        games = espn_games(key, tid, now, ahead_h, after_h, allow_live_bust)
        if games != None:
            return games
        games = espn_scoreboard_games(key, tid, now, ahead_h, after_h)
        if games != None:
            return games

    if ncaa_base != "":
        games = ncaa_games(key, info, now, ahead_h, after_h, ncaa_base)
        if games != None:
            return games
    return []

def to_int(v, default = -1):
    if v == None:
        return default
    s = str(v).strip()
    if s == "":
        return default
    if s.startswith("-"):
        if len(s) > 1 and s[1:].isdigit():
            return int(s)
        return default
    if not s.isdigit():
        return default
    return int(s)

def int_setting(config, key, default, lo, hi):
    v = to_int(config.str(key, str(default)), default)
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v

def day_offset(base_time, delta_days, tz):
    """DST-safe calendar day offset anchored at local noon."""
    return time.time(
        year = base_time.year,
        month = base_time.month,
        day = base_time.day + delta_days,
        hour = 12,
        location = tz,
    )

def is_hot_game(g, now):
    """True only when a game is live/delayed/suspended or imminent (never post/ppd)."""
    st = g["state"]
    if st == "in" or st == "delay" or st == "susp":
        return True
    if st == "pre":
        delta = g["start"] - now.unix
        if delta < 1 * HOUR and delta > -2 * HOUR:
            return True
    return False

def hot(games, now):
    for g in games:
        if is_hot_game(g, now):
            return True
    return False

# ---- ESPN schedule (Tier 1) ------------------------------------------------

def espn_games(key, tid, now, ahead_h = DEFAULT_HOURS_AHEAD, after_h = DEFAULT_HOURS_AFTER, allow_live_bust = True):
    """Fetch regular + (in-season) postseason schedule; selectively bust only hot feed."""
    sport = SPORTS[key]
    et = now.in_location(EASTERN_TZ)
    in_post = et.month in sport["post_months"]
    reg = espn_fetch_one(key, tid, False, 600, False)
    if reg == None:
        return None

    post = []
    post_failed = False
    if in_post:
        p = espn_fetch_one(key, tid, True, 3600, False)
        if p == None:
            post_failed = True
        else:
            post = p

    if allow_live_bust:
        if hot(reg, now):
            fresh = espn_fetch_one(key, tid, False, 30, True)
            if fresh != None:
                reg = fresh
        if in_post and not post_failed and hot(post, now):
            fresh_p = espn_fetch_one(key, tid, True, 30, True)
            if fresh_p != None:
                post = fresh_p

    merged = merge_unique(reg, post)

    # If postseason failed during postseason months and regular season has no qualifying games,
    # signal unusable so Tier 2 (scoreboard) / Tier 3 (NCAA) can recover bowl/tournament games.
    if post_failed and len(select_games(merged, now, ahead_h * HOUR, after_h * HOUR)) == 0:
        return None
    return merged

def merge_unique(a, b):
    out = []
    seen = {}
    for lst in [a, b]:
        for g in lst:
            if g["id"] not in seen:
                seen[g["id"]] = True
                out.append(g)
    return out

def espn_fetch_one(key, tid, post, ttl, bust):
    base = ESPN + SPORTS[key]["espn"] + "/teams/" + tid + "/schedule"
    url = base + ("?seasontype=3" if post else "")
    if bust:
        url = url + ("&" if post else "?") + "_=live"
    res = http.get(url, ttl_seconds = ttl)
    if res.status_code != 200:
        return None
    data = json.decode(res.body(), None)
    if type(data) != "dict":
        return None
    team = data.get("team") or {}
    if str(team.get("id", tid)) != tid:
        return None
    events = data.get("events")
    if type(events) != "list":
        return None
    parsed = parse_espn(events, tid, key)
    if len(events) > 0 and len(parsed) == 0 and not post:
        return None
    return parsed

# ---- ESPN filtered scoreboard (Tier 2, zero third-party fallback) ----------

def espn_scoreboard_games(key, tid, now, ahead_h = DEFAULT_HOURS_AHEAD, after_h = DEFAULT_HOURS_AFTER):
    sport = SPORTS[key]
    et = now.in_location(EASTERN_TZ)
    if et.month not in sport["months"]:
        return []

    back = (after_h + 28) // 24
    fwd = (ahead_h + 24) // 24
    if back > 5:
        back = 5
    if fwd > 5:
        fwd = 5

    base = ESPN + sport["espn"] + "/scoreboard?limit=200"
    if sport["sb_group"] != "":
        base = base + "&groups=" + sport["sb_group"]

    games = []
    seen = {}
    ok = False
    for d in range(-back, fwd + 1):
        day = day_offset(et, d, EASTERN_TZ)
        url = base + "&dates=" + day.format("20060102")
        ttl = 60 if d == 0 else 600
        res = http.get(url, ttl_seconds = ttl)
        if res.status_code != 200:
            continue
        data = json.decode(res.body(), None)
        if type(data) != "dict" or type(data.get("events")) != "list":
            continue
        ok = True
        for g in parse_espn(data["events"], tid, key, "espn_sb"):
            if g["id"] not in seen:
                seen[g["id"]] = True
                games.append(g)
    if not ok:
        return None
    return games

# ---- ESPN parser -----------------------------------------------------------

def score_str(v):
    if v == None:
        return ""
    if type(v) == "dict":
        v = v.get("displayValue", v.get("value"))
        if v == None:
            return ""
    s = str(v).strip()
    if s.endswith(".0"):
        s = s[:-2]
    return s

def rank_str(competitor):
    cr = competitor.get("curatedRank")
    if type(cr) == "dict":
        r = to_int(cr.get("current"), -1)
        if r >= 1 and r <= 25:
            return str(r)
    return ""

def compact_down_dist(text):
    s = (text or "").strip()
    if s == "":
        return ""
    s = s.replace("1st", "1").replace("2nd", "2").replace("3rd", "3").replace("4th", "4")
    s = s.replace("Goal", "G").replace("goal", "G").replace("Inches", "in").replace("inches", "in")
    s = s.replace(" & ", "&").replace(" and ", "&")
    return s[:6]

def parse_situation(sport, c, tid):
    """Extract compact live detail, possession, and base runners from ESPN situation."""
    sit = c.get("situation")
    if type(sit) != "dict":
        return "", "", [False, False, False]

    if sport == "football":
        dd = compact_down_dist(sit.get("shortDownDistanceText") or sit.get("downDistanceText") or "")
        poss_id = str(sit.get("possession") or "")
        poss = ""
        if poss_id != "":
            poss = "us" if poss_id == tid else "opp"
        return dd, poss, [False, False, False]

    if sport == "baseball" or sport == "softball":
        bases = [
            bool(sit.get("onFirst")),
            bool(sit.get("onSecond")),
            bool(sit.get("onThird")),
        ]
        outs = to_int(sit.get("outs"), -1)
        balls = to_int(sit.get("balls"), -1)
        strikes = to_int(sit.get("strikes"), -1)
        parts = []
        if balls >= 0 and strikes >= 0:
            parts.append("%d-%d" % (balls, strikes))
        if outs >= 0 and outs <= 3:
            parts.append("%do" % outs)
        return " ".join(parts), "", bases

    if sport == "mens_basketball" or sport == "womens_basketball":
        if sit.get("isBonus") == True or sit.get("bonus") == True:
            return "BON", "", [False, False, False]
    return "", "", [False, False, False]

def parse_final_tag(short_detail):
    s = (short_detail or "").strip()
    if "/" in s:
        suffix = s.split("/", 1)[1].strip().upper()
        if suffix != "" and len(suffix) <= 3:
            return suffix
    return ""

def parse_espn(events, tid, sport, src_name = "espn"):
    out = []
    for ev in events:
        comps = ev.get("competitions") or []
        if len(comps) == 0:
            continue
        c = comps[0]
        when = c.get("date") or ev.get("date") or ""
        start = parse_iso(when)
        if start == None:
            continue
        us = None
        opp = None
        for t in c.get("competitors") or []:
            team = t.get("team") or {}
            if str(team.get("id", t.get("id", ""))) == tid:
                us = t
            else:
                opp = t
        if us == None or opp == None:
            continue

        status = c.get("status") or ev.get("status") or {}
        typ = status.get("type") or {}
        name = typ.get("name") or ""
        state = typ.get("state") or "pre"
        if name == "STATUS_CANCELED" or name == "STATUS_FORFEIT":
            continue
        if name == "STATUS_POSTPONED":
            state = "ppd"
        elif name == "STATUS_SUSPENDED":
            state = "susp" if state != "in" else "in"
        elif (name == "STATUS_DELAYED" or name == "STATUS_RAIN_DELAY") and state == "pre":
            state = "delay"
        if state not in ("pre", "in", "post", "ppd", "delay", "susp"):
            state = "pre"

        us_score = score_str(us.get("score"))
        opp_score = score_str(opp.get("score"))
        won = None
        if state == "post":
            if us.get("winner") == True:
                won = True
            elif opp.get("winner") == True:
                won = False
            elif to_int(us_score) >= 0 and to_int(opp_score) >= 0 and us_score != opp_score:
                won = to_int(us_score) > to_int(opp_score)

        loc = "away"
        if c.get("neutralSite") == True:
            loc = "neutral"
        elif us.get("homeAway") == "home":
            loc = "home"

        opp_team = opp.get("team") or {}
        opp_abbr = opp_team.get("abbreviation") or (opp_team.get("shortDisplayName") or "OPP")[:5]
        us_team = us.get("team") or {}

        detail = ""
        poss = ""
        bases = [False, False, False]
        if state == "in":
            detail, poss, bases = parse_situation(sport, c, tid)

        bcasts = c.get("geoBroadcasts") or c.get("broadcasts") or ev.get("broadcasts") or []
        fin_tag = parse_final_tag(typ.get("shortDetail") or "") if state == "post" else ""

        out.append(mk_game(
            str(ev.get("id") or c.get("id") or when),
            sport,
            src_name,
            start,
            c.get("timeValid", ev.get("timeValid", True)) != False,
            state,
            {"abbr": us_team.get("abbreviation") or "", "score": us_score, "rank": rank_str(us)},
            {"abbr": opp_abbr, "score": opp_score, "rank": rank_str(opp)},
            loc,
            pick_tv(bcasts),
            live_label(sport, status) if (state == "in" or state == "susp") else "",
            won,
            detail = detail,
            poss = poss,
            bases = bases,
            fin_tag = fin_tag,
        ))
    return out

def _digits_at(s, positions):
    for i in positions:
        if i >= len(s) or not s[i].isdigit():
            return False
    return True

def parse_iso(s):
    """Shape-checked ISO-8601 parser that never aborts Starlark on unexpected formats."""
    if s == None:
        return None
    raw = str(s).strip()
    if len(raw) < 17:
        return None

    # Strip optional fractional seconds (.123) before Z or +/- offset
    dot = raw.find(".")
    if dot > 15:
        tail = raw[dot + 1:]
        cut = 0
        for i in range(len(tail)):
            if tail[i].isdigit():
                cut = i + 1
            else:
                break
        raw = raw[:dot] + tail[cut:]

    if raw[4] != "-" or raw[7] != "-" or raw[10] != "T" or raw[13] != ":":
        return None
    if not _digits_at(raw, [0, 1, 2, 3, 5, 6, 8, 9, 11, 12, 14, 15]):
        return None

    n = len(raw)
    fmt = None
    if n == 17 and raw[16] == "Z":
        fmt = "2006-01-02T15:04Z"
    elif n == 20 and raw[16] == ":" and raw[19] == "Z" and _digits_at(raw, [17, 18]):
        fmt = "2006-01-02T15:04:05Z"
    elif n == 25 and raw[16] == ":" and (raw[19] == "+" or raw[19] == "-") and raw[22] == ":" and _digits_at(raw, [17, 18, 20, 21, 23, 24]):
        fmt = "2006-01-02T15:04:05Z07:00"
    elif n == 22 and (raw[16] == "+" or raw[16] == "-") and raw[19] == ":" and _digits_at(raw, [17, 18, 20, 21]):
        fmt = "2006-01-02T15:04Z07:00"
    else:
        return None

    t = time.parse_time(raw, format = fmt)
    return t.unix if t != None else None

def pick_tv(broadcasts):
    """Prefer national TV, then national streaming, then anything with a name."""
    best = ""
    best_rank = 99
    for b in broadcasts:
        if type(b) != "dict":
            continue
        media = b.get("media")
        if type(media) == "dict" and (media.get("shortName") or "") != "":
            name = media.get("shortName")
            kind = (b.get("type") or {}).get("shortName") or ""
            national = (b.get("market") or {}).get("type") == "National"
            rank = 0 if kind == "TV" else 1
            if not national:
                rank += 2
        else:
            # ESPN scoreboard format: {"market": "national", "names": ["SECN"]}
            names = b.get("names") or []
            if len(names) == 0 or not names[0]:
                continue
            name = str(names[0])
            mkt = str(b.get("market") or "").lower()
            rank = 0 if mkt == "national" else 2
        if rank < best_rank:
            best = name
            best_rank = rank
    return tv_short(best)

def tv_short(name):
    s = (name or "").strip()
    if s == "":
        return ""
    if s in TV_SHORT:
        return TV_SHORT[s]
    return s[:6].strip()

def live_label(sport, status):
    typ = status.get("type") or {}
    name = typ.get("name") or ""
    short = typ.get("shortDetail") or ""
    if name == "STATUS_HALFTIME":
        return "HALF"
    if name == "STATUS_DELAYED" or name == "STATUS_RAIN_DELAY":
        return "DELAY"
    if name == "STATUS_SUSPENDED":
        return "SUSP"
    if sport == "baseball" or sport == "softball":
        return short.replace("Bottom", "Bot").replace("Middle", "Mid")[:10]
    period = to_int(status.get("period"), 1)
    clock = (status.get("displayClock") or "").strip()
    label = period_label(sport, period)
    if name == "STATUS_END_PERIOD":
        return "END " + label
    if sport == "football" and period > 4:
        return label
    if clock == "" or clock == "0:00":
        return label
    return (label + " " + clock).strip()

def period_label(sport, period):
    if sport == "mens_basketball":
        if period <= 2:
            return "%dH" % period
        extra = period - 2
    else:
        if period <= 4:
            return "Q%d" % period
        extra = period - 4
    return "OT" if extra == 1 else "%dOT" % extra

# ---- Optional NCAA fallback (Tier 3) ---------------------------------------

def slugify(s):
    s = s.lower().replace("&", "").replace(".", "").replace("'", "").replace("(", "").replace(")", "")
    for _ in range(3):
        s = s.replace("  ", " ")
    return s.strip().replace(" ", "-")

def ncaa_slug_variants(info):
    out = []
    if info.get("ncaa_seo"):
        out.append(info["ncaa_seo"])
    s = slugify(info["location"])
    out.append(s)
    if s.endswith("-state"):
        out.append(s[:-6] + "-st")
    if s.startswith("cal-state-"):
        out.append("cal-st-" + s[10:])
    if s.startswith("saint-"):
        out.append("st-" + s[6:])
    if "saint-" in s:
        out.append(s.replace("saint-", "st-"))
    if s.startswith("west-"):
        out.append("west-" + s[5:])
    for full, short in STATE_ABBR_RULES:
        if full in s:
            alt = s.replace(full, short)
            out.append(alt)
            if alt.endswith("-state"):
                out.append(alt[:-6] + "-st")
    return out

def _football_week1_start(year):
    """Return Saturday before Labor Day (first Monday of September) in Eastern time."""
    sep1 = time.time(year = year, month = 9, day = 1, hour = 12, location = EASTERN_TZ)

    # weekday: Mon=0 .. Sun=6 via format
    dow = {"Mon": 0, "Tue": 1, "Wed": 2, "Thu": 3, "Fri": 4, "Sat": 5, "Sun": 6}.get(sep1.format("Mon"), 0)
    days_to_mon = (7 - dow) % 7
    labor_day = 1 + days_to_mon

    # Week 1 Saturday is 2 days before Labor Day (can be Aug 30/31)
    return time.time(year = year, month = 9, day = labor_day - 2, hour = 0, location = EASTERN_TZ)

def ncaa_games(key, info, now, ahead_h = DEFAULT_HOURS_AHEAD, after_h = DEFAULT_HOURS_AFTER, ncaa_base = ""):
    """Scoreboards for the days/weeks around today. None means feed unusable."""
    if ncaa_base == "":
        return None
    sport = SPORTS[key]
    et = now.in_location(EASTERN_TZ)
    if et.month not in sport["months"]:
        return []

    urls = []
    if key == "football":
        year = et.year if et.month >= 6 else et.year - 1
        wk1 = _football_week1_start(year)

        # Week 1 = 1; Week 0 = 0 (7 days before Week 1)
        week = int((now - wk1).hours // 168) + 1
        for w in [week - 1, week, week + 1]:
            if w >= 0 and w <= 16:
                wk_s = ("0%d" % w) if w < 10 else str(w)
                urls.append((ncaa_base + sport["ncaa"] + "/%d/%s" % (year, wk_s), 300 if w == week else 900))
        if et.month == 12 or et.month == 1:
            urls.append((ncaa_base + sport["ncaa"] + "/%d/P" % year, 300))
    else:
        back = (after_h + 28) // 24
        fwd = (ahead_h + 24) // 24
        if back < 2:
            back = 2
        if fwd < 2:
            fwd = 2
        if back > 5:
            back = 5
        if fwd > 5:
            fwd = 5
        for d in range(-back, fwd + 1):
            day = day_offset(et, d, EASTERN_TZ)
            ttl = 180 if d == 0 else 900
            urls.append((ncaa_base + sport["ncaa"] + "/" + day.format("2006/01/02"), ttl))

    games = []
    seen = {}
    ok = False
    for url, ttl in urls:
        res = http.get(url, ttl_seconds = ttl)
        if res.status_code != 200:
            continue
        data = json.decode(res.body(), None)
        if type(data) != "dict" or type(data.get("games")) != "list":
            continue
        ok = True
        for g in parse_ncaa(data["games"], info, key):
            if g["id"] not in seen:
                seen[g["id"]] = True
                games.append(g)
    if not ok:
        return None
    return games

def ncaa_is_us(side, info):
    names = side.get("names") or {}
    short = (names.get("short") or "").lower().strip()
    seo = (names.get("seo") or "").lower().strip()
    char6 = (names.get("char6") or "").upper().strip()
    loc_l = info["location"].lower()

    if info.get("ncaa_seo") and seo == info["ncaa_seo"]:
        return True
    if short == loc_l:
        return True
    if loc_l.endswith(" state") and short == loc_l[:-6] + " st.":
        return True
    if seo != "" and seo in ncaa_slug_variants(info):
        return True
    if char6 != "" and char6 == info["abbr"].upper() and not info.get("ncaa_seo"):
        return True
    return False

def ncaa_live_label(sport, period, clock):
    p = period.upper().strip()
    c = (clock or "").strip()
    if p == "HALFTIME" or p == "HALF":
        return "HALF"
    if "DELAY" in p:
        return "DELAY"
    if "SUSP" in p:
        return "SUSP"
    if sport == "baseball" or sport == "softball":
        return p.replace("BOTTOM", "Bot").replace("TOP", "Top").replace("MIDDLE", "Mid")[:10]
    n = {"1ST": 1, "2ND": 2, "3RD": 3, "4TH": 4}.get(p, 0)
    if n > 0:
        label = ("%dH" % n) if sport == "mens_basketball" else ("Q%d" % n)
    else:
        label = p[:6]
    if sport == "football" and label.endswith("OT"):
        return label
    if c == "" or c == "0:00":
        return label
    return (label + " " + c).strip()

def clamp_rank(v):
    r = to_int(v, -1)
    if r >= 1 and r <= 25:
        return str(r)
    return ""

def parse_ncaa(games, info, sport):
    out = []
    for item in games:
        g = item.get("game") or {}
        home = g.get("home") or {}
        away = g.get("away") or {}
        if ncaa_is_us(home, info):
            us = home
            opp = away
            loc = "home"
        elif ncaa_is_us(away, info):
            us = away
            opp = home
            loc = "away"
        else:
            continue
        start = to_int(g.get("startTimeEpoch"), 0)
        if start <= 0:
            continue

        raw = (g.get("gameState") or "pre").lower().strip()
        fmsg = (g.get("finalMessage") or "").upper().strip()
        if raw == "canceled" or raw == "cancelled" or "CANCEL" in fmsg:
            continue
        state = {"pre": "pre", "live": "in", "final": "post", "postponed": "ppd", "delayed": "delay"}.get(raw, "pre")
        if (state == "pre" or state == "post") and ("POSTPONED" in fmsg or fmsg == "PPD"):
            state = "ppd"
        elif state == "pre" and "DELAY" in fmsg:
            state = "delay"

        us_score = str(us.get("score") or "").strip()
        opp_score = str(opp.get("score") or "").strip()
        won = None
        if state == "post":
            if us.get("winner") == True:
                won = True
            elif opp.get("winner") == True:
                won = False
            elif to_int(us_score) >= 0 and to_int(opp_score) >= 0 and us_score != opp_score:
                won = to_int(us_score) > to_int(opp_score)

        label = ""
        if state == "in":
            label = ncaa_live_label(sport, g.get("currentPeriod") or "", g.get("contestClock") or "")

        st_txt = (g.get("startTime") or "").upper()
        time_ok = ("TBA" not in st_txt) and ("TBD" not in st_txt)
        opp_names = opp.get("names") or {}
        fin_tag = parse_final_tag(fmsg) if state == "post" else ""

        out.append(mk_game(
            str(g.get("gameID") or start),
            sport,
            "ncaa",
            start,
            time_ok,
            state,
            {"abbr": info["abbr"], "score": us_score, "rank": clamp_rank(us.get("rank"))},
            {"abbr": (opp_names.get("char6") or opp_names.get("short") or "OPP").replace(" ", "")[:5], "score": opp_score, "rank": clamp_rank(opp.get("rank"))},
            loc,
            tv_short(g.get("network") or ""),
            label,
            won,
            fin_tag = fin_tag,
        ))
    return out

# ---------------------------------------------------------------- selection

def select_games(games, now, ahead = WINDOW_BEFORE, after = WINDOW_AFTER):
    """Keep games from `ahead` seconds before start until `after` seconds after estimated end."""
    out = []
    n = now.unix
    for g in games:
        s = g["start"]
        hours = SPORTS[g["sport"]]["hours"] * HOUR
        state = g["state"]
        keep = False
        if state == "in" or state == "susp":
            # Allow up to 48h so overnight suspended baseball/softball games stay visible when resumed.
            keep = n - s < 48 * HOUR
        elif state == "pre" or state == "ppd" or state == "delay":
            if not g["time_ok"]:
                # ESPN encodes TBD times as midnight Eastern (04:00Z/05:00Z); keep visible all game day.
                keep = s - n <= ahead + 12 * HOUR and n - s <= 24 * HOUR
            else:
                keep = s - n <= ahead and n - s <= 6 * HOUR
        elif state == "post":
            keep = n >= s - 2 * HOUR and n - (s + hours) <= after
        if keep:
            out.append(g)
    return out

def _start_id(g):
    # start time, then sport+id, so two games never swap between pages on a refresh
    return (g["start"], g["sport"], g["id"])

def _start_id_rev(g):
    return (-g["start"], g["sport"], g["id"])

def prioritize(games, max_screens = DEFAULT_MAX_SCREENS, page = DEFAULT_PAGE):
    """Live/susp first, then upcoming/delayed, then most recent finals, then postponed."""
    live = sorted([g for g in games if g["state"] == "in" or g["state"] == "susp"], key = _start_id)
    soon = sorted([g for g in games if g["state"] == "pre" or g["state"] == "delay"], key = _start_id)
    done = sorted([g for g in games if g["state"] == "post"], key = _start_id_rev)
    ppd = sorted([g for g in games if g["state"] == "ppd"], key = _start_id)
    ranked = live + soon + done + ppd
    if max_screens < 1:
        max_screens = 1
    if page < 1:
        page = 1
    start = (page - 1) * max_screens
    return ranked[start:start + max_screens]

# ---------------------------------------------------------------- display

def build_root(games, accent, tz, now, spoiler = "off"):
    frames = [game_frame(g, accent, tz, now, spoiler) for g in games]
    if len(frames) == 1:
        return render.Root(child = frames[0])
    delay = ANIMATION_MS // len(frames)
    return render.Root(
        delay = delay,
        show_full_animation = True,
        child = render.Animation(children = frames),
    )

def pick_team_root():
    """Shown on a fresh install before the user picks a school."""
    return render.Root(
        child = render.Column(
            children = [
                render.Box(
                    width = 64,
                    height = 9,
                    color = DARK_HEADER_FALLBACK,
                    child = render.Padding(pad = (2, 1, 0, 0), child = render.Text("COLLEGE", font = "tom-thumb", color = WHITE)),
                ),
                render.Padding(pad = (2, 4, 0, 0), child = render.Text("Pick your", font = "tom-thumb", color = GOLD)),
                render.Padding(pad = (2, 2, 0, 0), child = render.Text("team in settings", font = "tom-thumb", color = GRAY)),
            ],
        ),
    )

def unknown_team_root(raw_team):
    label = (raw_team or "?")[:14]
    return render.Root(
        child = render.Column(
            children = [
                render.Box(
                    width = 64,
                    height = 9,
                    color = DARK_HEADER_FALLBACK,
                    child = render.Padding(pad = (2, 1, 0, 0), child = render.Text("TEAM NOT FOUND", font = "tom-thumb", color = GOLD)),
                ),
                render.Padding(pad = (2, 4, 0, 0), child = render.Text(label, font = "tom-thumb", color = WHITE)),
                render.Padding(pad = (2, 2, 0, 0), child = render.Text("Check team name", font = "tom-thumb", color = GRAY)),
            ],
        ),
    )

def normalize_hex(hex_color, fallback = DEFAULT_ACCENT):
    h = (hex_color or "").strip().lstrip("#")
    if len(h) == 3:
        h = h[0] + h[0] + h[1] + h[1] + h[2] + h[2]
    if len(h) != 6:
        return fallback
    for i in range(6):
        if h[i] not in HEX_CHARS:
            return fallback
    return "#" + h.upper()

def luminance(hex_color):
    h = normalize_hex(hex_color, DEFAULT_ACCENT).lstrip("#")
    r = int(h[0:2], 16)
    g = int(h[2:4], 16)
    b = int(h[4:6], 16)
    return (0.299 * r + 0.587 * g + 0.114 * b) / 255.0

# Minimum WCAG contrast of header text against the black canvas. 4.5:1 is WCAG AA
# for normal text; kept generous because LED bleed softens thin pixel strokes.
HEADER_TEXT_MIN_CONTRAST = 4.5

def _srgb_lin(c):
    c = c / 255.0
    if c <= 0.03928:
        return c / 12.92
    return math.pow((c + 0.055) / 1.055, 2.4)

def wcag_luminance(rgb):
    return 0.2126 * _srgb_lin(rgb[0]) + 0.7152 * _srgb_lin(rgb[1]) + 0.0722 * _srgb_lin(rgb[2])

def contrast_on_black(rgb):
    return (wcag_luminance(rgb) + 0.05) / 0.05

def hex_to_rgb(h):
    h = h.lstrip("#")
    return (int(h[0:2], 16), int(h[2:4], 16), int(h[4:6], 16))

HEX_DIGITS = "0123456789ABCDEF"

def _byte_hex(v):
    v = max(0, min(255, int(v)))
    return HEX_DIGITS[v // 16] + HEX_DIGITS[v % 16]

def rgb_to_hex(rgb):
    return "#" + _byte_hex(rgb[0]) + _byte_hex(rgb[1]) + _byte_hex(rgb[2])

def _rgb_to_hsl(rgb):
    r = rgb[0] / 255.0
    g = rgb[1] / 255.0
    b = rgb[2] / 255.0
    mx = max(r, g, b)
    mn = min(r, g, b)
    l = (mx + mn) / 2.0
    if mx == mn:
        return 0.0, 0.0, l
    d = mx - mn
    s = d / (2.0 - mx - mn) if l > 0.5 else d / (mx + mn)
    if mx == r:
        h = (g - b) / d + (6.0 if g < b else 0.0)
    elif mx == g:
        h = (b - r) / d + 2.0
    else:
        h = (r - g) / d + 4.0
    return h / 6.0, s, l

def _hue2rgb(p, q, t):
    if t < 0:
        t += 1.0
    if t > 1:
        t -= 1.0
    if t < 1.0 / 6.0:
        return p + (q - p) * 6.0 * t
    if t < 1.0 / 2.0:
        return q
    if t < 2.0 / 3.0:
        return p + (q - p) * (2.0 / 3.0 - t) * 6.0
    return p

def _hsl_to_rgb(h, s, l):
    if s == 0:
        v = int(l * 255.0 + 0.5)
        return (v, v, v)
    q = l * (1.0 + s) if l < 0.5 else l + s - l * s
    p = 2.0 * l - q
    return (
        int(_hue2rgb(p, q, h + 1.0 / 3.0) * 255.0 + 0.5),
        int(_hue2rgb(p, q, h) * 255.0 + 0.5),
        int(_hue2rgb(p, q, h - 1.0 / 3.0) * 255.0 + 0.5),
    )

def readable_on_black(hex_color, target = HEADER_TEXT_MIN_CONTRAST):
    """Brighten a color (raise HSL lightness, keep hue + saturation) until it reaches
    the target WCAG contrast against black. Colors already bright enough are unchanged."""
    rgb = hex_to_rgb(normalize_hex(hex_color, DEFAULT_ACCENT))
    if contrast_on_black(rgb) >= target:
        return rgb_to_hex(rgb)
    h, s, l = _rgb_to_hsl(rgb)
    for i in range(1, 101):
        l2 = l + (1.0 - l) * i / 100.0
        cand = _hsl_to_rgb(h, s, l2)
        if contrast_on_black(cand) >= target:
            return rgb_to_hex(cand)
    return "#FFFFFF"

def header_text_color(accent):
    """Header text color: team color, guarded against near-black, then brightened if needed."""
    return readable_on_black(guard_header_color(accent))

def guard_header_color(hex_color):
    """Prevent near-black team colors from blending into the black Tidbyt canvas."""
    c = normalize_hex(hex_color, DEFAULT_ACCENT)
    if luminance(c) < 0.09:
        return DARK_HEADER_FALLBACK
    return c

def at(x, y, child):
    return render.Padding(pad = (x, y, 0, 0), child = child)

def label_row(y, left, right, color_l, color_r, font = "tb-8", poss = False):
    left_children = [render.Text(left, font = font, color = color_l)]
    if poss:
        left_children.append(render.Padding(pad = (2, 2, 0, 0), child = render.Box(width = 2, height = 2, color = GOLD)))
    return at(0, y, render.Box(
        width = 64,
        height = 8,
        child = render.Row(
            expanded = True,
            main_align = "space_between",
            children = [
                render.Padding(pad = (1, 0, 0, 0), child = render.Row(children = left_children)),
                render.Padding(pad = (0, 0, 1, 0), child = render.Text(right, font = font, color = color_r)),
            ],
        ),
    ))

def tag_font(tag):
    # tom-thumb's W looks like an H, so tags containing W use CG-pixel-4x5-mono:
    # same 5 px glyph height as tom-thumb (Dina_r400-6 is taller and wider).
    if "W" in tag:
        return "CG-pixel-4x5-mono"
    return "tom-thumb"

def icon_for(sport, on_light = False):
    name = SPORTS[sport]["icon"]
    if on_light:
        data = {
            "FOOTBALL": FOOTBALL_LIGHT_ICON,
            "BASKETBALL": BASKETBALL_LIGHT_ICON,
            "BASEBALL": BASEBALL_LIGHT_ICON,
            "SOFTBALL": SOFTBALL_LIGHT_ICON,
        }[name]
    else:
        data = {
            "FOOTBALL": FOOTBALL_ICON,
            "BASKETBALL": BASKETBALL_ICON,
            "BASEBALL": BASEBALL_ICON,
            "SOFTBALL": SOFTBALL_ICON,
        }[name]
    return render.Image(src = base64.decode(data), width = 8, height = 8)

def display_start_time(g, tz):
    """Use Eastern date for ESPN/NCAA TBD midnight timestamps so western zones keep the true date."""
    if not g["time_ok"] and g["state"] in ("pre", "ppd", "delay"):
        return time.from_timestamp(g["start"]).in_location(EASTERN_TZ)
    return time.from_timestamp(g["start"]).in_location(tz)

def day_tag(g, tz, now):
    start = display_start_time(g, tz)
    today = now.in_location(tz)
    if start.format("2006-01-02") == today.format("2006-01-02"):
        return "TODAY"
    tomorrow = day_offset(today, 1, tz)
    if start.format("2006-01-02") == tomorrow.format("2006-01-02"):
        return "TMRW"
    return start.format("Mon").upper()

def team_tag(side, text_default):
    if side["rank"] != "":
        return "#" + side["rank"] + " " + side["abbr"]
    return side["abbr"] if side["abbr"] != "" else text_default

def head_left(g):
    # The ball icon already shows the sport, so the header names the team instead of
    # repeating FB/MBB/BSB. That frees header room and side margins.
    return team_tag(g["us"], "TEAM")

# Header geometry (64 px wide): 1 px black margin, 62 px team-color bar (x=1..62),
# 8 px ball icon at x=2..9, left text at x=11, right tag ending at x=61.
HEADER_LEFT_X = 11
HEADER_RIGHT_EDGE = 62  # right tag ink ends at x=61
HEADER_MIN_GAP = 2

# Upcoming body rows (widget y). tb-8 ink starts 1 px below the widget y.
UP_OPP_Y = 12
UP_BOTTOM_Y = 23

def tag_width(tag):
    # Header tags with W use CG-pixel-4x5-mono (5 px advance), others tom-thumb (4 px).
    return len(tag) * (5 if "W" in tag else 4)

def header_fits(left, tag):
    avail = HEADER_RIGHT_EDGE - tag_width(tag) - HEADER_LEFT_X - HEADER_MIN_GAP
    return len(left) * 4 <= avail

def fit_header(left, tag):
    """Keep >= 2 px between left text (x=11) and the right tag (ink ends x=61).

    Fallbacks in order: shorten TMRW -> TMW, drop a leading "#rank " from the left
    text (the rank is still on the score rows for live/final), drop spaces, clip.
    """
    if header_fits(left, tag):
        return left, tag
    if tag == "TMRW":
        tag = "TMW"
        if header_fits(left, tag):
            return left, tag
    if left.startswith("#") and " " in left:
        no_rank = left.split(" ", 1)[1]
        if header_fits(no_rank, tag):
            return no_rank, tag
        left = no_rank
    avail = HEADER_RIGHT_EDGE - tag_width(tag) - HEADER_LEFT_X - HEADER_MIN_GAP
    max_chars = avail // 4
    if max_chars < 1:
        max_chars = 1
    compact = left.replace(" ", "")
    if len(compact) <= max_chars:
        return compact, tag
    return left[:max_chars].strip(), tag

def date_widget(dt, color, short_only = False):
    """Render date cleanly, using CG-pixel-4x5-mono for 'WED' so W never looks like H."""
    if short_only:
        return render.Text(dt.format("1/2"), font = "tom-thumb", color = color)
    dow = dt.format("Mon")
    md = dt.format("1/2")
    if dow == "Wed":
        return render.Row(
            cross_align = "end",
            children = [
                render.Padding(pad = (0, 0, 0, 1), child = render.Text("WED", font = "CG-pixel-4x5-mono", color = color)),
                render.Padding(pad = (2, 0, 0, 0), child = render.Text(md, font = "tom-thumb", color = color)),
            ],
        )
    return render.Text(dow + " " + md, font = "tom-thumb", color = color)

def date_pixel_width(dt, short_only = False):
    md = dt.format("1/2")
    if short_only:
        return len(md) * 4
    dow = dt.format("Mon")
    if dow == "Wed":
        return 15 + 2 + len(md) * 4
    return (len(dow) + 1 + len(md)) * 4

def bases_widget(bases):
    """Tiny 9x6 diamond showing 1B/2B/3B runners (gold=occupied, dim=empty)."""
    c1 = GOLD if bases[0] else DIM_GRAY
    c2 = GOLD if bases[1] else DIM_GRAY
    c3 = GOLD if bases[2] else DIM_GRAY
    return render.Stack(children = [
        render.Box(width = 9, height = 6),
        at(3, 0, render.Box(width = 2, height = 2, color = c2)),  # 2B (top)
        at(0, 3, render.Box(width = 2, height = 2, color = c3)),  # 3B (left)
        at(6, 3, render.Box(width = 2, height = 2, color = c1)),  # 1B (right)
    ])

# tb-8 glyph advances (proportional). Unknown glyphs are assumed 6 px (widest).
TB8_ADV = {
    "I": 4,
    "J": 4,
    "T": 4,
    "c": 4,
    "i": 4,
    "j": 4,
    "l": 4,
    "s": 4,
    "v": 4,
    "-": 4,
    "+": 4,
    " ": 3,
    ":": 2,
    ".": 2,
    "'": 2,
    "M": 6,
    "V": 6,
    "W": 6,
    "Y": 6,
    "m": 6,
    "w": 6,
    "@": 6,
}

def text_px(s, font):
    """Pixel advance width of s in font (tb-8 proportional, others monospace)."""
    if font == "tb-8":
        w = 0
        for ch in s.elems():
            w += TB8_ADV.get(ch, 5)
        return w
    if font == "CG-pixel-4x5-mono":
        return len(s) * 5
    if font == "Dina_r400-6":
        return len(s) * 6
    return len(s) * 4

# Body rows keep 1 px black side margins: content spans x=1..62.
BODY_W = 62
ROW_MIN_GAP = 2

def fits_row(left_w, right_w):
    if right_w == 0:
        return left_w <= BODY_W
    return left_w + ROW_MIN_GAP + right_w <= BODY_W

def lr_row(y, left, right = None, h = 8, align = "start"):
    kids = [render.Padding(pad = (1, 0, 0, 0), child = left)]
    if right != None:
        kids.append(render.Padding(pad = (0, 0, 1, 0), child = right))
    return at(0, y, render.Box(
        width = 64,
        height = h,
        child = render.Row(
            expanded = True,
            main_align = "space_between",
            cross_align = align,
            children = kids,
        ),
    ))

def dow_upper(dt):
    return dt.format("Mon").upper()

def small_date_widget(dt, color, short_only = False):
    """5 px tall uppercase date 'TUE 12/8' (CG-pixel-4x5-mono for WED so W is clear)."""
    md = dt.format("1/2")
    if short_only:
        return render.Text(md, font = "tom-thumb", color = color)
    dow = dow_upper(dt)
    f = "CG-pixel-4x5-mono" if "W" in dow else "tom-thumb"
    return render.Text(dow + " " + md, font = f, color = color)

def small_date_width(dt, short_only = False):
    md = dt.format("1/2")
    if short_only:
        return len(md) * 4
    dow = dow_upper(dt)
    if "W" in dow:
        return len(dow) * 5 + 4 + len(md) * 4
    return (len(dow) + 1 + len(md)) * 4

def compact_ampm(t):
    """'8:00 PM' -> '8:00P' (fits more on one line)."""
    if t.endswith(" AM"):
        return t[:-3] + "A"
    if t.endswith(" PM"):
        return t[:-3] + "P"
    return t

def upcoming_footer(start, tv):
    tv_w = len(tv) * 4 if tv != "" else 0
    full_w = date_pixel_width(start, False)
    short_only = tv != "" and (full_w + tv_w + 2 > 62)
    left_w = date_widget(start, GRAY, short_only)
    children = [render.Padding(pad = (1, 0, 0, 0), child = left_w)]
    if tv != "":
        children.append(render.Padding(pad = (0, 0, 1, 0), child = render.Text(tv, font = "tom-thumb", color = GRAY)))
    return at(0, 26, render.Box(
        width = 64,
        height = 6,
        child = render.Row(
            expanded = True,
            main_align = "space_between",
            cross_align = "end",
            children = children,
        ),
    ))

def final_footer(g, start, hide_score):
    if hide_score:
        left_child = render.Text("FINAL", font = "tom-thumb", color = GRAY)
        col = GRAY
        left_w = 20
    elif g["won"] == True:
        # CG-pixel-4x5-mono matches tom-thumb's 5px glyph height while keeping W clearly readable.
        left_child = render.Padding(pad = (0, 0, 0, 1), child = render.Text("WIN", font = "CG-pixel-4x5-mono", color = GREEN))
        col = GREEN
        left_w = 15
    elif g["won"] == False:
        txt = "LOSS"
        left_child = render.Text(txt, font = "tom-thumb", color = RED)
        col = RED
        left_w = 16
    else:
        left_child = render.Text("FINAL", font = "tom-thumb", color = GRAY)
        col = GRAY
        left_w = 20

    fin_tag = "" if hide_score else g.get("fin_tag", "")
    if fin_tag != "" and g["won"] != None:
        tag_str = "/" + fin_tag
        if left_w + len(tag_str) * 4 + date_pixel_width(start, True) + 2 <= 62:
            left_child = render.Row(
                cross_align = "end",
                children = [
                    left_child,
                    render.Text(tag_str, font = "tom-thumb", color = col),
                ],
            )
            left_w += len(tag_str) * 4

    short_only = left_w + date_pixel_width(start, False) + 2 > 62
    return at(0, 26, render.Box(
        width = 64,
        height = 6,
        child = render.Row(
            expanded = True,
            main_align = "space_between",
            cross_align = "end",
            children = [
                render.Padding(pad = (1, 0, 0, 0), child = left_child),
                render.Padding(pad = (0, 0, 1, 0), child = date_widget(start, col, short_only)),
            ],
        ),
    ))

def _compact_inning(clock):
    s = clock
    for suf in ["st", "nd", "rd", "th", "ST", "ND", "RD", "TH"]:
        if s.endswith(suf) and len(s) > len(suf) and s[len(s) - len(suf) - 1].isdigit():
            return s[:-len(suf)]
    return s

def live_footer(g):
    clock = g["live"] if g["live"] != "" else ("SUSP" if g["state"] == "susp" else "LIVE")
    detail = g.get("detail") or ""
    bases = g.get("bases") or [False, False, False]
    is_diamond = g["sport"] == "baseball" or g["sport"] == "softball"
    has_bases = is_diamond and (bases[0] or bases[1] or bases[2] or detail != "")

    right_children = []
    if detail != "":
        right_children.append(render.Text(detail, font = "tom-thumb", color = WHITE))
    if has_bases:
        right_children.append(render.Padding(pad = (2 if detail != "" else 0, 0, 0, 0), child = bases_widget(bases)))

    right_w = (len(detail) * 4 if detail != "" else 0) + (11 if has_bases else 0)
    max_clock_chars = (62 - right_w - 2) // 4
    if max_clock_chars < 4:
        max_clock_chars = 4
    if len(clock) > max_clock_chars and is_diamond:
        clock = _compact_inning(clock)
    if len(clock) > max_clock_chars:
        clock = clock[:max_clock_chars].strip()

    row_children = [render.Padding(pad = (1, 0, 0, 0), child = render.Text(clock, font = "tom-thumb", color = GOLD))]
    if len(right_children) > 0:
        row_children.append(render.Padding(pad = (0, 0, 1, 0), child = render.Row(cross_align = "end", children = right_children)))

    return at(0, 26, render.Box(
        width = 64,
        height = 6,
        child = render.Row(
            expanded = True,
            main_align = "space_between",
            cross_align = "end",
            children = row_children,
        ),
    ))

def game_frame(g, accent, tz, now, spoiler = "off"):
    # Header: black background, text in the team color (dark-guarded, then brightened
    # until it reads clearly on black). No filled color bar, so LED bleed can't wash out text.
    head_fg = header_text_color(accent)
    state = g["state"]
    start = display_start_time(g, tz)

    if state == "in":
        tag = "LIVE"
    elif state == "susp":
        tag = "SUSP"
    elif state == "post":
        tag = "FINAL"
    elif state == "ppd":
        tag = "PPD"
    elif state == "delay":
        tag = "DLY"
    else:
        tag = day_tag(g, tz, now)

    left_txt, tag = fit_header(head_left(g), tag)
    tf = tag_font(tag)

    # 8 px header on black, 1 px side margins; 2 px black gap at y=8 and y=9 below it.
    header = render.Stack(children = [
        at(2, 0, icon_for(g["sport"])),
        at(HEADER_LEFT_X, 1, render.Text(left_txt, font = "tom-thumb", color = head_fg)),
        at(0, 0, render.Box(width = HEADER_RIGHT_EDGE, height = 8, child = render.Row(
            expanded = True,
            main_align = "end",
            cross_align = "center",
            children = [render.Text(tag, font = tf, color = head_fg)],
        ))),
    ])

    body = []
    if state == "pre" or state == "ppd" or state == "delay":
        opp_txt = team_tag(g["opp"], "OPP")
        if g["loc"] == "away":
            prefix = "@ "
            prefix_col = WHITE
        elif g["loc"] == "neutral":
            prefix = "v "
            prefix_col = GRAY
        else:
            prefix = "vs "
            prefix_col = WHITE
        opp_full = prefix + opp_txt
        opp_row = render.Row(children = [
            render.Text(prefix, font = "tb-8", color = prefix_col),
            render.Text(opp_txt, font = "tb-8", color = WHITE),
        ])
        opp_w = text_px(opp_full, "tb-8")

        if state == "ppd":
            when = "POSTPONED"
        elif state == "delay":
            when = "DELAYED"
        elif g["time_ok"]:
            when = start.format("3:04 PM")
        else:
            when = "TIME TBD"
        tv = g["tv"]
        tv_w8 = text_px(tv, "tb-8")
        tv_w5 = len(tv) * 4

        # Preferred roomy layout (3 rows): opponent row carries the small date on its
        # right, bottom row has the big time on the left and the network on the right.
        date_on_opp = fits_row(opp_w, small_date_width(start, False))
        if not date_on_opp and fits_row(opp_w, small_date_width(start, True)):
            date_on_opp = "short"

        if date_on_opp:
            date_child = render.Padding(pad = (0, 1, 0, 0), child = small_date_widget(start, GRAY, date_on_opp == "short"))
            body.append(lr_row(UP_OPP_Y, opp_row, date_child))
            if fits_row(text_px(when, "tb-8"), tv_w8):
                body.append(lr_row(UP_BOTTOM_Y, render.Text(when, font = "tb-8", color = GOLD), render.Text(tv, font = "tb-8", color = GRAY) if tv != "" else None))
            else:
                body.append(lr_row(UP_BOTTOM_Y + 1, render.Text(when, font = "tom-thumb", color = GOLD), render.Text(tv, font = "tom-thumb", color = GRAY) if tv != "" else None, h = 6))
        else:
            # Crowded opponent: keep the date with the time on the bottom line (5 px font).
            body.append(lr_row(UP_OPP_Y, opp_row))
            cands = []
            if state == "pre" and g["time_ok"]:
                c = compact_ampm(when)
                cands = [dow_upper(start) + " " + start.format("1/2") + " " + c, start.format("1/2") + " " + c, c]
            else:
                cands = [dow_upper(start) + " " + start.format("1/2") + " " + when, start.format("1/2") + " " + when, when]
            left = cands[-1]
            for c in cands:
                if fits_row(len(c) * 4, tv_w5):
                    left = c
                    break
            lf = "CG-pixel-4x5-mono" if "W" in left and fits_row(len(left) * 5, tv_w5) else "tom-thumb"
            body.append(lr_row(UP_BOTTOM_Y + 1, render.Text(left, font = lf, color = GOLD), render.Text(tv, font = "tom-thumb", color = GRAY) if tv != "" else None, h = 6))
    else:
        hide_score = (spoiler == "all") or (spoiler == "finals" and state == "post")
        if hide_score:
            us_col = WHITE
            op_col = WHITE
            us_sc = "-"
            op_sc = "-"
            us_poss = False
            op_poss = False
        else:
            us_n = to_int(g["us"]["score"], 0)
            op_n = to_int(g["opp"]["score"], 0)
            us_col = GOLD if ((state == "in" or state == "susp") and us_n > op_n) or g["won"] == True else WHITE
            op_col = GOLD if ((state == "in" or state == "susp") and op_n > us_n) or g["won"] == False else WHITE
            us_sc = g["us"]["score"] or "-"
            op_sc = g["opp"]["score"] or "-"
            us_poss = g.get("poss") == "us"
            op_poss = g.get("poss") == "opp"

        # y=10 leaves a clean 1 px black gap below the height=9 header to prevent LED bleed.
        body.append(label_row(10, team_tag(g["us"], "TEAM"), us_sc, us_col, us_col, poss = us_poss))
        body.append(label_row(18, team_tag(g["opp"], "OPP"), op_sc, op_col, op_col, poss = op_poss))
        if state == "in" or state == "susp":
            body.append(live_footer(g))
        else:
            body.append(final_footer(g, start, hide_score))

    return render.Stack(children = [header] + body)

# ---------------------------------------------------------------- data

FOOTBALL_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAVElEQVR42nWOQREAMQgDl85ZQREqqggVVVQx3CsdHm2e2QRiPFRVBWA3M8MBmGszOsxwMpy59imNDgV0AWAICig018bM7LzobUGAT4HeFjzjtP6mH+loNQ6fsz/NAAAAAElFTkSuQmCC"
BASKETBALL_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAYElEQVR42oWPIQ6AMBRD2wWHxU9wmN0Fu3PMcpcdBjGPRRcx/rJkBJ59v78p8SBJ6CBJAJiaTB5hP5G3pQVI0pkcSL4eSVJYZ7yRj6tW2Nu+wnD4wZEkYhlNLKBN+Zp5A2TlKu38yx73AAAAAElFTkSuQmCC"
BASEBALL_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAASElEQVR42oWPQQoAMQwCNa+p///L5jn20pR0KXROgTCixMK20SBJAIj+TAkpHUL8TWXiSPXiG8O3O/DCjW7uhGpbVMlawtfMCSoMV5AC/w2gAAAAAElFTkSuQmCC"
SOFTBALL_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAYElEQVR42oWPoRGAMBAE9zL0gMOni7jUHEcX8TiqOATkJxhYuz93f+LBtpmQJIBlyH5WKMdt9w3blqQUcrBvAPSzYtspRDlCRhKQ+CG9oqcf4kCS8tp4VQF5bWhM+Zp5AfVoKhS0Np24AAAAAElFTkSuQmCC"
FOOTBALL_LIGHT_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAW0lEQVR42nWOIRaAMAxD//ZQCBSq59m5JnaunmcKhcCCSl/FiMxP2hR+dB77C1BW5mgGQPdJzXA0YzSj+4xSzVBAFwCqoIBC3SfX/ZR4kduCAJsCuS0Y47R+pQ85GSmb3d38tgAAAABJRU5ErkJggg=="
BASKETBALL_LIGHT_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAc0lEQVR42oWPsQnDMBBF34lwGBeuNIKG8ECpNJCqDOQhNIIqFcKokFPEMiYxzqs+vP/hTtix07hxIuUiAKbL6BWrjeiV6PUYmC6/6SWx07hZbVyRquEBsDwHAObXemQAF+rnhjtMykVcqD/ChUrKReTfm290Cyd1fyCWkQAAAABJRU5ErkJggg=="
BASEBALL_LIGHT_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAWElEQVR42oWPIQ4AIRADu0hIwIBb/v8V7i8oxNpiDsKdYWw7aSp4ydETB32Y4AxJsqmyqZIkt7DCVTjJ0fNj/4s5ejrcuE24PkxKClt4agUAlBTQh4ncbk4ub2QkAR0vmQAAAABJRU5ErkJggg=="
SOFTBALL_LIGHT_ICON = "iVBORw0KGgoAAAANSUhEUgAAAAgAAAAICAYAAADED76LAAAAd0lEQVR42oWPIRKFIBRFDy8SSIQfGFdgZA1m1+sKDEQX4JgMBIdAfZYPQ/PU+8698wx/vLPKQC7VMIbns+oegu4h6Pms2gTxzmq6ln78OyIA6Vrwzqq04J5TD+85dUH4QMbqZrYmAMmlmjhtjFMAcdrIpRrz9eYLyp4un4GTRmAAAAAASUVORK5CYII="

# Compact Division I school table generated by tools/gen_teams.py from ESPN's team lists.
# Format: location|nick|abbr|color|mbb_id|fb_id(=)|wbb_id(=)|bsb_id|sb_id[|ncaa_seo]
TEAMS = """
Abilene Christian|Wildcats|ACU|592D82|2000|=|=|315|669
Air Force|Falcons|AF|003594|2005|=|=|155|567
Akron|Zips|AKR|041E42|2006|=|=|316|670
Alabama|Crimson Tide|ALA|9E1B32|333|=|=|148|560
Alabama A&M|Bulldogs|AAMU|790000|2010|=|=|317|671
Alabama State|Hornets|ALST|E9A900|2011|=|=|318|672
Alcorn State|Braves|ALCN|4B0058|2016|=|=|260|623|alcorn
American University|Eagles|AMER|C41130|44||=|319|673|american
App State|Mountaineers|APP|FFCD00|2026|=|=|271|634|appalachian-st
Arizona|Wildcats|ARIZ|CC0033|12|=|=|60|472
Arizona State|Sun Devils|ASU|FFC627|9|=|=|59|471
Arkansas|Razorbacks|ARK|A32136|8|=|=|58|470
Arkansas State|Red Wolves|ARST|CC092F|2032|=|=|320|674
Arkansas-Pine Bluff|Golden Lions|UAPB|E0AA0F|2029|=|=|321|675|ark-pine-bluff
Army|Black Knights|ARMY|D3BC8D|349|=|=|151|563
Auburn|Tigers|AUB|002B5C|2|=|=|55|467
Austin Peay|Governors|APSU|8E0B0B|2046|=|=|156|568
Ball State|Cardinals|BALL|BA0C2F|2050|=|=|157|569
Baylor|Bears|BAY|154734|239|=|=|121|533
Bellarmine|Knights|BELL|334155|91||=|1143|1150
Belmont|Bruins|BEL|182142|2057||=|262|625
Bethune-Cookman|Wildcats|BCU|7B1831|2065|=|=|158|570
Binghamton|Bearcats|BING|00614A|2066||=|292|646
Boise State|Broncos|BOIS|0033A0|68|=|=|1139|676
Boston College|Eagles|BC|8C2232|103|=|=|86|498
Boston University|Terriers|BU|CC0000|104||=|323|677|boston-u
Bowling Green|Falcons|BGSU|FD5000|189|=|=|106|518
Bradley|Braves|BRAD|B70002|71||=|324|678
Brown|Bears|BRWN|411E09|225|=|=|116|528
Bryant|Bulldogs|BRY|9F8343|2803|=|=|299|653
Bucknell|Bison|BUCK|00316E|2083|=|=|313|667
Buffalo|Bulls|BUF|005BBB|2084|=|=|325|679
Butler|Bulldogs|BTLR|0D1361|2086|=|=|326|680
BYU|Cougars|BYU|0047BA|252|=|=|127|539
Cal Poly|Mustangs|CP|1E4D2B|13|=|=|61|473
Cal State Bakersfield|Roadrunners|CSUB|003BAB|2934||=|327|681|bakersfield
Cal State Fullerton|Titans|CSUF|003767|2239||=|165|577
Cal State Northridge|Matadors|CSUN|B50000|2463||=|185|597
California|Golden Bears|CAL|041E42|25|=|=|65|477
California Baptist|Lancers|CBU|334155|2856||=|1105|1104
Campbell|Fighting Camels|CAM|334155|2097|=|=|293|647
Canisius|Golden Griffins|CAN|004A81|2099||=|298|652
Central Arkansas|Bears|CARK|A7A9AC|2110|=|=|306|660
Central Connecticut|Blue Devils|CCSU|1B49A2|2115|=|=|159|571|central-conn-st
Central Michigan|Chippewas|CMU|4C0027|2117|=|=|328|682
Charleston|Cougars|COFC|7A2531|232||=|118|530|col-of-charleston
Charleston Southern|Buccaneers|CHSO|2E3192|2127|=|=|329|683
Charlotte|49ers|CLT|005035|2429|=|=|180|592
Chattanooga|Mocs|UTC|00386B|236|=|=|330|684
Chicago State|Cougars|CHST|006700|2130|=|=||685
Cincinnati|Bearcats|CIN|E00122|2132|=|=|161|573
Clemson|Tigers|CLEM|F56600|228|=|=|117|529
Cleveland State|Vikings|CLE|006633|325||=|332|686
Coastal Carolina|Chanticleers|CCU|006F71|324|=|=|146|558
Colgate|Raiders|COLG|821019|2142|=|=|333|687
Colorado|Buffaloes|COLO|CFB87C|38|=|=|334|688
Colorado State|Rams|CSU|004C23|36|=|=|335|689
Columbia|Lions|COLU|7BA4DB|171|=|=|284|638
Coppin State|Eagles|COPP|2E3192|2154||=|162|574
Cornell|Big Red|COR|B31B1B|172|=|=|336|690
Creighton|Bluejays|CREI|005CA9|156||=|98|510
Dartmouth|Big Green|DART|005730|159|=|=|100|512
Davidson|Wildcats|DAV|E51837|2166|=|=|337|691
Dayton|Flyers|DAY|004B8D|2168|=|=|338|692
Delaware|Blue Hens|DEL|00539F|48|=|=|339|693
Delaware State|Hornets|DSU|009CDB|2169|=|=|340|694
Denver|Pioneers|DEN|98002E|2172||=|341|695
DePaul|Blue Demons|DEP|2D649C|305||=|342|696
Detroit Mercy|Titans|DETM|165B9E|2174||=|343|697
Drake|Bulldogs|DRKE|005596|2181|=|=|344|698
Drexel|Dragons|DREX|FFD65A|2182||=|345|699
Duke|Blue Devils|DUKE|00539B|150|=|=|93|505
Duquesne|Dukes|DUQ|002D62|2184|=|=|346|700
East Carolina|Pirates|ECU|582C83|151|=|=|94|506
East Tennessee State|Buccaneers|ETSU|002D61|2193|=|=|304|658|east-tenn-st
East Texas A&M|Lions|ETAM|334155|2837|=|=||1237|texas-am-commerce
Eastern Illinois|Panthers|EIU|BEBAB9|2197|=|=|347|701
Eastern Kentucky|Colonels|EKU|660819|2198|=|=|348|702
Eastern Michigan|Eagles|EMU|006938|2199|=|=|349|703
Eastern Washington|Eagles|EWU|A10022|331|=|=|350|704
Elon|Phoenix|ELON|B59A57|2210|=|=|303|657
Evansville|Purple Aces|EVAN|663399|339||=|149|561
Fairfield|Stags|FAIR|334155|2217||=|351|705
Fairleigh Dickinson|Knights|FDU|72293C|161||=|352|706
Florida|Gators|FLA|0021A5|57|=|=|75|487
Florida A&M|Rattlers|FAMU|F89728|50|=|=|353|707
Florida Atlantic|Owls|FAU|003366|2226|=|=|163|575
Florida Gulf Coast|Eagles|FGCU|00885A|526||=|291|645
Florida International|Panthers|FIU|091F3F|2229|=|=|164|576|fiu
Florida State|Seminoles|FSU|782F40|52|=|=|72|484
Fordham|Rams|FOR|830032|2230|=|=|354|708
Fresno State|Bulldogs|FRES|B1102B|278|=|=|137|549
Furman|Paladins|FUR|582C83|231|=|=|355|709
Gardner-Webb|Runnin' Bulldogs|GWEB|C12535|2241|=|=|356|710
George Mason|Patriots|GMU|016600|2244||=|166|578
George Washington|Revolutionaries|GW|002843|45||=|71|483
Georgetown|Hoyas|GTWN|001C58|46|=|=|357|711
Georgia|Bulldogs|UGA|BA0C2F|61|=|=|78|490
Georgia Southern|Eagles|GASO|041E42|290|=|=|138|550|ga-southern
Georgia State|Panthers|GAST|0039A6|2247|=|=|358|712
Georgia Tech|Yellow Jackets|GT|B3A369|59|=|=|77|489
Gonzaga|Bulldogs|GONZ|041E42|2250||=|287|641
Grambling|Tigers|GRAM|EE8601|2755|=|=|359|713
Grand Canyon|Lopes|GCU|522398|2253||=|360|714
Green Bay|Phoenix|GB|006633|2739||=|361|715
Hampton|Pirates|HAMP|0067AC|2261|=|=|362|716
Harvard|Crimson|HARV|990000|108|=|=|363|717
Hawai'i|Rainbow Warriors|HAW|005737|62|=|=|79|491|hawaii
High Point|Panthers|HPU|330072|2272||=|364|718
Hofstra|Pride|HOF|003594|2275||=|365|719
Holy Cross|Crusaders|HC|582C83|107|=|=|366|720
Houston|Cougars|HOU|C8102E|248|=|=|124|536
Houston Christian|Huskies|HCU|00539C|2277|=|=|367|721
Howard|Bison|HOW|003A63|47|=|=|368|722
Idaho|Vandals|IDHO|8C6E4A|70|=|=|369|723
Idaho State|Bengals|IDST|EF8C00|304|=|=|370|724
Illinois|Fighting Illini|ILL|FF5F05|356|=|=|153|565
Illinois State|Redbirds|ILST|CE1126|2287|=|=|288|642
Incarnate Word|Cardinals|UIW|334155|2916|=|=|371|725|uiw
Indiana|Hoosiers|IU|970310|84|=|=|294|648
Indiana State|Sycamores|INST|00669A|282|=|=|308|662
Iona|Gaels|IONA|6F2C3E|314||=|372|726
Iowa|Hawkeyes|IOWA|231F20|2294|=|=|167|579
Iowa State|Cyclones|ISU|AE192D|66|=|=|373|727
IU Indianapolis|Jaguars|IUIN|A81F30|85||=|375|729|iu-indy
Jackson State|Tigers|JKST|123297|2296|=|=|285|639
Jacksonville|Dolphins|JAX|00523E|294||=|139|551
Jacksonville State|Gamecocks|JXST|CC0000|55|=|=|73|485
James Madison|Dukes|JMU|450084|256|=|=|129|541
Kansas|Jayhawks|KU|0051BA|2305|=|=|168|580
Kansas City|Roos|KC|004B87|140||=|451|805|umkc
Kansas State|Wildcats|KSU|330A57|2306|=|=|264|627
Kennesaw State|Owls|KENN|FDBB30|338|=|=|307|661
Kent State|Golden Flashes|KENT|002664|2309|=|=|169|581
Kentucky|Wildcats|UK|0033A0|96|=|=|82|494
La Salle|Explorers|LAS|003356|2325||=|376|730
Lafayette|Leopards|LAF|790000|322|=|=|145|557
Lamar|Cardinals|LAM|334155|2320|=|=|170|582
Le Moyne|Dolphins|LEM|334155|2330||=|171|583
Lehigh|Mountain Hawks|LEH|6C2B2A|2329|=|=|377|731
Liberty|Flames|LIB|0A254E|2335|=|=|172|584
Lindenwood|Lions|LIN|334155|2815|=|=|926|1240
Lipscomb|Bisons|LIP|20366C|288||=|378|732
Little Rock|Trojans|LR|AD0000|2031||=|261|624|ualr
Long Beach State|Beach|LBSU|334155|299||=|141|553
Long Island University|Sharks|LIU|50C9F7|112358|2341|=|379|733
Longwood|Lancers|LONG|003273|2344||=|380|734
Louisiana|Ragin' Cajuns|UL|CE181E|309|=|=|144|556
Louisiana Tech|Bulldogs|LT|003087|2348|=|=|173|585
Louisville|Cardinals|LOU|C9001F|97|=|=|83|495
Loyola Chicago|Ramblers|LUC|9D1244|2350||=|381|735
Loyola Maryland|Greyhounds|L-MD|76A7A0|2352||=|382|736
Loyola Marymount|Lions|LMU|880029|2351||=|174|586
LSU|Tigers|LSU|461D76|99|=|=|85|497
LSU New Orleans|Privateers|NOLA|461D7C|2443||=|184|
Maine|Black Bears|ME|127DBE|311|=|=|259|622
Manhattan|Jaspers|MAN|4F8537|2363||=|265|628
Marist|Red Foxes|MRST|E53730|2368|=|=|175|587
Marquette|Golden Eagles|MARQ|003366|269||=|383|737
Marshall|Thundering Herd|MRSH|00B140|276|=|=|384|738
Maryland|Terrapins|MD|CE1126|120|=|=|87|499
Maryland Eastern Shore|Hawks|UMES|5C2301|2379||=|385|739
Massachusetts|Minutemen|MASS|881C1C|113|=|=|386|740
McNeese|Cowboys|MCN|00529C|2377|=|=|387|741
Memphis|Tigers|MEM|004991|235|=|=|119|531
Mercer|Bears|MER|FF7F29|2382|=|=|295|649
Mercyhurst|Lakers|MERC|334155|2385|=|=|129698|129697
Merrimack|Warriors|MRMK|2F4F93|2771|=|=|1148|1141
Miami|Hurricanes|MIA|F47423|2390|=|=|176|588|miami-fl
Miami (OH)|RedHawks|M-OH|C41230|193|=|=|107|519
Michigan|Wolverines|MICH|00274C|130|=|=|89|501
Michigan State|Spartans|MSU|173F35|127|=|=|88|500
Middle Tennessee|Blue Raiders|MTSU|036EB7|2393|=|=|177|589|middle-tenn
Milwaukee|Panthers|MILW|FFC20E|270||=|135|547
Minnesota|Golden Gophers|MINN|5E0A2F|135|=|=|90|502
Mississippi State|Bulldogs|MSST|5D1725|344|=|=|150|562
Mississippi Valley State|Delta Devils|MVSU|005328|2400|=|=|388|742|mississippi-val
Missouri|Tigers|MIZ|F1B82D|142|=|=|91|503
Missouri State|Bears|MOST|5E0009|2623|=|=|197|609
Monmouth|Hawks|MONM|334155|2405|=|=|178|590
Montana|Grizzlies|MONT|751D4A|149|=|=|389|743
Montana State|Bobcats|MTST|00205C|147|=|=|390|744
Morehead State|Eagles|MORE|094FA3|2413|=|=|391|745
Morgan State|Bears|MORG|014786|2415|=|=|392|746
Mount St. Mary's|Mountaineers|MSM|005596|116||=|393|747|mt-st-marys
Murray State|Racers|MUR|002148|93|=|=|394|748
Navy|Midshipmen|NAVY|00225B|2426|=|=|179|591
NC State|Wolfpack|NCSU|CC0000|152|=|=|95|507|north-carolina-st
Nebraska|Cornhuskers|NEB|E31937|158|=|=|99|511
Nevada|Wolf Pack|NEV|041E42|2440|=|=|183|595
New Hampshire|Wildcats|UNH|004990|160|=|=|397|751
New Haven|Chargers|NHVN|041E42|2441|=|=|129706|129708
New Mexico|Lobos|UNM|BA0C2F|167|=|=|104|516
New Mexico State|Aggies|NMSU|7E141B|166|=|=|103|515
Niagara|Purple Eagles|NIA|69207E|315||=|398|752
Nicholls|Colonels|NICH|C41230|2447|=|=|399|753|nicholls-st
NJIT|Highlanders|NJIT|EE3024|2885||=|395|749
Norfolk State|Spartans|NORF|0C8968|2450|=|=|400|754
North Alabama|Lions|UNA|663399|2453|=|=|1103|1106
North Carolina|Tar Heels|UNC|7BAFD4|153|=|=|96|508
North Carolina A&T|Aggies|NCAT|004684|2448|=|=|401|755|nc-at
North Carolina Central|Eagles|NCCU|880023|2428|=|=|402|756|nc-central
North Dakota|Fighting Hawks|UND|00A26B|155|=|=|403|757
North Dakota State|Bison|NDSU|01402A|2449|=|=|310|664
North Florida|Ospreys|UNF|004B8D|2454||=|296|650
North Texas|Mean Green|UNT|068F33|249|=|=|404|758
Northeastern|Huskies|NE|CC0001|111||=|405|759
Northern Arizona|Lumberjacks|NAU|003976|2464|=|=|406|760
Northern Colorado|Bears|UNCO|13558D|2458|=|=|407|761
Northern Illinois|Huskies|NIU|C8102E|2459|=|=|408|762
Northern Iowa|Panthers|UNI|473282|2460|=|=|409|763|uni
Northern Kentucky|Norse|NKU|FFC82E|94||=|410|764
Northwestern|Wildcats|NU|492F92|77|=|=|411|765
Northwestern State|Demons|NWST|492F91|2466|=|=|186|598
Notre Dame|Fighting Irish|ND|062340|87|=|=|81|493
Oakland|Golden Grizzlies|OAK|BC955C|2473||=|412|766
Ohio|Bobcats|OHIO|154734|195|=|=|109|521
Ohio State|Buckeyes|OSU|BA0C2F|194|=|=|108|520
Oklahoma|Sooners|OU|990000|201|=|=|112|524
Oklahoma State|Cowboys|OKST|FE5C00|197|=|=|110|522
Old Dominion|Monarchs|ODU|003768|295|=|=|140|552
Ole Miss|Rebels|MISS|13294B|145|=|=|92|504
Omaha|Mavericks|OMA|E3193E|2437||=|396|750|neb-omaha
Oral Roberts|Golden Eagles|ORU|002462|198||=|111|523
Oregon|Ducks|ORE|00934B|2483|=|=|273|636
Oregon State|Beavers|ORST|DC4405|204|=|=|113|525
Pacific|Tigers|PAC|F47820|279||=|413|767
Penn State|Nittany Lions|PSU|334155|213|=|=|414|768
Pennsylvania|Quakers|PENN|082A74|219|=|=|415|769
Pepperdine|Waves|PEPP|003A72|2492||=|187|599
Pittsburgh|Panthers|PITT|003594|221|=|=|115|527
Portland|Pilots|PORT|330072|2501||=|416|770
Portland State|Vikings|PRST|00311E|2502|=|=|417|771
Prairie View A&M|Panthers|PV|582C83|2504|=|=|188|600|prairie-view
Presbyterian|Blue Hose|PRES|194896|2506|=|=|418|772
Princeton|Tigers|PRIN|FF6000|163|=|=|101|513
Providence|Friars|PROV|A3A19E|2507||=|419|773
Purdue|Boilermakers|PUR|CEB888|2509|=|=|189|601
Purdue Fort Wayne|Mastodons|PFW|CFB991|2870||=|374|728|fort-wayne
Queens University|Royals|QUC|192C66|2511||=|1238|1254|queens-nc
Quinnipiac|Bobcats|QUIN|334155|2514||=|420|774
Radford|Highlanders|RAD|BC1515|2515||=|421|775
Rhode Island|Rams|URI|091F3F|227|=|=|422|776
Rice|Owls|RICE|00205B|242|=|=|122|534
Richmond|Spiders|RICH|9E0712|257|=|=|130|542
Rider|Broncs|RID|A80532|2520||=|423|777
Robert Morris|Colonials|RMU|00214D|2523|=|=|424|778
Rutgers|Scarlet Knights|RUTG|CE0E2D|164|=|=|102|514
Sacramento State|Hornets|SAC|00573C|16|=|=|314|668
Sacred Heart|Pioneers|SHU|A40012|2529|=|=|266|629
Saint Joseph's|Hawks|JOES|9E1B32|2603||=|425|779
Saint Louis|Billikens|SLU|00539C|139||=|300|654
Saint Mary's|Gaels|SMC|D80024|2608||=|426|780|st-marys-ca
Saint Peter's|Peacocks|SPU|004CC2|2612||=|437|791
Sam Houston|Bearkats|SHSU|F56423|2534|=|=|190|602|sam-houston-st
Samford|Bulldogs|SAM|005485|2535|=|=|274|637
San Diego|Toreros|USD|2F99D4|301|=|=|143|555
San Diego State|Aztecs|SDSU|A6192E|21|=|=|62|474
San Francisco|Dons|SF|005A36|2539||=|267|630
San José State|Spartans|SJSU|0038A8|23|=|=|63|475|san-jose-st
Santa Clara|Broncos|SCU|690B0B|2541||=|427|781
SE Louisiana|Lions|SELA|215732|2545|=|=|309|663|southeastern-la
Seattle U|Redhawks|SEA|BF2E1A|2547||=|428|782|seattle
Seton Hall|Pirates|HALL|0857B1|2550||=|268|631
Siena|Saints|SIE|037961|2561||=|311|665
SIU Edwardsville|Cougars|SIUE|EB1C23|2565||=|429|783
SMU|Mustangs|SMU|A80000|2567|=|=|433|787
South Alabama|Jaguars|USA|00205B|6|=|=|57|469
South Carolina|Gamecocks|SC|73000A|2579|=|=|193|605
South Carolina State|Bulldogs|SCST|7D1315|2569|=|=|430|784
South Carolina Upstate|Spartans|UPST|008545|2908||=|453|807|usc-upstate
South Dakota|Coyotes|SDAK|CD1241|233|=|=|431|785
South Dakota State|Jackrabbits|SDST|0033A0|2571|=|=|301|655
South Florida|Bulls|USF|006747|58|=|=|76|488
Southeast Missouri State|Redhawks|SEMO|C8102E|2546|=|=|191|603|southeast-mo-st
Southern|Jaguars|SOU|004B97|2582|=|=|194|606|southern-u
Southern Illinois|Salukis|SIU|85283D|79|=|=|432|786
Southern Indiana|Screaming Eagles|USI|334155|88||=|1246|1251
Southern Miss|Golden Eagles|USM|FFC72C|2572|=|=|192|604
Southern Utah|Thunderbirds|SUU|C72026|253|=|=|434|788
St. Bonaventure|Bonnies|SBU|70261D|179||=|105|517
St. John's|Red Storm|SJU|D10000|2599||=|195|607|st-johns-ny
St. Thomas|Tommies|STMN|334155|2900|=|=|850|1188|st-thomas-mn
Stanford|Cardinal|STAN|8C1515|24|=|=|64|476
Stephen F. Austin|Lumberjacks|SFA|393996|2617|=|=|438|792
Stetson|Hatters|STET|0A5640|56|=|=|74|486
Stonehill|Skyhawks|STO|334155|284|=|=|1245|1241
Stony Brook|Seawolves|STBK|990000|2619|=|=|196|608
Syracuse|Orange|SYR|FF431B|183|=|=|439|793
Tarleton State|Texans|TAR|334155|2627|=|=|1145|1149
TCU|Horned Frogs|TCU|4D1979|2628|=|=|198|610
Temple|Owls|TEM|A41E35|218|=|=|114|526
Tennessee|Volunteers|TENN|FF8200|2633|=|=|199|611
Tennessee State|Tigers|TNST|171796|2634|=|=|440|794
Tennessee Tech|Golden Eagles|TNTC|5A4099|2635|=|=|441|795
Texas|Longhorns|TEX|AF5C37|251|=|=|126|538
Texas A&M|Aggies|TA&M|334155|245|=|=|123|535
Texas A&M-Corpus Christi|Islanders|AMCC|0067C5|357||=|443|797|am-corpus-chris
Texas Southern|Tigers|TXSO|860038|2640|=|=|200|612
Texas State|Bobcats|TXST|501214|326|=|=|147|559
Texas Tech|Red Raiders|TTU|DA291C|2641|=|=|201|613
The Citadel|Bulldogs|CIT|7BADD3|2643|=||202|614
Toledo|Rockets|TOL|0B2240|2649|=|=|445|799
Towson|Tigers|TOW|FFC229|119|=|=|305|659
Troy|Trojans|TROY|862633|2653|=|=|269|632
Tulane|Green Wave|TULN|006747|2655|=|=|203|615
Tulsa|Golden Hurricane|TLSA|003595|202|=|=|446|800
UAB|Blazers|UAB|1A5632|5|=|=|447|801
UAlbany|Great Danes|UALB|3D2777|399|=|=|154|566|albany-ny
UC Davis|Aggies|UCD|002855|302|=|=|448|802
UC Irvine|Anteaters|UCI|002B5C|300||=|142|554
UC Riverside|Highlanders|UCR|14234F|27||=|67|479
UC San Diego|Tritons|UCSD|FFCD00|28||=|1147|1155
UC Santa Barbara|Gauchos|UCSB|1E1840|2540||=|290|644
UCF|Knights|UCF|B4A169|2116|=|=|160|572
UCLA|Bruins|UCLA|2774AE|26|=|=|66|478
UConn|Huskies|CONN|0C2340|41|=|=|69|481
UIC|Flames|UIC|001E62|82||=|80|492|ill-chicago
UL Monroe|Warhawks|ULM|840029|2433|=|=|272|635|la-monroe
UMass Lowell|River Hawks|UML|00529C|2349||=|449|803|mass-lowell
UMBC|Retrievers|UMBC|AD860A|2378||=|450|804
UNC Asheville|Bulldogs|UNCA|003DA5|2427||=|452|806
UNC Greensboro|Spartans|UNCG|003559|2430||=|181|593
UNC Wilmington|Seahawks|UNCW|00665E|350||=|152|564
UNLV|Rebels|UNLV|CF0A2C|2439|=|=|182|594
USC|Trojans|USC|9D2235|30|=|=|68|480|southern-california
UT Arlington|Mavericks|UTA|004B7C|250||=|125|537
UT Martin|Skyhawks|UTM|FF6700|2630|=|=|442|796
UT Rio Grande Valley|Vaqueros|RGV|DC6000|292||=|932||utrgv
Utah|Utes|UTAH|BE0000|254|=|=|128|540
Utah State|Aggies|USU|0F2439|328|=|=|454|808
Utah Tech|Trailblazers|UTU|334155|3101|=|=|1146|881
Utah Valley|Wolverines|UVU|004812|3084||=|455|809
UTEP|Miners|UTEP|FF8200|2638|=|=|456|810
UTSA|Roadrunners|UTSA|0C2340|2636|=|=|297|651
Valparaiso|Beacons|VAL|794500|2674|=|=|302|656
Vanderbilt|Commodores|VAN|CFAE70|238|=|=|120|532
VCU|Rams|VCU|FFAF00|2670||=|204|616
Vermont|Catamounts|UVM|154734|261||=|457|811
Villanova|Wildcats|VILL|00205B|222|=|=|458|812
Virginia|Cavaliers|UVA|232D4B|258|=|=|131|543
Virginia Tech|Hokies|VT|6A2C3E|259|=|=|132|544
VMI|Keydets|VMI|AE122A|2678|=||459|813
Wagner|Seahawks|WAG|00483A|2681|=|=|460|814
Wake Forest|Demon Deacons|WAKE|CEB888|154|=|=|97|509
Washington|Huskies|WASH|33006F|264|=|=|133|545
Washington State|Cougars|WSU|A60F2D|265|=|=|134|546
Weber State|Wildcats|WEB|334155|2692|=|=|461|815
West Florida|Argonauts|UWF|087DC2|2697|110242|=||
West Georgia|Wolves|WGA|0033A1|2698|=|=|129699|129696
West Virginia|Mountaineers|WVU|EAAA00|277|=|=|136|548
Western Carolina|Catamounts|WCU|492F91|2717|=|=|205|617
Western Illinois|Leathernecks|WIU|4E1E8A|2710|=|=|462|816
Western Kentucky|Hilltoppers|WKU|E13A3E|98|=|=|84|496
Western Michigan|Broncos|WMU|532E1F|2711|=|=|463|817
Wichita State|Shockers|WICH|FFCD00|2724||=|206|618
William & Mary|Tribe|W&M|115740|2729|=|=|289|643
Winthrop|Eagles|WIN|9E0B0E|2737||=|207|619
Wisconsin|Badgers|WIS|A00000|275|=|=|464|818
Wofford|Terriers|WOF|533B22|2747|=|=|208|620
Wright State|Raiders|WRST|CBA052|2750||=|270|633
Wyoming|Cowboys|WYO|492F24|2751|=|=|465|819
Xavier|Musketeers|XAV|21304E|2752||=|312|666
Yale|Bulldogs|YALE|004A81|43|=|=|466|820
Youngstown State|Penguins|YSU|E51935|2754|=|=|209|621
"""
