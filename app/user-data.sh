#!/bin/bash
# EC2 user data for the CloudFront VPC origins lab (Amazon Linux 2023).
# No packages are installed: python3 ships with the AMI and the subnet has no internet route.
set -euo pipefail
mkdir -p /opt/vpco
cat > /opt/vpco/server.py <<'PYEOF'
"""Minimal web app for the CloudFront VPC origins lab.

Standard library only: the instance has no internet access, so nothing can be
installed. Serves "/" with the instance identity and "/health" for the ALB.
"""
import html
import json
import os
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

PORT = int(os.environ.get("PORT", "80"))
IMDS = "http://169.254.169.254/latest"


def imds(path, token):
    req = urllib.request.Request(f"{IMDS}/meta-data/{path}", headers={"X-aws-ec2-metadata-token": token})
    with urllib.request.urlopen(req, timeout=1) as resp:
        return resp.read().decode()


def instance_identity():
    # IMDSv2: get a session token first, then read the metadata
    try:
        req = urllib.request.Request(
            f"{IMDS}/api/token", method="PUT",
            headers={"X-aws-ec2-metadata-token-ttl-seconds": "300"},
        )
        with urllib.request.urlopen(req, timeout=1) as resp:
            token = resp.read().decode()
        return {
            "instance_id": imds("instance-id", token),
            "private_ip": imds("local-ipv4", token),
            "availability_zone": imds("placement/availability-zone", token),
            "availability_zone_id": imds("placement/availability-zone-id", token),
        }
    except Exception:
        unknown = "desconocido (fuera de EC2)"
        return {k: unknown for k in ("instance_id", "private_ip", "availability_zone", "availability_zone_id")}


IDENTITY = instance_identity()

PAGE = """<!DOCTYPE html>
<html lang="es"><head><meta charset="UTF-8"><title>CloudFront VPC Origins lab</title>
<style>body{{font-family:system-ui,sans-serif;max-width:720px;margin:40px auto;padding:0 20px}}
td{{padding:6px 12px;border-bottom:1px solid #ddd}}td:first-child{{font-weight:600}}</style></head>
<body><h1>Respuesta desde una subnet privada</h1>
<p>Esta página la sirve una instancia EC2 sin IP pública, detrás de un ALB interno.</p>
<table>
<tr><td>Instance ID</td><td>{instance_id}</td></tr>
<tr><td>IP privada</td><td>{private_ip}</td></tr>
<tr><td>Availability Zone</td><td>{availability_zone} ({availability_zone_id})</td></tr>
<tr><td>Header Via</td><td>{via}</td></tr>
<tr><td>Header X-Forwarded-For</td><td>{xff}</td></tr>
</table></body></html>"""


class Handler(BaseHTTPRequestHandler):
    def _send(self, status, body, content_type):
        data = body.encode("utf-8")
        self.send_response(status)
        self.send_header("Content-Type", content_type)
        self.send_header("Content-Length", str(len(data)))
        self.send_header("Cache-Control", "no-store")
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        if self.path == "/health":
            self._send(200, "ok", "text/plain; charset=utf-8")
            return
        if self.path not in ("/", "/index.html"):
            self._send(404, "not found", "text/plain; charset=utf-8")
            return
        values = {k: html.escape(v) for k, v in IDENTITY.items()}
        # Via is added by CloudFront; X-Forwarded-For by CloudFront and the ALB
        values["via"] = html.escape(self.headers.get("Via", "(sin header Via)"))
        values["xff"] = html.escape(self.headers.get("X-Forwarded-For", "(sin header X-Forwarded-For)"))
        self._send(200, PAGE.format(**values), "text/html; charset=utf-8")

    def log_message(self, fmt, *args):
        print(json.dumps({"client": self.client_address[0], "request": fmt % args}))


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
PYEOF

cat > /etc/systemd/system/vpco.service <<'UNITEOF'
[Unit]
Description=CloudFront VPC origins demo app
After=network-online.target
Wants=network-online.target

[Service]
ExecStart=/usr/bin/python3 /opt/vpco/server.py
Restart=always

[Install]
WantedBy=multi-user.target
UNITEOF

systemctl daemon-reload
systemctl enable --now vpco.service
