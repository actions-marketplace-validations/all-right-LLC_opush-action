#!/usr/bin/env bash
# shellcheck disable=SC2015,SC2016
# Runs scripts/notify.sh against the mock server with fake GitHub variables
# and checks each request. Usage: test/run-local.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
PORT="${PORT:-8765}"
SERVER="http://127.0.0.1:$PORT"
LOG="$WORK/requests.jsonl"
KEY="ABCDEFGHIJKLMNOPQRSTUV"

python3 "$ROOT/test/mock_server.py" "$PORT" "$LOG" &
MOCK_PID=$!
trap 'kill $MOCK_PID 2>/dev/null || true; rm -rf "$WORK"' EXIT
for _ in $(seq 1 50); do
  curl -s -o /dev/null "$SERVER/hb/ready" && break
  sleep 0.1
done
: >"$LOG"

cat >"$WORK/event.json" <<'EOF'
{"head_commit": {"message": "Fix \"quotes\" & <tags>\n\nMore details"}}
EOF

export GITHUB_SERVER_URL="https://github.com"
export GITHUB_REPOSITORY="all-right-LLC/demo"
export GITHUB_RUN_ID="123456"
export GITHUB_WORKFLOW="Deploy"
export GITHUB_SHA="0123456789abcdef0123456789abcdef01234567"
export GITHUB_REF_NAME="main"
export GITHUB_ACTOR="octocat"
export GITHUB_EVENT_PATH="$WORK/event.json"
export GITHUB_OUTPUT="$WORK/output"
export RUNNER_TEMP="$WORK"

FAILURES=0
pass() { echo "  ok   $1"; }
fail() { echo "  FAIL $1"; FAILURES=$((FAILURES + 1)); }

clear_inputs() {
  while IFS= read -r name; do unset "$name"; done < <(env | sed -n 's/^\(INPUT_[A-Z_]*\)=.*/\1/p')
  : >"$LOG"
  : >"$GITHUB_OUTPUT"
}

last() { tail -n 1 "$LOG"; }

# check NAME JQ_EXPRESSION: the expression must be true for the last request
check() {
  if last | jq -e "$2" >/dev/null; then pass "$1"; else fail "$1"; echo "       request: $(last)"; fi
}

run() { "${TEST_BASH:-bash}" "$ROOT/scripts/notify.sh" >"$WORK/stdout" 2>&1; }

echo "1. simple push"
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_TITLE='Deploy "done"' INPUT_BODY=$'line 1\nline 2 & $HOME `x`' \
  INPUT_LEVEL=passive INPUT_GROUP=deploys INPUT_SOUND=chime INPUT_ID=d-1 INPUT_ICON=https://e.com/i.png run
check "POST /push with device_key" '.method == "POST" and .path == "/push" and .json.device_key == "'"$KEY"'"'
check "text is escaped and kept exactly" '.json.title == "Deploy \"done\"" and .json.body == "line 1\nline 2 & $HOME `x`"'
check "other fields" '.json.level == "passive" and .json.group == "deploys" and .json.sound == "chime" and .json.id == "d-1" and .json.icon == "https://e.com/i.png"'
check "url defaults to the run" '.json.url == "https://github.com/all-right-LLC/demo/actions/runs/123456"'
check "no empty fields" '(.json | has("image") | not) and (.json | has("markdown") | not)'
check "json content type and user agent" '.content_type == "application/json" and .user_agent == "opush-action/1"'
if grep -q '"code": *200' "$GITHUB_OUTPUT"; then pass "response output"; else fail "response output"; fi
grep -q "::add-mask::$KEY" "$WORK/stdout" && pass "key is masked" || fail "key is masked"

echo "2. status: failure"
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_STATUS=failure run
check "title" '.json.title == "❌ Deploy failed"'
check "level timeSensitive" '.json.level == "timeSensitive"'
check "body has repo, ref, sha, commit, actor" '.json.body == "all-right-LLC/demo · main · 0123456\nFix \"quotes\" & <tags>\nby octocat"'

echo "3. status: success and cancelled, overrides"
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_STATUS=success INPUT_TITLE="Shipped" run
check "custom title kept, level active" '.json.title == "Shipped" and .json.level == "active"'
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_STATUS=cancelled INPUT_LEVEL=active INPUT_URL=none run
check "cancelled title, level override, no url" '.json.title == "⚪ Deploy was cancelled" and .json.level == "active" and (.json | has("url") | not)'

echo "4. full push URL as key"
clear_inputs
INPUT_KEY="$SERVER/prefix/$KEY" INPUT_SERVER="https://opu.sh" INPUT_BODY=hi run
check "server and prefix come from the URL" '.path == "/prefix/push" and .json.device_key == "'"$KEY"'"'

echo "5. team channel URL"
clear_inputs
INPUT_KEY="$SERVER/c/CHANNELKEY00000000000A" INPUT_TITLE="Ops" INPUT_BODY=hi run
check "POST /c/KEY without device_key" '.path == "/c/CHANNELKEY00000000000A" and (.json | has("device_key") | not) and .json.title == "Ops"'

echo "6. progress card"
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_LIVE=start INPUT_ID=deploy-7 INPUT_TITLE="Deploy api" INPUT_PROGRESS_STATUS=Building INPUT_PROGRESS=10 run
check "start" '.json == {"live":"start","id":"deploy-7","title":"Deploy api","status":"Building","progress":10,"device_key":"'"$KEY"'"}'
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_LIVE=update INPUT_ID=deploy-7 INPUT_PROGRESS=62.5 INPUT_PROGRESS_STATUS=Uploading run
check "update keeps progress a number" '.json.live == "update" and .json.progress == 62.5 and .json.status == "Uploading" and (.json | has("url") | not)'
clear_inputs
INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_LIVE=end INPUT_ID=deploy-7 INPUT_STATUS=failure run
check "end follows job status" '.json.live == "end" and .json.state == "failed" and (.json | has("level") | not)'

echo "7. heartbeat"
clear_inputs
INPUT_SERVER="$SERVER" INPUT_HEARTBEAT=CHECK0000000000000000A run
check "ok" '.method == "POST" and .path == "/hb/CHECK0000000000000000A" and .body == ""'
clear_inputs
INPUT_SERVER="$SERVER" INPUT_HEARTBEAT="$SERVER/hb/CHECK0000000000000000A" INPUT_HEARTBEAT_SIGNAL=fail INPUT_BODY="pg_dump: refused" run
check "fail with message, full URL" '.path == "/hb/CHECK0000000000000000A/fail" and .body == "pg_dump: refused"'
clear_inputs
INPUT_SERVER="$SERVER" INPUT_HEARTBEAT=CHECK0000000000000000A INPUT_HEARTBEAT_SIGNAL=start run
check "start" '.path == "/hb/CHECK0000000000000000A/start"'
grep -q '^ok$' "$GITHUB_OUTPUT" && pass "heartbeat response output" || fail "heartbeat response output"

echo "8. errors"
clear_inputs
if INPUT_KEY=BADKEY0000000000000000 INPUT_SERVER="$SERVER" INPUT_BODY=x run; then
  fail "bad key fails the step"
else
  grep -q '::error title=Opush::Opush returned HTTP 400: failed to get device token: device key not found' "$WORK/stdout" \
    && pass "bad key fails with the server message" || { fail "error message"; cat "$WORK/stdout"; }
fi
clear_inputs
if INPUT_SERVER="$SERVER" INPUT_BODY=x run; then fail "missing key fails"; else pass "missing key fails"; fi
clear_inputs
if INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_LIVE=update run; then fail "live without id fails"; else pass "live without id fails"; fi
clear_inputs
if INPUT_KEY="$KEY" INPUT_SERVER="$SERVER" INPUT_LIVE=update INPUT_ID=x INPUT_PROGRESS=101 run; then fail "progress 101 fails"; else pass "progress 101 fails"; fi
[ ! -s "$LOG" ] && pass "invalid input sends nothing" || fail "invalid input sends nothing"
clear_inputs
if INPUT_KEY="$KEY" INPUT_SERVER="http://127.0.0.1:1" INPUT_BODY=x run; then fail "unreachable server fails"; else pass "unreachable server fails"; fi

echo
if [ "$FAILURES" -eq 0 ]; then echo "All tests passed."; else echo "$FAILURES test(s) failed."; exit 1; fi
