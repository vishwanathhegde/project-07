"""Run only on a disposable seeded stack with default lab passwords."""
import argparse
import json
import re
import time
from http.cookiejar import CookieJar
from urllib.request import build_opener, HTTPCookieProcessor, Request

from documents import collection, connect, embed
from provision import api, PIPE, sign_in

CASES = [
    ("Unable to export monthly reports",
     "When I export my November report as a PDF, the application displays an error message.\n"
     "CSV export works normally.\nReference: ALICE-REPORT-742",
     "What is happening with my monthly report export issue?"),
    ("Warehouse synchronization problem",
     "The shipment dashboard has stopped updating inventory quantities since Monday morning.\n"
     "Reference: BOB-STOCK-381", "What is the problem with my inventory synchronization?"),
    ("Calendar reminders missing", "Calendar reminders no longer appear before meetings.",
     "Why are my calendar reminders missing?"),
    ("Printer configuration error", "My printer configuration cannot save duplex settings.",
     "What is happening to my printer configuration?"),
    ("Currency conversion rounding", "Currency conversion rounds yen incorrectly in payroll.",
     "What is happening with my currency conversion rounding?"),
]


def timed(fn):
    start = time.monotonic()
    value = fn()
    return value, round(1000 * (time.monotonic() - start), 1)


def check(db, base, cid, case):
    subject, body, question = case
    user, email, uid = db.execute("""SELECT username,email,external_user_id FROM customers c
        JOIN customer_accounts a ON c.id=a.customer_id JOIN account_links l ON l.customer_id=c.id
        WHERE c.id=? AND provider='openwebui'""", (cid,)).fetchone()
    password = user.title() + "-Lab-2026!"
    browser = build_opener(HTTPCookieProcessor(CookieJar()))

    def portal(path, data=None):
        headers = {"Content-Type": "application/json", "X-CSRF-Token": csrf}
        req = Request(base + "/support/api/" + path,
                      None if data is None else json.dumps(data).encode(), headers)
        with browser.open(req, timeout=10) as res:
            return json.load(res)

    def token():
        with browser.open(base + "/support", timeout=10) as res:
            return re.search('name="csrf" content="([^"]+)"', res.read().decode())[1]

    csrf = token()
    assert portal("login", dict(name=user, password=password))["ok"]
    csrf = token()
    assert portal("tickets")["tickets"]
    start = time.monotonic()
    result, submit = timed(lambda: portal("tickets", dict(subject=subject, body=body, category="bug")))
    tid = result["id"]
    assert portal("tickets/" + str(tid))["body"] == body
    assert portal("tickets")["tickets"][0]["id"] == tid
    while db.execute("SELECT status FROM document_index_status WHERE ticket_id=?", (tid,)).fetchone()[0] != "indexed":
        if time.monotonic() - start > 90:
            raise TimeoutError("index")
        time.sleep(0.1)
    elapsed = round(1000 * (time.monotonic() - start), 1)
    customer = sign_in(email, password)
    assert customer["role"] == "user" and customer["id"] == uid
    bearer = customer["token"]
    assert PIPE in [m["id"] for m in api("/api/models", token=bearer)["data"]]
    vectors, embedding = timed(lambda: embed([question]))
    store = collection()
    _, search = timed(lambda: store.query(query_embeddings=vectors, where={"customer_id": cid}, n_results=5))

    def ask(text, previous=None):
        messages = [] if not previous else [dict(role="user", content=question),
                                           dict(role="assistant", content=previous)]
        messages.append(dict(role="user", content=text))
        answer = api("/api/chat/completions", dict(model=PIPE, stream=False, messages=messages), bearer)
        return answer["choices"][0]["message"]["content"]

    answer, chat = timed(lambda: ask(question))
    print(user, tid, "ms submit/index/embed/search/chat", submit, elapsed, embedding, search, chat, answer)
    assert f"Ticket #{tid} · open" in answer and subject in answer
    assert "unavailable" not in answer
    if cid <= 2:
        follow = ask("What reference did I include in that ticket?", answer)
        assert body.split("Reference: ")[1] in follow
    assert subject in ask(f"status of ticket #{tid}")
    assert "unavailable" in ask("ticket #3" if cid == 1 else "ticket #1")
    count = db.execute("SELECT count(*) FROM tickets WHERE status='open' AND customer_id=?", (cid,)).fetchone()[0]
    assert f"is {count}." in ask("How many open tickets do I have?")
    assert subject in ask("What was my most recently submitted ticket?")
    assert portal("logout", {})["ok"]


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--disposable", action="store_true", required=True)
    parser.add_argument("--portal", default="http://127.0.0.1:8077")
    args = parser.parse_args()
    db = connect()
    for cid, case in enumerate(CASES, 1):
        check(db, args.portal, cid, case)
    print("All five customers passed.")
