"""Local tests for the demo app and the EC2 user data.

Run from the repository root:
    python -m unittest discover tests
"""
import importlib.util
import os
import re
import subprocess
import tempfile
import threading
import unittest
import urllib.request
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parent.parent
os.environ["PORT"] = "0"


def load_server():
    spec = importlib.util.spec_from_file_location("server", ROOT / "app" / "server.py")
    module = importlib.util.module_from_spec(spec)
    # Outside EC2 there is no IMDS: simulate it failing fast
    with mock.patch("urllib.request.urlopen", side_effect=OSError("no imds")):
        spec.loader.exec_module(module)
    return module


server = load_server()


class ServerTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.httpd = server.ThreadingHTTPServer(("127.0.0.1", 0), server.Handler)
        cls.base = f"http://127.0.0.1:{cls.httpd.server_address[1]}"
        threading.Thread(target=cls.httpd.serve_forever, daemon=True).start()

    @classmethod
    def tearDownClass(cls):
        cls.httpd.shutdown()

    def get(self, path, headers=None):
        req = urllib.request.Request(self.base + path, headers=headers or {})
        try:
            with urllib.request.urlopen(req, timeout=3) as resp:
                return resp.status, resp.read().decode(), resp.headers
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode(), e.headers

    def test_health(self):
        status, body, _ = self.get("/health")
        self.assertEqual((status, body), (200, "ok"))

    def test_index_shows_headers_escaped(self):
        status, body, headers = self.get("/", {
            "Via": "1.1 abc.cloudfront.net (CloudFront)",
            "X-Forwarded-For": "<script>203.0.113.10</script>",
        })
        self.assertEqual(status, 200)
        self.assertIn("1.1 abc.cloudfront.net (CloudFront)", body)
        self.assertIn("&lt;script&gt;203.0.113.10&lt;/script&gt;", body)
        self.assertNotIn("<script>", body)
        self.assertIn("desconocido (fuera de EC2)", body)
        self.assertEqual(headers["Cache-Control"], "no-store")

    def test_unknown_path(self):
        self.assertEqual(self.get("/admin")[0], 404)


class IdentityTests(unittest.TestCase):
    def test_imds_v2_flow(self):
        values = iter([b"TOKEN", b"i-0abc", b"10.20.1.25", b"us-east-1a", b"use1-az4"])
        calls = []

        class Resp:
            def __init__(self, data):
                self.data = data

            def read(self):
                return self.data

            def __enter__(self):
                return self

            def __exit__(self, *a):
                pass

        def fake_urlopen(req, timeout):
            calls.append(req)
            return Resp(next(values))

        with mock.patch("urllib.request.urlopen", side_effect=fake_urlopen):
            identity = server.instance_identity()
        self.assertEqual(identity["private_ip"], "10.20.1.25")
        self.assertEqual(identity["availability_zone_id"], "use1-az4")
        self.assertEqual(calls[0].get_method(), "PUT")
        self.assertEqual(calls[1].get_header("X-aws-ec2-metadata-token"), "TOKEN")


class UserDataTests(unittest.TestCase):
    def test_user_data_writes_the_same_server(self):
        script = (ROOT / "app" / "user-data.sh").read_text()
        with tempfile.TemporaryDirectory() as tmp:
            # Run only the part that writes server.py, redirected to a temp folder
            part = script.split("cat > /etc/systemd")[0].replace("/opt/vpco", tmp).replace("set -euo pipefail", "set -eu")
            subprocess.run(["bash", "-c", part], check=True)
            written = Path(tmp, "server.py").read_text()
        self.assertEqual(written.rstrip(), (ROOT / "app" / "server.py").read_text().rstrip())

    def test_user_data_has_no_package_install(self):
        script = (ROOT / "app" / "user-data.sh").read_text()
        self.assertIsNone(re.search(r"\b(dnf|yum|pip)\b", script))


if __name__ == "__main__":
    unittest.main()
