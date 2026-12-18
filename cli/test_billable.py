import importlib.machinery
import importlib.util
import io
import json
import os
import stat
import tempfile
import unittest
from pathlib import Path
from unittest import mock

CLI_PATH = Path(__file__).resolve().parent / "billable"


def load_cli_module():
    loader = importlib.machinery.SourceFileLoader("billable_cli", str(CLI_PATH))
    spec = importlib.util.spec_from_loader("billable_cli", loader)
    assert spec is not None
    module = importlib.util.module_from_spec(spec)
    loader.exec_module(module)
    return module


billable = load_cli_module()


class BillableCliTests(unittest.TestCase):
    def setUp(self) -> None:
        self.tmpdir = tempfile.TemporaryDirectory()
        self.config_path = Path(self.tmpdir.name) / "config.json"
        self.env_patcher = mock.patch.dict(
            os.environ,
            {
                "BILLABLE_API_URL": "",
                "BILLABLE_TOKEN": "",
                "NO_COLOR": "1",
            },
            clear=False,
        )
        self.env_patcher.start()
        os.environ.pop("BILLABLE_API_URL", None)
        os.environ.pop("BILLABLE_TOKEN", None)

    def tearDown(self) -> None:
        self.env_patcher.stop()
        self.tmpdir.cleanup()

    def test_status_unconfigured_json_exits_zero(self) -> None:
        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["status", "--json"],
            config_path=self.config_path,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 0)
        data = json.loads(out.getvalue())
        self.assertEqual(
            data,
            {
                "configured": False,
                "state": "unconfigured",
                "apiUrl": billable.DEFAULT_API_URL,
            },
        )

    def test_status_offline_json_exits_zero(self) -> None:
        billable.save_config({"token": "tok-1234567890"}, self.config_path)

        def failing_transport(method, url, headers, body, timeout):
            raise billable.CliError("Network error: timed out", code="NETWORK_ERROR")

        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["status", "--json"],
            config_path=self.config_path,
            transport=failing_transport,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 0)
        data = json.loads(out.getvalue())
        self.assertTrue(data["configured"])
        self.assertTrue(data["offline"])
        self.assertIn("timed out", data["error"])

    def test_status_live_json_and_human_output(self) -> None:
        billable.save_config(
            {"apiUrl": "https://api.example.test", "token": "secret-token-9999"},
            self.config_path,
        )
        calls = []

        def fake_transport(method, url, headers, body, timeout):
            calls.append((method, url, headers.get("Authorization")))
            return 200, json.dumps(
                {
                    "state": "clocked_in",
                    "activeLocation": "in-office",
                    "activeSince": "2026-10-12T08:00:00Z",
                    "targetClockOutUtc": "2026-10-12T16:00:00Z",
                    "serverTime": "2026-10-12T12:00:00Z",
                    "version": 5,
                    "elapsedSeconds": 14400,
                    "remainingTargetSeconds": 14400,
                    "targetProgress": 0.5,
                    "todaySeconds": 14400,
                    "monthSeconds": 210240,
                    "monthlyGoalHours": 80,
                    "monthProgress": 0.73,
                    "paceStatus": "on_track",
                    "latestEvent": {
                        "id": "evt-1",
                        "eventType": "clock_in",
                        "occurredAtUtc": "2026-10-12T08:00:00Z",
                        "location": "in-office",
                    },
                }
            )

        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["status", "--json"],
            config_path=self.config_path,
            transport=fake_transport,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 0)
        self.assertEqual(
            calls[0],
            ("GET", "https://api.example.test/api/v1/live", "Bearer secret-token-9999"),
        )
        data = json.loads(out.getvalue())
        self.assertTrue(data["configured"])
        self.assertFalse(data["offline"])
        self.assertEqual(data["activeLocation"], "in-office")
        self.assertEqual(data["paceStatus"], "on_track")
        self.assertEqual(data["monthProgress"], 0.73)

        human_out, human_err = io.StringIO(), io.StringIO()
        code2 = billable.main(
            ["status"],
            config_path=self.config_path,
            transport=fake_transport,
            stdout=human_out,
            stderr=human_err,
        )
        self.assertEqual(code2, 0)
        rendered = human_out.getvalue()
        self.assertIn("CLOCKED IN", rendered)
        self.assertIn("In-Office", rendered)
        self.assertIn("04:00:00", rendered)
        self.assertIn("58.4 / 80h", rendered)

    def test_status_falls_back_to_legacy_status_on_404(self) -> None:
        billable.save_config({"token": "tok-fallback-1234"}, self.config_path)
        visited = []

        def fallback_transport(method, url, headers, body, timeout):
            visited.append(url)
            if url.endswith("/api/v1/live"):
                return 404, json.dumps({"error": {"code": "NOT_FOUND", "message": "No live"}})
            return 200, json.dumps(
                {
                    "state": "clocked_in",
                    "activeSince": "2026-10-12T08:00:00Z",
                    "targetClockOutUtc": "2026-10-12T12:00:00Z",
                    "serverTime": "2026-10-12T11:40:00Z",
                    "todaySeconds": 13200,
                    "monthSeconds": 72000,
                }
            )

        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["status", "--json"],
            config_path=self.config_path,
            transport=fallback_transport,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 0)
        self.assertEqual(len(visited), 2)
        self.assertTrue(visited[0].endswith("/api/v1/live"))
        self.assertTrue(visited[1].endswith("/api/v1/status"))
        data = json.loads(out.getvalue())
        self.assertEqual(data["activeLocation"], "remote")
        self.assertEqual(data["paceStatus"], "near_target")
        self.assertEqual(data["remainingTargetSeconds"], 1200)
        self.assertEqual(data["monthlyGoalHours"], 80)

    def test_clock_in_out_and_extend_commands(self) -> None:
        billable.save_config({"token": "tok-actions-1234"}, self.config_path)
        recorded = []

        def fake_transport(method, url, headers, body, timeout):
            recorded.append((method, url, json.loads(body.decode("utf-8")) if body else None))
            return 200, json.dumps(
                {
                    "state": "clocked_in",
                    "changed": True,
                    "todaySeconds": 3600,
                    "targetClockOutUtc": "2026-10-12T16:00:00Z",
                }
            )

        out = io.StringIO()
        self.assertEqual(
            billable.main(
                ["in", "--office", "--target", "240", "--offset", "-5", "--source", "desktop_widget", "--json"],
                config_path=self.config_path,
                transport=fake_transport,
                stdout=out,
            ),
            0,
        )
        self.assertEqual(recorded[-1][0], "POST")
        self.assertTrue(recorded[-1][1].endswith("/api/v1/clock-in"))
        self.assertEqual(recorded[-1][2]["location"], "in-office")
        self.assertEqual(recorded[-1][2]["targetMinutes"], 240)
        self.assertEqual(recorded[-1][2]["offsetMinutes"], -5)
        self.assertEqual(recorded[-1][2]["source"], "desktop_widget")

        self.assertEqual(
            billable.main(
                ["extend", "-15", "--json"],
                config_path=self.config_path,
                transport=fake_transport,
                stdout=io.StringIO(),
            ),
            0,
        )
        self.assertEqual(recorded[-1][0], "PATCH")
        self.assertEqual(recorded[-1][2], {"deltaMinutes": -15})

        self.assertEqual(
            billable.main(
                ["extend", "+30", "--json"],
                config_path=self.config_path,
                transport=fake_transport,
                stdout=io.StringIO(),
            ),
            0,
        )
        self.assertEqual(recorded[-1][2], {"deltaMinutes": 30})

        self.assertEqual(
            billable.main(
                ["extend", "clear", "--json"],
                config_path=self.config_path,
                transport=fake_transport,
                stdout=io.StringIO(),
            ),
            0,
        )
        self.assertEqual(recorded[-1][2], {"targetMinutes": None})

        self.assertEqual(
            billable.main(
                ["out", "--offset", "0", "--source", "cli", "--json"],
                config_path=self.config_path,
                transport=fake_transport,
                stdout=io.StringIO(),
            ),
            0,
        )
        self.assertEqual(recorded[-1][0], "POST")
        self.assertTrue(recorded[-1][1].endswith("/api/v1/clock-out"))
        self.assertEqual(recorded[-1][2]["source"], "cli")

    def test_config_commands_mask_token_and_enforce_0600(self) -> None:
        out = io.StringIO()
        self.assertEqual(
            billable.main(
                ["config", "set-url", "https://custom.workers.dev/"],
                config_path=self.config_path,
                stdout=out,
            ),
            0,
        )
        self.assertEqual(
            billable.main(
                ["config", "set-token"],
                config_path=self.config_path,
                stdout=io.StringIO(),
                token_prompt=lambda _: "abcd12345678wxyz",
            ),
            0,
        )

        mode = stat.S_IMODE(self.config_path.stat().st_mode)
        self.assertEqual(mode, 0o600)

        show_out = io.StringIO()
        self.assertEqual(
            billable.main(
                ["config", "show"],
                config_path=self.config_path,
                stdout=show_out,
            ),
            0,
        )
        shown = show_out.getvalue()
        self.assertIn("https://custom.workers.dev", shown)
        self.assertIn("abcd…wxyz", shown)
        self.assertNotIn("abcd12345678wxyz", shown)

    def test_config_set_url_validation_and_insecure_http_guard(self) -> None:
        # Localhost HTTP URLs are allowed without flag
        for local_url in (
            "http://localhost:8787/",
            "http://127.0.0.1:8787",
            "http://[::1]:8787",
        ):
            out, err = io.StringIO(), io.StringIO()
            code = billable.main(
                ["config", "set-url", local_url],
                config_path=self.config_path,
                stdout=out,
                stderr=err,
            )
            self.assertEqual(code, 0, msg=f"Expected {local_url} to succeed: {err.getvalue()}")
            self.assertEqual(billable.load_config(self.config_path)["apiUrl"], local_url.rstrip("/"))

        # Non-localhost HTTP is rejected by default
        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["config", "set-url", "http://api.example.com"],
            config_path=self.config_path,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 1)
        self.assertIn("allow-insecure-http", err.getvalue())

        # Non-localhost HTTP succeeds with explicit --allow-insecure-http
        out, err = io.StringIO(), io.StringIO()
        code = billable.main(
            ["config", "set-url", "--allow-insecure-http", "http://api.example.com/"],
            config_path=self.config_path,
            stdout=out,
            stderr=err,
        )
        self.assertEqual(code, 0)
        self.assertEqual(billable.load_config(self.config_path)["apiUrl"], "http://api.example.com")

        # Malformed URLs are rejected
        for bad_url in (
            "ftp://example.com",
            "https://",
            "https://bad host.example.com",
            "https://example.com:notaport",
            "not-a-url",
            "   ",
        ):
            out, err = io.StringIO(), io.StringIO()
            code = billable.main(
                ["config", "set-url", bad_url],
                config_path=self.config_path,
                stdout=out,
                stderr=err,
            )
            self.assertEqual(code, 1, msg=f"Expected {bad_url!r} to be rejected")


if __name__ == "__main__":
    unittest.main()
