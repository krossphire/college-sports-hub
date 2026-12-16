#!/usr/bin/env python3
"""Automated fixture & layout regression test harness for College Sports Hub.

Runs real `pixlet render` checks against saved ESPN and NCAA JSON fixtures,
plus `pixlet check`, `pixlet lint`, `bash -n scripts/refresh.sh`, and pixel-level
assertions on rendered 64x32 frames.

Usage:
    python3 tools/test_app.py
"""
import json, pathlib, shutil, subprocess, sys, tempfile
from PIL import Image, ImageSequence

ROOT = pathlib.Path(__file__).resolve().parent.parent
STAR = ROOT / "college_sports_hub.star"
FIXTURES = ROOT / "tests" / "fixtures"
PIXLET = shutil.which("pixlet") or str(ROOT.parent / "pixlet")

MANIFEST = (
    "---\nid: test\nname: test\nsummary: test\ndesc: test\n"
    "author: test\nfileName: app.star\npackageName: test\n"
)


def run_star_test(code, args=(), gif_out=None):
    d = pathlib.Path(tempfile.mkdtemp(prefix="csh_test_"))
    try:
        src = STAR.read_text().replace("def main(config):", "def csh_main(config):")
        (d / "college_sports_hub.star").write_text(src)
        (d / "manifest.yaml").write_text(MANIFEST)
        (d / "app.star").write_text(code)
        out_path = gif_out or (d / "out.gif")
        cmd = [PIXLET, "render", str(d), *args, "--gif", "-o", str(out_path)]
        r = subprocess.run(cmd, capture_output=True, text=True)
        return r.returncode, r.stdout, r.stderr, out_path.read_bytes() if out_path.exists() else b""
    finally:
        shutil.rmtree(d)


def frames_of_bytes(gif_bytes):
    import io
    im = Image.open(io.BytesIO(gif_bytes))
    out = []
    for fr in ImageSequence.Iterator(im):
        f = fr.convert("RGB")
        if not out or f.tobytes() != out[-1].tobytes():
            out.append(f.copy())
    return out


def assert_eq(got, want, label):
    if got != want:
        raise AssertionError(f"{label}: expected {want!r}, got {got!r}")


def test_lint_and_shell():
    r = subprocess.run([PIXLET, "check", "."], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError(f"pixlet check failed:\n{r.stdout}\n{r.stderr}")
    r = subprocess.run([PIXLET, "lint", str(STAR)], cwd=ROOT, capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError(f"pixlet lint failed:\n{r.stdout}\n{r.stderr}")
    r = subprocess.run(["bash", "-n", str(ROOT / "extras" / "scripts" / "refresh.sh")], capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError(f"refresh.sh syntax error:\n{r.stderr}")


def test_unit_logic_starlark():
    espn_fx = json.loads((FIXTURES / "espn_edge_cases.json").read_text())
    ncaa_fx = json.loads((FIXTURES / "ncaa_edge_cases.json").read_text())

    code = f'''
load("college_sports_hub.star",
     "parse_iso", "parse_espn", "parse_ncaa", "select_games", "prioritize",
     "day_tag", "day_offset", "display_start_time", "team_info", "normalize_hex",
     "guard_header_color", "fit_header", "tv_short", "get_timezone",
     "hot", "HOUR", "WINDOW_BEFORE", "WINDOW_AFTER", "DARK_HEADER_FALLBACK")
load("encoding/json.star", "json")
load("render.star", "render")
load("time.star", "time")

ESPN_FX = json.decode({json.dumps(json.dumps(espn_fx))})
NCAA_FX = json.decode({json.dumps(json.dumps(ncaa_fx))})

def _assert(cond, msg):
    if not cond:
        fail("ASSERT FAIL: " + msg)

def main(config):
    # 1. parse_iso: HH:MMZ, HH:MM:SSZ, fractional seconds, offset, garbage (no crash!)
    _assert(parse_iso("2026-10-24T22:00Z") == 1792879200, "iso HH:MMZ")
    _assert(parse_iso("2026-10-24T22:00:00Z") == 1792879200, "iso HH:MM:SSZ")
    _assert(parse_iso("2026-10-24T22:00:00.000Z") == 1792879200, "iso frac Z")
    _assert(parse_iso("2026-10-24T17:00:00-05:00") == 1792879200, "iso offset")
    _assert(parse_iso("NOT-A-DATE") == None, "iso garbage")
    _assert(parse_iso("2026-10-24") == None, "iso short")

    # 2. ESPN schedule parsing: canceled skipped, garbage date skipped, neutral site, geoBroadcasts & broadcasts
    ev_list = parse_espn(ESPN_FX["iso_and_schedule"], "8", "football")
    _assert(len(ev_list) == 2, "parsed 2 valid events (got %d)" % len(ev_list))
    _assert(ev_list[0]["loc"] == "neutral", "neutral site")
    _assert(ev_list[0]["tv"] == "B12N+", "geoBroadcasts BIG12N+ -> B12N+ (got %s)" % ev_list[0]["tv"])
    _assert(ev_list[1]["tv"] == "CW", "scoreboard broadcasts The CW Network -> CW (got %s)" % ev_list[1]["tv"])

    # 3. TIME TBD in America/Chicago: midnight EST (2027-02-06T05:00Z) must show Sat 2/6 and stay alive past 5 AM CT
    tbd_games = parse_espn(ESPN_FX["tbd_game_day"], "8", "mens_basketball")
    _assert(len(tbd_games) == 1 and tbd_games[0]["time_ok"] == False, "tbd parsed")
    now_tbd = time.time(year = 2027, month = 2, day = 6, hour = 9, minute = 0, location = "America/Chicago")
    sel_tbd = select_games(tbd_games, now_tbd)
    _assert(len(sel_tbd) == 1, "tbd still selected at 9 AM CT on game day")
    dt_tbd = display_start_time(tbd_games[0], "America/Chicago")
    _assert(dt_tbd.format("Mon 1/2") == "Sat 2/6", "tbd date Sat 2/6 (got %s)" % dt_tbd.format("Mon 1/2"))
    _assert(day_tag(tbd_games[0], "America/Chicago", now_tbd) == "TODAY", "tbd day_tag TODAY")

    # 4. DST-safe day_tag and day_offset on Spring Forward eve & Fall Back
    tz = "America/Chicago"
    now_spring = time.time(year = 2026, month = 3, day = 7, hour = 23, minute = 30, location = tz)
    sun_game = {{"start": time.time(year = 2026, month = 3, day = 8, hour = 14, location = tz).unix, "time_ok": True, "state": "pre"}}
    mon_game = {{"start": time.time(year = 2026, month = 3, day = 9, hour = 14, location = tz).unix, "time_ok": True, "state": "pre"}}
    _assert(day_tag(sun_game, tz, now_spring) == "TMRW", "spring forward Sun is TMRW")
    _assert(day_tag(mon_game, tz, now_spring) == "MON", "spring forward Mon is MON")
    now_fall = time.time(year = 2026, month = 11, day = 1, hour = 0, minute = 30, location = tz)
    mon_fall = {{"start": time.time(year = 2026, month = 11, day = 2, hour = 19, location = tz).unix, "time_ok": True, "state": "pre"}}
    _assert(day_tag(mon_fall, tz, now_fall) == "TMRW", "fall back Mon is TMRW")
    _assert(day_offset(now_spring, 1, tz).format("2006-01-02") == "2026-03-08", "day_offset spring +1")
    _assert(day_offset(now_fall, 1, tz).format("2006-01-02") == "2026-11-02", "day_offset fall +1")

    # 5. Live details, OT clocks, rain delay, overnight suspended, ppd sort order, extra-inning final, doubleheader
    st = ESPN_FX["states_and_live"]
    now_oct = time.time(year = 2026, month = 10, day = 24, hour = 12, location = tz)  # 17:00Z
    fb_l = parse_espn([st["fb_live_sit"]], "8", "football")[0]
    _assert(fb_l["detail"] == "3&7" and fb_l["poss"] == "us", "fb live situation 3&7 + poss")
    fb_ot = parse_espn([st["fb_live_ot"]], "8", "football")[0]
    _assert(fb_ot["live"] == "OT", "fb OT omits clock (got %s)" % fb_ot["live"])
    mbb_ot = parse_espn([st["mbb_live_ot_bonus"]], "8", "mens_basketball")[0]
    _assert(mbb_ot["live"] == "OT 1:42" and mbb_ot["detail"] == "BON", "mbb OT keeps clock + bonus (got %s / %s)" % (mbb_ot["live"], mbb_ot["detail"]))
    bsb_l = parse_espn([st["bsb_live_sit"]], "58", "baseball")[0]
    _assert(bsb_l["detail"] == "3-2 2o" and bsb_l["bases"] == [True, False, True], "bsb situation")
    dly = parse_espn([st["bsb_rain_delay_pre"]], "58", "baseball")[0]
    _assert(dly["state"] == "delay", "pre-game rain delay state=delay")
    susp = parse_espn([st["bsb_suspended_overnight"]], "58", "baseball")[0]
    _assert(len(select_games([susp], now_oct)) == 1, "18h overnight suspended game kept")
    fin11 = parse_espn([st["bsb_final_11"]], "58", "baseball")[0]
    _assert(fin11["fin_tag"] == "11", "extra-inning final tag /11")
    _assert(hot([fin11], now_oct) == False, "hot() is False for finished games")

    # ppd sorts after active upcoming and finals; doubleheader both kept
    ppd = parse_espn([st["bsb_ppd_past"]], "58", "baseball")[0]
    dh1 = parse_espn([st["bsb_dh_g1"]], "58", "baseball")[0]
    dh2 = parse_espn([st["bsb_dh_g2"]], "58", "baseball")[0]
    ranked = prioritize([ppd, fin11, dh2, dh1, bsb_l], max_screens = 5, page = 1)
    _assert([g["id"] for g in ranked] == ["bsb_live_1", "bsb_dh_1", "bsb_dh_2", "bsb_fin_11", "bsb_ppd_1"],
            "priority order live > upcoming DH > final > ppd")

    # Paging: 5 games -> page 1 = [0..3], page 2 = [3..5]; 2 games -> page 2 = []
    p1 = prioritize(ranked, max_screens = 3, page = 1)
    p2 = prioritize(ranked, max_screens = 3, page = 2)
    _assert(len(p1) == 3 and len(p2) == 2, "5-game paging 3 + 2")
    _assert(len(prioritize(ranked[:2], max_screens = 3, page = 2)) == 0, "page 2 empty for 2 games")

    # 6. NCAA parsing: Ohio State, Miami (FL), St. John's, SE Louisiana, canceled skipped, mixed-case ppd, OT clock, rank clamp
    osu = team_info("Ohio State")
    mia = team_info("Miami")
    sju = team_info("St. John's")
    sela = team_info("SE Louisiana")
    ark = team_info("Arkansas")
    _assert(mia["ids"]["softball"] == "588", "Miami softball merged (id=588)")
    _assert(team_info("VCU")["ids"]["softball"] == "616", "VCU softball merged")
    _assert(team_info("VMI")["ids"]["softball"] == "813", "VMI softball merged")
    _assert(team_info("  Arkansas Razorbacks  ")["location"] == "Arkansas", "team_info strips & matches displayName")

    ncaa_osu = parse_ncaa(NCAA_FX["games"], osu, "mens_basketball")
    _assert(len(ncaa_osu) == 1 and ncaa_osu[0]["live"] == "OT 2:05" and ncaa_osu[0]["opp"]["rank"] == "" and ncaa_osu[0]["tv"] == "BTN+",
            "NCAA Ohio State OT clock + rank 99 clamped + BTN+")
    ncaa_mia = parse_ncaa(NCAA_FX["games"], mia, "mens_basketball")
    _assert(len(ncaa_mia) == 1 and ncaa_mia[0]["opp"]["rank"] == "", "NCAA Miami (FL) matched & rank 0 clamped")
    ncaa_sju = parse_ncaa(NCAA_FX["games"], sju, "mens_basketball")
    _assert(len(ncaa_sju) == 1 and ncaa_sju[0]["won"] == True and ncaa_sju[0]["fin_tag"] == "OT",
            "NCAA St. John's matched + score-fallback won=True + fin_tag=OT")
    ncaa_sela = parse_ncaa(NCAA_FX["games"], sela, "mens_basketball")
    _assert(len(ncaa_sela) == 1 and ncaa_sela[0]["won"] == False, "NCAA SE Louisiana matched")
    ncaa_ark = parse_ncaa(NCAA_FX["games"], ark, "mens_basketball")
    _assert(len(ncaa_ark) == 1 and ncaa_ark[0]["state"] == "ppd", "NCAA canceled skipped & mixed-case Postponed -> ppd")

    # 7. Validation & header fit
    _assert(normalize_hex("#FFF") == "#FFFFFF", "3-digit hex expanded")
    _assert(normalize_hex("xyz", "#123456") == "#123456", "bad hex fallback")
    _assert(guard_header_color("#000000") == DARK_HEADER_FALLBACK, "near-black color guarded")
    l_txt, r_tag = fit_header("ARIZ MBB", "TMRW")
    _assert(l_txt == "ARIZ MBB" and r_tag == "TMW", "ARIZ MBB + TMRW compacts to TMW (got %s / %s)" % (l_txt, r_tag))
    l_txt2, r_tag2 = fit_header("ARK MBB", "TMRW")
    _assert(l_txt2 == "ARK MBB" and r_tag2 == "TMRW", "ARK MBB keeps TMRW")

    print("ALL_UNIT_ASSERTIONS_PASSED")
    return render.Root(child = render.Text("OK"))
'''
    rc, out, err, _ = run_star_test(code)
    if rc != 0 or "ALL_UNIT_ASSERTIONS_PASSED" not in (out + err):
        raise AssertionError(f"Starlark unit assertions failed (rc={rc}):\nSTDOUT:\n{out}\nSTDERR:\n{err}")


def test_pixel_layouts_and_spoiler():
    code = '''
load("college_sports_hub.star", "game_frame", "mk_game", "build_root", "unknown_team_root")
load("render.star", "render")
load("time.star", "time")

def main(config):
    case = config.str("case", "ariz_tmrw")
    now = time.time(year = 2026, month = 10, day = 27, hour = 12, location = "America/Chicago")
    tmrw = time.time(year = 2026, month = 10, day = 28, hour = 19, location = "America/Chicago").unix
    if case == "ariz_tmrw":
        g = mk_game("1", "mens_basketball", "espn", tmrw, True, "pre",
                    {"abbr": "ARIZ", "score": "", "rank": ""},
                    {"abbr": "TEXAS", "score": "", "rank": "24"},
                    "home", "B12N+", "", None)
        return render.Root(child = game_frame(g, "#CC0033", "America/Chicago", now))
    elif case == "live_bsb":
        g = mk_game("2", "baseball", "espn", now.unix - 3600, True, "in",
                    {"abbr": "ARK", "score": "5", "rank": "12"},
                    {"abbr": "VAN", "score": "3", "rank": "4"},
                    "home", "SECN", "Bot 7th", None, detail = "3-2 2o", bases = [True, False, True])
        return render.Root(child = game_frame(g, "#A32136", "America/Chicago", now))
    elif case == "light_hdr":
        g = mk_game("3", "baseball", "espn", tmrw, True, "pre",
                    {"abbr": "ASU", "score": "", "rank": "15"},
                    {"abbr": "UCLA", "score": "", "rank": ""},
                    "home", "PAC12", "", None)
        return render.Root(child = game_frame(g, "#FFC627", "America/Chicago", now))
    elif case == "spoiler_finals":
        g = mk_game("4", "mens_basketball", "espn", now.unix - 72000, True, "post",
                    {"abbr": "ARK", "score": "80", "rank": ""},
                    {"abbr": "ORU", "score": "69", "rank": ""},
                    "home", "", "", True)
        return render.Root(child = game_frame(g, "#A32136", "America/Chicago", now, spoiler = "finals"))
    elif case == "spoiler_all_live":
        g = mk_game("5", "football", "espn", now.unix - 3600, True, "in",
                    {"abbr": "ARK", "score": "24", "rank": "14"},
                    {"abbr": "MISS", "score": "17", "rank": "8"},
                    "home", "ESPN", "Q3 5:12", None, detail = "3&7", poss = "us")
        return render.Root(child = game_frame(g, "#A32136", "America/Chicago", now, spoiler = "all"))
    elif case == "unknown_team":
        return unknown_team_root("Not A School")
    return render.Root(child = render.Text("x"))
'''
    # 1. ARIZ MBB + TMW + Wed 10/28 + B12N+: verify header separation and zero right-edge clipping
    rc, _, err, gif = run_star_test(code, ["case=ariz_tmrw"])
    assert_eq(rc, 0, f"ariz_tmrw render ({err})")
    im = frames_of_bytes(gif)[0]
    # Header background is black (team-color text), so the gap is measured against black.
    hdr_bg = (0, 0, 0)
    # Verify there is a clean gap of >= 2 pure black columns between left text and right tag (around x=39..45)
    blank_cols = [x for x in range(38, 46) if all(im.getpixel((x, y)) == hdr_bg for y in range(0, 9))]
    if len(blank_cols) < 2:
        raise AssertionError(f"Header collision risk in ariz_tmrw: blank cols in 38..45 = {blank_cols}")
    # Verify col 63 in body (y=9..31) is pure black (no right-edge clipping!)
    clipped_rows = [y for y in range(9, 32) if im.getpixel((63, y)) != (0, 0, 0)]
    if clipped_rows:
        raise AssertionError(f"Footer/body clipped at col 63 on rows {clipped_rows}")

    # 2. Live baseball: verify y=9 and y=25 are 100% pure black (clean 1 px gaps) and gold runners in bottom-right
    rc, _, err, gif = run_star_test(code, ["case=live_bsb"])
    assert_eq(rc, 0, f"live_bsb render ({err})")
    im = frames_of_bytes(gif)[0]
    row9_lit = [x for x in range(64) if im.getpixel((x, 9)) != (0, 0, 0)]
    if row9_lit:
        raise AssertionError(f"y=9 gap violated on live card: lit x={row9_lit}")
    row25_lit = [x for x in range(64) if im.getpixel((x, 25)) != (0, 0, 0)]
    if row25_lit:
        raise AssertionError(f"y=25 gap violated above footer on live card: lit x={row25_lit}")
    gold_runners = sum(1 for x in range(53, 64) for y in range(26, 32) if im.getpixel((x, y)) == (255, 210, 74))
    if gold_runners < 4:
        raise AssertionError(f"Expected gold base-runner pixels in bottom-right, found {gold_runners}")

    # 3. Light team color (#FFC627): header background stays black (no filled color bar), ball icon present.
    rc, _, err, gif = run_star_test(code, ["case=light_hdr"])
    assert_eq(rc, 0, f"light_hdr render ({err})")
    im = frames_of_bytes(gif)[0]
    lit_cols = [x for x in range(64) if any(im.getpixel((x, y)) != (0, 0, 0) for y in range(0, 8))]
    if len(lit_cols) > 50:
        raise AssertionError(f"Header looks filled (not black) on light team color: {len(lit_cols)} lit columns")
    icon_px = sum(1 for x in range(1, 11) for y in range(8) if im.getpixel((x, y)) != (0, 0, 0))
    if icon_px < 10:
        raise AssertionError(f"Header ball icon missing (only {icon_px} lit px)")

    # 4. Spoiler-free finals: verify NO green WIN pixels and NO gold winning-score pixels in body
    rc, _, err, gif = run_star_test(code, ["case=spoiler_finals"])
    assert_eq(rc, 0, f"spoiler_finals render ({err})")
    im = frames_of_bytes(gif)[0]
    green_px = sum(1 for x in range(64) for y in range(9, 32) if im.getpixel((x, y)) == (76, 217, 100))
    gold_px = sum(1 for x in range(64) for y in range(9, 32) if im.getpixel((x, y)) == (255, 210, 74))
    if green_px != 0 or gold_px != 0:
        raise AssertionError(f"Spoiler-free finals leaked win color: green={green_px}, gold={gold_px}")

    # 5. Spoiler-free live (mode=all): verify NO gold leader pixels in score rows (y=10..24), clock still gold in y=25..31
    rc, _, err, gif = run_star_test(code, ["case=spoiler_all_live"])
    assert_eq(rc, 0, f"spoiler_all_live render ({err})")
    im = frames_of_bytes(gif)[0]
    score_gold = sum(1 for x in range(64) for y in range(10, 25) if im.getpixel((x, y)) == (255, 210, 74))
    clock_gold = sum(1 for x in range(64) for y in range(25, 32) if im.getpixel((x, y)) == (255, 210, 74))
    if score_gold != 0 or clock_gold < 10:
        raise AssertionError(f"Spoiler-free live failed: score_gold={score_gold}, clock_gold={clock_gold}")

    # 6. Unknown team renders diagnostic card instead of crashing
    rc, _, err, gif = run_star_test(code, ["case=unknown_team"])
    assert_eq(rc, 0, f"unknown_team render ({err})")
    if len(gif) == 0:
        raise AssertionError("unknown_team returned empty image")


def test_config_validation_live_bypass():
    # Verify invalid timezone, short/invalid accent_color, and unknown team never crash main()
    for args, label in [
        (["team=NotARealSchool"], "unknown_team_main"),
        (["team=Arkansas", "use_team_color=false", "accent_color=#FFF", "data_source=espn", "football=false", "baseball=false"], "short_hex"),
        (["team=Arkansas", "use_team_color=false", "accent_color=invalid", "data_source=espn", "football=false", "baseball=false"], "invalid_hex"),
        (["team=Arkansas", "timezone=Invalid/Zone", "data_source=espn", "football=false", "baseball=false"], "invalid_tz"),
    ]:
        with tempfile.NamedTemporaryFile(suffix=".webp") as tmp:
            r = subprocess.run([PIXLET, "render", str(STAR), *args, "-o", tmp.name], capture_output=True, text=True)
            if r.returncode != 0:
                raise AssertionError(f"{label} crashed:\n{r.stderr}")


def test_ncaa_url_validation():
    """CSH-01: the optional NCAA mirror URL must be https on a public host; blank stays disabled."""
    cases = [
        ('', ''),
        ('https://ncaa-api.henrygd.me', 'https://ncaa-api.henrygd.me/scoreboard/'),
        ('https://mirror.example.com:8443/api/', 'https://mirror.example.com:8443/api/scoreboard/'),
        ('https://8.8.8.8', 'https://8.8.8.8/scoreboard/'),
        ('https://[2606:4700:4700::1111]', 'https://[2606:4700:4700::1111]/scoreboard/'),
        ('HTTPS://Example.COM/scoreboard', 'https://Example.COM/scoreboard/'),
        ('http://mirror.example.com', ''),
        ('https://localhost', ''),
        ('https://foo.localhost', ''),
        ('https://printer.local', ''),
        ('https://127.0.0.1', ''),
        ('https://10.1.2.3', ''),
        ('https://172.20.0.1', ''),
        ('https://192.168.0.10', ''),
        ('https://169.254.169.254', ''),
        ('https://2130706433', ''),
        ('https://0x7f000001', ''),
        ('https://[::1]', ''),
        ('https://[fe80::1]', ''),
        ('https://[fd00::1]', ''),
        ('https://[::ffff:127.0.0.1]', ''),
        ('https://intranet', ''),
        ('https://user:pw@example.com', ''),
    ]
    lines = []
    for url, want in cases:
        lines.append('    _assert(normalize_ncaa_base(%s) == %s, %s)' % (json.dumps(url), json.dumps(want), json.dumps('ncaa url ' + url)))
    code = (
        'load("college_sports_hub.star", "normalize_ncaa_base")\n'
        'load("render.star", "render")\n'
        'def _assert(cond, msg):\n'
        '    if not cond:\n'
        '        fail("ASSERT FAIL: " + msg)\n'
        'def main(config):\n' + '\n'.join(lines) + '\n'
        '    print("URL_ASSERTIONS_PASSED")\n'
        '    return render.Root(child = render.Text("ok"))\n'
    )
    rc, out, err, _ = run_star_test(code)
    if rc != 0 or 'URL_ASSERTIONS_PASSED' not in out:
        raise AssertionError(f'NCAA URL validation failed:\n{out}\n{err}')


def test_refresh_script():
    """Run tests/test_refresh.sh (env parsing, redaction, sport lists, file modes) with a fake pixlet."""
    script = ROOT / 'tests' / 'test_refresh.sh'
    r = subprocess.run(['bash', str(script)], capture_output=True, text=True)
    if r.returncode != 0:
        raise AssertionError(f'refresh.sh tests failed:\n{r.stdout}\n{r.stderr}')


def main():
    tests = [
        ("pixlet check, lint & refresh.sh syntax", test_lint_and_shell),
        ("Starlark fixture unit tests (ESPN + NCAA + DST + TBD + OT + paging)", test_unit_logic_starlark),
        ("Pixel-level layout, gap, icon & spoiler-free assertions", test_pixel_layouts_and_spoiler),
        ("Main entrypoint input validation (bad hex, bad tz, unknown team)", test_config_validation_live_bypass),
        ("NCAA mirror URL validation (https only, no local/private hosts)", test_ncaa_url_validation),
        ("refresh.sh hardening (env parsing, token redaction, sport lists)", test_refresh_script),
    ]
    failed = 0
    for name, fn in tests:
        try:
            fn()
            print(f"PASS  {name}")
        except Exception as e:
            failed += 1
            print(f"FAIL  {name}: {e}")
    print(f"\n{len(tests) - failed}/{len(tests)} test suites passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
