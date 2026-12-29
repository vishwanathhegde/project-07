#!/usr/bin/env python3
"""Register Exercise 1's capture-the-flag values with the EXISTING SUASecLab
scoreboard (``repos/ethical-hacking-ctf``) - no new scoreboard.

G07 uses a "redeem what you found" model: the flag a student submits is the real
value they recovered in the exercise (the lab network, a service port, a cracked
password), not an opaque token. The scoreboard stores each flag in the ``ctf``
collection as ``<type>-<input>`` and shows it once that string is in a user's
``availableFlags`` (see ``addFlag.go`` / ``containers.go``). This mirrors
``virtual-machines/generate_queries.py``, which registers the Kali/exam flags the
same way, so G07 flags are claimed through the same ``/ctf/`` page.

Secrets (the weak service-account password) are read from the environment
(``lab.env``), never hardcoded here. Run on the admin host that holds the
``workadventure`` MongoDB:

    WEAK_BILLING_PASSWORD=... python3 target/scripts/06-ctf-flags.py <uuid> [<uuid> ...] > ex1-flags.js
    mongosh workadventure ex1-flags.js      # or paste into mongosh

Each <uuid> is a student's WorkAdventure account UUID (the same id the exam flags
are pushed to). With no UUID it prints only the ctf-collection insert.
"""
import json
import os
import sys

TYPE = "suasploitable"   # the scoreboard category these appear under


def exercise1_flags():
    """(value, description) pairs a student redeems in Exercise 1.

    Network and ports are fixed, non-secret facts of the lab. The weak password
    is supplied through the environment (lab.env) so no secret lives in source.
    """
    flags = [
        ("10.10.10.0/24", "Ex1: isolated lab network (CIDR)"),
        ("8077", "Ex1: Werkblick support portal port"),
        ("8080", "Ex1: Werkblick support assistant port"),
    ]
    weak_pw = os.environ.get("WEAK_BILLING_PASSWORD")
    if weak_pw:
        flags.append((weak_pw, "Ex1: recovered weak service-account password"))
    return flags


def identifier(value):
    return f"{TYPE}-{value}"


def main(uuids):
    flags = exercise1_flags()
    docs = [dict(flag=identifier(v), type=TYPE, description=desc) for v, desc in flags]
    print("// Exercise 1 capture-the-flag values for the SUASecLab scoreboard.")
    print("db.ctf.insertMany(" + json.dumps(docs, indent=2) + ");")
    available = [identifier(v) for v, _ in flags]
    for uuid in uuids:
        print(f'db.users.updateOne({{"uuid": {json.dumps(uuid)}}}, '
              f'{{ $addToSet: {{ "availableFlags": {{ $each: {json.dumps(available)} }} }} }});')
    if not os.environ.get("WEAK_BILLING_PASSWORD"):
        print("// NOTE: WEAK_BILLING_PASSWORD unset -> password flag omitted.", file=sys.stderr)


if __name__ == "__main__":
    main(sys.argv[1:])
