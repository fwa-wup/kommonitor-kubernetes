#!/usr/bin/env bash
#
# Sets the secrets of the confidential realm clients to the values of the
# Kubernetes service secrets (the realm import applies them only once).
# Never generates values; a run with unchanged secrets is a no-op. Secret
# values are never logged.

set -euo pipefail

# Keycloak is in the same namespace; an inherited proxy would break requests.
unset http_proxy https_proxy HTTP_PROXY HTTPS_PROXY
export no_proxy='*' NO_PROXY='*'

: "${KC_BASE_URL:=http://keycloak:8080}"
: "${KC_MGMT_URL:=http://keycloak:9000}"
: "${KC_REALM:?KC_REALM missing}"
: "${KC_ADMIN_USERNAME:?KC_ADMIN_USERNAME missing (secret keycloak-bootstrap-admin)}"
: "${KC_ADMIN_PASSWORD:?KC_ADMIN_PASSWORD missing (secret keycloak-bootstrap-admin)}"
: "${CS_ADMIN_CLI:?CS_ADMIN_CLI missing (secret kommonitor-data-management)}"
: "${CS_DATA_MANAGEMENT:?CS_DATA_MANAGEMENT missing (secret kommonitor-data-management)}"
: "${CS_CLIENT_CONFIG:?CS_CLIENT_CONFIG missing (secret kommonitor-client-config)}"
: "${CS_IMPORTER:?CS_IMPORTER missing (secret kommonitor-importer)}"
: "${CS_PROCESSES_API:?CS_PROCESSES_API missing (secret kommonitor-processes-api)}"
: "${CS_PREFECT_UI:?CS_PREFECT_UI missing (secret kommonitor-prefect-ui)}"

# Retry on connection errors, timeouts and 5xx (not on 4xx)
CURL_RETRY=(--retry 5 --retry-connrefused --retry-delay 2)

TOKEN=""
RESP_CODE=""
RESP_BODY=""

# Wait up to 10 min for health/ready on the management port
wait_for_keycloak() {
  local i
  for i in $(seq 1 120); do
    if [ "$(curl -s -o /dev/null -w '%{http_code}' "$KC_MGMT_URL/health/ready" || true)" = "200" ]; then
      echo "Keycloak ready after $i attempt(s)"
      return 0
    fi
    sleep 5
  done
  echo "TIMEOUT: Keycloak not ready" >&2
  return 1
}

# Admin token via the public admin-cli client of the master realm. Prints only
# the token; on failure logs HTTP code and error (never the body).
admin_token() {
  local out code body token
  out="$(curl -sS "${CURL_RETRY[@]}" -X POST -w $'\n%{http_code}' \
    "$KC_BASE_URL/realms/master/protocol/openid-connect/token" \
    -d grant_type=password -d client_id=admin-cli \
    --data-urlencode username="$KC_ADMIN_USERNAME" \
    --data-urlencode password="$KC_ADMIN_PASSWORD")" || {
    echo "Token request: Keycloak at $KC_BASE_URL unreachable (curl exit $?)" >&2
    return 1
  }
  code="${out##*$'\n'}"
  body="${out%$'\n'*}"
  token="$(printf '%s' "$body" | jq -r '.access_token // empty' 2>/dev/null || true)"
  if [ "$code" != "200" ] || [ -z "$token" ]; then
    echo "Token request: HTTP $code, $(printf '%s' "$body" | jq -c '{error, error_description}' 2>/dev/null || echo 'response is not JSON')" >&2
    return 1
  fi
  printf '%s' "$token"
}

# Admin API request: $1 = method, $2 = path, rest = curl args.
# Sets RESP_CODE/RESP_BODY; exits if Keycloak stays unreachable.
call_api() {
  local method="$1" path="$2"
  shift 2
  local out rc=0
  out="$(curl -sS "${CURL_RETRY[@]}" -X "$method" -w $'\n%{http_code}' \
    -H "Authorization: Bearer $TOKEN" \
    "$KC_BASE_URL$path" "$@")" || rc=$?
  if [ "$rc" -ne 0 ]; then
    echo "ERROR: Keycloak at $KC_BASE_URL unreachable ($method $path, curl exit $rc)" >&2
    exit 1
  fi
  RESP_CODE="${out##*$'\n'}"
  RESP_BODY="${out%$'\n'*}"
  echo "HTTP $RESP_CODE ($method $path)"
}

converge_client_secret() {
  local client="$1" secret="$2" id client_json
  call_api GET "/admin/realms/$KC_REALM/clients" -G --data-urlencode "clientId=$client"
  id="$(printf '%s' "$RESP_BODY" | jq -r '.[0].id // empty')"
  if [ "$RESP_CODE" != "200" ] || [ -z "$id" ]; then
    echo "ERROR: client $client not found (HTTP $RESP_CODE)" >&2
    return 1
  fi
  call_api GET "/admin/realms/$KC_REALM/clients/$id/client-secret"
  if [ "$(printf '%s' "$RESP_BODY" | jq -r '.value // empty')" = "$secret" ]; then
    echo "Client secret of $client unchanged"
    return 0
  fi
  call_api GET "/admin/realms/$KC_REALM/clients/$id"
  if [ "$RESP_CODE" != "200" ]; then
    echo "ERROR: client $client could not be read (HTTP $RESP_CODE)" >&2
    return 1
  fi
  client_json="$(printf '%s' "$RESP_BODY" | jq -c --arg s "$secret" '.secret = $s')"
  call_api PUT "/admin/realms/$KC_REALM/clients/$id" \
    -H 'Content-Type: application/json' -d "$client_json"
  if [ "$RESP_CODE" != "204" ]; then
    echo "ERROR: client secret of $client not set (HTTP $RESP_CODE)" >&2
    return 1
  fi
  echo "Client secret of $client updated"
}

wait_for_keycloak

TOKEN="$(admin_token || true)"
if [ -z "$TOKEN" ]; then
  echo "ERROR: no admin token for '$KC_ADMIN_USERNAME' (check secret keycloak-bootstrap-admin)" >&2
  exit 1
fi

while IFS='=' read -r client var; do
  converge_client_secret "$client" "${!var}" || exit 1
done <<'EOF'
admin-cli=CS_ADMIN_CLI
kommonitor-data-management=CS_DATA_MANAGEMENT
kommonitor-client-config=CS_CLIENT_CONFIG
kommonitor-importer=CS_IMPORTER
kommonitor-processes-api=CS_PROCESSES_API
prefect-ui=CS_PREFECT_UI
EOF
