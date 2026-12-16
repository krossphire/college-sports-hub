#!/bin/bash
# Tests for extras/scripts/refresh.sh hardening (CSH-02, CSH-03, CSH-04, CSH-06).
# Uses a fake pixlet that records its arguments and environment; nothing is pushed anywhere.
# The fake credentials below are made-up test values, not real ones.
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
SCRIPT="$HERE/../extras/scripts/refresh.sh"
TMP=$(mktemp -d "${TMPDIR:-/tmp}/csh_refresh_test.XXXXXX")
trap 'rm -rf "$TMP"' EXIT
PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "PASS  $1"; }
bad()  { FAIL=$((FAIL+1)); echo "FAIL  $1"; }
check(){ if eval "$2"; then ok "$1"; else bad "$1"; fi; }

FAKE_DEV="testdevice123"
FAKE_TOK="faketokenABC456"

mkdir -p "$TMP/bin" "$TMP/home"
cat > "$TMP/bin/pixlet" <<'EOF'
#!/bin/bash
# fake pixlet: log subcommand, args, and whether the token is in the environment
cmd="$1"; shift
{
  printf 'CMD=%s' "$cmd"
  for a in "$@"; do printf ' ARG=[%s]' "$a"; done
  if [[ -n "${TIDBYT_API_TOKEN:-}" ]]; then printf ' TOKEN_IN_ENV=yes'; else printf ' TOKEN_IN_ENV=no'; fi
  printf '\n'
} >> "$FAKE_LOG"
out=""
prev=""
for a in "$@"; do [[ "$prev" == "-o" ]] && out="$a"; prev="$a"; done
case "$cmd" in
  render)
    if [[ "${FAKE_RENDER_FAIL:-0}" == "1" ]]; then
      echo "render error near ${TIDBYT_DEVICE_ID:-nodev} token=${TIDBYT_API_TOKEN:-notoken}" >&2
      exit 1
    fi
    printf 'fakewebp' > "$out"
    echo "CSH_STATE=idle"
    ;;
  push|delete)
    if [[ "${FAKE_PUSH_FAIL:-0}" == "1" ]]; then
      echo "HTTP 401 for device $FAKE_DEV_ECHO: Authorization: Bearer $FAKE_TOK_ECHO" >&2
      exit 1
    fi
    ;;
esac
exit 0
EOF
chmod +x "$TMP/bin/pixlet"

run() {  # run <envfile> [extra env...]
  local envf="$1"; shift
  : > "$TMP/pixlet.log"
  rm -rf "$TMP/state"
  env -i PATH="$TMP/bin:/usr/bin:/bin" HOME="$TMP/home" TMPDIR="$TMP" \
    TIDBYT_ENV_FILE="$envf" CSH_STATE_DIR="$TMP/state" FORCE=1 FAKE_LOG="$TMP/pixlet.log" \
    FAKE_DEV_ECHO="$FAKE_DEV" FAKE_TOK_ECHO="$FAKE_TOK" "$@" bash "$SCRIPT" > "$TMP/out" 2> "$TMP/err"
  RC=$?
}
team_args() { grep '^CMD=render' "$TMP/pixlet.log" | grep -o 'ARG=\[team=[^]]*\]' | sort -u | tr '\n' ';'; }

base_env() {  # base_env <file> <team line>
  printf 'TIDBYT_DEVICE_ID=%s\nTIDBYT_API_TOKEN=%s\n%s\n' "$FAKE_DEV" "$FAKE_TOK" "$2" > "$1"
  chmod 600 "$1"
}

# ---- CSH-02: team names with shell metacharacters, quoted or unquoted ----
base_env "$TMP/e1" 'CSH_TEAM=Texas A&M';            run "$TMP/e1"; check "unquoted Texas A&M (rc=$RC)" '[[ $RC == 0 && "$(team_args)" == "ARG=[team=Texas A&M];" ]]'
base_env "$TMP/e2" 'CSH_TEAM="Texas A&M"';          run "$TMP/e2"; check "double-quoted Texas A&M" '[[ $RC == 0 && "$(team_args)" == "ARG=[team=Texas A&M];" ]]'
base_env "$TMP/e3" "CSH_TEAM=St. John's";           run "$TMP/e3"; check "unquoted St. John's (rc=$RC)" '[[ $RC == 0 && "$(team_args)" == "ARG=[team=St. John'"'"'s];" ]]'
base_env "$TMP/e4" "CSH_TEAM='St. John's'";           run "$TMP/e4"; check "single-quoted St. John's" '[[ $RC == 0 && "$(team_args)" == "ARG=[team=St. John'"'"'s];" ]]'
base_env "$TMP/e5" 'export CSH_TEAM="Duke" # my school'; run "$TMP/e5"; check "export prefix, quotes, trailing comment" '[[ $RC == 0 && "$(team_args)" == "ARG=[team=Duke];" ]]'
base_env "$TMP/e6" 'CSH_TEAM=$(touch '"$TMP"'/pwned)'; run "$TMP/e6"
check "command substitution in value is not executed" '[[ ! -e "$TMP/pwned" ]]'
printf 'TIDBYT_DEVICE_ID=%s\nTIDBYT_API_TOKEN=%s\ntouch %s/pwned3\nCSH_TEAM=Duke\n' "$FAKE_DEV" "$FAKE_TOK" "$TMP" > "$TMP/e7"; chmod 600 "$TMP/e7"
run "$TMP/e7"; check "non KEY=VALUE line is not executed" '[[ $RC == 0 && ! -e "$TMP/pwned3" ]]'

# ---- env file permissions ----
base_env "$TMP/e8" 'CSH_TEAM=Duke'; chmod 644 "$TMP/e8"; run "$TMP/e8"
check "warns when env file is readable by others" '[[ $RC == 0 && "$(cat "$TMP/err")" == *"readable by others"* ]]'
base_env "$TMP/e9" 'CSH_TEAM=Duke'; chmod 666 "$TMP/e9"; run "$TMP/e9"
check "refuses env file writable by others" '[[ $RC != 0 && ! -s "$TMP/pixlet.log" ]]'
base_env "$TMP/e10" 'CSH_TEAM=Duke'; run "$TMP/e10"
check "no permission warning for mode 600" '[[ "$(cat "$TMP/err")" != *"readable by others"* ]]'

# ---- CSH-03: token not passed to render; token and device redacted from errors ----
base_env "$TMP/e11" 'CSH_TEAM=Duke'; run "$TMP/e11"
check "render runs without the API token in its environment" 'grep -q "^CMD=render.*TOKEN_IN_ENV=no" "$TMP/pixlet.log" && ! grep -q "^CMD=render.*TOKEN_IN_ENV=yes" "$TMP/pixlet.log"'
check "push receives the API token in its environment" 'grep -q "^CMD=push.*TOKEN_IN_ENV=yes" "$TMP/pixlet.log"'
run "$TMP/e11" FAKE_PUSH_FAIL=1
check "push failure is logged" 'grep -q "push failed" "$TMP/out"'
check "push error log hides the API token" '! grep -q "$FAKE_TOK" "$TMP/out" "$TMP/err"'
check "push error log hides the device ID" '! grep -q "$FAKE_DEV" "$TMP/out" "$TMP/err"'
check "push error log shows placeholders" 'grep -q "<token>" "$TMP/out" && grep -q "<device>" "$TMP/out"'
run "$TMP/e11" FAKE_RENDER_FAIL=1
check "render error log hides token and device ID" '! grep -q "$FAKE_TOK" "$TMP/out" "$TMP/err" && ! grep -q "$FAKE_DEV" "$TMP/out" "$TMP/err"'

# ---- CSH-04: sport lists ----
base_env "$TMP/e12" 'CSH_TEAM=Duke'; printf 'CSH_SPORTS="football, ../../evil baseball *"\n' >> "$TMP/e12"; run "$TMP/e12"
ids=$(grep '^CMD=render' "$TMP/pixlet.log" | grep -c 'ARG=\[football=true\]')
check "sport list: known sports kept, unknown/path entries dropped" '[[ $ids == 1 ]] && grep -q "ARG=\[baseball=true\]" "$TMP/pixlet.log" && ! grep -q "evil" "$TMP/pixlet.log" && ! ls "$TMP/state" | grep -q evil'
check "sport list: comma-separated values are split" '[[ $(grep -c "^CMD=render" "$TMP/pixlet.log") == 2 ]]'

# ---- CSH-06: private file modes ----
base_env "$TMP/e13" 'CSH_TEAM=Duke'; run "$TMP/e13"
check "state dir and markers are private (umask 077)" '[[ "$(stat -c %a "$TMP/state")" == 700 ]] && ! find "$TMP/state" -type f -perm /077 | grep -q .'

echo
echo "$PASS passed, $FAIL failed"
[[ $FAIL == 0 ]]
