
#!/bin/bash

# ==================================================
# Cloudflare Tunnel Installer
# Author  : Hopingboyz
# Version : 1.0
# ==================================================

set -Eeuo pipefail

VERSION="1.0"
AUTHOR="Hopingboyz"

TOKEN_DIR="/etc/cloudflared"
TOKEN_FILE="$TOKEN_DIR/token"
SERVICE_FILE="/etc/systemd/system/cloudflared.service"

trap 'echo; echo "[ERROR] Installation failed. Check the error above."; exit 1' ERR

clear

echo "=================================================="
echo "          CLOUDFLARE TUNNEL INSTALLER"
echo "=================================================="
echo " Author  : $AUTHOR"
echo " Version : $VERSION"
echo "=================================================="
echo

# Root check
if [[ $EUID -ne 0 ]]; then
    echo "[ERROR] Please run as root."
    exit 1
fi

# Debian / Ubuntu check
if ! command -v apt-get >/dev/null 2>&1; then
    echo "[ERROR] Debian or Ubuntu is required."
    exit 1
fi

# Protocol selection
echo "[1/5] Select Cloudflare Protocol"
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
        echo "[ERROR] Invalid selection."
        exit 1
        ;;
esac

# Token input
echo
echo "[2/5] Cloudflare Token Configuration"
echo
echo "Paste your Cloudflare token OR complete command:"
echo "sudo cloudflared service install YOUR_TOKEN"
echo

read -rsp "Token/Command: " CF_INPUT
echo

if [[ -z "$CF_INPUT" ]]; then
    echo "[ERROR] Input cannot be empty."
    exit 1
fi

# Extract token from full command or accept raw token
if [[ "$CF_INPUT" =~ cloudflared[[:space:]]+service[[:space:]]+install[[:space:]]+([^[:space:]]+) ]]; then
    CF_TOKEN="${BASH_REMATCH[1]}"
else
    CF_TOKEN="$CF_INPUT"
fi

# Remove accidental surrounding whitespace
CF_TOKEN="$(printf '%s' "$CF_TOKEN" | xargs)"

if [[ -z "$CF_TOKEN" || "$CF_TOKEN" == *[[:space:]]* ]]; then
    echo "[ERROR] Invalid token input."
    exit 1
fi

unset CF_INPUT

echo "[INFO] Token extracted successfully."

# Install dependencies
echo
echo "[3/5] Installing Cloudflared"
echo

apt-get update

apt-get install -y \
    curl \
    ca-certificates \
    gnupg

# Add Cloudflare GPG key
mkdir -p /usr/share/keyrings

curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg \
    -o /usr/share/keyrings/cloudflare-main.gpg

chmod 644 /usr/share/keyrings/cloudflare-main.gpg

# Add Cloudflare repository
echo "deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main" \
    > /etc/apt/sources.list.d/cloudflared.list

# Install cloudflared
apt-get update
apt-get install -y cloudflared

if ! command -v cloudflared >/dev/null 2>&1; then
    echo "[ERROR] Cloudflared installation failed."
    exit 1
fi

# Save token
echo
echo "[4/5] Configuring Cloudflare Tunnel"
echo

mkdir -p "$TOKEN_DIR"

printf '%s' "$CF_TOKEN" > "$TOKEN_FILE"

chmod 600 "$TOKEN_FILE"

unset CF_TOKEN

# Create systemd service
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

# Enable and start service
echo
echo "[5/5] Starting Cloudflare Tunnel"
echo

systemctl daemon-reload
systemctl enable cloudflared
systemctl restart cloudflared

sleep 3

# Final status
echo
echo "=================================================="
echo "          INSTALLATION COMPLETED"
echo "=================================================="
echo
echo " Author   : $AUTHOR"
echo " Version  : $VERSION"
echo " Protocol : $PROTOCOL"
echo " Token    : $TOKEN_FILE"
echo " Service  : cloudflared"
echo
echo "=================================================="
echo "              SERVICE COMMANDS"
echo "=================================================="
echo
echo " Start   : systemctl start cloudflared"
echo " Stop    : systemctl stop cloudflared"
echo " Restart : systemctl restart cloudflared"
echo " Status  : systemctl status cloudflared"
echo " Logs    : journalctl -u cloudflared -f"
echo
echo "=================================================="

systemctl --no-pager --full status cloudflared || true
