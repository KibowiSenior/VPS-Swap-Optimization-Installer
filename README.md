# VPS Swap & Optimization Installer

This repository installs an Ubuntu-compatible VPS utility that:
- creates and enables disk-backed swap
- applies Linux tuning settings for responsiveness
- sends Discord webhook setup/status updates
- installs a lightweight status web server with a heartbeat
- optionally runs as a systemd service

## Files included

- `install_swap_optimize.sh` — main VPS swap setup and optimization installer
- `status_server.py` — simple HTTP status server with `/api/status` and Discord notification support
- `setup_service.sh` — installs the status server and systemd service
- `vps_status.service` — systemd unit file for the status server
- `.env.example` — sample configuration for the status server
- `README.md` — this documentation

## Requirements

- Ubuntu / Debian-based Linux
- Root or sudo access
- Python 3 installed for the status server
- Internet access for package installation

## Quick install

1. Upload or place the repository files on the VPS.
2. Make the main scripts executable:

```bash
sudo chmod +x install_swap_optimize.sh setup_service.sh
```

3. Run the swap optimization installer:

```bash
sudo ./install_swap_optimize.sh
```

4. Run the status server installer:

```bash
sudo ./setup_service.sh
```

## Using the installers

### `install_swap_optimize.sh`

This script will:
- display server info
- prompt for desired swap size (such as `4G` or `8192M`)
- create `/swapfile`
- enable swap now
- add swap persistence to `/etc/fstab`
- apply tuning settings in `/etc/sysctl.d/99-vps-swap-optimize.conf`
- optionally send Discord notifications if you provide a webhook URL

### `setup_service.sh`

This script will:
- install `python3` if needed
- copy `status_server.py` to `/opt/vps-swap-system`
- create a default `/etc/vps-swap-system.env`
- install the systemd service at `/etc/systemd/system/vps-status.service`
- enable and start the service

## Configure Discord notifications

Edit `/etc/vps-swap-system.env` and set:

```bash
DISCORD_WEBHOOK_URL=https://discord.com/api/webhooks/...
VPS_STATUS_PORT=8080
VPS_STATUS_HOST=0.0.0.0
VPS_STATUS_HEARTBEAT_SECONDS=300
```

Reload the service after changing configuration:

```bash
sudo systemctl daemon-reload
sudo systemctl restart vps-status.service
```

## Status server endpoints

- `http://<your-server>:8080/` — HTML status dashboard
- `http://<your-server>:8080/api/status` — JSON status output
- `http://<your-server>:8080/api/notify` — manual Discord notification trigger

## Recommended post-install

- Reboot the server once after the swap setup and sysctl updates:

```bash
sudo reboot
```

- Check service status:

```bash
sudo systemctl status vps-status.service
```

## Notes

- The swap file is disk-backed and is not the same as RAM, but it allows the system to use available memory more effectively.
- `vm.swappiness` and related settings improve responsiveness on low-memory VPS instances.
- The status server can send heartbeat updates to Discord if `DISCORD_WEBHOOK_URL` is configured.
- If you want a more advanced web dashboard, the current implementation is a lightweight starting point.
- If `df -T /` reports `overlay`, `aufs`, or `overlayfs`, swapfile creation may fail because those filesystems are often used in container-style environments where `swapon` is not allowed.
