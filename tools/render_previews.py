#!/usr/bin/env python3
"""Render v2 previews at --magnify 10 (GIF + PNG) into ../previews/ and build contact_sheet_v2.png.

Real previews call live ESPN / NCAA feeds with the current clock.
SAMPLE_ previews feed invented ESPN- and NCAA-shaped JSON through the app's own parsers
with a fixed clock so none of those games are real. Nothing here pushes to a device.
"""
import json, pathlib, shutil, subprocess, tempfile
from PIL import Image, ImageDraw, ImageFont, ImageSequence

ROOT = pathlib.Path(__file__).resolve().parent.parent
PIXLET = shutil.which("pixlet") or str(ROOT.parent / "pixlet")
OUT = ROOT / "previews"
OUT.mkdir(exist_ok=True)
STAR = ROOT / "college_sports_hub.star"
NCAA_DEMO = "https://ncaa-api.henrygd.me"


def frames_of(gif):
    im = Image.open(gif)
    out = []
    for fr in ImageSequence.Iterator(im):
        f = fr.convert("RGB")
        if not out or f.tobytes() != out[-1].tobytes():
            out.append(f.copy())
    return out


def finish(name, gif):
    """Write <name>.png: every distinct screen stacked top to bottom."""
    fr = frames_of(gif)
    w, h = fr[0].size
    sheet = Image.new("RGB", (w, h * len(fr) + 6 * (len(fr) - 1)), (40, 40, 40))
    for i, f in enumerate(fr):
        sheet.paste(f, (0, i * (h + 6)))
    sheet.save(OUT / (name + ".png"))
    return len(fr)


def render(name, appdir, entry, args=()):
    gif = OUT / (name + ".gif")
    cmd = [str(PIXLET), "render", str(appdir) if appdir else str(entry), *args, "--gif", "-m", "10", "-o", str(gif)]
    r = subprocess.run(cmd, capture_output=True, text=True)
    if r.returncode != 0:
        print("FAIL", name, r.stderr.strip()[:300])
        return None
    if not gif.exists() or gif.stat().st_size == 0:
        print("%-46s EMPTY (hidden)" % name)
        if gif.exists():
            gif.unlink()
        card = Image.new("RGB", (640, 320), (0, 0, 0))
        d = ImageDraw.Draw(card)
        d.text((20, 120), "HIDDEN: main() returned [] (0-byte file).", fill=(255, 210, 74))
        d.text((20, 150), "Tidbyt skips the app; refresh.sh runs pixlet delete.", fill=(255, 255, 255))
        d.text((20, 200), name, fill=(150, 150, 150))
        card.save(OUT / (name + ".png"))
        return 0
    n = finish(name, gif)
    print("%-46s %d screen(s)" % (name, n))
    return n


# ---------------------------------------------------------------- sample data
NOW = 1792861200  # 2026-10-24 12:00 CDT (Sat)
NOW_WED_EVE = 1793120400  # 2026-10-27 12:00 CDT (Tue -> TMRW is Wed 10/28)


def iso(base_ts, offset_h):
    import datetime
    return datetime.datetime.fromtimestamp(
        base_ts + int(offset_h * 3600), datetime.timezone.utc
    ).strftime("%Y-%m-%dT%H:%MZ")


def espn_event(
    eid, start_h, state, us_score="", opp_score="", us_abbr="ARK", opp="MISS",
    opp_rank=99, us_rank=99, home=True, neutral=False, tv=None, period=1, clock="",
    short="", name=None, winner=None, situation=None, base_ts=NOW, time_valid=True,
):
    stname = name or {"pre": "STATUS_SCHEDULED", "in": "STATUS_IN_PROGRESS", "post": "STATUS_FINAL"}[state]
    comp = lambda tid, ab, ha, sc, rk, win: {
        "id": tid, "homeAway": ha, "winner": win,
        "team": {"id": tid, "abbreviation": ab},
        "score": {"displayValue": sc} if sc != "" else None,
        "curatedRank": {"current": rk},
    }
    c = {
        "date": iso(base_ts, start_h),
        "timeValid": time_valid,
        "neutralSite": neutral,
        "broadcasts": ([{"type": {"shortName": "TV"}, "market": {"type": "National"}, "media": {"shortName": tv}}] if tv else []),
        "status": {"period": period, "displayClock": clock,
                   "type": {"name": stname, "state": state, "shortDetail": short}},
        "competitors": [
            comp("OPP", opp, "away" if home else "home", opp_score, opp_rank, (winner is False) if winner is not None else None),
            comp("ME", us_abbr, "home" if home else "away", us_score, us_rank, winner),
        ],
    }
    if situation:
        c["situation"] = situation
    return {"id": eid, "date": iso(base_ts, start_h), "competitions": [c]}


WRAPPER = '''
load("college_sports_hub.star", "parse_espn", "select_games", "prioritize", "build_root", "to_int", "HOUR")
load("encoding/json.star", "json")
load("time.star", "time")

FIXTURE = """%s"""

def main(config):
    now = time.from_timestamp(%d)
    fx = json.decode(FIXTURE)
    ahead = to_int(config.str("hours_ahead", "48"), 48) * HOUR
    after = to_int(config.str("hours_after", "48"), 48) * HOUR
    max_screens = to_int(config.str("max_screens", "3"), 3)
    page = to_int(config.str("page", "1"), 1)
    spoiler = config.str("spoiler_mode", "off")
    games = []
    for part in fx:
        found = parse_espn(part["events"], "ME", part["sport"])
        games.extend(select_games(found, now, ahead, after))
    chosen = prioritize(games, max_screens, page)
    if len(chosen) == 0:
        return []
    return build_root(chosen, config.str("accent", "#A32136"), "America/Chicago", now, spoiler)
'''
MANIFEST = "---\nid: harness\nname: harness\nsummary: harness\ndesc: harness\nauthor: harness\nfileName: app.star\npackageName: harness\n"


def sample(name, parts, accent="#A32136", extra=(), base_ts=NOW):
    d = pathlib.Path(tempfile.mkdtemp(prefix="csh_"))
    (d / "college_sports_hub.star").write_text(STAR.read_text().replace("def main(config):", "def csh_main(config):"))
    (d / "app.star").write_text(WRAPPER % (json.dumps(parts).replace('"""', ""), base_ts))
    (d / "manifest.yaml").write_text(MANIFEST)
    render("SAMPLE_" + name, d, None, ["accent=" + accent, *extra])
    shutil.rmtree(d)


def main():
    real = lambda name, *args: render(name, None, STAR, args)
    print("== REAL live data (ESPN & NCAA fallback) ==")
    real("real_arkansas_mbb_now", "team=Arkansas", "timezone=America/Chicago")
    real("real_arkansas_mbb_ncaa_fallback", "team=Arkansas", "data_source=ncaa", "ncaa_api_url=" + NCAA_DEMO, "timezone=America/Chicago")
    real("real_ohio_state_ncaa_fallback", "team=Ohio State", "data_source=ncaa", "ncaa_api_url=" + NCAA_DEMO, "timezone=America/Chicago")
    real("real_miami_fl_ncaa_fallback", "team=Miami", "data_source=ncaa", "ncaa_api_url=" + NCAA_DEMO, "timezone=America/Chicago")

    print("== SAMPLE v2 feature & layout previews ==")
    fb_live_dd = espn_event(
        "s_fb", -2, "in", "24", "17", opp="MISS", opp_rank=8, us_rank=14,
        tv="ESPN", period=3, clock="5:12", short="5:12 - 3rd",
        situation={"shortDownDistanceText": "3rd & 7", "possession": "ME"},
    )
    bsb_live_outs = espn_event(
        "s_bsb", -2.5, "in", "5", "3", opp="VAN", opp_rank=4, us_rank=12,
        period=7, short="Bottom 7th",
        situation={"outs": 2, "balls": 3, "strikes": 2, "onFirst": True, "onSecond": False, "onThird": True},
    )
    mbb_ot = espn_event(
        "s_ot", -2, "in", "78", "76", opp="UNC", opp_rank=11, us_rank=9,
        period=3, clock="1:42", short="1:42 - OT",
        situation={"isBonus": True},
    )
    mbb_final_spoiler = espn_event(
        "s_sp_fin", -28, "post", "80", "69", opp="ORU", home=True, winner=True, tv="SECN+",
    )
    ariz_tmrw = espn_event(
        "s_ariz", 31, "pre", us_abbr="ARIZ", opp="TEXAS", opp_rank=24, home=True,
        tv="BIG12N+", base_ts=NOW_WED_EVE,
    )
    long_net_footer = espn_event(
        "s_net", 31, "pre", us_abbr="ARK", opp="ALA", opp_rank=18, home=False,
        tv="CBS Sports Network", base_ts=NOW_WED_EVE,
    )
    asu_light_hdr = espn_event(
        "s_asu", 31, "pre", us_abbr="ASU", opp="UCLA", us_rank=15, home=True,
        tv="PAC-12 Network", base_ts=NOW_WED_EVE,
    )

    sample("live_football_down_dist", [{"src": "espn", "sport": "football", "events": [fb_live_dd]}])
    sample("live_baseball_outs_runners", [{"src": "espn", "sport": "baseball", "events": [bsb_live_outs]}])
    sample("ot_basketball_clock_bonus", [{"src": "espn", "sport": "mens_basketball", "events": [mbb_ot]}])
    sample("spoiler_free_finals_and_live", [
        {"src": "espn", "sport": "football", "events": [fb_live_dd]},
        {"src": "espn", "sport": "mens_basketball", "events": [mbb_final_spoiler]},
    ], extra=("spoiler_mode=all",))
    sample("header_4letter_tmrw_and_wed_footer", [{"src": "espn", "sport": "mens_basketball", "events": [ariz_tmrw]}], accent="#CC0033", base_ts=NOW_WED_EVE)
    sample("long_network_footer_wed", [{"src": "espn", "sport": "football", "events": [long_net_footer]}], base_ts=NOW_WED_EVE)
    sample("light_header_dark_icon", [{"src": "espn", "sport": "baseball", "events": [asu_light_hdr]}], accent="#FFC627", base_ts=NOW_WED_EVE)

    bsb_5 = [
        {"src": "espn", "sport": "baseball", "events": [
            espn_event("b1", -42, "post", "7", "3", opp="LSU", us_rank=12, opp_rank=8, home=True, winner=True, tv="SECN", short="Final/11"),
            espn_event("b2", -18, "post", "4", "5", opp="TEX", us_rank=12, opp_rank=5, home=True, winner=False, tv="SECN+"),
            espn_event("b3", -1, "in", "3", "2", opp="TEX", us_rank=12, opp_rank=5, home=True, period=4, short="Bottom 4th",
                       situation={"outs": 1, "onFirst": True, "onSecond": True, "onThird": False}),
            espn_event("b4", 6, "pre", opp="TEX", opp_rank=5, us_rank=12, home=True, tv="SECN+"),
            espn_event("b5", 26, "pre", opp="TEX", opp_rank=5, us_rank=12, home=False, tv="ESPN2"),
        ]},
    ]
    sample("paging_5games_page1", bsb_5, extra=("page=1", "max_screens=3"))
    sample("paging_5games_page2", bsb_5, extra=("page=2", "max_screens=3"))

    build_contact_sheet_v2()


def build_contact_sheet_v2():
    try:
        font_title = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 22)
        font_lbl = ImageFont.truetype("/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf", 14)
    except Exception:
        font_title = ImageFont.load_default()
        font_lbl = font_title

    panels = [
        ("REAL: Arkansas MBB now (ESPN — next vs OAK, final WIN vs ORU)", "real_arkansas_mbb_now", (140, 220, 255)),
        ("REAL: Ohio State via NCAA fallback (Ohio St. / ohio-st)", "real_ohio_state_ncaa_fallback", (140, 220, 255)),
        ("REAL: Miami (FL) via NCAA fallback (miami-fl)", "real_miami_fl_ncaa_fallback", (140, 220, 255)),
        ("SAMPLE: Live football (3rd & 7 + possession dot)", "SAMPLE_live_football_down_dist", (255, 210, 74)),
        ("SAMPLE: Live baseball (3-2 count, 2 outs, 1B+3B runners)", "SAMPLE_live_baseball_outs_runners", (255, 210, 74)),
        ("SAMPLE: OT basketball (OT 1:42 clock + BON)", "SAMPLE_ot_basketball_clock_bonus", (255, 210, 74)),
        ("SAMPLE: Spoiler-free mode (all — live & final hidden)", "SAMPLE_spoiler_free_finals_and_live", (255, 210, 74)),
        ("SAMPLE: 4-letter header + TMRW->TMW + Wed 10/28 + B12N+", "SAMPLE_header_4letter_tmrw_and_wed_footer", (255, 210, 74)),
        ("SAMPLE: Long network footer (Wed 10/28 + CBSSN)", "SAMPLE_long_network_footer_wed", (255, 210, 74)),
        ("SAMPLE: Light team color (#FFC627) dark-outline baseball icon", "SAMPLE_light_header_dark_icon", (255, 210, 74)),
        ("SAMPLE: 5-game baseball weekend — PAGE 1 (games 1-3)", "SAMPLE_paging_5games_page1", (255, 210, 74)),
        ("SAMPLE: 5-game baseball weekend — PAGE 2 (games 4-5, /11 final)", "SAMPLE_paging_5games_page2", (255, 210, 74)),
    ]

    # 3-column masonry layout so stacked multi-frame panels pack cleanly
    cols = 3
    col_w = 640
    pad = 24
    gap_x = 24
    gap_y = 28
    lbl_h = 24
    header_h = 54

    loaded = []
    for title, name, color in panels:
        im = Image.open(OUT / (name + ".png")).convert("RGB")
        loaded.append((title, im, color))

    col_items = [[] for _ in range(cols)]
    col_heights = [0] * cols
    for item in loaded:
        idx = min(range(cols), key=lambda i: col_heights[i])
        col_items[idx].append(item)
        col_heights[idx] += lbl_h + item[1].height + gap_y

    total_w = pad * 2 + cols * col_w + (cols - 1) * gap_x
    total_h = header_h + max(col_heights) + pad

    sheet = Image.new("RGB", (total_w, total_h), (28, 28, 28))
    draw = ImageDraw.Draw(sheet)
    draw.text(
        (pad, 14),
        "College Sports Hub v2 — Live & Feature Previews (REAL = live ESPN/NCAA; SAMPLE = invented fixtures)",
        font=font_title,
        fill=(255, 255, 255),
    )

    for c_idx in range(cols):
        x = pad + c_idx * (col_w + gap_x)
        y = header_h
        for title, im, color in col_items[c_idx]:
            draw.text((x, y), title, font=font_lbl, fill=color)
            sheet.paste(im, (x, y + lbl_h))
            y += lbl_h + im.height + gap_y

    out = OUT / "contact_sheet_v2.png"
    sheet.save(out)
    print("wrote", out, sheet.size)


if __name__ == "__main__":
    main()
