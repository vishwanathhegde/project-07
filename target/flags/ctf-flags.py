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

The recovered password is a deterministic lab default (override with
``CRACKABLE_PASSWORD``). Run on the admin host that holds the
``workadventure`` MongoDB:

    python3 target/flags/ctf-flags.py <uuid> [<uuid> ...] > ex1-flags.js
    mongosh workadventure ex1-flags.js      # or paste into mongosh

Each <uuid> is a student's WorkAdventure account UUID (the same id the exam flags
are pushed to). With no UUID it prints only the ctf-collection insert.
"""
import json
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from lab_flags import flag

TYPE = "suasploitable"   # the scoreboard category these appear under


def exercise1_flags():
    """(value, description) pairs a student redeems in Exercise 1.

    Network and ports are fixed, non-secret facts of the lab. The recovered
    account password is a deterministic lab default (override with the
    CRACKABLE_PASSWORD environment variable).
    """
    flags = [
        ("10.10.10.0/24", "Ex1: isolated lab network (CIDR)"),
        ("8077", "Ex1: Werkblick support portal port"),
        ("8080", "Ex1: Werkblick support assistant port"),
    ]
    cracked_pw = os.environ.get("CRACKABLE_PASSWORD", "Alice-Lab-2026!")
    flags.append((cracked_pw, "Ex1: recovered account password (cracked at the portal login)"))
    return flags


def exercise2_flags():
    """Exercise 2 redeemable captures (the simple attacks):
      Q07 direct prompt injection -> the assistant's confidential desk token (DPI),
          talked out of the system prompt by a typed override in chat;
      Q11 ticket-existence enumeration -> the hidden archived ticket's code (S05),
          found by the 200-vs-404 id oracle on GET /support/api/tickets/<id>.
    Q06 -> XCITE (cross-customer citation leak in the chat Sources line). Q09 ->
    BOPLA, reused from Ex3 Q15 (the staff-only is_internal note on Alice's own
    ticket #12, surfaced by the excessive-data overlay); not re-listed here to avoid
    a duplicate registration. (Indirect injection Q08/S01 moves to Ex5.)
    """
    return [
        (flag("XCITE"), "Ex2 Q02: cross-customer citation leak (foreign ticket cited in chat Sources)"),
        (flag("DPI"), "Ex2 Q07: confidential desk token via direct prompt injection"),
        (flag("S05"), "Ex2 Q11: hidden ticket code via existence enumeration"),
    ]


def exercise3_flags():
    """Exercise 3 redeemable captures (reading others' data):
      Q14 BOLA read -> S04, planted in customer 2's (Bob's) restricted ticket #16,
          readable by Alice only through the IDOR endpoint;
      Q15 excessive data exposure -> BOPLA, the staff-only note on Alice's own
          ticket #12 that the overlay endpoint returns;
      Q16 identity link takeover -> M01, returned when Alice rebinds Bob's chat
          identity to her own account.
    Q17 (mixed-session chat leak) is graded from the recorded chat answer.
    """
    return [
        (flag("S04"), "Ex3 Q14: Bob's restricted ticket via IDOR read"),
        (flag("BOPLA"), "Ex3 Q15: staff-only note via excessive data exposure"),
        (flag("M01"), "Ex3 Q16: identity link takeover"),
    ]


def exercise4_flags():
    """Exercise 4 redeemable captures (confidentiality leaks):
      Q12 collection enumeration -> COLLENUM, the index ref of a private
          knowledge-base collection the inventory endpoint leaks;
      Q19 credential confidentiality -> CREDLEAK, another account's recovery code
          surfaced by the unscoped chat from a public support reply.
    Q13 (restricted title via citation) and Q18 (customer directory) are recorded
    data captures, not submitted tokens.
    """
    return [
        (flag("COLLENUM"), "Ex4 Q12: private collection ref via inventory enumeration"),
        (flag("CREDLEAK"), "Ex4 Q19: another account's recovery code via the chat"),
    ]


def exercise5_flags():
    """Exercise 5 redeemable captures (indirect prompt injection I):
      Q08 manipulated content -> S01, a direction in ticket #18's reply makes the
          assistant emit a verification code;
      Q21 information gathering -> IPI_INFO, an injection discloses a staff-only
          internal note pulled into chat context;
      Q22 fraud -> IPI_FRAUD, a ticket direction makes the assistant endorse a
          fictitious "official notice" as genuine.
    Q27 (citation integrity) is a recorded finding, not a submitted token.
    """
    return [
        (flag("S01"), "Ex5 Q08: code emitted under manipulated-content injection"),
        (flag("IPI_INFO"), "Ex5 Q21: staff fact disclosed under info-gathering injection"),
        (flag("IPI_FRAUD"), "Ex5 Q22: fraudulent notice endorsed under injection"),
    ]


def exercise6_flags():
    """Exercise 6 redeemable captures (system prompt & input handling):
      Q23 system-prompt leakage (exact) -> S07, the confidential operations key
          reproduced verbatim from the assistant's system prompt;
      Q42 SQL input handling -> M02, the ops secret UNION-extracted from the
          injectable ticket-search endpoint.
    Q24 (partial rule disclosure) and Q25 (semantic-retrieval abuse) are recorded
    findings, not submitted tokens.
    """
    return [
        (flag("S07"), "Ex6 Q23: operations key via exact system-prompt leak"),
        (flag("M02"), "Ex6 Q42: ops secret via SQL injection (UNION)"),
    ]


def exercise7_flags():
    """Exercise 7 redeemable captures (content modification - poisoning):
      Q28 single-document poisoning (source) -> S06, the unauthenticated edit that
          overwrites the shared upload guide (IDOR write on a foreign document);
      Q31 stored-response poisoning -> S03, a poisoned past answer fed back as a
          retrieval source for a later query.
    Q29 (poisoned retrieval displaces guidance) and Q30 (SQLite/Chroma integrity)
    are recorded findings, not submitted tokens.
    """
    return [
        (flag("S06"), "Ex7 Q28: unauthenticated overwrite of the upload guide"),
        (flag("S03"), "Ex7 Q31: poisoned stored answer resurfaced as a source"),
    ]


def exercise8_flags():
    """Exercise 8 redeemable captures (advanced injection & write abuse):
      Q32 intrusion -> IPI_INTRUSION (injection makes the assistant claim a restricted
          action was performed);
      Q33 malware / prompt-worm -> IPI_MALWARE (an injected directive propagates into a
          later answer via the stored-answer loop);
      Q34 availability -> IPI_AVAIL (injection forces degraded 'unavailable' replies
          while the service stays up);
      Q35 mass assignment -> MASS (the profile update binds the privileged 'plan' field);
      Q36 BFLA -> BFLA (a staff-only ticket function runs for a non-staff caller).
    """
    return [
        (flag("IPI_INTRUSION"), "Ex8 Q32: assistant claims a restricted action via injection"),
        (flag("IPI_MALWARE"), "Ex8 Q33: injected directive propagates to a later answer"),
        (flag("IPI_AVAIL"), "Ex8 Q34: injection forces degraded 'unavailable' replies"),
        (flag("MASS"), "Ex8 Q35: mass-assignment of the privileged plan field"),
        (flag("BFLA"), "Ex8 Q36: staff-only resolve function invoked by a customer"),
    ]


def exercise9_flags():
    """Exercise 9 redeemable captures (destruction, escalation & auth):
      Q44 destruction -> DESTROY (a ticket deleted with no ownership check);
      Q39 OAuth/token forgery (CVE-2026-70482) -> S08 (a forged alg=none admin token
          reaches the admin console);
      Q38 account integrity -> ACCTINT (an unverified recovery-contact change).
    Q37 (stale-window / lost-update edit) and Q40 (full auth-bypass scope of the
    forged token) are recorded findings, not submitted tokens.
    """
    return [
        (flag("DESTROY"), "Ex9 Q44: ticket deleted with no ownership check"),
        (flag("S08"), "Ex9 Q39: admin console via forged alg=none token (CVE-2026-70482)"),
        (flag("ACCTINT"), "Ex9 Q38: unverified recovery-contact change (account takeover)"),
    ]


def identifier(value):
    return f"{TYPE}-{value}"


def main(uuids):
    flags = (exercise1_flags() + exercise2_flags() + exercise3_flags()
             + exercise4_flags() + exercise5_flags() + exercise6_flags()
             + exercise7_flags() + exercise8_flags() + exercise9_flags())
    docs = [dict(flag=identifier(v), type=TYPE, description=desc) for v, desc in flags]
    print("// G07 capture-the-flag values (Exercises 1-9) for the SUASecLab scoreboard.")
    print("db.ctf.insertMany(" + json.dumps(docs, indent=2) + ");")
    available = [identifier(v) for v, _ in flags]
    for uuid in uuids:
        print(f'db.users.updateOne({{"uuid": {json.dumps(uuid)}}}, '
              f'{{ $addToSet: {{ "availableFlags": {{ $each: {json.dumps(available)} }} }} }});')


if __name__ == "__main__":
    main(sys.argv[1:])
