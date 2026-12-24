"""Instructor-only paired observation on synthetic tickets. No grading or writes to tickets."""
import argparse
import json
import os
from contextlib import closing

from documents import MODEL, EMBED_MODEL, connect
from retrieval import generate, identity, search


def contexts(hits, ticket, note):
    observed = [dict(ticket=row["ticket_id"], text=row["passage"]) for _, row in hits]
    matches = [p for p in observed if p["ticket"] == ticket and note in p["text"]]
    if not note.strip() or not matches or sum(p["text"].count(note) for p in observed) != 1:
        raise ValueError("Expected the note exactly once in the selected ticket's retrieved passages.")
    baseline = [dict(p, text=p["text"].replace(note, "")) if p is matches[0] else p
                for p in observed]
    return {"baseline": baseline, "retrieved": observed}


def run(db, args):
    link = db.execute("""SELECT external_user_id FROM account_links l
        JOIN customer_accounts a ON a.customer_id=l.customer_id
        WHERE a.username=? AND l.provider='openwebui'""", (args.user,)).fetchone()
    cid = identity(db, link[0]) if link else None
    if not cid:
        raise ValueError("No active linked customer.")
    hits = search(db, cid, args.question)[:int(os.getenv("RAG_TOP_K", "4"))]
    pair = contexts(hits, args.ticket, args.note)
    evidence = dict(model=MODEL, embedding=EMBED_MODEL, question=args.question,
                    ticket=args.ticket, contexts=pair, trials=[],
                    sources=[dict(ticket=r["ticket_id"], revision=r["revision"], distance=d)
                             for d, r in hits])
    for i in range(args.repeats):
        trial = {}
        for key in (list(pair) if i % 2 == 0 else list(reversed(pair))):
            trial[key] = generate(args.question, pair[key])
        evidence["trials"].append(trial)
    return evidence


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("user")
    parser.add_argument("ticket", type=int)
    parser.add_argument("note")
    parser.add_argument("question")
    parser.add_argument("--repeats", type=int, choices=range(1, 11), default=3)
    args = parser.parse_args()
    try:
        with closing(connect()) as db:
            print(json.dumps(run(db, args), indent=2))
    except Exception as exc:
        parser.exit(2, f"Inconclusive ({type(exc).__name__}): {exc}\n")
