#!/usr/bin/env bash
set -euo pipefail

INSTALL_DIR="/opt/vps-swap-system"
SERVICE_FILE="/etc/systemd/system/vps-status.service"
ENV_FILE="/etc/vps-swap-system.env"
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

function header() {
    cat <<'EOF'
========================================
VPS Status Service Installer
========================================
EOF
}

function check_root() {
    if [[ "$EUID" -ne 0 ]]; then
        echo "ERROR: This installer must be run as root or with sudo."
        exit 1
    fi
}

function install_package() {
    local pkg="$1"
    if command -v apt-get >/dev/null 2>&1; then
        apt-get update -qq
        apt-get install -y -qq "$pkg"
    elif command -v yum >/dev/null 2>&1; then
        yum install -y "$pkg"
    else
        echo "Package manager not supported. Install $pkg manually."
        exit 1
    fi
}

function install_files() {
    mkdir -p "$INSTALL_DIR"
    cp "$SCRIPT_DIR/status_server.py" "$INSTALL_DIR/"
    cp "$SCRIPT_DIR/.env.example" "$INSTALL_DIR/"
    cp "$SCRIPT_DIR/vps_status.service" "$SERVICE_FILE"
    if [[ ! -f "$ENV_FILE" ]]; then
        mkdir -p "$(dirname "$ENV_FILE")"
        cp "$SCRIPT_DIR/.env.example" "$ENV_FILE"
        echo "# Edit this file to add your Discord webhook URL and port settings." >> "$ENV_FILE"
    fi
}

function enable_service() {
    systemctl daemon-reload
    systemctl enable --now vps-status.service
}

function main() {
    header
    check_root
    install_package python3
    install_files
    enable_service
    echo "\nInstalled VPS status service to $INSTALL_DIR"
    echo "Edit $ENV_FILE to configure DISCORD_WEBHOOK_URL and VPS_STATUS_PORT."
    echo "Use: sudo systemctl status vps-status.service"
}

main "$@"
