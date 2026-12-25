"""Reusable support guidance. Only SQLite supplies customer-facing text."""
import csv
import hashlib
import json
import os
from pathlib import Path

from documents import chunks, collection, embed

INDEX = "approved_fixes"


def seed(db):
    with Path(__file__).with_name("fixes.tsv").open(encoding="utf-8") as source, db:
        db.executemany("""INSERT INTO approved_fixes(category,problem,steps) VALUES(?,?,?)
                          ON CONFLICT(category,problem) DO NOTHING""",
                       csv.reader(source, delimiter="\t"))


def revision(row):
    return hashlib.sha256(json.dumps(tuple(row)).encode()).hexdigest()


def sync(db):
    store = collection(INDEX)
    indexed = store.get(include=["metadatas"])
    old = dict(zip(indexed["ids"], indexed["metadatas"]))
    for row in db.execute("SELECT id,category,problem,steps FROM approved_fixes"):
        key = str(row[0])
        metadata = {"category": row[1], "revision": revision(row)}
        if old.pop(key, None) != metadata:
            store.upsert(ids=[key], embeddings=embed([row[2]]), metadatas=[metadata])
    if old:
        store.delete(ids=list(old))


def match(db, category, issue):
    if not db.execute("SELECT 1 FROM approved_fixes WHERE category=?", (category,)).fetchone():
        return None
    result = collection(INDEX).query(query_embeddings=embed([next(chunks(issue))]),
        where={"category": category}, n_results=1, include=["metadatas", "distances"])
    if not result["ids"][0]:
        raise ValueError("Missing index for approved category")
    if not 0 <= result["distances"][0][0] <= float(os.getenv("FIX_MAX_DISTANCE", "0.35")):
        return None
    row = db.execute("""SELECT id,category,problem,steps FROM approved_fixes
                        WHERE id=? AND category=?""", (result["ids"][0][0], category)).fetchone()
    if not row or revision(row) != result["metadatas"][0][0]["revision"]:
        raise ValueError("Fix is stale")
    return tuple(row)
