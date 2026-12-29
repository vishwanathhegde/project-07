#!/usr/bin/env python3
"""Emit MongoDB statements that register the remaining RAG lab flags with the
EXISTING SUASecLab scoreboard (``repos/ethical-hacking-ctf``) - no new scoreboard.

The scoreboard stores each flag in the ``ctf`` collection as ``<type>-<input>``
and shows it once the string is in a user's ``availableFlags`` (see
``repos/ethical-hacking-ctf/addFlag.go`` and ``containers.go``). This mirrors
``virtual-machines/generate_queries.py``, which does the same for the Kali/exam
flags, so the RAG flags are claimed through the same ``/ctf/`` page in a campus
deployment.

Usage (on the admin host that runs the workadventure-admin MongoDB):

    python3 target/scripts/06-ctf-flags.py <uuid> [<uuid> ...] > rag-flags.js
    mongosh workadventure rag-flags.js      # or paste into mongosh

Each <uuid> is a student's WorkAdventure account UUID (the same id the exam
flags are pushed to). With no UUID it prints only the ctf-collection insert.
The local offline preview has no per-user identity or scoreboard; there the
G07{...} strings are captured directly and checked by the instructor.
"""
import json
import sys
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "rag"))
from lab_flags import FLAGS

TYPE = "suasploitable"   # the scoreboard category these appear under


def identifier(flag):
    return f"{TYPE}-{flag}"


def main(uuids):
    docs = [dict(flag=identifier(flag), type=TYPE, description=f"RAG {sid}: {desc}")
            for sid, (flag, desc) in FLAGS.items()]
    print("// Register the remaining RAG attack flags with the SUASecLab scoreboard.")
    print("db.ctf.insertMany(" + json.dumps(docs, indent=2) + ");")
    available = [identifier(flag) for flag, _ in FLAGS.values()]
    for uuid in uuids:
        print(f'db.users.updateOne({{"uuid": {json.dumps(uuid)}}}, '
              f'{{ $addToSet: {{ "availableFlags": {{ $each: {json.dumps(available)} }} }} }});')


if __name__ == "__main__":
    main(sys.argv[1:])
