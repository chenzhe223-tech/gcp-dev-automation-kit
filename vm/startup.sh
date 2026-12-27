#!/usr/bin/env bash
set -euo pipefail

# Ubuntu 24.04 LTS 开发机首次启动初始化脚本（幂等，可重复执行）
MARKER_FILE="/var/log/dev-workstation-bootstrap.done"
if [[ -f "$MARKER_FILE" ]]; then
  echo "[bootstrap] Already initialized ($MARKER_FILE exists)."
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

echo "[bootstrap] Updating apt packages and installing base dev tools..."
apt-get update -y
apt-get install -y \
  ca-certificates \
  curl \
  gnupg \
  lsb-release \
  git \
  jq \
  tmux \
  ripgrep \
  unzip \
  build-essential \
  python3 \
  python3-pip \
  python3-venv \
  ufw

echo "[bootstrap] Installing Docker Engine & Compose plugin..."
if ! command -v docker >/dev/null 2>&1; then
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo \
    "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
    $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
  systemctl enable --now docker
fi

echo "[bootstrap] Installing Node.js 22 LTS..."
if ! command -v node >/dev/null 2>&1; then
  curl -fsSL https://deb.nodesource.com/setup_22.x | bash -
  apt-get install -y nodejs
fi

echo "[bootstrap] Installing Tailscale (for secure private access without exposing ports)..."
if ! command -v tailscale >/dev/null 2>&1; then
  curl -fsSL https://tailscale.com/install.sh | sh
fi

echo "[bootstrap] Configuring 2GB swapfile for memory spikes..."
if [[ ! -f /swapfile ]]; then
  fallocate -l 2G /swapfile
  chmod 600 /swapfile
  mkswap /swapfile
  swapon /swapfile
  echo '/swapfile none swap sw 0 0' >> /etc/fstab
fi

echo "[bootstrap] Adding existing login users to docker group..."
for home_dir in /home/*; do
  [[ -d "$home_dir" ]] || continue
  user_name="$(basename "$home_dir")"
  if id "$user_name" >/dev/null 2>&1; then
    usermod -aG docker "$user_name" || true
  fi
done

touch "$MARKER_FILE"
echo "[bootstrap] Dev workstation initialization completed!"
