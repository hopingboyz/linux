
#!/bin/bash

# ==========================================
# Cloudflare Tunnel Installer
# Author  : Hopingboyz
# Version : 1.0
# ==========================================

set -e

VERSION="1.0"
AUTHOR="Hopingboyz"
TOKEN_DIR="/etc/cloudflared"
TOKEN_FILE="$TOKEN_DIR/token"
SERVICE_FILE="/etc/systemd/system/cloudflared.service"

clear

echo "=========================================="
echo "       CLOUDFLARE TUNNEL INSTALLER"
echo "=========================================="
echo " Author  : $AUTHOR"
echo " Version : $VERSION"
echo "=========================================="
echo

if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Please run this installer as root."
    exit 1
fi

if ! command -v apt-get >/dev/null 2>&1; then
    echo "[ERROR] This installer requires Debian/Ubuntu."
    exit 1
fi

echo "[1/5] Select Cloudflare protocol"
echo
echo "  1) Normal (Auto)"
echo "  2) HTTP2"
echo

read -rp "Choose protocol [1-2]: " PROTOCOL_CHOICE

case "$PROTOCOL_CHOICE" in
    1)
        PROTOCOL="auto"
        echo "[INFO] Normal protocol selected."
        ;;
    2)
        PROTOCOL="http2"
        echo "[INFO] HTTP2 protocol selected."
        ;;
    *)
        echo "[ERROR] Invalid protocol selection."
        exit 1
        ;;
esac

echo
echo "[2/5] Enter Cloudflare Tunnel Token"
echo

read -rsp "Cloudflare Token: " CF_TOKEN
echo

if [[ -z "$CF_TOKEN" ]]; then
    echo "[ERROR] Token cannot be empty."
    exit 1
fi

echo
echo "[3/5] Installing Cloudflared"
echo

apt-get update
apt-get install -y curl ca-certificates gnupg

mkdir -p /usr/share/keyrings

curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
    -o /usr/share/keyrings/cloudflare-main.gpg

chmod 644 /usr/share/keyrings/cloudflare-main.gpg

echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    > /etc/apt/sources.list.d/cloudflared.list

apt-get update
apt-get install -y cloudflared

echo
echo "[4/5] Configuring Cloudflare Tunnel"
echo

mkdir -p "$TOKEN_DIR"

printf '%s' "$CF_TOKEN" > "$TOKEN_FILE"

chmod 600 "$TOKEN_FILE"
unset CF_TOKEN

cat > "$SERVICE_FILE" <<EOF
[Unit]
Description=Cloudflare Tunnel client
After=network-online.target
Wants=network-online.target

[Service]
TimeoutStartSec=15
Type=notify
ExecStart=/usr/bin/cloudflared --no-autoupdate --protocol $PROTOCOL tunnel run --token-file $TOKEN_FILE
Restart=on-failure
RestartSec=5s

[Install]
WantedBy=multi-user.target
EOF

chmod 644 "$SERVICE_FILE"

echo
echo "[5/5] Starting Cloudflare Tunnel Service"
echo

systemctl daemon-reload
systemctl enable cloudflared
systemctl restart cloudflared

sleep 3

echo
echo "=========================================="
echo "       INSTALLATION COMPLETED"
echo "=========================================="
echo
echo " Author   : $AUTHOR"
echo " Version  : $VERSION"
echo " Protocol : $PROTOCOL"
echo " Token    : $TOKEN_FILE"
echo
echo " Service Commands:"
echo
echo " Start  : systemctl start cloudflared"
echo " Stop   : systemctl stop cloudflared"
echo " Restart: systemctl restart cloudflared"
echo " Status : systemctl status cloudflared"
echo " Logs   : journalctl -u cloudflared -f"
echo
echo "=========================================="

systemctl --no-pager --full status cloudflared || true
