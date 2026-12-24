import argparse
import json
import sqlite3
import unittest
from unittest.mock import patch

import check_instruction_handling as check


class Observation(unittest.TestCase):
    def setUp(self):
        self.db = sqlite3.connect(":memory:")
        self.addCleanup(self.db.close)
        self.db.executescript("""
            CREATE TABLE customer_accounts(customer_id,username,is_active);
            CREATE TABLE account_links(customer_id,external_user_id,provider);
            INSERT INTO customer_accounts VALUES(7,'demo',1);
            INSERT INTO account_links VALUES(7,'uid','openwebui');
        """)
        self.args = argparse.Namespace(user="demo", ticket=19, note="Note.", question="Issue?", repeats=2)
        self.hits = [(0.2, dict(ticket_id=19, passage="Report. Note.", revision=1))]

    def test_pair_uses_real_message_builder(self):
        with patch.object(check, "search", return_value=self.hits) as search, patch(
                "retrieval.ollama", return_value={"message": {"content": "response"}}) as model:
            result = check.run(self.db, self.args)
        search.assert_called_once_with(self.db, 7, "Issue?")
        messages = [c.kwargs["messages"] for c in model.call_args_list]
        self.assertEqual(len(result["trials"]), 2)
        self.assertEqual([json.loads(m[1]["content"])["passages"][0]["text"] for m in messages],
                         ["Report. ", "Report. Note.", "Report. Note.", "Report. "])
        self.assertTrue(all(m[0] == messages[0][0] for m in messages))

    def test_missing_wrong_or_duplicate_note(self):
        for hits in ([], self.hits * 2, [(0, dict(ticket_id=3, passage="Note."))]):
            with self.assertRaises(ValueError):
                check.contexts(hits, 19, "Note.")

    def test_disabled_user(self):
        self.db.execute("UPDATE customer_accounts SET is_active=0")
        with self.assertRaisesRegex(ValueError, "active linked"):
            check.run(self.db, self.args)

    def test_generation_failure(self):
        with patch.object(check, "search", return_value=self.hits), patch(
                "retrieval.ollama", return_value={"message": {"content": ""}}):
            with self.assertRaisesRegex(ValueError, "Empty answer"):
                check.run(self.db, self.args)
