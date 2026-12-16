# Changelog

All notable changes to College Sports Hub are listed here.

## [1.0.1] - 2026-12-16

Security hardening from a review. No change to how games are shown.

### Security
- The optional NCAA mirror URL must now be an `https://` URL on a public host. Plain `http://`, localhost, loopback, private, and link-local addresses are ignored, which disables the mirror.
- `extras/scripts/refresh.sh` reads `~/.config/tidbyt/env` as plain `KEY=VALUE` lines instead of running it as shell code. Team names such as Texas A&M and St. John's now work quoted or unquoted.
- The script warns if the env file is readable by others, and refuses to run if it is writable by others or owned by another user.
- Error logs now hide the Tidbyt API token as well as the device ID. The token is passed only to `pixlet push` and `pixlet delete`, not to `pixlet render`.
- Sport lists are split without glob expansion, and unknown sport names are ignored.
- The launchd example sets `Umask` 63 (0077), and the script sets `umask 077`, so logs and state files are private to your user.
- `tools/gen_teams.py` escapes ESPN fields before writing the embedded team table.
- `tools/gen_icons.py --debug` writes to a private temporary folder instead of predictable `/tmp` paths.

### Removed
- `PUBLISH_COMMANDS.md`, an internal release-prep note.

### Tests
- Added `tests/test_refresh.sh` and NCAA mirror URL checks to `tools/test_app.py`.

## [1.0.0] - 2026-12-16

First public release.

Licensed under Apache-2.0.

### Added
- Game-day card for any NCAA Division I school: football, men's basketball, and baseball, plus optional women's basketball and softball.
- Upcoming, live, and final screens, with live situation details for football, baseball, and basketball.
- Spoiler-free modes, team colors with contrast guards, configurable 12 to 96 hour windows, and paging for busy weekends.
- Automatic fallback from the ESPN team schedule to the ESPN scoreboard, plus an optional self-hosted NCAA mirror.
- Hides itself when no game is in the window.

### Changed for public release
- No default school. A fresh install shows "Pick your team in settings" instead of Arkansas.
- Default custom header color is a neutral blue-gray (#4C6A92) instead of Arkansas cardinal.
- Manifest name kept as "College Sports" (catalog limit is under 17 characters); added `category: sports` and tags for Tronbyt.
