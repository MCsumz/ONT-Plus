#!/bin/sh
# Installs the ONT+ home sync server as a systemd service. Run with sudo
# from the folder holding ont_plus_sync_server.py and ont-plus-sync.service.
set -eu
cd "$(dirname "$0")"
[ "$(id -u)" -eq 0 ] || { echo "Run with sudo: sudo sh $0"; exit 1; }

DATA=/var/lib/ont-plus-sync
id ont-plus-sync >/dev/null 2>&1 ||
  useradd --system --home "$DATA" --shell /usr/sbin/nologin ont-plus-sync
install -d -o ont-plus-sync -g ont-plus-sync -m 700 "$DATA"
install -D -m 755 ont_plus_sync_server.py /opt/ont-plus-sync/ont_plus_sync_server.py

if [ ! -f "$DATA/config.json" ]; then
  echo "Choose the sync passphrase (8+ characters). You type the same one into ONT+."
  runuser -u ont-plus-sync -- python3 /opt/ont-plus-sync/ont_plus_sync_server.py init --data "$DATA"
fi

install -m 644 ont-plus-sync.service /etc/systemd/system/ont-plus-sync.service
systemctl daemon-reload
systemctl enable ont-plus-sync >/dev/null
systemctl restart ont-plus-sync

if command -v ufw >/dev/null 2>&1 && ufw status | grep -q "Status: active"; then
  for net in 192.168.0.0/16 10.0.0.0/8 172.16.0.0/12; do
    ufw allow from "$net" to any port 47474 proto tcp comment "ONT+ home sync" >/dev/null
  done
  echo "Firewall: port 47474 opened for the local network only."
fi

sleep 1
systemctl --no-pager --lines=5 status ont-plus-sync || true
echo
echo "Done. In ONT+: Settings -> Home server sync -> address $(hostname -I | awk '{print $1}'), your passphrase, Sync now."
