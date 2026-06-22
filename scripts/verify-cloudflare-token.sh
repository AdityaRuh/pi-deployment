#!/usr/bin/env bash
set -uo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ENV_FILE="${ENV_FILE:-$ROOT_DIR/deploy-console/.env}"

if [[ -f "$ENV_FILE" ]]; then
  set -a
  # shellcheck disable=SC1090
  source "$ENV_FILE"
  set +a
fi

CLOUDFLARE_API_TOKEN="${CLOUDFLARE_API_TOKEN:-${CF_API_TOKEN:-}}"
CLOUDFLARE_ACCOUNT_ID="${CLOUDFLARE_ACCOUNT_ID:-${CF_ACCOUNT_ID:-}}"
CLOUDFLARE_ZONE_ID="${CLOUDFLARE_ZONE_ID:-${CF_ZONE_ID:-}}"
CLOUDFLARE_ZONE_NAME="${CLOUDFLARE_ZONE_NAME:-${CF_ZONE_NAME:-${CLOUDFLARE_DOMAIN:-}}}"
CLOUDFLARE_HOSTNAME="${CLOUDFLARE_HOSTNAME:-}"

API="https://api.cloudflare.com/client/v4"
PASS=0
FAIL=0

fail_fast_env() {
  local name="$1"
  if [[ -z "${!name:-}" ]]; then
    echo "[cloudflare-check] Missing $name" >&2
    FAIL=$((FAIL + 1))
  fi
}

json_success() {
  python3 -c 'import json,sys; print(str(bool(json.load(sys.stdin).get("success"))).lower())' 2>/dev/null
}

json_field() {
  local expr="$1"
  FIELD_EXPR="$expr" python3 -c '
import json, sys
import os
data = json.load(sys.stdin)
expr = os.environ["FIELD_EXPR"].split(".")
value = data
for part in expr:
    if part.endswith("]"):
        key, index = part[:-1].split("[")
        value = value.get(key, [])[int(index)]
    else:
        value = value.get(part, "")
print(value or "")
' 2>/dev/null
}

cf_request() {
  local method="$1"
  local path="$2"
  local data="${3:-}"
  if [[ -n "$data" ]]; then
    curl -sS -X "$method" "$API$path" \
      -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
      -H "Content-Type: application/json" \
      --data "$data"
  else
    curl -sS -X "$method" "$API$path" \
      -H "Authorization: Bearer $CLOUDFLARE_API_TOKEN" \
      -H "Content-Type: application/json"
  fi
}

check_response() {
  local label="$1"
  local need="$2"
  local response="$3"
  local ok
  ok="$(printf '%s' "$response" | json_success)"
  if [[ "$ok" == "true" ]]; then
    echo "  PASS  $label"
    PASS=$((PASS + 1))
  else
    echo "  FAIL  $label"
    echo "        Need: $need"
    printf '%s\n' "$response" | python3 -m json.tool 2>/dev/null || printf '%s\n' "$response"
    FAIL=$((FAIL + 1))
  fi
}

echo
echo "Cloudflare Token Permission Check"
echo "================================="

fail_fast_env CLOUDFLARE_API_TOKEN
fail_fast_env CLOUDFLARE_ACCOUNT_ID

if [[ -z "$CLOUDFLARE_ZONE_ID" && -z "$CLOUDFLARE_ZONE_NAME" ]]; then
  if [[ -n "$CLOUDFLARE_HOSTNAME" && "$CLOUDFLARE_HOSTNAME" == *.* ]]; then
    CLOUDFLARE_ZONE_NAME="${CLOUDFLARE_HOSTNAME#*.}"
  else
    echo "[cloudflare-check] Missing CLOUDFLARE_ZONE_ID or CLOUDFLARE_ZONE_NAME" >&2
    FAIL=$((FAIL + 1))
  fi
fi

if [[ "$FAIL" -ne 0 ]]; then
  echo
  echo "Set CF_API_TOKEN, CLOUDFLARE_ACCOUNT_ID, and CLOUDFLARE_ZONE_NAME or CLOUDFLARE_ZONE_ID."
  exit 1
fi

echo "Account: $CLOUDFLARE_ACCOUNT_ID"
echo "Zone:    ${CLOUDFLARE_ZONE_ID:-$CLOUDFLARE_ZONE_NAME}"
echo "Token:   ${CLOUDFLARE_API_TOKEN:0:10}..."
echo

response="$(cf_request GET "/user/tokens/verify")"
check_response "Token valid" "Regenerate token or check copied value" "$response"

if [[ -z "$CLOUDFLARE_ZONE_ID" ]]; then
  response="$(cf_request GET "/zones?name=${CLOUDFLARE_ZONE_NAME}")"
  check_response "Zone lookup (Zone -> Zone -> Read)" "Zone -> Zone -> Read" "$response"
  CLOUDFLARE_ZONE_ID="$(printf '%s' "$response" | json_field "result[0].id")"
fi

if [[ -n "$CLOUDFLARE_ZONE_ID" ]]; then
  response="$(cf_request GET "/zones/${CLOUDFLARE_ZONE_ID}/dns_records?per_page=1")"
  check_response "DNS read (Zone -> DNS -> Read)" "Zone -> DNS -> Read" "$response"

  test_name="_pi-skeleton-token-test"
  response="$(cf_request POST "/zones/${CLOUDFLARE_ZONE_ID}/dns_records" \
    "{\"type\":\"TXT\",\"name\":\"${test_name}\",\"content\":\"verify\",\"ttl\":60}")"
  check_response "DNS write (Zone -> DNS -> Edit)" "Zone -> DNS -> Edit" "$response"
  record_id="$(printf '%s' "$response" | json_field "result.id")"
  if [[ -n "$record_id" ]]; then
    cf_request DELETE "/zones/${CLOUDFLARE_ZONE_ID}/dns_records/${record_id}" >/dev/null
  fi
fi

response="$(cf_request GET "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel?per_page=1&is_deleted=false")"
check_response "Tunnel read (Account -> Cloudflare Tunnel -> Read)" "Account -> Cloudflare Tunnel -> Read" "$response"

secret="$(python3 -c 'import base64,os; print(base64.b64encode(os.urandom(32)).decode())')"
tunnel_name="_pi-skeleton-token-test-$(date +%s)"
response="$(cf_request POST "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel" \
  "{\"name\":\"${tunnel_name}\",\"tunnel_secret\":\"${secret}\",\"config_src\":\"cloudflare\"}")"
check_response "Tunnel create (Account -> Cloudflare Tunnel -> Edit)" "Account -> Cloudflare Tunnel -> Edit" "$response"
tunnel_id="$(printf '%s' "$response" | json_field "result.id")"

if [[ -n "$tunnel_id" ]]; then
  response="$(cf_request PUT "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/configurations" \
    '{"config":{"ingress":[{"hostname":"_test.example.com","service":"http://localhost:3000"},{"service":"http_status:404"}]}}')"
  check_response "Tunnel configure ingress" "Account -> Cloudflare Tunnel -> Edit" "$response"

  response="$(cf_request GET "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/token")"
  check_response "Tunnel connector token fetch" "Account -> Cloudflare Tunnel -> Edit" "$response"

  cf_request DELETE "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}/connections" >/dev/null 2>&1 || true
  cf_request DELETE "/accounts/${CLOUDFLARE_ACCOUNT_ID}/cfd_tunnel/${tunnel_id}" >/dev/null 2>&1 || true
  echo "  INFO  Temporary tunnel cleaned up"
fi

echo
echo "Results: $PASS passed, $FAIL failed"
if [[ "$FAIL" -ne 0 ]]; then
  echo "Fix missing permissions, then run this script again."
  exit 1
fi

echo "All Cloudflare permissions look ready."
