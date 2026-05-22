#!/usr/bin/env bash
set -euo pipefail

SCRIPT_NAME="VPS Swap & Optimize Installer"
SWAP_FILE="/swapfile"
DEFAULT_SWAP_SIZE="4G"
WEBHOOK_URL=""

function header() {
    cat <<'EOF'
========================================
VPS Swap & Optimize Installer
========================================
EOF
}

function check_root() {
    if [[ "$EUID" -ne 0 ]]; then
        echo "ERROR: This script must be run as root or with sudo."
        exit 1
    fi
}

function require_command() {
    local cmd="$1"
    if ! command -v "$cmd" >/dev/null 2>&1; then
        echo "Installing missing package: $cmd"
        if [[ -x "/usr/bin/apt-get" ]]; then
            apt-get update -qq
            apt-get install -y -qq "$cmd"
        elif [[ -x "/usr/bin/yum" ]]; then
            yum install -y "$cmd"
        else
            echo "Package manager not found. Please install '$cmd' manually."
            exit 1
        fi
    fi
}

function show_server_info() {
    printf "\nServer information:\n"
    uname -a
    echo "--"
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        echo "OS: $PRETTY_NAME"
    fi
    lsb_release -a 2>/dev/null || true
    echo "CPU:" $(grep -m1 'model name' /proc/cpuinfo | sed 's/.*: //' || true)
    echo "Memory:" && free -h
    echo "Disk root:" && df -h / | sed -n '1,2p'
    echo "Swap:" && swapon --show || echo "No swap active"
    echo "--"
}

function read_swap_size() {
    echo "Enter the swap size you want to create (example: 4G, 8192M, 2G)."
    read -rp "Swap size [${DEFAULT_SWAP_SIZE}]: " SWAP_SIZE
    SWAP_SIZE=${SWAP_SIZE:-$DEFAULT_SWAP_SIZE}
    echo "Requested swap size: $SWAP_SIZE"
}

function read_webhook() {
    read -rp "Enter Discord webhook URL for setup status updates (leave empty to skip): " WEBHOOK_URL
    WEBHOOK_URL=$(echo "$WEBHOOK_URL" | xargs)
}

function send_discord() {
    local title="$1"
    local message="$2"
    if [[ -z "$WEBHOOK_URL" ]]; then
        return
    fi

    local json
    json=$(cat <<EOF
{
  "username": "VPS Monitor",
  "embeds": [
    {
      "title": "$title",
      "description": "$message",
      "color": 65280,
      "timestamp": "$(date --utc +%Y-%m-%dT%H:%M:%SZ)"
    }
  ]
}
EOF
)
    curl -s -H "Content-Type: application/json" -d "$json" "$WEBHOOK_URL" >/dev/null 2>&1 || true
}

function create_swap() {
    if swapon --show | grep -q '^/swapfile'; then
        echo "Swapfile already active at /swapfile. Skipping creation."
        return
    fi

    if [[ -f "$SWAP_FILE" ]]; then
        echo "Found existing $SWAP_FILE. Disabling and recreating."
        swapoff "$SWAP_FILE" || true
        rm -f "$SWAP_FILE"
    fi

    local size_bytes
    size_bytes=$(numfmt --from=iec "$SWAP_SIZE" 2>/dev/null || true)
    if [[ -z "$size_bytes" || "$size_bytes" -le 0 ]]; then
        echo "ERROR: Invalid swap size '$SWAP_SIZE'."
        exit 1
    fi
    local size_mb=$((size_bytes / 1024 / 1024))

    local fs_type
    fs_type=$(df -T / 2>/dev/null | awk 'NR==2 {print $2}')
    if [[ "$fs_type" == "overlay" || "$fs_type" == "aufs" || "$fs_type" == "overlayfs" ]]; then
        echo "WARNING: root filesystem is $fs_type; swapfile creation may fail in container/overlay environments."
    fi

    echo "Creating swap file: $SWAP_FILE"
    if command -v fallocate >/dev/null 2>&1; then
        if ! fallocate -l "$SWAP_SIZE" "$SWAP_FILE" 2>/dev/null; then
            echo "fallocate failed; creating a zeroed file with dd instead."
            dd if=/dev/zero of="$SWAP_FILE" bs=1M count="$size_mb" status=none
        fi
    else
        dd if=/dev/zero of="$SWAP_FILE" bs=1M count="$size_mb" status=none
    fi

    sync
    chmod 600 "$SWAP_FILE"
    mkswap "$SWAP_FILE"

    if ! swapon "$SWAP_FILE" 2>/dev/null; then
        echo "swapon failed with fallocate swap file. Retrying with a fully zeroed dd file."
        rm -f "$SWAP_FILE"
        dd if=/dev/zero of="$SWAP_FILE" bs=1M count="$size_mb" status=none
        sync
        chmod 600 "$SWAP_FILE"
        mkswap "$SWAP_FILE"
        if ! swapon "$SWAP_FILE"; then
            echo "ERROR: swapon still failed. This filesystem may not support swap files (overlay/containers)."
            exit 1
        fi
    fi

    if ! grep -q '^/swapfile' /etc/fstab 2>/dev/null; then
        echo "$SWAP_FILE none swap sw 0 0" >> /etc/fstab
    fi
    echo "Swap is now active."
}

function optimize_system() {
    echo "Applying Ubuntu/Linux performance tuning settings..."
    cat >/etc/sysctl.d/99-vps-swap-optimize.conf <<EOF
vm.swappiness = 30
vm.vfs_cache_pressure = 50
vm.dirty_ratio = 15
vm.dirty_background_ratio = 5
fs.inotify.max_user_watches = 524288
net.core.default_qdisc = fq_codel
net.ipv4.tcp_congestion_control = cubic
EOF
    sysctl --system >/dev/null 2>&1 || true

    echo "Applying kernel scheduler and responsiveness optimizations"
    if [[ -f /etc/default/grub ]]; then
        if ! grep -q 'swapaccount=1' /etc/default/grub; then
            sed -i 's/GRUB_CMDLINE_LINUX="\(.*\)"/GRUB_CMDLINE_LINUX="\1 swapaccount=1"/' /etc/default/grub || true
            update-grub >/dev/null 2>&1 || true
        fi
    fi
}

function install_helpers() {
    echo "Installing helpful tools: curl, htop, lm-sensors..."
    if [[ -x "/usr/bin/apt-get" ]]; then
        apt-get update -qq
        apt-get install -y -qq curl htop lm-sensors
    elif [[ -x "/usr/bin/yum" ]]; then
        yum install -y curl htop lm_sensors
    fi
}

function show_summary() {
    printf "\nSetup completed.\n"
    free -h
    swapon --show
    printf "\nSystem configuration file: /etc/sysctl.d/99-vps-swap-optimize.conf\n"
    echo "Swap file: $SWAP_FILE"
}

function main() {
    header
    check_root
    show_server_info
    read_swap_size
    read_webhook

    send_discord "VPS Setup Started" "Swap setup has started on $(hostname). Requested swap size: $SWAP_SIZE."
    install_helpers
    create_swap
    optimize_system
    show_summary
    send_discord "VPS Setup Completed" "Swap setup finished on $(hostname). Swap size: $SWAP_SIZE. Server is optimized and ready."

    echo "\nIf you provided a Discord webhook, status updates were sent."
    echo "Reboot recommended for full sysctl and GRUB kernel parameter application."
}

main "$@"
