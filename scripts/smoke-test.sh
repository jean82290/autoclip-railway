#!/bin/sh
# Smoke test for a deployed AutoClip template: health, the web login, the
# session cookie, the API key, and that the app and its job queue answer.
#
# Usage:
#   sh scripts/smoke-test.sh <url> <webui-password> <access-key> [webui-username]
#
# It makes no clips and spends nothing.
set -eu

USAGE="usage: smoke-test.sh <url> <webui-password> <access-key> [webui-username]"
URL="${1:?$USAGE}"
PASSWORD="${2:?$USAGE}"
KEY="${3:?$USAGE}"
USERNAME="${4:-admin}"
URL="${URL%/}"
fails=0

check() { # name expected actual
  if [ "$2" = "$3" ]; then echo "  ok   $1"; else echo "  FAIL $1 (expected $2, got $3)"; fails=$((fails + 1)); fi
}
code() { curl -s -o /dev/null -m 30 -w '%{http_code}' "$@"; }

echo "Testing $URL"
check "health check answers without a login"       200 "$(code "$URL/healthz")"
check "web app refuses a visitor with no login"    401 "$(code "$URL/")"
check "API refuses a request with no login"        401 "$(code "$URL/api/v1/projects/")"
check "API docs need a login too"                  401 "$(code "$URL/docs")"
check "web app refuses a wrong password"           401 "$(code -u "$USERNAME:wrong-password" "$URL/")"
check "web app accepts the login"                  200 "$(code -u "$USERNAME:$PASSWORD" "$URL/")"

cookie=$(curl -s -m 30 -D - -o /dev/null -u "$USERNAME:$PASSWORD" "$URL/" \
  | tr -d '\r' | sed -n 's/^[Ss]et-[Cc]ookie: \(autoclip_session=[a-f0-9]*\).*/\1/p' | head -n 1)
if [ -n "$cookie" ]; then
  check "session cookie opens the web app (Safari)" 200 "$(code -H "Cookie: $cookie" "$URL/")"
  check "session cookie opens the API it calls"     200 "$(code -H "Cookie: $cookie" "$URL/api/v1/projects/")"
  check "a forged session cookie is refused"        401 "$(code -H "Cookie: ${cookie}0" "$URL/")"
else
  echo "  FAIL no session cookie after login"; fails=$((fails + 1))
fi

check "API refuses a wrong key"                     401 "$(code -H 'x-api-key: wrong' "$URL/api/v1/projects/")"
check "API accepts the key (x-api-key)"             200 "$(code -H "x-api-key: $KEY" "$URL/api/v1/projects/")"
check "API accepts the key (Bearer)"                200 "$(code -H "Authorization: Bearer $KEY" "$URL/api/v1/projects/")"
check "API docs open with the key"                  200 "$(code -H "x-api-key: $KEY" "$URL/docs")"
check "a change from another website is refused"    403 "$(code -X POST -H "x-api-key: $KEY" -H 'Origin: https://evil.example' -H 'Content-Type: application/json' -d '{}' "$URL/api/v1/example-project/create")"

version=$(curl -s -m 30 "$URL/healthz" | sed -n 's/.*"version": *"\([^"]*\)".*/\1/p')
[ -n "$version" ] && echo "  ok   AutoClip $version is running" || { echo "  FAIL health check did not report a version"; fails=$((fails + 1)); }

if [ "$fails" -eq 0 ]; then
  echo "All checks passed."
else
  echo "$fails check(s) failed."
  exit 1
fi
