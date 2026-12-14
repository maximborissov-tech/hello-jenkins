#!/usr/bin/env bash
# Smoke test through Nginx.
# Usage: smoke_test.sh <base_url> <expected_version>
# Env: SMOKE_ATTEMPTS (default 15), SMOKE_DELAY (default 2 sec)
# Success = all checks pass in ONE pass.
set -uo pipefail

BASE_URL="${1:-}"
EXPECTED_VERSION="${2:-}"
ATTEMPTS="${SMOKE_ATTEMPTS:-15}"
DELAY="${SMOKE_DELAY:-2}"

if [[ -z "$BASE_URL" || -z "$EXPECTED_VERSION" ]]; then
  echo "Usage: $0 <base_url> <expected_version>" >&2
  exit 2
fi
BASE_URL="${BASE_URL%/}"

TMP_BODY="$(mktemp)"
trap 'rm -f "$TMP_BODY"' EXIT

CODE=""; BODY=""; FAILS=()

request() {
  CODE="$(curl -s --noproxy '*' -o "$TMP_BODY" -w '%{http_code}' --max-time 5 "$BASE_URL$1")" || true
  [[ -z "$CODE" ]] && CODE="000"
  BODY="$(cat "$TMP_BODY"; echo x)"; BODY="${BODY%x}"
  BODY="${BODY%$'\n'}"
}

run_suite() {
  FAILS=()

  request "/"
  echo "  GET /               -> $CODE '$BODY'"
  if [[ "$CODE" != "200" ]]; then
    FAILS+=("GET / returned HTTP $CODE, expected 200")
  elif [[ "$BODY" != *"Version: "* ]]; then
    FAILS+=("GET / : no 'Version: ' in body '$BODY'")
  else
    local actual="${BODY#*Version: }"
    if [[ "$actual" != "$EXPECTED_VERSION" ]]; then
      FAILS+=("GET / : version is '$actual', expected '$EXPECTED_VERSION'")
    fi
  fi

  request "/health"
  echo "  GET /health         -> $CODE '$BODY'"
  [[ "$CODE" == "200" ]] || FAILS+=("GET /health returned HTTP $CODE, expected 200")
  [[ "$BODY" == "ok"  ]] || FAILS+=("GET /health returned body '$BODY', expected 'ok'")

  request "/not-found-test"
  echo "  GET /not-found-test -> $CODE"
  [[ "$CODE" == "404" ]] || FAILS+=("GET /not-found-test returned HTTP $CODE, expected 404")

  (( ${#FAILS[@]} == 0 ))
}

echo "Smoke test: url=$BASE_URL expected_version=$EXPECTED_VERSION"
for (( i = 1; i <= ATTEMPTS; i++ )); do
  echo "Pass $i/$ATTEMPTS:"
  if run_suite; then
    echo "SMOKE TEST PASSED (all checks in one pass)"
    exit 0
  fi
  printf '  FAIL: %s\n' "${FAILS[@]}"
  (( i < ATTEMPTS )) && sleep "$DELAY"
done

echo "SMOKE TEST FAILED. Reasons (last pass):" >&2
printf '  - %s\n' "${FAILS[@]}" >&2
exit 1
