#!/usr/bin/env bash
# Create .env with fresh secrets and a nip.io hostname (or a real domain).
#
#   ./init-env.sh                  # auto-detect the public IPv4
#   ./init-env.sh 167.172.10.20    # explicit IPv4 -> 167.172.10.20.nip.io
#   ./init-env.sh omniroute.example.com
#
# Existing .env is never overwritten; pass --force to regenerate it.
set -euo pipefail
cd "$(dirname "$0")"

FORCE=0
ARG="${1:-}"
if [ "$ARG" = "--force" ]; then
  FORCE=1
  ARG="${2:-}"
fi

if [ -f .env ] && [ "$FORCE" -ne 1 ]; then
  echo "error: .env already exists. Use --force to overwrite it." >&2
  exit 1
fi

if [ -z "$ARG" ]; then
  ARG="$(curl -4 -fsS --max-time 10 https://api.ipify.org || true)"
fi

if [ -z "$ARG" ]; then
  echo "error: could not auto-detect the public IPv4; pass it as an argument." >&2
  exit 1
fi

if printf '%s' "$ARG" | grep -Eq '^[0-9]{1,3}(\.[0-9]{1,3}){3}$'; then
  DOMAIN="${ARG}.nip.io"
elif printf '%s' "$ARG" | grep -Eq '^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$' \
  && printf '%s' "$ARG" | grep -q '\.'; then
  DOMAIN="$ARG"
else
  echo "error: expected an IPv4 address or a domain name, got: $ARG" >&2
  exit 1
fi

JWT_SECRET="$(openssl rand -base64 48)"
API_KEY_SECRET="$(openssl rand -hex 32)"
WS_BRIDGE_SECRET="$(openssl rand -base64 32)"
# Simple default admin password. Override with INITIAL_PASSWORD=... before deploying.
INITIAL_PASSWORD="${INITIAL_PASSWORD:-TemP1}"

sed \
  -e "s|^OMNIROUTE_DOMAIN=.*|OMNIROUTE_DOMAIN=${DOMAIN}|" \
  -e "s|^JWT_SECRET=.*|JWT_SECRET=${JWT_SECRET}|" \
  -e "s|^API_KEY_SECRET=.*|API_KEY_SECRET=${API_KEY_SECRET}|" \
  -e "s|^OMNIROUTE_WS_BRIDGE_SECRET=.*|OMNIROUTE_WS_BRIDGE_SECRET=${WS_BRIDGE_SECRET}|" \
  -e "s|^INITIAL_PASSWORD=.*|INITIAL_PASSWORD=${INITIAL_PASSWORD}|" \
  .env.example > .env
chmod 600 .env

cat <<EOF

Created .env for: https://${DOMAIN}

Dashboard:  https://${DOMAIN}/login
Password:   ${INITIAL_PASSWORD}

The password is stored in .env (INITIAL_PASSWORD). Change it in the
dashboard after the first login. Keep .env private and back it up.

Next: docker compose up -d
EOF

if [ "${INITIAL_PASSWORD}" = "TemP1" ]; then
  echo
  echo "WARNING: default password TemP1 is active. Change it after the first login."
fi
