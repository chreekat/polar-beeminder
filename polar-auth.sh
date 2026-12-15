#!/usr/bin/env bash
# One-time Polar AccessLink setup: exchange an authorization code for an
# access token, then register the user with your AccessLink client.
#
# 1. Create a client at https://admin.polaraccesslink.com (any redirect URL,
#    e.g. http://localhost/callback; it doesn't need to serve anything).
# 2. Open in a browser and approve:
#      https://flow.polar.com/oauth2/authorization?response_type=code&client_id=$POLAR_CLIENT_ID
# 3. Copy the ?code=... value from the URL you get redirected to, then run:
#      POLAR_CLIENT_ID=... POLAR_CLIENT_SECRET=... ./polar-auth.sh CODE > polar-token
set -euo pipefail

code=${1:?usage: polar-auth.sh AUTHORIZATION_CODE}
: "${POLAR_CLIENT_ID:?}" "${POLAR_CLIENT_SECRET:?}"

resp=$(curl -fsS https://polarremote.com/v2/oauth2/token \
  -u "$POLAR_CLIENT_ID:$POLAR_CLIENT_SECRET" \
  -H 'Accept: application/json;charset=UTF-8' \
  --data-urlencode grant_type=authorization_code \
  --data-urlencode "code=$code")

token=$(jq -r .access_token <<<"$resp")
user_id=$(jq -r .x_user_id <<<"$resp")
echo "Polar user id $user_id; token expires_in $(jq -r .expires_in <<<"$resp")s" >&2

# Register this Polar user with the client. 409 means already registered.
status=$(curl -sS -o /dev/stderr -w '%{http_code}' https://www.polaraccesslink.com/v3/users \
  -H "Authorization: Bearer $token" \
  -H 'Content-Type: application/json' -H 'Accept: application/json' \
  -d "{\"member-id\": \"polar-beeminder-$user_id\"}")
case $status in
  200|409) echo "registration: HTTP $status (ok)" >&2 ;;
  *) echo "registration failed: HTTP $status" >&2; exit 1 ;;
esac

printf '%s\n' "$token"
