import os
import runpy
import sqlite3
import tempfile
import unittest
import time
from pathlib import Path
from unittest.mock import patch

from app import create_app

setup = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/03a-setup-customers.py"))
seed = setup["seed"]
API = "/support/api/"


class Portal(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.path = Path(tmp.name) / "tickets.db"
        self.backups = self.path.parent / "backups"
        self.db = sqlite3.connect(self.path)
        self.addCleanup(self.db.close)
        seed["seed"](self.db)
        self.db.executemany("UPDATE customers SET name=? WHERE id=?",
                            [(n, i) for i, n in enumerate(setup["LEGACY"], 1)])
        self.db.commit()
        self.before = self.records()
        self.backup = setup["migrate"](self.path, self.backups, {})
        with patch.dict(os.environ, PORTAL_SECRET="test", PORTAL_DATABASE=str(self.path)):
            self.app = create_app()
        self.app.testing = True
        self.client = self.app.test_client()

    def records(self):
        return [self.db.execute("SELECT * FROM " + table + " ORDER BY id").fetchall()
                for table in ("tickets", "agents", "ticket_comments")]

    def post(self, url, **data):
        with self.client.session_transaction(path="/support") as sess:
            token = sess["csrf"]
        return self.client.post(API + url, json=data, headers={"X-CSRF-Token": token})

    def login(self, name="alice", password="Alice-Lab-2026!"):
        self.client.get("/support")
        return self.post("login", name=name, password=password)

    def test_migration(self):
        original = sqlite3.connect(self.backup)
        self.addCleanup(original.close)
        self.assertEqual(original.execute("SELECT name FROM customers WHERE id=1").fetchone()[0], "Alex Morgan")
        accounts = "SELECT * FROM customer_accounts ORDER BY id"
        first = self.db.execute(accounts).fetchall()
        self.assertEqual(len(first), 5)
        self.assertNotIn("Alice-Lab", repr(first))
        setup["migrate"](self.path, self.backups, {"alice": "changed"})
        self.assertEqual(self.db.execute(accounts).fetchall(), first)
        self.assertEqual(self.before, self.records())
        self.assertEqual(len(self.before[0]), len(seed["TICKETS"]))
        self.assertEqual(self.db.execute("SELECT count(*) FROM audit_logs").fetchone()[0], 5)
        self.assertEqual(self.db.execute("SELECT count(*) FROM account_links").fetchone()[0], 0)
        self.db.execute("UPDATE customers SET name='Unexpected' WHERE id=5")
        self.db.commit()
        with self.assertRaises(ValueError):
            setup["migrate"](self.path, self.backups, {})

    def test_configured_initial_password_and_rollback(self):
        path = self.path.with_name("fresh.db")
        db = sqlite3.connect(path)
        self.addCleanup(db.close)
        seed["seed"](db)
        with self.assertRaises(ValueError):
            setup["migrate"](path, self.backups, {"emma": ""})
        self.assertIsNone(db.execute(
            "SELECT name FROM sqlite_master WHERE name='customer_accounts'").fetchone())
        setup["migrate"](path, self.backups, {"alice": "custom test password"})
        self.app.config["DATABASE"] = str(path)
        self.assertEqual(self.login().status_code, 401)
        self.assertEqual(self.login(password="custom test password").status_code, 200)

    def test_customers(self):
        for cid, name, email, company, plan in seed["CUSTOMERS"]:
            user = email.split("@")[0]
            self.assertEqual(email, user + "@werkblick.example")
            self.assertEqual(company, "Werkblick Software")
            with self.subTest(user=user):
                result = self.login(user, user.title() + "-Lab-2026!")
                self.assertEqual(result.status_code, 200)
                for flag in ["HttpOnly", "SameSite=Strict", "Path=/support"]:
                    self.assertIn(flag, result.headers["Set-Cookie"])
                page = self.client.get("/support/dashboard")
                self.assertEqual(page.status_code, 200)
                self.assertIn(b'href="http://10.10.10.10:8080/" target="_blank" rel="noopener noreferrer"', page.data)
                self.assertNotIn(b'id="ask"', page.data)
                self.assertFalse(any(rule.rule.endswith("/chat") for rule in self.app.url_map.iter_rules()))
                self.assertEqual(page.headers["Cache-Control"], "no-store")
                data = self.client.get(API + "tickets?customer_id=2").json
                self.assertEqual((data["name"], data["company"], data["plan"]), (name, company, plan.title()))
                own = [r[0] for r in self.before[0] if r[1] == cid]
                self.assertEqual(sorted(t["id"] for t in data["tickets"]), own)
                missing = self.client.get(API + "tickets/999").json
                for tid in range(1, 16):
                    detail = self.client.get(API + f"tickets/{tid}")
                    if tid not in own:
                        self.assertEqual(detail.status_code, 404)
                        self.assertEqual(detail.json, missing)
                        continue
                    self.assertEqual(detail.status_code, 200)
                    public = [r[3] for r in self.before[2] if r[1] == tid and not r[4]]
                    self.assertEqual([r["body"] for r in detail.json["replies"]], public)
                self.assertEqual(self.post("logout").status_code, 200)
                self.assertEqual(self.client.get(API + "tickets").status_code, 401)
        self.assertNotIn("Lab-2026", repr(self.db.execute("SELECT * FROM audit_logs").fetchall()))

    def test_auth(self):
        self.assertEqual(self.client.get("/support/dashboard").location, "/support")
        self.assertEqual(self.client.post(API + "login", json={}).status_code, 403)
        for name in ("alice", "unknown"):
            result = self.login(name, "bad")
            self.assertEqual(result.status_code, 401)
            self.assertEqual(result.json["error"], "Invalid username or password.")
        self.assertEqual(self.login("ALICE@WERKBLICK.EXAMPLE").status_code, 200)
        for url in ("logout", "tickets"):
            self.assertEqual(self.client.post(API + url, json={}).status_code, 403)
        self.db.execute("UPDATE customer_accounts SET is_active=0 WHERE customer_id=1")
        self.db.commit()
        self.assertEqual(self.client.get(API + "tickets/1").status_code, 401)
        self.assertEqual(self.login().status_code, 401)

    def test_no_idle_expiry(self):
        self.login()
        cookie = self.client.get_cookie("werkblick", path="/support")
        self.assertIsNone(cookie.expires)
        with patch("time.time", return_value=time.time() + 86400 * 45):
            self.assertEqual(self.client.get(API + "tickets").status_code, 200)
        self.post("logout")
        self.assertEqual(self.client.get(API + "tickets").status_code, 401)

    def test_submit_and_expire(self):
        with patch.dict(os.environ, PORTAL_SECRET="test", PORTAL_DATABASE=str(self.path),
                        SESSION_MINUTES="30"):
            self.client = create_app().test_client()
        self.login()
        response = self.post("tickets", customer_id=2, subject="<test>", category="bug", body="test")
        self.assertEqual(response.status_code, 201)
        tid = response.json["id"]
        self.assertEqual(self.db.execute("SELECT customer_id FROM tickets WHERE id=?", (tid,)).fetchone(), (1,))
        with patch("time.time", return_value=time.time() + 1900):
            self.assertEqual(self.client.get(API + "tickets").status_code, 401)

    def test_submission_queue_and_retries(self):
        for cid, name, email, company, plan in seed["CUSTOMERS"]:
            user = email.split("@")[0]
            self.login(user, user.title() + "-Lab-2026!")
            data = dict(subject="Test & <example>", category="bug", body="line one\nline two",
                        customer_id=99, priority="urgent", status="closed", request_id="a"*32)
            for bad in (dict(subject="  "), dict(subject="s"*121), dict(body="x"*3001),
                        dict(body=" "), dict(category="unknown"), dict(request_id="bad")):
                self.assertEqual(self.post("tickets", **(data | bad)).status_code, 400)
            result = self.post("tickets", **data)
            tid = result.json["id"]
            self.assertEqual(result.status_code, 201)
            self.assertEqual(result.json["index_status"], "pending")
            self.assertEqual(self.post("tickets", **data).json["id"], tid)
            self.assertEqual(self.post("tickets", **(data | {"body": "changed"})).status_code, 409)
            self.assertEqual(self.db.execute("""SELECT customer_id,priority,t.status,d.status,body
                FROM tickets t JOIN document_index_status d ON t.id=d.ticket_id WHERE t.id=?""",
                (tid,)).fetchone(), (cid, "normal", "open", "pending", data["body"]))
            self.post("logout")
        self.assertEqual(self.db.execute("SELECT COUNT(*) FROM tickets").fetchone()[0],
                         len(seed["TICKETS"]) + len(seed["CUSTOMERS"]))
        self.assertEqual(self.db.execute(
            "SELECT count(*) FROM audit_logs WHERE event_type='submit'").fetchone()[0], 5)

    def test_audit_failure_rolls_back_job_and_ticket(self):
        self.login()
        self.db.execute("""CREATE TRIGGER reject_submit BEFORE INSERT ON audit_logs
            WHEN NEW.event_type='submit' BEGIN SELECT RAISE(ABORT,'test'); END""")
        self.assertEqual(self.post("tickets", subject="x", category="bug", body="y").status_code, 503)
        self.assertEqual(self.db.execute("SELECT count(*) FROM tickets").fetchone()[0], len(seed["TICKETS"]))
        self.assertEqual(self.db.execute("SELECT count(*) FROM document_index_status").fetchone()[0], len(seed["TICKETS"]))

    def test_health(self):
        self.assertEqual(self.client.get("/health").json, {"status": "ok", "database": "connected"})
        for url in ("/", "/static/glass.jpg", "/static/style.css", "/static/portal.js"):
            with self.client.get(url) as result:
                self.assertEqual(result.status_code, 200)
        path = self.path.with_name("missing.db")
        self.app.config["DATABASE"] = str(path)
        for url in ("/health", "/support", API + "tickets"):
            result = self.client.get(url)
            self.assertEqual(result.status_code, 503)
            self.assertNotIn(b"missing.db", result.data)
        self.assertFalse(path.exists())


if __name__ == "__main__":
    unittest.main()
