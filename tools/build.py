#!/usr/bin/env python3
"""Assemble college_sports_hub.star from the template, icons and team table.

Usage:
  python3 tools/build.py                 # rebuild using existing tools/teams_table.txt
  python3 tools/build.py --refresh-teams # re-fetch ESPN team lists first
"""
import pathlib, subprocess, sys

here = pathlib.Path(__file__).resolve().parent
root = here.parent
refresh = "--refresh-teams" in sys.argv

tpl = (here / "college_sports_hub.star.in").read_text()
icons = subprocess.run(
    [sys.executable, str(here / "gen_icons.py")],
    capture_output=True, text=True, check=True,
).stdout.strip()
teams_file = here / "teams_table.txt"
if refresh or not teams_file.exists():
    res = subprocess.run(
        [sys.executable, str(here / "gen_teams.py")],
        capture_output=True, text=True, check=True,
    )
    teams_file.write_text(res.stdout)
    if res.stderr:
        sys.stderr.write(res.stderr)
teams = teams_file.read_text().strip("\n")
out = tpl.replace("@@ICONS@@", icons).replace("@@TEAMS@@", teams)
(root / "college_sports_hub.star").write_text(out)
print("wrote", root / "college_sports_hub.star", len(out), "bytes")
