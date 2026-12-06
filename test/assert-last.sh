#!/usr/bin/env bash
# Checks the last request the mock server received, then clears the log.
# Usage: test/assert-last.sh LOG_FILE JQ_EXPRESSION
set -euo pipefail
LOG="$1"
EXPR="$2"
request="$(tail -n 1 "$LOG")"
echo "request: $request"
if ! jq -e "$EXPR" <<<"$request" >/dev/null; then
  echo "::error::Assertion failed: $EXPR"
  exit 1
fi
: >"$LOG"
