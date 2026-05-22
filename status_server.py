#!/usr/bin/env python3
import json
import os
import socketserver
import subprocess
import threading
import time
import urllib.error
import urllib.request
from datetime import datetime
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.getenv("VPS_STATUS_PORT", "8080"))
WEBHOOK_URL = os.getenv("DISCORD_WEBHOOK_URL", "").strip()
HEARTBEAT_SECONDS = int(os.getenv("VPS_STATUS_HEARTBEAT_SECONDS", "300"))
HOST_NAME = os.getenv("VPS_STATUS_HOST", "0.0.0.0")


def run_command(cmd):
    try:
        output = subprocess.check_output(cmd, stderr=subprocess.DEVNULL, text=True)
        return output.strip()
    except (subprocess.CalledProcessError, FileNotFoundError):
        return ""


def parse_free():
    output = run_command(["free", "-b"]).splitlines()
    if len(output) < 3:
        return {}
    header = output[0].split()
    values = [line.split() for line in output[1:3]]
    mem = dict(zip(header, values[0]))
    swap = dict(zip(header, values[1]))
    try:
        return {
            "memory": {
                "total": int(mem.get("total", 0)),
                "used": int(mem.get("used", 0)),
                "free": int(mem.get("free", 0)),
                "shared": int(mem.get("shared", 0)),
                "buff_cache": int(mem.get("buff/cache", 0)) if "buff/cache" in mem else int(mem.get("buff/cache", 0)),
                "available": int(mem.get("available", 0)),
            },
            "swap": {
                "total": int(swap.get("total", 0)),
                "used": int(swap.get("used", 0)),
                "free": int(swap.get("free", 0)),
            },
        }
    except (ValueError, IndexError):
        return {}


def parse_disk():
    output = run_command(["df", "-B1", "/"]).splitlines()
    if len(output) < 2:
        return {}
    parts = output[1].split()
    try:
        return {
            "filesystem": parts[0],
            "size": int(parts[1]),
            "used": int(parts[2]),
            "available": int(parts[3]),
            "use_percent": parts[4],
            "mounted_on": parts[5],
        }
    except (IndexError, ValueError):
        return {}


def get_os_release():
    path = "/etc/os-release"
    if not os.path.exists(path):
        return {}
    result = {}
    with open(path, "r", encoding="utf-8") as fh:
        for line in fh:
            if "=" in line:
                key, value = line.strip().split("=", 1)
                result[key] = value.strip('"')
    return result


def gather_status():
    os_release = get_os_release()
    status = {
        "hostname": run_command(["hostname"]),
        "kernel": run_command(["uname", "-sr"]),
        "os": os_release.get("PRETTY_NAME", os_release.get("NAME", "unknown")),
        "uptime": run_command(["uptime", "-p"]),
        "load_average": run_command(["cat", "/proc/loadavg"]).split()[:3],
        "cpu_model": run_command(["grep", "-m1", "model name", "/proc/cpuinfo"]).split(":", 1)[-1].strip() if run_command(["grep", "-m1", "model name", "/proc/cpuinfo"]) else "",
        "memory": parse_free().get("memory", {}),
        "swap": parse_free().get("swap", {}),
        "disk": parse_disk(),
        "timestamp": datetime.utcnow().isoformat() + "Z",
        "webhook_enabled": bool(WEBHOOK_URL),
    }
    return status


def send_discord(title, description):
    if not WEBHOOK_URL:
        return False
    payload = {
        "username": "VPS Status Bot",
        "embeds": [
            {
                "title": title,
                "description": description,
                "color": 3447003,
                "timestamp": datetime.utcnow().isoformat() + "Z",
            }
        ],
    }
    data = json.dumps(payload).encode("utf-8")
    request = urllib.request.Request(WEBHOOK_URL, data=data, headers={"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(request, timeout=10) as response:
            return response.status == 204 or response.status == 200
    except (urllib.error.HTTPError, urllib.error.URLError):
        return False


def heartbeat_loop():
    while True:
        status = gather_status()
        description = (
            f"Host: {status['hostname']}\n"
            f"OS: {status['os']}\n"
            f"Uptime: {status['uptime']}\n"
            f"Load: {' '.join(status['load_average'])}\n"
            f"Memory: {status['memory'].get('used', 0) // 1024 // 1024}MiB / {status['memory'].get('total', 0) // 1024 // 1024}MiB\n"
            f"Swap: {status['swap'].get('used', 0) // 1024 // 1024}MiB / {status['swap'].get('total', 0) // 1024 // 1024}MiB\n"
        )
        send_discord("VPS Heartbeat", description)
        time.sleep(HEARTBEAT_SECONDS)


class StatusRequestHandler(BaseHTTPRequestHandler):
    def _set_headers(self, status=200, content_type="text/html"):
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.end_headers()

    def do_GET(self):
        if self.path.startswith("/api/status"):
            self._set_headers(200, "application/json")
            self.wfile.write(json.dumps(gather_status(), indent=2).encode("utf-8"))
            return

        if self.path.startswith("/api/notify"):
            status = gather_status()
            success = send_discord("VPS Status Update", "Manual status request sent from the web UI.")
            self._set_headers(200, "application/json")
            self.wfile.write(json.dumps({"sent": success, "status": status}, indent=2).encode("utf-8"))
            return

        self._set_headers(200)
        status = gather_status()
        html = f"""
<!DOCTYPE html>
<html lang=\"en\">
<head>
  <meta charset=\"utf-8\">
  <title>VPS Status</title>
  <style>
    body {{ font-family: Arial, sans-serif; background: #111; color: #eee; margin: 0; padding: 20px; }}
    .card {{ background: #1f1f1f; border-radius: 12px; padding: 20px; margin-bottom: 16px; box-shadow: 0 0 20px rgba(0,0,0,0.3); }}
    h1, h2 {{ margin-top: 0; }}
    code {{ background: #222; padding: 4px 8px; border-radius: 6px; display: inline-block; }}
    .button {{ display: inline-block; padding: 10px 14px; margin-top: 8px; background: #4b8cff; color: #fff; border-radius: 8px; text-decoration: none; }}
  </style>
</head>
<body>
  <div class=\"card\"><h1>VPS Status</h1>
    <p><strong>Host:</strong> {status['hostname']}</p>
    <p><strong>OS:</strong> {status['os']}</p>
    <p><strong>Kernel:</strong> {status['kernel']}</p>
    <p><strong>Uptime:</strong> {status['uptime']}</p>
    <p><strong>Load:</strong> {' '.join(status['load_average'])}</p>
    <p><strong>Webhook enabled:</strong> {status['webhook_enabled']}</p>
    <a class=\"button\" href=\"/api/notify\">Send Discord Status</a>
  </div>
  <div class=\"card\"><h2>Memory</h2>
    <p>Total: {status['memory'].get('total', 0) // 1024 // 1024} MiB</p>
    <p>Used: {status['memory'].get('used', 0) // 1024 // 1024} MiB</p>
    <p>Free: {status['memory'].get('free', 0) // 1024 // 1024} MiB</p>
  </div>
  <div class=\"card\"><h2>Swap</h2>
    <p>Total: {status['swap'].get('total', 0) // 1024 // 1024} MiB</p>
    <p>Used: {status['swap'].get('used', 0) // 1024 // 1024} MiB</p>
    <p>Free: {status['swap'].get('free', 0) // 1024 // 1024} MiB</p>
  </div>
  <div class=\"card\"><h2>Disk</h2>
    <p>Mount: {status['disk'].get('mounted_on', '/')}</p>
    <p>Used: {status['disk'].get('used', 0) // 1024 // 1024} MiB</p>
    <p>Available: {status['disk'].get('available', 0) // 1024 // 1024} MiB</p>
    <p>Use %: {status['disk'].get('use_percent', 'n/a')}</p>
  </div>
  <p><code>API: /api/status</code></p>
</body>
</html>
"""
        self.wfile.write(html.encode("utf-8"))

    def log_message(self, format, *args):
        return


def main():
    if WEBHOOK_URL:
        send_discord("VPS Status Service Started", "VPS status server has started and is ready.")
    if HEARTBEAT_SECONDS > 0 and WEBHOOK_URL:
        thread = threading.Thread(target=heartbeat_loop, daemon=True)
        thread.start()
    server = ThreadingHTTPServer((HOST_NAME, PORT), StatusRequestHandler)
    print(f"Starting VPS status server on http://{HOST_NAME}:{PORT}")
    server.serve_forever()


if __name__ == "__main__":
    main()
