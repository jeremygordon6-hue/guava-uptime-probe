#!/usr/bin/env bash
# GUAVA external uptime probe.
#
# Runs on GitHub Actions (off Jeremy's VM, off Cloudflare) every ~5
# minutes. Checks the production front door and its health endpoint,
# appends one dated JSON line to history/history.jsonl, and exits
# non-zero when either check fails so the workflow can alert.
#
# TARGET_BASE can override the base URL (used only for drills that
# prove the failure/alert path without touching production).
set -u

BASE="${TARGET_BASE:-https://guava.gy}"
HISTORY_FILE="${HISTORY_FILE:-history/history.jsonl}"
TS="$(date -u +%Y-%m-%dT%H:%M:%SZ)"

check() {
  # $1 = path. Prints "code time_total body_file".
  local path="$1" body code t
  body="$(mktemp)"
  read -r code t < <(curl -sS -o "$body" -w '%{http_code} %{time_total}' \
    --max-time 30 --connect-timeout 10 "$BASE$path" 2>/dev/null || echo "000 30.000")
  echo "$code $t $body"
}

read -r ROOT_CODE ROOT_T ROOT_BODY < <(check "/")
read -r HEALTH_CODE HEALTH_T HEALTH_BODY < <(check "/api/health")

BUILD="$(jq -r '.buildId // .build // empty' "$HEALTH_BODY" 2>/dev/null || true)"
ROOT_MS="$(awk -v t="$ROOT_T" 'BEGIN{printf "%d", t*1000}')"
HEALTH_MS="$(awk -v t="$HEALTH_T" 'BEGIN{printf "%d", t*1000}')"

OK="false"
if [ "$ROOT_CODE" = "200" ] && [ "$HEALTH_CODE" = "200" ]; then OK="true"; fi

mkdir -p "$(dirname "$HISTORY_FILE")"
jq -cn \
  --arg ts "$TS" --arg base "$BASE" \
  --argjson rootCode "${ROOT_CODE:-0}" --argjson rootMs "${ROOT_MS:-0}" \
  --argjson healthCode "${HEALTH_CODE:-0}" --argjson healthMs "${HEALTH_MS:-0}" \
  --arg build "$BUILD" --argjson ok "$OK" \
  '{ts: $ts, base: $base, root: {status: $rootCode, ms: $rootMs}, health: {status: $healthCode, ms: $healthMs, build: (if $build == "" then null else $build end)}, ok: $ok}' \
  >> "$HISTORY_FILE"

echo "[$TS] base=$BASE root=$ROOT_CODE (${ROOT_MS}ms) health=$HEALTH_CODE (${HEALTH_MS}ms) build=${BUILD:-unknown} ok=$OK"
rm -f "$ROOT_BODY" "$HEALTH_BODY"
[ "$OK" = "true" ]
