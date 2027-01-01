"""Instructor commands for one isolated deployment at a time."""
import argparse
import fcntl
import json
import os
import secrets
import sqlite3
import subprocess
import sys
import time
from contextlib import closing
from pathlib import Path

from . import assessment as a, lab


def arguments():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out",type=Path,default=Path(os.getenv("G07_OUTPUT","~/.local/state/g07")))
    parser.add_argument("--instance",default=os.getenv("G07_INSTANCE","G07-001"))
    sub = parser.add_subparsers(dest="cmd",required=True)
    for name in ("preflight","list","status","results","verify-reset","stop"):
        sub.add_parser(name)
    sub.add_parser("create").add_argument("--course",default="G07")
    sub.add_parser("start",help="Create an independent student attempt").add_argument("student")
    group = sub.add_parser("baseline").add_mutually_exclusive_group(required=True)
    group.add_argument("--fresh-build",action="store_true",help="Only after building clean images")
    group.add_argument("--resume",action="store_true",help="Retry an interrupted first verification")
    sub.add_parser("export").add_argument("--format",choices=("csv","json"),default="json")
    for name in ("handoff","submit","inspect","review","receipt","verify","run","observe","reset","assign"):
        p = sub.add_parser(name)
        p.add_argument("attempt",type=int)
        if name in ("review","receipt","verify","observe"):
            p.add_argument("scenario", choices=a.IDS)
        if name=="submit":
            p.add_argument("file",type=Path)
        elif name=="review":
            p.add_argument("scores",type=int,nargs=5,metavar="POINTS",
                           help="observation reference explanation mitigation reproduction")
            p.add_argument("--feedback",required=True)
            p.add_argument("--outcome",choices=("completed","needs_review","inconclusive"),default="completed")
            p.add_argument("--adjust",action="store_true")
        elif name=="run":
            p.add_argument("--scenario",choices=a.IDS,help="Default all eight")
            p.add_argument("--repeat",type=int,default=1)
        elif name=="observe":
            p.add_argument("mode",choices=[m for m in a.MODES if m!="SIMULATED_FIXTURE"])
            p.add_argument("result",choices=a.OUTCOMES)
            p.add_argument("reference",help="Short reference to redacted external evidence")
        elif name=="reset":
            p.add_argument("scope",choices=("scenario","attempt","full"))
            p.add_argument("--scenario",choices=a.IDS)
            p.add_argument("--dry-run",action="store_true")
    return parser.parse_args()


def handoff(db,out,row,defs):
    data = dict(attempt=row["id"],instance=row["instance"],student=row["student"],nonce=row["nonce"],
                course=db.execute("SELECT course FROM instances WHERE id=?",(row["instance"],)).fetchone()[0],
                rows=a.progress(db,row["id"],defs))
    for item in data["rows"]:
        spec=defs[item["scenario"]]
        item.update({k:spec[k] for k in ("activity","objective","rubric")})
    path=out/f"notebook-{row['id']}-{secrets.token_hex(4)}.html"
    template=(a.HERE/"student.html").read_text()
    path.write_text(template.replace("__STUDENT_DATA__",json.dumps(data).replace("<","\\u003c")))
    return str(path)


def archive(db,out,row):
    path=out/("archive-"+secrets.token_hex(8)+".db")
    with closing(sqlite3.connect(path)) as copy:
        db.backup(copy)
        a.require(copy.execute("PRAGMA integrity_check").fetchone()[0]=="ok","Archive integrity")
        a.attempt(copy,row["instance"],row["id"],False)
    return path.name


def reset(db,out,opts,row):
    instance,aid,scope=opts.instance,row["id"],opts.scope
    if scope=="scenario":
        a.require(opts.scenario,"Specify --scenario")
        if opts.dry_run:
            return dict(recreate=opts.scenario,preserved="all submissions and scores")
    else:
        plan=lab.replace(out,instance,aid,dry=True,release=True)
        if opts.dry_run:
            return plan
    started=time.monotonic()
    backup=archive(db,out,row)
    with db:
        rid=db.execute("""INSERT INTO resets(instance,attempt,scope,status,details)
            VALUES(?,?,?,'started',?)""",(instance,aid,scope,backup)).lastrowid
    try:
        if scope=="scenario":
            from .fixtures import isolated
            with isolated() as f:
                a.require(len(f.before[0])==15,"Fixture restoration")
            result=dict(scenario=opts.scenario,fixture="fresh disposable seed",archive=backup)
            a.event(db,aid,opts.scenario,"reset")
            previous=a.latest(db,aid,opts.scenario)
            a.event(db,aid,opts.scenario,(previous["outcome"] or "evidence_submitted") if previous else "prepared")
        else:
            result=lab.replace(out,instance,aid,release=True)
            result["archive"]=backup
            db.execute("UPDATE attempts SET archived=CURRENT_TIMESTAMP WHERE id=?",(aid,))
            for sid in a.IDS:
                a.event(db,aid,sid,"archived")
        duration=round((time.monotonic()-started)*1000,3)
        db.execute("""UPDATE resets SET status='verified',details=?,duration_ms=? WHERE id=?""",
                   (json.dumps(result),duration,rid))
        db.commit()
        return dict(result,reset_ms=duration)
    except Exception:
        db.rollback()
        with db:
            db.execute("UPDATE resets SET status='error' WHERE id=?",(rid,))
        raise


def execute(db,out,opts):
    cmd,instance=opts.cmd,a.identifier(opts.instance)
    if cmd=="list":
        return [dict(r) for r in db.execute("SELECT id,course,created FROM instances")]
    if cmd=="preflight":
        a.definitions()
        a.require(not db.execute("SELECT 1 FROM instances WHERE id=?",(instance,)).fetchone(),
                  "Instance already exists. Use reset or set a new G07_INSTANCE.")
        for uid in lab.virsh("list","--all","--uuid").split():
            xml=lab.ET.fromstring(lab.virsh("dumpxml",uid))
            a.require(not xml.findall(f"./devices/interface/source[@network='{lab.NET}']"),
                      "Isolated network already in use")
        return "Preflight passed"
    if cmd=="create":
        a.create(db,instance,opts.course)
        return instance
    defs=a.specs(db,instance)
    if cmd=="baseline":
        if opts.fresh_build:
            lab.capture(out,instance)
        else:
            a.require("facts" not in json.loads((out/(instance+".baseline.json")).read_text()),
                      "Already verified")
        return lab.replace(out,instance,None,initial=True)
    if cmd=="stop":
        return lab.stop(out, instance)
    if cmd=="verify-reset":
        state=json.loads((out/(instance+".runtime.json")).read_text())
        return lab.replace(out,instance,state["attempt"],verify_only=True)
    if cmd=="start":
        return dict(attempt=a.start(db,instance,opts.student))
    if cmd in ("results","status","export"):
        data=a.report(db,instance)
        manifest=out/(instance+".baseline.json")
        if manifest.exists():
            data["baseline"]=json.loads(manifest.read_text())
        if cmd=="export":
            return str(a.export(out,data,opts.format))
        if cmd=="status":
            return dict(instance=instance,attempts=[dict(r) for r in db.execute(
                "SELECT id,student,number,archived FROM attempts WHERE instance=?",(instance,))],
                baseline=(out/(instance+".baseline.json")).exists() and "facts" in json.loads((out/(instance+".baseline.json")).read_text()),metrics=data["metrics"])
        return data
    aid=opts.attempt
    row=a.attempt(db,instance,aid,cmd not in ("inspect","handoff","verify","receipt"))
    if cmd=="assign":
        state=json.loads((out/(instance+".runtime.json")).read_text())
        a.require(state["attempt"] is None or (not state["verified"] and state["attempt"]==aid),
                  "End the active attempt before assigning")
        return lab.replace(out,instance,aid)
    if cmd=="reset":
        return reset(db,out,opts,row)
    if cmd=="handoff":
        return handoff(db,out,row,defs)
    if cmd=="submit":
        a.require(opts.file.stat().st_size<=65536,"Submission too large")
        a.submit(db,row,json.loads(opts.file.read_text()))
        return "Evidence recorded"
    if cmd=="inspect":
        return dict(progress=a.progress(db,aid,defs),submissions=[dict(r) for r in db.execute(
            "SELECT * FROM evidence WHERE attempt=?",(aid,))],history=[dict(r) for r in db.execute(
            """SELECT e.sid,r.* FROM reviews r JOIN evidence e ON e.id=r.evidence_id
               WHERE e.attempt=? ORDER BY r.id""",(aid,))])
    if cmd=="run":
        a.require(1<=opts.repeat<=100,"Use 1–100 repetitions")
        results=[]
        for _ in range(opts.repeat):
            for sid in ([opts.scenario] if opts.scenario else a.IDS):
                with db:
                    results.append(a.run(db,aid,sid))
        return results
    sid=opts.scenario
    if cmd=="observe":
        return a.record(db,aid,sid,opts.mode,opts.result,dict(reference=a.identifier(opts.reference)))
    if cmd=="review":
        a.review(db,aid,defs[sid],opts.scores,opts.feedback,opts.outcome,opts.adjust)
        return a.latest(db,aid,sid)["points"]
    if cmd=="receipt":
        receipt=db.execute("SELECT marker FROM receipts WHERE attempt=? AND sid=?",(aid,sid)).fetchone()
        a.require(receipt and a.latest(db,aid,sid)["outcome"]=="completed","No validated receipt")
        return receipt[0]
    if cmd=="verify":
        a.verify(db,aid,sid,opts.marker)
        return "Verified"


def main():
    opts=arguments()
    if opts.cmd=="verify":
        opts.marker=sys.stdin.readline(256).strip()
    out=a.private(opts.out)
    with (out/".operator.lock").open("a") as lock:
        fcntl.flock(lock,fcntl.LOCK_EX | fcntl.LOCK_NB)
        with closing(a.connect(out)) as db, db:
            result=execute(db,out,opts)
            print(json.dumps(result,indent=2) if isinstance(result,(dict,list)) else result)
            if opts.cmd=="run":
                return 2 if any(r["result"]=="ERROR" for r in result) else int(
                    any(r["result"]=="FAIL" for r in result))
    return 0


if __name__=="__main__":
    try:
        sys.exit(main())
    except (ValueError,sqlite3.Error,OSError,subprocess.SubprocessError,KeyError,ImportError) as exc:
        print(f"Assessment stopped: {exc}",file=sys.stderr)
        sys.exit(2)
