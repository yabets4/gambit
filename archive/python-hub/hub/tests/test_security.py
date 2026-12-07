import tempfile
import unittest
from pathlib import Path
from unittest import mock

from fastapi.testclient import TestClient

from hub import config, security, server

LOCAL = "http://127.0.0.1:8765"
CLIENT = {security.CLIENT_HEADER: "test"}


def client(ip: str, base: str = LOCAL) -> TestClient:
    # No `with`: startup (DB, job workers) stays off.
    return TestClient(server.app, base_url=base, client=(ip, 50000))


class SecurityTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        tmp = Path(self.tmp.name)
        self.patches = [
            mock.patch.object(security, "DEVICES_PATH", tmp / "devices.json"),
            mock.patch.object(config, "TOKEN_PATH", tmp / "token.txt"),
            mock.patch.object(config, "SETTINGS_PATH", tmp / "settings.json"),
            mock.patch.object(server.jobs, "enqueue", return_value=1),
        ]
        for p in self.patches:
            p.start()
        server._pair.update(code=None, expires=0.0)
        server._pair_limit.reset()

    def tearDown(self):
        for p in self.patches:
            p.stop()
        self.tmp.cleanup()

    def _pair(self, ip: str = "192.168.1.20", name: str = "Pixel") -> str:
        code = client("127.0.0.1").post("/api/pair/start", headers=CLIENT).json()["code"]
        r = client(ip, "http://192.168.1.10:8765").post("/api/pair/claim", json={"code": code, "name": name})
        self.assertEqual(r.status_code, 200, r.text)
        return r.json()["token"]

    # ---- same-PC calls ----

    def test_local_write_needs_client_header(self):
        self.assertEqual(client("127.0.0.1").post("/api/sync").status_code, 403)
        self.assertEqual(client("127.0.0.1").post("/api/sync", headers=CLIENT).status_code, 200)

    def test_local_reads_need_no_header(self):
        self.assertEqual(client("127.0.0.1").get("/api/ping").status_code, 200)

    def test_dns_rebinding_host_is_not_local(self):
        r = client("127.0.0.1", "http://evil.example:8765").post("/api/sync", headers=CLIENT)
        self.assertEqual(r.status_code, 401)

    def test_proxied_request_is_not_local(self):
        r = client("127.0.0.1").post("/api/sync", headers={**CLIENT, "X-Forwarded-For": "8.8.8.8"})
        self.assertEqual(r.status_code, 401)

    def test_shutdown_only_local(self):
        token = self._pair()
        r = client("192.168.1.20", "http://192.168.1.10:8765").post("/api/shutdown", headers={"X-Hub-Token": token})
        self.assertEqual(r.status_code, 403)

    # ---- settings ----

    def test_remote_cannot_set_engine_path_or_ollama_url(self):
        token = self._pair()
        remote = client("192.168.1.20", "http://192.168.1.10:8765")
        h = {"X-Hub-Token": token}
        self.assertEqual(remote.put("/api/settings", json={"stockfish_path": "C:/evil.exe"}, headers=h).status_code, 403)
        self.assertEqual(remote.put("/api/settings", json={"ollama_url": "http://10.0.0.1"}, headers=h).status_code, 403)
        self.assertEqual(remote.put("/api/settings", json={"chesscom_username": "x"}, headers=h).status_code, 200)

    def test_local_engine_path_must_be_stockfish(self):
        r = client("127.0.0.1").put("/api/settings", json={"stockfish_path": "C:/Windows/notepad.exe"}, headers=CLIENT)
        self.assertEqual(r.status_code, 400)

    # ---- pairing and device tokens ----

    def test_remote_needs_token(self):
        remote = client("192.168.1.20", "http://192.168.1.10:8765")
        self.assertEqual(remote.get("/api/games").status_code, 401)
        self.assertEqual(remote.get("/api/ping").status_code, 200)

    def test_wrong_codes_from_one_ip_do_not_block_another(self):
        code = client("127.0.0.1").post("/api/pair/start", headers=CLIENT).json()["code"]
        wrong = "000000" if code != "000000" else "111111"
        attacker = client("192.168.1.66", "http://192.168.1.10:8765")
        for _ in range(security.PairLimiter.PER_CLIENT):
            self.assertEqual(attacker.post("/api/pair/claim", json={"code": wrong}).status_code, 401)
        self.assertEqual(attacker.post("/api/pair/claim", json={"code": code}).status_code, 429)
        phone = client("192.168.1.20", "http://192.168.1.10:8765")
        self.assertEqual(phone.post("/api/pair/claim", json={"code": code}).status_code, 200)

    def test_each_device_gets_own_token_and_can_be_revoked(self):
        t1, t2 = self._pair(name="A"), self._pair(ip="192.168.1.21", name="B")
        self.assertNotEqual(t1, t2)
        devices = client("127.0.0.1").get("/api/devices").json()
        self.assertEqual([d["name"] for d in devices], ["A", "B"])
        self.assertNotIn("hash", devices[0])
        remote = client("192.168.1.20", "http://192.168.1.10:8765")
        self.assertNotEqual(remote.get("/api/ping", headers={"X-Hub-Token": t1}).status_code, 401)
        r = client("127.0.0.1").delete(f"/api/devices/{devices[0]['id']}", headers=CLIENT)
        self.assertEqual(r.status_code, 200)
        self.assertEqual(remote.get("/api/jobs", headers={"X-Hub-Token": t1}).status_code, 401)
        self.assertFalse(security.check_token("not-a-token"))
        self.assertTrue(security.check_token(t2))

    def test_device_list_only_local(self):
        token = self._pair()
        r = client("192.168.1.20", "http://192.168.1.10:8765").get("/api/devices", headers={"X-Hub-Token": token})
        self.assertEqual(r.status_code, 403)

    def test_legacy_token_keeps_working(self):
        config.TOKEN_PATH.write_text("old-token", encoding="utf-8")
        self.assertTrue(security.check_token("old-token"))
        self.assertFalse(config.TOKEN_PATH.exists())
        self.assertEqual(security.list_devices()[0]["name"], "Paired before this update")


class HostNameTest(unittest.TestCase):
    def test_parse(self):
        self.assertEqual(security._host_name("127.0.0.1:8765"), "127.0.0.1")
        self.assertEqual(security._host_name("[::1]:8765"), "::1")
        self.assertEqual(security._host_name("LocalHost"), "localhost")
        self.assertEqual(security._host_name("evil.example:80"), "evil.example")


if __name__ == "__main__":
    unittest.main()
