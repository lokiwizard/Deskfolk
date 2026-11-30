"""Exercise the native client's authenticated upload and download endpoints using disposable data."""
import http.client
from http.client import HTTPMessage
import json
import os
from pathlib import Path
import secrets
import subprocess
import sys
import tempfile
import time
import unittest
from typing import Any
from urllib.parse import quote, urlsplit

from workroom import BASE, UPLOAD_LIMIT


class AttachmentHTTPTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        temp = tempfile.TemporaryDirectory()
        cls.addClassCleanup(temp.cleanup)
        folder = Path(temp.name)
        endpoint = folder / "endpoint"
        cls.token = secrets.token_hex(20)
        packaged = os.environ.get("DESKFOLK_TEST_SERVICE")
        launcher = [packaged] if packaged else [sys.executable, str(BASE / "app.py")]
        process = subprocess.Popen(
            launcher + ["--data", str(folder / "workspace"), "--port", "0", "--endpoint-file", str(endpoint)],
            env={**os.environ, "WORKROOM_TOKEN": cls.token, "DESKFOLK_OFFLINE_TEST": "1"},
            stdout=subprocess.DEVNULL, stderr=subprocess.PIPE,
        )
        def stop() -> None:
            if process.poll() is None:
                process.terminate()
            try:
                process.communicate(timeout=10)
            except subprocess.TimeoutExpired:
                process.kill()
                process.communicate()
        cls.addClassCleanup(stop)
        deadline = time.monotonic() + 15
        while not endpoint.exists():
            if process.poll() is not None:
                raise RuntimeError(process.stderr.read().decode(errors="replace"))
            if time.monotonic() >= deadline:
                raise TimeoutError("Local attachment service did not start")
            time.sleep(.04)
        cls.port = urlsplit(endpoint.read_text()).port

    def request(self, method: str, path: str, data: bytes | None = None, **headers: str) -> tuple[int, HTTPMessage, bytes]:
        headers.setdefault("Authorization", "Bearer " + self.token)
        conn = http.client.HTTPConnection("127.0.0.1", self.port, timeout=6)
        try:
            conn.request(method, path, body=data, headers=headers)
            response = conn.getresponse()
            return response.status, response.headers, response.read()
        finally:
            conn.close()

    def post_json(self, path: str, value: dict[str, Any]) -> dict[str, Any]:
        status, _, body = self.request("POST", path, json.dumps(value).encode(), **{"Content-Type": "application/json"})
        self.assertIn(status, (200, 201), body)
        return json.loads(body)

    def room(self, name: str) -> int:
        profile = self.post_json("/api/profiles", {"provider": "codex", "model": "offline"})["profile"]
        member = {"profile": profile, "name": "Alex", "role_title": "Editor", "role_prompt": "Review", "avatar": "anime:01"}
        return self.post_json("/api/rooms", {"title": name, "members": [member]})["room"]

    def test_attachment_access_versions_and_archives(self) -> None:
        room, peer = self.room("Reports"), self.room("Other")
        url = f"/api/rooms/{room}/files"
        name = "预算 + Q&A #1.xlsx"
        query = "?name=" + quote(name, safe="")
        headers = {"Content-Type": "application/octet-stream"}
        raw = b"PK\x03\x04" + b"\0\xff\xe0" * 120_000
        status, _, body = self.request("POST", url + query, raw, **headers)
        self.assertEqual(status, 201, body)
        fid = json.loads(body)["file"]
        download = f"{url}/{fid}"
        status, info, copy = self.request("GET", download)
        self.assertEqual((status, copy), (200, raw))
        self.assertEqual(info["Content-Length"], str(len(raw)))
        self.assertEqual(info["Content-Type"], "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet")
        self.assertIn(quote(name, safe=""), info["Content-Disposition"])
        self.assertEqual(self.request("GET", f"/api/rooms/{peer}/files/{fid}")[0], 404)
        self.assertEqual(self.request("GET", download, Authorization="")[0], 403)
        self.assertEqual(self.request("POST", url+query, raw[:1], Origin="https://example.org", **headers)[0], 403)
        self.post_json(f"/api/rooms/{room}/delete_file", {"file": fid})
        self.assertEqual(self.request("GET", download)[0], 404)
        self.post_json(url, {"name": "legacy.md", "content": "# Older client"})
        self.post_json(f"/api/rooms/{room}/disband", {})
        self.assertEqual(self.request("POST", url+query, b"", **headers)[0], 400)
        state = json.loads(self.request("GET", f"/api/state?room={room}")[2])
        self.assertEqual([f["name"] for f in state["files"]], ["legacy.md"])
        self.assertEqual(self.request("GET", f"{url}/{state['files'][0]['id']}")[2], b"# Older client")

    def test_upload_rejects_invalid_requests_before_reading_payload(self) -> None:
        room = self.room("Boundaries")
        url = f"/api/rooms/{room}/files"
        headers = {"Content-Type": "application/octet-stream"}
        for query in ("", "?name=", "?name=..%2Fx", "?name=x&name=y"):
            self.assertEqual(self.request("POST", url+query, b"", **headers)[0], 400)
        self.assertEqual(self.request("POST", url+"?name=x", b"", **headers, **{"Content-Length": str(UPLOAD_LIMIT+1)})[0], 413)
        self.assertEqual(self.request("POST", url+"?name=x", b"bad", **{"Content-Type": "text/plain"})[0], 415)
        state = json.loads(self.request("GET", f"/api/state?room={room}")[2])
        self.assertEqual(state["files"], [])
