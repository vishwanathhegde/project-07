"""Temporary databases and a deterministic in-memory Chroma double."""
import json
import runpy
import sqlite3
import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from documents import InvalidEmbedding, embed, project, read_ticket
import index_worker as worker
from provision import link
from retrieval import respond, search

setup = runpy.run_path(str(Path(__file__).resolve().parents[1] / "scripts/03a-setup-customers.py"))


class Store:
    def __init__(self):
        self.rows = {}

    def upsert(self, ids, documents, embeddings, metadatas):
        self.rows.update(zip(ids, zip(documents, metadatas)))

    def delete(self, ids):
        for key in ids:
            self.rows.pop(key)

    def get(self, where, include):
        rows = {k: v for k, v in self.rows.items() if v[1]["ticket_id"] == where["ticket_id"]}
        return dict(ids=list(rows), documents=[v[0] for v in rows.values()],
                    metadatas=[v[1] for v in rows.values()])

    def query(self, **args):
        self.where = args["where"]
        # Deliberately return every customer's candidates. SQLite must still enforce access.
        return dict(ids=[list(self.rows)], metadatas=[[m for _, m in self.rows.values()]],
                    distances=[[0.2 * i for i in range(len(self.rows))]])


class Rag(unittest.TestCase):
    def setUp(self):
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        path = Path(tmp.name) / "tickets.db"
        self.db = sqlite3.connect(path)
        self.addCleanup(self.db.close)
        setup["seed"]["seed"](self.db)
        setup["migrate"](path, path.parent / "backups", {})
        self.db.row_factory = sqlite3.Row
        with self.db:
            self.db.executemany("""INSERT INTO account_links(customer_id,provider,external_user_id)
                VALUES(?,'openwebui',?)""", [(1, "alice-id"), (2, "bob-id")])
        self.store = Store()
        for module in ("index_worker", "retrieval"):
            self.enterContext(patch(module + ".collection", return_value=self.store))
            self.enterContext(patch(module + ".embed", side_effect=lambda texts: [[1.0]] * len(texts)))

    def state(self):
        return self.db.execute("SELECT * FROM document_index_status WHERE ticket_id=1").fetchone()

    def drain(self):
        while worker.process(self.db):
            pass

    def test_reconcile_and_public_projection(self):
        self.drain()
        self.assertEqual(worker.reconcile(self.db), 0)
        self.assertEqual(len({m["ticket_id"] for _, m in self.store.rows.values()}), 15)
        self.store.rows.pop(next(iter(self.store.rows)))
        self.assertEqual(worker.reconcile(self.db), 1)
        self.drain()
        self.assertEqual(worker.reconcile(self.db), 0)
        with self.db:
            self.db.execute("""INSERT INTO ticket_comments(ticket_id,author,body,is_internal)
                               VALUES(1,'agent','hidden note',1)""")
        self.assertEqual(self.state()["status"], "indexed")
        with self.db:
            self.db.execute("UPDATE ticket_comments SET is_internal=0 WHERE body='hidden note'")
        self.assertEqual(self.state()["status"], "pending")
        self.drain()
        self.assertIn("hidden note", str(self.store.rows))
        with self.db:
            self.db.execute("UPDATE ticket_comments SET is_internal=1 WHERE body='hidden note'")
        self.drain()
        self.assertNotIn("hidden note", str(self.store.rows))

    def test_long_and_obsolete_chunks(self):
        with self.db:
            self.db.execute("UPDATE tickets SET body=? WHERE id=1", ("x " * 1496 + "ENDTEST",))
        self.drain()
        _, docs = project(read_ticket(self.db, 1, 1))
        self.assertIn("ENDTEST", "".join(v[0] for v in docs.values()))
        self.assertGreater(len(docs), 10)
        with self.db:
            self.db.execute("UPDATE tickets SET body='short' WHERE id=1")
        self.drain()
        self.assertTrue(set(docs).isdisjoint(self.store.rows))

    def test_recovery_and_stale_claim(self):
        with patch("index_worker.embed", side_effect=RuntimeError("private")):
            worker.process(self.db)
        self.assertEqual(self.state()["status"], "failed")
        self.assertNotIn("private", self.state()["last_error"])
        worker.retry(self.db)
        self.drain()
        with self.db:
            self.db.execute("UPDATE document_index_status SET status='processing' WHERE ticket_id=1")
        worker.recover(self.db)

        def change(texts):
            self.assertFalse(self.db.in_transaction)
            with self.db:
                self.db.execute("UPDATE tickets SET status='closed' WHERE id=1")
            return [[0.1]] * len(texts)

        with patch("index_worker.embed", side_effect=change):
            worker.process(self.db)
        self.assertEqual(self.state()["status"], "pending")
        self.assertNotIn(1, [r["ticket_id"] for _, r in search(self.db, 1, "charge")])
        self.drain()
        self.assertEqual(self.state()["status"], "indexed")
        with patch("documents.ollama", return_value={"embeddings": [[1.0]]}):
            with self.assertRaises(InvalidEmbedding):
                embed(["x"])

    def test_authorization_and_facts(self):
        self.drain()
        rows = search(self.db, 1, "payment")
        self.assertEqual(self.store.where, {"customer_id": 1})
        self.assertTrue(rows)
        self.assertTrue(all(r["customer_id"] == 1 for _, r in rows))
        self.assertIn("not linked", respond(self.db, "unknown", "#1"))
        with patch("retrieval.embed", side_effect=TimeoutError()):
            self.assertIn("temporarily", respond(self.db, "alice-id", "#1"))
        with patch("retrieval.ollama", return_value={"message": {"content": "Generated text"}}) as chat:
            for question in ("payment", "ticket #1", "how many open tickets?", "most recent ticket"):
                reply = respond(self.db, "alice-id", question)
                self.assertIn("Generated text", reply)
                self.assertIn("Sources #1", reply)
                data = json.loads(chat.call_args.kwargs["messages"][-1]["content"])
                self.assertEqual(question, data["question"])
                for passage in data["passages"]:
                    self.assertIsNotNone(read_ticket(self.db, passage["ticket"], 1))
            with patch("retrieval.search", return_value=[]):
                chat.reset_mock()
                self.assertIn("No matching", respond(self.db, "alice-id", "payment"))
                chat.assert_not_called()
        with self.db:
            self.db.execute("UPDATE customer_accounts SET is_active=0 WHERE customer_id=1")
        self.assertIn("disabled", respond(self.db, "alice-id", "#1"))
        interactions = self.db.execute("SELECT * FROM ai_interactions").fetchall()
        self.assertTrue(interactions)
        self.assertNotIn("refund", repr([tuple(r) for r in interactions]))

    def test_every_question_queries_chroma(self):
        self.drain()
        questions = ["show my tickets", "ticket #1", "refund", "refund"]
        with patch.object(self.store, "query", wraps=self.store.query) as query, \
                patch("retrieval.ollama", return_value={"message": {"content": "Answer"}}) as chat:
            for count, question in enumerate(questions, 1):
                respond(self.db, "alice-id", question)
                self.assertEqual(query.call_count, count)
                self.assertEqual(query.call_args.kwargs["where"], {"customer_id": 1})
                self.assertEqual(chat.call_count, count)

    def test_identity_conflict(self):
        with patch("provision.api", return_value=dict(id="alice-id", role="admin", email="test")):
            with self.assertRaises(SystemExit):
                link(self.db, "token", (1, "Alice", "test", "alice", "alice-id"), {})


if __name__ == "__main__":
    unittest.main()
