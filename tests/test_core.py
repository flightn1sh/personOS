import os
import unittest
from datetime import datetime, timedelta, timezone
from unittest.mock import patch

from fastapi.testclient import TestClient
from personOS.api import create_app
from personOS import mcp


class CoreTests(unittest.TestCase):
    def setUp(self):
        self.now = datetime(2026, 3, 9, 5, 30, tzinfo=timezone.utc)
        self.token = "test-only-" * 4
        self.app = create_app("sqlite://", self.token, "America/New_York", lambda: self.now)
        self.addCleanup(self.app.state.engine.dispose)
        self.client = TestClient(self.app, headers={"Authorization": "Bearer " + self.token})
        self.addCleanup(self.client.close)

    def post(self, path, **payload):
        res = self.client.post(path, json=payload)
        self.assertEqual(res.status_code, 200, res.text)
        return res.json()

    def today(self):
        return self.client.get("/today").json()

    def test_access(self):
        with self.assertRaises(RuntimeError):
            create_app("sqlite://", "short")
        for route in ("today", "events", "context", "goals", "voice/state"):
            self.assertEqual(self.client.get("/"+route, headers={"Authorization": "Bearer bad"}).status_code, 401)
        self.assertEqual(self.client.get("/health").json(), {"status": "ok"})
        self.assertEqual(self.client.get("/today").headers["cache-control"], "no-store")
        self.assertEqual(self.client.post("/plan", json={"goal_id":"missing", "title":"test"}).status_code, 409)
        self.assertEqual(self.client.post("/plan", json={"title":"  "}).status_code, 422)
        self.assertEqual(self.today()["plan"], [])

    def test_progress_local_week_and_dedup(self):
        self.post("/goals", id="practice", title="Practice", period="week", unit="minutes", target=100)
        data = dict(goal_id="practice", kind="progress", title="Practice", source="import")
        self.post("/events", **data, occurred_at="2026-03-09T03:59:00Z", value=55)
        self.assertIsNone(self.today()["goals"][0]["progress"])
        self.post("/events", **data, occurred_at="2026-03-09T04:00:00Z", value=10)
        first = self.post("/events", **data, external_id="1", value=90)
        second = self.post("/events", **data, external_id="1", value=20)
        self.assertEqual(first["id"], second["id"])
        self.post("/events", **data, occurred_at="2026-03-09T06:00:00Z", value=50)
        self.assertEqual(self.today()["goals"][0]["progress"], 30)
        self.assertEqual(len(self.client.get("/events?kind=progress").json()), 4)

    def test_snapshot(self):
        self.post("/goals", id="reserve", title="Reserve", unit="USD")
        for v in (123.45, 120.25):
            self.now += timedelta(seconds=1)
            self.post("/events", title="Snapshot", kind="measurement", goal_id="reserve", value=v)
        self.assertEqual(self.today()["goals"][0]["progress"], 120.25)

    def test_plan_and_voice(self):
        self.post("/plan", title="Read", priority=2)
        first = self.post("/plan", title="Walk", priority=1)
        self.assertEqual(self.today()["next"]["id"], first["id"])
        self.assertIn("Walk", self.post("/voice", transcript="What's next?")["reply"])
        for _ in range(2):
            self.post("/plan/"+first["id"]+"/complete")
        self.assertEqual(self.today()["next"]["title"], "Read")
        self.assertEqual(len(self.client.get("/events?kind=completed").json()), 1)
        self.post("/context", key="Routine", value="Afternoons")
        self.assertEqual(self.post("/voice", transcript="What do you remember about routine?")["reply"], "Afternoons")
        self.post("/voice", transcript="A note", context={"channel": "test"})
        self.assertEqual(self.client.get("/events?kind=note").json()[0]["metadata"]["channel"], "test")
        self.post("/review", notes="Good")
        self.post("/review", notes="Great")
        self.assertEqual(self.today()["review"], "Great")

    def test_state(self):
        self.post("/voice/state", state="listening")
        self.assertEqual(self.client.get("/voice/state").json()["state"], "listening")
        with patch("personOS.api.time") as t:
            t.monotonic.return_value = float("inf")
            self.assertEqual(self.client.get("/voice/state").json()["state"], "idle")
        self.assertFalse(self.today()["events"])

    def test_task_sync(self):
        item = dict(title="An action", kind="task", source="tasks", external_id="42")
        self.post("/events", **item)
        ident = self.today()["next"]["id"]
        self.post(f"/plan/{ident}/complete")
        self.assertIsNone(self.today()["next"])
        self.now += timedelta(days=1)
        self.assertEqual(self.today()["next"]["id"], ident)
        self.post("/events", **item, metadata={"status":"done"})
        self.assertFalse(self.today()["plan"])

    def test_mcp(self):
        self.client.headers.pop("Authorization")
        with patch.dict(os.environ, PERSONOS_TOKEN=self.token, PERSONOS_API_URL="http://testserver"), \
                patch("personOS.mcp.httpx.request", self.client.request):
            mcp.remember("Preference", "Mornings")
            self.assertEqual(mcp.get_context()["Preference"], "Mornings")
            item = mcp.add_plan_item("Exercise")
            self.assertEqual(mcp.get_today()["next"]["id"], item["id"])
            self.assertTrue(mcp.complete_plan_item(item["id"])["done"])
            mcp.record_activity("Done")
            self.assertEqual(mcp.list_events(kind="note")[0]["title"], "Done")
            mcp.save_review("Complete")
            self.assertEqual(mcp.get_today()["review"], "Complete")
