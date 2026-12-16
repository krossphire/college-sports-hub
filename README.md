# College Sports Hub

A game-day card for any NCAA Division I college team, built for Tidbyt and other Pixlet-based 64x32 LED displays.

Pick your school and your sports. The app shows each game from 48 hours before the start until 48 hours after the final, then hides itself when there is nothing to show, so it never takes a turn in your rotation on a quiet day.

![Duke upcoming game and recent final](previews/preview_duke_live.png)

*Live ESPN data for Duke, rendered Dec 16, 2026. The two screens alternate.*

## Features

- **Any Division I school.** A searchable team picker lists all 365 D1 schools.
- **Five sports.** Football, men's basketball, and baseball are on by default. Women's basketball and softball are optional.
- **Upcoming games** show the matchup (with AP ranks), the start time in your time zone, the day and date, and the TV or streaming service. The header tag reads TODAY, TMRW, or the weekday.
- **Live games** show both scores, the period and clock, and the situation: down and distance plus a possession dot for football, count, outs and runners for baseball, and the bonus for basketball.
- **Finals** show the final score, WIN or LOSS (with /OT or extra innings), and the game date.
- **Spoiler-free mode** can hide final scores, or live and final scores.
- **Big, readable text.** Text gets almost all of the space. Nothing scrolls sideways.
- **Team colors.** The header uses your school's primary color, with guards so very dark or very light colors stay readable.
- **Up to 3 games per screen cycle**, shared across your selected sports. A second copy of the app set to Page 2 shows games 4 to 6.
- **Hides when idle.** When no game is in the window, the app returns nothing and the display skips it.

| Upcoming | Live football | Live baseball |
|---|---|---|
| ![Alabama upcoming](previews/preview_alabama_live.png) | ![Sample live football](previews/SAMPLE_live_football_down_dist.png) | ![Sample live baseball](previews/SAMPLE_live_baseball_outs_runners.png) |

| Overtime basketball | Spoiler-free | Page 2 of a busy weekend |
|---|---|---|
| ![Sample overtime basketball](previews/SAMPLE_ot_basketball_clock_bonus.png) | ![Sample spoiler-free](previews/SAMPLE_spoiler_free_finals_and_live.png) | ![Sample paging](previews/SAMPLE_paging_5games_page2.png) |

Images marked "Sample" use made-up game data to show a layout. The others are live data rendered on Dec 16, 2026.

Before you pick a team, the app shows this reminder:

![Pick your team in settings](previews/preview_pick_team.png)

## Install

**Tidbyt (stock firmware) or Tronbyt:** once the app is accepted into a catalog, add it from that catalog and choose your team in its settings. Until then, you can run it as a custom app:

- **Tronbyt server:** upload `college_sports_hub.star` as a custom app, or point your server at your own apps folder.
- **Tidbyt with Pixlet:** render and push it yourself:

```bash
pixlet render college_sports_hub.star team=Duke timezone=America/New_York -o csh.webp
pixlet push --installation-id collegesportshub <DEVICE_ID> csh.webp
```

Pixlet reads your API token from the `TIDBYT_API_TOKEN` environment variable. A pushed image does not refresh by itself, so push again on a schedule (for example every 5 minutes) or use a catalog install, which the server refreshes for you. `extras/` has an optional macOS launchd setup that does this and removes the app from the rotation when nothing is showing.

**Preview locally:**

```bash
pixlet serve college_sports_hub.star
```

## Settings

| Setting | Default | What it does |
|---|---|---|
| College team | *(none: shows "Pick your team")* | Search and pick any Division I school. |
| Football / Men's basketball / Baseball | on | Which sports to include. |
| Women's basketball / Softball | off | Optional extra sports. |
| Time zone | Auto (device time zone) | Used for start times. Falls back to America/Chicago if the device has no zone. |
| Spoiler-free mode | Off | Hide final scores, or hide live and final scores. |
| Use team color | on | Header uses the school's primary color. Turn off to pick a custom header color. |
| Custom header color | #4C6A92 | Only shown when team color is off. |
| Advanced settings | off | Reveals the options below. |
| Hours ahead / Hours after | 48 / 48 | Window before start and after the end (12 to 96 hours). |
| Max screens | 3 | Games per cycle, 1 to 3 (the animation stays under 15 seconds). |
| Page | 1 | Page 2 shows games 4 to 6 and hides when there are 3 or fewer. |
| Data source | Auto | Auto, ESPN schedule only, ESPN scoreboard only, or NCAA mirror only. |
| NCAA mirror URL | *(blank)* | Optional base URL of a self-hosted ncaa-api instance, used only as a last fallback. Must be an `https://` URL on a public host; blank, `http://`, localhost, and private or link-local addresses disable the mirror. |

## Data sources and attribution

- **ESPN** public site endpoints (`site.api.espn.com`): the team schedule is the main source, and the filtered scoreboard is the fallback. These endpoints are undocumented and not officially supported by ESPN, so they can change without notice. Responses are cached (10 minutes for schedules, 30 seconds for a live refresh, 1 to 10 minutes for scoreboards).
- **NCAA mirror (optional):** only used if you enter a URL for your own ncaa-api instance. Nothing third-party is contacted by default.
- No API keys are needed.
- Team names, colors, and abbreviations come from ESPN's public team lists. Team names and logos are trademarks of their schools; this app draws small generic sport icons, not school logos.
- Not affiliated with ESPN, the NCAA, or any school.

## Limits

- Division I only. Some smaller D1 programs may have thinner ESPN data.
- Start times that ESPN has not set show as TIME TBD.
- Game end times are estimated when the feed does not give them (about 4 hours for football and baseball, 3 hours for basketball and softball).
- Designed for 64x32 displays. 2x (128x64) and square (64x64) layouts are not supported or tested.
- With 3 screens, each screen shows for about 5 seconds. If your device shows each app for less than 15 seconds, set Max screens to 2.
- If ESPN is down and no NCAA mirror is set, the app shows nothing until ESPN recovers.

## Development

```bash
python3 tools/build.py        # rebuild college_sports_hub.star from tools/
python3 tools/test_app.py     # pixlet check, lint, fixture tests, pixel checks
pixlet check .
pixlet lint -r .
```

Tested with Pixlet v0.34.0.

## License

Apache License 2.0. See [LICENSE](LICENSE).

Copyright 2026 Andrew Holmes.
