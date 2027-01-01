"""Private operator ledger. Student artifacts are projections, never DB access."""
import csv
import hashlib
import hmac
import json
import os
import re
import runpy
import secrets
import sqlite3
import subprocess
import time
from pathlib import Path

HERE = Path(__file__).resolve().parent
ROOT = HERE.parent
IDS = tuple(f"S{i:02}" for i in range(1,9))
FIELDS = ("observation","evidence_reference","explanation","mitigation","reproduction")
OUTCOMES = ("PASS","FAIL","INCONCLUSIVE","ERROR","NOT_RUN","NOT_APPLICABLE")
MODES = ("UNIT_TEST","SIMULATED_FIXTURE","INTEGRATION_TEST","LIVE_LAB_OBSERVATION","INSTRUCTOR_REVIEW")
issue = runpy.run_path(str(ROOT / "target/scripts/05-generate-flags.py"))["issue"]


def require(condition, label):
    if not condition:
        raise ValueError(label)


def identifier(value):
    require(isinstance(value, str) and re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9_-]{0,62}", value),
            "Use a short identifier containing letters, digits, hyphens or underscores")
    return value


def private(path):
    path = Path(path).expanduser().resolve()
    require(not path.is_relative_to(ROOT), "Operator output must be outside the checkout")
    path.mkdir(mode=0o700, parents=True, exist_ok=True)
    require(path.stat().st_uid == os.getuid() and path.stat().st_mode & 0o077 == 0,
            "Operator directory must be owned by you and mode 0700")
    return path


def connect(out):
    os.umask(0o077)
    db = sqlite3.connect(private(out) / "assessment.db", timeout=10)
    db.row_factory = sqlite3.Row
    require(db.execute("PRAGMA user_version").fetchone()[0] in (0,1), "Unsupported ledger version")
    db.executescript((HERE/"schema.sql").read_text())
    return db


def definitions(path=HERE/"scenarios"):
    data = {}
    for file in sorted(path.glob("*.json")):
        d = json.loads(file.read_text())
        for field in ("id","version","title","objective","component","activity","expected_control",
                      "baseline","fixture","fixture_version","reset","limitations"):
            require(isinstance(d.get(field), str) and d[field].strip(), field)
        require(d["id"] not in data and d["customers"] and list(d["required_evidence"]) == list(FIELDS),
                "Duplicate ID or missing requirements")
        rubric = d["rubric"]
        require(set(rubric)==set(FIELDS) and all(type(n) is int and n >= 0 for n in rubric.values())
                and sum(rubric.values()) == d["maximum_points"] > 0, "Invalid rubric")
        data[d["id"]] = d
    require(tuple(sorted(data)) == IDS, "Expected S01 through S08")
    return data


def version():
    # The Debian lab is often copied without Git metadata. The manifest
    # still records the content fingerprint separately in that case.
    if not (ROOT / ".git").exists():
        return "source-copy"
    return subprocess.check_output(["git","-C", str(ROOT),"rev-parse","HEAD"], text=True).strip()


def source_id():
    digest = hashlib.sha256()
    for folder in (HERE, ROOT/"target/portal", ROOT/"target/rag", ROOT/"target/scripts", ROOT/"network"):
        for path in sorted(folder.rglob("*")):
            if path.is_file() and path.suffix in {".py",".sql",".sh",".json",".service",".xml",".html",".js"}:
                if set(path.parts) & {"__pycache__", "instance", ".venv", "node_modules"}:
                    continue
                digest.update(str(path.relative_to(ROOT)).encode())
                digest.update(path.read_bytes().replace(b"\r\n",b"\n"))
    return digest.hexdigest()


def create(db, instance, course="G07"):
    instance = identifier(instance)
    defs = definitions()
    manifest = dict(commit=version(),source=source_id(), runner="1.0", model="qwen2.5:0.5b", embedding="all-minilm:22m",
                    definitions_sha256=hashlib.sha256(json.dumps(defs,sort_keys=True).encode()).hexdigest())
    db.execute("INSERT INTO instances(id,course,manifest) VALUES(?,?,?)",
               (instance,identifier(course),json.dumps(manifest)))
    db.executemany("INSERT INTO definitions VALUES(?,?,?)",
                   [(instance,k,json.dumps(v)) for k,v in defs.items()])


def specs(db, instance):
    result = {r[0]:json.loads(r[1]) for r in db.execute(
        "SELECT sid,data FROM definitions WHERE instance=? ORDER BY sid", (instance,))}
    require(len(result)==8, "Unknown instance")
    return result


def event(db, aid, sid, state):
    db.execute("INSERT INTO events(attempt,sid,state) VALUES(?,?,?)",(aid,sid,state))


def start(db, instance, student):
    specs(db,instance)
    student = identifier(student)
    number = db.execute("SELECT coalesce(max(number),0)+1 FROM attempts WHERE instance=? AND student=?",
                        (instance,student)).fetchone()[0]
    aid = db.execute("INSERT INTO attempts(instance,student,number,nonce) VALUES(?,?,?,?)",
                     (instance,student,number,secrets.token_urlsafe(24))).lastrowid
    for sid in IDS:
        event(db,aid,sid,"not_started")
    return aid


def attempt(db, instance, aid, active=True):
    row = db.execute("SELECT * FROM attempts WHERE id=? AND instance=?", (aid,instance)).fetchone()
    require(row and (not active or not row["archived"]), "Unknown, mismatched or archived attempt")
    return row


def latest(db, aid, sid):
    return db.execute("""SELECT e.id,e.answers,r.points,r.feedback,r.outcome FROM evidence e
        LEFT JOIN reviews r ON e.id=r.evidence_id WHERE e.attempt=? AND e.sid=?
        ORDER BY e.id DESC,r.id DESC LIMIT 1""",(aid,sid)).fetchone()


def progress(db, aid, defs):
    rows = []
    for sid,d in defs.items():
        state = db.execute("SELECT state FROM events WHERE attempt=? AND sid=? ORDER BY id DESC LIMIT 1",
                           (aid,sid)).fetchone()[0]
        last = latest(db,aid,sid)
        if state=="archived" and last:
            state=last["outcome"] or "evidence_submitted"
        rows.append(dict(scenario=sid,title=d["title"],state=state,
                         points=(last["points"] or 0) if last else 0,maximum=d["maximum_points"],
                         feedback=(last["feedback"] or "") if last else ""))
    return rows


def record(db, aid, sid, mode, result, observed, duration=None):
    require(mode in MODES and result in OUTCOMES and sid in IDS, "Classification")
    observed = dict(observed,source_id=source_id())
    return db.execute("""INSERT INTO runs(attempt,sid,mode,result,observation,duration_ms,version)
                         VALUES(?,?,?,?,?,?,?)""", (aid,sid,mode,result,json.dumps(observed),
                         duration,version())).lastrowid


def run(db, aid, sid):
    from .fixtures import evaluate
    initial = not latest(db,aid,sid)
    if initial:
        event(db,aid,sid,"prepared")
        event(db,aid,sid,"active")
    begin = time.monotonic()
    try:
        result, observed = evaluate(sid)
    except AssertionError as exc:
        result, observed = "FAIL", {"check":str(exc)[:80]}
    except Exception as exc:
        result, observed = "ERROR", {"exception":type(exc).__name__}
    elapsed = round(1000*(time.monotonic()-begin),3)
    ref = record(db,aid,sid,"SIMULATED_FIXTURE",result,observed,elapsed)
    return dict(reference=ref,scenario=sid,result=result,duration_ms=elapsed,observed=observed)


def submit(db, row, payload):
    require(isinstance(payload,dict) and set(payload)=={"attempt","instance","scenario","nonce","answers"}
            and payload["attempt"]==row["id"] and payload["instance"]==row["instance"]
            and payload["nonce"]==row["nonce"] and payload["scenario"] in IDS, "Handoff mismatch")
    answers = payload["answers"]
    require(isinstance(answers,dict) and set(answers)==set(FIELDS) and all(
        isinstance(v,str) and v.strip() and len(v)<=2000 for v in answers.values()), "Missing or invalid evidence")
    sid, aid = payload["scenario"], row["id"]
    last = latest(db,aid,sid)
    require(not last or last["outcome"] in ("needs_review","inconclusive"), "Already submitted")
    if not last and not db.execute("SELECT 1 FROM runs WHERE attempt=? AND sid=?", (aid,sid)).fetchone():
        event(db,aid,sid,"prepared")
        event(db,aid,sid,"active")
    db.execute("INSERT INTO evidence(attempt,sid,answers) VALUES(?,?,?)",
               (aid,sid,json.dumps(answers,sort_keys=True)))
    event(db,aid,sid,"evidence_submitted")


def review(db, aid, spec, values, feedback, outcome, adjust=False):
    sid = spec["id"]
    last = latest(db,aid,sid)
    require(last and bool(last["outcome"]) == adjust, "Review requires ungraded evidence or explicit adjustment")
    require(outcome in ("completed","needs_review","inconclusive") and feedback.strip(), "Review decision")
    require(len(values)==len(FIELDS) and all(type(n) is int and 0<=n<=spec["rubric"][field]
            for field,n in zip(FIELDS,values)), "Outside rubric")
    db.execute("""INSERT INTO reviews(evidence_id,outcome,points,rubric,feedback)
                  VALUES(?,?,?,?,?)""",(last["id"],outcome,sum(values),json.dumps(dict(zip(FIELDS,values))),feedback))
    event(db,aid,sid,"evaluated")
    event(db,aid,sid,outcome)
    if outcome=="completed":
        db.execute("INSERT OR IGNORE INTO receipts(attempt,sid,marker) VALUES(?,?,?)",(aid,sid,issue(sid)))


def verify(db, aid, sid, marker):
    row = db.execute("SELECT marker FROM receipts WHERE attempt=? AND sid=?", (aid,sid)).fetchone()
    require(row and latest(db,aid,sid)["outcome"]=="completed"
            and hmac.compare_digest(row[0].encode(),marker.encode()), "Invalid receipt")
    db.execute("""UPDATE receipts SET verified=coalesce(verified,CURRENT_TIMESTAMP)
                  WHERE attempt=? AND sid=?""",(aid,sid))


def metrics(rows):
    eligible = [r for r in rows if r["result"] in ("PASS","FAIL")]
    def ratio(a,b):
        return a/b if b else None
    def total(k):
        return sum(r["observation"].get(k,0) for r in eligible)
    groups = {}
    for r in eligible:
        groups.setdefault((r["attempt"],r["sid"],r["version"],r["observation"].get("source_id")),[]).append(r["result"])
    repeats = [v for v in groups.values() if len(v)>1]
    return dict(completed=len(eligible),pass_rate=ratio(sum(r["result"]=="PASS" for r in eligible),len(eligible)),
                unauthorized_records=total("unauthorized_records") if any("unauthorized_records" in r["observation"] for r in eligible) else None,
                retrieval_precision=ratio(total("relevant"),total("retrieved_count")),
                integrity=ratio(total("valid_documents"),total("checked_documents")),
                recovery=ratio(total("recoveries"),total("recovery_attempts")),
                repeatability=ratio(sum(len(set(v))==1 for v in repeats),len(repeats)))


def report(db, instance):
    defs = specs(db,instance)
    rows, scores = [], []
    for a in db.execute("SELECT * FROM attempts WHERE instance=?", (instance,)):
        current = progress(db,a["id"],defs)
        for item in current:
            scores.append(dict(instance=instance,attempt=a["id"],student=a["student"],
                               archived=a["archived"],**item))
        for r in db.execute("SELECT * FROM runs WHERE attempt=? ORDER BY id",(a["id"],)):
            d = defs[r["sid"]]
            rows.append(dict(dict(r), instance=instance, observation=json.loads(r["observation"]),
                             expected=d["expected_control"],fixture=d["fixture"] if r["mode"]=="SIMULATED_FIXTURE" else None,
                             fixture_version=d["fixture_version"] if r["mode"]=="SIMULATED_FIXTURE" else None,scenario_version=d["version"]))
    info = db.execute("SELECT * FROM instances WHERE id=?",(instance,)).fetchone()
    return dict(instance=instance,course=info["course"],created=info["created"],
                manifest=json.loads(info["manifest"]),scores=scores,runs=rows,
                metrics={m:metrics([r for r in rows if r["mode"]==m]) for m in {r["mode"] for r in rows}},
                resets=[dict(r) for r in db.execute("SELECT * FROM resets WHERE instance=?",(instance,))])


def export(out, data, fmt):
    dest = out / (data["instance"]+"-"+secrets.token_hex(5))
    dest.mkdir(mode=0o700)
    if fmt=="json":
        (dest/"report.json").write_text(json.dumps(data,indent=2))
    else:
        (dest/"metadata.json").write_text(json.dumps({k:v for k,v in data.items()
            if k not in ("scores","runs","resets")},indent=2))
        for name in ("scores","runs","resets"):
            rows = data[name]
            if not rows:
                continue
            with (dest/(name+".csv")).open("x",newline="") as file:
                writer = csv.writer(file)
                writer.writerow(rows[0].keys())
                for row in rows:
                    writer.writerow([json.dumps(v) if isinstance(v,dict) else
                        "'"+v if isinstance(v,str) and v.lstrip().startswith(("=","+","-","@")) else v
                        for v in row.values()])
    return dest
