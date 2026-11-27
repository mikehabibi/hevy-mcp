#!/usr/bin/env bash
# One-time setup on the mcp LXC: installs the 5-minute update timer and runs the first deploy.
# Needs hevy-server and hevy-auth in /opt/mcp/docker-compose.yml first (see HOMELAB.md).
set -euo pipefail
cd "$(dirname "$0")"
echo "Running the first deploy (the first build takes a few minutes)…"
bash ./update.sh --force
install -m 644 hevy-mcp-update.service hevy-mcp-update.timer /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now hevy-mcp-update.timer
echo "Auto-update timer installed."
systemctl list-timers hevy-mcp-update.timer --no-pager
