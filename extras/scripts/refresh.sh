#!/bin/bash
# College Sports Hub: render on a Mac and push to a Tidbyt (stock firmware).
#
# - Renders with `pixlet render`; if the render is EMPTY (no game in window) the app is
#   removed from the rotation with `pixlet delete` instead of pushing a blank image.
# - launchd calls this every 60 seconds; the script self-throttles in 3 tiers:
#     live (game in progress / delayed / suspended): ~60 s  (CSH_INTERVAL_LIVE)
#     near (game starting within 2 h):               ~300 s (CSH_INTERVAL_NEAR)
#     idle (distant upcoming, final only, or empty): ~900 s (CSH_INTERVAL_IDLE)
# - Secrets come from ~/.config/tidbyt/env (TIDBYT_DEVICE_ID, TIDBYT_API_TOKEN).
#   TIDBYT_API_TOKEN is passed in the environment only to push and delete (never on argv,
#   and never to pixlet render). The env file is parsed as KEY=VALUE lines, never executed.
#   DRY_RUN=1 prints push/delete actions without pushing or mutating any state files.
#
# Optional settings in ~/.config/tidbyt/env (all have defaults):
#   CSH_TEAM=""                       (required: your school, e.g. "Duke")
#   CSH_TIMEZONE="America/Chicago"
#   CSH_MODE="per-sport"           per-sport (recommended) | combined
#   CSH_SPORTS="football mens_basketball baseball"
#   CSH_SOURCE="auto"              auto | espn | espn_scoreboard | ncaa
#   CSH_NCAA_API_URL=""             optional self-hosted ncaa-api base URL (blank = disabled)
#   CSH_HOURS_AHEAD=48             upcoming window (12/24/48/72/96)
#   CSH_HOURS_AFTER=48             finals window (12/24/48/72/96)
#   CSH_MAX_SCREENS=3              games per installation (1-3)
#   CSH_PAGE=1                     1 = games 1..N (default)
#   CSH_PAGE2_SPORTS="baseball"    also push page-2 installations (games N+1..2N)
#   CSH_USE_TEAM_COLOR="true"      true | false
#   CSH_ACCENT_COLOR="#4C6A92"     used when CSH_USE_TEAM_COLOR=false
#   CSH_SPOILER_MODE="off"         off | finals | all
set -uo pipefail
umask 077  # logs, state, markers and temp files stay private to this user

ENV_FILE="${TIDBYT_ENV_FILE:-$HOME/.config/tidbyt/env}"
[[ -f "$ENV_FILE" ]] || { echo "Missing $ENV_FILE" >&2; exit 1; }

stat_mode() {
  if [[ "$(uname -s)" == "Darwin" ]]; then stat -f %Lp "$1" 2>/dev/null; else stat -c %a "$1" 2>/dev/null; fi
}
stat_size() {
  if [[ "$(uname -s)" == "Darwin" ]]; then stat -f %z "$1" 2>/dev/null; else stat -c %s "$1" 2>/dev/null; fi
}
stat_mtime() {
  if [[ "$(uname -s)" == "Darwin" ]]; then stat -f %m "$1" 2>/dev/null; else stat -c %Y "$1" 2>/dev/null; fi
}

# Check the secrets file permissions (portable across macOS and Linux).
if [[ ! -O "$ENV_FILE" ]]; then
  echo "Refusing $ENV_FILE: it is not owned by the current user" >&2
  exit 1
fi
env_mode=$(stat_mode "$ENV_FILE" || echo "")
env_perm=$(( 8#${env_mode:-0} ))
if (( (env_perm & 8#022) != 0 )); then
  echo "Refusing $ENV_FILE: permissions $env_mode allow others to write it (run: chmod 600 \"$ENV_FILE\")" >&2
  exit 1
fi
if (( (env_perm & 8#044) != 0 )); then
  echo "Warning: $ENV_FILE has permissions $env_mode and is readable by others (recommend chmod 600)" >&2
fi

# Parse KEY=VALUE lines without executing anything. Optional "export " prefix, surrounding
# single or double quotes, blank lines and # comments are handled. Values are taken literally,
# so team names like Texas A&M or St. John's work quoted or unquoted.
load_env_file() {
  local line key val q
  while IFS= read -r line || [[ -n "$line" ]]; do
    line="${line%$'\r'}"
    line="${line#"${line%%[![:space:]]*}"}"
    [[ -z "$line" || "$line" == \#* ]] && continue
    if [[ "$line" =~ ^export[[:space:]]+(.*)$ ]]; then
      line="${BASH_REMATCH[1]}"
    fi
    [[ "$line" == *=* ]] || { echo "Warning: ignoring malformed line in $ENV_FILE" >&2; continue; }
    key="${line%%=*}"
    val="${line#*=}"
    key="${key%"${key##*[![:space:]]}"}"
    if [[ ! "$key" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]]; then
      echo "Warning: ignoring malformed key in $ENV_FILE" >&2
      continue
    fi
    case "$key" in
      TIDBYT_*|CSH_*|PIXLET) ;;
      *) continue ;;  # only Tidbyt and College Sports Hub settings are loaded
    esac
    val="${val#"${val%%[![:space:]]*}"}"
    q="${val:0:1}"
    if [[ "$q" == '"' || "$q" == "'" ]]; then
      val="${val:1}"
      if [[ "$val" == *"$q"* ]]; then
        val="${val%"$q"*}"  # up to the LAST matching quote, so a value like 'St. John's' keeps its apostrophe
      else
        echo "Warning: unterminated quote for $key in $ENV_FILE" >&2
      fi
    else
      if [[ "$val" =~ ^(.*[^[:space:]])[[:space:]]+#.*$ ]]; then
        val="${BASH_REMATCH[1]}"  # trailing " # comment"
      fi
      val="${val%"${val##*[![:space:]]}"}"
    fi
    printf -v "$key" '%s' "$val"
  done < "$ENV_FILE"
}
load_env_file
: "${TIDBYT_DEVICE_ID:?Set TIDBYT_DEVICE_ID in $ENV_FILE}"
: "${TIDBYT_API_TOKEN:?Set TIDBYT_API_TOKEN in $ENV_FILE}"
# Keep TIDBYT_API_TOKEN as a plain (unexported) shell variable so pixlet render never sees it.
# Only push and delete receive it, via a per-command environment prefix.
export -n TIDBYT_API_TOKEN 2>/dev/null || true

APP_DIR="${CSH_APP_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
STAR="$APP_DIR/college_sports_hub.star"
TEAM="${CSH_TEAM:-}"
TZ_NAME="${CSH_TIMEZONE:-America/Chicago}"
MODE="${CSH_MODE:-per-sport}"
SPORTS="${CSH_SPORTS:-football mens_basketball baseball}"
SOURCE="${CSH_SOURCE:-auto}"
NCAA_API_URL="${CSH_NCAA_API_URL:-}"
HOURS_AHEAD="${CSH_HOURS_AHEAD:-48}"
HOURS_AFTER="${CSH_HOURS_AFTER:-48}"
MAX_SCREENS="${CSH_MAX_SCREENS:-3}"
DEFAULT_PAGE="${CSH_PAGE:-1}"
PAGE2_SPORTS="${CSH_PAGE2_SPORTS:-}"
USE_TEAM_COLOR="${CSH_USE_TEAM_COLOR:-true}"
ACCENT_COLOR="${CSH_ACCENT_COLOR:-#4C6A92}"
SPOILER_MODE="${CSH_SPOILER_MODE:-off}"
INTERVAL_LIVE="${CSH_INTERVAL_LIVE:-60}"
REPUSH_SECS="${CSH_REPUSH_SECS:-21600}"  # re-push unchanged screens every 6 h as a safety net
file_hash() {
  if command -v shasum >/dev/null 2>&1; then shasum -a 256 "$1" | cut -d' ' -f1
  elif command -v sha256sum >/dev/null 2>&1; then sha256sum "$1" | cut -d' ' -f1
  else echo ""; fi
}
INTERVAL_NEAR="${CSH_INTERVAL_NEAR:-300}"
INTERVAL_IDLE="${CSH_INTERVAL_IDLE:-900}"
PIXLET="${PIXLET:-pixlet}"
STATE="${CSH_STATE_DIR:-$HOME/.cache/tidbyt}"
DRY="${DRY_RUN:-0}"
mkdir -p "$STATE"

command -v "$PIXLET" >/dev/null 2>&1 || { echo "pixlet not found. brew install tidbyt/tidbyt/pixlet"; exit 1; }

# redact: replace the device ID and API token with placeholders (literal match, not a glob).
redact() {
  local s="$1" nl=$'\n'
  s="${s//"$nl"/ }"
  [[ -n "${TIDBYT_DEVICE_ID:-}" ]] && s="${s//"$TIDBYT_DEVICE_ID"/<device>}"
  [[ -n "${TIDBYT_API_TOKEN:-}" ]] && s="${s//"$TIDBYT_API_TOKEN"/<token>}"
  printf '%s' "${s:0:240}"
}
log() { echo "$(date '+%Y-%m-%d %H:%M:%S %Z') $(redact "$*")"; }
warn() { echo "$(redact "$*")" >&2; }

# ---- trim unbounded launchd logs (>1 MB) -----------------------------------------
trim_log() {
  local f="$1"
  [[ -f "$f" ]] || return 0
  local sz
  sz=$(stat_size "$f" || echo 0)
  if (( sz > 1048576 )); then
    tail -n 2000 "$f" > "$f.tmp" && mv "$f.tmp" "$f"
  fi
}
trim_log "$HOME/Library/Logs/tidbyt-collegesportshub.log"
trim_log "$HOME/Library/Logs/tidbyt-collegesportshub.err"

# ---- concurrency lock (prevents overlapping launchd / manual runs) ---------------
LOCKDIR="$STATE/csh.lock"
if ! mkdir "$LOCKDIR" 2>/dev/null; then
  # Clear stale lock older than 10 minutes
  lock_mtime=$(stat_mtime "$LOCKDIR" || echo 0)
  now_lock=$(date +%s)
  if (( now_lock - lock_mtime > 600 )); then
    rmdir "$LOCKDIR" 2>/dev/null || rm -rf "$LOCKDIR"
    mkdir "$LOCKDIR" 2>/dev/null || exit 0
  else
    exit 0
  fi
fi
WORKDIR=$(mktemp -d "${TMPDIR:-/tmp}/csh.XXXXXX")
cleanup() {
  rm -rf "$WORKDIR"
  rmdir "$LOCKDIR" 2>/dev/null || true
}
trap cleanup EXIT

# ---- 3-tier self-throttle (live=60s, near=300s, idle=900s) -----------------------
now=$(date +%s)
last=$(cat "$STATE/csh.lastrun" 2>/dev/null || echo 0)
prev_tier=$(cat "$STATE/csh.tier" 2>/dev/null || echo "")
if [[ -z "$prev_tier" ]]; then
  if ls "$STATE"/collegesportshub*.pushed >/dev/null 2>&1; then
    prev_tier="near"
  else
    prev_tier="idle"
  fi
fi
case "$prev_tier" in
  live) interval="$INTERVAL_LIVE"; slack=10 ;;
  near) interval="$INTERVAL_NEAR"; slack=20 ;;
  *)    interval="$INTERVAL_IDLE"; slack=30 ;;
esac
if [[ "${FORCE:-0}" != "1" ]] && (( now - last < interval - slack )); then
  exit 0
fi

short_id() {
  case "$1" in
    football) echo fb ;;
    mens_basketball) echo mbb ;;
    womens_basketball) echo wbb ;;
    baseball) echo bsb ;;
    softball) echo sb ;;
    *) echo "$1" ;;
  esac
}

# Track highest-urgency tier observed across all rendered installations this run.
RUN_TIER="idle"
RUN_OK=0
ACTIVE_IDS=""
LAST_USED_SOURCE=""

promote_tier() {
  local st="$1"
  case "$st" in
    live) RUN_TIER="live" ;;
    near) [[ "$RUN_TIER" != "live" ]] && RUN_TIER="near" ;;
  esac
}

# render_one <out_file> <source> <page> <toggles...>
render_one() {
  local out="$1" src="$2" pg="$3"
  shift 3
  local errf="$WORKDIR/render.err"
  local outf="$WORKDIR/render.out"
  local args=(
    team="$TEAM"
    timezone="$TZ_NAME"
    hours_ahead="$HOURS_AHEAD"
    hours_after="$HOURS_AFTER"
    max_screens="$MAX_SCREENS"
    page="$pg"
    use_team_color="$USE_TEAM_COLOR"
    accent_color="$ACCENT_COLOR"
    spoiler_mode="$SPOILER_MODE"
    data_source="$src"
    ncaa_api_url="$NCAA_API_URL"
    no_live_bust=true
    emit_state=true
    "$@"
  )
  rm -f "$out" "$errf" "$outf"
  if "$PIXLET" render "$STAR" "${args[@]}" -o "$out" >"$outf" 2>"$errf"; then
    local st_line
    st_line=$(grep -o 'CSH_STATE=[a-z]*' "$outf" "$errf" 2>/dev/null | head -n 1 | cut -d= -f2 || true)
    [[ -n "$st_line" ]] && promote_tier "$st_line"
    return 0
  fi
  local first_err
  first_err=$(redact "$(head -n 3 "$errf" 2>/dev/null)")
  log "render error (source=$src, page=$pg): ${first_err:-unknown error}"
  return 1
}

# update <installation-id> <page> <source> <sport toggles...>
update() {
  local id="$1" pg="$2" src="$3"
  shift 3
  local out="$WORKDIR/$id.webp"
  local marker="$STATE/$id.pushed"
  ACTIVE_IDS="$ACTIVE_IDS|$id|"
  LAST_USED_SOURCE="$src"

  if ! render_one "$out" "$src" "$pg" "$@"; then
    # Retry straight against NCAA mirror only when SOURCE=auto and an NCAA URL is configured.
    if [[ "$src" == "auto" && -n "$NCAA_API_URL" ]]; then
      log "$id: primary render failed, retrying with NCAA mirror"
      LAST_USED_SOURCE="ncaa"
      if ! render_one "$out" "ncaa" "$pg" "$@"; then
        log "$id: all sources failed; leaving Tidbyt unchanged"
        return 1
      fi
    else
      log "$id: render failed; leaving Tidbyt unchanged"
      return 1
    fi
  fi

  RUN_OK=1
  if [[ -s "$out" ]]; then
    # Push only when the screen changed (or every CSH_REPUSH_SECS as a safety net).
    local new_hash old_hash="" marker_age=999999
    new_hash=$(file_hash "$out")
    if [[ -f "$marker" ]]; then
      old_hash=$(cat "$marker" 2>/dev/null || true)
      marker_age=$(( $(date +%s) - $(stat_mtime "$marker" || echo 0) ))
    fi
    if [[ -n "$new_hash" && "$new_hash" == "$old_hash" && "$marker_age" -lt "$REPUSH_SECS" ]]; then
      log "$id: unchanged, skipped push"
      return 0
    fi
    if [[ "$DRY" == "1" ]]; then
      echo "DRY_RUN: $PIXLET push --background --installation-id $id <device> $out"
    else
      local push_err
      if push_err=$(TIDBYT_API_TOKEN="$TIDBYT_API_TOKEN" "$PIXLET" push --background --installation-id "$id" "$TIDBYT_DEVICE_ID" "$out" 2>&1); then
        printf '%s' "$new_hash" > "$marker"
        log "$id: pushed"
      else
        log "$id: push failed: $(redact "$push_err")"
        return 1
      fi
    fi
  else
    # Empty render (0-byte file) = nothing in window: remove from rotation if previously pushed.
    if [[ -f "$marker" ]]; then
      delete_installation "$id" "no game in window, removed from rotation"
    fi
  fi
  return 0
}

delete_installation() {
  local id="$1" reason="$2"
  local marker="$STATE/$id.pushed"
  if [[ "$DRY" == "1" ]]; then
    echo "DRY_RUN: $PIXLET delete <device> $id ($reason)"
    return 0
  fi
  local del_err
  if del_err=$(TIDBYT_API_TOKEN="$TIDBYT_API_TOKEN" "$PIXLET" delete "$TIDBYT_DEVICE_ID" "$id" 2>&1); then
    rm -f "$marker"
    log "$id: $reason"
  elif echo "$del_err" | grep -iqE "404|not found"; then
    rm -f "$marker"
    log "$id: already absent on device (404), cleared stale marker"
  else
    log "$id: delete failed: $(redact "$del_err")"
  fi
}

KNOWN_SPORTS="football mens_basketball baseball womens_basketball softball"

# Split a sport list on whitespace/commas without glob expansion; keep only known sports, drop duplicates.
# Result is a space-separated string of validated names.
parse_sports() {
  local raw="$1" w out=""
  local -a words=()
  raw="${raw//,/ }"
  set -f
  read -ra words <<< "$raw"
  set +f
  for w in ${words[@]+"${words[@]}"}; do
    if has_word "$w" "$KNOWN_SPORTS"; then
      has_word "$w" "$out" || out="${out:+$out }$w"
    else
      warn "ignoring unknown sport in settings"
    fi
  done
  printf '%s' "$out"
}

has_word() {
  local needle="$1" haystack="$2" w
  local -a words=()
  set -f
  read -ra words <<< "$haystack"
  set +f
  for w in ${words[@]+"${words[@]}"}; do
    [[ "$w" == "$needle" ]] && return 0
  done
  return 1
}

FAILS=0
all_off=(football=false mens_basketball=false baseball=false womens_basketball=false softball=false)
SPORT_LIST=$(parse_sports "$SPORTS")
PAGE2_LIST=$(parse_sports "$PAGE2_SPORTS")

if [[ "$MODE" == "combined" ]]; then
  toggles=("${all_off[@]}")
  for s in $SPORT_LIST; do toggles+=("$s=true"); done
  update "collegesportshub" "$DEFAULT_PAGE" "$SOURCE" "${toggles[@]}" || FAILS=$((FAILS+1))
  if [[ -n "$PAGE2_LIST" ]]; then
    # Render page 2 immediately after page 1 using the same source to minimize page drift.
    update "collegesportshubp2" 2 "${LAST_USED_SOURCE:-$SOURCE}" "${toggles[@]}" || FAILS=$((FAILS+1))
  fi
else
  for s in $SPORT_LIST; do
    sid="collegesportshub$(short_id "$s")"
    update "$sid" "$DEFAULT_PAGE" "$SOURCE" "${all_off[@]}" "$s=true" || FAILS=$((FAILS+1))
    if has_word "$s" "$PAGE2_LIST"; then
      update "${sid}p2" 2 "${LAST_USED_SOURCE:-$SOURCE}" "${all_off[@]}" "$s=true" || FAILS=$((FAILS+1))
    fi
  done
  # Handle any sport listed in CSH_PAGE2_SPORTS that wasn't in CSH_SPORTS.
  for s in $PAGE2_LIST; do
    if ! has_word "$s" "$SPORT_LIST"; then
      update "collegesportshub$(short_id "$s")p2" 2 "$SOURCE" "${all_off[@]}" "$s=true" || FAILS=$((FAILS+1))
    fi
  done
fi

# ---- orphan cleanup: remove any previously pushed IDs no longer in current config -
for marker in "$STATE"/collegesportshub*.pushed; do
  [[ -f "$marker" ]] || continue
  old_id=$(basename "$marker" .pushed)
  if [[ "$ACTIVE_IDS" != *"|$old_id|"* ]]; then
    delete_installation "$old_id" "orphaned installation removed after config change"
  fi
done

# Only advance throttle timestamp and tier when at least one sport rendered cleanly (and not DRY_RUN).
if [[ "$DRY" != "1" && "$RUN_OK" == "1" ]]; then
  echo "$now" > "$STATE/csh.lastrun"
  echo "$RUN_TIER" > "$STATE/csh.tier"
fi

if [[ "$FAILS" -gt 0 ]]; then
  log "run finished with $FAILS failed installation(s)"
  exit 1
fi
exit 0
