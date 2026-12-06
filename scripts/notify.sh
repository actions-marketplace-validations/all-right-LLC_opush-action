#!/usr/bin/env bash
# Opush Notify: send a push, update a progress card, or report a heartbeat.
#
# Inputs come from INPUT_* environment variables (set by action.yml).
# Needs only bash, curl and jq, which GitHub-hosted runners provide.
set -euo pipefail

USER_AGENT="opush-action/1"

die() {
  echo "::error title=Opush::$*"
  exit 1
}

trim() {
  local s="$1"
  s="${s#"${s%%[![:space:]]*}"}"
  s="${s%"${s##*[![:space:]]}"}"
  printf '%s' "$s"
}

command -v curl >/dev/null || die "curl is not installed on this runner"
command -v jq >/dev/null || die "jq is not installed on this runner"

KEY="$(trim "${INPUT_KEY:-}")"
SERVER="$(trim "${INPUT_SERVER:-}")"
SERVER="${SERVER:-https://opu.sh}"
SERVER="${SERVER%/}"
HEARTBEAT="$(trim "${INPUT_HEARTBEAT:-}")"
HEARTBEAT_SIGNAL="$(trim "${INPUT_HEARTBEAT_SIGNAL:-}")"
HEARTBEAT_SIGNAL="${HEARTBEAT_SIGNAL:-ok}"
JOB_STATUS="$(trim "${INPUT_STATUS:-}")"
JOB_STATUS="$(printf '%s' "$JOB_STATUS" | tr '[:upper:]' '[:lower:]')"
LIVE="$(trim "${INPUT_LIVE:-}")"
LIVE="$(printf '%s' "$LIVE" | tr '[:upper:]' '[:lower:]')"

[ -n "$KEY" ] && echo "::add-mask::$KEY"
[ -n "$HEARTBEAT" ] && echo "::add-mask::$HEARTBEAT"

TMP_DIR="$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/opush.XXXXXX")"
trap 'rm -rf "$TMP_DIR"' EXIT
REQUEST_FILE="$TMP_DIR/request"
RESPONSE_FILE="$TMP_DIR/response"

set_output() {
  local name="$1" value="$2" delim
  if [ -n "${GITHUB_OUTPUT:-}" ]; then
    delim="OPUSH_$(date +%s)_${RANDOM}${RANDOM}"
    {
      printf '%s<<%s\n' "$name" "$delim"
      printf '%s\n' "$value"
      printf '%s\n' "$delim"
    } >>"$GITHUB_OUTPUT"
  fi
}

# send METHOD URL CONTENT_TYPE: posts $REQUEST_FILE, saves the response, fails on non-2xx.
send() {
  local url="$1" content_type="$2" code response message
  local -a args=(-sS -X POST -m 30 --retry 2 -A "$USER_AGENT"
    -H "Content-Type: $content_type"
    --data-binary "@$REQUEST_FILE"
    -o "$RESPONSE_FILE" -w '%{http_code}')
  if ! code="$(curl "${args[@]}" "$url")"; then
    die "Could not reach the Opush server at $SERVER"
  fi
  response="$(cat "$RESPONSE_FILE")"
  set_output response "$response"
  if [ "$code" -lt 200 ] || [ "$code" -ge 300 ]; then
    message="$(jq -r '.message // .error.message // empty' "$RESPONSE_FILE" 2>/dev/null || true)"
    [ -n "$message" ] || message="$(head -c 500 "$RESPONSE_FILE")"
    [ -n "$message" ] || message="(empty response)"
    die "Opush returned HTTP $code: $message"
  fi
  echo "Opush: HTTP $code $response"
}

# ---------------------------------------------------------------- heartbeat

if [ -n "$HEARTBEAT" ]; then
  case "$HEARTBEAT" in
    http://* | https://*) hb_url="${HEARTBEAT%%\?*}"; hb_url="${hb_url%/}" ;;
    */*) die "heartbeat must be a check ID or a full https://…/hb/CHECK_ID URL" ;;
    *) hb_url="$SERVER/hb/$HEARTBEAT" ;;
  esac
  case "$HEARTBEAT_SIGNAL" in
    ok | success) ;;
    fail | failure) hb_url="$hb_url/fail" ;;
    start) hb_url="$hb_url/start" ;;
    *) die "heartbeat-signal must be ok, fail or start (got \"$HEARTBEAT_SIGNAL\")" ;;
  esac
  # The first 1,000 characters of the body are saved as the check-in message.
  printf '%s' "${INPUT_BODY:-}" | head -c 1000 >"$REQUEST_FILE"
  send "$hb_url" "text/plain; charset=utf-8"
  exit 0
fi

# ---------------------------------------------------------------- push

[ -n "$KEY" ] || die "The key input is required (your push key or push URL). Use a secret, for example key: \${{ secrets.OPUSH_KEY }}"

CHANNEL=""
case "$KEY" in
  http://* | https://*)
    url="${KEY%%\?*}"
    url="${url%%#*}"
    url="${url%/}"
    last="${url##*/}"
    rest="${url%/*}"
    if [ "${rest##*/}" = "c" ] && [ "${rest%/*}" != "${rest}" ]; then
      CHANNEL="$last"
      SERVER="${rest%/*}"
    else
      SERVER="$rest"
    fi
    KEY="$last"
    [[ "$SERVER" =~ ^https?://[^/]+ ]] && [ -n "$KEY" ] || die "Could not read the push URL in key. Use a key or a URL like https://opu.sh/KEY"
    ;;
esac

BODY_JSON='{}'
put() { # put NAME VALUE: add a string field when VALUE is not empty
  [ -n "$2" ] || return 0
  BODY_JSON="$(jq -c --arg k "$1" --arg v "$2" '. + {($k): $v}' <<<"$BODY_JSON")"
}
put_num() {
  [ -n "$2" ] || return 0
  BODY_JSON="$(jq -c --arg k "$1" --argjson v "$2" '. + {($k): $v}' <<<"$BODY_JSON")"
}

TITLE="${INPUT_TITLE:-}"
BODY="${INPUT_BODY:-}"
LEVEL="$(trim "${INPUT_LEVEL:-}")"
URL="$(trim "${INPUT_URL:-}")"
RUN_URL=""
if [ -n "${GITHUB_SERVER_URL:-}" ] && [ -n "${GITHUB_REPOSITORY:-}" ] && [ -n "${GITHUB_RUN_ID:-}" ]; then
  RUN_URL="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
fi

if [ -n "$JOB_STATUS" ]; then
  workflow="${GITHUB_WORKFLOW:-Workflow}"
  case "$JOB_STATUS" in
    success) emoji="✅"; verb="succeeded"; auto_level="active" ;;
    failure) emoji="❌"; verb="failed"; auto_level="timeSensitive" ;;
    cancelled) emoji="⚪"; verb="was cancelled"; auto_level="passive" ;;
    *) die "status must be success, failure or cancelled (pass \${{ job.status }}), got \"$JOB_STATUS\"" ;;
  esac
  if [ -z "$TITLE" ]; then
    TITLE="$emoji $workflow $verb"
  fi
  if [ -z "$BODY" ] && [ -z "${INPUT_MARKDOWN:-}" ] && [ -z "$LIVE" ]; then
    ref="${GITHUB_HEAD_REF:-${GITHUB_REF_NAME:-}}"
    sha="${GITHUB_SHA:-}"
    commit_message=""
    if [ -n "${GITHUB_EVENT_PATH:-}" ] && [ -f "$GITHUB_EVENT_PATH" ]; then
      pr_sha="$(jq -r '.pull_request.head.sha // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
      [ -n "$pr_sha" ] && sha="$pr_sha"
      commit_message="$(jq -r '.head_commit.message // .pull_request.title // empty' "$GITHUB_EVENT_PATH" 2>/dev/null || true)"
    fi
    commit_message="$(printf '%s\n' "$commit_message" | head -n 1)"
    line1="${GITHUB_REPOSITORY:-}"
    [ -n "$ref" ] && line1="${line1:+$line1 · }$ref"
    [ -n "$sha" ] && line1="${line1:+$line1 · }${sha:0:7}"
    BODY="$line1"
    [ -n "$commit_message" ] && BODY="${BODY:+$BODY$'\n'}$commit_message"
    [ -n "${GITHUB_ACTOR:-}" ] && BODY="${BODY:+$BODY$'\n'}by $GITHUB_ACTOR"
  fi
  [ -n "$LEVEL" ] || LEVEL="$auto_level"
fi

if [ -n "$LIVE" ]; then
  case "$LIVE" in start | update | end) ;; *) die "live must be start, update or end (got \"$LIVE\")" ;; esac
  ID="$(trim "${INPUT_ID:-}")"
  [ -n "$ID" ] || die "live needs an id, the same for start, update and end"
  [ "$LIVE" != "start" ] || [ -n "$TITLE" ] || die "live: start needs a title"
  PROGRESS="$(trim "${INPUT_PROGRESS:-}")"
  if [ -n "$PROGRESS" ]; then
    [[ "$PROGRESS" =~ ^[0-9]+(\.[0-9]+)?$ ]] || die "progress must be a number from 0 to 100 (got \"$PROGRESS\")"
    awk -v p="$PROGRESS" 'BEGIN { exit !(p >= 0 && p <= 100) }' || die "progress must be from 0 to 100 (got \"$PROGRESS\")"
  fi
  STATE="$(trim "${INPUT_STATE:-}")"
  if [ -z "$STATE" ] && [ "$LIVE" = "end" ]; then
    case "$JOB_STATUS" in
      success) STATE="success" ;;
      failure | cancelled) STATE="failed" ;;
    esac
  fi
  case "$STATE" in "" | running | success | failed) ;; *) die "state must be running, success or failed (got \"$STATE\")" ;; esac

  put live "$LIVE"
  put id "$ID"
  put title "$TITLE"
  put status "${INPUT_PROGRESS_STATUS:-$BODY}"
  put_num progress "$PROGRESS"
  put state "$STATE"
  put level "${INPUT_LEVEL:-}"
  put group "${INPUT_GROUP:-}"
else
  [ -n "$URL" ] || URL="$RUN_URL"
  [ "$URL" != "none" ] || URL=""
  put title "$TITLE"
  put body "$BODY"
  put markdown "${INPUT_MARKDOWN:-}"
  put level "$LEVEL"
  put group "${INPUT_GROUP:-}"
  put url "$URL"
  put sound "$(trim "${INPUT_SOUND:-}")"
  put id "$(trim "${INPUT_ID:-}")"
  put icon "$(trim "${INPUT_ICON:-}")"
  put image "$(trim "${INPUT_IMAGE:-}")"
fi

if [ -n "$CHANNEL" ]; then
  endpoint="$SERVER/c/$CHANNEL"
else
  put device_key "$KEY"
  endpoint="$SERVER/push"
fi

printf '%s' "$BODY_JSON" >"$REQUEST_FILE"
send "$endpoint" "application/json"
