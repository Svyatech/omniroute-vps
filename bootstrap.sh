#!/usr/bin/env bash
# Prepare an Ubuntu 22.04/24.04 VPS for the small OmniRoute stack:
#   - 2 GB swap (the host has 1 GB RAM)
#   - Docker Engine + Compose plugin
#   - UFW: SSH, 80, 443 only
#
# Run as root from this directory:  sudo bash bootstrap.sh
set -euo pipefail

if [ "$(id -u)" -ne 0 ]; then
  echo "error: run as root (sudo bash bootstrap.sh)" >&2
  exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
  echo "error: this script targets Debian/Ubuntu (apt-get not found)." >&2
  exit 1
fi

echo "==> swap"
if ! swapon --show=NAME --noheadings 2>/dev/null | grep -qx '/swapfile'; then
  if [ ! -f /swapfile ]; then
    fallocate -l 2G /swapfile 2>/dev/null || dd if=/dev/zero of=/swapfile bs=1M count=2048 status=none
    chmod 600 /swapfile
    mkswap /swapfile >/dev/null
  fi
  swapon /swapfile
  grep -q '^/swapfile ' /etc/fstab || echo '/swapfile none swap sw 0 0' >>/etc/fstab
else
  echo "    /swapfile already active"
fi
cat >/etc/sysctl.d/99-omniroute.conf <<'EOF'
vm.swappiness=20
vm.vfs_cache_pressure=50
EOF
sysctl --system >/dev/null

echo "==> docker"
if ! command -v docker >/dev/null 2>&1 || ! docker compose version >/dev/null 2>&1; then
  apt-get update
  apt-get install -y ca-certificates curl gnupg
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  # shellcheck disable=SC1091
  . /etc/os-release
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
    >/etc/apt/sources.list.d/docker.list
  apt-get update
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
systemctl enable --now docker
docker --version
docker compose version

echo "==> firewall"
if ! command -v ufw >/dev/null 2>&1; then
  apt-get install -y ufw
fi
SSH_PORT="$(sshd -T 2>/dev/null | awk '/^port /{print $2; exit}' || true)"
SSH_PORT="${SSH_PORT:-22}"
ufw allow "${SSH_PORT}/tcp" >/dev/null
ufw allow 80/tcp >/dev/null
ufw allow 443/tcp >/dev/null
ufw --force enable >/dev/null
ufw status verbose

echo
echo "==> done"
free -h
echo
echo "Next:"
echo "  1) sudo bash init-env.sh            # or: sudo bash init-env.sh <public-ip>"
echo "  2) sudo docker compose pull"
echo "  3) sudo docker compose up -d"
echo "  4) curl -fsS https://<OMNIROUTE_DOMAIN>/healthz"
