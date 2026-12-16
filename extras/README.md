# Optional: macOS push setup (stock Tidbyt firmware)

These files are only needed if you push the app yourself with Pixlet instead of
installing it from a catalog. Catalog installs are refreshed by the server.

- `scripts/refresh.sh`: renders the app and pushes it, or removes it from the
  rotation when nothing is showing. It polls faster during live games.
- `launchd/com.example.tidbyt.collegesportshub.plist`: runs the script every 60 seconds.

Setup:
1. Put your Tidbyt device ID and API token in `~/.config/tidbyt/env` (chmod 600):

       TIDBYT_DEVICE_ID=...
       TIDBYT_API_TOKEN=...

   Set `CSH_TEAM` to your school (for example `CSH_TEAM="Duke"`). Optional: `CSH_TIMEZONE`, `CSH_SPORTS`, and more (see the script header).
2. Edit the plist and replace every `YOUR_HOME` with your home folder.
3. Copy the plist to `~/Library/LaunchAgents/` and load it:

       launchctl load ~/Library/LaunchAgents/com.example.tidbyt.collegesportshub.plist

4. Test without pushing: `DRY_RUN=1 FORCE=1 extras/scripts/refresh.sh`
